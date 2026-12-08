import CoreGraphics
import Foundation
import FrameScan
import ImageIO
import UniformTypeIdentifiers

/// The scan of three merged on the phone: the server's merge
/// (`imaging/reflections.py`) written once more in C++ on the same OpenCV
/// (`core/scan`, linked as `libframescan`, `scripts/build-scan.sh`).
///
/// Mateusz 2026-11-18 23:34 UTC: "przyspieszyć składanie obrazów … Może
/// iPhone mógłby wykonywać część pracy znacznie szybciej niż serwer?". First
/// a trial (2026-11-19 00:12 UTC, "Najpierw próba na iPhonie": Konfiguracja →
/// Diagnostyka merges his kept scans with it, to be timed and compared with
/// the server's, `ScanTrial`), then the scans he takes (07:42 UTC, "Tak,
/// składaj na iPhonie": `PhoneScan`).
enum ScanCore {
    /// What a merge came to, and the seconds each part of it took, by the
    /// names the server's log gives them ("laid", "own", "layer"…).
    struct Note: Equatable, Sendable {
        var used: Int
        var removed: Double
        var doubt: Bool
        var took: [String: Double]
        /// The side photographs' colours were brought to the first's by
        /// the picture from the first's own place (`merge`'s `same`).
        var coloured = false

        /// All of it: the files read, the merge, the file written.
        var seconds: Double { took.values.reduce(0, +) }
    }

    struct Failed: LocalizedError {
        let told: String
        var errorDescription: String? { "Składanie na iPhonie nie powiodło się: \(told)" }
    }

    /// What the core was built of ("OpenCV 5.0.0, 6 thread(s) of 6 core(s)").
    static var built: String { String(cString: frame_scan_built()) }

    /// `first` without the reflections `sides` do not share, within the
    /// work's `corners` on it (x and y of its top left, top right, bottom
    /// right and bottom left, 0–1), written to `into`. All of them `.npy`
    /// files of rows × columns × RGB. `anyway`: also of photographs that
    /// show no one flat work, as the server makes the scan he chooses from.
    /// `same`: the side photographs' camera's picture from where the first
    /// was taken, where there is one: their colours are brought to the
    /// first's by it (the server's `reflections._coloured`).
    /// Seconds of all the phone's cores: never on the main thread.
    static func merge(
        first: URL, sides: [URL], same: URL? = nil, corners: [Double], anyway: Bool, into: URL
    ) throws -> Note {
        guard corners.count == 8 else { throw Failed(told: "the work's four corners are not given") }
        var note = frame_scan_note()
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let paths: [UnsafeMutablePointer<CChar>?] = sides.map { strdup($0.path) }
        defer { paths.forEach { free($0) } }
        let given: [UnsafePointer<CChar>?] = paths.map { UnsafePointer($0) }
        let status = given.withUnsafeBufferPointer { sides in
            frame_scan_merge_files(
                first.path, sides.baseAddress, Int32(sides.count), same?.path, corners, anyway ? 1 : 0,
                into.path, &note, &error, size
            )
        }
        guard status == 0 else { throw Failed(told: told(error)) }
        return Note(note)
    }

    /// The picture at `picture` (a `.npy` of rows × columns × RGB) put in
    /// the colours a colour chart beside the work gives it, in place, as
    /// the server puts its own copy (`colorchecker.apply`): `tables` the
    /// file the server gives of the chart it read in the first photograph
    /// (`FrameBackend.ownChartTables`). Done to each of a scan's
    /// photographs before `merge`.
    static func chart(_ picture: URL, by tables: URL) throws {
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        guard frame_scan_chart_file(picture.path, tables.path, &error, size) == 0 else {
            throw Failed(told: told(error))
        }
    }

    /// The picture at `picture` (a `.npy` of rows × columns × RGB) as a lens
    /// without `bend` would have drawn it, in place: the server's
    /// `lens.straight`, pixel for pixel. Done to the scan the phone made
    /// before it is sent (Mateusz 2026-11-19 09:52 UTC: "prostowanie
    /// obiektywu. Czy tego także nie lepiej robić na iPhone? … telefon i
    /// tak pewnie zrobi to szybciej"): the server then keeps the work as
    /// it came.
    static func straight(_ picture: URL, by bend: OwnBend) throws {
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = bend.table.withUnsafeBufferPointer { table in
            frame_scan_straight_file(
                picture.path, bend.k1, table.baseAddress, Int32(table.count), bend.centreX, bend.centreY,
                &error, size
            )
        }
        guard status == 0 else { throw Failed(told: told(error)) }
    }

    /// The same of `pixels` (rows × columns × RGB, a byte each), in place:
    /// what the phone shows him of a photograph.
    static func straight(_ pixels: inout [UInt8], rows: Int, columns: Int, by bend: OwnBend) throws {
        guard rows > 0, columns > 0, pixels.count == rows * columns * 3 else {
            throw Failed(told: "the picture is not rows × columns × 3")
        }
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = bend.table.withUnsafeBufferPointer { table in
            pixels.withUnsafeMutableBufferPointer { raw in
                frame_scan_straight_pixels(
                    raw.baseAddress, Int32(rows), Int32(columns), bend.k1, table.baseAddress, Int32(table.count),
                    bend.centreX, bend.centreY, &error, size
                )
            }
        }
        guard status == 0 else { throw Failed(told: told(error)) }
    }

    /// `corners` (x and y each, 0–1 across and down a photograph `columns`
    /// by `rows`) set on the photograph as taken, where they are on it
    /// straightened (the server's `lens.moved`); `back`: set on it
    /// straightened, where they are on it as taken (`lens.bent`), which is
    /// what the server, the merge and the LiDAR's depth go by.
    static func moved(
        _ corners: [[Double]], columns: Int, rows: Int, by bend: OwnBend, back: Bool = false
    ) throws -> [[Double]] {
        guard corners.allSatisfy({ $0.count == 2 }) else { throw Failed(told: "a corner is an x and a y") }
        var points = corners.flatMap { $0 }
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count), many = Int32(corners.count)
        let status = bend.table.withUnsafeBufferPointer { table in
            points.withUnsafeMutableBufferPointer { raw in
                frame_scan_lens_points(
                    raw.baseAddress, many, Int32(columns), Int32(rows), bend.k1, table.baseAddress,
                    Int32(table.count), bend.centreX, bend.centreY, back ? 1 : 0, &error, size
                )
            }
        }
        guard status == 0 else { throw Failed(told: told(error)) }
        return stride(from: 0, to: points.count, by: 2).map { [points[$0], points[$0 + 1]] }
    }

    /// A colour chart read in the sensor's light (Mateusz 2026-12-05):
    /// where it lies, the matrix that takes that light to the chart's
    /// colours, how far its patches are off then and how many counted.
    struct RawChart: Equatable, Sendable {
        /// x and y of its four corners (0–1 across and down).
        var corners: [[Double]]
        /// 3 rows of 4, row after row: true light = matrix × (the sensor's
        /// light, 1). The fourth column takes off the light the lens
        /// spreads over the whole picture (`rawchart.RawChart`).
        var matrix: [Double]
        var left: Double
        var used: Int

        /// As the server reads it (`rawchart.RawChart`).
        var told: [String: Any] {
            [
                "corners": corners,
                "matrix": stride(from: 0, to: 12, by: 4).map { Array(matrix[$0 ..< $0 + 4]) },
                "left": left,
                "used": used,
            ]
        }
    }

    /// The chart in `light` (rows × columns × `channels` floats, 3 or 4:
    /// the sensor's light, upright), as the server's `rawchart.find`; nil
    /// where there is none whose patches can be put back.
    /// `most`: how far off its patches may be once put back, for a chart
    /// only to be known for one in the camera's running picture
    /// (`OwnChartSeen`); nil, as far as its colours can be gone by.
    static func rawChart(
        in light: UnsafePointer<Float>, rows: Int, columns: Int, channels: Int, most: Double? = nil
    ) throws -> RawChart? {
        var chart = frame_scan_raw_chart()
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = most.map {
            frame_scan_raw_seen(light, Int32(rows), Int32(columns), Int32(channels), $0, &chart, &error, size)
        } ?? frame_scan_raw_find(light, Int32(rows), Int32(columns), Int32(channels), &chart, &error, size)
        guard status == 0 else { throw Failed(told: told(error)) }
        guard chart.found != 0 else { return nil }
        let corners = withUnsafeBytes(of: chart.corners) { Array($0.bindMemory(to: Double.self)) }
        let matrix = withUnsafeBytes(of: chart.matrix) { Array($0.bindMemory(to: Double.self)) }
        return RawChart(
            corners: stride(from: 0, to: 8, by: 2).map { [corners[$0], corners[$0 + 1]] },
            matrix: matrix, left: chart.left, used: Int(chart.used)
        )
    }

    /// `light` (as above) in the chart's colours, into `into` (rows ×
    /// columns × 3 bytes, sRGB): `rawchart.true`.
    static func rawTrue(
        _ light: UnsafePointer<Float>, rows: Int, columns: Int, channels: Int, by chart: RawChart,
        into: UnsafeMutablePointer<UInt8>
    ) throws {
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        guard chart.matrix.count == 12 else { throw Failed(told: "the matrix is not 3 rows of 4") }
        let status = chart.matrix.withUnsafeBufferPointer { matrix in
            frame_scan_raw_true(
                light, Int32(rows), Int32(columns), Int32(channels), matrix.baseAddress, into, &error, size
            )
        }
        guard status == 0 else { throw Failed(told: told(error)) }
    }

    /// `pixels` (rows × columns × RGB, a byte each, in a chart's colours)
    /// as light as `bright` has it (-1 deeper dark tones … 0 the chart's … 1
    /// the phone's), in
    /// place: the server's `brightness.apply`.
    static func bright(_ pixels: inout [UInt8], rows: Int, columns: Int, bright: Double) throws {
        guard rows > 0, columns > 0, pixels.count == rows * columns * 3 else {
            throw Failed(told: "the picture is not rows × columns × 3")
        }
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = pixels.withUnsafeMutableBufferPointer { raw in
            frame_scan_bright_pixels(raw.baseAddress, Int32(rows), Int32(columns), bright, &error, size)
        }
        guard status == 0 else { throw Failed(told: told(error)) }
    }

    /// How the room's light goes across a photograph, told by the wall
    /// about the work (the server's `evenness.Field`; Mateusz 2026-12-05
    /// 17:21 UTC, of the trial on his forest: "Próba którą pokazałeś
    /// wygląda super").
    struct Even: Equatable, Sendable {
        /// The log of light as a polynomial of the place (x and y from
        /// -0.5 to 0.5: 1, x, y, x², x·y, y²), and the logs of red and of
        /// blue over green as planes.
        var light: [Double]
        var red: [Double]
        var blue: [Double]
        /// Where nothing changes (0–1 across and down): the chart's
        /// middle, else the work's.
        var at: [Double]
        /// How far the wall is off the field, how many of the work's
        /// sides had a wall, how many times the light differs across it.
        var left: Double
        var sides: Int
        var spread: Double
        /// Told by the work's own plain border (a passe-partout), not by
        /// the wall: his cows under glass of 2026-12-05, whose wall lay
        /// in their deep frame's shade.
        var border = false
        /// Told by the phone's lamp (`lampField`), not by wall or border.
        var lamp = false

        /// As the server reads it (`evenness.Field.from_json`).
        var told: [String: Any] {
            [
                "light": light, "red": red, "blue": blue, "at": at, "left": left, "sides": sides,
                "spread": spread, "border": border, "lamp": lamp,
            ]
        }

        fileprivate var field: frame_scan_even_field {
            var field = frame_scan_even_field()
            field.found = 1
            if light.count == 6 {
                field.light = (light[0], light[1], light[2], light[3], light[4], light[5])
            }
            if red.count == 3 { field.red = (red[0], red[1], red[2]) }
            if blue.count == 3 { field.blue = (blue[0], blue[1], blue[2]) }
            if at.count == 2 { field.at = (at[0], at[1]) }
            field.left = left
            field.sides = Int32(sides)
            field.spread = spread
            return field
        }
    }

    /// The room's light in `pixels` (rows × columns × RGB, a byte each:
    /// the whole photograph, at any size) by the wall about `work` (x and
    /// y of its four corners, 0–1 across and down; `surround` its frame's,
    /// `chart` a colour chart's): the server's `evenness.find`. nil where
    /// no wall tells.
    static func evenField(
        in pixels: [UInt8], rows: Int, columns: Int, work: [[Double]], surround: [[Double]]?, chart: [[Double]]?
    ) throws -> Even? {
        func flat(_ quad: [[Double]]?) -> [Double]? {
            guard let quad, quad.count == 4, quad.allSatisfy({ $0.count == 2 }) else { return nil }
            return quad.flatMap { $0 }
        }
        guard rows > 0, columns > 0, pixels.count == rows * columns * 3, let work = flat(work) else {
            throw Failed(told: "the picture is not rows × columns × 3, or the work has no four corners")
        }
        let surround = flat(surround), chart = flat(chart)
        var field = frame_scan_even_field()
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = pixels.withUnsafeBufferPointer { raw -> Int32 in
            work.withUnsafeBufferPointer { work in
                // (None is an empty array, told as no pointer.)
                (surround ?? []).withUnsafeBufferPointer { surround in
                    (chart ?? []).withUnsafeBufferPointer { chart in
                        frame_scan_even_find(
                            raw.baseAddress, Int32(rows), Int32(columns), work.baseAddress,
                            surround.isEmpty ? nil : surround.baseAddress, chart.isEmpty ? nil : chart.baseAddress,
                            &field, &error, size
                        )
                    }
                }
            }
        }
        guard status == 0 else { throw Failed(told: told(error)) }
        guard field.found != 0 else { return nil }
        return Even(
            light: withUnsafeBytes(of: field.light) { Array($0.bindMemory(to: Double.self)) },
            red: withUnsafeBytes(of: field.red) { Array($0.bindMemory(to: Double.self)) },
            blue: withUnsafeBytes(of: field.blue) { Array($0.bindMemory(to: Double.self)) },
            at: withUnsafeBytes(of: field.at) { Array($0.bindMemory(to: Double.self)) },
            left: field.left, sides: Int(field.sides), spread: field.spread, border: field.border != 0
        )
    }

    /// The same of the wall alone in the photograph's light as it was
    /// before a picture was made of it (`light`: rows × columns × RGB, a
    /// float each: the true light a chart set, nothing cut off at 1): the
    /// server's `evenness.by_light`. A picture shows no light past its
    /// white, and a wall lit more than the chart tells nothing there.
    static func evenField(
        light: [Float], rows: Int, columns: Int, work: [[Double]], surround: [[Double]]?, chart: [[Double]]?
    ) throws -> Even? {
        func flat(_ quad: [[Double]]?) -> [Double]? {
            guard let quad, quad.count == 4, quad.allSatisfy({ $0.count == 2 }) else { return nil }
            return quad.flatMap { $0 }
        }
        guard rows > 0, columns > 0, light.count == rows * columns * 3, let work = flat(work) else {
            throw Failed(told: "the light is not rows × columns × 3, or the work has no four corners")
        }
        let surround = flat(surround), chart = flat(chart)
        var field = frame_scan_even_field()
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = light.withUnsafeBufferPointer { raw -> Int32 in
            work.withUnsafeBufferPointer { work in
                (surround ?? []).withUnsafeBufferPointer { surround in
                    (chart ?? []).withUnsafeBufferPointer { chart in
                        frame_scan_even_light(
                            raw.baseAddress, Int32(rows), Int32(columns), work.baseAddress,
                            surround.isEmpty ? nil : surround.baseAddress, chart.isEmpty ? nil : chart.baseAddress,
                            &field, &error, size
                        )
                    }
                }
            }
        }
        guard status == 0 else { throw Failed(told: told(error)) }
        guard field.found != 0 else { return nil }
        return Even(
            light: withUnsafeBytes(of: field.light) { Array($0.bindMemory(to: Double.self)) },
            red: withUnsafeBytes(of: field.red) { Array($0.bindMemory(to: Double.self)) },
            blue: withUnsafeBytes(of: field.blue) { Array($0.bindMemory(to: Double.self)) },
            at: withUnsafeBytes(of: field.at) { Array($0.bindMemory(to: Double.self)) },
            left: field.left, sides: Int(field.sides), spread: field.spread, border: field.border != 0
        )
    }

    /// The room's light in `pixels` (as above) by the scan's pair, where
    /// no wall and no border tells it: the work from one place without
    /// the phone's lamp (`room`) and with it (`lit`), each `pairRows` ×
    /// `pairColumns` floats (the sensor's green, 0–1 of its own
    /// photograph), `scale` what `lit` is multiplied by to be at `room`'s
    /// exposure, `focal` the pair's lens over its picture's diagonal: the
    /// server's `evenness.by_lamp`. nil where the lamp tells nothing.
    static func lampField(
        room: [Float], lit: [Float], pairRows: Int, pairColumns: Int, scale: Double,
        in pixels: [UInt8], rows: Int, columns: Int, work: [[Double]], chart: [[Double]]?, focal: Double
    ) throws -> Even? {
        func flat(_ quad: [[Double]]?) -> [Double]? {
            guard let quad, quad.count == 4, quad.allSatisfy({ $0.count == 2 }) else { return nil }
            return quad.flatMap { $0 }
        }
        guard pairRows > 0, pairColumns > 0, room.count == pairRows * pairColumns, lit.count == room.count,
              rows > 0, columns > 0, pixels.count == rows * columns * 3, let work = flat(work)
        else {
            throw Failed(told: "the pair or the picture is not of its size, or the work has no four corners")
        }
        let chart = flat(chart)
        var field = frame_scan_even_field()
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = room.withUnsafeBufferPointer { room -> Int32 in
            lit.withUnsafeBufferPointer { lit in
                pixels.withUnsafeBufferPointer { raw in
                    work.withUnsafeBufferPointer { work in
                        (chart ?? []).withUnsafeBufferPointer { chart in
                            frame_scan_even_lamp(
                                room.baseAddress, lit.baseAddress, Int32(pairRows), Int32(pairColumns), scale,
                                raw.baseAddress, Int32(rows), Int32(columns), work.baseAddress,
                                chart.isEmpty ? nil : chart.baseAddress, focal, &field, &error, size
                            )
                        }
                    }
                }
            }
        }
        guard status == 0 else { throw Failed(told: told(error)) }
        guard field.found != 0 else { return nil }
        return Even(
            light: withUnsafeBytes(of: field.light) { Array($0.bindMemory(to: Double.self)) },
            red: withUnsafeBytes(of: field.red) { Array($0.bindMemory(to: Double.self)) },
            blue: withUnsafeBytes(of: field.blue) { Array($0.bindMemory(to: Double.self)) },
            at: withUnsafeBytes(of: field.at) { Array($0.bindMemory(to: Double.self)) },
            left: field.left, sides: Int(field.sides), spread: field.spread, border: false, lamp: field.lamp != 0
        )
    }

    /// `pixels` (as above: the photograph the field was found in, at any
    /// size) in even light, in place: the server's `evenness.apply`.
    static func even(_ pixels: inout [UInt8], rows: Int, columns: Int, by even: Even) throws {
        guard rows > 0, columns > 0, pixels.count == rows * columns * 3 else {
            throw Failed(told: "the picture is not rows × columns × 3")
        }
        guard even.light.count == 6, even.red.count == 3, even.blue.count == 3, even.at.count == 2 else {
            throw Failed(told: "the field is not six, three, three and two numbers")
        }
        var field = even.field
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = pixels.withUnsafeMutableBufferPointer { raw in
            frame_scan_even_pixels(raw.baseAddress, Int32(rows), Int32(columns), &field, &error, size)
        }
        guard status == 0 else { throw Failed(told: told(error)) }
    }

    /// The floats of a way from the phone's picture to a chart's colours.
    static var rawTableCount: Int { Int(frame_scan_raw_cells()) * 3 }

    /// That way (`rawchart.learn`), from `picture` (the phone's) and
    /// `truth` (the same in the chart's colours), rows × columns × RGB both.
    static func rawLearn(picture: [UInt8], truth: [UInt8], rows: Int, columns: Int) throws -> [Float] {
        guard rows > 0, columns > 0, picture.count == rows * columns * 3, truth.count == picture.count else {
            throw Failed(told: "the pictures are not rows × columns × 3")
        }
        var table = [Float](repeating: 0, count: rawTableCount)
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        let status = table.withUnsafeMutableBufferPointer { into in
            frame_scan_raw_learn(picture, truth, Int32(rows), Int32(columns), into.baseAddress, &error, size)
        }
        guard status == 0 else { throw Failed(told: told(error)) }
        return table
    }

    /// The picture at `picture` (a `.npy` of rows × columns × RGB) put
    /// through `table` (`rawLearn`), in place: `rawchart.through`.
    static func rawThrough(_ picture: URL, by table: [Float]) throws {
        guard table.count == rawTableCount else { throw Failed(told: "the way is not a whole table") }
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        guard frame_scan_raw_through_file(picture.path, table, &error, size) == 0 else {
            throw Failed(told: told(error))
        }
    }

    /// A scene made up (a work under glass with a lamp in it, photographed
    /// three times), `side` pixels long, merged: nothing read or written.
    /// For a test of the core as it is linked into the app.
    static func madeUp(side: Int) throws -> Note {
        var note = frame_scan_note()
        var error = [CChar](repeating: 0, count: 512)
        let size = Int32(error.count)
        guard frame_scan_made_up(Int32(side), &note, &error, size) == 0 else {
            throw Failed(told: told(error))
        }
        return Note(note)
    }

    private static func told(_ error: [CChar]) -> String {
        String(decoding: error.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}

private extension ScanCore.Note {
    init(_ note: frame_scan_note) {
        self.init(
            used: Int(note.used),
            removed: note.removed,
            doubt: note.doubt != 0,
            took: [
                "read": note.read, "laid": note.laid, "own": note.own, "layer": note.layer,
                "mended": note.mended, "whole": note.whole, "written": note.written,
            ],
            coloured: note.coloured != 0
        )
    }
}

/// A picture as the core reads and writes it: a NumPy `.npy` file of rows ×
/// columns × RGB, a byte each.
enum ScanPicture {
    /// The head of such a file, as NumPy writes it (version 1.0).
    static func head(rows: Int, columns: Int) -> Data {
        var head = "{'descr': '|u1', 'fortran_order': False, 'shape': (\(rows), \(columns), 3), }"
        head += String(repeating: " ", count: (64 - (10 + head.utf8.count + 1) % 64) % 64) + "\n"
        var data = Data([0x93, 0x4E, 0x55, 0x4D, 0x50, 0x59, 1, 0])  // "\x93NUMPY", version 1.0
        data.append(contentsOf: [UInt8(head.utf8.count & 0xFF), UInt8(head.utf8.count >> 8)])
        data.append(Data(head.utf8))
        return data
    }

    /// The picture's rows and columns, and where its bytes begin.
    static func shape(of npy: Data) -> (rows: Int, columns: Int, from: Int)? {
        let magic: [UInt8] = [0x93, 0x4E, 0x55, 0x4D, 0x50, 0x59, 1, 0]  // "\x93NUMPY", version 1.0
        guard npy.count > 10, npy.prefix(8).elementsEqual(magic) else { return nil }
        let base = npy.startIndex
        let from = 10 + Int(npy[base + 8]) + Int(npy[base + 9]) << 8
        guard npy.count >= from else { return nil }
        let head = String(decoding: npy[(base + 10) ..< (base + from)], as: UTF8.self)
        guard let found = head.firstMatch(of: #/\((\d+), *(\d+), *3\)/#),
              let rows = Int(found.1), let columns = Int(found.2),
              rows > 0, columns > 0, npy.count == from + rows * columns * 3
        else { return nil }
        return (rows, columns, from)
    }

    /// Seconds the phone takes to write the picture as the JPEG the server
    /// keeps of a scan (quality 95) and to read that JPEG back whole: what
    /// the phone would spend besides the merge, were it to make the scan of
    /// its own photographs. nil when the picture is none.
    static func jpegSeconds(of npy: Data) -> (written: Double, read: Double, bytes: Int)? {
        guard let (rows, columns, from) = shape(of: npy) else { return nil }
        let pixels = npy.subdata(in: (npy.startIndex + from) ..< npy.endIndex)
        let colours = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(
                  width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: columns * 3,
                  space: colours, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { return nil }
        let jpeg = NSMutableData()
        var began = ProcessInfo.processInfo.systemUptime
        guard let destination = CGImageDestinationCreateWithData(
            jpeg as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return nil }
        let written = ProcessInfo.processInfo.systemUptime - began

        began = ProcessInfo.processInfo.systemUptime
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let back = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary),
              let context = CGContext(
                  data: nil, width: back.width, height: back.height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: colours, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              )
        else { return nil }
        context.draw(back, in: CGRect(x: 0, y: 0, width: back.width, height: back.height))
        let read = ProcessInfo.processInfo.systemUptime - began
        return (written, read, jpeg.length)
    }
}
