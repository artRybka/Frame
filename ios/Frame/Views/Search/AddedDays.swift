import Foundation

/// Szukaj's "Nowe w katalogu" (Mateusz 2026-12-02, "Żeton + nagłówki
/// dni"): the works the latest added first, as the server sends them, in
/// groups of the day each came in on, a header over each.
struct AddedDay: Identifiable, Equatable {
    /// The day's start; nil for works whose day isn't known (an older
    /// server), shown with no header.
    let day: Date?
    let items: [ItemSummary]
    /// No more works of this day can come: a later day follows, or the
    /// list has no more. Only then is the day's count said.
    let complete: Bool

    var id: String { day.map { String(Int($0.timeIntervalSince1970)) } ?? "-" }

    /// `items` in groups of their days, in their order. `more`: the list
    /// may still bring works (of the last day too).
    static func groups(_ items: [ItemSummary], more: Bool, calendar: Calendar = .current) -> [AddedDay] {
        var found: [(day: Date?, items: [ItemSummary])] = []
        for item in items {
            let day = When.date(item.addedAt).map { calendar.startOfDay(for: $0) }
            if let last = found.last, last.day == day {
                found[found.count - 1].items.append(item)
            } else {
                found.append((day, [item]))
            }
        }
        return found.enumerated().map { index, group in
            AddedDay(day: group.day, items: group.items, complete: index < found.count - 1 || !more)
        }
    }

    /// "Dziś, 2 grudnia", "Wczoraj, 1 grudnia", "30 listopada", "30
    /// listopada 2025"; nil without a day.
    func title(now: Date = .now, calendar: Calendar = .current) -> String? {
        guard let day else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pl_PL")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: day) == calendar.component(.year, from: now)
        formatter.dateFormat = sameYear ? "d MMMM" : "d MMMM y"
        let date = formatter.string(from: day)
        let today = calendar.startOfDay(for: now)
        if day == today { return "Dziś, \(date)" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday {
            return "Wczoraj, \(date)"
        }
        return date
    }
}
