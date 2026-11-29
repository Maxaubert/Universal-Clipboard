// Live test: the real Rust core in the Simulator pairs with a desktop test agent on this Mac
// (loopback, fake clipboard), and a copy moves both ways through the Simulator's own
// pasteboard (never the Mac's). run-tests.sh starts the agent and passes the code through
// TEST_RUNNER_UC_CODE and TEST_RUNNER_UC_PORT; without them the test is skipped.

import XCTest

final class LiveTests: XCTestCase {
    /// iOS asks before an app reads what another app copied ("Allow Paste"): tap it, as the
    /// user does once when the paste setting is Ask.
    private func allowPaste(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for _ in 0..<10 {
            for b in [app.buttons["Allow Paste"], springboard.buttons["Allow Paste"]] where b.exists {
                b.tap()
                return
            }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    func testPairAndSyncWithADesktopAgent() throws {
        let env = ProcessInfo.processInfo.environment
        guard let code = env["UC_CODE"], let port = env["UC_PORT"] else {
            throw XCTSkip("run-tests.sh passes UC_CODE and UC_PORT")
        }
        let app = XCUIApplication()
        app.launchArguments = ["-testProfile", "live-\(env["UC_RUN"] ?? port)", "-testLoopback", "127.0.0.1",
                               "-testPairAddrs", "127.0.0.1:\(port)"]
        app.launch()
        XCTAssertTrue(app.buttons["onboarding.primary"].waitForExistence(timeout: 10))
        app.buttons["onboarding.primary"].tap()
        app.buttons["onboarding.primary"].tap()
        app.buttons["onboarding.type"].tap()
        let field = app.textFields["code.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.typeText(code)
        let added = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' is added'")).firstMatch
        XCTAssertTrue(added.waitForExistence(timeout: 25), "pairing did not finish")
        app.buttons["onboarding.primary"].tap()
        app.buttons["howto.skip"].tap()
        XCTAssertTrue(app.staticTexts["home.title"].waitForExistence(timeout: 5))

        // The user copies on the phone; the app shares it when it comes to the front.
        UIPasteboard.general.string = "from the simulator"
        let afterOurCopy = UIPasteboard.general.changeCount
        XCUIDevice.shared.press(.home)
        app.activate()
        allowPaste(app)
        // iOS 27 refuses the automatic read unless Paste from Other Apps is Allow; then the
        // app shows the system Paste button, which the user taps.
        let offer = app.staticTexts["You copied something new"]
        let paste = app.buttons.matching(NSPredicate(format: "label == 'Paste'")).firstMatch
        if offer.waitForExistence(timeout: 8) {
            XCTAssertTrue(paste.waitForExistence(timeout: 3), app.debugDescription)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "21-paste-offer"; shot.lifetime = .keepAlways; add(shot)
            paste.tap()
        }
        // run-tests.sh waits for this text on the desktop, then copies "from the mac".
        let deadline = Date().addingTimeInterval(40)
        var got = false
        while Date() < deadline && !got {
            Thread.sleep(forTimeInterval: 2)
            XCUIDevice.shared.press(.home)
            app.activate()
            let fromMac = NSPredicate(format: "label BEGINSWITH 'Text, from'")
            // The app wrote the desktop's copy to the pasteboard and shows it as the last copy.
            got = app.staticTexts.matching(fromMac).firstMatch.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(got, "the desktop's copy did not reach the Simulator")
        // The app wrote the desktop's copy to the pasteboard. iOS 27 refuses the test runner a
        // read too, so check that the pasteboard changed and holds text; the Home line above
        // ("Text, from <desktop>") shows which copy it was.
        XCTAssertGreaterThan(UIPasteboard.general.changeCount, afterOurCopy)
        XCTAssertTrue(UIPasteboard.general.hasStrings)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "20-live-home"
        a.lifetime = .keepAlways
        add(a)
    }
}
