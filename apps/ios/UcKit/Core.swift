// The core client: one Rust core (UcCore from uc-mobile) per process, called off the main
// thread. Calls take and return the same JSON as the desktop IPC (docs/agent.md).

import Foundation

/// An error from the core, with the IPC error code (for example `wrong-code`).
public struct CoreError: Error, Equatable, Sendable {
    public let code: String
    public let message: String
    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

/// What the app needs from a core. `RealCore` runs the Rust core; tests and screenshots use
/// `DemoCore`.
public protocol CoreAPI: AnyObject, Sendable {
    /// One call. JSON params in, JSON result out.
    func call(_ method: String, _ params: [String: any Sendable]) async throws -> Data
    /// The next event after `subscribe`, if one waits.
    func nextEvent() async -> CoreEvent?
    /// A Bonjour service the app resolved.
    func bonjourFound(pairing: Bool, instance: String, port: UInt16, addrs: [String])
    /// Stop the core. Links close and state is saved.
    func stop() async
}

public struct CoreEvent: Decodable, Sendable {
    public let event: String
}

/// Where the core keeps its state, and how the app and the extension share it.
public enum AppEnv {
    /// The app and extension's shared folder (App Group). Falls back to the app's own folder
    /// when the group is not there (unsigned Simulator builds).
    public static func stateDir() -> URL {
        let group = Bundle.main.object(forInfoDictionaryKey: "UCAppGroup") as? String ?? ""
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("uclip", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The Keychain access group with the team prefix, or nil when the build has no team
    /// (Simulator builds): then the core uses its default store.
    public static func keychainGroup() -> String? {
        guard let g = Bundle.main.object(forInfoDictionaryKey: "UCKeychainGroup") as? String,
              !g.hasPrefix("com.universalclipboard") else { return nil }
        return g
    }

    /// Settings shared by the app and the extension (the pasteboard count after our own
    /// last write).
    public static var shared: UserDefaults {
        let group = Bundle.main.object(forInfoDictionaryKey: "UCAppGroup") as? String ?? ""
        return UserDefaults(suiteName: group) ?? .standard
    }
}

/// The Rust core.
public final class RealCore: CoreAPI, @unchecked Sendable {
    private let core: UcCore
    private let queue = DispatchQueue(label: "uc.core")

    /// Start the core. Blocks until it is ready (about 50 ms), so call it off the main
    /// thread. `test`: a test profile on loopback with file keys (Simulator tests only).
    public static func start(deviceType: UInt8, name: String,
                             test: (profile: String, loopback: String?)? = nil,
                             stateDir: URL = AppEnv.stateDir()) async throws -> RealCore {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let c = try UcCore.start(opts: StartOptions(
                        stateDir: stateDir.path, deviceType: deviceType, name: name,
                        keychainGroup: test == nil ? AppEnv.keychainGroup() : nil,
                        test: test.map { TestOptions(profile: $0.profile, loopback: $0.loopback) }))
                    cont.resume(returning: RealCore(core: c))
                } catch let UcError.Failed(code, message) {
                    cont.resume(throwing: CoreError(code: code, message: message))
                } catch {
                    cont.resume(throwing: CoreError(code: "start", message: "\(error)"))
                }
            }
        }
    }

    private init(core: UcCore) {
        self.core = core
    }

    public func call(_ method: String, _ params: [String: any Sendable]) async throws -> Data {
        let body = try JSONSerialization.data(withJSONObject: params)
        let json = String(decoding: body, as: UTF8.self)
        return try await withCheckedThrowingContinuation { cont in
            queue.async { [core] in
                do {
                    let r = try core.call(method: method, paramsJson: json)
                    cont.resume(returning: Data(r.utf8))
                } catch let UcError.Failed(code, message) {
                    cont.resume(throwing: CoreError(code: code, message: message))
                } catch {
                    cont.resume(throwing: CoreError(code: "call", message: "\(error)"))
                }
            }
        }
    }

    public func nextEvent() async -> CoreEvent? {
        guard let s = core.nextEvent() else { return nil }
        return try? JSONDecoder().decode(CoreEvent.self, from: Data(s.utf8))
    }

    public func bonjourFound(pairing: Bool, instance: String, port: UInt16, addrs: [String]) {
        core.bonjourFound(pairing: pairing, instance: instance, port: port, addrs: addrs)
    }

    public func stop() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async { [core] in
                core.stop()
                cont.resume()
            }
        }
    }
}

// MARK: - Typed calls

public extension CoreAPI {
    func decode<T: Decodable>(_ t: T.Type, _ method: String,
                              _ params: [String: any Sendable] = [:]) async throws -> T {
        let d = try await call(method, params)
        return try JSONDecoder().decode(T.self, from: d)
    }

    func status() async throws -> Status { try await decode(Status.self, "status") }
    func devices() async throws -> [Device] { try await decode([Device].self, "devices.list") }
    func settings() async throws -> Settings { try await decode(Settings.self, "settings.get") }

    func subscribe() async throws { _ = try await call("subscribe", [:]) }

    /// Pair with the 6 digits typed on this device.
    func join(code: String, testAddrs: String? = nil) async throws -> String {
        var p: [String: any Sendable] = ["code": code, "leave_other": true]
        if let t = testAddrs { p["test_addrs"] = t }
        return try await decode(Joined.self, "pair.join", p).name
    }

    /// Pair with the QR text from the in-app scanner.
    func join(qr: String) async throws -> String {
        try await decode(Joined.self, "pair.join", ["qr": qr, "leave_other": true]).name
    }

    func setPaused(_ on: Bool) async throws {
        _ = try await call("pause.set", ["mode": on ? "forever" : "off"])
    }

    func set(_ key: String, _ value: String) async throws {
        _ = try await call("settings.set", ["key": key, "value": value])
    }

    func rename(device id: String, to name: String) async throws {
        _ = try await call("devices.rename", ["device": id, "name": name])
    }

    func remove(device id: String) async throws {
        _ = try await call("devices.remove", ["device": id])
    }

    /// "Remove this iPhone and forget everything".
    func leave() async throws {
        _ = try await call("leave", ["forget": true])
    }

    /// The app read the pasteboard: make it the latest copy.
    func share(text: String?, png: Data?) async throws -> ShareResult {
        var p: [String: any Sendable] = [:]
        if let t = text { p["text"] = t }
        if let i = png { p["png"] = i.base64EncodedString() }
        return try await decode(ShareResult.self, "clip.set", p)
    }

    /// What the core holds for the pasteboard.
    func held() async throws -> Held { try await decode(Held.self, "clip.get") }

    /// The app opened: take the group's newest clip.
    func fetch() async throws -> String {
        try await decode(FetchResult.self, "sync.fetch").outcome
    }
}

private struct Joined: Decodable { let name: String }
private struct FetchResult: Decodable { let outcome: String }
