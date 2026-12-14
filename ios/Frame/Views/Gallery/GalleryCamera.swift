import SwiftUI
import UIKit

/// The grid's own measures (Mateusz 2026-11-24 18:31, 18:51: two views
/// only, the work on the whole screen and the grid): three columns of
/// small screens from edge to edge, thin gaps between them, three rows to
/// a screen. Every tile is the screen's own shape and cut as its page is
/// cut, so the way between a page and its tile is one picture growing or
/// shrinking, nothing swapped on the way.
struct GridMetrics: Equatable {
    static let columns = 3
    /// Between two tiles (Mateusz 2026-11-30 14:26, sketch B: "zostajemy
    /// przy B"; was 2). None at the screen's edges (16:34: "zrezygnować z
    /// marginesu 4pt przy brzegach - trochę szkoda miejsca").
    static let gap: CGFloat = 4
    static let margin: CGFloat = 0
    /// Rows the grid is laid out for above the screen's top: the work
    /// drawn back in a quick run of swipes is past the top by the time it
    /// is a tile (`GalleryView.sweep`), and the wall round it is seen
    /// before that.
    static let rowsAbove = 4

    let area: CGSize
    let tile: CGSize
    /// Each tile's corners: the screen's own, as small as the tile is
    /// (Mateusz 2026-11-30 13:52: "dzieła z zaokrąglonymi narożami jak
    /// ekran telefonu"). The pages shrunk into a tile are cut by the
    /// screen's corners (`GalleryView.pagesCorner`), so on the way they are
    /// the same corners growing or shrinking.
    let corner: CGFloat

    init(area: CGSize, scale: CGFloat = 3) {
        self.area = area
        let columns = CGFloat(Self.columns)
        let width = max((area.width - 2 * Self.margin - Self.gap * (columns - 1)) / columns, 0)
        let height = area.width > 0 ? width * area.height / area.width : 0
        let scale = max(scale, 1)
        // A whole number of pixels: every row lies on the pixel grid.
        tile = CGSize(width: width, height: (height * scale).rounded() / scale)
        corner = area.width > 0 ? ScreenCorner.radius(of: area) * width / area.width : 0
    }

    /// From one row's top to the next.
    var pitch: CGFloat { tile.height + Self.gap }
    var above: CGFloat { CGFloat(Self.rowsAbove) * pitch }

    /// Where the nth cell lies in the grid, its first row's top at 0.
    func cell(_ n: Int) -> CGRect {
        let n = max(n, 0)
        return CGRect(
            x: Self.margin + CGFloat(n % Self.columns) * (tile.width + Self.gap), y: CGFloat(n / Self.columns) * pitch,
            width: tile.width, height: tile.height
        )
    }

    /// The cell at a point of the grid; nil in a gap or outside it.
    func index(at point: CGPoint) -> Int? {
        let x = point.x - Self.margin
        guard tile.width > 0, pitch > 0, x >= 0, point.y >= 0 else { return nil }
        let column = Int(x / (tile.width + Self.gap)), row = Int(point.y / pitch)
        guard column < Self.columns else { return nil }
        let n = row * Self.columns + column
        return cell(n).contains(point) ? n : nil
    }
}

/// Where the work shown lies between its page and its tile. The pages and
/// the grid are both drawn through it: the grid grown about the work's
/// tile till the tile is where the work is (`WallZoom`), the pages shrunk
/// into the same place over it (`WindowZoom`). One rectangle moves and
/// both follow, so the two can never part (Mateusz 2026-11-24 17:23:
/// "Powrót z siatki … bardzo skacze"; they were two layers set to meet by
/// two reckonings).
@MainActor @Observable final class GalleryCamera {
    /// The pages and the grid are drawn through it.
    var on = false
    /// The screen, and the work's tile where the grid has it at rest.
    var screen = CGRect.zero
    var tile = CGRect.zero
    /// Where the work's page lies now, the grid drawn round it.
    var hero = CGRect.zero
    /// Where the pages' window lies now: the page's own place, but for the
    /// page still on its way in from below (`GalleryView.sweep`).
    var window = CGRect.zero
    /// The work's cell in the grid: the others run in to it (`Converge`).
    var cell: Int?
    /// On the way into the grid (else out of it, to the work).
    var entering = true

    /// How far between the page (0) and the tile (1), and how far below
    /// that a finger has dragged it.
    @ObservationIgnored private(set) var z: CGFloat = 0
    @ObservationIgnored private(set) var drop: CGFloat = 0

    /// `sprung`: a little past either end, as a spring goes (`sprung`).
    func pose(_ z: CGFloat, drop: CGFloat = 0, sprung: Bool = false) {
        self.z = sprung ? min(max(z, -Self.past), 1 + Self.past) : min(max(z, 0), 1)
        self.drop = drop
        var rect = Self.between(screen, tile, self.z).offsetBy(dx: 0, dy: drop)
        if self.z > 1, tile.width > 0 {
            // Past the tile, the wall draws in about the screen's middle,
            // as little at every edge: about a tile in a side column it
            // came away from the far edge only, a wall pushed aside
            // (run 30).
            let small = rect.width / tile.width
            rect = CGRect(
                x: screen.midX + (tile.minX - screen.midX) * small, y: screen.midY + (tile.minY - screen.midY) * small + drop,
                width: tile.width * small, height: tile.height * small
            )
        }
        hero = rect
        window = rect
    }

    /// The page drawn back `z` of the way into its tile: its width shrinks
    /// evenly to the eye (by the same share each moment), and it moves as
    /// it shrinks, about the one point that is the same in both.
    nonisolated static func between(_ page: CGRect, _ tile: CGRect, _ z: CGFloat) -> CGRect {
        guard page.width > 0, tile.width > 0, abs(page.width - tile.width) > 0.01 else { return z >= 0.5 ? tile : page }
        let z = min(max(z, -past), 1 + past)
        let width = page.width * pow(tile.width / page.width, z)
        let share = (page.width - width) / (page.width - tile.width)
        let height = page.height + (tile.height - page.height) * share
        let middle = CGPoint(
            x: page.midX + (tile.midX - page.midX) * share, y: page.midY + (tile.midY - page.midY) * share
        )
        return CGRect(x: middle.x - width / 2, y: middle.y - height / 2, width: width, height: height)
    }

    /// How much further out than its place in the wall a tile `d` cells
    /// from the work lies while the work is `z` of the way to its tile: the
    /// tiles about it run in a little after it, the far ones later, and on
    /// the way out run off ahead of it (Mateusz 2026-11-30 16:34: "okoliczne
    /// dzieła ‚dolatywać’ z lekkim opóźnieniem jakby dobiegać do dzieła";
    /// 17:01, both ways). A tile is as far along as the work was
    /// `lag * d * bulge` of the way before, nothing at either end; 1 is its
    /// own place. The bulge is early on the way in and on the way out alike,
    /// so the tiles are in before the work is (18:06 after 1.145.461:
    /// "powinny od początku być bliżej i dynamiczniej / wcześniej dobiec").
    nonisolated static func spread(_ z: CGFloat, cells d: CGFloat, ratio: CGFloat, entering: Bool = true) -> CGFloat {
        guard ratio > 0, ratio < 1, d > 0 else { return 1 }
        let z = min(max(z, 0), 1)
        // Highest (1) a third of the way from where the way starts.
        let bulge = 27 / 4 * (entering ? z * (1 - z) * (1 - z) : z * z * (1 - z))
        let behind = max(z - lag * d * bulge, 0)
        return pow(ratio, behind - z)
    }

    /// How far behind the work a tile a cell away is at most, of the way.
    nonisolated static let lag: CGFloat = 0.09

    /// How far the work is between its page (0) and its tile (1), by its
    /// width now: whichever way drew it there (a finger, a settle, a sweep).
    nonisolated static func way(hero: CGRect, screen: CGRect, tile: CGRect) -> CGFloat {
        guard screen.width > 0, tile.width > 0, tile.width < screen.width, hero.width > 0 else { return 1 }
        return min(max(log(hero.width / screen.width) / log(tile.width / screen.width), 0), 1)
    }

    /// How far past the page or the tile a spring may take the work.
    nonisolated static let past: CGFloat = 0.1

    /// As a spring goes: off at once, a little past its end (2% of the
    /// way) and back to it, all within the time given (Mateusz 2026-11-28
    /// 14:41, of the grid by the swipe from the left edge and of the way
    /// out of a tile: "mogłoby być dynamiczniejsze? Bardziej sprężyste?").
    nonisolated static func sprung(_ t: CGFloat) -> CGFloat {
        let t = min(max(t, 0), 1)
        guard t < 1 else { return 1 }
        // Damped 0.78 of the critical, a thousandth left at the end.
        let decay: CGFloat = 6.9, turn: CGFloat = 5.53
        return 1 - exp(-decay * t) * (cos(turn * t) + decay / turn * sin(turn * t))
    }

    /// Slow at both ends.
    nonisolated static func ease(_ t: CGFloat) -> CGFloat {
        let t = min(max(t, 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Quick, then settling.
    nonisolated static func out(_ t: CGFloat, power: CGFloat = 5) -> CGFloat {
        1 - pow(1 - min(max(t, 0), 1), power)
    }
}

/// The grid grown about the work's tile, the tile where the work is.
struct WallZoom: ViewModifier {
    let camera: GalleryCamera

    func body(content: Content) -> some View {
        let tile = camera.tile, hero = camera.hero, screen = camera.screen
        let on = camera.on && tile.width > 0 && screen.width > 0 && screen.height > 0
        content.modifier(
            Seen(
                scale: on ? hero.width / tile.width : 1,
                anchor: on
                    ? UnitPoint(x: (tile.midX - screen.minX) / screen.width, y: (tile.midY - screen.minY) / screen.height)
                    : .center,
                moved: on ? CGSize(width: hero.midX - tile.midX, height: hero.midY - tile.midY) : .zero
            ).ignoredByLayout()
        )
    }
}

/// A tile of the wall moved out from the work's as far as `spread` says,
/// in the wall's own measures (`WallZoom` scales it with the rest).
struct Converge: ViewModifier {
    let camera: GalleryCamera
    let n: Int
    let places: GridPlaces

    func body(content: Content) -> some View {
        content.offset(shift)
    }

    private var shift: CGSize {
        guard camera.on, let at = camera.cell, at != n else { return .zero }
        let screen = camera.screen, tile = camera.tile
        let ratio = screen.width > 0 ? tile.width / screen.width : 1
        let z = GalleryCamera.way(hero: camera.hero, screen: screen, tile: tile)
        guard z > 0, z < 1 else { return .zero }
        let d = places.apart(n, at)
        let k = GalleryCamera.spread(z, cells: d, ratio: ratio, entering: camera.entering)
        let mine = places.cell(n), its = places.cell(at)
        return CGSize(width: (mine.midX - its.midX) * (k - 1), height: (mine.midY - its.midY) * (k - 1))
    }
}

/// Scaled about a point of its own and moved, to the eye only. With
/// `scaleEffect` and `offset` a scroll view near the screen's edges took
/// the way it had been moved for the safe area's: for the last tenth of
/// a second of the way from a tile the pages had 47 points, then 2, then
/// none above them, and were scrolled as far out of place (the probe's
/// trace of 2026-11-24).
private struct Seen: GeometryEffect {
    var scale: CGFloat
    var anchor: UnitPoint
    var moved: CGSize

    func effectValue(size: CGSize) -> ProjectionTransform {
        let about = CGPoint(x: anchor.x * size.width, y: anchor.y * size.height)
        return ProjectionTransform(
            CGAffineTransform(translationX: about.x + moved.width, y: about.y + moved.height)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: -about.x, y: -about.y)
        )
    }
}

/// The pages shrunk into the work's place.
struct WindowZoom: ViewModifier {
    let camera: GalleryCamera

    func body(content: Content) -> some View {
        let window = camera.window, screen = camera.screen
        let on = camera.on && window.width > 0 && screen.width > 0
        // Cut by the screen's own corners while the grid is laid, shrunk
        // with them: in a tile they are the tile's (`GridMetrics.corner`),
        // on the whole screen the screen's, so nothing is seen of the cut.
        // Always cut (0 when not): a modifier come and gone would make the
        // pages' scroll view anew.
        let corner = on ? ScreenCorner.radius(of: screen.size) : 0
        content.clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous)).modifier(
            Seen(
                scale: on ? window.width / screen.width : 1, anchor: .center,
                moved: on ? CGSize(width: window.midX - screen.midX, height: window.midY - screen.midY) : .zero
            ).ignoredByLayout()
        )
    }
}

/// How fast the pages are swiped (points a second, down the works) and
/// where they are, for the grid to flow on as fast (Mateusz 2026-11-24
/// 14:06: "Prędkość powinna być zgodna z ostatnim machnięciem").
@MainActor final class SwipeFlow {
    private var samples: [(time: CFTimeInterval, speed: CGFloat)] = []
    private var last: (time: CFTimeInterval, y: CGFloat)?
    /// How far the pages are scrolled now.
    private(set) var y: CGFloat = 0
    /// How tall the pages are, all of them: more than nothing once they
    /// are laid out.
    var tall: CGFloat = 0

    func note(_ y: CGFloat) {
        let now = CACurrentMediaTime()
        if let last, now - last.time > 0.001 {
            samples.append((now, (y - last.y) / CGFloat(now - last.time)))
            samples.removeAll { now - $0.time > Self.window }
        }
        last = (now, y)
        self.y = y
    }

    /// The speed of the last moments, down the works (0 the other way).
    var speed: CGFloat {
        let now = CACurrentMediaTime()
        let late = samples.filter { now - $0.time <= Self.window }.map(\.speed)
        guard !late.isEmpty else { return 0 }
        return max(late.reduce(0, +) / CGFloat(late.count), 0)
    }

    private static let window: CFTimeInterval = 0.07
}

/// A step each frame of the screen: the work drawn back, the grid flowing
/// on after a swipe and slowing as a flicked list does.
@MainActor final class Coast: NSObject {
    private var link: CADisplayLink?
    private var last: CFTimeInterval?
    private var clock: CFTimeInterval = 0
    private var step: ((CFTimeInterval) -> Bool)?

    /// The most its clock goes on between two steps, in frames of the
    /// screen: a frame that came late is a short wait, never a leap on
    /// the way (Mateusz 2026-11-28 13:04, of the ways to the grid and out
    /// of it: "nie jest płynne … coś dziwnie przeskakuje"; out of a tile
    /// the pages were laid for some 70 ms after the tap, and the way began
    /// a fifth gone).
    nonisolated static let most: Double = 2

    /// `step` is given the seconds since the start, as the frames shown
    /// count them (`most`); false ends it.
    func run(_ step: @escaping (CFTimeInterval) -> Bool) {
        stop()
        self.step = step
        clock = 0
        last = nil
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        step = nil
    }

    var running: Bool { link != nil }

    /// How far the clock goes on for a frame due `gone` seconds after the
    /// one before, each `frame` seconds long.
    nonisolated static func pace(_ gone: CFTimeInterval, frame: CFTimeInterval) -> CFTimeInterval {
        min(max(gone, 0), max(frame, 1.0 / 120) * most)
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let step else { return }
        let ran = self.link
        let frame = link.targetTimestamp - link.timestamp
        clock += Self.pace(last.map { link.targetTimestamp - $0 } ?? frame, frame: frame)
        last = link.targetTimestamp
        // Ended, unless the step started another run itself.
        if !step(clock), self.link === ran { stop() }
    }
}

/// Telling swiping past from looking: so many works in a row, each left
/// this soon (Mateusz 2026-11-24 08:30: "nie pojedyncze dzieło tylko
/// serię"). The quicker the swipes, the fewer it takes (2026-11-25 08:43:
/// "6 dzieł oglądanych po 1,5 s … 12 dzieł oglądanych po mniej niż 3 s
/// też przechodzi w siatkę … 3 kolejne dzieła obejrzane po mniej niż
/// 0,8 s także … A może pomiędzy tymi założeniami da się zrobić jakieś
/// płynne przejście?"): his three marks, and for every number of works
/// between two of them the seconds between theirs. Before that it was
/// eight works within a second and a half each.
struct SwipeSpeed {
    /// So many works in a row, each reached within so many seconds of the
    /// one before: the fewest and quickest first.
    static let marks: [(works: Int, within: TimeInterval)] = [(3, 0.8), (6, 1.5), (12, 3)]

    /// Within how many seconds of the one before each of `works` in a row
    /// is reached for the grid to come; nil for fewer than the fewest. A
    /// longer run than the longest is held to the longest's.
    static func within(_ works: Int, pace: Double = 1) -> TimeInterval? {
        guard pace < GalleryPace.never else { return nil }
        let scaled = Self.marks(pace: pace)
        guard let first = scaled.first, let last = scaled.last, works >= first.works else { return nil }
        guard works < last.works else { return last.within }
        for (low, high) in zip(scaled, scaled.dropFirst()) where works <= high.works {
            let share = Double(works - low.works) / Double(high.works - low.works)
            return low.within + (high.within - low.within) * share
        }
        return last.within
    }

    /// His marks with their seconds over the pace (`GalleryPace`): the
    /// works stay his, each has to go by quicker.
    static func marks(pace: Double) -> [(works: Int, within: TimeInterval)] {
        Self.marks.map { ($0.works, $0.within / max(pace, 1)) }
    }

    /// `GalleryPace`; nil reads the owner's slider at every work, so a
    /// change holds at once.
    var pace: Double?

    init(pace: Double? = nil) { self.pace = pace }

    /// When the last works were reached, the newest last.
    private var times: [Date] = []

    /// A work reached; true when the run is quick enough for the grid:
    /// the last so many works each came soon enough after the one before
    /// for a run of that many.
    mutating func reached(at now: Date = .now) -> Bool {
        let pace = self.pace ?? GalleryPace.current
        let most = Self.marks(pace: pace).last?.works ?? 0
        times.append(now)
        if times.count > most { times.removeFirst(times.count - most) }
        var slowest: TimeInterval = 0
        for back in 1 ..< max(times.count, 1) {
            let newer = times[times.count - back], older = times[times.count - back - 1]
            slowest = max(slowest, newer.timeIntervalSince(older))
            if let within = Self.within(back + 1, pace: pace), slowest < within { return true }
        }
        return false
    }

    mutating func reset() { times = [] }
}

/// How quickly each work of a run has to go by for the grid, the owner's
/// slider in Konfiguracja → Wyświetlanie for every phone in the house
/// (`GET`/`PUT /api/gallery/pace`; 07:06 UTC: "Chcę ustawiać tempo dla
/// wszystkich domowników jako właściciel"), kept on each phone as the
/// server last told it (Mateusz 2026-12-14 01:07 UTC: "za szybko
/// przechodzi w tryb siatki przy szybkim przeglądaniu. Daj właścicielowi
/// opcję ustawienia tempa w konfiguracji. Suwak?"; 01:16: "Musi być
/// później. Minimum to stan aktualny."; 07:08, of the works' number
/// changed instead: "mi chodziło o czas w jakim są oglądane"). The
/// seconds of his three marks over the pace, their works as they are: 1
/// is the marks as he set them on 2026-11-25 (the slider's left end), 2
/// asks for 3 works within 0.4 s each, 6 within 0.75 s or 12 within 1.5 s,
/// and the right end never brings the grid by swiping, only by a swipe
/// down or a pinch.
enum GalleryPace {
    static let key = "gallery.pace"
    /// Quicker swipes than his marks ask, as the grid came too soon with them.
    static let standard = 2.0
    static let range: ClosedRange<Double> = 1 ... 4.5
    static let step = 0.5
    /// At or past this, a run of swipes never brings the grid.
    static let never = 4.25

    static var current: Double {
        guard let set = UserDefaults.standard.object(forKey: key) as? Double else { return standard }
        return held(set)
    }

    static func held(_ pace: Double) -> Double { min(max(pace, range.lowerBound), range.upperBound) }

    /// What the server says, kept for Galeria to go by.
    static func keep(_ set: GalleryPaceSet) {
        UserDefaults.standard.set(held(set.pace), forKey: key)
    }

    /// What the slider at `pace` means, in a sentence.
    static func label(_ pace: Double) -> String {
        guard pace < never else {
            return "Przewijanie nigdy nie przechodzi w siatkę. Siatka tylko po machnięciu w dół z górnej części ekranu albo szczypnięciu."
        }
        func seconds(_ value: TimeInterval) -> String {
            var said = String(format: "%.2f", value)
            while said.hasSuffix("0") { said.removeLast() }
            if said.hasSuffix(".") { said.removeLast() }
            return said.replacingOccurrences(of: ".", with: ",")
        }
        let marks = SwipeSpeed.marks(pace: pace)
        guard marks.count == 3 else { return "" }
        let said = "Siatka przychodzi, gdy \(marks[0].works) dzieła z rzędu miną w mniej niż \(seconds(marks[0].within)) s każde, "
            + "\(marks[1].works) w mniej niż \(seconds(marks[1].within)) s albo \(marks[2].works) w mniej niż \(seconds(marks[2].within)) s."
        return pace <= range.lowerBound ? said + " Tak było dotąd." : said
    }
}

/// The household's pace as the server keeps it (`GalleryPace`).
struct GalleryPaceSet: Codable, Equatable, Sendable {
    var pace = GalleryPace.standard
}

/// The works swiped to one after another, told from the pages' scroll
/// itself: a work is reached once most of it is in, still on its way, so
/// the grid can come while the pages move (Mateusz 2026-11-24 19:12: the
/// drawing back "w biegu").
@MainActor final class SwipeRun {
    /// How much of a page is in when it counts as reached.
    static let reachedAt: CGFloat = 0.65

    private var speed: SwipeSpeed
    private var last = 0

    /// `SwipeSpeed.pace`: nil for the owner's slider.
    init(pace: Double? = nil) { speed = SwipeSpeed(pace: pace) }

    /// The pages scrolled to `y`, each `height` tall: the page reached when
    /// that ends a quick run down the works, else nil.
    func scrolled(to y: CGFloat, height: CGFloat, at now: Date = .now) -> Int? {
        guard height > 0 else { return nil }
        let at = Int((y / height + (1 - Self.reachedAt)).rounded(.down))
        guard at != last else { return nil }
        let forward = at > last
        last = at
        guard forward else {
            speed.reset()
            return nil
        }
        return speed.reached(at: now) ? at : nil
    }

    func reset(at index: Int) {
        speed.reset()
        last = index
    }
}

/// Where on the screen a swipe down asks for the grid (Mateusz 2026-11-24
/// 19:28: "machnięcie w dół może mieć dwie funkcje - w zależności od tego
/// z którego punktu przeciągamy"; 19:30: "blisko górną połowę ekranu";
/// 19:31: "ustalać te granice na podstawie pierwszych machnięć do góry …
/// sprawdzić gdzie jest granica powyżej nich"): above the line the grid,
/// below it the work before, as ever. The line is learnt from where the
/// swipes up start, the thumb's own place: a little above the highest of
/// them, and never outside a sensible band, so the grid can always be
/// reached and a swipe from the thumb's place never brings it.
enum SwipeZone {
    static let key = "gallery.swipe.starts"
    /// Swipes remembered, and how many it takes before they move the line.
    static let kept = 40
    static let few = 6
    /// The line before anything is learnt, as a share of the screen's
    /// height from its top, and the band it stays in.
    static let first = 0.45
    static let band = 0.25 ... 0.5
    /// How far above the swipes the line is put.
    static let margin = 0.06

    /// The line for swipes up that started at these shares of the height.
    static func line(_ starts: [Double]) -> Double {
        guard starts.count >= few else { return first }
        let sorted = starts.sorted()
        // The highest of them, but for a stray one in ten.
        let high = sorted[min(Int(Double(sorted.count) * 0.1), sorted.count - 1)]
        return min(max(high - margin, band.lowerBound), band.upperBound)
    }

    @MainActor private static var starts: [Double] = (UserDefaults.standard.array(forKey: key) as? [Double]) ?? []

    /// The line as learnt so far.
    @MainActor static var current: Double { line(starts) }

    /// A swipe up started at this share of the screen's height.
    @MainActor static func note(_ share: Double) {
        guard share > 0, share < 1 else { return }
        starts.append(share)
        if starts.count > kept { starts.removeFirst(starts.count - kept) }
        UserDefaults.standard.set(starts, forKey: key)
    }
}

/// `-galleryLog <path>` (the simulator's probe, `GalleryProbeTests`): what
/// Galeria did and when, a line each.
enum GalleryLog {
    @MainActor private static let path = UserDefaults.standard.string(forKey: "galleryLog")
    /// Every frame of a move, with `-galleryTrace YES` beside the log.
    @MainActor private static let traced = UserDefaults.standard.bool(forKey: "galleryTrace")

    @MainActor static func trace(_ what: @autoclosure () -> String) {
        if traced { note(what()) }
    }

    @MainActor static var tracing: Bool { traced }

    @MainActor static func note(_ what: @autoclosure () -> String) {
        guard let path else { return }
        // The clock's own time, as the probe's steps and the film have it.
        let line = String(format: "%.3f %@\n", Date().timeIntervalSince1970, what())
        guard let data = line.data(using: .utf8) else { return }
        if let file = FileHandle(forWritingAtPath: path) {
            file.seekToEndOfFile()
            file.write(data)
            try? file.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: data)
        }
    }
}
