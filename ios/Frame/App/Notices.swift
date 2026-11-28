import SwiftUI
import UIKit

/// A card at the bottom of the screen, in the look of the bar that follows
/// a picture to the frame: work under way, a confirmation, or a warning or
/// an error that stays until it is closed.
struct Notice: Identifiable, Equatable {
    enum Kind: Equatable {
        case working, done, info, warning, error

        /// Confirmations go by themselves; warnings and errors wait to be read.
        var transient: Bool { self == .done || self == .info }
    }

    let id = UUID()
    var kind: Kind
    var title: String
    var detail: String?
    /// 0…1 when the share done is known (a bar); otherwise only the spinner.
    var fraction: Double?
    /// From when to when the work should take: a bar that fills by itself
    /// (a study being written), when no `fraction` is known.
    var span: ClosedRange<Date>?
    /// "12 z 40" next to the title.
    var count: String?
    /// Work that goes on after its screen closed (an album, a museum fetch):
    /// kept above the rest.
    var background = false
    /// What a tap on the card opens ("Otwórz" on it); such a card stays
    /// until it is tapped or closed.
    var action: Action?

    struct Action: Equatable {
        var label: String
        var run: @MainActor () -> Void

        static func == (a: Action, b: Action) -> Bool { a.label == b.label }
    }
}

/// The cards on screen. A new confirmation replaces the one before, a new
/// warning or error the one before; work under way keeps its own card until
/// it ends, and then turns into its result in the same place.
@MainActor
@Observable
final class Notices {
    private(set) var items: [Notice] = []
    /// "Teraz" shows the send bar under the picture; elsewhere it goes
    /// with the cards.
    var nowTabOpen = true
    @ObservationIgnored private var timers: [Notice.ID: Task<Void, Never>] = [:]

    func done(_ title: String, _ detail: String? = nil) { post(.done, title, detail) }
    /// With an `action`, the card stays until it is tapped or closed.
    @discardableResult
    func info(_ title: String, _ detail: String? = nil, action: Notice.Action? = nil) -> Notice.ID {
        post(.info, title, detail, action: action)
    }
    func warn(_ title: String, _ detail: String? = nil) { post(.warning, title, detail) }
    func fail(_ title: String, _ detail: String? = nil) { post(.error, title, detail) }

    /// A card for work that takes a while; end it with `end`, or `drop` it.
    @discardableResult
    func begin(_ title: String, _ detail: String? = nil, background: Bool = false) -> Notice.ID {
        let notice = Notice(kind: .working, title: title, detail: detail, background: background)
        withAnimation(.snappy) {
            if background {
                items.insert(notice, at: items.lastIndex(where: \.background).map { $0 + 1 } ?? 0)
            } else {
                items.append(notice)
            }
        }
        announce(notice)
        return notice.id
    }

    /// Progress of work under way; `fraction` nil keeps the one it had,
    /// `span` nil too (`.some(nil)` takes it away).
    func update(
        _ id: Notice.ID, title: String? = nil, detail: String? = nil, fraction: Double? = nil, count: String? = nil,
        span: ClosedRange<Date>?? = nil
    ) {
        guard let index = items.firstIndex(where: { $0.id == id }), items[index].kind == .working else { return }
        if let title { items[index].title = title }
        if let detail { items[index].detail = detail }
        if let fraction { items[index].fraction = min(max(fraction, 0), 1) }
        if let count { items[index].count = count }
        if let span { items[index].span = span }
    }

    /// The work ended: its card shows the result where it is; with an
    /// `action`, a tap on it opens what the work made.
    func end(_ id: Notice.ID, _ kind: Notice.Kind, _ title: String, _ detail: String? = nil, action: Notice.Action? = nil) {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            post(kind, title, detail, action: action)
            return
        }
        withAnimation(.snappy) {
            items[index].kind = kind
            items[index].title = title
            items[index].detail = detail
            items[index].action = action
            items[index].count = nil
            // A bar that was there fills up; none appears when there was none.
            let bar = items[index].fraction != nil || items[index].span != nil
            items[index].fraction = kind == .done && bar ? 1 : nil
            items[index].span = nil
            clear(sameSlotAs: kind, except: id)
        }
        if let notice = items.first(where: { $0.id == id }) { settle(notice) }
    }

    /// The work ended with nothing to say (cancelled).
    func drop(_ id: Notice.ID) { close(id) }

    func close(_ id: Notice.ID) {
        timers[id]?.cancel()
        timers[id] = nil
        withAnimation(.snappy) { items.removeAll { $0.id == id } }
    }

    // MARK: Errors

    /// While the server restarts as part of its update, and a short while
    /// after it is back (requests sent while it was away end late), a lost
    /// connection is a step of the update, not an error.
    @ObservationIgnored private var serverAwaySince: Date?
    @ObservationIgnored private var serverBackAt: Date?
    static let serverBackGrace: TimeInterval = 20

    func serverRestarting(_ restarting: Bool, now: Date = .now) {
        if restarting {
            serverAwaySince = now
            serverBackAt = nil
        } else if serverAwaySince != nil {
            serverAwaySince = nil
            serverBackAt = now
        }
    }

    func expectsServerAway(now: Date = .now) -> Bool {
        if serverAwaySince != nil { return true }
        guard let back = serverBackAt else { return false }
        return now.timeIntervalSince(back) < Self.serverBackGrace
    }

    /// An error, said in Polish with the server's words under it; a request
    /// cut short (a pull to refresh let go, a view gone) is no news, nor is
    /// the server gone for a moment while it updates.
    func fail(_ error: Error, in card: Notice.ID? = nil) {
        guard !error.isCancellation else {
            if let card { drop(card) }
            return
        }
        if error.isServerAway, expectsServerAway() {
            // Something asked of the server just then: say why, not "error".
            if let card { end(card, .info, "Serwer właśnie się aktualizuje", "Spróbuj ponownie za chwilę.") }
            return
        }
        let (title, detail) = Self.words(for: error)
        if let card { end(card, .error, title, detail) } else { fail(title, detail) }
    }

    static func words(for error: Error) -> (String, String?) {
        if let error = error as? BackendError {
            switch error {
            case let .http(status, body):
                let said = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["detail"]
                let detail = "Serwer odpowiedział \(status)" + (said.map { ": \($0)" } ?? "")
                if said?.hasPrefix("panel not configured") == true {
                    return ("Ramka nie jest jeszcze ustawiona", "Podaj jej adres w Połączeniu z ekranem.")
                }
                if said?.hasPrefix("panel") == true { return ("Ramka nie odpowiada", detail) }
                if let said, said.contains(where: { "ąćęłńóśźż".contains($0) }) {
                    // Already written for people, in Polish.
                    return (said.prefix(1).uppercased() + said.dropFirst(), nil)
                }
                switch status {
                case 401, 403: return ("Serwer nie przyjął tokenu", detail)
                case 404: return ("Serwer nie zna tej rzeczy", detail)
                case 409: return ("Teraz się nie da", detail)
                case 500...: return ("Błąd na serwerze", detail)
                default: return ("Serwer odmówił", detail)
                }
            case .invalidResponse: return ("Serwer odpowiedział coś niezrozumiałego", nil)
            case .notFound: return ("Nie znaleziono", nil)
            case .interrupted:
                return ("Przerwane, gdy aplikacja była w tle", "Nie wiadomo, czy serwer to dostał. Sprawdź i w razie potrzeby powtórz.")
            }
        }
        if let error = error as? URLError {
            let title = error.code == .timedOut ? "Serwer nie odpowiedział na czas" : "Brak połączenia z serwerem"
            return (title, error.localizedDescription)
        }
        return (error.localizedDescription, nil)
    }

    // MARK: Private

    @discardableResult
    private func post(_ kind: Notice.Kind, _ title: String, _ detail: String?, action: Notice.Action? = nil) -> Notice.ID {
        let notice = Notice(kind: kind, title: title, detail: detail, action: action)
        withAnimation(.snappy) {
            clear(sameSlotAs: kind, except: notice.id)
            items.append(notice)
        }
        settle(notice)
        return notice.id
    }

    /// One confirmation and one warning or error at a time.
    private func clear(sameSlotAs kind: Notice.Kind, except id: Notice.ID) {
        guard kind != .working else { return }
        // A card to open waits for its tap.
        let gone = items.filter {
            $0.id != id && $0.kind != .working && $0.action == nil && $0.kind.transient == kind.transient
        }
        for notice in gone {
            timers[notice.id]?.cancel()
            timers[notice.id] = nil
        }
        items.removeAll { notice in gone.contains { $0.id == notice.id } }
    }

    /// A result shown: felt, read out, and for a confirmation, gone after a
    /// while long enough to read it.
    private func settle(_ notice: Notice) {
        switch notice.kind {
        case .done: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error: UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .working, .info: break
        }
        announce(notice)
        guard notice.kind.transient, notice.action == nil else { return }
        let id = notice.id
        timers[id]?.cancel()
        timers[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.readingTime(notice)))
            guard !Task.isCancelled else { return }
            self?.close(id)
        }
    }

    /// 2.5 s and about a second for every 15 characters, at most 5 s.
    static func readingTime(_ notice: Notice) -> Double {
        let characters = notice.title.count + (notice.detail?.count ?? 0)
        return min(5, 2.5 + Double(characters) / 15)
    }

    private func announce(_ notice: Notice) {
        let text = [notice.title, notice.detail].compactMap { $0 }.joined(separator: ". ")
        AccessibilityNotification.Announcement(text).post()
    }
}

extension Error {
    /// The server could not be reached or cut the answer short: what a
    /// restart looks like from the phone (not the phone's own Wi-Fi gone).
    var isServerAway: Bool {
        if let error = self as? URLError {
            switch error.code {
            case .cannotConnectToHost, .networkConnectionLost, .timedOut, .cannotFindHost,
                 .dnsLookupFailed, .badServerResponse, .zeroByteResource:
                return true
            default:
                return false
            }
        }
        if case .invalidResponse? = self as? BackendError { return true }
        return false
    }
}
