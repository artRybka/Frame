@testable import Frame
import XCTest

/// How long each work lay on Galeria's whole screen (Mateusz 2026-12-01).
@MainActor
final class GalleryLooksTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    func testALookAddsUpOverBreaksAndEndsWithTheNextWork() {
        let meter = LookMeter()
        meter.watch("a", index: 0, now: t0)
        meter.watch(nil, index: nil, now: t0 + 3)  // the card, say
        meter.watch("a", index: 0, now: t0 + 10)
        meter.watch("b", index: 1, now: t0 + 12)
        meter.watch("c", index: 2, now: t0 + 20)
        XCTAssertEqual(meter.take(), [GalleryLook(id: "a", ms: 5000)])
        XCTAssertEqual(meter.take(all: true, now: t0 + 25).map(\.ms), [8000, 5000])
    }

    func testTwoQuickOnesAreARunAndALongOneIsCut() {
        let meter = LookMeter()
        meter.watch("a", index: 0, now: t0)
        meter.watch("b", index: 1, now: t0 + 0.5)
        meter.watch("c", index: 2, now: t0 + 1)
        meter.watch("d", index: 3, now: t0 + 200)
        let looks = meter.take(all: true, now: t0 + 201)
        XCTAssertEqual(looks.map(\.fast), [true, true, false, false])
        XCTAssertEqual(looks[2].ms, 60000)
    }

    func testHeldCardPickedAndBackAreNotedAndAlikeAskedOnce() {
        let meter = LookMeter()
        meter.picked("a")
        meter.watch("a", index: 0, now: t0)
        XCTAssertTrue(meter.held("a"))
        XCTAssertFalse(meter.carded("a"))
        meter.watch("b", index: 1, now: t0 + 2)
        meter.watch("a", index: 0, now: t0 + 4)
        let looks = meter.take(all: true, now: t0 + 6)
        XCTAssertEqual(looks.count, 3)
        XCTAssertTrue(looks[0].picked && looks[0].whole && looks[0].card)
        XCTAssertFalse(looks[1].back)
        XCTAssertTrue(looks[2].back)
    }
}
