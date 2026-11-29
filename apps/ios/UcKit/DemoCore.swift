// A scripted core for UI tests and screenshots (launch argument `-demo <scenario>`). It
// answers the same calls as the Rust core with fixed data, so every screen and state can be
// shown without a network. Never used in a normal launch.

import Foundation

public final class DemoCore: CoreAPI, @unchecked Sendable {
    public enum Scenario: String, Sendable {
        case fresh          // not set up
        case working        // 3 computers on, one iPad asleep
        case paused
        case noComputer     // set up, nothing on
        case vpn            // a VPN blocks the LAN
        case wrongCode      // pairing answers "wrong code"
    }

    private let lock = NSLock()
    private var scenario: Scenario
    private var paused: Bool
    private var syncImages = true
    private var name: String
    private let pad: Bool
    private var joined = false

    public init(_ s: Scenario, pad: Bool = false) {
        scenario = s
        paused = s == .paused
        self.pad = pad
        name = pad ? "Max's iPad" : "Max's iPhone"
    }

    private var setUp: Bool { scenario != .fresh && scenario != .wrongCode || joined }

    private func deviceList() -> [[String: Any]] {
        var list: [[String: Any]] = [["id": "00", "name": name, "os": pad ? "iPad" : "iPhone", "this": true, "state": "This device"]]
        guard setUp else { return list }
        let on = scenario == .working || scenario == .paused || joined
        let st = on ? "Connected" : (scenario == .vpn ? "Blocked by a VPN or firewall" : "Asleep or away")
        list += [
            ["id": "01", "name": "Max's PC", "os": "Windows", "this": false, "state": st],
            ["id": "02", "name": "Mac mini", "os": "macOS", "this": false, "state": st],
            ["id": "03", "name": "Ubuntu laptop", "os": "Linux", "this": false, "state": st],
            ["id": "04", "name": pad ? "Max's iPhone" : "Max's iPad", "os": pad ? "iPhone" : "iPad",
             "this": false, "state": "Asleep or away"],
        ]
        return list
    }

    public func call(_ method: String, _ params: [String: any Sendable]) async throws -> Data {
        let v = try lock.withLock { try answer(method, params) }
        return try JSONSerialization.data(withJSONObject: v)
    }

    private func answer(_ method: String, _ params: [String: any Sendable]) throws -> Any {
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        let v: Any
        switch method {
        case "status":
            let connected = deviceList().filter { ($0["state"] as? String) == "Connected" }.count
            let state: String
            if !setUp { state = "not-set-up" }
            else if paused { state = "paused" }
            else if scenario == .vpn { state = "needs-attention" }
            else if connected == 0 { state = "no-peers" }
            else { state = "working" }
            v = ["state": state, "text": state, "reason": NSNull(),
                 "fix_code": scenario == .vpn ? "vpn" : NSNull(),
                 "devices": deviceList().count, "connected": connected, "paused": paused,
                 "this_device": name, "version": "0.3.1",
                 "activity": setUp ? [["kind": "text", "direction": "received", "device": "Max's PC",
                                       "time_ms": now - 30_000, "note": NSNull()]] : []] as [String: Any]
        case "devices.list":
            v = deviceList()
        case "settings.get":
            v = ["sync-images": ["value": syncImages ? "on" : "off", "label": ""],
                 "image-limit-mb": ["value": "25", "label": ""],
                 "device-name": ["value": name, "label": ""]]
        case "settings.set":
            if params["key"] as? String == "sync-images" { syncImages = params["value"] as? String == "on" }
            if params["key"] as? String == "device-name", let n = params["value"] as? String { name = n }
            v = [:] as [String: Any]
        case "pause.set":
            paused = params["mode"] as? String != "off"
            v = [:] as [String: Any]
        case "pair.join":
            if scenario == .wrongCode, params["code"] != nil {
                throw CoreError(code: "wrong-code", message: "That code is not right. Check it and try again.")
            }
            joined = true
            v = ["name": "Max's PC"]
        case "clip.get":
            v = ["seq": 0, "text": NSNull(), "png": NSNull()]
        case "clip.set":
            v = ["seq": 1, "sent_to": 3, "no_member_online": false, "skipped": NSNull()]
        case "sync.fetch":
            v = ["outcome": "already-current"]
        default:
            v = [:] as [String: Any]
        }
        return v
    }

    public func nextEvent() async -> CoreEvent? { nil }
    public func bonjourFound(pairing: Bool, instance: String, port: UInt16, addrs: [String]) {}
    public func stop() async {}
}
