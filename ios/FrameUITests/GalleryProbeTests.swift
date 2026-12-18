import XCTest

/// Galeria's ways between the whole screen and the grid, with a finger, on
/// the simulator (Mateusz 2026-11-24 17:23: "Powrót z siatki … bardzo
/// skacze. To nie wygląda dobrze"): every one of them is gone through
/// while the `gallery-probe` run of ios-screenshots.yml films the screen,
/// so each can be looked at frame by frame before a release. What the app
/// did and when (`GalleryLog`), the times of the steps here and a
/// screenshot after each go to /tmp/frame-gallery/.
final class GalleryProbeTests: XCTestCase {
    private static let folder = "/tmp/frame-gallery"

    @MainActor
    func testTheWaysBetweenTheTwoViews() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-galleryLog", "\(Self.folder)/gallery.log", "-galleryTrace", "YES",
        ]
        app.launch()
        sleep(9)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        func swipe(from: XCUICoordinate, to: XCUICoordinate) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        }
        mark(app, "started")
        shot("01-start")

        // The next work, twice, from where a thumb lies.
        for _ in 0 ..< 3 {
            swipe(from: at(0.5, 0.78), to: at(0.5, 0.35))
            sleep(2)
        }
        mark(app, "three swipes up")
        shot("02-fourth-work")

        // A swipe down from the lower part: the work before.
        swipe(from: at(0.5, 0.62), to: at(0.5, 0.92))
        sleep(2)
        mark(app, "swipe down, low: the work before")
        shot("03-work-before")

        // A swipe down from the upper part: the grid.
        swipe(from: at(0.5, 0.14), to: at(0.5, 0.44))
        sleep(3)
        mark(app, "swipe down, high: the grid")
        shot("04-grid")

        // A tile tapped: that work.
        at(0.83, 0.5).tap()
        sleep(3)
        mark(app, "tile tapped")
        shot("05-from-a-tile")

        // Two fingers drawn together: the grid.
        window.pinch(withScale: 0.45, velocity: -1.2)
        sleep(3)
        mark(app, "pinched in")
        shot("06-grid-by-pinch")

        // Two fingers spread on a tile: that work.
        window.pinch(withScale: 2.6, velocity: 2)
        sleep(3)
        mark(app, "spread")
        shot("07-from-a-spread")

        // A finger drawn down slowly from the upper part, all the way, and
        // left lying: the work follows it evenly into its tile, and the
        // grid is there under it (Mateusz 2026-11-25: the work stopped
        // half way and waited for the finger to lift; then, going the
        // rest by itself from there: "w połowie „wskakuje”").
        mark(app, "slow drag down begins")
        at(0.5, 0.14).press(forDuration: 0.05, thenDragTo: at(0.5, 0.58), withVelocity: .slow, thenHoldForDuration: 1.2)
        sleep(2)
        mark(app, "drawn down and held: the grid")
        shot("07b-grid-under-the-finger")
        at(0.5, 0.5).tap()
        sleep(3)
        mark(app, "tile tapped again")

        // Half the way, held there, then let go: it waits under the finger
        // and goes on to the grid when the finger lifts.
        mark(app, "half drag down begins")
        at(0.5, 0.14).press(forDuration: 0.05, thenDragTo: at(0.5, 0.32), withVelocity: .slow, thenHoldForDuration: 1.2)
        sleep(2)
        mark(app, "drawn half way, held, let go: the grid")
        shot("07c-grid-after-half-a-drag")
        at(0.5, 0.5).tap()
        sleep(3)
        mark(app, "tile tapped a third time")

        // From the left edge rightward: the grid (no button for it now).
        at(0.01, 0.5).press(forDuration: 0.05, thenDragTo: at(0.6, 0.5), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(3)
        mark(app, "swiped from the left edge: the grid")
        shot("07e-grid-from-the-left-edge")
        at(0.5, 0.5).tap()
        sleep(3)
        mark(app, "tile tapped a fourth time")

        // Held: the whole work while the finger lies.
        mark(app, "hold begins")
        at(0.5, 0.55).press(forDuration: 2.2)
        sleep(2)
        mark(app, "held and let go")
        shot("08-after-the-hold")

        // Held as soon as a work is come to, while it still draws back
        // and drifts: the press leaves that as it is (Mateusz 2026-11-25
        // 18:08: "przy przytrzymaniu palca najpierw szuka środka a potem
        // zmniejsza"; the log's "under the finger" lines, frame by frame).
        swipe(from: at(0.5, 0.78), to: at(0.5, 0.35))
        mark(app, "hold at once begins")
        at(0.5, 0.55).press(forDuration: 1.6)
        sleep(2)
        mark(app, "held at once and let go")
        shot("08b-after-the-hold-at-once")

        // Held and drawn up: the card.
        mark(app, "hold and pull begin")
        at(0.5, 0.6).press(forDuration: 1.2, thenDragTo: at(0.5, 0.42), withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(4)
        mark(app, "pulled up: the card")
        shot("09-card")
        let back = app.buttons["Wróć"].firstMatch
        if back.waitForExistence(timeout: 5) {
            back.tap()
        } else {
            mark(app, "no back button on the card")
        }
        sleep(3)
        mark(app, "back from the card")
        shot("10-back-from-the-card")

        // The card again, and drawn down by its work: back to the whole
        // work under the finger, and to the page once it lifts (Mateusz
        // 2026-11-25 18:12).
        mark(app, "hold and pull begin again")
        at(0.5, 0.6).press(forDuration: 1.2, thenDragTo: at(0.5, 0.42), withVelocity: .slow, thenHoldForDuration: 0.4)
        sleep(4)
        mark(app, "pulled up again: the card")
        mark(app, "card drawn down begins")
        at(0.5, 0.3).press(forDuration: 0.05, thenDragTo: at(0.5, 0.6), withVelocity: .slow, thenHoldForDuration: 1.0)
        sleep(3)
        if back.exists {
            // Not by its work: by the blank beside its artist, then.
            mark(app, "the card stayed; drawn down beside its head")
            at(0.85, 0.64).press(forDuration: 0.05, thenDragTo: at(0.85, 0.89), withVelocity: .slow, thenHoldForDuration: 1.0)
            sleep(3)
        }
        mark(app, back.exists ? "the card stayed again" : "card drawn down and let go: the page")
        shot("10b-back-by-drawing-the-card-down")

        // A quick run of swipes: the grid, the wall flowing on.
        mark(app, "quick swipes begin")
        for _ in 0 ..< 10 {
            swipe(from: at(0.5, 0.8), to: at(0.5, 0.3))
        }
        sleep(4)
        mark(app, "quick swipes done")
        shot("11-after-quick-swipes")
    }

    /// Whole works (Konfiguracja's "Całe dzieło", Mateusz 2026-12-11): each
    /// work whole on its ground, swiped through, held into its card, and
    /// the ways into the grid of columns and out of it, by every way.
    @MainActor
    func testTheWholeWorksWays() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-galleryLog", "\(Self.folder)/gallery-whole.log", "-galleryTrace", "YES",
            "-gallery.whole", "YES",
        ]
        app.launch()
        sleep(9)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        func swipe(from: XCUICoordinate, to: XCUICoordinate) {
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
        }
        mark(app, "whole: started")
        shot("whole-01-start")
        for _ in 0 ..< 2 {
            swipe(from: at(0.5, 0.78), to: at(0.5, 0.35))
            sleep(2)
        }
        mark(app, "whole: two swipes up")
        shot("whole-02-third-work")

        // Slowly, half way and held: the two grounds flowing into each other.
        at(0.5, 0.75).press(forDuration: 0.05, thenDragTo: at(0.5, 0.45), withVelocity: .slow, thenHoldForDuration: 0.8)
        sleep(2)
        mark(app, "whole: slow swipe")
        shot("whole-03-slow-swipe")

        swipe(from: at(0.5, 0.14), to: at(0.5, 0.44))
        sleep(3)
        mark(app, "whole: swipe down, high: the grid")
        shot("whole-04-grid")
        at(0.5, 0.5).tap()
        sleep(3)
        mark(app, "whole: tile tapped")
        shot("whole-05-from-a-tile")

        window.pinch(withScale: 0.45, velocity: -1.2)
        sleep(3)
        mark(app, "whole: pinched in")
        shot("whole-06-grid-by-pinch")
        window.pinch(withScale: 2.6, velocity: 2)
        sleep(3)
        mark(app, "whole: spread")
        shot("whole-07-from-a-spread")

        at(0.5, 0.14).press(forDuration: 0.05, thenDragTo: at(0.5, 0.58), withVelocity: .slow, thenHoldForDuration: 1.2)
        sleep(2)
        mark(app, "whole: drawn down and held: the grid")
        shot("whole-08-grid-under-the-finger")
        at(0.17, 0.5).tap()
        sleep(3)
        mark(app, "whole: tile tapped again")

        at(0.01, 0.5).press(forDuration: 0.05, thenDragTo: at(0.6, 0.5), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(3)
        mark(app, "whole: swiped from the left edge: the grid")
        shot("whole-09-grid-from-the-left-edge")
        at(0.83, 0.5).tap()
        sleep(3)
        mark(app, "whole: tile tapped a third time")

        // Held: straight into its card.
        mark(app, "whole: hold begins")
        at(0.5, 0.45).press(forDuration: 1.4)
        sleep(4)
        mark(app, "whole: held: the card")
        shot("whole-10-card")
        let back = app.buttons["Wróć"].firstMatch
        if back.waitForExistence(timeout: 5) {
            back.tap()
        } else {
            mark(app, "whole: no back button on the card")
        }
        sleep(3)
        mark(app, "whole: back from the card")
        shot("whole-11-back-from-the-card")

        mark(app, "whole: quick swipes begin")
        for _ in 0 ..< 10 {
            swipe(from: at(0.5, 0.8), to: at(0.5, 0.3))
        }
        sleep(4)
        mark(app, "whole: quick swipes done")
        shot("whole-12-after-quick-swipes")
    }

    /// Whole works while the phone turns (Mateusz 2026-12-12: "Zajmij się
    /// obrotem i poziomem"): a page on its side and upright again, the
    /// columns on their side, the way between the two there.
    @MainActor
    func testTheWholeWorksTurns() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-galleryLog", "\(Self.folder)/gallery-whole-turn.log",
            "-galleryTrace", "YES", "-gallery.whole", "YES",
        ]
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        app.launch()
        sleep(9)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        func up() {
            at(0.5, 0.78).press(forDuration: 0.05, thenDragTo: at(0.5, 0.3), withVelocity: .fast, thenHoldForDuration: 0)
            sleep(2)
        }
        up()
        up()
        mark(app, "whole turn: upright")
        shot("wturn-01-upright")
        device.orientation = .landscapeLeft
        sleep(3)
        mark(app, "whole turn: on its side")
        shot("wturn-02-on-its-side")
        for n in 0 ..< 4 {
            up()
            shot("wturn-03-next-on-its-side-\(n)")
        }
        mark(app, "whole turn: swiped on its side")
        device.orientation = .portrait
        sleep(3)
        mark(app, "whole turn: upright again")
        shot("wturn-04-upright-again")
        device.orientation = .landscapeLeft
        sleep(3)

        // The grid on its side: five columns.
        at(0.5, 0.1).press(forDuration: 0.05, thenDragTo: at(0.5, 0.7), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(3)
        mark(app, "whole turn: the grid on its side")
        shot("wturn-05-grid-on-its-side")
        at(0.5, 0.8).press(forDuration: 0.05, thenDragTo: at(0.5, 0.2), withVelocity: .slow, thenHoldForDuration: 0.2)
        sleep(2)
        mark(app, "whole turn: the grid scrolled on its side")
        shot("wturn-06-grid-scrolled-on-its-side")
        device.orientation = .portrait
        sleep(3)
        mark(app, "whole turn: the grid upright")
        shot("wturn-07-grid-upright")
        device.orientation = .landscapeLeft
        sleep(3)
        mark(app, "whole turn: the grid on its side again")
        shot("wturn-08-grid-on-its-side-again")
        at(0.5, 0.5).tap()
        sleep(3)
        mark(app, "whole turn: a tile tapped on its side")
        shot("wturn-09-from-a-tile-on-its-side")
        window.pinch(withScale: 0.45, velocity: -1.2)
        sleep(3)
        mark(app, "whole turn: pinched in on its side")
        shot("wturn-10-grid-by-pinch-on-its-side")
        at(0.3, 0.5).tap()
        sleep(3)
        mark(app, "whole turn: another tile on its side")
        shot("wturn-11-another-on-its-side")
        // Held: its card, on its side.
        at(0.6, 0.5).press(forDuration: 1.4)
        sleep(4)
        mark(app, "whole turn: held on its side: the card")
        shot("wturn-12-card-on-its-side")
        let back = app.buttons["Wróć"].firstMatch
        if back.waitForExistence(timeout: 5) { back.tap() } else { mark(app, "whole turn: no back button") }
        sleep(3)
        device.orientation = .portrait
        sleep(3)
        mark(app, "whole turn: upright at the end")
        shot("wturn-13-upright-at-the-end")
    }

    /// The owner's joke among whole works: the film as the next whole
    /// work, on a ground of its own, played and left.
    @MainActor
    func testTheWholeWorksJoke() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-galleryLog", "\(Self.folder)/gallery-whole-joke.log",
            "-galleryTrace", "YES", "-gallery.whole", "YES", "-galleryJoke", "3",
        ]
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        app.launch()
        sleep(9)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        func up() {
            at(0.5, 0.78).press(forDuration: 0.05, thenDragTo: at(0.5, 0.3), withVelocity: .fast, thenHoldForDuration: 0)
        }
        for n in 0 ..< 4 {
            up()
            sleep(2)
            shot("wjoke-01-swipe-\(n)")
        }
        // The film, if it has come: tried to be swiped past and held.
        up()
        sleep(1)
        at(0.5, 0.5).press(forDuration: 1.2)
        mark(app, "whole joke: swiped and held while it plays")
        shot("wjoke-02-playing")
        sleep(12)
        mark(app, "whole joke: after its end")
        shot("wjoke-03-over")
        device.orientation = .landscapeLeft
        sleep(3)
        shot("wjoke-04-over-on-its-side")
        device.orientation = .portrait
        sleep(3)
        up()
        sleep(2)
        mark(app, "whole joke: swiped on")
        shot("wjoke-05-next")
        at(0.5, 0.3).press(forDuration: 0.05, thenDragTo: at(0.5, 0.78), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(2)
        mark(app, "whole joke: back to its page")
        shot("wjoke-06-back")
    }

    /// The gesture hints among whole works: the owner's test plays each.
    @MainActor
    func testTheWholeWorksHints() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-galleryLog", "\(Self.folder)/gallery-whole-hints.log",
            "-gallery.whole", "YES", "-galleryTipsTest", "YES", "-galleryTipsAnew", "YES",
        ]
        app.launch()
        sleep(6)
        for n in 0 ..< 16 {
            shot(String(format: "whints-%02d", n))
            sleep(2)
        }
    }

    /// The choice between the two ways with a work, asked at Galeria's
    /// first coming (`GalleryChoice`; `-galleryChoice YES` asks the demo).
    /// It ends as it began, on the whole screen: what is chosen is kept
    /// on the simulator, and the other probes go by it.
    @MainActor
    func testTheChoice() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-galleryChoice", "YES",
            "-galleryLog", "\(Self.folder)/gallery-choice.log",
        ]
        app.launch()
        XCTAssertTrue(app.buttons["Gotowe"].waitForExistence(timeout: 20))
        sleep(2)
        shot("choice-01-asked")
        app.buttons["Całe dzieło"].tap()
        sleep(1)
        shot("choice-02-whole")
        XCTAssertTrue(app.buttons["Całe dzieło"].isSelected)
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        shot("choice-03-on-its-side")
        XCUIDevice.shared.orientation = .portrait
        sleep(2)
        // Whole works chosen: Galeria changes its way under the page
        // going away, looked at frame by frame.
        app.buttons["Gotowe"].tap()
        for n in 0 ..< 14 { shot(String(format: "choice-04-whole-%02d", n)) }
        sleep(2)
        shot("choice-05-gallery-whole")
        XCTAssertFalse(app.buttons["Gotowe"].exists)
        // Asked again and back on the whole screen, for the other probes.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Gotowe"].waitForExistence(timeout: 20))
        sleep(2)
        shot("choice-06-asked-again")
        XCTAssertTrue(app.buttons["Całe dzieło"].isSelected)
        app.buttons["Pełny ekran"].tap()
        sleep(1)
        app.buttons["Gotowe"].tap()
        sleep(3)
        shot("choice-07-gallery")
        XCTAssertFalse(app.buttons["Gotowe"].exists)
        sleep(7)
        shot("choice-08-gallery-later")
    }

    /// The choice waits for Galeria: started on another tab (as a
    /// notification's page opens the app) nothing is asked there, and it
    /// is asked once Galeria comes.
    @MainActor
    func testTheChoiceWaitsForGaleria() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-screen", "discover", "-galleryChoice", "YES"]
        app.launch()
        sleep(6)
        shot("choice-waits-01-elsewhere")
        XCTAssertFalse(app.buttons["Gotowe"].exists)
        app.tabBars.buttons["Galeria"].tap()
        XCTAssertTrue(app.buttons["Gotowe"].waitForExistence(timeout: 20))
        sleep(1)
        shot("choice-waits-02-asked")
        app.buttons["Pełny ekran"].tap()
        app.buttons["Gotowe"].tap()
        sleep(3)
        shot("choice-waits-03-gallery")
        // Not asked again on coming back.
        app.swipeLeft()
        sleep(2)
        if app.tabBars.buttons["Galeria"].exists { app.tabBars.buttons["Galeria"].tap() }
        sleep(4)
        shot("choice-waits-04-back")
        XCTAssertFalse(app.buttons["Gotowe"].exists)
    }

    /// The way into Galeria from another tab, the first time after the
    /// app's start (Mateusz 2026-12-18: "Gdy wchodzę do galerii za
    /// pierwszym razem, to coś sypie się widok"): from Odkrywaj and from
    /// a work's card, cut works and whole ones. Looked at on film.
    @MainActor
    func testTheFirstWayIn() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let runs: [(String, String, [String])] = [
            ("cut", "discover", []), ("whole", "discover", ["-gallery.whole", "YES"]),
            ("card-cut", "detail", []), ("card-whole", "detail", ["-gallery.whole", "YES"]),
        ]
        for (name, screen, extra) in runs {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", screen, "-galleryLog", "\(Self.folder)/gallery-way-in-\(name).log",
                // In the dark, as his phone is.
                "-AppleInterfaceStyle", "Dark",
            ] + extra
            app.launch()
            sleep(5)
            mark(app, "way in \(name): before")
            shot("way-in-\(name)-01-before")
            app.tabBars.buttons["Galeria"].tap()
            mark(app, "way in \(name): tapped")
            sleep(3)
            shot("way-in-\(name)-02-gallery")
            // And a second time, Galeria made already.
            app.swipeLeft()
            sleep(2)
            if app.tabBars.buttons["Galeria"].exists {
                app.tabBars.buttons["Galeria"].tap()
                mark(app, "way in \(name): tapped again")
            }
            sleep(3)
            app.terminate()
        }
    }

    /// The same run of swipes made by the app itself (`-gallerySweep`),
    /// each a quarter of a second: the test's finger waits for the app to
    /// rest between swipes and may be too slow for a quick run.
    @MainActor
    func testTheSweepByItself() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-gallerySweep", "YES",
            "-galleryLog", "\(Self.folder)/gallery-sweep.log", "-galleryTrace", "YES",
        ]
        app.launch()
        mark(app, "sweep: launched")
        sleep(14)
        mark(app, "sweep: done")
        shot("12-sweep-by-itself")
        // A tile tapped while nothing moves any more.
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        sleep(3)
        mark(app, "sweep: tile tapped")
        shot("13-from-the-sweep")
    }

    /// Thumbnails of another shape than their full pictures (`-galleryStale`,
    /// as one kept from before its work was cut down): the full picture
    /// fades in as itself over the one looked at, and the works coming are
    /// whole before they are seen (Mateusz 2026-11-25: "przeskok, jakby
    /// dzieło zmieniało proporcje i zoom").
    @MainActor
    func testAThumbnailOfAnotherShape() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-galleryStale", "YES",
            "-galleryLog", "\(Self.folder)/gallery-stale.log", "-galleryTrace", "YES",
        ]
        app.launch()
        mark(app, "stale: launched")
        sleep(7)
        shot("14-stale-first")
        let window = app.windows.firstMatch
        for _ in 0 ..< 3 {
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
                .press(
                    forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
                    withVelocity: .fast, thenHoldForDuration: 0
                )
            sleep(3)
        }
        mark(app, "stale: three swipes up")
        shot("15-stale-fourth")
    }

    /// A swipe to the left on a work: Galeria goes off that way and
    /// Odkrywaj comes in after it (Mateusz 2026-11-26 00:16). A swipe up
    /// first, and one to the right after it, which do not.
    @MainActor
    func testTheSwipeOutToDiscover() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery",
            "-galleryLog", "\(Self.folder)/gallery-out.log", "-galleryTrace", "YES",
        ]
        app.launch()
        mark(app, "out: launched")
        sleep(9)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        at(0.5, 0.78).press(forDuration: 0.05, thenDragTo: at(0.5, 0.35), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(2)
        at(0.2, 0.5).press(forDuration: 0.05, thenDragTo: at(0.8, 0.5), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(2)
        mark(app, "out: swiped up, then to the right: still Galeria")
        shot("16-before-the-swipe-out")
        mark(app, "out: swipe to the left begins")
        at(0.85, 0.5).press(forDuration: 0.05, thenDragTo: at(0.25, 0.52), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(3)
        mark(app, "out: swiped to the left: Odkrywaj")
        shot("17-discover-by-the-swipe")
    }

    /// The phone turned and back (Mateusz 2026-12-02: Galeria on its side,
    /// the works cut to the wide screen, the grid of wide tiles): the work
    /// shown stays, on the pages and in the grid, and another tab stands
    /// the app upright again.
    @MainActor
    func testTheTurns() throws { turns(everywhere: false) }

    /// The same with the whole app turning (Mateusz 2026-12-03 15:00: "w
    /// 515 zawiesza się pozioma galeria - aplikacja się crashuje"): its
    /// shots begin with "e", and every step notes how long the app took to
    /// go idle.
    func testTheTurnsEverywhere() throws { turns(everywhere: true) }

    private func turns(everywhere: Bool) {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        let log = everywhere ? "gallery-turn-everywhere.log" : "gallery-turn.log"
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery",
            "-galleryLog", "\(Self.folder)/\(log)", "-galleryTrace", "YES",
            "-turnEverywhere", everywhere ? "YES" : "NO",
        ]
        let p = everywhere ? "e" : ""
        func mark(_ app: XCUIApplication, _ what: String) {
            let start = Date()
            _ = app.tabBars.firstMatch.exists
            let idle = Date().timeIntervalSince(start)
            self.mark(app, String(format: "%@%@, idle after %.1f s, app %@", p, what, idle, app.state == .runningForeground ? "running" : "NOT RUNNING"))
        }
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        app.launch()
        mark(app, "turn: launched")
        sleep(9)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        func up() {
            at(0.5, 0.78).press(forDuration: 0.05, thenDragTo: at(0.5, 0.3), withVelocity: .fast, thenHoldForDuration: 0)
            sleep(2)
        }
        up()
        shot("\(p)20-upright")
        mark(app, "turn: to the left begins")
        device.orientation = .landscapeLeft
        sleep(3)
        mark(app, "turn: on its side")
        shot("\(p)21-on-its-side")
        away(app, "\(p)turn: the whole work on its side")
        up()
        mark(app, "turn: swiped up on its side")
        shot("\(p)22-next-on-its-side")
        at(0.5, 0.5).press(forDuration: 1.6)
        sleep(1)
        mark(app, "turn: held on its side")
        shot("\(p)23-held-on-its-side")
        // The card on its side: two columns, the work at the left.
        at(0.5, 0.5).press(forDuration: 1.2, thenDragTo: at(0.5, 0.05), withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(3)
        mark(app, "turn: the card on its side")
        shot("\(p)23b-card-on-its-side")
        away(app, "\(p)turn: the card on its side")
        at(0.75, 0.8).press(forDuration: 0.05, thenDragTo: at(0.75, 0.3), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(2)
        mark(app, "turn: the card scrolled on its side")
        shot("\(p)23c-card-scrolled-on-its-side")
        // The work on the whole screen from the card, turning with it.
        at(0.25, 0.35).tap()
        sleep(3)
        mark(app, "turn: the whole screen on its side")
        shot("\(p)23f-viewer-on-its-side")
        device.orientation = .portrait
        sleep(3)
        mark(app, "turn: the whole screen upright")
        shot("\(p)23g-viewer-upright")
        device.orientation = .landscapeLeft
        sleep(3)
        let shut = app.buttons["Zamknij"]
        if shut.exists { shut.tap() } else { mark(app, "turn: no way out of the whole screen") }
        sleep(3)
        mark(app, "turn: back on the card from the whole screen")
        device.orientation = .portrait
        sleep(3)
        mark(app, "turn: the card upright")
        shot("\(p)23d-card-upright")
        device.orientation = .landscapeLeft
        sleep(3)
        let back = app.navigationBars.buttons["Wróć"]
        if back.exists { back.tap() } else { mark(app, "turn: no way back from the card") }
        sleep(3)
        mark(app, "turn: back from the card on its side")
        shot("\(p)23e-back-on-its-side")
        at(0.5, 0.14).press(forDuration: 0.05, thenDragTo: at(0.5, 0.6), withVelocity: .fast, thenHoldForDuration: 0)
        sleep(3)
        mark(app, "turn: the grid on its side")
        shot("\(p)24-grid-on-its-side")
        // Scrolled down a few rows first: turned, the same works stay.
        at(0.5, 0.75).press(forDuration: 0.05, thenDragTo: at(0.5, 0.25), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(2)
        mark(app, "turn: the grid scrolled on its side")
        shot("\(p)24b-grid-scrolled-on-its-side")
        away(app, "\(p)turn: the grid on its side")
        device.orientation = .portrait
        sleep(3)
        mark(app, "turn: the grid upright")
        shot("\(p)25-grid-upright")
        device.orientation = .landscapeRight
        sleep(3)
        mark(app, "turn: the grid on its other side")
        shot("\(p)26-grid-other-side")
        at(0.5, 0.3).tap()
        sleep(3)
        mark(app, "turn: a tile on its side")
        shot("\(p)27-from-a-tile-on-its-side")
        device.orientation = .portrait
        sleep(3)
        mark(app, "turn: upright again")
        shot("\(p)28-upright-again")
        device.orientation = .landscapeLeft
        sleep(2)
        window.pinch(withScale: 0.45, velocity: -1.2)
        sleep(3)
        mark(app, "turn: the grid by a pinch, on its side")
        let discover = app.tabBars.buttons["Odkrywaj"]
        if discover.exists { discover.tap() }
        sleep(3)
        mark(app, "turn: Odkrywaj, upright")
        shot("\(p)29-discover-upright")
    }

    /// Every tab on its side (Mateusz 2026-12-03 08:34: "spróbujmy
    /// wprowadzić go w całej aplikacji"): each page, scrolled, a card
    /// opened from Odkrywaj and closed again, the way back filmed.
    func testTheTabsOnTheirSide() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-galleryLog", "\(Self.folder)/gallery-tabs.log",
            "-turnEverywhere", "YES",
        ]
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        app.launch()
        sleep(8)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        func scroll() {
            at(0.6, 0.8).press(forDuration: 0.05, thenDragTo: at(0.6, 0.25), withVelocity: .fast, thenHoldForDuration: 0)
            sleep(2)
        }
        // Back to the grid, where the tab bar is.
        window.pinch(withScale: 0.45, velocity: -1.2)
        sleep(3)
        for (n, name) in ["Odkrywaj", "Playlisty", "Ramka", "Szukaj"].enumerated() {
            device.orientation = .portrait
            sleep(2)
            let button = app.tabBars.buttons[name]
            if button.exists { button.tap() } else { mark(app, "tabs: no \(name)") }
            sleep(3)
            device.orientation = .landscapeLeft
            sleep(3)
            mark(app, "tabs: \(name) on its side")
            shot("t\(n)a-\(name)-on-its-side")
            scroll()
            mark(app, "tabs: \(name) scrolled on its side")
            shot("t\(n)b-\(name)-scrolled")
            away(app, "tabs: \(name) on its side")
            if name == "Odkrywaj" {
                // A card from here on its side, and back.
                at(0.3, 0.5).tap()
                sleep(3)
                mark(app, "tabs: a card from Odkrywaj on its side")
                shot("t\(n)c-card-from-odkrywaj")
                let back = app.navigationBars.buttons.firstMatch
                if back.exists { back.tap() } else { at(0.02, 0.5).press(forDuration: 0.05, thenDragTo: at(0.9, 0.5)) }
                sleep(3)
                mark(app, "tabs: back on Odkrywaj on its side")
                shot("t\(n)d-back-on-odkrywaj")
            }
            if name == "Playlisty" {
                // A playlist's inside, four columns wide: its tile, not a
                // place on the screen (run 17 tapped between the tiles).
                // On the screen by its frame: asked whether it is hittable,
                // a cell scrolled away failed the test (run 18).
                // Its top in sight under the bar, the rest may run below.
                // A playlist is a button as big as its cover (run 22: the
                // first cell found opened nothing).
                let room = window.frame
                let inSight: (XCUIElement) -> Bool = {
                    $0.frame.minY > room.minY + 60 && $0.frame.minY < room.maxY - 120
                }
                let covers = app.buttons.allElementsBoundByIndex.filter {
                    $0.frame.height > 80 && $0.frame.width > 80 && inSight($0)
                }
                let tiles = covers.isEmpty ? app.collectionViews.cells.allElementsBoundByIndex.filter(inSight) : covers
                let aim = tiles.first.map { String(describing: $0.frame) + " " + $0.label } ?? "a place"
                mark(app, "tabs: \(covers.count) covers in sight, tapping \(aim)")
                if let tile = tiles.first {
                    tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
                } else {
                    at(0.3, 0.45).tap()
                }
                sleep(3)
                mark(app, "tabs: a playlist's inside on its side")
                shot("t\(n)c-playlist-inside")
                let back = app.navigationBars.buttons.firstMatch
                if back.exists { back.tap() }
                sleep(2)
            }
            if name == "Szukaj" {
                // Where the field is on its side, typed into, and a group open.
                let field = app.searchFields.firstMatch
                mark(app, "tabs: Szukaj's field \(field.exists ? "\(field.frame)" : "missing")")
                if field.exists {
                    field.tap()
                    sleep(1)
                    field.typeText("hoku")
                    sleep(3)
                    mark(app, "tabs: Szukaj typed, field \(field.frame)")
                    shot("t\(n)c-szukaj-typed")
                    // Searched: the keyboard away, the results on its side
                    // (run 22: a tap on the page left the keyboard up).
                    field.typeText("\n")
                    sleep(4)
                    mark(app, "tabs: Szukaj searched, keyboard \(app.keyboards.firstMatch.exists ? "up" : "away")")
                    shot("t\(n)c2-szukaj-results")
                    // Four columns scrolled: the groups' row goes, as upright.
                    at(0.5, 0.6).press(forDuration: 0.05, thenDragTo: at(0.5, 0.3))
                    sleep(1)
                    mark(app, "tabs: Szukaj scrolled on its side")
                    shot("t\(n)c3-szukaj-scrolled")
                    at(0.5, 0.3).press(forDuration: 0.05, thenDragTo: at(0.5, 0.75))
                    sleep(2)
                }
                // The groups in one row: an open one over its button's half.
                for (group, slug) in [("Kolor", "d-szukaj-kolor"), ("Epoka", "e-szukaj-epoka")] {
                    let button = app.buttons[group]
                    mark(app, "tabs: \(group) \(button.exists ? "\(button.frame)" : "missing")")
                    guard button.exists else { continue }
                    button.tap()
                    sleep(2)
                    mark(app, "tabs: \(group) open on its side")
                    shot("t\(n)\(slug)")
                    // On its side the panel covers the row and nearly the
                    // whole page: its own "Gotowe" closes it.
                    let done = app.buttons["Gotowe"]
                    if done.exists { done.tap() } else { at(0.5, 0.25).tap() }
                    sleep(2)
                    mark(app, "tabs: \(group) closed, \(app.buttons["Gotowe"].exists ? "STILL OPEN" : "gone")")
                }
                // The field's X on its side: the words and the keyboard go
                // (in a playlist it only took the focus for a moment).
                let words = app.searchFields.firstMatch
                if words.exists {
                    words.tap()
                    sleep(1)
                    let near = app.buttons.allElementsBoundByIndex.filter {
                        abs($0.frame.midY - words.frame.midY) < 40 && $0.frame.minX >= words.frame.maxX - 4
                    }
                    let close = near.max { $0.frame.minX < $1.frame.minX }
                    mark(app, "tabs: Szukaj's X \(close.map { "'\($0.label)' \($0.frame)" } ?? "missing")")
                    close?.tap()
                    sleep(2)
                    let value = (app.searchFields.firstMatch.value as? String) ?? ""
                    mark(app, "tabs: Szukaj after its X, field '\(value)', keyboard \(app.keyboards.firstMatch.exists ? "STILL UP" : "away")")
                    shot("t\(n)f-szukaj-closed")
                }
            }
        }
        device.orientation = .portrait
        sleep(3)
        mark(app, "tabs: upright again")
        shot("t9-upright-again")
    }

    /// Ramka on its side (runs 17–21: with "Następna zmiana" an item of
    /// the bar, never idle): how long a query waits for the app to go
    /// idle, before and after a scroll; the scroll view's top inset in
    /// gallery-ramka.log.
    func testRamkaOnItsSide() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        // "economy": the frame asleep in the economy mode, as his was when
        // Ramka stopped answering on its side (Mateusz 2026-12-03 19:12);
        // "upright": his frame hangs upright, the demo's lies on its side.
        for line in ["once", "economy", "upright", "upright-economy"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", "now", "-turnEverywhere", "YES", "-galleryLog", "\(Self.folder)/gallery-ramka.log",
            ] + (line.hasSuffix("economy") ? ["-demoPower", "economy"] : [])
                + (line.hasPrefix("upright") ? ["-demoOrientation", "portrait"] : [])
            device.orientation = .portrait
            app.launch()
            sleep(6)
            device.orientation = .landscapeLeft
            sleep(3)
            let window = app.windows.firstMatch
            func waited(_ step: String) {
                let start = Date()
                _ = app.tabBars.firstMatch.exists
                mark(app, String(format: "ramka %@: %@, idle after %.1f s", line, step, Date().timeIntervalSince(start)))
            }
            waited("on its side")
            shot("r-\(line)-a")
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.75))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.3)),
                       withVelocity: .fast, thenHoldForDuration: 0)
            sleep(2)
            waited("scrolled")
            shot("r-\(line)-b")
            device.orientation = .portrait
            sleep(2)
            app.terminate()
        }
    }

    /// Szukaj tapped on its side (Mateusz 2026-12-03 21:33, 1.145.522:
    /// "Szukaj - pasek jest na dole a nie na górze?"; 21:55, 1.145.523: the
    /// field stayed at the top when turned upright again, "grupy podjadą do
    /// samej góry ekranu?"): the system's search tab, its field where the
    /// system puts it (the app's log says where, `SearchFieldPlace`),
    /// searched, its X, turned upright and back; the groups' panels; with
    /// `-searchOnSide below` the groups at the very top as the phone has
    /// them; Playlisty's "Teraz prezentowane" from the top, tapped there;
    /// the way into a theme from Odkrywaj, timed (`-pushTheme`).
    func testSzukajTappedOnItsSide() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        // Two simulators, one folder: the shots say which.
        let model = ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"] ?? ""
        let tag = model.contains("Max") ? "max" : "pro"
        mark(XCUIApplication(), "q: on \(model)")
        for way in ["system", "below"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", "discover", "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-szukaj-\(tag).log",
            ] + (way == "below" ? ["-searchOnSide", "below"] : [])
            device.orientation = .portrait
            app.launch()
            sleep(6)
            device.orientation = .landscapeLeft
            sleep(3)
            let window = app.windows.firstMatch
            func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
                window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
            }
            func tabs() -> [XCUIElement] {
                app.tabBars.buttons.allElementsBoundByIndex
                    .filter { $0.exists && $0.frame.width > 0 }
                    .sorted { $0.frame.minX < $1.frame.minX }
            }
            // Where the field is, if there is one (upright after a turn the
            // system once left none).
            func fieldAt() -> String {
                let fields = app.searchFields.allElementsBoundByIndex.filter(\.exists)
                return fields.isEmpty ? "NONE" : fields.map { "\($0.frame)" }.joined(separator: " ")
            }
            if way == "system" {
                mark(app, "q \(tag): Odkrywaj on its side, bars \(app.navigationBars.allElementsBoundByIndex.map { "\($0.frame)" })")
                shot("q-\(tag)-o-odkrywaj")
            }
            // Szukaj tapped on its side, as he does: the bar's right-most button.
            let shown = tabs()
            mark(app, "q \(tag) \(way): tab buttons \(shown.map { "'\($0.label)' \($0.frame)" })")
            if let search = shown.last { search.tap() } else { at(0.94, 0.9).tap() }
            sleep(3)
            let field = app.searchFields.firstMatch
            mark(app, "q \(tag) \(way): Szukaj tapped, field \(field.exists ? "\(field.frame)" : "missing"), window \(window.frame), tabs \(tabs().count)")
            shot("q-\(tag)-\(way)-a-tapped")
            // The groups' row: where it lies and whether a tap there opens one.
            let topic = app.buttons["Temat"]
            mark(app, "q \(tag) \(way): Temat \(topic.exists ? "\(topic.frame)" : "missing")")
            if topic.exists {
                topic.tap()
                sleep(3)
                shot("q-\(tag)-\(way)-g-temat")
                let done = app.buttons["Gotowe"]
                mark(app, "q \(tag) \(way): Temat tapped, panel \(done.exists ? "open" : "NOT OPEN")")
                if done.exists { done.tap() } else { at(0.5, 0.5).tap() }
                sleep(2)
            }
            guard way == "system" else {
                app.terminate()
                continue
            }
            if field.exists, field.frame.height > 0 {
                field.tap()
                sleep(1)
                field.typeText("hoku")
                sleep(2)
                mark(app, "q \(tag): typed, field \(field.frame)")
                shot("q-\(tag)-b-typed")
                field.typeText("\n")
                sleep(4)
                mark(app, "q \(tag): searched, field \(fieldAt()), keyboard \(app.keyboards.firstMatch.exists ? "up" : "away")")
                shot("q-\(tag)-c-results")
                // Its X: the words and the keyboard go.
                let words = app.searchFields.firstMatch
                words.tap()
                sleep(1)
                let near = app.buttons.allElementsBoundByIndex.filter {
                    abs($0.frame.midY - words.frame.midY) < 40 && $0.frame.minX >= words.frame.maxX - 4
                }
                let close = near.max { $0.frame.minX < $1.frame.minX }
                mark(app, "q \(tag): X \(close.map { "'\($0.label)' \($0.frame)" } ?? "missing")")
                close?.tap()
                sleep(2)
                let value = app.searchFields.firstMatch.exists ? (app.searchFields.firstMatch.value as? String) ?? "" : ""
                mark(app, "q \(tag): after its X, field '\(value)' \(fieldAt()), keyboard \(app.keyboards.firstMatch.exists ? "STILL UP" : "away")")
                shot("q-\(tag)-d-closed")
            }
            // Upright again on Szukaj: its field back at the bottom.
            device.orientation = .portrait
            sleep(3)
            mark(app, "q \(tag): Szukaj upright again, field \(fieldAt()), window \(window.frame)")
            shot("q-\(tag)-s-upright")
            device.orientation = .landscapeLeft
            sleep(3)
            mark(app, "q \(tag): Szukaj turned back, field \(fieldAt())")
            shot("q-\(tag)-s-turned-back")
            device.orientation = .portrait
            sleep(3)
            mark(app, "q \(tag): Szukaj upright the second time, field \(fieldAt())")
            shot("q-\(tag)-s-upright-2")
            // Away to Odkrywaj and back: does the field find its place then?
            let upright = tabs()
            mark(app, "q \(tag): upright tabs \(upright.map { "'\($0.label)' \($0.frame)" })")
            if upright.count > 1 { upright[1].tap() }
            sleep(2)
            if let search = tabs().last { search.tap() }
            sleep(3)
            mark(app, "q \(tag): Szukaj upright after Odkrywaj and back, field \(fieldAt())")
            shot("q-\(tag)-s-upright-3")
            device.orientation = .landscapeLeft
            sleep(3)
            // Playlisty: "Teraz prezentowane" from the top, tapped near its top edge.
            let again = tabs()
            mark(app, "q \(tag): tabs before Playlisty \(again.map { "'\($0.label)' \($0.frame)" })")
            if again.count > 2 { again[2].tap() }
            sleep(3)
            mark(app, "q \(tag): Playlisty, bars \(app.navigationBars.allElementsBoundByIndex.map { "\($0.frame)" })")
            shot("q-\(tag)-p-playlisty")
            // Taps on the card under the bar (24–78 points) and below it:
            // does the bar let them through?
            func opened() -> XCUIElement? {
                app.navigationBars.buttons.allElementsBoundByIndex.first { $0.exists && $0.frame.minX < 120 }
            }
            for (x, y) in [(0.4, 30.0), (0.15, 30.0), (0.75, 30.0), (0.4, 60.0), (0.4, 100.0)] {
                at(x, y / max(window.frame.height, 1)).tap()
                sleep(3)
                let back = opened()
                mark(app, "q \(tag): Playlisty tapped at \(x) of the width, \(y) pt from the top: \(back.map { "OPENED (back '\($0.label)')" } ?? "nothing")")
                shot("q-\(tag)-p-tapped-\(Int(x * 100))-\(Int(y))")
                if let back {
                    back.tap()
                    sleep(2)
                }
            }
            device.orientation = .portrait
            sleep(3)
            mark(app, "q \(tag): Playlisty upright again, bars \(app.navigationBars.allElementsBoundByIndex.map { "\($0.frame)" })")
            shot("q-\(tag)-p-upright")
            app.terminate()
        }
        // Szukaj opened upright: where its field is before any turn, on
        // its side, and upright again (`SearchView.built`).
        do {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", "search", "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-szukaj-\(tag).log",
            ]
            device.orientation = .portrait
            app.launch()
            sleep(6)
            func fieldAt() -> String {
                let fields = app.searchFields.allElementsBoundByIndex.filter(\.exists)
                return fields.isEmpty ? "NONE" : fields.map { "\($0.frame)" }.joined(separator: " ")
            }
            mark(app, "q \(tag) opened upright: field \(fieldAt())")
            shot("q-\(tag)-u-a-upright")
            device.orientation = .landscapeLeft
            sleep(3)
            mark(app, "q \(tag) opened upright, turned: field \(fieldAt())")
            shot("q-\(tag)-u-b-turned")
            device.orientation = .portrait
            sleep(3)
            mark(app, "q \(tag) opened upright, upright again: field \(fieldAt())")
            shot("q-\(tag)-u-c-upright-again")
            app.terminate()
        }
        // The way into a theme from Odkrywaj on its side, every frame in the
        // log (`SteadyUnderTheBar`), and Odkrywaj turned upright after.
        guard tag == "max" else { return }
        for bar in ["under"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", "discover", "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-jump-\(bar).log", "-galleryTrace", "YES",
                "-pushTheme", "12",
            ]
            device.orientation = .portrait
            app.launch()
            sleep(5)
            device.orientation = .landscapeLeft
            sleep(4)
            mark(app, "q jump \(bar): before")
            shot("q-jump-\(bar)-a-odkrywaj")
            // Twelve seconds after Odkrywaj had its themes (or after the turn, laid out anew).
            sleep(12)
            mark(app, "q jump \(bar): after the push")
            shot("q-jump-\(bar)-b-theme")
            let back = app.navigationBars.buttons.firstMatch
            if back.exists { back.tap() }
            sleep(3)
            mark(app, "q jump \(bar): back")
            shot("q-jump-\(bar)-c-back")
            device.orientation = .portrait
            sleep(3)
            mark(app, "q jump \(bar): upright again")
            shot("q-jump-\(bar)-d-upright")
            app.terminate()
        }
        // Ramka on its side, the frame standing up (his) and lying, asleep
        // in the economy mode: the picture as tall as the screen lets it,
        // the notes under the work's card (Mateusz 2026-12-03 22:53).
        for orientation in ["portrait", "landscape"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", "now", "-turnEverywhere", "YES",
                "-demoPower", "economy", "-demoOrientation", orientation,
                "-galleryLog", "\(Self.folder)/gallery-ramka.log",
            ]
            device.orientation = .portrait
            app.launch()
            sleep(7)
            device.orientation = .landscapeLeft
            sleep(4)
            mark(app, "q ramka \(orientation): on its side, tab bar \(app.tabBars.firstMatch.exists ? "\(app.tabBars.firstMatch.frame)" : "missing")")
            shot("q-ramka-\(orientation)-a")
            let window = app.windows.firstMatch
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.8))
                .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)),
                       withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(2)
            shot("q-ramka-\(orientation)-b-scrolled")
            device.orientation = .portrait
            sleep(2)
            app.terminate()
        }
    }

    /// Propozycje dnia on its side (Mateusz 2026-12-03 19:27: "został
    /// kafelek/kolaż u góry"; 19:35: "Przesuńmy guziki obok nazwy").
    func testSuggestionsOnItsSide() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "suggestions", "-turnEverywhere", "YES",
            "-galleryLog", "\(Self.folder)/gallery-suggestions.log",
        ]
        device.orientation = .portrait
        app.launch()
        sleep(6)
        shot("s-0-upright")
        device.orientation = .landscapeLeft
        sleep(3)
        mark(app, "suggestions: on its side")
        shot("s-1-side")
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.8))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.4)),
                   withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(2)
        shot("s-2-side-scrolled")
        device.orientation = .portrait
        sleep(2)
        app.terminate()
    }

    /// A playlist's inside on its side (Mateusz 2026-12-03 19:12: the quick
    /// preview gone, "w trybie poziomym mamy 4 kolumny, a kliknięcie w
    /// dzieło otwiera po prostu kartę dzieła"; "Szukania wewnątrz playlisty
    /// nie da się zamknąć. Po kliknięciu w X klawiatura nie znika"): a work
    /// tapped opens its card; the playlist's search opened and closed by its
    /// X, on its side and upright.
    func testPlaylistOnItsSide() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "playlist", "-turnEverywhere", "YES",
            "-galleryLog", "\(Self.folder)/gallery-playlist.log",
        ]
        device.orientation = .portrait
        app.launch()
        sleep(6)
        device.orientation = .landscapeLeft
        sleep(3)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        mark(app, "playlist: the inside on its side")
        shot("p-0-inside")
        at(0.6, 0.8).press(forDuration: 0.05, thenDragTo: at(0.6, 0.3), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(2)
        shot("p-1-grid")
        // A tile: a button lower than the page's head, inside the screen.
        let room = window.frame
        let tile = app.buttons.allElementsBoundByIndex.first {
            $0.frame.height > 80 && $0.frame.minY > room.minY + 90 && $0.frame.maxY < room.maxY - 20
                && $0.frame.minX > room.minX + 40
        }
        mark(app, "playlist: tile \(tile.map { "\($0.label) \($0.frame)" } ?? "missing")")
        if let tile { tile.tap() } else { at(0.3, 0.6).tap() }
        sleep(3)
        mark(app, "playlist: a work tapped, card \(app.navigationBars.buttons.firstMatch.exists ? "with a back button" : "?")")
        shot("p-2-card")
        let back = app.navigationBars.buttons.firstMatch
        if back.exists { back.tap() }
        sleep(3)
        shot("p-3-back")
        // Each anew, its X tapped once (on its side the field lies under the
        // bar, `TermSearch.placement`); "typed": words, Return, then the X.
        for side in ["on its side", "on its side typed", "upright"] {
            app.terminate()
            device.orientation = .portrait
            app.launch()
            sleep(6)
            if side != "upright" {
                device.orientation = .landscapeLeft
                sleep(3)
            }
            let magnifier = app.buttons["Szukaj w playliście"]
            mark(app, "playlist search \(side): magnifier \(magnifier.exists ? "\(magnifier.frame)" : "missing")")
            guard magnifier.exists else { continue }
            magnifier.tap()
            sleep(2)
            let field = app.searchFields.firstMatch
            mark(app, "playlist search \(side): field \(field.exists ? "\(field.frame)" : "missing"), keyboard \(app.keyboards.firstMatch.exists ? "up" : "away")")
            if side.hasSuffix("typed"), field.exists {
                field.typeText("van\n")
                sleep(3)
                mark(app, "playlist search \(side): after Return, field \(field.exists ? "there" : "gone"), keyboard \(app.keyboards.firstMatch.exists ? "up" : "away")")
            }
            shot("p-4-search-\(side.replacingOccurrences(of: " ", with: "-"))")
            // Every button near the field, to know which is its X.
            let near = app.buttons.allElementsBoundByIndex.filter {
                field.exists && abs($0.frame.midY - field.frame.midY) < 40 && $0.frame.minX >= field.frame.maxX - 4
            }
            for button in near {
                mark(app, "playlist search \(side): beside the field '\(button.label)' id '\(button.identifier)' \(button.frame) hittable \(button.isHittable)")
            }
            let close = near.max { $0.frame.minX < $1.frame.minX }
            if let close { close.tap() } else { mark(app, "playlist search \(side): NO X FOUND") }
            sleep(2)
            mark(app, "playlist search \(side): after the X, field \(app.searchFields.firstMatch.exists ? "STILL THERE" : "gone"), keyboard \(app.keyboards.firstMatch.exists ? "STILL UP" : "away"), magnifier \(app.buttons["Szukaj w playliście"].exists ? "back" : "missing")")
            shot("p-5-closed-\(side.replacingOccurrences(of: " ", with: "-"))")
            if app.keyboards.firstMatch.exists || app.searchFields.firstMatch.exists {
                // Typed words and the X again: the field's own X clears them first.
                close?.tap()
                sleep(2)
                mark(app, "playlist search \(side): after a second X, field \(app.searchFields.firstMatch.exists ? "STILL THERE" : "gone"), keyboard \(app.keyboards.firstMatch.exists ? "STILL UP" : "away"), magnifier \(app.buttons["Szukaj w playliście"].exists ? "back" : "missing")")
            }
        }
        // "Prezentuj na ramce" beside the name on its side, an iCloud
        // album's card with it (Mateusz 2026-12-03 19:35).
        app.terminate()
        app.launchArguments = [
            "-demo", "YES", "-screen", "playlist", "-playlist", "9998", "-demoAlbum", "YES",
            "-turnEverywhere", "YES", "-galleryLog", "\(Self.folder)/gallery-playlist.log",
        ]
        device.orientation = .portrait
        app.launch()
        sleep(6)
        shot("p-6-album-upright")
        device.orientation = .landscapeLeft
        sleep(3)
        mark(app, "playlist: an album on its side")
        shot("p-7-album-side")
        device.orientation = .portrait
        sleep(2)
        app.terminate()
    }

    /// To the home screen and back, as the phone left lying on its side
    /// (TestFlight 1.145.515, Mateusz 2026-12-03 16:22: the system turned
    /// the app in the background, for its snapshots, and killed it after
    /// ten seconds of laying itself out, 0x8BADF00D "scene-update watchdog").
    /// Notes whether it was still there when called back, and how long it
    /// took to answer.
    /// The whole app on its side, screen by screen (Mateusz 2026-12-04
    /// 00:43: "Dopracuj i przeanalizuj raz jeszcze cały tryb poziomy.
    /// Wyklucz błędy"): each screen opened as the CI screenshots open it,
    /// upright, then turned and scrolled down a few times. Szukaj with its
    /// field at the bottom, as on his phone (`-searchOnSide below`).
    func testLandscapeTour() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        let below = ["-searchOnSide", "below"]
        let screens: [(screen: String, extra: [String], scrolls: Int)] = [
            ("discover", [], 4), ("daily", [], 7), ("discover-theme", [], 2), ("discover-group", [], 1),
            ("detail", [], 4), ("playlists", [], 2), ("playlist", [], 2), ("suggestions", [], 1),
            ("own-works", [], 1), ("search", below, 1), ("search-typed", below, 0), ("search-subjects", below, 0),
            ("search-techniques", below, 0), ("search-styles", below, 0), ("search-colors", below, 0),
            ("search-tones", below, 0), ("search-museums", below, 1), ("search-chosen", below, 1),
            ("now", ["-demoOrientation", "portrait"], 2), ("now", ["-demoOrientation", "landscape"], 2),
            ("frame", [], 2), ("connection", [], 2),
        ]
        for (n, entry) in screens.enumerated() {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", entry.screen, "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-tour.log",
            ] + entry.extra
            device.orientation = .portrait
            app.launch()
            sleep(7)
            device.orientation = .landscapeLeft
            sleep(4)
            let kind = entry.extra.contains("portrait") ? "-standing" : entry.extra.contains("landscape") ? "-lying" : ""
            let name = String(format: "tour-%02d-%@%@", n, entry.screen, kind)
            let window = app.windows.firstMatch
            mark(app, "\(name): on its side, bars \(app.navigationBars.allElementsBoundByIndex.map { "\($0.frame)" })")
            shot("\(name)-a")
            for step in 0 ..< entry.scrolls {
                // At the right: Ramka's picture stands at the left.
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.78)).press(
                    forDuration: 0.05,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.3)),
                    withVelocity: .slow, thenHoldForDuration: 0.3
                )
                sleep(2)
                mark(app, "\(name): scrolled \(step + 1)")
                shot("\(name)-b\(step + 1)")
            }
            app.terminate()
        }
    }

    /// Turned upright again on every page (Mateusz 2026-12-04 07:04: "Apka
    /// się crashuje … gdy jestem w studium dzieła i przekręcę telefon z
    /// poziomu do pionu"; 0x8BADF00D, a layout in the turn that did not end
    /// in ten seconds). Each page on its side, scrolled, then turned upright
    /// and back: how long the app took to go idle after each turn.
    func testTurnedUprightAgain() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        // Entered on its side first (run 52: the study entered so never
        // came back from the turn upright), then turned there.
        let screens: [(screen: String, scrolls: Int, extra: [String])] = [
            ("discover", 0, ["-pushDaily", "3"]), ("discover", 3, ["-pushDaily", "3"]),
            ("detail", 1, ["-onSide"]), ("discover-theme", 1, ["-onSide"]), ("playlist", 1, ["-onSide"]),
            ("daily", 0, []), ("daily", 9, []), ("detail", 2, []), ("discover-theme", 1, []),
            ("playlist", 1, []), ("discover", 1, []), ("playlists", 1, []), ("frame", 1, []),
        ]
        for (n, entry) in screens.enumerated() {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", entry.screen, "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-upright.log", "-galleryTrace", "YES",
            ] + entry.extra.filter { $0 != "-onSide" }
            let name = String(format: "up-%02d-%@-%d", n, entry.screen, entry.scrolls)
            // Entered on its side: turned first, opened after.
            let enteredOnSide = entry.extra.contains("-pushDaily") || entry.extra.contains("-onSide")
            device.orientation = enteredOnSide ? .landscapeLeft : .portrait
            app.launch()
            mark(app, "\(name): launched")
            sleep(enteredOnSide ? 3 : 7)
            if enteredOnSide {
                // The way in, frame by frame.
                for frame in 0 ..< 6 {
                    shot("\(name)-w\(frame)")
                    usleep(150_000)
                }
                sleep(3)
            } else {
                device.orientation = .landscapeLeft
                sleep(4)
            }
            let window = app.windows.firstMatch
            for _ in 0 ..< entry.scrolls {
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.78)).press(
                    forDuration: 0.05,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.3)),
                    withVelocity: .fast, thenHoldForDuration: 0
                )
                sleep(1)
            }
            sleep(1)
            mark(app, "\(name): on its side")
            shot("\(name)-a-side")
            let turns: [UIDeviceOrientation] = [.portrait, .landscapeRight, .portrait, .landscapeLeft, .portrait]
            for (turn, way) in turns.enumerated() {
                device.orientation = way
                let start = Date()
                _ = app.tabBars.firstMatch.exists
                mark(app, String(
                    format: "%@: turn %d, idle after %.1f s, app %@", name, turn + 1, Date().timeIntervalSince(start),
                    app.state == .runningForeground ? "running" : "NOT RUNNING"
                ))
                sleep(2)
                shot("\(name)-t\(turn + 1)")
            }
            app.terminate()
        }
    }

    /// The card opened upright and turned on its side (run 53: the tour
    /// never came back from that turn): by the size class and, to compare,
    /// by the scroll's shape (`-cardSidesByShape`), turned a few moments
    /// after it opened.
    func testCardTurnedOnItsSide() throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        for way in ["size", "shape"] {
            for wait: UInt32 in [7, 4, 10] {
                let app = XCUIApplication()
                app.launchArguments = [
                    "-demo", "YES", "-screen", "detail", "-turnEverywhere", "YES",
                    "-galleryLog", "\(Self.folder)/gallery-card-\(way)-\(wait).log", "-galleryTrace", "YES",
                ] + (way == "shape" ? ["-cardSidesByShape", "YES"] : [])
                device.orientation = .portrait
                app.launch()
                sleep(wait)
                let name = "card-\(way)-\(wait)"
                mark(app, "\(name): upright")
                device.orientation = .landscapeLeft
                let start = Date()
                // On its side the card has no tab bar (`TabFold`): its own bar.
                let idle = app.navigationBars.firstMatch.waitForExistence(timeout: 20)
                mark(app, String(
                    format: "%@: turned on its side, answered %@ after %.1f s", name, idle ? "yes" : "NO",
                    Date().timeIntervalSince(start)
                ))
                sleep(2)
                shot("\(name)-side")
                device.orientation = .portrait
                let back = Date()
                _ = app.navigationBars.firstMatch.waitForExistence(timeout: 20)
                mark(app, String(format: "%@: upright again after %.1f s", name, Date().timeIntervalSince(back)))
                app.terminate()
            }
        }
    }

    /// Every card of Odkrywaj's first row opened and turned on its side, its
    /// text scrolled: whether the app answers (1.145.530 hung on his phone
    /// on a wide work's card, the watchdog's report of 2026-12-04 19:15,
    /// the main thread measuring "O dziele" again and again).
    func testEachCardOnItsSide() throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        for index in 0 ..< 12 {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", "detail", "-detailAt", "\(index)", "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-each-\(index).log", "-galleryTrace", "YES",
            ]
            device.orientation = .portrait
            app.launch()
            sleep(6)
            let name = "each-\(index)"
            let title = app.navigationBars.firstMatch.exists ? "bar" : "no bar"
            mark(app, "\(name): upright (\(title))")
            device.orientation = .landscapeLeft
            var start = Date()
            let idle = app.navigationBars.firstMatch.waitForExistence(timeout: 20)
            mark(app, String(
                format: "%@: on its side, answered %@ after %.1f s", name, idle ? "yes" : "NO",
                Date().timeIntervalSince(start)
            ))
            sleep(3)
            shot("\(name)-side")
            let window = app.windows.firstMatch
            func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
                window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
            }
            start = Date()
            at(0.75, 0.85).press(forDuration: 0.05, thenDragTo: at(0.75, 0.15), withVelocity: .fast, thenHoldForDuration: 0)
            mark(app, String(format: "%@: scrolled, answered after %.1f s", name, Date().timeIntervalSince(start)))
            sleep(3)
            shot("\(name)-side-scrolled")
            // Away and back on its side: the app switcher's picture is laid
            // out in the background, where the watchdog killed 1.145.530.
            away(app, "\(name) on its side")
            device.orientation = .portrait
            start = Date()
            _ = app.navigationBars.firstMatch.waitForExistence(timeout: 20)
            mark(app, String(format: "%@: upright again after %.1f s", name, Date().timeIntervalSince(start)))
            app.terminate()
        }
    }

    /// The card opened on its side from Galeria's whole work and drawn down
    /// by a finger, part of the way (it comes back) and all the way
    /// (Galeria again): the glow under the text draws in first, then the
    /// work grows over the text (Mateusz 2026-12-04 20:54: "łunę wygaś
    /// delikatniej, wejdź nią dalej pod tekst"). Its frames are the Mac's
    /// film of the simulator (`simctl io recordVideo`).
    func testCardDrawnBackOnItsSide() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = [
            "-demo", "YES", "-screen", "gallery", "-turnEverywhere", "YES",
            "-galleryLog", "\(Self.folder)/gallery-drawn-back.log", "-galleryTrace", "YES",
        ]
        let device = XCUIDevice.shared
        device.orientation = .portrait
        defer { device.orientation = .portrait }
        app.launch()
        sleep(9)
        device.orientation = .landscapeLeft
        sleep(3)
        let window = app.windows.firstMatch
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
        }
        mark(app, "drawn: the whole work on its side")
        shot("drawn-0-whole")
        at(0.5, 0.5).press(forDuration: 1.6)
        sleep(1)
        at(0.5, 0.5).press(forDuration: 1.2, thenDragTo: at(0.5, 0.05), withVelocity: .slow, thenHoldForDuration: 0.1)
        sleep(3)
        mark(app, "drawn: the card on its side")
        shot("drawn-1-card")
        // Part of the way: let go short of it, the card comes back.
        at(0.75, 0.25).press(forDuration: 0.3, thenDragTo: at(0.75, 0.42), withVelocity: .slow, thenHoldForDuration: 1.0)
        sleep(2)
        mark(app, "drawn: let go part of the way")
        shot("drawn-2-part-back")
        // All the way: Galeria's whole work again.
        at(0.75, 0.2).press(forDuration: 0.3, thenDragTo: at(0.75, 0.9), withVelocity: .slow, thenHoldForDuration: 0.5)
        sleep(3)
        mark(app, "drawn: let go all the way")
        shot("drawn-3-galeria")
    }

    /// Cards with a long "O dziele" (`-demoLongNote 5`, some 4,500 letters,
    /// as a museum's description with its translation) turned on their
    /// side from upright and opened on their side (Mateusz 2026-12-04
    /// 19:57: the card turned froze half turned, the one opened on its side
    /// stayed small; 1.145.530 was killed by the watchdog measuring that
    /// text): how long the app takes to answer each step. The log's
    /// "reading text" lines say each measuring that took long.
    func testLongNoteCardsOnTheirSide() throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        for index in 0 ..< 6 {
            for onSide in [false, true] {
                let app = XCUIApplication()
                let name = "long-\(index)-\(onSide ? "opened-on-its-side" : "turned")"
                app.launchArguments = [
                    "-demo", "YES", "-screen", "detail", "-detailAt", "\(index)", "-turnEverywhere", "YES",
                    "-demoLongNote", "5",
                    "-galleryLog", "\(Self.folder)/gallery-\(name).log", "-galleryTrace", "YES",
                ]
                device.orientation = onSide ? .landscapeLeft : .portrait
                var start = Date()
                app.launch()
                if onSide {
                    let idle = app.navigationBars.firstMatch.waitForExistence(timeout: 30)
                    mark(app, String(
                        format: "%@: opened, answered %@ after %.1f s", name, idle ? "yes" : "NO",
                        Date().timeIntervalSince(start)
                    ))
                    sleep(4)
                } else {
                    sleep(6)
                    mark(app, "\(name): upright")
                    device.orientation = .landscapeLeft
                    start = Date()
                    let idle = app.navigationBars.firstMatch.waitForExistence(timeout: 30)
                    mark(app, String(
                        format: "%@: on its side, answered %@ after %.1f s", name, idle ? "yes" : "NO",
                        Date().timeIntervalSince(start)
                    ))
                    sleep(3)
                }
                shot("\(name)-side")
                let window = app.windows.firstMatch
                func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
                    window.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
                }
                for scroll in 1 ... 3 {
                    start = Date()
                    at(0.75, 0.85).press(forDuration: 0.05, thenDragTo: at(0.75, 0.15), withVelocity: .fast, thenHoldForDuration: 0)
                    _ = app.navigationBars.firstMatch.exists
                    mark(app, String(format: "%@: scrolled %d, answered after %.1f s", name, scroll, Date().timeIntervalSince(start)))
                    sleep(1)
                }
                shot("\(name)-side-scrolled")
                away(app, "\(name) on its side")
                device.orientation = .portrait
                start = Date()
                _ = app.navigationBars.firstMatch.waitForExistence(timeout: 30)
                mark(app, String(format: "%@: upright again after %.1f s", name, Date().timeIntervalSince(start)))
                app.terminate()
            }
        }
    }

    /// The card and the study on their side with the tab bar folded at the
    /// lower left (variant D, Mateusz 2026-12-04 15:08): the circle under
    /// the back button, unfolded, folded by a tap beside it, a tab chosen
    /// from it; a long title tapped whole; turned upright again, the tab
    /// bar back and the switch under the work.
    func testFoldedTabs() throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        for screen in ["detail", "daily"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", screen, "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-fold-\(screen).log", "-galleryTrace", "YES",
            ]
            device.orientation = .portrait
            app.launch()
            sleep(7)
            device.orientation = .landscapeLeft
            sleep(4)
            let name = "fold-\(screen)"
            let window = app.windows.firstMatch
            let menu = app.buttons["folded-tabs"]
            let back = app.navigationBars.firstMatch.buttons.firstMatch
            mark(app, "\(name): on its side, menu \(menu.exists ? "\(menu.frame)" : "MISSING"), back \(back.exists ? "\(back.frame)" : "missing"), window \(window.frame)")
            for image in app.images.allElementsBoundByIndex.prefix(6) {
                mark(app, "\(name): image '\(image.label)' \(image.frame)")
            }
            shot("\(name)-1")
            guard menu.exists else { app.terminate(); continue }
            menu.tap()
            sleep(1)
            let tabs = ["Galeria", "Odkrywaj", "Playlisty", "Ramka", "Szukaj"].map { app.buttons[$0] }
            mark(app, "\(name): unfolded, \(tabs.map { "\($0.identifier.isEmpty ? $0.label : $0.identifier) \($0.exists ? "\($0.frame)" : "missing")" })")
            shot("\(name)-2-open")
            window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
            sleep(1)
            mark(app, "\(name): tapped beside, menu \(menu.exists ? "back" : "MISSING"), Playlisty \(app.buttons["Playlisty"].exists ? "STILL THERE" : "gone")")
            shot("\(name)-3-folded")
            if screen == "detail" {
                // The long title, tapped: whole, then three lines again.
                let texts = app.staticTexts.allElementsBoundByIndex.filter {
                    $0.label.count > 30 && $0.frame.minX > window.frame.width * 0.3 && $0.frame.minY < 300
                }
                let title = texts.first { $0.label.count > 60 }
                mark(app, "\(name): title \(title.map { "\($0.frame)" } ?? "none long"), texts \(texts.prefix(4).map { "\($0.label.count) \($0.frame)" })")
                if let title {
                    title.tap()
                    sleep(1)
                    mark(app, "\(name): title tapped, \(title.frame)")
                    shot("\(name)-4-title-whole")
                    title.tap()
                    sleep(1)
                }
                // Scrolled: the work stays, the text goes up to the top.
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.78)).press(
                    forDuration: 0.05,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.3)),
                    withVelocity: .slow, thenHoldForDuration: 0.3
                )
                sleep(2)
                shot("\(name)-5-scrolled")
                // Upright: the tab bar back, the switch under the work.
                device.orientation = .portrait
                sleep(3)
                mark(app, "\(name): upright again, menu \(menu.exists ? "STILL THERE" : "gone")")
                shot("\(name)-6-upright")
                device.orientation = .landscapeLeft
                sleep(3)
                mark(app, "\(name): on its side again, menu \(menu.exists ? "\(menu.frame)" : "MISSING")")
                shot("\(name)-7-side-again")
            } else {
                window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.78)).press(
                    forDuration: 0.05,
                    thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.3)),
                    withVelocity: .slow, thenHoldForDuration: 0.3
                )
                sleep(2)
                shot("\(name)-5-scrolled")
            }
            menu.tap()
            sleep(1)
            if screen == "detail" {
                // The page's own tab again: back to its first page, as the
                // system's bar does (the reviewer's note).
                app.buttons["Odkrywaj"].tap()
                sleep(3)
                let backNow = app.navigationBars.firstMatch.buttons.firstMatch
                mark(app, "\(name): Odkrywaj again, menu \(menu.exists ? "STILL THERE" : "gone"), back \(backNow.exists ? "'\(backNow.label)' STILL THERE" : "gone")")
                shot("\(name)-8-root")
            } else {
                // A tab chosen from the unfolded bar: there, its own bar shown.
                app.buttons["Playlisty"].tap()
                sleep(3)
                mark(app, "\(name): Playlisty chosen, menu \(menu.exists ? "STILL THERE" : "gone")")
                shot("\(name)-8-playlists")
            }
            app.terminate()
        }
        // Works of other shapes, opened on their side.
        for at in 1 ... 4 {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", "detail", "-detailAt", "\(at)", "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-fold-shapes.log", "-galleryTrace", "YES",
            ]
            device.orientation = .landscapeLeft
            app.launch()
            sleep(8)
            let window = app.windows.firstMatch
            let texts = app.staticTexts.allElementsBoundByIndex.filter {
                $0.label.count > 30 && $0.frame.minX > window.frame.width * 0.3 && $0.frame.minY < 300
            }
            mark(app, "fold-shape-\(at): on its side, texts \(texts.prefix(4).map { "\($0.label.count) \($0.frame)" })")
            shot("fold-shape-\(at)")
            // A long title (three lines of a smaller font): whole on a tap.
            if let title = texts.first(where: { $0.label.count > 60 }) {
                title.tap()
                sleep(1)
                mark(app, "fold-shape-\(at): title tapped, \(title.frame)")
                shot("fold-shape-\(at)-title-whole")
            }
            app.terminate()
        }
    }

    /// Szukaj on its side, a group opened and something in it tapped
    /// (Mateusz 2026-12-04 07:04: "nie da się klikać (nic wybrać) wewnątrz
    /// grup"): the colour picked, the group's "Wyczyść" lit.
    func testSzukajPanelTappedOnItsSide() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        // Upright first: what a pick does where it always worked.
        for way in ["upright", "below", "system"] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-demo", "YES", "-screen", "search", "-turnEverywhere", "YES",
                "-galleryLog", "\(Self.folder)/gallery-panel.log",
            ] + (way == "below" ? ["-searchOnSide", "below"] : [])
            device.orientation = .portrait
            app.launch()
            sleep(6)
            if way != "upright" { device.orientation = .landscapeLeft }
            sleep(4)
            for group in ["Kolor", "Technika"] {
                let button = app.buttons[group]
                mark(app, "panel \(way): \(group) \(button.exists ? "\(button.frame)" : "missing")")
                guard button.exists else { continue }
                button.tap()
                sleep(2)
                let pick = app.buttons[group == "Kolor" ? "Czerwień" : "Olej"]
                let clear = app.buttons["Wyczyść"]
                mark(app, "panel \(way): \(group) open, pick \(pick.exists ? "\(pick.frame)" : "missing"), clear enabled \(clear.exists && clear.isEnabled)")
                if pick.exists { pick.tap() }
                sleep(2)
                mark(app, "panel \(way): \(group) picked, clear enabled \(clear.exists && clear.isEnabled), selected \(pick.exists && pick.isSelected)")
                shot("panel-\(way)-\(group)")
                if clear.exists, clear.isEnabled { clear.tap() }
                sleep(1)
                let done = app.buttons["Gotowe"]
                if done.exists { done.tap() }
                sleep(2)
            }
            app.terminate()
        }
    }

    private func away(_ app: XCUIApplication, _ what: String) {
        XCUIDevice.shared.press(.home)
        sleep(12)
        // Only a process gone counts: the simulator says it runs in the
        // foreground while the home screen is shown (run 27).
        let state = app.state
        let kept = state != .notRunning
        let start = Date()
        app.activate()
        _ = app.tabBars.firstMatch.exists
        mark(app, String(
            format: "%@: away and back, %@ (state %d), answered after %.1f s",
            what, kept ? "kept" : "KILLED IN THE BACKGROUND", state.rawValue, Date().timeIntervalSince(start)
        ))
        sleep(2)
    }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        FileManager.default.createFile(atPath: "\(Self.folder)/gallery-probe-\(name).png", contents: png)
    }

    /// A step done: when (seconds since 1970, as the film's start is
    /// noted), and whether the tab bar is there (the grid has it).
    private func mark(_ app: XCUIApplication, _ what: String) {
        let line = String(
            format: "%.3f %@ (tab bar %@)\n", Date().timeIntervalSince1970, what,
            app.tabBars.firstMatch.exists ? "shown" : "hidden"
        )
        let path = "\(Self.folder)/gallery-steps.log"
        if let file = FileHandle(forWritingAtPath: path), let data = line.data(using: .utf8) {
            file.seekToEndOfFile()
            file.write(data)
            try? file.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: line.data(using: .utf8))
        }
    }
}
