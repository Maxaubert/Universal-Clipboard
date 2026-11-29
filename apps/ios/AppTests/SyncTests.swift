// The sync on open (plan 2.6), with a fake pasteboard and a fake core: the real pasteboard is
// never touched.

import XCTest
@testable import UcKit

final class FakePasteboard: Pasteboard {
    var changeCount = 1
    var text: String?
    var png: Data?
    var reads = 0
    var hasStrings: Bool { text != nil }
    var hasImages: Bool { png != nil }
    func readText() -> String? { reads += 1; return text }
    func readPNG() -> Data? { reads += 1; return png }
    func write(text: String?, png: Data?) { self.text = text; self.png = png; changeCount += 1 }
    func userCopies(_ t: String) { text = t; png = nil; changeCount += 1 }
}

final class FakeCore: CoreAPI, @unchecked Sendable {
    var connected = 1
    var shared: [String] = []
    var heldSeq: UInt64 = 0
    var heldText: String?
    var fetchOutcome = "already-current"
    var noMember = false

    func call(_ method: String, _ params: [String: any Sendable]) async throws -> Data {
        let v: Any
        switch method {
        case "status":
            v = ["state": "working", "text": "", "devices": 2, "connected": connected, "paused": false,
                 "this_device": "Test", "version": "0", "activity": []] as [String: Any]
        case "clip.set":
            shared.append(params["text"] as? String ?? "png")
            v = ["sent_to": connected, "no_member_online": noMember || connected == 0, "skipped": NSNull()]
        case "clip.get":
            v = ["seq": heldSeq, "text": heldText ?? NSNull(), "png": NSNull()] as [String: Any]
        case "sync.fetch":
            if fetchOutcome == "requested" { heldSeq += 1; heldText = "from the PC" }
            v = ["outcome": fetchOutcome]
        default:
            v = [:] as [String: Any]
        }
        return try JSONSerialization.data(withJSONObject: v)
    }
    func nextEvent() async -> CoreEvent? { nil }
    func bonjourFound(pairing: Bool, instance: String, port: UInt16, addrs: [String]) {}
    func stop() async {}
}

@MainActor
final class SyncTests: XCTestCase {
    private func seen() -> SeenCount {
        let d = UserDefaults(suiteName: "uc-test-\(UUID())")!
        return SeenCount(d)
    }

    func testANewLocalCopyIsShared() async {
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        s.value = pb.changeCount
        pb.userCopies("my new copy")
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, wait: 0.5)
        XCTAssertEqual(r, .shared(kind: "Text"))
        XCTAssertEqual(core.shared, ["my new copy"])
        XCTAssertEqual(s.value, pb.changeCount)
    }

    func testAnUnchangedPasteboardIsNotReadAgain() async {
        // A cold start must not send an old copy back as the newest (docs/agent.md).
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        pb.userCopies("old copy")
        s.value = pb.changeCount
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, wait: 0.5)
        XCTAssertEqual(r, .current)
        XCTAssertTrue(core.shared.isEmpty)
        XCTAssertEqual(pb.reads, 0, "no paste prompt when nothing changed")
    }

    func testTheGroupsNewestCopyIsWritten() async {
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        s.value = pb.changeCount
        core.fetchOutcome = "requested"
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, wait: 1)
        XCTAssertEqual(r, .received)
        XCTAssertEqual(pb.text, "from the PC")
        XCTAssertEqual(s.value, pb.changeCount, "our own write is not shared back next time")
        let again = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, wait: 0.3)
        XCTAssertNotEqual(again, .shared(kind: "Text"))
    }

    func testNoComputerIsSaidPlainly() async {
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        s.value = pb.changeCount
        core.connected = 0
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, wait: 0.3)
        XCTAssertEqual(r, .noComputer)
    }

    func testWords() {
        let now = Date(timeIntervalSince1970: 10_000)
        let a = Activity(kind: "text", direction: "received", device: "Max's PC", timeMs: 9_990_000)
        XCTAssertEqual(Words.copyFact(a, now: now), "Text, from Max's PC, just now")
        let b = Activity(kind: "image", direction: "sent", device: nil, timeMs: 10_000_000 - 3_600_000)
        XCTAssertEqual(Words.copyFact(b, now: now), "Image, sent, 1 hour ago")
    }
}
