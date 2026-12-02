import XCTest
@testable import Frame

/// Szukaj's "Nowe w katalogu" (Mateusz 2026-12-02): the chip, and its
/// works in groups of the day each came in on.
final class AddedDayTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return calendar
    }

    private func work(_ id: String, _ added: String?) -> ItemSummary {
        var item = ItemSummary(
            id: id, kind: .artwork, source: "test", title: id, artist: "", dateText: "", year: nil,
            colors: [], width: 3, height: 4, favorite: false
        )
        item.addedAt = added
        return item
    }

    func testTheWorksInTheirDaysTheLastOneCountedOnlyOnceAllIn() {
        let items = [
            work("a", "2026-12-02T14:00:00+00:00"),
            work("b", "2026-12-01T23:30:00+00:00"),  // 2 December in Warsaw
            work("c", "2026-12-01T10:00:00+00:00"),
            work("d", "2026-11-30T08:00:00+00:00"),
        ]
        let days = AddedDay.groups(items, more: true, calendar: calendar)
        XCTAssertEqual(days.map { $0.items.map(\.id) }, [["a", "b"], ["c"], ["d"]])
        XCTAssertEqual(days.map(\.complete), [true, true, false])
        XCTAssertEqual(AddedDay.groups(items, more: false, calendar: calendar).last?.complete, true)

        let now = ISO8601DateFormatter().date(from: "2026-12-02T15:00:00Z")!
        XCTAssertEqual(days.map { $0.title(now: now, calendar: calendar) },
                       ["Dziś, 2 grudnia", "Wczoraj, 1 grudnia", "30 listopada"])
        let older = AddedDay.groups([work("e", "2025-12-30T12:00:00+00:00")], more: false, calendar: calendar)
        XCTAssertEqual(older.first?.title(now: now, calendar: calendar), "30 grudnia 2025")
        // An older server says no day: one group, no header.
        let unknown = AddedDay.groups([work("f", nil), work("g", nil)], more: false, calendar: calendar)
        XCTAssertEqual(unknown.count, 1)
        XCTAssertNil(unknown.first?.title(now: now, calendar: calendar))
    }

    func testTheChipAsksNoMuseum() {
        var rules = PlaylistRules()
        rules.setTokens([SearchToken(kind: "mine", key: MineTerm.new.key, name: MineTerm.new.name)])
        XCTAssertEqual(rules.terms, ["mine:new"])
        XCTAssertTrue(rules.asksMine)
        XCTAssertEqual(rules.tokens(names: [:]).first?.name, "Nowe w katalogu")
        XCTAssertEqual(rules.tokens(names: [:]).first?.kindName, "Moje")
    }
}
