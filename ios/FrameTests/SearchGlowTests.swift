import XCTest
@testable import Frame

final class SearchGlowTests: XCTestCase {
    /// A work's dark red on paper is a light red: the hue kept, the
    /// darkness lifted; a grey stays a grey.
    func testAWorksColourIsLightOnPaper() throws {
        let red = try XCTUnwrap(SearchGlow.rgb("#66190d"))
        let light = SearchGlow.onPaper(red)
        XCTAssertGreaterThan(light.x, 0.8)
        XCTAssertGreaterThan(light.x, light.y)
        XCTAssertGreaterThan(light.y, light.z)
        let grey = SearchGlow.onPaper(SIMD3<Double>(repeating: 0.5))
        XCTAssertEqual(grey.x, grey.z, accuracy: 0.0001)
        XCTAssertNil(SearchGlow.rgb("nope"))
    }

    /// The glows come and go on their own: over a long while two to five
    /// are lit at a time, never none for long, and the count changes.
    func testTwoToFiveGlowsAtATime() {
        var counts: [Int] = []
        for step in 0 ..< 600 {
            let time = 20 + Double(step) * 0.5
            let lit = SearchGlow.Life.around(time).filter { $0.level(at: time) > 0.15 }.count
            counts.append(lit)
        }
        XCTAssertLessThanOrEqual(counts.max() ?? 0, 6)
        XCTAssertGreaterThanOrEqual(counts.filter { (2 ... 5).contains($0) }.count, counts.count * 3 / 4)
        XCTAssertGreaterThan(Set(counts).count, 2, "the count changes")
    }

    /// A glow's life is the same every time it is asked (the page redraws
    /// it from its number) and swells, then fades to nothing.
    func testALifeIsTheSameEachTime() {
        let one = SearchGlow.Life(7), again = SearchGlow.Life(7)
        XCTAssertEqual(one.born, again.born)
        XCTAssertEqual(one.angle, again.angle)
        XCTAssertEqual(one.level(at: one.born), 0)
        XCTAssertEqual(one.level(at: one.born + one.span * 0.5), 1, accuracy: 0.0001)
        XCTAssertEqual(one.level(at: one.born + one.span), 0)
    }
}
