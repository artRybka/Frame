@testable import Frame
import UIKit
import XCTest

/// "Kadr" starts with the camera's outline brought to the work's edges
/// in the photograph, as the server's `outline.docked` would bring it.
/// The rows below are the server's (`tests/test_outline.py` checks them
/// against it, and `OwnOutlineDock`'s numbers).
final class OwnOutlineDockTests: XCTestCase {
    /// The made-up picture of `test_outline._made_up`, 320 × 240: a light
    /// work with a dark bar on it, in a dark frame on a middling wall.
    static func madeUp() -> OwnOutlineDock.Grey {
        var light = [Double]()
        for y in 0 ..< 240 {
            for x in 0 ..< 320 {
                let grain = (x * 7 + y * 13) % 11 + (x * y) % 7
                let work = 20 * x - y >= 1300 && 25 * y + x >= 1100 && 100 * x + 3 * y <= 26000 && 50 * y - x <= 9600
                let frame = 20 * x - y >= 1120 && 25 * y + x >= 875 && 100 * x + 3 * y <= 26900 && 50 * y - x <= 10050
                let value = work ? ((120 ..< 130).contains(x) ? 60 : 188) : frame ? 50 : 140
                light.append(Double(value + grain))
            }
        }
        return OwnOutlineDock.Grey(columns: 320, rows: 240, light: light)
    }

    /// What the camera followed of it.
    static let seen: [[Double]] = [
        // seen: begin
        [0.225, 0.155],
        [0.795, 0.16],
        [0.805, 0.8],
        [0.22, 0.835],
        // seen: end
    ]

    static let docked: [[Double]] = [
        // made-up: begin
        [0.210690871, 0.170498882],
        [0.809573190, 0.144489650],
        [0.796584474, 0.820068898],
        [0.233994745, 0.810862219],
        // made-up: end
    ]

    func testAnOutlineIsDockedAsTheServerDocksIt() throws {
        let made = try XCTUnwrap(OwnOutlineDock.docked(Self.seen, in: Self.madeUp()))
        XCTAssertEqual(made.count, 4)
        for (corner, want) in zip(made, Self.docked) {
            XCTAssertEqual(corner[0], want[0], accuracy: 1e-8, "the phone's corners are not the server's: \(made)")
            XCTAssertEqual(corner[1], want[1], accuracy: 1e-8, "the phone's corners are not the server's: \(made)")
        }
    }

    func testNothingToGoByMovesNothing() throws {
        let plain = OwnOutlineDock.Grey(columns: 400, rows: 300, light: [Double](repeating: 128, count: 400 * 300))
        let seen = [[0.245, 0.18], [0.75, 0.18], [0.75, 0.78], [0.23, 0.78]]
        let made = try XCTUnwrap(OwnOutlineDock.docked(seen, in: plain))
        for (corner, was) in zip(made, seen) {
            XCTAssertEqual(corner[0], was[0], accuracy: 1e-9)
            XCTAssertEqual(corner[1], was[1], accuracy: 1e-9)
        }
        XCTAssertNil(OwnOutlineDock.docked(Array(seen.prefix(3)), in: plain))
        // Sides too short to look along.
        XCTAssertNil(OwnOutlineDock.docked([[0.5, 0.5], [0.51, 0.5], [0.51, 0.51], [0.5, 0.51]], in: plain))
    }

    /// A photograph is looked in as it stands: its top is the grey
    /// picture's first rows, and a light work on a dark wall in it is
    /// found where it is.
    func testAPhotographsOutlineComesToTheWorkInIt() async throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 800, height: 600)
        let work = CGRect(x: 180, y: 90, width: 400, height: 300)
        let picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.3, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(white: 0.85, alpha: 1).setFill()
            context.fill(work)
        }
        let grey = try XCTUnwrap(OwnOutlineDock.grey(file: nil, picture: picture))
        XCTAssertEqual(grey.columns, OwnOutlineDock.long)
        XCTAssertEqual(grey.rows, 960)
        // Above the work is the wall, within it the work (it lies in the upper half).
        XCTAssertLessThan(grey.light[80 * grey.columns + 640], 110)
        XCTAssertGreaterThan(grey.light[320 * grey.columns + 640], 180)
        XCTAssertLessThan(grey.light[800 * grey.columns + 640], 110)
        let seen = [[0.25, 0.12], [0.70, 0.17], [0.745, 0.67], [0.21, 0.63]]
        let started = await OwnOutlineDock.start(seen, file: nil, picture: picture)
        let made = try XCTUnwrap(started)
        let want = [[0.225, 0.15], [0.725, 0.15], [0.725, 0.65], [0.225, 0.65]]
        for (corner, at) in zip(made, want) {
            XCTAssertEqual(corner[0], at[0], accuracy: 0.004, "\(made)")
            XCTAssertEqual(corner[1], at[1], accuracy: 0.004, "\(made)")
        }
        // No four corners are left as they came.
        let three = Array(seen.prefix(3))
        let left = await OwnOutlineDock.start(three, file: nil, picture: picture)
        XCTAssertEqual(left, three)
    }
}
