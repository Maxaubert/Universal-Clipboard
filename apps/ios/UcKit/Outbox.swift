// The Share Extension's hand-over to the app. Only one process can run the core on the
// shared state folder. When the app runs it (it is open, for example next to another app in
// Split View on iPad), the extension leaves the shared copy here and pings the app with a
// Darwin notification; the app makes it the latest copy. If the app is not running, it takes
// the copy the next time it opens.

import Foundation
import notify

public enum Outbox {
    public static let notification = "com.universalclipboard.outbox"

    static var dir: URL {
        let d = AppEnv.stateDir().deletingLastPathComponent().appendingPathComponent("outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static var textURL: URL { dir.appendingPathComponent("copy.txt") }
    static var pngURL: URL { dir.appendingPathComponent("copy.png") }

    /// Leave a copy for the app and ping it. A newer copy replaces an older one.
    public static func put(text: String?, png: Data?) throws {
        try? FileManager.default.removeItem(at: textURL)
        try? FileManager.default.removeItem(at: pngURL)
        if let t = text { try Data(t.utf8).write(to: textURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        if let p = png { try p.write(to: pngURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) }
        notify_post(notification)
    }

    /// True while a copy waits.
    public static var waiting: Bool {
        FileManager.default.fileExists(atPath: textURL.path) || FileManager.default.fileExists(atPath: pngURL.path)
    }

    /// Take the waiting copy, if any (it is removed).
    public static func take() -> (text: String?, png: Data?)? {
        let t = (try? Data(contentsOf: textURL)).map { String(decoding: $0, as: UTF8.self) }
        let p = try? Data(contentsOf: pngURL)
        guard t != nil || p != nil else { return nil }
        try? FileManager.default.removeItem(at: textURL)
        try? FileManager.default.removeItem(at: pngURL)
        return (t, p)
    }

    /// Call `handler` on the main queue each time the extension leaves a copy.
    public static func observe(_ handler: @escaping @Sendable () -> Void) -> Int32 {
        var token: Int32 = 0
        notify_register_dispatch(notification, &token, .main) { _ in handler() }
        return token
    }
}
