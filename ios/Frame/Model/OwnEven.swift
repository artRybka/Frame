import Accelerate
import CoreGraphics
import CoreVideo
import UIKit

/// The room's light taken out of a photograph of his work (Mateusz
/// 2026-12-05 16:40 UTC: "Przeanalizuj jeszcze proszę całą procedurę
/// skanowania… zaproponuj możliwe ulepszenia dotyczące jakości finalnego
/// skanu"; 17:21, shown the trial on his forest: "Próba którą pokazałeś
/// wygląda super"). A colour chart sets the colours and the light for the
/// place where it stands; his forest hung under light from the upper
/// left, 2.7 times less of it at the lower right, so that half came out
/// a stop too dark. The wall about the work is one colour all over: what
/// it shows is the light alone, and the work's light is divided by it
/// (the server's `imaging/evenness.py`, the core's `scan_even.cpp`).
///
/// It is found once he has set the corners, in the photograph shown, and
/// taken out of the pictures he sees and of the one photograph made of
/// the scan (`OwnFinish`), after the three are made one: what the side
/// photographs take off a work under glass is taken off before. Always
/// where it was found (his to turn off on the scan's page until Mateusz
/// 2026-12-07 21:52 UTC: "nie pokazuj go, zawsze wyrównane"), and not
/// there at all where no wall tells or the light is even.
enum OwnEven {
    /// Light that differs less than this across the work is even
    /// (`evenness.SPREAD_LEAST`).
    static let spreadLeast = 1.06
    /// The long side the wall is looked at in (the core looks at less).
    static let lookedSide: CGFloat = 768
    /// A frame's corners are gone by where the work lies within them,
    /// give or take this much of the photograph.
    static let frameSlack = 0.02

    /// From how many times more light on one side of the work than on
    /// another he is told of it at the camera, and under what he is told
    /// no more (so that the word does not flicker).
    static let saidFrom = 1.6
    static let saidUntil = 1.4
    /// From how many times more light on one side of the work than on
    /// another he is asked for an even light instead (and under what no
    /// more), and a wall's word in the first photograph spares the scan
    /// its pair no longer (`OwnAhead.spares`). His two scans of the Girl
    /// with a Pearl of 2026-12-08, four minutes apart ("Sprawdź dlaczego
    /// efekt różni się kolorystycznie, który jest prawidłowy i co możemy
    /// z tym zrobić"): in the first the table about the canvas was lit
    /// evenly (1.7 times by its wall, evened), in the second a light from
    /// the left lay 2.2 times stronger on the table left of the canvas
    /// than by the colour chart and 0.8 right of it. The camera said 3.1
    /// times and "Wyrównam je w skanie", the wall was sure and the pair
    /// spared; the scan then found no field in the same wall (a third of
    /// it past the chart's white, and its shadows no smooth light), so
    /// the work stayed 1.4 to 1.7 times too light where the light fell.
    /// Nothing made of those photographs put it right: the wall's field
    /// forced, the wall's light carried into the work, the lamp (on dark
    /// oil paint it tells nothing sure). Light so uneven is his to mend
    /// before the photograph.
    static let muchFrom = 2.5
    static let muchUntil = 2.2
    /// The long side the camera's running picture is looked at in.
    static let liveSide = 384

    /// Whether he is told at the camera that the light is uneven, after a
    /// look that found `spread` (nil: no wall told) when `was` was said.
    static func said(_ spread: Double?, was: Bool) -> Bool {
        guard let spread else { return false }
        return spread >= (was ? saidUntil : saidFrom)
    }

    /// Whether he is asked at the camera for an even light: the light
    /// differs by more than a scan has been evened of surely (`muchFrom`).
    static func much(_ spread: Double?, was: Bool) -> Bool {
        guard let spread else { return false }
        return spread >= (was ? muchUntil : muchFrom)
    }

    /// Whether the scan's page says that the light fell unevenly and was
    /// left so: the first photograph's wall said it differs (`first`, by
    /// as much as the camera speaks of) and nothing told the scan made
    /// how (`told`: a field was found, whatever it said).
    static func left(first: Double?, told: Bool) -> Bool {
        guard !told, let first else { return false }
        return first >= saidFrom
    }

    /// How many times the room's light differs across the work in one of
    /// the camera's running pictures (the sensor's, lying on its side
    /// when the phone is upright), by the wall about `outline` (0–1
    /// across and down the upright screen's picture); nil where no wall
    /// tells, or the picture is of a kind not read here.
    static func spread(in picture: CVPixelBuffer, outline: [CGPoint]) -> Double? {
        guard outline.count == 4, let seen = pixels(of: picture) else { return nil }
        // Upright (u, v) lies at (v, 1 - u) of the sensor's picture.
        let work = outline.map { [Double($0.y), 1 - Double($0.x)] }
        let field = try? ScanCore.evenField(
            in: seen.pixels, rows: seen.rows, columns: seen.columns, work: work, surround: nil, chart: nil
        )
        return field?.spread
    }

    /// A running picture's pixels (rows × columns × RGB, a byte each), no
    /// longer than `side`, each the one at its place (none averaged):
    /// of the camera's two planes (light, and colour at half the size) or
    /// of BGRA.
    static func pixels(of picture: CVPixelBuffer, side: Int = liveSide) -> (pixels: [UInt8], rows: Int, columns: Int)? {
        let kind = CVPixelBufferGetPixelFormatType(picture)
        let full = kind == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let video = kind == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        guard full || video || kind == kCVPixelFormatType_32BGRA else { return nil }
        guard CVPixelBufferLockBaseAddress(picture, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        let width = CVPixelBufferGetWidth(picture), height = CVPixelBufferGetHeight(picture)
        guard width > 1, height > 1 else { return nil }
        let step = max(1, (max(width, height) + side - 1) / side)
        let columns = width / step, rows = height / step
        guard columns > 0, rows > 0 else { return nil }
        var out = [UInt8](repeating: 0, count: rows * columns * 3)
        func byte(_ value: Double) -> UInt8 { UInt8(min(255, max(0, value.rounded()))) }
        if kind == kCVPixelFormatType_32BGRA {
            guard let base = CVPixelBufferGetBaseAddress(picture) else { return nil }
            let row = CVPixelBufferGetBytesPerRow(picture)
            let bytes = base.assumingMemoryBound(to: UInt8.self)
            for y in 0 ..< rows {
                for x in 0 ..< columns {
                    let from = y * step * row + x * step * 4, to = (y * columns + x) * 3
                    out[to] = bytes[from + 2]
                    out[to + 1] = bytes[from + 1]
                    out[to + 2] = bytes[from]
                }
            }
            return (out, rows, columns)
        }
        guard CVPixelBufferGetPlaneCount(picture) >= 2,
              let lightBase = CVPixelBufferGetBaseAddressOfPlane(picture, 0),
              let colourBase = CVPixelBufferGetBaseAddressOfPlane(picture, 1)
        else { return nil }
        let lightRow = CVPixelBufferGetBytesPerRowOfPlane(picture, 0)
        let colourRow = CVPixelBufferGetBytesPerRowOfPlane(picture, 1)
        let colourWidth = CVPixelBufferGetWidthOfPlane(picture, 1), colourHeight = CVPixelBufferGetHeightOfPlane(picture, 1)
        guard colourWidth > 0, colourHeight > 0 else { return nil }
        let light = lightBase.assumingMemoryBound(to: UInt8.self)
        let colour = colourBase.assumingMemoryBound(to: UInt8.self)
        // The camera's video range keeps light in 16–235 and colour in 16–240.
        let lightGain = full ? 1.0 : 255.0 / 219.0, lightFrom = full ? 0.0 : 16.0
        let colourGain = full ? 1.0 : 255.0 / 224.0
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                let px = x * step, py = y * step
                let at = min(py / 2, colourHeight - 1) * colourRow + min(px / 2, colourWidth - 1) * 2
                let seen = (Double(light[py * lightRow + px]) - lightFrom) * lightGain
                let blue = (Double(colour[at]) - 128) * colourGain, red = (Double(colour[at + 1]) - 128) * colourGain
                // (BT.709, as the camera writes its pictures.)
                let to = (y * columns + x) * 3
                out[to] = byte(seen + 1.5748 * red)
                out[to + 1] = byte(seen - 0.1873 * blue - 0.4681 * red)
                out[to + 2] = byte(seen + 1.8556 * blue)
            }
        }
        return (out, rows, columns)
    }

    /// A wall's word and the lamp's further apart than this many times
    /// somewhere on the work: one of them is wrong (`evenness.APART_MOST`).
    static let apartMost = 1.3

    /// How many times apart, at most, `work` would come out by the two
    /// fields: at its corners, the middles of its sides and its middle,
    /// each field from where `one` leaves the light as it is
    /// (`evenness.apart`); nil of what is no work or no field.
    static func apart(_ one: ScanCore.Even, _ other: ScanCore.Even, work: [[Double]]) -> Double? {
        guard work.count == 4, work.allSatisfy({ $0.count == 2 }), one.at.count == 2,
              one.light.count == 6, other.light.count == 6
        else { return nil }
        var places = work
        places.append([work.map { $0[0] }.reduce(0, +) / 4, work.map { $0[1] }.reduce(0, +) / 4])
        for index in 0 ..< 4 {
            let next = work[(index + 1) % 4]
            places.append([(work[index][0] + next[0]) / 2, (work[index][1] + next[1]) / 2])
        }
        func log(_ field: ScanCore.Even, at place: [Double]) -> Double {
            let x = place[0] - 0.5, y = place[1] - 0.5, c = field.light
            let plane: Double = c[0] + c[1] * x + c[2] * y
            let bend: Double = c[3] * x * x + c[4] * x * y + c[5] * y * y
            return plane + bend
        }
        let mine = log(one, at: one.at), theirs = log(other, at: one.at)
        var most = 0.0
        for place in places {
            let off: Double = (log(one, at: place) - mine) - (log(other, at: place) - theirs)
            most = max(most, abs(off))
        }
        return exp(most)
    }

    /// The light to go by where the wall or the border told `told` and
    /// the phone's lamp `lamp` of the same work (`evenness.chosen`). The
    /// lamp is for where nothing else tells the light; beside a wall's
    /// word it is a second witness (his bridge of 2026-12-06: 3.3 times
    /// by the wall, whose fit took in the shadow under the canvas, 2.15
    /// by the lamp, the two 1.7 times apart; his cows and his tram: 1.1
    /// and 1.25 apart). Further apart than `apartMost` one of them is
    /// wrong, and the one that changes the scan less is gone by. A
    /// border's word is not doubted.
    static func chosen(_ told: ScanCore.Even?, lamp: ScanCore.Even?, work: [[Double]]) -> ScanCore.Even? {
        guard let told else { return lamp }
        guard let lamp, !told.border, let apart = apart(told, lamp, work: work) else { return told }
        return apart > apartMost && lamp.spread < told.spread ? lamp : told
    }

    /// A wall's word is held against the same wall read from a ring begun
    /// so much of the work's size further out: sure where the two leave
    /// the work no further apart than `ringSure` times, and the further
    /// ring's where they are more than `ringDoubt` apart
    /// (`evenness.RING_OUT`, `RING_SURE`, `RING_DOUBT`). The shadow a
    /// canvas casts lies nearest it: his bridge of 2026-12-06 read 3.5
    /// times by the nearer ring and 1.9 by the further (1.8 apart; its
    /// flash said 2.15), where his other walls were 1.01 to 1.15 apart.
    static let ringOut = 0.03
    static let ringSure = 1.1
    static let ringDoubt = 1.25

    /// `quad` with each corner so much of its size further from its
    /// middle (`evenness._grown`).
    static func grown(_ quad: [[Double]], by: Double) -> [[Double]] {
        guard !quad.isEmpty, quad.allSatisfy({ $0.count == 2 }) else { return quad }
        let x = quad.map { $0[0] }.reduce(0, +) / Double(quad.count)
        let y = quad.map { $0[1] }.reduce(0, +) / Double(quad.count)
        let times = 1 + 2 * by
        return quad.map { [x + ($0[0] - x) * times, y + ($0[1] - y) * times] }
    }

    /// What a wall's word comes to, held against the same wall read from
    /// further out, and whether it is sure (`evenness.settled`). A
    /// border's word and no word are as they are, and neither is sure.
    static func settled(
        _ told: ScanCore.Even?, further: ScanCore.Even?, work: [[Double]]
    ) -> (field: ScanCore.Even?, sure: Bool) {
        guard let told, !told.border, let further, !further.border,
              let off = apart(told, further, work: work)
        else { return (told, false) }
        if off > ringDoubt { return (further, false) }
        return (told, off <= ringSure)
    }

    /// Whether there is anything to take out (`evenness.uneven`).
    static func uneven(_ field: ScanCore.Even?) -> Bool {
        guard let field else { return false }
        return field.spread >= spreadLeast
    }

    /// `frame` where it is a frame about `work` (he may have moved the
    /// work's corners since it was found); else none.
    static func held(_ frame: [[Double]]?, about work: [[Double]]) -> [[Double]]? {
        guard let frame, frame.count == 4, work.count == 4,
              (frame + work).allSatisfy({ $0.count == 2 })
        else { return nil }
        let xs = frame.map { $0[0] }, ys = frame.map { $0[1] }
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return nil }
        let within = work.allSatisfy {
            $0[0] >= left - frameSlack && $0[0] <= right + frameSlack
                && $0[1] >= top - frameSlack && $0[1] <= bottom + frameSlack
        }
        return within ? frame : nil
    }

    /// The room's light in `image` (the whole photograph, upright) by the
    /// wall about `work` (corners on it, 0–1 across and down; `surround`
    /// its frame's, `chart` a colour chart's); nil where no wall tells.
    /// Never on the main thread.
    static func find(
        in image: UIImage, work: [[Double]], surround: [[Double]]?, chart: [[Double]]?
    ) -> ScanCore.Even? {
        guard let small = drawn(image, side: lookedSide) else { return nil }
        return try? ScanCore.evenField(
            in: small.pixels, rows: small.rows, columns: small.columns, work: work, surround: surround, chart: chart
        )
    }

    /// The same, a wall's word held against the same wall read from a
    /// ring begun `ringOut` further out: the light, and whether the wall
    /// tells it surely (`evenness.twice`). A sure wall needs no second
    /// witness: the scan whose first photograph has one takes no pair
    /// with the phone's flash (Mateusz 2026-12-06 20:26 UTC: "Wolę
    /// szybszy skan gdy błysk nie jest potrzebny"). Never on the main
    /// thread.
    static func twice(
        in image: UIImage, work: [[Double]], surround: [[Double]]?, chart: [[Double]]?
    ) -> (field: ScanCore.Even?, sure: Bool) {
        guard let small = drawn(image, side: lookedSide) else { return (nil, false) }
        func read(_ about: [[Double]]?) -> ScanCore.Even? {
            try? ScanCore.evenField(
                in: small.pixels, rows: small.rows, columns: small.columns, work: work, surround: about, chart: chart
            )
        }
        let near = read(surround)
        guard let told = near, !told.border else { return (near, false) }
        return settled(told, further: read(grown(surround ?? work, by: ringOut)), work: work)
    }

    /// `image` (the photograph the field was found in, at any size) in
    /// even light; nil where it could not be made. Never on the main thread.
    /// The same where no wall and no mount tells it, by the scan's pair
    /// (`OwnPairLight`): the work without the phone's lamp and with it.
    static func find(in image: UIImage, work: [[Double]], chart: [[Double]]?, by pair: OwnPairShot) -> ScanCore.Even? {
        asked(in: image, work: work, chart: chart, by: pair).field
    }

    /// The same, with what the scan notes of the asking (`lamp` in its
    /// note): whether the pair was read, at what measure, and whether it
    /// told a light, nothing, or failed (his still life of 2026-12-06
    /// 18:28 UTC had no wall and no mount and its pair told nothing: the
    /// flash added a third of the room's light there, where it is to add
    /// four fifths, and nothing in the scan's note said so).
    static func asked(
        in image: UIImage, work: [[Double]], chart: [[Double]]?, by pair: OwnPairShot
    ) -> (field: ScanCore.Even?, said: [String: Any]) {
        guard let light = OwnPairLight(pair) else { return (nil, ["read": false]) }
        var said: [String: Any] = [
            "read": true, "rows": light.room.rows, "columns": light.room.columns,
            "scale": (light.scale * 1000).rounded() / 1000, "focal": (light.focal * 10000).rounded() / 10000,
        ]
        guard let small = drawn(image, side: OwnPairLight.lookedSide) else { return (nil, said) }
        said["photo"] = [small.rows, small.columns]
        do {
            let field = try ScanCore.lampField(
                room: light.room.light, lit: light.lit.light, pairRows: light.room.rows, pairColumns: light.room.columns,
                scale: light.scale, in: small.pixels, rows: small.rows, columns: small.columns,
                work: work, chart: chart, focal: light.focal
            )
            said["told"] = field != nil
            if let field { said["spread"] = (field.spread * 1000).rounded() / 1000 }
            return (field, said)
        } catch {
            said["failed"] = String(describing: error).prefix(200).description
            return (nil, said)
        }
    }

    static func applied(_ image: UIImage, by field: ScanCore.Even) -> UIImage? {
        guard var whole = drawn(image, side: nil) else { return nil }
        do {
            try ScanCore.even(&whole.pixels, rows: whole.rows, columns: whole.columns, by: field)
        } catch {
            return nil
        }
        guard let provider = CGDataProvider(data: Data(whole.pixels) as CFData),
              let made = CGImage(
                  width: whole.columns, height: whole.rows, bitsPerComponent: 8, bitsPerPixel: 24,
                  bytesPerRow: whole.columns * 3, space: whole.colours,
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { return nil }
        return UIImage(cgImage: made, scale: image.scale, orientation: .up)
    }

    private struct Drawn {
        var pixels: [UInt8]
        var rows: Int
        var columns: Int
        var colours: CGColorSpace
    }

    /// `image`'s pixels (rows × columns × RGB, a byte each), whole or no
    /// longer than `side`, in its own colours where they are plain ones
    /// (as `OwnPicture.straight` draws a photograph).
    private static func drawn(_ image: UIImage, side: CGFloat?) -> Drawn? {
        // (What the steps show is upright already: `OwnWorkFlow.upright`.)
        guard image.imageOrientation == .up, let cg = image.cgImage, cg.width > 0, cg.height > 0 else { return nil }
        let scale = side.map { min(1, $0 / CGFloat(max(cg.width, cg.height))) } ?? 1
        let columns = max(1, Int((CGFloat(cg.width) * scale).rounded()))
        let rows = max(1, Int((CGFloat(cg.height) * scale).rounded()))
        var spaces: [CGColorSpace] = []
        if let own = cg.colorSpace, own.model == .rgb, own.supportsOutput, !own.isWideGamutRGB { spaces.append(own) }
        if let wide = CGColorSpace(name: CGColorSpace.displayP3) { spaces.append(wide) }
        spaces.append(CGColorSpaceCreateDeviceRGB())
        var drawing: (context: CGContext, colours: CGColorSpace)?
        for space in spaces where drawing == nil {
            if let made = CGContext(
                data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) {
                drawing = (made, space)
            }
        }
        guard let (context, colours) = drawing else { return nil }
        context.interpolationQuality = scale < 1 ? .high : .none
        context.draw(cg, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        guard let data = context.data else { return nil }
        var pixels = [UInt8](repeating: 0, count: rows * columns * 3)
        let rowBytes = context.bytesPerRow
        let converted = pixels.withUnsafeMutableBytes { raw -> vImage_Error in
            guard let base = raw.baseAddress else { return kvImageNullPointerArgument }
            var from = vImage_Buffer(
                data: data, height: vImagePixelCount(rows), width: vImagePixelCount(columns), rowBytes: rowBytes
            )
            var to = vImage_Buffer(
                data: base, height: vImagePixelCount(rows), width: vImagePixelCount(columns), rowBytes: columns * 3
            )
            return vImageConvert_RGBA8888toRGB888(&from, &to, vImage_Flags(kvImageNoFlags))
        }
        guard converted == kvImageNoError else { return nil }
        return Drawn(pixels: pixels, rows: rows, columns: columns, colours: colours)
    }
}
