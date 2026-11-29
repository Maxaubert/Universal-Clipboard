// Every screen and state with the scripted core (`-demo`), iPhone and iPad, light and dark.
// Screenshots are attached to the test result; run-tests.sh exports them to compare with the
// mockups (docs/design/ios). No network, no pasteboard.

import XCTest

final class ScreenTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private var pad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func launch(_ demo: String, startAt: String? = nil, dark: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", demo]
        if let s = startAt { app.launchArguments += ["-startAt", s] }
        if dark { app.launchArguments += ["-AppleInterfaceStyle", "Dark"] }
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.7)   // let transitions finish
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    func testFirstRun() {
        let app = launch("fresh")
        XCTAssertTrue(app.staticTexts["onboarding.title"].waitForExistence(timeout: 5))
        shot(app, "01-welcome")
        app.buttons["onboarding.primary"].tap()
        shot(app, "02-local-network")
        app.buttons["onboarding.primary"].tap()
        XCTAssertTrue(app.buttons["onboarding.type"].waitForExistence(timeout: 2))
        shot(app, "03-add-computer")
        app.buttons["onboarding.type"].tap()
        let field = app.textFields["code.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        shot(app, "04-enter-code")
        field.typeText("418207")
        XCTAssertTrue(app.staticTexts["Max's PC is added"].waitForExistence(timeout: 5))
        shot(app, "05-added")
        app.buttons["onboarding.primary"].tap()
        XCTAssertTrue(app.staticTexts["howto.title"].waitForExistence(timeout: 2))
        for i in 1...5 {
            shot(app, "06-howto-\(i)")
            app.buttons["howto.next"].tap()
        }
        XCTAssertTrue(app.staticTexts["home.title"].waitForExistence(timeout: 3))
        shot(app, "07-home-after-setup")
    }

    func testWrongCodeShakesAndSaysWhy() {
        let app = launch("wrongCode")
        app.buttons["onboarding.primary"].tap()
        app.buttons["onboarding.primary"].tap()
        app.buttons["onboarding.type"].tap()
        let field = app.textFields["code.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.typeText("123456")
        XCTAssertTrue(app.staticTexts["code.error"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["code.error"].label, "That code is not right. Check it and try again.")
        shot(app, "08-wrong-code")
    }

    func testHome() {
        let app = launch("working", startAt: "home")
        XCTAssertTrue(app.staticTexts["home.title"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["home.title"].label, "Working")
        XCTAssertTrue(app.staticTexts["Max's PC"].exists)
        shot(app, "10-home")
        app.swipeUp()
        shot(app, "11-home-settings")
        app.swipeDown()
        app.buttons["home.pause"].tap()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout: 3))
        XCTAssertEqual(app.staticTexts["home.title"].label, "Paused")
        shot(app, "12-paused")
        app.buttons["home.resume"].tap()
        XCTAssertTrue(app.buttons["home.pause"].waitForExistence(timeout: 3))
    }

    func testPasteOffer() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "working", "-startAt", "home", "-pasteOffer"]
        app.launch()
        XCTAssertTrue(app.staticTexts["You copied something new"].waitForExistence(timeout: 5))
        shot(app, "17-paste-offer")
    }

    func testHomeDark() {
        let app = launch("working", startAt: "home", dark: true)
        XCTAssertTrue(app.staticTexts["home.title"].waitForExistence(timeout: 5))
        shot(app, "13-home-dark")
    }

    func testDeviceDetail() {
        let app = launch("working", startAt: "home")
        XCTAssertTrue(app.staticTexts["Max's PC"].waitForExistence(timeout: 5))
        app.staticTexts["Max's PC"].tap()
        XCTAssertTrue(app.buttons["Remove Max's PC"].waitForExistence(timeout: 3))
        shot(app, "14-device")
    }

    func testVpnSheet() {
        let app = launch("vpn", startAt: "home")
        XCTAssertTrue(app.staticTexts["attention.title"].waitForExistence(timeout: 5))
        shot(app, "15-vpn")
    }

    func testRemoveThisPhoneAsks() {
        let app = launch("working", startAt: "home")
        XCTAssertTrue(app.staticTexts["home.title"].waitForExistence(timeout: 5))
        let leave = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remove this'")).firstMatch
        for _ in 0..<6 where !leave.isHittable { app.swipeUp() }
        leave.tap()
        XCTAssertTrue(app.buttons["Remove and forget"].waitForExistence(timeout: 3))
        shot(app, "16-remove-this")
    }
}
