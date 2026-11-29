// What happens when the app opens (plan 2.6): the newest copy moves in one direction.
//
// - The user copied something in another app since our last look (the pasteboard's change
//   count moved): that is the newest copy. Read it once and make it the latest copy.
// - Else: take the group's newest clip and write it to the pasteboard, `.localOnly` so it does
//   not go to Apple's Handoff clipboard.
//
// The change count after our own write or read is kept on disk (App Group), because the core
// keeps no memory across a cold start (docs/agent.md, "The app decides what is new").

import Foundation
import os
import UIKit
import UniformTypeIdentifiers

/// The pasteboard, behind a protocol so tests use a fake (tests never touch the real one).
public protocol Pasteboard: AnyObject {
    var changeCount: Int { get }
    var hasStrings: Bool { get }
    var hasImages: Bool { get }
    /// Reading may show the system's paste prompt.
    func readText() -> String?
    func readPNG() -> Data?
    func write(text: String?, png: Data?)
}

/// The real one: `UIPasteboard.general`.
public final class SystemPasteboard: Pasteboard {
    public init() {}
    private var pb: UIPasteboard { .general }
    public var changeCount: Int { pb.changeCount }
    public var hasStrings: Bool { pb.hasStrings }
    public var hasImages: Bool { pb.hasImages }
    public func readText() -> String? { pb.string }
    public func readPNG() -> Data? { pb.image?.pngData() }
    public func write(text: String?, png: Data?) {
        var item: [String: Any] = [:]
        if let t = text { item[UTType.utf8PlainText.identifier] = t }
        if let p = png { item[UTType.png.identifier] = p }
        pb.setItems([item], options: [.localOnly: true])
    }
}

public enum SyncOutcome: Equatable, Sendable {
    /// Our copy became the latest copy.
    case shared(kind: String)
    /// The group's newest copy is on the pasteboard now.
    case received
    /// Nothing new either way.
    case current
    /// No computer is on: "No computer is on right now on this network."
    case noComputer
    /// The copy was not shared (too large, private, ...).
    case notShared(String)
    /// iOS refused to let the app read what the user copied in another app (iOS 27 does this
    /// silently unless Paste from Other Apps is Allow). The app offers the system Paste
    /// button, which needs no permission.
    case needsPaste
}

/// The change count after our last write or read.
public struct SeenCount {
    let defaults: UserDefaults
    let key = "pasteboard.seen"
    public init(_ d: UserDefaults) { defaults = d }
    public var value: Int? {
        get { defaults.object(forKey: key) as? Int }
        nonmutating set { defaults.set(newValue, forKey: key) }
    }
}

let syncLog = Logger(subsystem: "com.universalclipboard", category: "sync")

public enum SyncOnOpen {
    /// Run once each time the app comes to the front. `wait`: how long to wait for a
    /// computer to connect, and for a requested clip to arrive.
    @MainActor
    public static func run(core: CoreAPI, pasteboard: Pasteboard, seen: SeenCount,
                           wait: TimeInterval = 4) async -> SyncOutcome {
        let connected = await waitConnected(core, wait)
        let changed = seen.value != pasteboard.changeCount
        syncLog.notice("UCSYNC open connected=\(connected) changed=\(changed) strings=\(pasteboard.hasStrings) images=\(pasteboard.hasImages)")
        if changed && (pasteboard.hasStrings || pasteboard.hasImages) {
            // The user's own copy is the newest: share it (one paste prompt if the paste
            // setting is Ask).
            var text = pasteboard.hasStrings ? pasteboard.readText() : nil
            var png = (text == nil && pasteboard.hasImages) ? pasteboard.readPNG() : nil
            if text == nil && png == nil {
                // Read again once: right after the app comes to the front iOS may still refuse.
                syncLog.notice("UCSYNC read empty, again")
                try? await Task.sleep(nanoseconds: 500_000_000)
                text = pasteboard.hasStrings ? pasteboard.readText() : nil
                png = (text == nil && pasteboard.hasImages) ? pasteboard.readPNG() : nil
            }
            guard text != nil || png != nil else {
                // Not marked as seen: the Paste button (or the next open) can still share it.
                syncLog.notice("UCSYNC read refused")
                return .needsPaste
            }
            seen.value = pasteboard.changeCount
            syncLog.notice("UCSYNC read text=\(text != nil) png=\(png != nil)")
            do {
                let r = try await core.share(text: text, png: png)
                syncLog.notice("UCSYNC shared sentTo=\(r.sentTo) noMember=\(r.noMemberOnline) skipped=\(r.skipped ?? "-")")
                if let s = r.skipped { return .notShared(s) }
                if r.noMemberOnline || !connected { return .noComputer }
                return .shared(kind: text != nil ? "Text" : "Image")
            } catch {
                return .notShared((error as? CoreError)?.message ?? "\(error)")
            }
        }
        seen.value = pasteboard.changeCount
        guard connected else { return .noComputer }
        let before = (try? await core.held().seq) ?? 0
        guard let outcome = try? await core.fetch() else { return .current }
        syncLog.notice("UCSYNC fetch \(outcome)")
        switch outcome {
        case "no-member-online":
            return .noComputer
        case "applied", "requested":
            let deadline = Date().addingTimeInterval(wait)
            while Date() < deadline {
                if let h = try? await core.held(), h.seq > before {
                    pasteboard.write(text: h.text, png: h.pngData)
                    seen.value = pasteboard.changeCount
                    return .received
                }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return .current
        default:
            return .current
        }
    }

    /// The user tapped the system Paste button: share what it gave, and mark the pasteboard
    /// as seen.
    @MainActor
    public static func sharePasted(core: CoreAPI, pasteboard: Pasteboard, seen: SeenCount,
                                   text: String?, png: Data?) async -> SyncOutcome {
        seen.value = pasteboard.changeCount
        guard text != nil || png != nil else {
            syncLog.notice("UCSYNC pasted nothing")
            return .current
        }
        do {
            let r = try await core.share(text: text, png: png)
            syncLog.notice("UCSYNC pasted sentTo=\(r.sentTo)")
            if let s = r.skipped { return .notShared(s) }
            if r.noMemberOnline { return .noComputer }
            return .shared(kind: text != nil ? "Text" : "Image")
        } catch {
            return .notShared((error as? CoreError)?.message ?? "\(error)")
        }
    }

    /// Wait until at least one computer is connected (links come up in about 1 s on a LAN).
    static func waitConnected(_ core: CoreAPI, _ wait: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(wait)
        repeat {
            if let s = try? await core.status(), s.connected > 0 { return true }
            try? await Task.sleep(nanoseconds: 150_000_000)
        } while Date() < deadline
        return false
    }
}
