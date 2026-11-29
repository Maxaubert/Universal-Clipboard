// The app's state: the core while the app is in front, what the screens show, and the
// sync on open (plan 2.6). The core runs only while the app is active, so the Share
// Extension can run it (one core per state folder).

import os
import SwiftUI
import UcKit

private let syncLogApp = Logger(subsystem: "com.universalclipboard", category: "app")

@MainActor
final class AppModel: ObservableObject {
    enum Phase: Equatable { case loading, onboarding, howTo, home }
    /// E3: problems open as a sheet.
    enum Attention: String, Identifiable { case localNetwork, vpn, noComputer, removed
        var id: String { rawValue }
    }
    enum Step: Int, CaseIterable { case welcome, localNetwork, addComputer, connecting, added }

    @Published var phase: Phase = .loading
    @Published var step: Step = .welcome
    @Published var status: Status?
    @Published var devices: [Device] = []
    @Published var settings = Settings(syncImages: true, imageLimitMB: 25, deviceName: "")
    @Published var attention: Attention?
    @Published var joinError: String?
    @Published var joinedName = ""
    /// The ticker line (A3): what just moved.
    @Published var ticker: String?
    @Published var startError: String?
    /// iOS did not let the app read a new copy: show the system Paste button.
    @Published var pasteOffer = false

    let isPad = UIDevice.current.userInterfaceIdiom == .pad
    private var core: CoreAPI?
    /// Writes each clip the core holds to the pasteboard once.
    private let writer = HeldWriter()
    private var bonjour: Bonjour?
    private var refresher: Task<Void, Never>?
    /// Start and stop run one after the other, in the order the scene changed.
    private var lifecycle: Task<Void, Never>?
    private var syncing = false
    private var outboxToken: Int32 = 0
    /// Local Network: a refusal is shown only if no "allowed" follows soon (the first
    /// prompt reports a refusal while it is on screen).
    private var lastAccess: Bonjour.Access = .unknown
    private let pasteboard: Pasteboard
    private let seen: SeenCount
    #if DEBUG
    /// Test switches (UI tests, screenshots). Never read in a release build.
    private let args = ProcessInfo.processInfo.arguments
    #else
    private let args: [String] = []
    #endif

    init(pasteboard: Pasteboard = SystemPasteboard(), seen: SeenCount = SeenCount(AppEnv.shared)) {
        self.pasteboard = pasteboard
        self.seen = seen
    }

    private func arg(_ name: String) -> String? {
        guard let i = args.firstIndex(of: "-" + name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    var setUp: Bool { (status?.devices ?? 0) > 1 }
    var paused: Bool { status?.paused ?? false }
    var others: [Device] { devices.filter { !$0.this } }
    var thisName: String { status?.thisDevice ?? UIDevice.current.name }

    var title: String {
        switch status?.state {
        case "paused": return "Paused"
        case "no-peers", "needs-attention": return "Working"
        default: return "Working"
        }
    }

    var subtitle: String {
        if paused { return isPad ? "Copies stay on this iPad." : "Copies stay on this iPhone." }
        if let a = status?.activity.first(where: { $0.direction == "sent" || $0.direction == "received" }) {
            return Words.copyFact(a)
        }
        let n = status?.connected ?? 0
        return n == 0 ? "Looking for your computers..." : "\(n) device\(n == 1 ? "" : "s") connected"
    }

    // MARK: - Life cycle

    /// The scene came to the front (true) or went to the background (false). Requests run in
    /// order, each after the one before has finished.
    func setActive(_ on: Bool) {
        let previous = lifecycle
        lifecycle = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            if on { await self.activate() } else { await self.deactivate() }
        }
    }

    /// Start the core, find the computers, sync once.
    private func activate() async {
        if core == nil {
            // The Share Extension may hold the core for a few seconds: try again.
            var lastError: CoreError?
            for attempt in 0..<10 {
                do {
                    core = try await makeCore()
                    lastError = nil
                    break
                } catch let e as CoreError {
                    lastError = e
                    if e.code != "already-running" { break }
                } catch {
                    lastError = CoreError(code: "start", message: "\(error)")
                    break
                }
                if attempt < 9 { try? await Task.sleep(nanoseconds: 700_000_000) }
            }
            if let e = lastError {
                startError = e.code == "already-running"
                    ? "Universal Clipboard is busy. Close the Share sheet and try again."
                    : e.message
                return
            }
            startError = nil
            writer.reset()
            try? await core?.subscribe()
            if let c = core, !(c is DemoCore) {
                let b = Bonjour(core: c) { access in
                    Task { @MainActor [weak self] in self?.onAccess(access) }
                }
                b.start()
                bonjour = b
            }
            if outboxToken == 0 {
                outboxToken = Outbox.observe { Task { @MainActor [weak self] in await self?.takeOutbox() } }
            }
        }
        await refresh()
        if phase == .loading {
            if let s = arg("startAt") {
                phase = s == "howTo" ? .howTo : s == "home" ? .home : .onboarding
            } else {
                phase = setUp ? .home : .onboarding
            }
        }
        syncLogApp.notice("UCSYNC activate setUp=\(self.setUp) paused=\(self.paused)")
        await takeOutbox()
        if setUp && !paused && phase == .home { await syncNow() }
        if core is DemoCore, args.contains("-pasteOffer") { pasteOffer = true }
        refresher?.cancel()
        refresher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                await self?.refresh()
            }
        }
    }

    /// Stop the core, so the extension can run it. iOS gives the app a little time to
    /// finish (links close, state is saved, the lock file is released) before it suspends.
    private func deactivate() async {
        refresher?.cancel()
        refresher = nil
        bonjour?.stop()
        bonjour = nil
        guard let c = core else { return }
        core = nil
        let bg = UIApplication.shared.beginBackgroundTask(withName: "stop core")
        await c.stop()
        if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
    }

    private func onAccess(_ a: Bonjour.Access) {
        lastAccess = a
        switch a {
        case .allowed:
            if attention == .localNetwork { attention = nil }
        case .denied:
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, self.lastAccess == .denied, self.attention == nil else { return }
                self.attention = .localNetwork
            }
        case .unknown:
            break
        }
    }

    /// A copy the Share Extension left while the app held the core.
    private func takeOutbox() async {
        guard let c = core, !(c is DemoCore), let item = Outbox.take() else { return }
        _ = try? await c.share(text: item.text, png: item.png)
        if let h = try? await c.held() { writer.skip(to: h.seq) }
        await refresh()
    }

    private func makeCore() async throws -> CoreAPI {
        if let d = arg("demo") {
            return DemoCore(DemoCore.Scenario(rawValue: d) ?? .working, pad: isPad)
        }
        let type: UInt8 = isPad ? 5 : 4
        if let p = arg("testProfile") {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(p)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return try await RealCore.start(deviceType: type, name: UIDevice.current.name,
                                            test: (p, arg("testLoopback")), stateDir: dir)
        }
        return try await RealCore.start(deviceType: type, name: UIDevice.current.name)
    }

    func refresh() async {
        guard let c = core else { return }
        if let s = try? await c.status() {
            if s != status { status = s }
            if s.fixCode == "vpn", attention == nil { attention = .vpn }
            if s.fixCode == "removed", attention == nil { attention = .removed }
        }
        if let d = try? await c.devices(), d != devices { devices = d }
        if let st = try? await c.settings(), st != settings { settings = st }
        // A copy that arrived while the app is open goes to the pasteboard at once, unless
        // the user's own newer copy waits for the Paste button.
        if phase == .home, !syncing, !pasteOffer, !(c is DemoCore) {
            await writer.writeIfNew(core: c, pasteboard: pasteboard, seen: seen)
        }
        while let e = await c.nextEvent() {
            if e.event == "activity" || e.event == "status" { tickerFromStatus() }
        }
    }

    private func tickerFromStatus() {
        if let a = status?.activity.first { ticker = Words.copyFact(a) }
    }

    /// The sync moment (H3): the newest copy moves one way.
    func syncNow() async {
        guard let c = core, !(c is DemoCore), !syncing else { return }
        syncing = true
        defer { syncing = false }
        let r = await SyncOnOpen.run(core: c, pasteboard: pasteboard, seen: seen, writer: writer)
        pasteOffer = r == .needsPaste
        switch r {
        case .noComputer:
            attention = .noComputer
        case .shared, .received:
            if attention == .noComputer { attention = nil }
        default:
            break
        }
        await refresh()
    }

    // MARK: - Actions

    /// "Not now" on the Paste card: the group's copy may take the pasteboard again.
    func dismissPaste() {
        pasteOffer = false
        seen.value = pasteboard.changeCount
        Task { await refresh() }
    }

    /// The system Paste button gave us the copy.
    func pasted(text: String?, png: Data?) async {
        guard let c = core else { return }
        pasteOffer = false
        let r = await SyncOnOpen.sharePasted(core: c, pasteboard: pasteboard, seen: seen,
                                             writer: writer, text: text, png: png)
        if r == .noComputer { attention = .noComputer }
        await refresh()
    }

    func join(code: String) async -> Bool {
        guard let c = core else { return false }
        joinError = nil
        step = .connecting
        do {
            joinedName = try await c.join(code: code, testAddrs: arg("testPairAddrs"))
            step = .added
            await refresh()
            return true
        } catch {
            let e = error as? CoreError
            joinError = e?.code == "wrong-code" ? Words.wrongCode : (e?.message ?? "\(error)")
            step = .addComputer
            return false
        }
    }

    func join(qr: String) async {
        guard let c = core else { return }
        joinError = nil
        step = .connecting
        do {
            joinedName = try await c.join(qr: qr)
            step = .added
            await refresh()
        } catch {
            joinError = (error as? CoreError)?.message ?? "\(error)"
            step = .addComputer
        }
    }

    func togglePause() async {
        try? await core?.setPaused(!paused)
        await refresh()
        if !paused { await syncNow() }
    }

    func setSyncImages(_ on: Bool) async {
        try? await core?.set("sync-images", on ? "on" : "off")
        await refresh()
    }

    func rename(_ d: Device, to name: String) async {
        if d.this {
            try? await core?.set("device-name", name)
        } else {
            try? await core?.rename(device: d.id, to: name)
        }
        await refresh()
    }

    func remove(_ d: Device) async {
        try? await core?.remove(device: d.id)
        await refresh()
    }

    /// "Remove this iPhone and forget everything".
    func leave() async {
        try? await core?.leave()
        await refresh()
        step = .welcome
        phase = .onboarding
    }

    func finishedPairing() { phase = .howTo }
    func finishedHowTo() {
        phase = .home
        Task { await syncNow() }
    }

    func retry() async {
        attention = nil
        await syncNow()
    }
}
