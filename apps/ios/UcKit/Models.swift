// The JSON the core returns (docs/agent.md). Facts only, never clipboard content, except
// `Held`, which carries the clip to the pasteboard.

import Foundation

public struct Status: Decodable, Equatable, Sendable {
    /// `working`, `paused`, `no-peers`, `not-set-up` or `needs-attention`.
    public let state: String
    public let text: String
    public let reason: String?
    public let fixCode: String?
    public let devices: Int
    public let connected: Int
    public let paused: Bool
    public let thisDevice: String
    public let version: String
    public let activity: [Activity]

    enum CodingKeys: String, CodingKey {
        case state, text, reason, devices, connected, paused, version, activity
        case fixCode = "fix_code"
        case thisDevice = "this_device"
    }

    public init(state: String, text: String, reason: String? = nil, fixCode: String? = nil,
                devices: Int, connected: Int, paused: Bool, thisDevice: String,
                version: String, activity: [Activity] = []) {
        self.state = state; self.text = text; self.reason = reason; self.fixCode = fixCode
        self.devices = devices; self.connected = connected; self.paused = paused
        self.thisDevice = thisDevice; self.version = version; self.activity = activity
    }
}

/// One copy that moved: "Text, from Max's PC, just now".
public struct Activity: Decodable, Equatable, Sendable {
    /// "text", "image", "text and image".
    public let kind: String
    /// "sent" or "received" (and "not sent" for a copy that was too large).
    public let direction: String
    public let device: String?
    public let timeMs: UInt64
    public let note: String?

    enum CodingKeys: String, CodingKey {
        case kind, direction, device, note
        case timeMs = "time_ms"
    }

    public init(kind: String, direction: String, device: String?, timeMs: UInt64, note: String? = nil) {
        self.kind = kind; self.direction = direction; self.device = device
        self.timeMs = timeMs; self.note = note
    }
}

public struct Device: Decodable, Hashable, Identifiable, Sendable {
    /// The device key in hex.
    public let id: String
    public let name: String
    /// `Windows`, `macOS`, `Linux`, `iPhone`, `iPad`, `Android phone`, `Android tablet`.
    public let os: String
    public let this: Bool
    /// `This device`, `Connected`, `Asleep or away`, `Blocked by a VPN or firewall`.
    public let state: String

    public init(id: String, name: String, os: String, this: Bool, state: String) {
        self.id = id; self.name = name; self.os = os; self.this = this; self.state = state
    }

    public var connected: Bool { state == "Connected" }
}

/// `settings.get`: `{ key: { value, label } }`.
public struct Settings: Decodable, Equatable, Sendable {
    public var syncImages: Bool
    public var imageLimitMB: Int
    public var deviceName: String

    struct Entry: Decodable { let value: String }

    public init(from decoder: Decoder) throws {
        let m = try decoder.singleValueContainer().decode([String: Entry].self)
        syncImages = m["sync-images"]?.value != "off"
        imageLimitMB = Int(m["image-limit-mb"]?.value ?? "") ?? 25
        deviceName = m["device-name"]?.value ?? ""
    }

    public init(syncImages: Bool, imageLimitMB: Int, deviceName: String) {
        self.syncImages = syncImages; self.imageLimitMB = imageLimitMB; self.deviceName = deviceName
    }
}

public struct ShareResult: Decodable, Sendable {
    public let sentTo: Int
    public let noMemberOnline: Bool
    /// Why it was not shared (for example the image was too large).
    public let skipped: String?

    enum CodingKeys: String, CodingKey {
        case skipped
        case sentTo = "sent_to"
        case noMemberOnline = "no_member_online"
    }

    public init(sentTo: Int, noMemberOnline: Bool, skipped: String?) {
        self.sentTo = sentTo; self.noMemberOnline = noMemberOnline; self.skipped = skipped
    }
}

/// `clip.get`: what the core put on its clipboard. `seq` rises with every write.
public struct Held: Decodable, Sendable {
    public let seq: UInt64
    public let text: String?
    public let png: String?

    public init(seq: UInt64, text: String?, png: String?) {
        self.seq = seq; self.text = text; self.png = png
    }

    public var pngData: Data? { png.flatMap { Data(base64Encoded: $0) } }
}
