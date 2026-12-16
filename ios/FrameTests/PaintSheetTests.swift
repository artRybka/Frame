@testable import Frame
import XCTest

final class PaintSheetTests: XCTestCase {
    /// What is left of the day is said in paintings, never in money
    /// (Mateusz 2026-12-16: "nie pokazuj kwoty, tylko ilości").
    func testPaintingsAreCountedInPolish() {
        XCTAssertEqual(PaintSheet.paintings(1), "1 malowanie")
        XCTAssertEqual(PaintSheet.paintings(3), "3 malowania")
        XCTAssertEqual(PaintSheet.paintings(5), "5 malowań")
        XCTAssertEqual(PaintSheet.paintings(12), "12 malowań")
        XCTAssertEqual(PaintSheet.paintings(22), "22 malowania")
        XCTAssertEqual(PaintSheet.paintings(0), "0 malowań")
    }
}
