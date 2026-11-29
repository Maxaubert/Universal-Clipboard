// Swift smoke test of the uc-mobile bindings on the Mac (headless, loopback, fake clipboards).
// run.sh starts a desktop test agent, opens a pairing and passes: <state dir> <code> <port>.
import Foundation

func call(_ c: UcCore, _ m: String, _ p: [String: Any] = [:]) throws -> [String: Any] {
    let d = try JSONSerialization.data(withJSONObject: p)
    let r = try c.call(method: m, paramsJson: String(decoding: d, as: UTF8.self))
    return (try? JSONSerialization.jsonObject(with: Data(r.utf8))) as? [String: Any] ?? [:]
}

let a = CommandLine.arguments
let (dir, code, port) = (a[1], a[2], a[3])
do {
    let core = try UcCore.start(opts: StartOptions(
        stateDir: dir, deviceType: 4, name: "Swift Smoke iPhone", keychainGroup: nil,
        test: TestOptions(profile: "swift-smoke", loopback: "127.0.0.1")))
    let joined = try call(core, "pair.join", ["code": code, "test_addrs": "127.0.0.1:\(port)"])
    print("joined \(joined["name"] ?? "?")")
    var up = false
    for _ in 0..<150 where !up {
        let d = try core.call(method: "devices.list", paramsJson: "{}")
        up = d.contains("\"Connected\"")
        if !up { Thread.sleep(forTimeInterval: 0.1) }
    }
    guard up else { print("FAIL no link"); exit(1) }
    let set = try call(core, "clip.set", ["text": "from swift"])
    print("clip.set \(set)")
    // Wait for the desktop's copy (run.sh copies "from the mac" after it saw ours).
    for _ in 0..<300 {
        _ = try call(core, "sync.fetch")
        let g = try call(core, "clip.get")
        if (g["text"] as? String) == "from the mac" { print("OK both ways"); core.stop(); exit(0) }
        Thread.sleep(forTimeInterval: 0.1)
    }
    print("FAIL no copy from the mac"); exit(1)
} catch {
    print("FAIL \(error)"); exit(1)
}
