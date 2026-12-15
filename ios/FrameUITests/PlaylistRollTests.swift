import XCTest

/// "…" on a manual playlist offers the camera roll's photos without
/// "Edytuj" (Mateusz 2026-12-15), and the entry opens the photo picker.
/// Screenshots go to /tmp/frame-playlist-roll/.
final class PlaylistRollTests: XCTestCase {
    private static let folder = "/tmp/frame-playlist-roll"

    @MainActor
    func testTheManualPlaylistsMenuAddsRollPhotos() throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true)
        let app = XCUIApplication()
        // "Do sypialni", the demo's first manual playlist.
        app.launchArguments = ["-demo", "YES", "-screen", "playlist", "-playlist", "9"]
        app.launch()
        let more = app.navigationBars.buttons.matching(
            NSPredicate(format: "label IN %@", ["More", "Więcej", "ellipsis.circle", "Elipsa w kółku"])
        ).firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 60), "no \"…\" on the playlist")
        sleep(3)
        shot("1-playlist")
        more.tap()
        let entry = app.buttons["Dodaj zdjęcia z rolki"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 10), "no \"Dodaj zdjęcia z rolki\" in the playlist's menu")
        sleep(1)
        shot("2-menu")
        entry.tap()
        sleep(4)  // the system's picker, out of the app's process
        shot("3-picker")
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
