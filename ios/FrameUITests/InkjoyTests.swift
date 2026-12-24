import XCTest

/// An InkJoy beside the main frame (Mateusz 2026-12-24: "Mam jeszcze ramkę
/// InkJoy. Sprawdź jak ją także dodać do naszej aplikacji."): added in
/// Konfiguracja from its account, its page and the comparison of whose dots
/// look better. Screenshots go to /tmp/frame-inkjoy/.
final class InkjoyTests: XCTestCase {
    private static let folder = "/tmp/frame-inkjoy"

    override func setUp() {
        continueAfterFailure = false
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
    }

    private func shot(_ name: String) {
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(fileURLWithPath: "\(Self.folder)/\(name).png"))
    }

    private func reach(_ element: XCUIElement, in app: XCUIApplication, swipes: Int = 12) {
        for _ in 0 ..< swipes where !(element.exists && element.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists && element.isHittable, "\(element) not reached")
    }

    func testItsPageAndTheComparison() {
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-demoFrames", "YES", "-demoInkjoy", "YES", "-demoFramesUpright", "YES", "-screen", "extra-frame",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Połączona"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["Adres dla ramki"].exists)
        shot("1-strona")
        reach(app.staticTexts["Prezentacja"], in: app)
        shot("2-harmonogram")
        let compare = app.buttons["Porównaj na ramce"]
        reach(compare, in: app)
        shot("3-barwy")
        compare.tap()
        XCTAssertTrue(app.buttons["Wróć do dzieła"].waitForExistence(timeout: 10))
        app.buttons["Prawa: Frame"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Kontrast"].waitForExistence(timeout: 5))
        sleep(5)  // the notice over the page goes
        reach(app.staticTexts["Nasycenie"], in: app)
        app.swipeUp(velocity: .slow)
        shot("4-porownanie")
    }

    func testItIsAddedFromItsAccount() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-demoFrames", "YES", "-screen", "connection", "-settingsPage", "frames"]
        app.launch()
        let model = app.buttons.matching(NSPredicate(format: "label CONTAINS 'OpenPaper L (13,3″)'")).firstMatch
        XCTAssertTrue(model.waitForExistence(timeout: 30))
        reach(model, in: app)
        model.tap()
        app.buttons["InkJoy Muse (13,3″)"].firstMatch.tap()
        let email = app.textFields["adres e-mail"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        shot("5-konto")
        reach(email, in: app)
        email.tap()
        email.typeText("ala@example.com")
        app.secureTextFields["hasło"].tap()
        app.secureTextFields["hasło"].typeText("tajne\n")  // return puts the keyboard away: it lies over the button
        // "i" is bound to the next word with a no-break space (`Typography`).
        let save = app.buttons["Zapisz i\u{00A0}sprawdź"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        reach(save, in: app)
        save.tap()
        XCTAssertTrue(app.staticTexts["Ramka na koncie"].waitForExistence(timeout: 10))
        shot("6-polaczone")
    }
}
