import Foundation
import ImageIO

/// What the first photograph of a scan says took it, as the server reads
/// a photograph's EXIF (`lens.said`, `LensSaid` in `own_works.py`): what
/// the bend to take out is chosen by (`OwnLensChoice`), and sent with the
/// scan made whole, noted beside it.
struct OwnLensSaid: Codable, Hashable, Sendable {
    var model: String
    var lens: String = ""
    var film: Double = 0
    var zoom: Double = 1
    /// The photograph's size as taken.
    var width: Int
    var height: Int
    /// The camera's own table of how its lens bent this photograph.
    var table: [Double]? = nil
    var centre: [Double]? = nil

    /// Of the camera's own file; nil where it names no camera (a picture
    /// drawn anew, one from elsewhere without its EXIF).
    static func read(_ file: Data, camera: OwnLens?) -> OwnLensSaid? {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let model = (tiff[kCGImagePropertyTIFFModel] as? String ?? "").trimmingCharacters(in: .whitespaces)
        guard !model.isEmpty else { return nil }
        var said = OwnLensSaid(
            model: model,
            lens: exif[kCGImagePropertyExifLensModel] as? String ?? "",
            film: Self.number(exif[kCGImagePropertyExifFocalLenIn35mmFilm]) ?? 0,
            zoom: Self.number(exif[kCGImagePropertyExifDigitalZoomRatio]) ?? 1,
            width: width, height: height
        )
        if let camera {
            said.table = camera.table
            said.centre = camera.centre
        }
        return said
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    var json: [String: Any] {
        var out: [String: Any] = [
            "model": model, "lens": lens, "film": film, "zoom": zoom, "width": width, "height": height,
        ]
        if let table, let centre {
            out["table"] = table
            out["centre"] = centre
        }
        return out
    }
}

/// What a photograph is straightened by, chosen on the phone as the
/// server's `lens.chosen` chooses it (Mateusz 2026-12-05 13:46 UTC: "Po
/// co telefon pyta serwer o krzywiznę obiektywu?"): the numbers are
/// `lens.py`'s, held by `tests/test_scan_core.py`.
enum OwnLensChoice {
    /// The bends measured, by the camera's model (`lens.BENDS`).
    static let bends: [String: Double] = ["iPhone 18 Pro Max": -0.023]
    /// The main camera's focal length as of 35 mm film (`lens.MAIN`).
    static let mainLeast = 22.0
    static let mainMost = 26.0
    /// The sensor's whole picture (`lens.SHAPE`, `SHAPE_OFF`).
    static let shape = 4.0 / 3.0
    static let shapeOff = 0.01
    /// `lens.AGREES`, `ALONE`, `TABLE_LEAST`, `TABLE_MOST`, `TABLE_FAR`, `CENTRE_OFF`.
    static let agrees = 0.35
    static let alone = false
    static let tableLeast = 8
    static let tableMost = 512
    static let tableFar = 0.2
    static let centreOff = 0.1

    /// The bend to take out of a photograph that says it was taken so;
    /// nil, it stays as taken (`lens.said` and `lens.chosen`).
    static func bend(_ said: OwnLensSaid) -> OwnBend? {
        let film = said.film, zoom = said.zoom
        let main = (mainLeast ... mainMost).contains(film) && zoom < 1.05
            && !said.lens.lowercased().contains("front") && whole(width: said.width, height: said.height)
        guard main else { return nil }
        return chosen(bends[said.model], table: said.table, centre: said.centre)
    }

    static func whole(width: Int, height: Int) -> Bool {
        let least = Double(min(width, height)), most = Double(max(width, height))
        guard least > 0 else { return false }
        return abs(most / least - shape) <= shape * shapeOff
    }

    static func chosen(_ measured: Double?, table values: [Double]?, centre: [Double]?) -> OwnBend? {
        let own = table(values, centre: centre).map { OwnBend(table: $0.values, centre: $0.centre) }
        guard let measured else { return alone ? own : nil }
        if let own, abs(like(own) - measured) <= agrees * abs(measured) { return own }
        return OwnBend(k1: measured)
    }

    /// The camera's table and the lens's middle, where they are that (`lens.table`).
    static func table(_ values: [Double]?, centre: [Double]?) -> (values: [Double], centre: [Double])? {
        guard let values, let centre, centre.count == 2,
              (tableLeast ... tableMost).contains(values.count),
              values.allSatisfy({ $0.isFinite && abs($0) <= tableFar }),
              abs(centre[0] - 0.5) <= centreOff, abs(centre[1] - 0.5) <= centreOff
        else { return nil }
        return (values, centre.map { ($0 * 100_000).rounded() / 100_000 })
    }

    /// The one radial term nearest what `bend` says of a 4:3 photograph (`lens.like`).
    static func like(_ bend: OwnBend) -> Double {
        guard !bend.table.isEmpty else { return bend.k1 }
        let width = 4.0, height = 3.0
        let half = hypot(width, height) / 2
        let cx = bend.centre[0] * width, cy = bend.centre[1] * height
        let reach = hypot(max(cx, width - cx), max(cy, height - cy))
        let last = bend.table.count - 1
        var top = 0.0, bottom = 0.0
        for i in 0 ..< 200 {
            let radius = (Double(i) + 0.5) / 200 * reach
            let u = radius / half
            let at = min(max(radius / reach * Double(last), 0), Double(last))
            let low = Int(at.rounded(.down)), high = min(low + 1, last)
            let share = bend.table[low] + (bend.table[high] - bend.table[low]) * (at - Double(low))
            top += share * u * u * u
            bottom += u * u * u * u * u
        }
        return top / bottom
    }
}

/// The sparks a canvas's weave and a paint's ridges throw back at the
/// camera, taken out of a scan where he turns it on at the scan's page
/// (Mateusz 2026-12-07; the server's `imaging/glints.py`, the core's
/// `scan_glint.cpp`). Never done by itself: on a print behind glass the
/// same step greys small white lettering.
struct OwnSparks: Sendable, Equatable {
    /// The work's corners on the photograph the scan is made of (0–1
    /// across and down); nil, the photograph whole.
    var work: [[Double]]?
    /// The work's longer side on the wall, in millimetres (the LiDAR's);
    /// nil where nobody measured.
    var millimetres: Double?

    /// How long (pixels) what is under a spark is, in a photograph of
    /// `rows` × `columns`: about a millimetre of the work where its size
    /// is known (`glints.length`).
    func length(rows: Int, columns: Int) -> Int {
        ScanCore.glintLength(pixels: Self.longer(work, rows: rows, columns: columns), millimetres: millimetres)
    }

    /// The work's longer side in the photograph, in pixels: the longer of
    /// its two pairs of sides, each pair's mean.
    static func longer(_ work: [[Double]]?, rows: Int, columns: Int) -> Double {
        guard let work, work.count == 4, work.allSatisfy({ $0.count == 2 }) else {
            return Double(max(rows, columns))
        }
        func side(_ a: Int, _ b: Int) -> Double {
            hypot((work[a][0] - work[b][0]) * Double(columns), (work[a][1] - work[b][1]) * Double(rows))
        }
        return max((side(0, 1) + side(2, 3)) / 2, (side(1, 2) + side(3, 0)) / 2)
    }
}

/// The scan made whole on the phone (Mateusz 2026-12-05 13:15 UTC: "Cała
/// obróbka na telefonie. Na serwer idzie już połączone, jedno zdjęcie."):
/// the one photograph the work is made of, as the server made it of the
/// photograph waiting (`OwnWorks._finished`): without its lens's bend, in
/// the white balance he set, as light as he chose.
enum OwnFinish {
    struct Made: Sendable {
        /// A plain JPEG (sRGB, upright), as the server keeps it.
        var file: Data
        /// The bend taken out of it; nil, it is as taken.
        var straight: OwnBend?
        var seconds: Double
        /// The room's light was taken out of it (`OwnEven`).
        var evened = false
        /// The sparks of its canvas were taken out of it (`OwnSparks`),
        /// with lines this long; nil, they were not.
        var sparks: Int?
    }

    /// `merged`: the scan the phone made (a plain JPEG, without `bend`
    /// where `mergedStraight` says so), else `first`, the first
    /// photograph as taken (the camera's file, or in a chart's colours).
    /// `even`: the room's light to take out of it (found in the
    /// photograph he saw, which is this one small), before the balance
    /// and how light it is. `sparks`: his canvas's sparks to take out
    /// of it, after the light. nil where it could not be made.
    ///
    /// `firstWhole`, `mergedWhole`: the same two pixel for pixel, where
    /// the phone kept them so (`OwnScanFile`): the finished scan is then
    /// made of those and is the one JPEG ever written of it (Mateusz
    /// 2026-12-06 09:16 UTC: "Jeden zapis JPEG… Zależy mi na jakości").
    static func make(
        first: Data, merged: Data?, mergedStraight: OwnBend?, bend: OwnBend?, balance: Double, bright: Double?,
        even: ScanCore.Even? = nil, sparks: OwnSparks? = nil, firstWhole: OwnScanFile? = nil,
        mergedWhole: OwnScanFile? = nil
    ) -> Made? {
        let began = ProcessInfo.processInfo.systemUptime
        let base = merged ?? first
        let whole = merged != nil ? mergedWhole : firstWhole
        var straight = merged != nil ? mergedStraight : nil
        let bending = straight == nil ? bend : nil
        // The phone's own scan as a JPEG alone, with nothing more to do:
        // as it is.
        if merged != nil, whole == nil, bending == nil, abs(balance) < 1e-3, bright == nil, even == nil,
           sparks == nil {
            return Made(file: base, straight: straight, seconds: 0)
        }
        return autoreleasepool {
            var pixels: [UInt8]
            let rows: Int, columns: Int
            if let kept = whole?.pixels() {
                (pixels, rows, columns) = kept
            } else {
                guard let size = PhoneScan.size(of: base),
                      let read = PhoneScan.pixels(of: base, columns: size.columns, rows: size.rows)
                else { return nil }
                (pixels, rows, columns) = (read, size.rows, size.columns)
            }
            if let bending, (try? ScanCore.straight(&pixels, rows: rows, columns: columns, by: bending)) != nil {
                straight = bending
            }
            var evened = false
            if let even, (try? ScanCore.even(&pixels, rows: rows, columns: columns, by: even)) != nil {
                evened = true
            }
            var sparked: Int?
            if let sparks {
                let length = sparks.length(rows: rows, columns: columns)
                if (try? ScanCore.glints(&pixels, rows: rows, columns: columns, work: sparks.work, length: length))
                    != nil {
                    sparked = length
                }
            }
            OwnBalance.apply(&pixels, balance: balance)
            if let bright {
                guard (try? ScanCore.bright(&pixels, rows: rows, columns: columns, bright: bright)) != nil
                else { return nil }
            }
            guard let file = PhoneScan.jpeg(
                pixels: Data(pixels), rows: rows, columns: columns, quality: PhoneScan.finished
            ) else { return nil }
            return Made(
                file: file, straight: straight, seconds: ProcessInfo.processInfo.systemUptime - began, evened: evened,
                sparks: sparked
            )
        }
    }
}

extension OwnBalance {
    /// What each level of red, green and blue becomes at `balance`, as the
    /// server's `balance.apply` has it (768 levels: red's, green's, blue's).
    static func levels(_ balance: Double) -> [UInt8] {
        let gain = gains(balance)
        var out: [UInt8] = []
        out.reserveCapacity(768)
        for g in [gain.red, gain.green, gain.blue] {
            for level in 0 ..< 256 {
                let light = min(1, linear(Double(level) / 255) * g)
                // Python's round: halves to even.
                out.append(UInt8((255 * coded(light)).rounded(.toNearestOrEven)))
            }
        }
        return out
    }

    /// Pixels (rows × columns × RGB) at `balance`; as they are at none.
    static func apply(_ pixels: inout [UInt8], balance: Double) {
        guard abs(balance) >= 1e-3 else { return }
        let table = levels(balance)
        table.withUnsafeBufferPointer { t in
            pixels.withUnsafeMutableBufferPointer { p in
                var i = 0
                let n = p.count - p.count % 3
                while i < n {
                    p[i] = t[Int(p[i])]
                    p[i + 1] = t[256 + Int(p[i + 1])]
                    p[i + 2] = t[512 + Int(p[i + 2])]
                    i += 3
                }
            }
        }
    }

    private static func linear(_ coded: Double) -> Double {
        coded <= 0.04045 ? coded / 12.92 : pow((coded + 0.055) / 1.055, 2.4)
    }

    private static func coded(_ light: Double) -> Double {
        light <= 0.0031308 ? light * 12.92 : 1.055 * pow(light, 1 / 2.4) - 0.055
    }
}

/// What the phone made a scan of, sent to the server after the scan
/// itself to be kept two weeks as it is (Mateusz 2026-12-05 17:21 UTC:
/// "Na pewno zbieraj sobie komplet zdjęć na potrzeby testów, najwyżej
/// potem to wyłączymy"): since the phone makes the scan whole, nothing
/// else tells how a scan came to look as it does. The server makes
/// nothing of them (`own_works.py`, `_SOURCE_FILE`).
struct OwnSources: Sendable {
    /// The first photograph as the sensor took it (Apple ProRAW), where
    /// there was one, and as the camera made it.
    var raw: Data?
    var first: Data
    /// The side photographs' own files, and the room tracking's picture
    /// from the first's own place (`OwnShots.same`).
    var sides: [Data] = []
    var same: Data?
    /// The work in the phone's lamp's light (`OwnLamp`): three pictures
    /// from each side.
    var lamps: [OwnLampShot] = []
    /// The work from the last side as the sensor took it, without the
    /// lamp and with it (`OwnPair`).
    var pair: OwnPairShot?
    /// The first in a chart's colours, and the scan of the three before
    /// he set how light it is; nil where there was none.
    var trued: Data?
    var merged: Data?
    /// What the phone noted (JSON).
    var note: Data

    /// The files by the names the server keeps them under, the small
    /// ones first: what is lost when the app goes is the largest.
    var files: [(name: String, data: Data)] {
        var out: [(String, Data)] = [("sources.json", note), ("first.\(Self.kind(first))", first)]
        for (n, side) in sides.prefix(9).enumerated() { out.append(("side\(n + 1).\(Self.kind(side))", side)) }
        if let same { out.append(("same.jpg", same)) }
        for (n, lamp) in lamps.prefix(OwnLamp.most).enumerated() { out += lamp.files(number: n + 1) }
        if let merged { out.append(("merged.jpg", merged)) }
        if let trued { out.append(("true.jpg", trued)) }
        if let raw { out.append(("first.dng", raw)) }
        if let pair { out += pair.files }
        return out
    }

    /// "jpg" for a JPEG, "heic" for anything else the camera writes.
    static func kind(_ file: Data) -> String {
        file.count > 2 && file[file.startIndex] == 0xFF && file[file.startIndex + 1] == 0xD8 ? "jpg" : "heic"
    }

    /// Sent one after another, in no one's way: nothing waits for it, and
    /// what fails is left (the scan itself is with the server already).
    @MainActor
    func send(token: String, by backend: any FrameBackend) {
        let time = BackgroundTime(name: "scan-sources")
        let files = files
        Task.detached(priority: .utility) {
            for file in files {
                do {
                    try await backend.sendOwnSource(token: token, name: file.name, file.data)
                } catch {
                    break
                }
            }
            await MainActor.run { time.end() }
        }
    }
}
