import Foundation

/// One work as Galeria showed it on the whole screen: how long it lay there
/// and what was done with it (`POST /api/gallery/looks`). The server scores
/// it against the person's own pace and draws works like those looked at
/// long (Mateusz 2026-12-01: "Jeżeli dłużej lub ktoś wszedł w ekran »całe
/// dzieło« to zyskuje ono wyższą wagę").
struct GalleryLook: Codable, Equatable, Sendable {
    var id: String
    var ms: Int
    /// Held until it showed whole.
    var whole = false
    /// Its card opened.
    var card = false
    /// Opened out of the grid.
    var picked = false
    /// Gone back to after the next ones.
    var back = false
    /// Passed in a quick run of swipes: no look at all.
    var fast = false
}

/// Measures each work's time on Galeria's whole screen. Galeria tells it
/// which work is looked at now (`watch`, nil while the grid, a card, another
/// tab or the background is up); the time of one work adds up over such
/// breaks until another work is looked at. What is measured waits in
/// `take()` for the next ask for works.
@MainActor final class LookMeter {
    /// The longest look counted (the server holds to it as well).
    static let longest: TimeInterval = 60
    /// Quicker than this twice in a row: a run of swipes, no look.
    static let quick: TimeInterval = 1.2

    private var open: GalleryLook?
    private var since: Date?
    private var spent: TimeInterval = 0
    /// The last look ended, kept back until the next one tells whether
    /// the two were a quick run.
    private var tail: GalleryLook?
    private var ready: [GalleryLook] = []
    /// The furthest work looked at, by its place in Galeria's list.
    private var furthest = -1
    private var looked: Set<String> = []
    /// The work opened out of the grid, to be noted when it is looked at.
    private var pickedID: String?
    /// The works whose look-alikes were asked for already.
    private var asked: Set<String> = []

    /// `id` (at `index` among Galeria's works) is looked at now, or none.
    func watch(_ id: String?, index: Int?, now: Date = .now) {
        if let since {
            spent += now.timeIntervalSince(since)
            self.since = nil
        }
        guard let id else { return }
        if open?.id != id {
            finish()
            var look = GalleryLook(id: id, ms: 0)
            if let index {
                look.back = index < furthest && looked.contains(id)
                furthest = max(furthest, index)
            }
            if pickedID == id {
                look.picked = true
                pickedID = nil
            }
            looked.insert(id)
            open = look
            spent = 0
        }
        since = now
    }

    func picked(_ id: String) { pickedID = id }

    /// Held whole; true the first time for the work (its look-alikes are
    /// asked for then).
    func held(_ id: String) -> Bool {
        if open?.id == id { open?.whole = true }
        return asked.insert(id).inserted
    }

    /// Its card opened; true the first time (as `held`).
    func carded(_ id: String) -> Bool {
        if open?.id == id { open?.card = true }
        return asked.insert(id).inserted
    }

    /// The looks measured so far; with `all`, the one being looked at
    /// (ended: looked at again, it is a look of its own) and the last one
    /// too, as the app leaves.
    func take(all: Bool = false, now: Date = .now) -> [GalleryLook] {
        if all {
            watch(nil, index: nil, now: now)
            finish()
            if let tail { ready.append(tail) }
            tail = nil
        }
        defer { ready = [] }
        return ready
    }

    private func finish() {
        guard var look = open else { return }
        look.ms = Int(min(spent, Self.longest) * 1000)
        open = nil
        spent = 0
        if var last = tail {
            let quick = Int(Self.quick * 1000)
            if last.ms < quick, look.ms < quick, !last.whole, !last.card, !look.whole, !look.card {
                last.fast = true
                look.fast = true
            }
            ready.append(last)
        }
        tail = look
    }
}
