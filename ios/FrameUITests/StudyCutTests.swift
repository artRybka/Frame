import XCTest

/// "…" on the study of a work offers its cut as the work's card does
/// (Mateusz 2026-12-05: "W menu studium brakuje opcji kadrowania"), and
/// the entry opens the cut's editor. Screenshots go to /tmp/frame-study-cut/.
final class StudyCutTests: XCTestCase {
    private static let folder = "/tmp/frame-study-cut"

    @MainActor
    func testTheStudysMenuCuts() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "YES", "-pushDaily", "2"]
        app.launch()
        let more = app.buttons["Więcej"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 60), "no menu on the study")
        sleep(4)  // the picture and the work's card loaded
        shot("1-study")
        more.tap()
        let entry = app.buttons["Przytnij zdjęcie"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "no \"Przytnij zdjęcie\" in the study's menu")
        sleep(1)
        shot("2-menu")
        entry.tap()
        let save = app.buttons["Zapisz"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 15), "the cut's editor did not open")
        sleep(2)
        shot("3-editor")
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
