import XCTest

/// Wherever a work is sent to the frame, a further frame can be chosen
/// (Mateusz 2026-12-20 10:49 UTC: "w różnych miejscach aplikacji są
/// odniesienia do pokazania dzieła na ramce. Jest tam też menu
/// kontekstowe."): "Pokaż na ramce" held on a work's card, and a held work
/// in a frame's line on Ramka. Screenshots go to /tmp/frame-extra-menus/.
final class ExtraFramesMenuTests: XCTestCase {
    private static let folder = "/tmp/frame-extra-menus"
    private static let entry = "Pokaż na ramce „Kuchnia”"

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
    }

    @MainActor
    func testTheCardsButtonHeld() throws {
        let app = launched("detail")
        let show = app.buttons["Pokaż na ramce"].firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 60), "no \"Pokaż na ramce\" on the work's card")
        let window = app.windows.firstMatch
        for _ in 0 ..< 6 where !show.isHittable || show.frame.maxY > window.frame.height - 140 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
            sleep(1)
        }
        sleep(2)
        shot("1-card")
        show.press(forDuration: 1.2)
        let entry = app.buttons["Pokaż po obudzeniu"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "the held button does not offer the further frame")
        sleep(1)
        shot("2-card-held")
        entry.tap()
        sleep(2)
        shot("3-card-sent")
    }

    @MainActor
    func testAWorkHeldOnRamka() throws {
        let app = launched("frames")
        let block = app.staticTexts["Kuchnia"].firstMatch
        XCTAssertTrue(block.waitForExistence(timeout: 60), "no block of the further frame on Ramka")
        sleep(4)
        shot("4-ramka")
        // A work in the further frame's own line.
        let next = app.collectionViews.element(boundBy: app.collectionViews.count - 1).cells.firstMatch
        if next.waitForExistence(timeout: 10) {
            next.press(forDuration: 1.2)
            XCTAssertTrue(
                Self.option("Pokaż teraz na ramce", in: app).waitForExistence(timeout: 10),
                "a work held in the frame's line does not offer its frame"
            )
            XCTAssertFalse(Self.option(Self.entry, in: app).exists, "the frame's own line offers its frame twice")
            for option in ["Kadruj dla tej ramki", "Usuń z kolejki"] {
                XCTAssertTrue(Self.option(option, in: app).exists, "\(option) is missing from the further frame's line")
            }
            sleep(1)
            shot("5-line-held")
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            sleep(2)
        } else {
            XCTFail("no work in the further frame's line")
        }
        // A work in the main frame's "Następne".
        let window = app.windows.firstMatch
        let first = app.collectionViews.firstMatch.cells.firstMatch
        for _ in 0 ..< 8 where !first.isHittable || first.frame.minY < 120 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
            sleep(1)
        }
        first.press(forDuration: 1.2)
        let entry = app.buttons[Self.entry].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "a work held in \"Następne\" does not offer the further frame")
        sleep(1)
        shot("6-next-held")
    }

    /// A finger put on a frame's picture scrolls the page, resting there
    /// first or not, slow or quick, and crops nothing (Mateusz 2026-12-27:
    /// "gdy palec jest nad ramka „łapie” stukanie w celu kadrowania dzieła
    /// na ramce zamiast przewijać"); a tap still crops, a swipe browses.
    @MainActor
    func testThePageScrollsFromAPicture() throws {
        let app = launched("now")
        let window = app.windows.firstMatch
        let name = app.staticTexts["Ramka 1"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 60), "no main frame on Ramka")
        sleep(5)
        let cancel = app.buttons["Anuluj"].firstMatch
        func at(_ y: CGFloat, _ x: CGFloat = 0.5) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        for (rest, speed) in [
            (0.05, XCUIGestureVelocity.slow), (0.05, .fast), (0.3, .slow), (0.7, .slow), (0.7, .fast), (1.2, .slow),
        ] {
            let before = name.frame.minY
            at(0.36).press(forDuration: rest, thenDragTo: at(0.2), withVelocity: speed, thenHoldForDuration: 0.1)
            sleep(1)
            XCTAssertFalse(cancel.exists, "the crop screen opened after \(rest) s, \(speed.rawValue)")
            if cancel.exists { cancel.tap(); sleep(1) }
            XCTAssertLessThan(name.frame.minY, before - 60, "the page stood still after \(rest) s, \(speed.rawValue)")
            for _ in 0 ..< 3 where name.frame.minY < before - 4 {
                at(0.7).press(forDuration: 0.05, thenDragTo: at(0.95))
                sleep(1)
            }
        }
        at(0.36, 0.7).press(forDuration: 0.05, thenDragTo: at(0.36, 0.25))
        sleep(2)
        shot("7-browsed")
        XCTAssertTrue(app.buttons["Pokaż na ramce"].firstMatch.waitForExistence(timeout: 5), "a swipe does not browse")
        sleep(3)
        at(0.36).tap()
        XCTAssertTrue(cancel.waitForExistence(timeout: 10), "a tap does not open the crop screen")
        shot("8-crop")
    }

    /// An entry of a held work's menu: its label goes on with the line under it.
    @MainActor
    private static func option(_ title: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func launched(_ screen: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-demoFrames", "YES", "-screen", screen]
        app.launch()
        return app
    }

    private func shot(_ name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        FileManager.default.createFile(atPath: "\(Self.folder)/\(name).png", contents: screenshot.pngRepresentation)
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
