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
    /// The core's clipboard write counter we last put on the pasteboard (per core run).
    private var writtenSeq: UInt64 = 0
    private var bonjour: Bonjour?
    private var refresher: Task<Void, Never>?
    private let pasteboard: Pasteboard
    private let seen: SeenCount
    private let args = ProcessInfo.processInfo.arguments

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

    /// The app came to the front: start the core, find the computers, sync once.
    func activate() async {
        if core == nil {
            do {
                core = try await makeCore()
            } catch {
                startError = (error as? CoreError)?.message ?? "\(error)"
                return
            }
            startError = nil
            writtenSeq = 0
            try? await core?.subscribe()
            if let c = core, !(c is DemoCore) {
                let b = Bonjour(core: c) { access in
                    Task { @MainActor [weak self] in
                        if access == .denied { self?.attention = .localNetwork }
                    }
                }
                b.start()
                bonjour = b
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
        syncLogApp.notice("UCSYNC activate setUp=\(self.setUp) paused=\(self.paused) phase=\(String(describing: self.phase))")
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

    /// The app went to the background: stop the core, so the extension can run it.
    func deactivate() async {
        refresher?.cancel()
        refresher = nil
        bonjour?.stop()
        bonjour = nil
        await core?.stop()
        core = nil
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
        // A copy that arrived while the app is open goes to the pasteboard at once.
        if phase == .home, !(c is DemoCore), let h = try? await c.held(), h.seq > writtenSeq {
            writtenSeq = h.seq
            if h.text != nil || h.pngData != nil {
                pasteboard.write(text: h.text, png: h.pngData)
                seen.value = pasteboard.changeCount
            }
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
        guard let c = core, !(c is DemoCore) else { return }
        let r = await SyncOnOpen.run(core: c, pasteboard: pasteboard, seen: seen)
        if let h = try? await c.held() { writtenSeq = max(writtenSeq, h.seq) }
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

    /// The system Paste button gave us the copy.
    func pasted(text: String?, png: Data?) async {
        guard let c = core else { return }
        pasteOffer = false
        let r = await SyncOnOpen.sharePasted(core: c, pasteboard: pasteboard, seen: seen,
                                             text: text, png: png)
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
