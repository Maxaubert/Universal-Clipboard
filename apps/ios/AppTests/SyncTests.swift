// The sync on open (plan 2.6), with a fake pasteboard and a fake core: the real pasteboard is
// never touched.

import XCTest
@testable import UcKit

final class FakePasteboard: Pasteboard {
    var changeCount = 1
    var text: String?
    var png: Data?
    var reads = 0
    var isPrivate = false
    /// iOS refuses the read (no Allow setting).
    var refuse = false
    var hasStrings: Bool { text != nil }
    var hasImages: Bool { png != nil }
    func readText() -> String? { reads += 1; return refuse ? nil : text }
    func readPNG() -> Data? { reads += 1; return refuse ? nil : png }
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
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: HeldWriter(), wait: 0.5)
        XCTAssertEqual(r, .shared(kind: "Text"))
        XCTAssertEqual(core.shared, ["my new copy"])
        XCTAssertEqual(s.value, pb.changeCount)
    }

    func testAnUnchangedPasteboardIsNotReadAgain() async {
        // A cold start must not send an old copy back as the newest (docs/agent.md).
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        pb.userCopies("old copy")
        s.value = pb.changeCount
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: HeldWriter(), wait: 0.5)
        XCTAssertEqual(r, .current)
        XCTAssertTrue(core.shared.isEmpty)
        XCTAssertEqual(pb.reads, 0, "no paste prompt when nothing changed")
    }

    func testTheGroupsNewestCopyIsWritten() async {
        let pb = FakePasteboard(), core = FakeCore(), s = seen(), w = HeldWriter()
        s.value = pb.changeCount
        core.fetchOutcome = "requested"
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: w, wait: 1)
        XCTAssertEqual(r, .received)
        XCTAssertEqual(pb.text, "from the PC")
        XCTAssertEqual(s.value, pb.changeCount, "our own write is not shared back next time")
        core.fetchOutcome = "already-current"
        let again = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: w, wait: 0.3)
        XCTAssertEqual(again, .current, "written once")
        XCTAssertTrue(core.shared.isEmpty)
    }

    func testAClipTakenOnLinkUpIsWritten() async {
        // The core applies the members' newest clip by itself when the link comes up, so
        // fetch says already-current: the app must still write it (review of PR 56).
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        s.value = pb.changeCount
        core.heldSeq = 1
        core.heldText = "from the Mac"
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: HeldWriter(), wait: 0.5)
        XCTAssertEqual(r, .received)
        XCTAssertEqual(pb.text, "from the Mac")
    }

    func testTheFirstOpenNeverSharesWhatWasThere() async {
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        pb.userCopies("something old")
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: HeldWriter(), wait: 0.3)
        XCTAssertEqual(r, .current)
        XCTAssertTrue(core.shared.isEmpty)
        XCTAssertEqual(pb.reads, 0)
    }

    func testARefusedReadAsksOnceAndKeepsTheUsersCopy() async {
        let pb = FakePasteboard(), core = FakeCore(), s = seen(), w = HeldWriter()
        s.value = pb.changeCount
        pb.userCopies("my number")
        pb.refuse = true
        core.heldSeq = 1
        core.heldText = "older from the Mac"
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: w, wait: 0.3)
        XCTAssertEqual(r, .needsPaste)
        XCTAssertEqual(pb.reads, 1, "at most one paste prompt per open")
        XCTAssertEqual(pb.text, "my number", "the older group copy is not written over it")
        let p = await SyncOnOpen.sharePasted(core: core, pasteboard: pb, seen: s, writer: w,
                                             text: "my number", png: nil)
        XCTAssertEqual(p, .shared(kind: "Text"))
        let wrote = await w.writeIfNew(core: core, pasteboard: pb, seen: s)
        XCTAssertFalse(wrote, "the clip from before our copy is older")
    }

    func testAPrivateCopyIsNeverReadOrShared() async {
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        s.value = pb.changeCount
        pb.userCopies("a password")
        pb.isPrivate = true
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: HeldWriter(), wait: 0.3)
        XCTAssertEqual(r, .current)
        XCTAssertTrue(core.shared.isEmpty)
        XCTAssertEqual(pb.reads, 0)
    }

    func testNoComputerIsSaidPlainly() async {
        let pb = FakePasteboard(), core = FakeCore(), s = seen()
        s.value = pb.changeCount
        core.connected = 0
        let r = await SyncOnOpen.run(core: core, pasteboard: pb, seen: s, writer: HeldWriter(), wait: 0.3)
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
