import UIKit

/// Spike S5 Share Extension: starts the Rust core, waits until it answers, and reports time
/// and memory (log lines "S5EXT"). State folder: a short path set at build time (`S5StateDir`),
/// because the extension container path is too long for the agent's Unix socket. Loopback only.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let label = UILabel(frame: view.bounds)
        label.numberOfLines = 0
        label.accessibilityIdentifier = "s5ext"
        view.addSubview(label)
        let dir = Bundle.main.object(forInfoDictionaryKey: "S5StateDir") as? String ?? NSTemporaryDirectory() + "s5ext"
        let before = footprint()
        Thread.detachNewThread {
            setenv("UCLIP_TEST_LOOPBACK", "127.0.0.1", 1)
            let err = start(profile: "s5ext", stateDir: dir, fileKeys: true)
            var readyMs: UInt64 = 0
            var status = "no answer"
            for _ in 0..<250 {
                let r = call(method: "status", paramsJson: "{}")
                if r.contains("\"ok\"") { readyMs = elapsedMs(); status = "ok"; break }
                status = r
                Thread.sleep(forTimeInterval: 0.02)
            }
            let ready = footprint()
            Thread.sleep(forTimeInterval: 1)
            let later = footprint()
            NSLog("S5EXT start=%@ status=%@ before=%llu ready=%llu after1s=%llu ready_ms=%llu",
                  err.isEmpty ? "ok" : err, status, before, ready, later, readyMs)
            DispatchQueue.main.async {
                label.text = "status \(status), ready \(readyMs) ms, \(later / 1_048_576) MB"
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self.extensionContext?.completeRequest(returningItems: nil)
                }
            }
        }
    }
}
