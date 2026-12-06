import CoreImage
import Foundation
import ImageIO

/// A scan's pair (`OwnPair`) read for what it tells of the room's light:
/// the sensor's green of the photograph without the lamp and of the one
/// with it, and what the second is multiplied by to be at the first's
/// measure (the core's `frame_scan_even_lamp`, the server's
/// `evenness.by_lamp`).
///
/// A ProRAW is not the sensor's numbers as they stand (his fifteen of
/// 2026-12-06): each says in its DNG how much lighter it is to be shown
/// (the baseline exposure: −1.6 to +4.7 stops), so two are at one measure
/// by their times, their gains and that; and each keeps red and blue in
/// its own white balance, so only green is the same light in both. What
/// Core Image draws of one is its colours through a matrix: the sensor's
/// green is back from it by `green` to a twentieth, which what the lamp
/// tells bears.
struct OwnPairLight {
    /// The longest side a photograph is read at (`evenness.LAMP_SIDE`),
    /// and the photograph the light is found in.
    static let side = 1024
    static let lookedSide = CGFloat(side)
    /// The sensor's green of Core Image's linear red, green and blue (his
    /// five of 2026-12-06 read both ways: 0.11–0.15, 0.80–0.90, 0–0.08).
    static let green: [Float] = [0.129, 0.852, 0.028]
    /// The lens a photograph does not name: the main camera's.
    static let lens = 24.0
    /// A 35 mm film's diagonal (mm).
    static let film = 43.27

    /// One photograph: its green (0–1 of its own numbers, rows ×
    /// columns), and what the camera and the DNG say of it.
    struct Read {
        var light: [Float]
        var rows: Int
        var columns: Int
        var seconds: Double
        var iso: Double
        var baseline: Double
        var lens: Double

        /// How much light makes one of its numbers: more is a photograph
        /// that let more in.
        var measure: Double { seconds * iso * pow(2, -baseline) }
    }

    var room: Read
    var lit: Read

    /// What `lit` is multiplied by to be at `room`'s measure.
    var scale: Double { room.measure / lit.measure }
    /// The lens's length over its picture's diagonal.
    var focal: Double { room.lens / Self.film }

    /// nil where the pair has no photograph without the lamp or none
    /// with its flash, where one cannot be read, or the two are not of
    /// one size.
    init?(_ pair: OwnPairShot) {
        guard let bare = pair.frames.first(where: { $0.name == OwnPair.names[0] }),
              let lamp = pair.frames.first(where: { $0.name == "flash" }),
              let room = Self.read(bare.file), let lit = Self.read(lamp.file),
              room.rows == lit.rows, room.columns == lit.columns, room.measure > 0, lit.measure > 0
        else { return nil }
        self.room = room
        self.lit = lit
    }

    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let context = CIContext(options: [.workingColorSpace: linear, .cacheIntermediates: false])

    /// A DNG as the sensor had it (`PhoneChart.make`'s way: no tone
    /// curve, nothing lifted, the baseline exposure taken off and kept
    /// beside), small.
    static func read(_ dng: Data) -> Read? {
        defer { context.clearCaches() }
        guard let filter = CIRAWFilter(imageData: dng, identifierHint: nil) else { return nil }
        let baseline = Double(filter.baselineExposure)
        let exif = filter.properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        guard let seconds = (exif[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue,
              let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue,
              seconds > 0, iso > 0, baseline.isFinite
        else { return nil }
        let lens = (exif[kCGImagePropertyExifFocalLenIn35mmFilm as String] as? NSNumber)?.doubleValue ?? 0
        filter.baselineExposure = 0
        filter.shadowBias = 0
        filter.boostAmount = 0
        filter.localToneMapAmount = 0
        filter.extendedDynamicRangeAmount = 0
        filter.isGamutMappingEnabled = false
        guard let whole = filter.outputImage?.extent, whole.width >= 16, whole.height >= 16 else { return nil }
        filter.scaleFactor = Float(min(1, Double(side) / Double(max(whole.width, whole.height))))
        guard let image = filter.outputImage else { return nil }
        let extent = image.extent
        let columns = Int(extent.width), rows = Int(extent.height)
        guard columns > 0, rows > 0 else { return nil }
        var pixels = [Float](repeating: 0, count: rows * columns * 4)
        pixels.withUnsafeMutableBytes { raw in
            context.render(
                image, toBitmap: raw.baseAddress!, rowBytes: columns * 16,
                bounds: CGRect(x: extent.minX, y: extent.maxY - CGFloat(rows), width: CGFloat(columns), height: CGFloat(rows)),
                format: .RGBAf, colorSpace: linear
            )
        }
        return Read(
            light: greens(pixels), rows: rows, columns: columns,
            seconds: seconds, iso: iso, baseline: baseline, lens: lens > 0 ? lens : Self.lens
        )
    }

    /// The sensor's green of each place of `pixels` (red, green, blue and
    /// a fourth, floats): never under nothing.
    static func greens(_ pixels: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: pixels.count / 4)
        for place in 0 ..< out.count {
            let at = place * 4
            out[place] = max(0, green[0] * pixels[at] + green[1] * pixels[at + 1] + green[2] * pixels[at + 2])
        }
        return out
    }
}
