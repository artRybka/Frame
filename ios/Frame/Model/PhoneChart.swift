import Accelerate
import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UIKit

/// A colour chart beside the work read by the phone itself, in the light
/// its sensor took (Mateusz 2026-12-05 09:08 UTC: "Przeliczenie barw -
/// zróbmy też na telefonie. Nie ma sensu pchać tego na serwer. Musimy
/// przepisać szukanie karty i korektę koloru na telefon.").
///
/// The phone's finished photograph clips the chart's warm patches, and a
/// way back found in it took his frame's light wood to pink; his ProRAW of
/// the same chart, put back with one matrix in its own light, came within
/// 0.011 of the chart's colours in OKLab. So the first photograph of a scan
/// is taken as Apple ProRAW too (`OwnCamera`, where the camera can), and
/// here:
///
/// - the DNG is drawn in linear light, without the tone curve Apple's
///   picture has (`CIRAWFilter`);
/// - the chart is looked for in it and the matrix found (`ScanCore.rawChart`,
///   the server's `rawchart.find`);
/// - the photograph is drawn in the chart's colours, whole, as the JPEG the
///   server is sent in the first photograph's place (`ScanCore.rawTrue`);
/// - what the phone's own picture of the same moment is in those colours
///   is learnt (`ScanCore.rawLearn`): the side photographs, which are
///   ARKit's pictures and have no sensor's light, are put through it, here
///   and on the server alike.
///
/// How light the work is shown is his choice at each scan (`OwnBrightSlider`).
/// Without ProRAW, or with no chart found, nothing here is done: the server
/// looks for a chart in the photograph as before.
enum PhoneChart {
    /// What was made of a first photograph with a chart beside the work.
    /// (Never changed once made: the picture for the screen goes across.)
    struct Made: @unchecked Sendable {
        /// The photograph in the chart's colours, as the server is sent it.
        var file: Data
        /// The same pixel for pixel, for the scan to be made of
        /// (`OwnScanFile`); nil where it could not be kept.
        var whole: OwnScanFile?
        /// The same for the screen (no longer than `OwnPicture.shownSide`).
        var shown: UIImage
        var chart: ScanCore.RawChart
        /// The way from the phone's picture to the chart's colours.
        var table: [Float]
        /// The photograph's true light as it was before a picture was
        /// made of it, small (`lit`): the wall about the work is read in
        /// it where the picture tells nothing of the room's light.
        var light: Lit?
        /// Seconds it all took.
        var seconds: Double

        /// What the server is told with the photograph (`chart`, JSON).
        var told: Data {
            var said = chart.told
            said["table"] = table.map { (Double($0) * 100_000).rounded() / 100_000 }
            said["seconds"] = (seconds * 100).rounded() / 100
            return (try? JSONSerialization.data(withJSONObject: said, options: [.sortedKeys])) ?? Data("{}".utf8)
        }
    }

    /// A photograph's true light (rows × columns × RGB, a float each):
    /// what the chart's matrix makes of the sensor's, nothing cut off at
    /// a picture's white.
    struct Lit: Equatable, Sendable {
        var pixels: [Float]
        var rows: Int
        var columns: Int
    }

    /// `light` (the sensor's: rows × columns × `channels` floats, 3 or 4)
    /// as true light by `matrix` (3 rows of 4: `ScanCore.RawChart`), and
    /// no colour brought within what a picture shows (`rawchart.true`
    /// without its `within`). His Girl with a Pearl of 2026-12-08 lay on
    /// a table a lamp lit from the left, 2.2 times lighter left of the
    /// canvas than by the chart: the table's blue was past the picture's
    /// white there, a third of the wall told nothing and the scan stayed
    /// as it was lit (Mateusz 17:23 UTC: "Spróbuj zadziałać w obydwu
    /// sytuacjach"). In the light itself the same wall tells it.
    static func lit(_ light: [Float], rows: Int, columns: Int, channels: Int, by matrix: [Double]) -> Lit? {
        guard rows > 0, columns > 0, channels == 3 || channels == 4, light.count == rows * columns * channels,
              matrix.count == 12
        else { return nil }
        let m = matrix.map { Float($0) }
        var out = [Float](repeating: 0, count: rows * columns * 3)
        light.withUnsafeBufferPointer { from in
            out.withUnsafeMutableBufferPointer { into in
                for n in 0 ..< rows * columns {
                    let r = from[n * channels], g = from[n * channels + 1], b = from[n * channels + 2]
                    into[n * 3] = m[0] * r + m[1] * g + m[2] * b + m[3]
                    into[n * 3 + 1] = m[4] * r + m[5] * g + m[6] * b + m[7]
                    into[n * 3 + 2] = m[8] * r + m[9] * g + m[10] * b + m[11]
                }
            }
        }
        return Lit(pixels: out, rows: rows, columns: columns)
    }

    /// The longest side the chart is looked for in (`colorchecker.SEEN_SIDE`).
    static let seenSide = 4032
    /// The longest side the way from the phone's picture is learnt on
    /// (`rawchart.LEARNT_SIDE`).
    static let learntSide = 1024
    /// Rows of the whole photograph drawn at a time.
    static let strip = 256

    private static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB) ?? CGColorSpaceCreateDeviceRGB()
    private static let context = CIContext(options: [
        .workingColorSpace: linear,
        .cacheIntermediates: false,
    ])

    /// `raw` (the DNG) and `picture` (the phone's photograph of the same
    /// moment) made into the first photograph in the chart's colours; nil
    /// where there is no chart, or the two are not one view. Seconds of
    /// all the phone's cores: never on the main thread.
    static func make(raw: Data, picture: Data) throws -> Made? {
        let began = ProcessInfo.processInfo.systemUptime
        // What drawing 48 MP of the sensor's light left with the context
        // is given back at once: the merge that follows wants the memory.
        defer { context.clearCaches() }
        guard let filter = CIRAWFilter(imageData: raw, identifierHint: nil) else { return nil }
        // The sensor's light as it is: no tone curve, no local lifting of
        // the shadows, no colours brought into a gamut.
        // (Apple's own way to the linear picture, WWDC21 10160, sets the
        // baseline exposure and the shadows' bias to nothing as well: left
        // as they were, the first lifts the wall past 1 and the second
        // moves the darks.)
        filter.baselineExposure = 0
        filter.shadowBias = 0
        filter.boostAmount = 0
        filter.localToneMapAmount = 0
        filter.extendedDynamicRangeAmount = 0
        filter.isGamutMappingEnabled = false
        guard let whole = filter.outputImage?.extent, whole.width >= 16, whole.height >= 16,
              let taken = PhoneScan.size(of: picture)
        else { return nil }
        // One view: upright both, of one shape.
        let shape = Double(whole.width / whole.height), its = Double(taken.columns) / Double(taken.rows)
        guard abs(shape / its - 1) < 0.01 else { return nil }

        let long = Double(max(whole.width, whole.height))
        let seen = try light(filter, scale: min(1, Double(seenSide) / long))
        guard let chart = try seen.pixels.withUnsafeBufferPointer({ light in
            try ScanCore.rawChart(in: light.baseAddress!, rows: seen.rows, columns: seen.columns, channels: 4)
        }) else { return nil }

        // What the phone made of each colour and what the chart says it is.
        let learnt = try light(filter, scale: min(1, Double(learntSide) / long))
        var truth = [UInt8](repeating: 0, count: learnt.rows * learnt.columns * 3)
        try learnt.pixels.withUnsafeBufferPointer { light in
            try truth.withUnsafeMutableBufferPointer { into in
                try ScanCore.rawTrue(
                    light.baseAddress!, rows: learnt.rows, columns: learnt.columns, channels: 4, by: chart,
                    into: into.baseAddress!
                )
            }
        }
        guard let phone = PhoneScan.pixels(of: picture, columns: learnt.columns, rows: learnt.rows) else { return nil }
        let table = try ScanCore.rawLearn(picture: phone, truth: truth, rows: learnt.rows, columns: learnt.columns)
        // The same light with nothing cut off at white, for the wall
        // about the work to be read in (`OwnEven.twice(light:)`).
        let unclipped = Self.lit(
            learnt.pixels, rows: learnt.rows, columns: learnt.columns, channels: 4, by: chart.matrix
        )

        // The photograph for the screen, of the light the chart was read in.
        var small = [UInt8](repeating: 0, count: seen.rows * seen.columns * 3)
        try seen.pixels.withUnsafeBufferPointer { light in
            try small.withUnsafeMutableBufferPointer { into in
                try ScanCore.rawTrue(
                    light.baseAddress!, rows: seen.rows, columns: seen.columns, channels: 4, by: chart,
                    into: into.baseAddress!
                )
            }
        }
        guard let shownImage = image(Data(small), rows: seen.rows, columns: seen.columns).map({
            UIImage(cgImage: $0, scale: 1, orientation: .up)
        }) else { return nil }

        // And whole, strip by strip: 48 MP of floats would be 800 MB.
        let all: (pixels: Data, rows: Int, columns: Int)
        if seen.rows == Int(whole.height), seen.columns == Int(whole.width) {
            all = (Data(small), seen.rows, seen.columns)
        } else {
            guard let drawn = try autoreleasepool(invoking: { try trued(filter, by: chart) }) else { return nil }
            all = drawn
        }
        guard let file = autoreleasepool(invoking: {
            PhoneScan.jpeg(pixels: all.pixels, rows: all.rows, columns: all.columns)
        }) else { return nil }
        return Made(
            file: file, whole: OwnScanFile.keeping(pixels: all.pixels, rows: all.rows, columns: all.columns),
            shown: shownImage, chart: chart, table: table, light: unclipped,
            seconds: ProcessInfo.processInfo.systemUptime - began
        )
    }

    /// The DNG's light at `scale` (RGBA floats, a row after another, the
    /// top first), and its rows and columns.
    private static func light(_ filter: CIRAWFilter, scale: Double) throws -> (pixels: [Float], rows: Int, columns: Int) {
        filter.scaleFactor = Float(scale)
        defer { filter.scaleFactor = 1 }
        guard let image = filter.outputImage else { throw PhoneScan.Failed(told: "the RAW could not be drawn") }
        let extent = image.extent
        let columns = Int(extent.width), rows = Int(extent.height)
        guard columns > 0, rows > 0 else { throw PhoneScan.Failed(told: "the RAW is empty") }
        var pixels = [Float](repeating: 0, count: rows * columns * 4)
        pixels.withUnsafeMutableBytes { raw in
            context.render(
                image, toBitmap: raw.baseAddress!, rowBytes: columns * 16,
                bounds: CGRect(x: extent.minX, y: extent.maxY - CGFloat(rows), width: CGFloat(columns), height: CGFloat(rows)),
                format: .RGBAf, colorSpace: linear
            )
        }
        return (pixels, rows, columns)
    }

    /// The whole DNG in the chart's colours: its pixels (rows × columns × RGB).
    private static func trued(
        _ filter: CIRAWFilter, by chart: ScanCore.RawChart
    ) throws -> (pixels: Data, rows: Int, columns: Int)? {
        filter.scaleFactor = 1
        guard let image = filter.outputImage else { return nil }
        let extent = image.extent
        let columns = Int(extent.width), rows = Int(extent.height)
        var out = Data(count: rows * columns * 3)
        var light = [Float](repeating: 0, count: strip * columns * 4)
        try out.withUnsafeMutableBytes { raw in
            let into = raw.bindMemory(to: UInt8.self).baseAddress!
            for row in stride(from: 0, to: rows, by: strip) {
                let many = min(strip, rows - row)
                light.withUnsafeMutableBytes { part in
                    context.render(
                        image, toBitmap: part.baseAddress!, rowBytes: columns * 16,
                        bounds: CGRect(
                            x: extent.minX, y: extent.maxY - CGFloat(row + many),
                            width: CGFloat(columns), height: CGFloat(many)
                        ),
                        format: .RGBAf, colorSpace: linear
                    )
                }
                try light.withUnsafeBufferPointer { part in
                    try ScanCore.rawTrue(
                        part.baseAddress!, rows: many, columns: columns, channels: 4, by: chart,
                        into: into.advanced(by: row * columns * 3)
                    )
                }
            }
        }
        return (out, rows, columns)
    }

    /// Pixels (rows × columns × RGB, sRGB) as a picture.
    static func image(_ pixels: Data, rows: Int, columns: Int) -> CGImage? {
        guard pixels.count == rows * columns * 3, let provider = CGDataProvider(data: pixels as CFData),
              let colours = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        return CGImage(
            width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: columns * 3,
            space: colours, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

/// How light a work whose colours a chart set is shown: his choice at each
/// scan (Mateusz 2026-12-05 09:08 UTC: "Ustawienie jasności - daj wybór
/// przy każdym skanie"), between the chart's own light (0) and the
/// phone's way of lighting a picture (1), each colour along its own line
/// (`imaging/brightness.py`, the core's `bright`: the server keeps the work
/// so).
enum OwnBright {
    /// Where the slider starts (`brightness.DEFAULT`): a third of the way
    /// from the chart's own light (0) to the deeper dark tones (-1); the
    /// phone's light is 1. Mateusz 2026-12-07 21:03 UTC, of a dark
    /// portrait that came out at the chart's light "zdecydowanie zbyt
    /// blady": the chart's dark greys were shown as they are (121, 84, 50
    /// of 255) where the phone's own photographs have them at 102, 58
    /// and 16; 21:19, shown the black alone made deeper: "powinno chyba
    /// też dotknąć innych, ciemnych tonów"; 21:29, shown the phone's
    /// dark tones whole: "E to za mocno. 1/3 z tego wzmocnienia." It was
    /// the chart's light from 2026-12-06 (11:47 UTC: "suwak rozjaśnienia
    /// ustawiony domyślnie w połowie to błąd. Zwykle takie ustawienie
    /// powoduje że dzieło wychodzi za blade, za jasne"; asked, he chose
    /// the chart's light, 12:12 UTC).
    static let middle = -0.33

    /// `-scanBright dark|light`: the slider as the screenshots have it.
    static var launched: Double {
        switch UserDefaults.standard.string(forKey: "scanBright") {
        case "dark": -0.8
        case "light": 0.8
        default: middle
        }
    }

    /// `image` as light as `bright` has it; itself where it cannot be drawn.
    static func lit(_ image: UIImage, bright: Double) -> UIImage {
        guard let cg = image.cgImage, let colours = CGColorSpace(name: CGColorSpace.sRGB) else { return image }
        let columns = cg.width, rows = cg.height
        guard columns > 0, rows > 0, let context = CGContext(
            data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
            space: colours, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return image }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        guard let drawn = context.data else { return image }
        var pixels = [UInt8](repeating: 0, count: rows * columns * 3)
        let converted = pixels.withUnsafeMutableBytes { raw -> vImage_Error in
            var from = vImage_Buffer(
                data: drawn, height: vImagePixelCount(rows), width: vImagePixelCount(columns),
                rowBytes: context.bytesPerRow
            )
            var to = vImage_Buffer(
                data: raw.baseAddress, height: vImagePixelCount(rows), width: vImagePixelCount(columns),
                rowBytes: columns * 3
            )
            return vImageConvert_RGBA8888toRGB888(&from, &to, vImage_Flags(kvImageNoFlags))
        }
        guard converted == kvImageNoError else { return image }
        guard (try? ScanCore.bright(&pixels, rows: rows, columns: columns, bright: bright)) != nil,
              let made = PhoneChart.image(Data(pixels), rows: rows, columns: columns)
        else { return image }
        return UIImage(cgImage: made, scale: image.scale, orientation: image.imageOrientation)
    }
}
