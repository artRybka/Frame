import CoreGraphics
import CoreVideo
import Foundation

/// A colour chart in the camera's running picture, known for one so that
/// the work's outline is not drawn about it (Mateusz 2026-12-06 09:15
/// UTC, his painting of a tram with the chart standing on its top edge:
/// "aparat łapie w prostokąt kartę koloru a nie obraz"). A canvas with no
/// frame has a soft edge against the wall and the chart's case a hard
/// one: the case was the largest rectangle found, the work "too small in
/// the picture", and the side photographs' angles counted about the chart.
///
/// Looked for now and then with the core's own finder (`ScanCore.rawChart`,
/// with more leave: the running picture has the camera's tone curve, which
/// the sensor's light has not) and remembered a while, for it is not found
/// in every look. One to a camera, on its looking queue.
final class OwnChartSeen {
    /// How often the chart is looked for, and how long it is taken to
    /// stand where it was last found.
    static let pace: TimeInterval = 0.5
    static let held: TimeInterval = 3
    /// The long side of the picture it is looked for in.
    static let side = 640
    /// How far off the chart's patches may be once put back (0.025 in the
    /// sensor's light, `rawchart.LEFT_MOST`): in his scans' running
    /// pictures the chart was 0.022 to 0.036 off, and of 186 photographs
    /// of his works nothing but a chart came within 0.08.
    static let off = 0.06
    /// A rectangle about the chart's patches of no more than so many times
    /// their area is the chart (its case lying open: 3.1 times in his
    /// picture); a work the chart leans against is far more.
    static let about = 6.0

    private var looked = Date.distantPast
    private var seen: (patches: [CGPoint], at: Date)?

    /// Where the chart's patches lie in the camera's running `picture`
    /// (0–1 across and down the upright screen's picture), by this look
    /// or one a moment ago; nil with none known.
    func look(at picture: CVPixelBuffer, now: Date = .now) -> [CGPoint]? {
        if now.timeIntervalSince(looked) >= Self.pace {
            looked = now
            if let found = Self.find(in: picture) { seen = (found, now) }
        }
        guard let seen, now.timeIntervalSince(seen.at) <= Self.held else { return nil }
        return seen.patches
    }

    /// The chart's patches in one running picture (the sensor's, lying on
    /// its side when the phone is upright); nil where there is no chart.
    static func find(in picture: CVPixelBuffer) -> [CGPoint]? {
        guard let seen = OwnEven.pixels(of: picture, side: side) else { return nil }
        let light = seen.pixels.map { linear[Int($0)] }
        let chart = light.withUnsafeBufferPointer { light -> ScanCore.RawChart? in
            guard let base = light.baseAddress else { return nil }
            return try? ScanCore.rawChart(in: base, rows: seen.rows, columns: seen.columns, channels: 3, most: off)
        }
        guard let chart, chart.corners.count == 4, chart.corners.allSatisfy({ $0.count == 2 }) else { return nil }
        return chart.corners.map { upright(x: $0[0], y: $0[1]) }
    }

    /// The sensor's (x, y) in the upright screen's picture: upright (u, v)
    /// lies at (v, 1 - u) of the sensor's (`OwnEven.spread`).
    static func upright(x: Double, y: Double) -> CGPoint { CGPoint(x: 1 - y, y: x) }

    /// A byte of sRGB as light.
    private static let linear: [Float] = (0 ..< 256).map { level in
        let coded = Double(level) / 255
        return Float(coded <= 0.04045 ? coded / 12.92 : pow((coded + 0.055) / 1.055, 2.4))
    }

    /// `outline` is the chart whose patches lie at `patches`: one lies
    /// about the other's middle, and it is not much larger than they are.
    static func isChart(_ outline: [CGPoint], patches: [CGPoint]) -> Bool {
        guard outline.count == 4, patches.count == 4 else { return false }
        let its = OwnCameraSession.area(patches)
        guard its > 0, OwnCameraSession.area(outline) <= about * its else { return false }
        return within(OwnScanView.middle(patches), outline) || within(OwnScanView.middle(outline), patches)
    }

    /// The rectangles that are not the chart; all of them with none known.
    static func without(_ found: [[CGPoint]], patches: [CGPoint]?) -> [[CGPoint]] {
        guard let patches else { return found }
        return found.filter { !isChart($0, patches: patches) }
    }

    private static func within(_ point: CGPoint, _ q: [CGPoint]) -> Bool {
        let turns = q.indices.map { index -> CGFloat in
            let a = q[index], b = q[(index + 1) % q.count]
            return (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
        }
        return turns.allSatisfy { $0 >= 0 } || turns.allSatisfy { $0 <= 0 }
    }
}
