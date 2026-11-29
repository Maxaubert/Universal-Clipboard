// Words shared by the app and the extension. Plain words, the desktop's phrasing
// (apps/desktop/src/lib/strings.ts). No "send" or "get" actions: a copy is a copy.

import Foundation

public enum Words {
    /// "just now", "2 minutes ago", "1 hour ago", "3 days ago".
    public static func ago(_ ms: UInt64, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince1970) - Int(ms / 1000))
        func n(_ v: Int, _ u: String) -> String { "\(v) \(u)\(v == 1 ? "" : "s") ago" }
        if s < 60 { return "just now" }
        if s < 3600 { return n(s / 60, "minute") }
        if s < 86400 { return n(s / 3600, "hour") }
        return n(s / 86400, "day")
    }

    /// A copy as facts, never content: "Text, from Max's PC, just now", "Image, sent, 1 hour ago".
    public static func copyFact(_ a: Activity, now: Date = Date()) -> String {
        let kind = a.kind.prefix(1).uppercased() + a.kind.dropFirst()
        let way = a.direction == "received" ? (a.device.map { "from \($0)" } ?? "received") : a.direction
        return "\(kind), \(way), \(ago(a.timeMs, now: now))"
    }

    /// The device row's second line.
    public static func deviceState(_ d: Device, paused: Bool) -> String {
        if paused && d.connected { return "Paused" }
        switch d.state {
        case "Connected": return "Connected"
        case "Blocked by a VPN or firewall": return "Blocked by a VPN"
        default: return "Asleep"
        }
    }

    public static func thisDevice(_ isPad: Bool) -> String { isPad ? "This iPad" : "This iPhone" }

    public static let noComputer = "No computer is on right now on this network."
    public static let noComputerSub = "Phones can only sync while one of your computers is on."
    public static let wrongCode = "That code is not right. Check it and try again."
}
