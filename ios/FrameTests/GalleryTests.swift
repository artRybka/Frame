import SwiftUI
import XCTest
@testable import Frame

/// Galeria's two views and the way between them (Mateusz 2026-11-24): the
/// grid's measures, the camera, the run of quick swipes, and where a swipe
/// down asks for the grid.
final class GalleryTests: XCTestCase {
    private let screen = CGSize(width: 402, height: 874)

    func testGridFillsTheScreenWithinItsMargins() {
        let metrics = GridMetrics(area: screen, scale: 3)
        // Three tiles, two gaps and two margins are the screen's width.
        XCTAssertEqual(
            metrics.tile.width * 3 + GridMetrics.gap * 2 + GridMetrics.margin * 2, screen.width, accuracy: 0.001
        )
        XCTAssertEqual(metrics.cell(0).minX, GridMetrics.margin, accuracy: 0.001)
        XCTAssertEqual(metrics.cell(2).maxX, screen.width - GridMetrics.margin, accuracy: 0.001)
        // The tile's corners are the screen's, as small as the tile.
        XCTAssertEqual(metrics.corner, 62 * metrics.tile.width / screen.width, accuracy: 0.001)
        // Each tile is the screen's own shape, on whole pixels.
        XCTAssertEqual(metrics.tile.height / metrics.tile.width, screen.height / screen.width, accuracy: 0.002)
        XCTAssertEqual((metrics.tile.height * 3).rounded(), metrics.tile.height * 3, accuracy: 0.0001)
        // Three rows to a screen, and a part of the fourth.
        XCTAssertEqual(metrics.pitch * 3, screen.height, accuracy: 30)
        XCTAssertLessThan(metrics.pitch * 3, screen.height)
    }

    func testCellsAndPointsAgree() {
        let metrics = GridMetrics(area: screen, scale: 3)
        for n in [0, 1, 2, 3, 7, 100] {
            let cell = metrics.cell(n)
            XCTAssertEqual(metrics.index(at: CGPoint(x: cell.midX, y: cell.midY)), n)
        }
        // The middle column's middle is the screen's.
        XCTAssertEqual(metrics.cell(4).midX, screen.width / 2, accuracy: 0.001)
        // In a gap, no cell.
        XCTAssertNil(metrics.index(at: CGPoint(x: GridMetrics.margin + metrics.tile.width + 1, y: 10)))
        XCTAssertNil(metrics.index(at: CGPoint(x: -5, y: 10)))
    }

    func testCameraGoesFromThePageToItsTile() {
        let page = CGRect(origin: .zero, size: screen)
        let metrics = GridMetrics(area: screen, scale: 3)
        let tile = metrics.cell(4)
        XCTAssertEqual(GalleryCamera.between(page, tile, 0), page)
        let end = GalleryCamera.between(page, tile, 1)
        XCTAssertEqual(end.minX, tile.minX, accuracy: 0.001)
        XCTAssertEqual(end.minY, tile.minY, accuracy: 0.001)
        XCTAssertEqual(end.width, tile.width, accuracy: 0.001)
        // Halfway it is between the two in size and in place, and the
        // point the two share stays where it is: one zoom, no slide.
        let half = GalleryCamera.between(page, tile, 0.5)
        XCTAssertGreaterThan(half.width, tile.width)
        XCTAssertLessThan(half.width, page.width)
        let scale = tile.width / page.width
        let fixed = (tile.midY - page.midY * scale) / (1 - scale)
        let halfScale = half.width / page.width
        XCTAssertEqual(half.midY, fixed + (page.midY - fixed) * halfScale, accuracy: 0.01)
    }

    /// The tiles about the work run in after it and off ahead of it, the
    /// far ones more, and lie in their places at either end (Mateusz
    /// 2026-11-30 16:34).
    func testTilesRunInToTheWork() {
        let ratio: CGFloat = 0.32
        XCTAssertEqual(GalleryCamera.spread(1, cells: 1, ratio: ratio), 1, accuracy: 0.0001)
        XCTAssertEqual(GalleryCamera.spread(0, cells: 1, ratio: ratio), 1, accuracy: 0.0001)
        let near = GalleryCamera.spread(0.5, cells: 1, ratio: ratio)
        let far = GalleryCamera.spread(0.5, cells: 2, ratio: ratio)
        XCTAssertGreaterThan(near, 1)
        XCTAssertGreaterThan(far, near)
        XCTAssertEqual(GalleryCamera.spread(0.5, cells: 0, ratio: ratio), 1)
        // In early: further out a third of the way than two thirds, and
        // the other way round on the way out.
        XCTAssertGreaterThan(
            GalleryCamera.spread(1.0 / 3, cells: 1, ratio: ratio), GalleryCamera.spread(2.0 / 3, cells: 1, ratio: ratio)
        )
        XCTAssertLessThan(
            GalleryCamera.spread(1.0 / 3, cells: 1, ratio: ratio, entering: false),
            GalleryCamera.spread(2.0 / 3, cells: 1, ratio: ratio, entering: false)
        )
        // The work's own way, read back from its width.
        let page = CGRect(origin: .zero, size: screen)
        let tile = GridMetrics(area: screen, scale: 3).cell(4)
        let half = GalleryCamera.between(page, tile, 0.4)
        XCTAssertEqual(GalleryCamera.way(hero: half, screen: page, tile: tile), 0.4, accuracy: 0.001)
    }

    /// How many works swiped past bring the grid, by how quickly (Mateusz
    /// 2026-11-25 08:43: six within 1.5 s each, twelve within 3 s, three
    /// within 0.8 s, "płynne przejście" between them).
    @MainActor
    func testQuickRunBringsTheGrid() {
        let height: CGFloat = 874
        /// The page at which a run of swipes `apart` seconds apart brings
        /// the grid, nil when none of `pages` does.
        func comes(apart: TimeInterval, pages: Int = 20) -> Int? {
            let run = SwipeRun(pace: 1)
            var now = Date(timeIntervalSince1970: 1000)
            for page in 1 ... pages {
                now += apart
                // Half in: not reached yet.
                XCTAssertNil(run.scrolled(to: (CGFloat(page) - 0.5) * height, height: height, at: now))
                if let reached = run.scrolled(to: (CGFloat(page) - 0.3) * height, height: height, at: now) {
                    return reached
                }
            }
            return nil
        }
        // His three marks.
        XCTAssertEqual(comes(apart: 0.7), 3)
        XCTAssertEqual(comes(apart: 1.4), 6)
        XCTAssertEqual(comes(apart: 2.9), 12)
        // Between them, as many works as lie between.
        XCTAssertEqual(comes(apart: 1.0), 4)
        XCTAssertEqual(comes(apart: 1.2), 5)
        XCTAssertEqual(comes(apart: 1.9), 8)
        XCTAssertEqual(comes(apart: 2.4), 10)
        // Looked at for three seconds and more: never.
        XCTAssertNil(comes(apart: 3.0))
        XCTAssertNil(comes(apart: 5))
    }

    func testTheSecondsBetweenTheMarks() {
        XCTAssertNil(SwipeSpeed.within(2))
        XCTAssertEqual(SwipeSpeed.within(3) ?? 0, 0.8, accuracy: 0.0001)
        XCTAssertEqual(SwipeSpeed.within(6) ?? 0, 1.5, accuracy: 0.0001)
        XCTAssertEqual(SwipeSpeed.within(9) ?? 0, 2.25, accuracy: 0.0001)
        XCTAssertEqual(SwipeSpeed.within(12) ?? 0, 3, accuracy: 0.0001)
        XCTAssertEqual(SwipeSpeed.within(40) ?? 0, 3, accuracy: 0.0001)
        // Never less for more works: a longer run may be a slower one.
        for works in 3 ..< 12 {
            XCTAssertLessThan(SwipeSpeed.within(works) ?? 0, SwipeSpeed.within(works + 1) ?? 0)
        }
    }

    func testThePaceShortensTheMarksSeconds() {
        // The owner's slider (2026-12-14 07:08): his marks' seconds over
        // the pace, their works his; never later than his marks.
        XCTAssertNil(SwipeSpeed.within(2, pace: 2))
        XCTAssertEqual(SwipeSpeed.within(3, pace: 2) ?? 0, 0.4, accuracy: 0.0001)
        XCTAssertEqual(SwipeSpeed.within(6, pace: 2) ?? 0, 0.75, accuracy: 0.0001)
        XCTAssertEqual(SwipeSpeed.within(12, pace: 2) ?? 0, 1.5, accuracy: 0.0001)
        XCTAssertEqual(SwipeSpeed.within(3, pace: 0.5) ?? 0, 0.8, accuracy: 0.0001)
        for works in 3 ... 30 {
            XCTAssertLessThan(SwipeSpeed.within(works, pace: 2) ?? 0, SwipeSpeed.within(works, pace: 1) ?? 0)
        }
        // The slider's right end: never by swiping.
        XCTAssertNil(SwipeSpeed.within(40, pace: GalleryPace.range.upperBound))
        XCTAssertEqual(GalleryPace.standard, 2)
        XCTAssertEqual(GalleryPace.label(2), "Siatka przychodzi, gdy 3 dzieła z rzędu miną w mniej niż 0,4 s każde, 6 w mniej niż 0,75 s albo 12 w mniej niż 1,5 s.")
        XCTAssertTrue(GalleryPace.label(1).hasSuffix("12 w mniej niż 3 s. Tak było dotąd."))
        XCTAssertTrue(GalleryPace.label(4.5).hasPrefix("Przewijanie nigdy"))
    }

    func testTheHouseholdsPaceIsHeldToTheSlider() {
        // What the server says is kept within the slider (2026-12-14).
        XCTAssertEqual(GalleryPace.held(0.6), 1)
        XCTAssertEqual(GalleryPace.held(9), 4.5)
        XCTAssertEqual(GalleryPace.held(3), 3)
        XCTAssertEqual(GalleryPaceSet().pace, GalleryPace.standard)
    }

    @MainActor
    func testALaterPaceNeedsQuickerSwipes() {
        let height: CGFloat = 874
        func comes(apart: TimeInterval, pace: Double) -> Int? {
            let run = SwipeRun(pace: pace)
            var now = Date(timeIntervalSince1970: 1000)
            for page in 1 ... 30 {
                now += apart
                if let reached = run.scrolled(to: (CGFloat(page) - 0.3) * height, height: height, at: now) {
                    return reached
                }
            }
            return nil
        }
        XCTAssertEqual(comes(apart: 0.7, pace: 1), 3)
        XCTAssertEqual(comes(apart: 0.7, pace: 2), 6)
        XCTAssertEqual(comes(apart: 0.35, pace: 2), 3)
        XCTAssertNil(comes(apart: 1.6, pace: 2))
        XCTAssertNil(comes(apart: 0.1, pace: 4.5))
    }

    @MainActor
    func testAPauseAndTheWayBackStartTheRunAgain() {
        let height: CGFloat = 874
        var now = Date(timeIntervalSince1970: 1000)
        // Two quick works, a long look, two quick ones again: no three in
        // a row, and not enough slower ones either.
        let run = SwipeRun(pace: 1)
        for (page, apart) in [(1, 0.5), (2, 0.5), (3, 6), (4, 0.5)] {
            now += apart
            XCTAssertNil(run.scrolled(to: CGFloat(page) * height, height: height, at: now), "page \(page)")
        }
        now += 0.5
        XCTAssertEqual(run.scrolled(to: 5 * height, height: height, at: now), 5)
        // Quick ones, but every third a step back: the run starts again.
        let other = SwipeRun(pace: 1)
        for page in [1, 2, 1, 2, 3, 2, 3, 4, 3, 4] {
            now += 0.4
            XCTAssertNil(other.scrolled(to: CGFloat(page) * height, height: height, at: now), "page \(page)")
        }
    }

    /// The grid has no empty squares before its first work (Mateusz
    /// 2026-11-25: "widać puste kwadraty"): the works shown above the one
    /// it is entered from fill their rows, that one in the middle column.
    func testTheGridsFirstRowIsFull() {
        XCTAssertEqual(GalleryView.history(before: 0), 0)
        for index in 1 ... 200 {
            let above = GalleryView.history(before: index)
            let most = min(index, GalleryView.seen)
            XCTAssertEqual(above % GridMetrics.columns, 1, "the work at \(index) is not in the middle column")
            XCTAssertLessThanOrEqual(above, most)
            XCTAssertLessThanOrEqual(most - above, 2, "more than two works left out above \(index)")
        }
        // With two works above the one Galeria starts with, none looked
        // at since is left out: only those two, as the rows need.
        XCTAssertEqual(GalleryView.history(before: 2), 1)
        XCTAssertEqual(GalleryView.history(before: 3), 1)
        XCTAssertEqual(GalleryView.history(before: 4), 4)
    }

    /// A grid laid once keeps every work in its square (Mateusz
    /// 2026-11-28: "dzieło na siatce się podmienia"): come back to from
    /// another of its works, its first work is the same.
    func testAGridLaidBeforeKeepsItsFirstWork() {
        // Never laid: as `history` says.
        XCTAssertEqual(GalleryView.kept(first: nil, for: 7), GalleryView.history(before: 7))
        // Laid with the work at 3 its first: so it stays.
        for index in 3 ... 60 {
            XCTAssertEqual(index - GalleryView.kept(first: 3, for: index), 3)
        }
        // A work before its first: laid anew round that one.
        XCTAssertEqual(GalleryView.kept(first: 3, for: 2), GalleryView.history(before: 2))
    }

    /// The owner's joke: the film is in the app, and comes after as many
    /// works looked at as he set, each counted once.
    @MainActor func testTheJokeComesAfterTheWorksSet() throws {
        let kept = ["gallery.joke"]
        kept.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        defer { kept.forEach { UserDefaults.standard.removeObject(forKey: $0) } }
        XCTAssertNotNil(JokeTurn.film)
        let told = try JSONDecoder().decode(GalleryJoke.self, from: Data(#"{"on": true, "after": 3}"#.utf8))
        XCTAssertEqual(told, GalleryJoke(on: true, after: 3))
        let turn = JokeTurn()
        XCTAssertFalse(turn.joke.on)
        turn.look(["a", "b", "c", "d"])
        XCTAssertEqual(turn.looked, 0)  // off: nothing is counted
        turn.joke = told
        turn.look(["a", "b"])
        turn.look(["b"])
        XCTAssertEqual(turn.looked, 2)
        XCTAssertFalse(turn.due)
        turn.look(["b", "c"])
        XCTAssertTrue(turn.due)
        // Not begun while no page wears the film.
        turn.begin()
        XCTAssertFalse(turn.playing)
        // Over a launch what he set is kept, and the works are counted anew.
        let again = JokeTurn()
        XCTAssertEqual(again.joke, told)
        XCTAssertEqual(again.looked, 0)
        XCTAssertFalse(again.due)
        // Konfiguracja's steps: by fives, within the range.
        XCTAssertEqual(GalleryJoke(on: true, after: 30).stepped(up: true), 35)
        XCTAssertEqual(GalleryJoke(on: true, after: 30).stepped(up: false), 25)
        XCTAssertEqual(GalleryJoke(on: true, after: 3).stepped(up: true), 5)
        XCTAssertEqual(GalleryJoke(on: true, after: 5).stepped(up: false), 3)
        XCTAssertEqual(GalleryJoke(on: true, after: 500).stepped(up: true), 500)
    }

    /// The sprung ways go off at once, a little past their end and back.
    func testASprungWayGoesALittlePastItsEnd() {
        XCTAssertEqual(GalleryCamera.sprung(0), 0, accuracy: 1e-9)
        XCTAssertEqual(GalleryCamera.sprung(1), 1)
        XCTAssertGreaterThan(GalleryCamera.sprung(0.3), 0.85)
        let most = stride(from: 0.0, through: 1.0, by: 0.01).map { GalleryCamera.sprung($0) }.max() ?? 0
        XCTAssertGreaterThan(most, 1.005)
        XCTAssertLessThan(most, 1.04)
        // Never further than the camera lets it.
        XCTAssertLessThan(most - 1, GalleryCamera.past)
        let page = CGRect(x: 0, y: 0, width: 300, height: 600), tile = CGRect(x: 100, y: 200, width: 100, height: 200)
        XCTAssertGreaterThan(GalleryCamera.between(page, tile, -0.02).width, page.width)
        XCTAssertLessThan(GalleryCamera.between(page, tile, 1.02).width, tile.width)
    }

    /// A frame that came late is a short wait on a way, never a leap.
    func testALateFrameIsNoLeap() {
        let frame = 1.0 / 120
        XCTAssertEqual(Coast.pace(frame, frame: frame), frame, accuracy: 1e-9)
        XCTAssertEqual(Coast.pace(0.07, frame: frame), frame * Coast.most, accuracy: 1e-9)
        XCTAssertEqual(Coast.pace(0.07, frame: 1.0 / 60), 2.0 / 60, accuracy: 1e-9)
        XCTAssertEqual(Coast.pace(-1, frame: frame), 0)
    }

    func testSwipeZoneIsLearntFromTheSwipesUp() {
        // Nothing learnt yet: near the middle of the screen.
        XCTAssertEqual(SwipeZone.line([]), SwipeZone.first)
        XCTAssertEqual(SwipeZone.line([0.7, 0.72, 0.8]), SwipeZone.first)
        // A thumb that starts low: the line a little above its highest
        // starts, no lower than the middle.
        let low = Array(repeating: 0.75, count: 10) + [0.7, 0.8, 0.72]
        XCTAssertEqual(SwipeZone.line(low), 0.5)
        // One that starts about the middle: the line above it.
        let middle = [0.5, 0.52, 0.48, 0.55, 0.5, 0.47, 0.51, 0.53, 0.49, 0.5]
        XCTAssertEqual(SwipeZone.line(middle), 0.48 - SwipeZone.margin, accuracy: 0.0001)
        // Never above a quarter of the screen, and one stray swipe from
        // the very top does not move it.
        XCTAssertEqual(SwipeZone.line(Array(repeating: 0.2, count: 12)), 0.25)
        XCTAssertEqual(SwipeZone.line(Array(repeating: 0.75, count: 19) + [0.05]), 0.5)
    }

    /// Whole works (Mateusz 2026-12-11, layout B): the work as large as
    /// the room above the caption, in the middle of it, never under the
    /// caption, whatever its shape.
    func testWholeWorkFillsTheRoomAboveTheCaption() {
        let insets = EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)
        let floor = screen.height - 34 - FramedPlace.caption
        for picture in [CGSize(width: 1600, height: 1000), CGSize(width: 1000, height: 1600), CGSize(width: 500, height: 4000)] {
            let lies = FramedPlace(picture: picture, box: screen, insets: insets)
            let top = screen.height / 2 + lies.offset.height - lies.size.height / 2
            let bottom = top + lies.size.height
            XCTAssertGreaterThanOrEqual(top, 62 + FramedPlace.gap - 0.001)
            XCTAssertLessThanOrEqual(bottom, floor + 0.001)
            XCTAssertEqual(lies.offset.width, 0, accuracy: 0.001)
            XCTAssertEqual(lies.size.width / lies.size.height, picture.width / picture.height, accuracy: 0.001)
            // As large as it can be: as wide as the room, or as tall.
            let wide = abs(lies.size.width - (screen.width - 2 * FramedPlace.gap)) < 0.01
            let tall = abs(lies.size.height - (floor - 62 - FramedPlace.gap)) < 0.01
            XCTAssertTrue(wide || tall)
            // Never under the heart in the corner.
            let right = screen.width / 2 + lies.offset.width + lies.size.width / 2
            XCTAssertTrue(right <= screen.width - FramedPlace.heart.width + 0.001 || top >= 62 + FramedPlace.heart.height - 0.001)
        }
    }

    /// The grid of whole works: three columns as wide as the tiles, each
    /// work in its own shape, the shortest column taking the next, no two
    /// slots over each other, a scroll and a frieze kept within bounds.
    func testWholeWorksLieInColumnsInTheirOwnShapes() {
        let metrics = GridMetrics(area: CGRect(x: 0, y: 0, width: 402, height: 874).size, scale: 3)
        let aspects: [CGFloat] = [0.75, 1.5, 0.6, 1, 0.2, 4, 0.8, 1.33]
        let laid = ColumnsLayout(aspects: aspects, lead: 0, waiting: 3, metrics: metrics)
        XCTAssertEqual(laid.cells.count, aspects.count + 3)
        for (n, aspect) in aspects.enumerated() {
            let cell = laid.cell(n), slot = laid.slots[n]
            XCTAssertEqual(cell.width / cell.height, aspect, accuracy: 0.001)
            XCTAssertTrue(slot.insetBy(dx: -0.01, dy: -0.01).contains(cell))
            XCTAssertEqual(slot.width, metrics.tile.width, accuracy: 0.001)
            XCTAssertLessThanOrEqual(slot.height, metrics.tile.width * ColumnsLayout.tallest + 0.01)
            XCTAssertGreaterThanOrEqual(slot.height, metrics.tile.width * ColumnsLayout.flattest - 0.01)
        }
        // The first three start the three columns, left to right.
        XCTAssertEqual(laid.slots[0].minX, 0, accuracy: 0.01)
        XCTAssertEqual(laid.slots[1].minX, metrics.tile.width + GridMetrics.gap, accuracy: 0.01)
        XCTAssertEqual(laid.slots[2].minY, 0, accuracy: 0.01)
        for a in laid.slots.indices {
            for b in laid.slots.indices where b > a {
                XCTAssertFalse(laid.slots[a].insetBy(dx: 0.5, dy: 0.5).intersects(laid.slots[b]))
            }
        }
        // A finger finds a work by its slot.
        XCTAssertEqual(laid.index(at: CGPoint(x: laid.slots[4].midX, y: laid.slots[4].minY + 1)), 4)
        XCTAssertEqual(laid.shown(from: 0, to: 1).sorted(), [0, 1, 2])
    }

    /// Whole works on a phone on its side: the caption beside the work
    /// wherever that leaves the work larger, the work clear of it and of
    /// the island at either side; a frieze keeps its caption under it.
    func testWholeWorkOnItsSideHasItsCaptionBesideIt() {
        let box = CGSize(width: 874, height: 402)
        let insets = EdgeInsets(top: 0, leading: 62, bottom: 21, trailing: 62)
        for picture in [CGSize(width: 1000, height: 1600), CGSize(width: 1000, height: 1000), CGSize(width: 1600, height: 1000)] {
            let lies = FramedPlace(picture: picture, box: box, insets: insets)
            let left = box.width / 2 + lies.offset.width - lies.size.width / 2
            let top = box.height / 2 + lies.offset.height - lies.size.height / 2
            guard let beside = lies.beside else { XCTFail("no caption beside \(picture)"); continue }
            XCTAssertGreaterThanOrEqual(beside - 62, FramedPlace.besideLeast - 0.001)
            XCTAssertLessThanOrEqual(beside, left - FramedPlace.besideGap + 0.001)
            XCTAssertLessThanOrEqual(left + lies.size.width, box.width - 62 + 0.001)
            XCTAssertGreaterThanOrEqual(top, 20 + FramedPlace.gap - 0.001)
            XCTAssertLessThanOrEqual(top + lies.size.height, box.height - 21 - FramedPlace.gap + 0.001)
            XCTAssertEqual(lies.size.width / lies.size.height, picture.width / picture.height, accuracy: 0.001)
            // Never under the heart in the corner.
            XCTAssertTrue(
                left + lies.size.width <= box.width - 62 - FramedPlace.heart.width + 0.001
                    || top >= FramedPlace.heart.height - 0.001
            )
            // Larger than with the caption under it.
            XCTAssertGreaterThan(lies.size.height, box.height - 20 - FramedPlace.gap - 21 - FramedPlace.caption)
        }
        let frieze = FramedPlace(picture: CGSize(width: 4000, height: 1000), box: box, insets: insets)
        XCTAssertNil(frieze.beside)
        XCTAssertEqual(frieze.offset.width, 0, accuracy: 0.001)
        // Upright, always under it.
        XCTAssertNil(FramedPlace(
            picture: CGSize(width: 1000, height: 1600), box: screen,
            insets: EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)
        ).beside)
    }

    /// The columns on a phone on its side: five, so an upright work is no
    /// taller than the screen; and the work at the screen's middle is
    /// found by where it lies, for the grid to keep it there when the
    /// phone turns.
    func testWholeWorksLieInFiveColumnsOnAPhoneOnItsSide() {
        let side = GridMetrics(area: CGSize(width: 874, height: 402), scale: 3)
        let aspects: [CGFloat] = (0 ..< 60).map { [0.7, 1.4, 1, 0.6, 1.8][$0 % 5] }
        let laid = ColumnsLayout(aspects: aspects, lead: 0, waiting: 0, metrics: side)
        XCTAssertEqual(laid.count, 5)
        XCTAssertEqual(Set(laid.slots.map { Int($0.minX.rounded()) }).count, 5)
        XCTAssertLessThanOrEqual(laid.slots.map(\.maxX).max() ?? 0, 874 + 0.01)
        XCTAssertLessThanOrEqual(laid.cells.map(\.height).max() ?? 0, 402)
        let upright = ColumnsLayout(
            aspects: aspects, lead: 0, waiting: 0, metrics: GridMetrics(area: CGSize(width: 402, height: 874), scale: 3)
        )
        XCTAssertEqual(upright.count, 3)
        for layout in [laid, upright] {
            for n in stride(from: 0, to: aspects.count, by: 7) {
                let slot = layout.slots[n]
                XCTAssertEqual(layout.nearest(to: CGPoint(x: slot.midX, y: slot.midY)), n)
            }
            // In a gap between two columns, one of the two beside it.
            let first = layout.slots[0]
            let found = layout.nearest(to: CGPoint(x: first.maxX + GridMetrics.gap / 2, y: first.midY))
            XCTAssertNotNil(found)
            XCTAssertLessThanOrEqual(abs(layout.slots[found ?? 0].midX - first.midX), layout.column + 0.01)
        }
    }

    /// A whole work's caption is read on its ground: light ink on a dark
    /// work's glow even on paper, dark ink on a light work's in the dark.
    func testWholeWorkCaptionInkGoesByItsGround() {
        XCTAssertEqual(FramedInk.scheme(lightness: 0.2, light: true), .dark)
        XCTAssertEqual(FramedInk.scheme(lightness: 0.7, light: true), .light)
        XCTAssertEqual(FramedInk.scheme(lightness: 0.2, light: false), .dark)
        XCTAssertEqual(FramedInk.scheme(lightness: 0.85, light: false), .light)
        XCTAssertEqual(FramedInk.lightness(of: UIColor.white), 1, accuracy: 0.01)
        XCTAssertEqual(FramedInk.lightness(of: UIColor.black), 0, accuracy: 0.01)
    }

    /// The demo's Galeria (the shots, the probes) is never asked which way
    /// it shows its works unless a probe asks for the question.
    @MainActor func testTheDemoIsNotAskedHowItShowsItsWorks() {
        XCTAssertFalse(GalleryMode.asks(demo: true))
    }
}
