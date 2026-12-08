import CoreVideo
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import Frame

/// The scan of three made by the phone itself of its camera's own
/// photographs (`PhoneScan`; Mateusz 2026-11-19 07:42 UTC: "Tak, składaj na
/// iPhonie"), and sent to the server, which is left as the spare.
final class PhoneScanTests: XCTestCase {
    // MARK: A photograph read as the server reads it

    /// A made-up photograph as the phone's camera writes one: a JPEG in
    /// Display P3, lying on its side with a turn in its EXIF (96 × 64 as
    /// stored, 64 × 96 as held), of squares of 16 pixels, each one colour.
    /// Written by Pillow. `server/tests/test_scan_core.py` takes this very
    /// file and the numbers under it out of here, and holds the server's
    /// reading to them: the two read a photograph alike.
    static let photograph = """
    /9j/4AAQSkZJRgABAQAAAQABAAD/4QAiRXhpZgAATU0AKgAAAAgAAQESAAMAAAABAAYAAAAAAAD/4gIQSUNDX1BST0ZJTEUAAQEA
    AAIAAAAAAAQwAABtbnRyUkdCIFhZWiAH6gABAAEAAAAAAABhY3NwQVBQTAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA9tYAAQAA
    AADTLQAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAApkZXNjAAAA/AAAAERjcHJ0AAAB
    QAAAACR3dHB0AAABZAAAABRyWFlaAAABeAAAABRnWFlaAAABjAAAABRiWFlaAAABoAAAABRyVFJDAAABtAAAACBnVFJDAAABtAAA
    ACBiVFJDAAABtAAAACBjaGFkAAAB1AAAACxtbHVjAAAAAAAAAAEAAAAMZW5VUwAAACgAAAAcAEQAaQBzAHAAbABhAHkAIABQADMA
    IAAoAG0AYQBkAGUAIAB1AHAAKW1sdWMAAAAAAAAAAQAAAAxlblVTAAAACAAAABwAbgBvAG4AZVhZWiAAAAAAAAD21gABAAAAANMt
    WFlaIAAAAAAAAIPfAAA9v////7tYWVogAAAAAAAASr8AALE3AAAKuVhZWiAAAAAAAAAoOAAAEQsAAMi5cGFyYQAAAAAAAwAAAAJm
    ZgAA8qcAAA1ZAAAT0AAACltzZjMyAAAAAAABDEIAAAXe///zJgAAB5MAAP2Q///7of///aIAAAPcAADAbv/bAEMAAgEBAQEBAgEB
    AQICAgICBAMCAgICBQQEAwQGBQYGBgUGBgYHCQgGBwkHBgYICwgJCgoKCgoGCAsMCwoMCQoKCv/bAEMBAgICAgICBQMDBQoHBgcK
    CgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCgoKCv/AABEIAEAAYAMBIgACEQEDEQH/xAAfAAAB
    BQEBAQEBAQAAAAAAAAAAAQIDBAUGBwgJCgv/xAC1EAACAQMDAgQDBQUEBAAAAX0BAgMABBEFEiExQQYTUWEHInEUMoGRoQgjQrHB
    FVLR8CQzYnKCCQoWFxgZGiUmJygpKjQ1Njc4OTpDREVGR0hJSlNUVVZXWFlaY2RlZmdoaWpzdHV2d3h5eoOEhYaHiImKkpOUlZaX
    mJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4eLj5OXm5+jp6vHy8/T19vf4+fr/xAAfAQADAQEBAQEBAQEB
    AAAAAAAAAQIDBAUGBwgJCgv/xAC1EQACAQIEBAMEBwUEBAABAncAAQIDEQQFITEGEkFRB2FxEyIygQgUQpGhscEJIzNS8BVictEK
    FiQ04SXxFxgZGiYnKCkqNTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqCg4SFhoeIiYqSk5SVlpeYmZqio6Sl
    pqeoqaqys7S1tre4ubrCw8TFxsfIycrS09TV1tfY2dri4+Tl5ufo6ery8/T19vf4+fr/2gAMAwEAAhEDEQA/ACiiigD9/KKKKAP4
    U6KKKAP2gooor+Vz+2Dg6KKK/wBSD/Js9Qooor/Ns9w/SyiiivoD+uD8K6KKK+oMzqKKKKD+qDzOiiiv7IP8+z9MKKKK/wAnz6g/
    Puiiiv8AQQ/mM+5KKKK/zLP9mD8d6KKK/tw/y/P1Eooor+hD9wP08ooor+ez4s/nvooor+ez/fQ+wKKKK9w/4nzx+iiiv6QP9ZD9
    QKKKKAP5u6KKK+fPrD+uyiiiv8rz6Q/kPooor/fA/Bz+iSiiiv5PP60P/9k=
    """

    /// What the server reads in the middle of each of its squares, upright
    /// (four across, six down), in sRGB.
    static let read: [[Int]] = [
        [100, 100, 100], [255, 112, 0], [235, 199, 154], [128, 128, 128],
        [180, 180, 180], [17, 62, 26], [117, 78, 56], [255, 255, 255],
        [53, 29, 19], [157, 108, 174], [196, 47, 66], [20, 20, 20],
        [252, 239, 0], [211, 210, 188], [70, 70, 145], [215, 93, 31],
        [17, 30, 95], [255, 0, 0], [158, 169, 28], [30, 122, 185],
        [232, 146, 148], [0, 204, 14], [0, 112, 111], [61, 162, 56],
    ]

    private static func file() throws -> Data {
        try XCTUnwrap(Data(base64Encoded: photograph, options: .ignoreUnknownCharacters))
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("phone-scan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// The squares' middles in a picture read of `photograph` (squares of
    /// `square` pixels there), held against the server's: every one that
    /// is further off than `within` levels, said at once.
    private func assertSquares(_ picture: Data, square: Int, within: Int = 3, line: UInt = #line) throws {
        let shape = try XCTUnwrap(ScanPicture.shape(of: picture), line: line)
        XCTAssertEqual(shape.rows, 6 * square, line: line)
        XCTAssertEqual(shape.columns, 4 * square, line: line)
        XCTAssertEqual(picture.count, shape.from + shape.rows * shape.columns * 3, line: line)
        guard shape.rows == 6 * square, shape.columns == 4 * square else { return }
        var off: [String] = []
        for row in 0 ..< 6 {
            for column in 0 ..< 4 {
                let at = shape.from + ((row * square + square / 2) * shape.columns + column * square + square / 2) * 3
                let seen = (0 ..< 3).map { Int(picture[picture.startIndex + at + $0]) }
                let server = Self.read[row * 4 + column]
                if zip(seen, server).contains(where: { abs($0 - $1) > within }) {
                    off.append("square \(row),\(column): \(seen) here, \(server) on the server")
                }
            }
        }
        XCTAssertTrue(off.isEmpty, off.joined(separator: "; "), line: line)
    }

    /// The first photograph goes into the merge whole, upright as it was
    /// held, and in sRGB as the server turns the camera's Display P3
    /// (read as they stand, P3's numbers are other colours: its 200, 100,
    /// 50 is sRGB's 215, 93, 31).
    func testAPhotographIsReadUprightAndInTheServersColours() throws {
        let file = try Self.file()
        let size = try XCTUnwrap(PhoneScan.size(of: file))
        XCTAssertEqual(size.columns, 64)
        XCTAssertEqual(size.rows, 96)
        // The made-up file is one this phone takes for what it is: a
        // picture in colours of its own, not sRGB's.
        let source = try XCTUnwrap(CGImageSourceCreateWithData(file as CFData, nil))
        let stored = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(stored.width, 96)
        XCTAssertNotEqual(stored.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertNotNil(stored.colorSpace?.copyICCData())

        let into = try folder().appendingPathComponent("first.npy")
        let shape = try PhoneScan.write(file, into: into)
        XCTAssertEqual(shape.rows, 96)
        XCTAssertEqual(shape.columns, 64)
        try assertSquares(try Data(contentsOf: into), square: 16)

        XCTAssertNil(PhoneScan.size(of: Data("no picture".utf8)))
        XCTAssertThrowsError(try PhoneScan.write(Data("no picture".utf8), into: into))
    }

    /// A side photograph is read as small as the server's merge reads its
    /// own: halved, quartered… as its JPEG gives it, neither side under
    /// what the merge matches at.
    func testASidePhotographIsReadAsSmallAsTheServerReadsIt() throws {
        // Pillow's `draft`: 48 MP halves for 2400, a 12 MP one stays whole.
        XCTAssertEqual(PhoneScan.smaller(columns: 8064, rows: 6048, least: PhoneScan.matchSide), 2)
        XCTAssertEqual(PhoneScan.smaller(columns: 6048, rows: 8064, least: PhoneScan.matchSide), 2)
        XCTAssertEqual(PhoneScan.smaller(columns: 4032, rows: 3024, least: PhoneScan.matchSide), 1)
        XCTAssertEqual(PhoneScan.smaller(columns: 9600, rows: 9600, least: 2400), 4)
        XCTAssertEqual(PhoneScan.smaller(columns: 14400, rows: 12000, least: 2400), 4)
        XCTAssertEqual(PhoneScan.smaller(columns: 20000, rows: 19200, least: 2400), 8)
        XCTAssertEqual(PhoneScan.smaller(columns: 100, rows: 100, least: 0), 8)

        let into = try folder().appendingPathComponent("side1.npy")
        let shape = try PhoneScan.write(try Self.file(), into: into, least: 24)
        XCTAssertEqual(shape.rows, 48)
        XCTAssertEqual(shape.columns, 32)
        try assertSquares(try Data(contentsOf: into), square: 8)
        // Not small enough to halve: whole.
        let whole = try PhoneScan.write(try Self.file(), into: into, least: 40)
        XCTAssertEqual(whole.rows, 96)
        XCTAssertEqual(whole.columns, 64)
    }

    // MARK: The server's rules, kept here

    /// Of the photographs from each side, the one nearest 30° off is used,
    /// as the server chooses (`OwnWorks.chosen`); all, where the phone did
    /// not say from where one was taken.
    func testTheSidePhotographsNearestThirtyDegreesAreTheOnesUsed() {
        XCTAssertEqual(PhoneScan.chosen(angles: [-31, 29, -12, 44]), [0, 1])
        XCTAssertEqual(PhoneScan.chosen(angles: [-50, -28, 20, 33]), [1, 3])
        XCTAssertEqual(PhoneScan.chosen(angles: [18, 27]), [1])
        XCTAssertEqual(PhoneScan.chosen(angles: [-30.2, nil]), [0, 1])
        XCTAssertEqual(PhoneScan.chosen(angles: [Double.nan, 30]), [0, 1])
        XCTAssertEqual(PhoneScan.chosen(angles: []), [])
        // The first of two as near (the server keeps the earlier one too).
        XCTAssertEqual(PhoneScan.chosen(angles: [28, 32]), [0])
        // As the server has them: to a tenth of a degree, no further than 90.
        XCTAssertEqual(PhoneScan.sent(29.96), 30)
        XCTAssertEqual(PhoneScan.sent(-123), -90)
        XCTAssertNil(PhoneScan.sent(.infinity))
    }

    /// Corners the merge can go by, as the server's `cut.valid` has them.
    func testFourCornersOfAWorkAreThoseTheServerWouldTake() {
        let work = [[0.2, 0.25], [0.8, 0.24], [0.81, 0.7], [0.19, 0.71]]
        XCTAssertEqual(PhoneScan.valid(work), work)
        // Kept within the photograph, to five places.
        XCTAssertEqual(
            PhoneScan.valid([[-0.01, 0.1], [0.9, 0.1], [0.9, 1.2], [0, 0.999_996]]),
            [[0, 0.1], [0.9, 0.1], [0.9, 1], [0, 1]]
        )
        XCTAssertEqual(PhoneScan.valid([[0.123_456_7, 0.1], [0.9, 0.1], [0.9, 0.9], [0.1, 0.9]])?[0][0], 0.12346)
        XCTAssertNil(PhoneScan.valid(nil))
        XCTAssertNil(PhoneScan.valid([[0.2, 0.2], [0.8, 0.2], [0.8, 0.8]]))
        XCTAssertNil(PhoneScan.valid([[0.2, 0.2], [0.8, 0.2], [0.8], [0.2, 0.8]]))
        XCTAssertNil(PhoneScan.valid([[0.2, .nan], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]))
        // Too little of the photograph (a tenth of it).
        XCTAssertNil(PhoneScan.valid([[0.3, 0.3], [0.6, 0.3], [0.6, 0.63], [0.3, 0.63]]))
        // A corner far from square, and corners that cross.
        XCTAssertNil(PhoneScan.valid([[0.1, 0.1], [0.9, 0.1], [0.6, 0.9], [0.1, 0.9]]))
        XCTAssertNil(PhoneScan.valid([[0.1, 0.1], [0.9, 0.9], [0.9, 0.1], [0.1, 0.9]]))
    }

    /// The scan is made again within his corners only when one of them
    /// lies beyond what the first merge cleaned: 1.5% of the work's size
    /// around the corners it had (the server's `_again`).
    func testCornersBeyondWhatWasCleanedMakeTheScanAgain() {
        let had = [[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]
        XCTAssertFalse(PhoneScan.beyond(had, cleaned: had))
        XCTAssertFalse(PhoneScan.beyond([[0.3, 0.3], [0.7, 0.3], [0.7, 0.7], [0.3, 0.7]], cleaned: had))
        // Cleaned to 0.191…0.809 each way.
        XCTAssertFalse(PhoneScan.beyond([[0.195, 0.195], [0.805, 0.195], [0.805, 0.805], [0.195, 0.805]], cleaned: had))
        XCTAssertTrue(PhoneScan.beyond([[0.18, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]], cleaned: had))
        XCTAssertTrue(PhoneScan.beyond([[0.2, 0.2], [0.8, 0.2], [0.8, 0.83], [0.2, 0.8]], cleaned: had))
        // Corners the other way round are the same work.
        XCTAssertFalse(PhoneScan.beyond(had, cleaned: had.reversed()))
        XCTAssertFalse(PhoneScan.beyond([], cleaned: had))
    }

    /// The merge of 48 MP holds some 1.4 GB at its most, and hardly less
    /// of a smaller photograph: with less to spare the scan is not merged.
    func testThePhoneMakesTheScanOnlyWithTheMemoryToSpare() {
        let pixels = 8064 * 6048
        XCTAssertFalse(PhoneScan.roomy(pixels: pixels, available: 1 << 30))
        XCTAssertTrue(PhoneScan.roomy(pixels: pixels, available: 2 << 30))
        XCTAssertFalse(PhoneScan.roomy(pixels: 4032 * 3024, available: 1 << 30))
        XCTAssertGreaterThan(PhoneScan.wanted(pixels: pixels), 1400 << 20)
        // The system does not say: tried.
        XCTAssertTrue(PhoneScan.roomy(pixels: pixels, available: 0))
    }

    // MARK: The scan as the server keeps it

    private static func picture(rows: Int, columns: Int, _ value: (Int, Int, Int) -> UInt8) -> Data {
        var picture = ScanPicture.head(rows: rows, columns: columns)
        for row in 0 ..< rows {
            for column in 0 ..< columns {
                for colour in 0 ..< 3 { picture.append(value(row, column, colour)) }
            }
        }
        return picture
    }

    /// The scan goes to the server as a JPEG of its own size, upright,
    /// with no colour profile of its own: the server keeps such a file as
    /// it came (any other it would draw anew, a JPEG of a JPEG).
    func testTheScanIsWrittenAsAPlainJpegOfItsSize() throws {
        let rows = 120, columns = 90
        let picture = Self.picture(rows: rows, columns: columns) { row, column, colour in
            UInt8(min(255, 40 + row + column / 2 + colour * 20))
        }
        let jpeg = try XCTUnwrap(PhoneScan.jpeg(of: picture))
        let size = try XCTUnwrap(PhoneScan.size(of: jpeg))
        XCTAssertEqual(size.columns, columns)
        XCTAssertEqual(size.rows, rows)
        XCTAssertNil(jpeg.range(of: Data("ICC_PROFILE".utf8)))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        XCTAssertTrue([nil, 1].contains(properties?[kCGImagePropertyOrientation] as? Int))
        // The same picture, to what a JPEG of that quality loses.
        let into = try folder().appendingPathComponent("again.npy")
        try PhoneScan.write(jpeg, into: into)
        let again = try Data(contentsOf: into)
        XCTAssertEqual(again.count, picture.count)
        let worst = zip(again.dropFirst(again.count - rows * columns * 3), picture.dropFirst(picture.count - rows * columns * 3))
            .map { abs(Int($0) - Int($1)) }.max() ?? 255
        XCTAssertLessThanOrEqual(worst, 6)

        XCTAssertNil(PhoneScan.jpeg(of: Data("no picture".utf8)))
    }

    /// A JPEG's colour profile is left out and nothing else of it touched.
    func testAJpegIsMadePlainByLeavingItsColourProfileOut() throws {
        let file = try Self.file()
        let plain = PhoneScan.plain(file)
        // The made-up profile is 512 bytes, in one part of the file.
        XCTAssertEqual(plain.count, file.count - (2 + 2 + 14 + 512))
        XCTAssertNil(plain.range(of: Data("ICC_PROFILE".utf8)))
        XCTAssertEqual(PhoneScan.plain(plain), plain)
        let size = try XCTUnwrap(PhoneScan.size(of: plain))
        XCTAssertEqual(size.columns, 64)
        XCTAssertEqual(size.rows, 96)
        // Its numbers are then read as they stand, as sRGB's: P3's 200,
        // 100, 50 (the server's 215, 93, 31) in the fourth square down.
        let into = try folder().appendingPathComponent("plain.npy")
        try PhoneScan.write(plain, into: into)
        let read = try Data(contentsOf: into)
        let shape = try XCTUnwrap(ScanPicture.shape(of: read))
        let at = read.startIndex + shape.from + ((3 * 16 + 8) * shape.columns + 3 * 16 + 8) * 3
        XCTAssertEqual(Int(read[at]), 200, accuracy: 3)
        XCTAssertEqual(Int(read[at + 1]), 100, accuracy: 3)
        XCTAssertEqual(Int(read[at + 2]), 50, accuracy: 3)
        // What is no JPEG stays as it is.
        XCTAssertEqual(PhoneScan.plain(Data("no picture".utf8)), Data("no picture".utf8))
        XCTAssertEqual(PhoneScan.plain(Data()), Data())
    }

    // MARK: A colour chart beside the work

    /// A colour chart as the server read one (`Chart.to_json` there: its
    /// white and the grey after it at the photograph's top, so the curves
    /// begin at the third grey), what the server gives the phone of it
    /// (`colorchecker.tables`, deflated here), a made-up picture (32 × 24,
    /// RGB) and that picture in the chart's colours as the core puts it.
    /// `server/tests/test_scan_core.py` takes all four out of here and
    /// holds them to the server's own `colorchecker.apply`.
    static let chart = #"{"corners": [[0.70486, 0.37658], [0.90135, 0.36673], [0.9048, 0.55234], [0.70901, 0.55747]], "darkest": 5, "greys": [[1.0, 0.921582, 0.55834, 0.309469, 0.144128, 0.05448], [0.991102, 0.964686, 0.590619, 0.323143, 0.14996, 0.056128], [0.991102, 1.0, 0.838799, 0.456411, 0.215861, 0.082283]], "left": 0.0008, "lightest": 2, "look": 2, "matrix": [[1.129914, -0.061719, -0.068195], [-0.044678, 1.085177, -0.040499], [-0.057307, -0.064547, 1.121854]], "off": 0.1179}"#
    static let chartTables = """
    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
    zLfUMAzTAP4F
    """
    static let chartPicture = """
    ////////////////////////////////////////////////////////////////////////////////////////////////////
    ////////////////////////////MS3/Mrz/iaT/jfD/DSv/k5v/KAf/8dz/z4P/ZLX/jkT/mjn/uoH/8mH/ik//xSH/FKj/prr/
    NVj/1b3/L7b/XtX/0YX/a3f/roL/eqz/Os3/Mtr/urj/vPX/WXH/H6r/8PDw8fHx8vLy8/Pz9PT09fX19vb29/f3+Pj4+fn5+vr6
    +/v7/Pz8/f39/v7+////gRzdQE7FlH/eHs5kJl2th9W6fduK5KhPoEHjuuXolJ31te9U2bd3reRlT4xViAwTAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAUTS/LFSPJnplUrMKQcpLTjzZsKD/ZmUrjhJnyEhk7gG43Kv+f6z+wY8jcjtPc9vhYKKgyAC1R5i9LvqUg6ocudWP
    HvZ9i1lrPqKaj4Z9vIN+7Z8oBuA0bSqAkdeeGmxgpkZ96qQdQVLC3yOQSc3G7fMkL3zt4az+kFMgr5bjqpYtzorH52DcMieGW5FN
    3B2eOuTEz/qyjl7+a5lVOxCq2jfxXaYbVxVYQMmZnob1eqpFY9QFf27vpbHVTwqPpiVxVS5cPxpZH+tpknNDA0EcqBcLADILsZbN
    sAeyn60g9JSO5xtRKNEGdJn8fsqJTJ11tU90/S09qLNSPQAn3/VarSa0mv/xUxcf34IU+uitX5SXgFxxdoaC5okcjRYzmKMw19hM
    SmxfyVKzy02Uniu/uJxoZY49tugLfRwKk/Q4uvitY3EEFADEl+/f8CIrWM/9pJreSeZqmYM22YKAxP9yTYr75R0CP4AObPAv0QmG
    qV23fgBun9ePFSsY3FZxTnvEw/nRptUyJB2iL5RHLFYJxxsXYKMJkgVh3Hw/wjSd97bk78mizkq162trU0G8cNxwzyFsXKoQ4omK
    9AGPk39IkvpxvuHWTVqasDpAoloD+c8Ps6DbXKBC2c9Q+oya050UuSmg6XKQ4nat1wJ+tsP9m5J5JV2DtrCtcps/ir7R7mmZfdVA
    2UKuP3vywl6fhXX8xgeYiSnh9EdInUBIAtuLiQc05ep8h64pMTmtb+oWsBlPLbHq/kM2KK/kUoee3OQJxfaL18eksfnSbQ8ZRRke
    LZ1/7JcrL+g262CKjWmDj3jvdkpWGZzxDmWrl3IrkfspM+zzkwIVKPb9pmS/QQEutTVSe5jy2iii8sWKKgWrbEZrGWtV2q5AJDP2
    gCU3CXNkeegffWaL+DefIXj3eDkuc5DUqYIidgF37xbeETxeZcHTuqKlPtAhOe7dLUEcbLpd3prvABiRwrdGDu8iJwWgnzgNVOd9
    5ZSw+CzfYxmkHBPrvVmChrvRVDDr1IFzp17Wc0wQVPOr+SqQsA91bZ7S1Yjy/sntuWpFuoVlDeasczWxu5ShjXleORlyID1wucaI
    i5g649jSbAuW88STDJgeHAHWf8+w6Gw0iyNBim5aqAbHBN0QV7q3op5elANeqPePkwaUrm5eZmKBXRtPm0PoHgWz4+Lw/AVPzbm8
    k894fkMVsCrCqEDWh4hXo6t3heYIFZTY0zTVdgdN23FBsdzlRfWeCSf2eOryi/1XL8zhVulehBMpt0+NITaoYkC8vetaxyeDDSS6
    EsiwVbt7zKoChIamK7eHe1PUUVBJxKEg/VryOC4bmD+pRcyMcksanqxFiFlrFTmHbTZqEeCil9bSj/Yvc0y4GIlfUFAgNBdpGI8D
    ssSIUb/k7GwPRg5BB3wteWDcZWmgQNyv5+fGrOV8ASua9ekxKm6Vylgkl75nadYhdypBmRB1QaZ/i3E1Kq6PBBYBEwPKKBHpWgRn
    0G8lvMniJTER7q8bgP5ALy613vLMihwaWbSnzYsV0wrN6QRUU+WCgD03+pJvTFYAj4c2ojbRZPVlIPLc0LWWMFYyTcNncnL18vAX
    d3YTt82oAPTZShX5jFq8xsP/4D2ODDUZpud6DCCFHNBNsx52nrLsBI/7/Izh0yK5ofWChP7Sb9XwIjVsDE5RQKQ5HQc8N1FdNClN
    IHwkoi3gaR/Q8S3imy8TD01iN0p39RCSEg4us6cYgDHDkF0HGysxa7E2+B9b09oRJT6jRWSN/+HmFFlt4wjbuzVZLZDdX77lyu80
    4Fz423BglZCgmP+4OuPXWfjuh/y0mkccs3Y8TKr+VKLV+5EAELdM8ZdI1ZuE+tV/I7VxV52GvjVPXa+FFsREylX6twM/DXFqnIqL
    t8OW/AlJ3uvKML5V9pAah06/8t95J/tMa/w8bzlm0+NeX7Frgnnnm6HZfVBtg/0YcaqYe+WupP8Bl/H6p+4qo9NJzV5/GGEXKtmo
    as4Lbq97wXEzmMAj7WpySrCuiY/pPOZPsFfDYjCjdphMuNLBWMMYQgHvMvoFsyN+jQrNsreiZ75yL5Xev/buBo2A26vrCDq6zpMp
    dDswAyLoExI0W5RBavuSMYG/pmKti5MKC0uljGxK02vkKxiZiinqxYT29pUFzG9GCAr937fMNVSB9aI+ZxwLDl3q6Fm93s32osxV
    lXz5RYIkadXGseZHMpaNBfZsPUwi6DDCFsX43dMPnOqeJCuLpt93aLIY8zfAwgh/spXWJprHzbdQ56NQhwVYzhH8wRKH0ZXkbAqt
    0TJa0dUvRoJCc7gexgUQu2jEfW9lf7XDsGNpm07K+Ij/4AoyG7OU2yO8Dd84TmKk3StQ7VSs9M9yQDToeCU1o+hBEiTP5r3wsJOQ
    X3B0L89Xg5UAYLZM8ATLPsiFSI9pJcTGH9weohA+57yQPaZ2+uKrOSiXoGNiIn7NdJkgq/jV/iU7xRi3MZOvDAk2yqrJCaMKRqbc
    LqB0LNbhQ23UrVlcLpVyxX4xU7HGwewIuU/nid/zFyyB5pPCk9dnJ+4JgC5/Rk5rAFNcy4ca
    """
    static let chartPut = """
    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
    """

    /// What a fixture above holds (base64; `deflated`: packed by zlib
    /// with no head, as `NSData` unpacks it).
    private static func held(_ text: String, deflated: Bool = false) throws -> Data {
        let data = try XCTUnwrap(Data(base64Encoded: text, options: .ignoreUnknownCharacters))
        guard deflated else { return data }
        return try (data as NSData).decompressed(using: .zlib) as Data
    }

    /// The phone puts its own photographs in the colours of the chart the
    /// server read (Mateusz 2026-11-19 08:09 UTC: "Czy iPhone będzie także
    /// obsługiwać kartę koloru"), value for value as the core does it on
    /// any processor, which is the server's `colorchecker.apply` (but for
    /// a level in one value of a million, where the server's OpenCV adds
    /// up in one step).
    func testAChartsColoursArePutAsTheServerPutsThem() throws {
        let tables = try Self.held(Self.chartTables, deflated: true)
        XCTAssertEqual(tables.count, 69704)
        XCTAssertEqual(String(decoding: tables.prefix(8), as: UTF8.self), "FRAMECH1")
        let pixels = try Self.held(Self.chartPicture), put = try Self.held(Self.chartPut)
        XCTAssertEqual(pixels.count, 24 * 32 * 3)
        XCTAssertEqual(put.count, pixels.count)
        XCTAssertNotEqual(put, pixels)

        let folder = try folder()
        let picture = folder.appendingPathComponent("picture.npy"), by = folder.appendingPathComponent("chart.tables")
        let head = ScanPicture.head(rows: 24, columns: 32)
        try (head + pixels).write(to: picture)
        try tables.write(to: by)
        try ScanCore.chart(picture, by: by)
        let made = try Data(contentsOf: picture)
        let shape = try XCTUnwrap(ScanPicture.shape(of: made))
        XCTAssertEqual(shape.rows, 24)
        XCTAssertEqual(shape.columns, 32)
        let got = [UInt8](made.suffix(from: made.startIndex + shape.from)), want = [UInt8](put)
        XCTAssertEqual(got.count, want.count)
        let off = zip(got, want).enumerated().filter { $0.element.0 != $0.element.1 }
        let first = off.first.map { "\($0.offset): \($0.element.0) for \($0.element.1)" } ?? "none"
        XCTAssertTrue(off.isEmpty, "\(off.count) values differ, the first at \(first)")

        // Tables this core does not know (another server's, a file cut
        // short) put nothing: the picture stays, and the server makes the scan.
        try (head + pixels).write(to: picture)
        try tables.prefix(4000).write(to: by)
        XCTAssertThrowsError(try ScanCore.chart(picture, by: by))
        var other = tables
        other[other.startIndex + 7] = UInt8(ascii: "9")
        try other.write(to: by)
        XCTAssertThrowsError(try ScanCore.chart(picture, by: by))
        XCTAssertEqual(try Data(contentsOf: picture), head + pixels)
        // And what is no picture is not taken for one.
        try tables.write(to: by)
        XCTAssertThrowsError(try ScanCore.chart(folder.appendingPathComponent("none.npy"), by: by))
    }

    /// A scan with a chart beside the work: each of its photographs is put
    /// in the chart's colours as it is read, and the server is told so (it
    /// takes no scan of such a photograph that was not).
    func testAScanWithAChartIsReadInTheChartsColours() throws {
        let tables = try Self.held(Self.chartTables, deflated: true)
        let wall = try XCTUnwrap(PhoneScan.jpeg(of: Self.picture(rows: 320, columns: 240) { _, _, colour in
            UInt8(120 + colour * 30)
        }))
        let plain = try PhoneScan.read(first: wall, sides: [wall], into: folder().appendingPathComponent("plain"))
        let trued = try PhoneScan.read(
            first: wall, sides: [wall], into: folder().appendingPathComponent("trued"), chart: tables
        )
        XCTAssertFalse(plain.trued)
        XCTAssertTrue(trued.trued)
        for (taken, put) in zip([plain.first] + plain.sides, [trued.first] + trued.sides) {
            let before = try Data(contentsOf: taken), after = try Data(contentsOf: put)
            XCTAssertEqual(before.count, after.count)
            XCTAssertNotEqual(before, after)
            let shape = try XCTUnwrap(ScanPicture.shape(of: after))
            XCTAssertEqual(shape.rows, 320)
            XCTAssertEqual(shape.columns, 240)
        }
        // Tables that are none: the phone makes no scan of it.
        XCTAssertThrowsError(try PhoneScan.read(
            first: wall, sides: [wall], into: folder().appendingPathComponent("none"), chart: Data("nothing".utf8)
        ))

        let corners = [[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]
        let made = try PhoneScan.make(trued, corners: corners)
        XCTAssertTrue(made.trued)
        let told = try XCTUnwrap(JSONSerialization.jsonObject(
            with: PhoneScan.told(made, trace: [:], heat: (.nominal, .nominal))
        ) as? [String: Any])
        XCTAssertEqual(told["trued"] as? Bool, true)
        let bare = try XCTUnwrap(JSONSerialization.jsonObject(
            with: PhoneScan.told(PhoneScan.make(plain, corners: corners), trace: [:], heat: (.nominal, .nominal))
        ) as? [String: Any])
        XCTAssertNil(bare["trued"])
    }

    /// The demo's photographs have no chart: no tables of one.
    @MainActor
    func testTheDemoGivesNoTablesOfAChart() async throws {
        let demo = DemoBackend()
        do {
            _ = try await demo.ownChartTables(token: "0123456789abcdef01234567")
            XCTFail("tables of no chart")
        } catch {
            XCTAssertTrue(OwnPhoneScan.refused(error))
        }
    }

    // MARK: The lens's bend

    /// A made-up picture (36 × 48, RGB) and that picture as a lens without
    /// its bend would have drawn it: by the one measured term
    /// (`lensNumber`) and by a camera's own table (`lensTable` about
    /// `lensCentre`), as the server's `lens.straight` makes them
    /// (`tests/test_scan_core.py` holds these to it).
    static let lensNumber = -0.023
    static let lensTable: [Double] = [0.0, -0.000248, -0.000987, -0.002209, -0.003897, -0.006028, -0.008572, -0.011493, -0.014749, -0.01829, -0.022061, -0.026]
    static let lensCentre: [Double] = [0.512, 0.488]
    static let lensPicture = """
    ob5FocRFm8BQs65ir6F6uImKzoOjzXLN12DZvVLZrGjFm320goudZqCRUqaGMaV8K5N+IYhvLoBzJmiIJWiBIFaQEUZ9HUp1IzFk
    GjxWJTFkKzlTUDNQXTFsdDtrfjx1lz9+jk+ColCPnUmKmsw8pcw9nsBAqa5OqZ50u4iCyHyt0mS30ljGzlvTql7NpGm5dYuvcZuO
    TpxvP5p9NJ18KpOAH3t8KnaGH2SUK1GPKkF6GkF5FEVnGTJlMTdWLDhYOzVWWDhdazpygkBxf096m0KIm0eJk015r79Uor9Gn7JG
    nrVopp18x4qWy3uj12HIwGHUtmTUqGbBo3mziI+naqOQSqV6O69wKpRtMIyDIIWLIH6HKlyMIk95IFSAI0V0GzNyID9nL0BeQzla
    UUFdYT1iajRrdURqijt5kj5yolN1nE17o7BZq8Jiq71SoJ5osaRxvIWXxHKoz2nBwFjMuGLCuHTIlHa0i4+rgZiFY5+CXJ2FUqGA
    PpuCMnp+O2V6O2J/N113K0R6KjVzPjRrOTNZRCtTTjdGUTBMYDpTbDFieDdfiUlllUtvjD5vlD5zqqZvpbJpqpZ+opJx6+vr6+vr
    6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr6+vr
    6+vrkD1UiT5blExjlEpptY+UrpV9oIuLrYiJroucs3KhpV6VtFubslyltmKnpGequX+dpJuktaGgo6+hnK6LgKeGbqaKVo6GVHiC
    PlN/TkxpUzVsYDdiZDpcdTc8eDBCgzg1jjAykC8tgjlJjDpIijI9e0VAhTtKf0NFtnypp4WlqHykqnqdqnmjFBQUn2CQoFmUml6J
    p16MsW+VsouduqSZzq+Zt8GSuLKRpaaVk5OLgYiLYWiMWEtxVE5vUy9hdjBLfj4/hTc1pzQurz02ry4kkyotjz8iljgqhS42fT0+
    bz4/ezpAt2rAqHu4pXqtqHixoHKkFBQUp0+DkFSCoWB/omdyqnaOs5eE16uh2L6m4Laey8Swy72XpaGil4ePfl+FaVSBYEtcZjdZ
    fydKiyk1rTg9wDAftC0lxDsarDsYqDYahkMrfzUqezciekMWfEIjrFrEs2y9vmG4qmmsn2SjFBQUkk2Ql02Ej1Fpm213pHB+rZd7
    y6OS2q2U58mk57GyyqqXvYyYkXWWj1uMfkJwejhffSxPoCU+si0t0Dkq0UEbxz4QxjcauS4Tr0AOkDkVeTYfZD4RXjUcbTMdvWC2
    wl+/v2bJtFG7pGmcFBQUlWd9jWd6fWNii3Ven4R0ppKCwJ+I4LCU5rap26Cm2pyktYyYp3+Sj2dugUByjUdikixEoS1DujI73S4t
    6UIk5jITyjMJsUIbo0QRg0AfbUAaXkYMaD8aYFAQsl6stUqrtlqnsFatrVefFBQUjGh4fn9ng4JVeItrgINfkZpupo96rpqWv6CV
    vYSQv4mNtHJ8uWeBrV5kl0xnoTtXsS9AuyswyDsnzz8h1Eop3k4RyEkftVERnFIXjFgibVQYWVgjVGceYWgbxFOmw1OXwVSNvmqd
    n2GTFBQUfX19h5RldI5edZ1ggJdbhZNwfI9ukHh/nXGLomqKrmF8sl1ssFBnoVBgqkZZvEhRtDc3wDI/1Doy10Yh0kIuvj4gv10Y
    o1EmiVYocmUnZnYmY3osRnwvSXUttV+AwGB2tWaItWBurm91FBQUiIhpg5NebJlgbZ9kYZ9jXZlicYd3ZmZ+b2RyeFx7llNvl0tv
    rThftk5Ur0VKyUI9xks11Uo0zUY0xUEizFMmrVAwrFgiiWo2gmk1d4MsWYQ1XJAzRoBESYg9wlhtwFtmv1tovHVknIZvFBQUi6dh
    ebNoYrVhZqJsSZxqSI50TGpnQ2BlVD1vUTJvcC9RejxcpTxZtTI/wE44xDw33EZDyj04wEoywlI3s1c8o2QtiV45jXg7aHZIYIY/
    XJo+VpVUQaVPVphQy2pHw2xOt2M9sX9DtYhaFBQUjaZndblfbMJuWLxeVJlfNYdxKHdvL1BgOz1hSihbXCZUgyJKni5Qqzc/xT5F
    31ky3Eo22VE/zVM8tFc4nFs4kHc9fIA4gYtRb4dHXpZgXo9eUpdTXKNjVqJq0HEz03U003gtwnlGqYFJFBQUl6dWdMRWdr5kXrBj
    SJljM49XNGtmI1pfNDFPNypGZDBMfy5QlT9GtVE631o+51U86Woz4Vs1w14otHIlm2s5loE8h48+epBFa4ladJ5UYaJzaZtzVaJp
    X5552nQ24Xoz0HAuwXs0r4wxFBQUkJ1DhbZPbrhTVrBRQp9PSJFRL3lSOlViMk1TSjJIZThNfEVEqj9RvFE74lxG2Wg23Ho41YU1
    unghqpEtn5EwnJo3kZM5eYxOjZFee5Fdb5Bva4+IgZB4dnuK03Qi3YYzzXs30IguxZA0FBQUnpQ0ip9Jd55SW6NNYpNUSoBMQnBW
    S2RgUmhhW2debmVmkWZMslZZzG1Gx25A3W8/0X0y3Iw60Jcrv6UfspkfnqE3jpI8lpVKnY5ij4RxlntzimOTg2yFjF6F4oIx6YMr
    534p1nwzvYY2FBQUp4QwiItAeoU+c5M5X5NBXYZHYotYdIBXcYhpdINnioRylHhrtIdgvXxhwX9Y3JFK2Y0206QzzKAbwbMfq6wm
    prQipKw5o4xEoYBQn197qGZ6rFaTnFOJq1KP8YYv7Jkx7ZIv1Ikqy40lFBQUoIUkh3EghnYlbYAtd3o3foxHfIRjio1ni5l0qaNv
    qKdvuZh6uZ5oxpNnzY1Z1I1Vzqw+yrYuwb8isMQctcESubQUtK00vZo5r3VYwl5ztkaCsCiLxSijtS6c6Iw16Z834o815JI7x4U+
    FBQUo3chkWIliGole2k6im06f4RTmodpnKZuq7t6sbJ8vrF+t7SIxKZwsKN1uJdisJhVwLA+xMUrutQfv9YjudAcwcMmvbAsuYY+
    y2VWz0Jm1id+xxGZ2Q6c2wyP9qdA9ZxF56xM3I81w4cvFBQUqGUei1giglEpb1Iqh1c6mHdIoZBfsZ14vbWPzruO0MmC0smFuqd9
    sp58o65ssp1LpalDs8M9uMUetc8dvN0iu9EczaAqw30632td1T9s4B5z3RGA2wWX5QiZ/6xK7ahM96NY5KtO1I1FFBQUm1Akf0Ue
    fTgbdjQviEU/lGZTtohyvKV33LOE2s2UzL6Yw8aCvriBs6d0oalimZ9Fk7A5kbY7o9c2n84sq9EqubcqxaIy1X0542NX3S1s4Bhw
    +QCC6giD8QB+/8Ra+7tc+bFj16FZxZdeFBQUnFE8fzQvdDU2bTM0fEc6mVZkrXZ+yJWU7Kaf6cGT0bqS1rh/raZ5qJ5zkYpihZdB
    kKFHh7g4n7U4ocMtp786rrowups50X034FZF3jlg7hBk8ABZ9gBu8wBs/9B6/8N8975q3aZjzIlhFBQUmEU/fS83ahIqZyA4fyZL
    mFFpwl544I2N7aKh7LGu4aeiyrWSpJZzkYpjkJJFgohRcZczfJxIjq4+lK46rq1LsaxNyJVEy3871lFG6DY86BVU6AJT+gBD/wBX
    6N6Q7tWJ6cZ70a6EwZVpFBQUfERFazg7ah5HXBdIgSxYj0NxrGZ60HyY7JSk3Z6i1JygxaaKoZ15goRbg3xLeIE3a304c5NOgJVO
    mrBLoqlasKBUvY1VyXNO2lBI3kA/8h5E9gsy+As37QA+7+Ka5OOI48qRy8CSr6JwFBQUe0tZbDxBUR09TxtQahtljENwq2SExWub
    6Zqr6qWq052rtaCbloZ+gX1pbndOWodTZpBKcJBYb5NNfZVXo5ZdoJdfwHxiyGVJ1ExP4C5C7Sg84Rgy9AIt5hgt7OKg4+Se0cig
    1MKFqqyDFBQUalFXYUdOTRxQSiZaVSJWfD14olOCy4KW146l4KCiyaSfp6afipaJfIZsY4BiZYdaZJRmZYhZeqNskaJynI1/pJZz
    s4BywlpowVRa3i5N5CI65xYs6wU46A022c+l1+Wh2d6Yt76YraaEFBQUcnRjV1dSPztNQD5YWzlTbFhnjm99q4ySvJ+ivqyrxa2t
    n6SdgZ+Ka5uEX5SAZ5Rua5RucZ9/eaWJiamPlqKMroOBr3N8vm9xy0xs0C1XySVMzxpM2gpP2g5U1tmRxs+ZwNOWuMd+kLaDFBQU
    Y39aPGZLL2hUPVlGUmZmZHJcfnV4noyRvJ2Zwbaat6uWobCphMGVdbKVYLCZXrSPb7Wcc6idlbuhpKybpp6UsomWvYKGyWeGvVl3
    uTpqux1qyB9nyR5nxg1iusGTxsh+r86Po7V/mLR/FBQUWYxnPntOMHtVLHZQSYtLT4tZeIt1fax6orB9n7SbnsSUmrqwdsCgddGq
    a9a2c9a8fMa4jryvnsKvo7acu6OSuZOVuYSVtWOHwUuOwDGFtyyGtxJ+uBOIwxSHrcx+u8iGrsx+mcRugbpwFBQUT55mL6tXNZBJ
    MZlIQKhRUqJVX6BUdrBgirmBhMKPh8iViNGpdt3CatTCetzFb9vQedPFls/QosSvsci7s6ipyKWoy3qctHGnu1iZpjaboCuwpSal
    nyCyoRKip8aAqb+DmrB7kbZxgbVxFBQUR7ZYOKdIMbY/H60+H7pINq1URatOZ7hmZbRxgs17ecaRgdeeeN7CY/DLb+zfdPPkftrg
    kOPOnNa7qs6tyKerz56szHqnxHantU27tUe2pyK4qSXHmRi/nBu5oLx+q8F9lbt5mqxkh8BiFBQUVLZLL7BTMrpFL7pQHK9OOLZE
    N7ROQb9RZbxyZriCX8+XY9Ksa9Gza9nEZ+LZaeXbedbfitHLr83Rvb+2sa24yaKvuoGztG+4t0rDqULOoyjFlhTXigvZkBXXo8Fv
    o7JwpblnkbprcrtsFBQUSLJAPrI9N8A2McJDKrhBMrxHKqpLPrRcQrtuSax6U7t+TL6bQ9a4SNm0Y9m7adbMacrXiNHBnMK1qLC3
    v5vAxZW/sYWvuWu6t0W8qkXBqS7YlxvXpB7WlBrYprpvmrN4lbV/m755jLZhFBQUUrdFT6grLKwyH6MvIKwxKZw6OZtKP55UQaFu
    OqGARa9/QrOLQLabTKumR7+zXr++a7Gqea2qhLOtk5ywnZ2rq320uHm1tly+tUXUpTrNmSraohLXmgnQoBfhob50sbN6n69/o8Bm
    e6pdFBQUX6lGU6U4OJAaPZAhNIg1KZQtNYxWKJxnKJ9tKJZ+KYqAO5d9KZuCOJ+PPZ6TPJeIWJOXY5qSgpmjj5CelI6zm3GqonTE
    pl/BpDjAoifDqxXFsxDXrw3IsBTepcaEscCGta15o6xokKhfFBQUZYkwZZQeRHwoPn4QOX0yKnIuMndZOYpsNZFqJIeIHnuGGnt8
    KoR7LYBgKX5sMnpqQn+EWm94dYiKhn+lkXOgnXuuslq7slS4qj67uja2shG5rQ/EtRW9rAjIxMFxwcN4urN5obZyo55bFBQUdIUx
    WnUiToAaRHYeOHQuMngzKW9MOYB0KH6DNYSIH3J/HXJxEmBhI2dSGlFYJ19jP2drQWd+Um2Ra3CSem6rmnWmrWSwn163u0C8rD6w
    sC7AtROxvg/ExRGxurVxxrJoyL1hvLZmm5tSFBQUbI0nZXknTWYnSG8ZQGQtL3A8RXdlRox1PH2KMH2OIYOKIGuAIGheG1hfDVBQ
    H09JKVBkQFt5V1+CdGiOjHy1n26+pl6/tVOuuV23s0utpT6qtimiwTeptTWu16hUxKljvbRcu51SrJ5AFBQUcok2aHMhVnkmPmwl
    P3U1PnRfPYVpVo5/S5SLP5KeQHeVNIF3EmN3E19lDUhSCU5kMFhpPV2CVm6QcH6piIOrkYO7oX6prnenpW+oqV6cnkuXq0mSpk+X
    tDyV2LFB5KtR1ZxEx61Rt45IFBQUgJE1WnY9VH84SoBCM3dQT5NnUZV6Z6CKWpyjV6SkVpiYM3yXHm1+C258BGV0FEtlMWd+OmCQ
    VnuefHqmnH23o4jDtIOsp4KxrnKel2+Nn2iApXN+lV97mWt84a5C6p4w464ywacxs5Ezmoc3eJVIUIxIQIdQN4djQ4dlTqVuWqGO
    dK2ghbOtb6qdbq6gQo+nKXmaG4GKC154D257G26FTnihWYOpdoarm4y8tpC9qJ2mo56VppKZmoFykn9vkIthiIhjkpJU7qcg5pop
    65Ii0Zc0rKQ/lYo6b5BOSotPPJdhQYl4SZ6IX6uWbq+hisarh8Kwhbuod7elVrSoPJKbF3uaGXSmDG+fLXWiUnSncIPCgofHoJa9
    saSxrp6urZqMpap9j6h4jp1ad6pTgaNPg6FF9KAL85wT5J4P06AXsZM4l5hFd50+UIxZMZttLp57SqiIUMCZgM2fl8yxn8+0nc+6
    h8TFb8CzPKq0Lom6EZCuIIOvKISvU4a8eY/BnZXPpJvSwKvBtLOorrCVlLJ3kbpXesI/f8I/erc3aMY7/4sN/YgE9KAE2JgTuJgs
    lJo2d49aXJ1eRpt/MqeMRbyOVcuvjdG4nd29rNe6tenHouDPbb/FSLq5M5m+G4fII5DANXzDQZLXcpHQkKLVqZzVxrm0sruuu7WZ
    m8hricledsxHa9YpctcoaMsb/ZgL+p0A+5kF7YwMypIonJ0zdppWUJRkN6V1LLWLTrqiWcyjhM68sN26t+25q9rBqNPHbtDGTLvC
    IJm8HJS5HJbNJIa+UZfLfJHYoKbluqXHvqrAycatssSBmcZkgN5WaeFCZd4tbdcXaeAQ+YkH9pQA7pAU1okXvJUrnI44eptQRqFl
    Q6CANKqSOq+UZtGik+G7qOXDsOa7uem7quPAedK8Rq7OIp/BFovHFo25NZPNQoXagaLioJTSwa/YwLTMyLavusKLkMBpetxFfNcy
    a9cZW9gbV94Q
    """
    static let lensByNumber = """
    n8c/ocpDobtKsahfrJp5vISKzHyuz2jF1ljSwVTVqmbHmna0eYyhaZ2NT6F9Np5+L5d+I4xzKHxzKGqGIWeGJFaRGkF8GUV2Hjll
    GDZZKDBdJzZVPjJOVTBgajhsfDlwiEZ4kUuDnEiPmUqGpMpDocE9n7VFpLBgr5uDxoySzX2z1mO+zmLNx2XWqWPKp3O5epKwcaGQ
    TqFyQqJ8NZ17MpSHI4KGLIGKJmeZL1WOMU6BJEp+GEpxHj1vNURgOUFhQkJiXUVja0B1gEp3gEt5kDx+oUiBmlF7q7pZpb5LorVR
    napuqI9ywniUx2ag0FLItlDPrVfKpV+7lXGrgYieY5uERJ91NadpJI5mJYd5FXqAFW56H1F+FkVrEER1EzFnFR5lFipVISlNNiRC
    QydFUSlKWxxVYSVRgzlskkNyl0lumkd2o7JgrcJoqKdep59yzMGhx6Ky1JrD2JPSzYXVyIrNyJjUp5bFpam9mquZg7CagKygebWc
    Z6+bX5OWaIKUZ4WYZIKVWmyVXWaWcGmPa2aDcl5+f3F7fWp+h3OElnSRpHuYj1NokUVlj0VvkUBwraN1p6V0ood/r5+J6+Tz7N3o
    4drf5Nrf5d3h5uDk4t7j7OPi5+Xl6+fq7Ojq6url5ufk5ujm4+jm4+fl3+Hm49/h5eDj5N3f4dzg5t3b5N3c4tfW5tjW6dnU3s7Q
    5uTjoVZmfzJGkkxbkUpbtYqXqo6Io4WRsISPnnGLh0h3nUyMqkaRpkiYrFCdn1ifr3WVnJKZsZqVmquVlKZ/dp58Y5t+SYJ7Q2h3
    LkFxPDtdQCBdTx5OViVHZSAmbRgqeSEegxYXghETcx4nfB0oiSk2fEQ+ejtGeztEs3uvpYOtpHejtICtkGuQDRIMsmyel12OnmeJ
    qWWJtHiWtJSdxaqc1LaewcOVvraYsKuam5aRjIyPamqPYVF2XFZyWzhlfDVQh0NCjj8+sToxuUI9vDoqnzUymUQnm0cuhzE0gDY5
    dEE2eT84sWnCqHm2pnOrr3u4h2CMHhUZr1GOjFB9o157oWhzqHaMtJmB16qh17yk4rafzcOxy7yVp5+hlYSPgF2Fa1KAYUdaZzVX
    gSVJjCUyrzY7wTAdsywexDkZsTkTrDMVi0AkfjgoeDYfdUATeT8csF7Bu2q/vF24sGmziFeKFBMVnlebk0x+jFRom252pXN8rph9
    yqOR3K2T6Mmm566xy6iYvouXknWWj1yLf0FwfTlgfixOoCY/tC0v0jcp1kIdzD4QxzcXui0WsEAOlDoRejUfZUAQXDYaZjQdvV+0
    wV7AuGHEuVS9k1+KFxUVn2+DhWhzfmhginhenYZ0pZOBwJ6H3rCW47Oo2J6k2ZujtIuXqX+RkmdrgkFyjkdilS1Eoi1CuTM72i4t
    6EIl6TUUzjMJs0UapUYSiEQfcEIcXkgOZkUYY1MStFestkmmtFifuFyymU2NFBYUknGAe4Fgg4VWd41sf4RdkZpuo455q5iVvZ2U
    u4KPvYaLtHB6uWV/rV1kmUxmojtXsi9AvCowyTsnz0Eg0kkr208Sykwft1ATnFIXjVkjclkZXVslUGsiXGsexFWfw1WQvleLwW6d
    jVd/FBcVh4iDhZNhco9gdZ5fgJhcg5Nwe49uj3V/mm+KoGmJrV98sVxsr05moVBgqkVYvklQtTk3wDQ/1Do010Uh00MtvDwkvlwX
    o1QnilYqdGUoZHcoZn4rS30xRXgxt195v2F2smSCu2Zun2lsFBcUj5BsfpNca5thbJ9lXp9kW5licIR3ZGV9bmNxdlt6lVJulktv
    rThft01Tr0VJyUE9x0s21UozzEc0xEEjy1QmrlIwq1Yki2s1gGo4eYMtW4Y1XJE2SIVESYlBxFppv1tkvVtivoFmjnxmFhgUkbBm
    dLNmYrdiZaNrSJxqSIx1SmlmQl9kUzxvUDFvby5RejtbpTxZtTE/wE44xD033EZDyz05wEoywlI3slc9pGUuiF85jng8a3dIXoRE
    XZk+WJRTQ6VSU51Tym1FwmxKtWU4uIdIqHxTFBgWk65qcbhdbMNuWLtdVJhgM4dxKHZvLlBgOj1gSShaXCZUgyJKni5Qqzg/xT5F
    4Fky3Es22lE/zlM8tVc3nFs4kHc+fYE3gIxRcYdIYJZeX5BiVJVUW6FhWKNs0XI01XYx0XYuxH1JmXdCFRYVnK9YccJVdr5kXa9j
    RpliM45WNGtlI1pfNDFPNypGZDBMfy9QlT9GtVE64Fs+51U86Wsz4Vw1w14otHMknGw5l4E8iY8+e5BDbIlbdZtTYqNwapt3WaFp
    X51423U14Hozym4uxII0oYItFBUVlqVFhLRPbrhTVa9QQ55PSJBRL3lSOlViMk1TSjJIZThNfEVEqj9RvFE74lxG2Wg23Ho41YY1
    u3kiq5EtoJIvnJo3kpM5eoxNjpFefpFeco9saoyIgY96enuH1Xck3IY0y3k11o4vuogzFBUUpZs2iJ1Jd51SXKJNYpJUSoBMQnBW
    S2RgUmhhW2debmVmkWZMslZZzG1Gx25A3W8/0X0y3Iw60JcrwKYfs5kfn6I2jpM8lpVIno9gkINyl3xxj2ORg2qIjV+E5IMx6oMq
    5X0p2IA0soAzFRQUrYoyhYk/e4U9cpM5X5NBXYZHYotYdIBXcYhpdINnioRylHhrtIdgvXxhwX9Y3JFK2Y0206QzzKAbwrMfrKwm
    p7Qhpa04pI5EoYFNoGB6p2V6rVeRnlKLqlGP8Ikv7Jsx6Y8v2I4qwYYkFBUUo4gkhXAghnclbYAtd3o3foxHfIRjio1ni5l0qaNv
    qKdvuZh6uZ5oxpNnzY1Z1I1Vzqw+yrYuwb8isMQctcESubQTtK0zvps5sHdWwl9xuUiBryiJxSaiuSyd6ZA26J834I416JU9u308
    FBUTp3kij2EliGsme2k6im06f4RTmodpnKZuq7t6sbJ8vrF+t7SIxKZwsKN1uJdisJhVwLA+xMUrutQfv9YjudAcwcMmvbEsuYc9
    ymdVz0Rl1yl7yBKX1w6d3QyQ96ZA9J5H5apL35A0uIEuFRMTq2ceiVciglEpb1Iqh1c6mHdIoZBfsZ14vbWPzruO0MmC0smFuqd9
    sp58o65ssp1LpalDs8M9uMUetc8dvN0iu9IczaIpw3453m1b1UJr3yBy3xJ+2waV5AeZ/axK7adO9aNY561OyYVCExMTnlIlfUQd
    fTgbdjQwiEU/lGZTtohyvKV33LOE2s2UzL6Yw8aCvriBs6d0oalimZ9Fk7A5kbY7o9c2n84sqtEqubgqxaMy1H4442ZV3jBr3hpv
    +AGA7AeE8AF+/sNa+7pd9a5i2KJaupBaFBITn1I9fTMudDU2bTM0fEc6mVZkrXZ+yJWU7Kaf6cGT0bqS1rh/raZ5qJ5zkYpihZdB
    kKFHh7g4n7U4ocMtp786rrswuZw50H434FhD3jtf7RJl8ABY9QBs8wBt/897/8J787xo36ZkwYJdExITm0ZAey02ahIqZyA5fyZL
    mFFpwl544I2N7aKh7LGu4aeiyrWSpJZzkYpjkJJFgohRcZczfJxIjq4+lK46ra1LsaxNx5ZEy4A71VRG5zg86BdS5wNV+ABD/wBV
    6N2Q79OH5cN71K6Ft45jEhEUf0ZGajc7ah1HXBdIgSxYj0NxrGZ60HyY7JSk3Z6i1JygxaaKoZ15goRbg3xLeIE3a304c5NOgJVO
    mrBLoqlar6BUvY5VyHRO2VJJ3UE/8CJF9gwz+Aw17gE+7eOY5OGH4ceRzMKSpplpExEUfk1aajpAUR0+UBtRahtljENwq2SExWub
    6Zqr6qWq052rtaCbloZ+gX1pbndOWodTZpBKcJBYb5NNfZVXo5ZdoJdfv31jyGZJ005P3y9D7Sg94Rsz8wIt6BUt7OSf4OGe0MWd
    1sWGoKN9ExETbVNZX0VNTRxRSiZaVSJWfD14olOCy4KW146l4KCiyaSfp6afipaJfIZsY4BiZYdaZJRmZYhZeqNskaJynI1/pJZz
    soFywltpwFVb3TBO5SI85xgs6wY26Qw22NKl2eeg1dqXub+apZ19EhMUdHVlVVVRPztOQT5YWzlTbFhnjm99q4ySvJ+ivqyrxa2t
    n6SdgZ+Ka5uEX5SAZ5Rua5RucZ9/eaWJiamPlaOMroSBr3N8vW9xyk9s0S5YyiZLzhxL2gpO2w1T1diSxNCbwNKTuMqBiKx9FBMT
    Z4RdOmRKMGdUPllGU2dmZHJcfnV4noyRvJ2Zwbaat6uWobCphMGVdbKVYLCZXrSPb7Wcc6idlbuhpK2bpp+UsYmWvIKGyWmGvlp4
    uTxpuh5pxx9nyiBmxw9hvsKQxcqAq8mOpriBkKt5EhMUXJFqPXhMMHtWLXVPSotMT4tZeIt1fax6orB9n7SbnsSUmrqwdsCgddGq
    a9a2c9a8fMa4jryvnsKvoracu6OSuZOVuYWVtWWHwE2NwTKFuC2FuRR8uRKEwxSFr8qAvcmGqst7msdxd6toExQUUaZqLqhWNY9K
    MZlJQqdRU6FVYKBVdrBgirmBhMKPh8iViNGpdt3CatTCetzFb9vQedPFls7PosOvsci7sqmpx6aoy3uctHGmu1qZqTiYoCyupSaj
    oCGvohOjqMeAqL2DmK54kr10dqVpEhUUSb1cNqVGMbY/H60+IbpJN6xURqtOaLhmZrRxgs17esaRgteeeN/DY/DLcOzedPPkftrg
    kOPOm9a7qc+ux6irz5+szXunxXimtlC4tUi1pyW2qibEnBzAmxq2o71/qMJ/kbV3nrRmfbFcExYTVr9QLKxRMrtFLblQHK9OObZE
    N7ROQr9RZrxyZ7mCYM+XZNKsbNGzbNnEZ+LaaebcetbfidHLrs7RvcC2sa63yaOvvYKytXG3t03Cq0POpCvEmhfUigrYjxPVor5x
    pbNvo7hlkcBtaKxkExYSS7pDO7A+OMI3MsJFKrhCMrxHKqpLPrVcQ7xuSqx6U7x/Tb+cRNa4Sdq1ZNm8adbMacvYh9LCncO2qLG3
    vpzBx5fAsYevt265uEe7qkXAqzLVlxvYoh3XlhvYpLpwl7J4lrR7ncR6gKdaEhcUVb5GTKUpK640H6UwIK4yKp08OZxKQJ5VQaJu
    O6GARrB/QrSMQLecTKymSMCzX8C/a7Kseq+rhLWtk56xn52rrIC1uHq0t1+8t0fSqD3Mmi7ZnxfZmwvPnRbdprtyrLB8mrB9pMdo
    bZVUFBcUZLdLTqE1NpMaPJEkMoo1KZUuNY1WKJ1mKZ9tKZd+K4yAPZl9KpyDOqCSPqCWPpmMWZWYY5yUgZulj5Gek5Gzm3Kpo3bC
    pmPCpjvCoSnFphrGshHYrQrLrhPbpMWFs7uEsKl0prVofJZWExQSa5YzYJIgQnwnP4AROX0zKXMuM3lbOIxsNJJqI4iHHnyGG3x9
    K4Z8LoJjKoFuMnxqQoGFWnF5domJiIGlknWinHutr129s1W5pz+6tze4tBS3rQ3HtRe+rQzJwMR1vsF9sa55pLlxko1SExYTeosz
    VnQeTYIbQnYeN3YvMXczKG9NOYB0KICBNIWIH3F/HXNxEmFjJGlRHFNZJ2FlQGptQ2d9U2+Ra3KUeW2ol3elr2Wun2C2t0K9sD2w
    sC7AsxS0uQ3Cwgy4vbhxybZnw7plur1rhIJKEhYRdpcqXnInTGkkSXAaPWQuL3I7RHZkRIt1OXuLMH2NH4OIH2qAH2dcHFleDVBS
    IFBJKlFjP1x5VF+DcWaKiXq0nm+8p17AsFKxu1i4tEuwpz+wsyemwyusuzCxzKdfv65ku7RbwKVTkIo4FxoWeZI1ZXEeUnUnPWsh
    QXM1OnJdPoRpVI1+SpKKPI6cPHeUMn93E2R1FV5kDkdPCk9gLVZnPl2AVWuMbnumh4OrkYC7nXuusHKlp2+srV6hoEmcqj+WrUya
    sz6d269J2qdYx5tKzbBXmng/CA8RiJg5VW42WII0R3s+NHhOT49pTpN3ZZ2IVJqgVKOkU5OXM32SHGt8Cmt5BWRyEUhlM2V7OF2M
    VHiceHunmHyynIjCsYKtqYCxrXGim22UnWGHqGmFm1yDnliE4K1B7aI12K43wKg4q4M1enIxeJhETYVHQoVMOYZeQINfTaVqWZ+L
    cqqdgK+sa6mda6yfP4mmJ3aXGoCJCGB1EWl1G22CSHSdVoKldYSmmIi6tIzCrZeqopubqIugnXx7lHdymoRrjnxpkIVj6KMu55gp
    5poqwps3qqA5mo49Z49SSI5NPpJiQId3Sp2DXqiRaqughsOqhr+vgbekdraiUa6nOo2aF3yVGW2fCm+ZKXKdT3SkaYG9eYbCm5O8
    sZ+xq56vqpmQqaWElKF9kpJnf5xYfqBYiplM8KUU6pwd45cVzZ4op5VBjZNBbplBRolaL51qNZl7TKeMVbuYfseelsqvmc2zlsi2
    gb6+a8CvPKWuKIS0Eo6sG36sJoKrUoCzd4vAmJDOopnNuKbAtq2tr6qWm6x8krVnhLdJfLxIf69CdLVA+44L+JMI5aUIypoarJYz
    kJpAcpNTVpthPpqAMqaHRbmLVsusj9Sxmtm8qtO5sufGm9zPb73BRLe5N5i/GIjEI466M36+QY7TbpHMkZ7PopraxrS9srqsuLOi
    nb95j8JcfsVJdM4yd80uacor/pAJ/ZcA+JoE4I4WupkqkJw6b5NgUphkOKV8MbOPT7+gWsyqicy+rd+6tei6rd3Ep9bKbMvITb2+
    JZq7HZC8HpbNJ4C/SpfNdI7VlqbksaLNv6q6wsOxub+RosVqidVfctlPY9wzbdwib9cV+ZYE95wE8I8P24sXupQulZY7b51WQ5tp
    O6V+Ma+RRrWbZtKikdu9reO/s+q6s+K8qNzBdtO/SLLLIJ3AGJDAF5DALJHGRYrSfJzfnprcvqrSvq7Myrm1vMWMmr9tgNhRdOE+
    a9sqZdYbYd0S
    """
    static let lensByTable = """
    oMg+ocpDortKsahfrJl5vYOLzHuw0GfE1lfSwVXVqmXHmXa0eIyiaZ2MT6F8Np5+L5d+I4xzKHxzKGqGIWeGJFaRGkF7GUR2HTll
    GDZZKDBcJzZUPjJOVDBeajhsfDlwiEZ4kkuEnEiPmUqGpclDoMA9n7VGo69ksJqEx4yUznyz1mO/zWPOxWbWqWTJp3S5epOwcaGQ
    TaFyQqN8NZ16MpSHI4OHLIGMJ2eZL1WOMU6BJEp+GUpyHj9xNURgOkJiQ0NjXUVjbEF2gEp3gEt5jzx+oUiAmlF7qrpZpb5LorVT
    nKhtqY1xwXaUxmSfz1DItE7OrFXJpF+6lHCqgImdY5mCQp50NaZpJI5lI4d4E3l+FGt4Hk98FENqDkFzEzFnFR5lFShSICZLNiRC
    QSVCTydIWxxVYCJPgzlskkRyl0lumkd2o7NhrsFppqNfqqF2z8WnyKa21qDH2ZjTzYXVy5DPyp3WppbFpam9nq6diLOeha+kgLih
    brKfZ5eab4aYb4qcbIiaYXOaXWaWcGiPcm2JeWaEf3F7fWp+jXqLlnSRqYOfkFVqkERkj0VvkUFvraN1p6R2ooZ/saGM6uLy69zn
    3tXc49bd5d3h5d3i4Nvh7OPi5+Xl6ubp6+fp6enj5Obi5Ofk4Obk4OXj3N7k39ve4tzg5N3f4dzg5t3b4tjY4tfW5tjW59TP3s7P
    5uXkoFRlfzJGkkxakUpbtIqWqY2KpISSsISQm26Ih0h3nkuMqUSQpkiYq06bn1idr3WVnJKZsJmTmauTlKR+dJ17Ypl8R4B5QWZ2
    LD9uOjlbPh1bTx5OViVHZCEmbRYneSAegxYXgg4Rcx4nfB0oiSk1fUQ+eTtGezpEsnuwpYOuo3aitoGwiWeKDxMPtm6hl16OnmeJ
    qWaItXqWtZWdxaqc1LaewcOVv7eZsaybnZeSjoyQa2uQY1J4XFZyWzhlfDVQh0NCkEA/szsyuUI9vDoqoDYymUQnm0cuhjI0gDY5
    dEI0eT84sGrCqXi1pnKqsXy5gVyHIBUasFGQi098o157oWh0p3WLtJmA2Kui17yk4rafzcOxy7yVp5+hlYSPgF2Fa1KAYUdaZzVX
    gSVJjSUxsDY6wTEesywexDkZsjkTrTMVi0AkfjgoeTYgdD8TeUAcsV7AvWm/vFy4sWq0g1SEFhQWnlebkkx8i1Rnm293pXN8rph9
    y6KR3K2S6Mmm566xy6iYvouXknWWj1yLf0BvfTlgfytOoSY/tC0v0jcp1kIdzD4QxzYWui0WsEAOlDoRezUfZUAQXDYaZjQdvV60
    wV/At2DDulW9jlyFGRcWoXGEhWhzfmlginhenIZzpZOBwJ6H3rCW47Oo2J6k2ZujtIuXqn6RkmdrgkFyjkdilS1Eoi1CuTM72i4t
    6EIl6TUUzjMJs0UapUYSiUQecEIcXUgPZkUYY1MTtFast0mltFiful6zk0uIFRcVlHSDe4Jgg4ZXd41sgIRdkJpuoo55q5iVvZ2U
    u4GPvYaLtHB6uWV/rV1kmUxmojtXsi9AvCowyTsnz0Eg0kkr208Sykwft1ATnVIWjVkjcVoZXVskUGsiW2wexFWew1aPvliLwW+e
    iFR6FBkWh4iDhJJgco9gdZ9egJhcg5Nwe49uj3V/mm+KoGmJrV98sVxsr05moVBgqkVYvklQtTk3wDQ/1Do010Uh00MtvDwkvlwX
    o1QnilYqdGYoZHcoZn4rS30yRXgxt154v2J3sWOBvWhummZpFRgVkpRtfJNba5thbJ9lXp9kW5licIR3Y2V9bmNydlt6lVJulktv
    rThft01Tr0VJyUE9x0s21UozzEc0xEEjy1QmrlIwq1Yki2s0gGo4eoItW4Y1XJE2SIZESIhBxFpov1tkvVthv4NoiXhkFhgUk7No
    dLNmYrdiZKJsSJxqSIx1SmlmQl9lUzxvUDFvby5RejtbpTxZtTE/wE44xD033EZDyz05wEoywlI3slc9pGUuiF85jng8a3dIXoRE
    XZk+WJRTRKVSU51Tym1GwmxJtGU3uIdIonhRFBgWlrFscbhdbcNvWLtdVJhgM4dxKHZvL09gOj1gSShaXCZUgyJKni5Qqzg/xT5F
    4Fky3Es22lE/zlM8tVc3nFs4kHc+fYE3gIxRcYdIYJZeX5BiVJVUW6FhWKNs0nI01nYx0HYuxX9KlHNAFhgWnK9YccJVdr5kXa9j
    RpliM45WNGpmI1pfNDFPNypGZDBMfy9QlT9GtVE64Fs+51U86Wsz4Vw1w14otHMknGw5l4E8iY8+e5BDbIlbdZtTYqNvapt3WaFp
    Xp143HY14HoyyW4uxoQ0ooItFBYWlqVFgrRPbrhTVa9QQ55PSJBRL3hSO1ViMk1TSjJIZThNfEVEqj9RvFE74lxG2Wg23Ho41YY1
    u3kiq5EtoJIvnJo3k5Q4eoxNjpFefpFeco9saoyIgY97enyG1Xgk3IY1y3k12I8wtIQyFRYUpZs2hpxKd51SXKJNYpJUSX9MQnBW
    S2RgUmhhW2debmVmkWZMslZZzG1Gx25A3W8/0X0y3Iw60JcrwKYfs5kfn6I2jpM8lpVIno9gkINxl3xxj2ORg2mIjV+E5IMx6oMq
    5Hwp2YI1rHwyFRQUrYoyg4g/e4U9c5M4X5NBXYZHYotYdIBXcYhpdINnioRylHhrtIdgvXxhwX9Y3JFK2Y0206QzzKAbwrMfrKwm
    p7Qhpa04pI5EoYFNoGB5p2V6rliQnlKLqlGP8Ikv7Zsx6I4u2Y8qu4IkFBUUpookhW8fhnclbYAteHo3foxHfIRjio1ni5l0qaNv
    qKdvuZh6uZ5oxpNnzY1Z1I1Vzqw+yrYuwb8isMQctcESubQTtK0zvpw4sHdWwl9xuUiBrimJxSaiuSyd6ZA26J434I016JU9tXk7
    FBUTqnsij2EliGsme2k6im46f4RTmodpnKZuq7t6sbJ8vrF+t7SIxKZwsKN1uJdisJhVwLA+xMUrutQfv9YjudAcwcMmvbEsuYc9
    ymdVz0Rl1yl7yBOW1w6d3QyQ96RA855I46lK35A0sn0tFRMTr2kfiVciglEpb1IqiFg7mHdIoZBfsZ14vbWPzruO0MmC0smFuqd9
    sp58o65ssp1LpalDs8M9uMUetc8dvN0iu9IczaIpw3453m1b1UJr3yBy3hJ+2gaV5AeZ+6xK7qZO9KNX561Ow4FBExMToVMlfUQd
    fTgbdjQwiEY/lGZTtohyvKV33LOE2s2UzL6Yw8aCvriBs6d0oalimZ9Fk7A5kbY7o9c2n84sqtEqubgqxaMy1H4442ZV3jBr3hpv
    +AGA7AeE7wJ+/sNa/Lpe9K1h2aNbtYxYFBITolQ+fTMudDU2bTM0fUg7mVZkrXZ+yJWU7Kaf6cGT0bqS1rh/raZ5qJ5zkYpihZdB
    kKFHh7g4n7U4ocMtp786rrswuZw50H434FhD3jtf7RRl8ABY9QBs9ABt/857/8J68rtn4KZlu35aExITnkhCey02ahIqZyA5gCdM
    mFFpwl544I2N7aKh7LGu4aeiyrWSpJZzkYpjkJJFgohRcZczfJxIjq4+lK46ra1LsaxNx5ZEy4A71VRG5zg86RhS5wNV+ABD/wBU
    6dyP79KG5MJ61K6FsopgEhEUgUdHajc7ah1HXBdIgi1Zj0NxrGZ60HyY7JSk3Z6i1JygxaaKoZ15goRbg3xLeIE3a304c5NOgJVO
    mrBLoqlar6BUvY5VyHRO2VJJ3UE/8CJF9gwz+Qw27wE+7eOX5OCH4MaRzMGSoZRlExEUgU9cajpAUR0+UBtRaxxljENwq2SExWub
    6Zqr6qWq052rtaCbloZ+gX1pbndOWodTZpBKcJBYb5NNfZVXo5ZdoJdfv31jyGZJ005P3zBD7ig94Rwz8wIt6RQt7OSf3+Cf0MSc
    18aHmp56ExETb1VaYERNTRxRSiZaViJXfD14olOCy4KW146l4KCiyaSfp6afipaJfIZsY4BiZYdaZJRmZYhZeqNskaJynI1/pJZz
    soFywltowFVa3TBO5SI85hks6wY26Qw22dKl2uig1NiXur+boJh5EhMUd3hnVFJPQDpOQT1ZXDlTbVlojm99q4ySvJ+ivqyrxa2t
    n6SdgZ+Ka5uEX5SAZ5Rua5RucZ9/eaWJiamPlaOMrYSBrnN8vHBxyk9s0S9ZyiZLzhxL2gpO3A1S1NiTxdGcwNGQucuDg6d6FBMT
    Z4RdOGNKMGdUPlhHU2VnZXFcfnV4noyRvJ2Zwbaat6uWobCphMGVdbKVYLCZXrSPb7Wcc6idlbuho6ybpZ+UsYmWvIKGyWmGvlp4
    uT5quh5pxx9myyBmxw9hv8OPxMuBqsiOqLqCjKZ3EhQUXJFqO3dLMHtWLXVPSotMUIpaeYt2fqt7orB9n7SbnsSUmrqwdsCgddGq
    a9a2c9a8fMa4jbuunsKvoracu6OSuZOVuYaVtWWHwE2NwTOEuS2EuRR8uRKEwxSFscqBvcqGqcp7m8hydKVlExQVUqVrLadVNo5K
    MZlJQqdRU6FVYaBVdrBgi7mBhMGQiMiViNCqdtzBa9PBetzEb9rPedPEls7PosOvsci7sqmpx6aozH2cs3GlvFuZqTeYoCyupSaj
    oSCuoxSjqceAqLyDmK53k8B1c6BmEhcUSsBdNqVGMbU/H60+IbpJN6xUR6tOabhnZrRxgs17esaRgteeeN/DY/DLcOzedPPkftrg
    kOPPm9a7qc+ux6irz5+szXunxXimtlG4tUi1qCW2qibDnR2/mxq2pL1/p8J/kbN2n7dneatZExYTV8JRLKxRM7tFLLhQG69NOLVF
    N7ROQ79SZrxyZ7mCYM+XZNKsbNGzbNnEZ+LaaebcetbfidHLrs7RvcG2sa63yKSuvYKytXG3t03CrETOpCvDmhfTiwrYkBTUo71x
    prRvobdkkcJtZadiFBgSTL5FOa8+OMI3MsJFKrdCM71HKqtMPrZcRLxvSqx6U7x/Tb+cRNa4Sdq1ZNm8adbMacvZh9LDnsO3qrK3
    vp3Ax5fAsYevt3C5uEe7qkW/qzLVlxzYoR3XlxvYo7lwl7J4lrR6ncZ6eJtVERkVVsJGSqQoK680HqYwIK4yKp08OZxKQJ9VQqJv
    O6KAR7F/QrSMQbmeTK2nSMG0YMHAa7Oteq+rhLWtk56xoJ6srYG1uXq0uGC7t0fSqT7Mmi/ZnxfZnAzPnBbcp7tyqrB9mbB9pMpp
    apBRFRkUZbtNTKA0NpMaO5ElMYs0KpYvNo5WKJ1lKZ9uKZd+K4yAPZl9KpyDOqCSPqCWPZqLWZWYZJ2VgZylj5Gek5Kzm3KponXB
    pmPCpj3CoCnGpRvHshLYrArLrhLapMSEtLmErqhyprhnd5FUFBYSbJs0X5MgQXwmP4EROH00KXQuM3lcN41rNJNqIoeIHnyGHH19
    K4h8LoNkK4JvMnxqQoGGW3J5d4mKiIKkk3WinHutrl69s1W5pz+6tje5tBS3rQzItRe+rQ3JvsV3vcB+r6x4pblxiYNNFBcTe40z
    VXQcTYMbQXYeN3cvMXYzKG9OOYB0KYCANISIH3F/HHNxE2JkJGlRHFNZJ2JmQGttQ2d9U3CQa3OUeW2nlnilr2WuoGC2t0G9sT2w
    sC6/shS2uQ3CwQu5vrlwyrdowLlnu79sgHxIExgReJkrW3AnTGojSXAbPWQuL3M6Q3ZjQ4t1OHuLMH2MH4OIH2p/H2dcHFleDlFS
    IVBJK1FjP1x5VF+EcWWJh3mznm+7p1+/r1KyvFe4tEmwp0CxsyenwyeuvC+xyqdiv7Bku7NbwadTioU3GR4XeZQ0ZHAeUXUnPWsh
    QXI1OXFbP4RqVI1+SZGJO42cO3eTMn93FGR0FV1jDkdOCk9fLFVmPlx+VWqLbnqkhoOrkoC7nXqvsXClqG+sr16joEmcqj6Xr0ua
    sz6d265M16dZw5tL0LFYjG46CRERiZk6VWwzWIIzR3o8NXhNT41qTZJ3ZZ2JU5qfU6KkUY+XM32QG2p7Cmp3BmJwEEhlNGR6OF2M
    VHecdnuolnyxm4jBsIKsqYCxrHGinW2WnWCJqGiFnFyFnlaF4a1B7aM31a44wak6p341cWwveJlETYNHQ4VMOoZcP4NeTaVqWZ+K
    cqqdfq2saqidaaufPoemJnaVGX+IB2F1EmdzHG2BSHSdVoKldIOlmYe6s4vDrpaqopmdqYuhnnt+lHZznINtkHpqj4Jl56Iv6Jkp
    5J0rvpw3q584mo8/Zo9SSI9MPpFiQIZ3S52BXaiPaqqghcKqhr6vf7ajdLWiUKynOYuaF3yTGGucCm+XJnGbT3SkaIG8eIbAmZK8
    sZ+xq5+vqpqQqqSFlp99kpBpgZpZfp5Zi5lN76UX6poe45UYy54sppVCi5JAa5dDRYlaMJ1pN5h7TKeNV7qZfsWflsqvl8yylMe1
    f728asCuPKStJoOyE42sGnysJ4GrU3+ydorAl4/PoZjMt6bAtquur6iWnat8krVqhbVMfLpJfq5EdrJB+48L9pUI4qUJyJkcqpU2
    jppCcZVQVJphPJp/MqaFRriLVsuqj9Svmde7qtO5sebFmtrPb73AQ7a5Npa/F4nCJI25Mn+9Qo7SbpLLkp3OoZraxbK/s7qst7Oi
    nr17j8FcfsVIdc0zeMsvaskt/o0J/ZYA9poF3I8Yt5oqjps7bpJhUppkOKR+MrOPT8CfW8yti82+rd+6tOa6rt/FptfLa8nITb29
    J5q7Ho6/H5bMKH/AR5fOc47Vk6XisKHOwKu5wMKxur6UpMVritRgc9hRZNszbdwib9YX+ZkE95wE8Y4N24sYuJQuk5g8a5xYQ5pp
    OKd9MLGRSLacZdKjj9m9r+K+s+u6suC9qNrCc9LASLPKIJ2/GJG/F5HBKpDFR4zQfJrdnpvdvarRvazKyru1vMaMm79tgtdTdOI/
    at0tZtYcY90S
    """
    /// Corners on a photograph 6048 × 8064 as taken; where they are on it
    /// straightened (`lens.moved`: by the number, by the table), and, set
    /// on it straightened, where they are on it as taken (`lens.bent`).
    static let lensCorners: [[Double]] = [[0.08, 0.1], [0.93, 0.07], [0.95, 0.92], [0.06, 0.9]]
    static let lensMoved: [[[Double]]] = [[[0.07328, 0.0936], [0.93772, 0.06228], [0.95812, 0.92757], [0.05268, 0.90665]], [[0.0722, 0.09299], [0.93804, 0.06196], [0.95905, 0.92893], [0.05095, 0.90825]]]
    static let lensBent: [[[Double]]] = [[[0.08641, 0.10611], [0.92269, 0.07731], [0.94231, 0.91282], [0.06697, 0.89367]], [[0.08742, 0.10667], [0.92238, 0.07762], [0.94145, 0.91156], [0.06856, 0.8922]]]

    /// The lens's bend is taken out on the phone as the server takes it
    /// out (Mateusz 2026-11-19 09:52 UTC: "prostowanie obiektywu. Czy tego
    /// także nie lepiej robić na iPhone? … telefon i tak pewnie zrobi to
    /// szybciej"): the picture pixel for pixel (a level apart at the most,
    /// should a processor's sine end otherwise), and the corners where
    /// the server would put them, both ways.
    func testALensBendIsTakenOutAsTheServerTakesItOut() throws {
        let pixels = try Self.held(Self.lensPicture)
        XCTAssertEqual(pixels.count, 48 * 36 * 3)
        let bends = [OwnBend(k1: Self.lensNumber), OwnBend(table: Self.lensTable, centre: Self.lensCentre)]
        let wanted = try [Self.held(Self.lensByNumber), Self.held(Self.lensByTable)]
        let folder = try folder()
        for (n, bend) in bends.enumerated() {
            let want = [UInt8](wanted[n])
            let picture = folder.appendingPathComponent("lens\(n).npy")
            try (ScanPicture.head(rows: 48, columns: 36) + pixels).write(to: picture)
            try ScanCore.straight(picture, by: bend)
            let made = try Data(contentsOf: picture)
            let shape = try XCTUnwrap(ScanPicture.shape(of: made))
            XCTAssertEqual(shape.rows, 48)
            XCTAssertEqual(shape.columns, 36)
            let got = [UInt8](made.suffix(from: made.startIndex + shape.from))
            XCTAssertEqual(got.count, want.count)
            let apart = zip(got, want).map { abs(Int($0.0) - Int($0.1)) }
            XCTAssertLessThanOrEqual(apart.max() ?? 0, 1, "bend \(n)")
            XCTAssertLessThanOrEqual(apart.filter { $0 > 0 }.count, got.count / 100, "bend \(n)")
            XCTAssertNotEqual(got, [UInt8](pixels))

            // What he is shown (the picture's bytes, no file): the same.
            var shown = [UInt8](pixels)
            try ScanCore.straight(&shown, rows: 48, columns: 36, by: bend)
            XCTAssertEqual(shown, got)

            // Corners on the photograph as taken to where they are on it
            // straightened, and the other way.
            let moved = try ScanCore.moved(Self.lensCorners, columns: 6048, rows: 8064, by: bend)
            let back = try ScanCore.moved(Self.lensCorners, columns: 6048, rows: 8064, by: bend, back: true)
            for (mine, theirs) in zip(moved + back, Self.lensMoved[n] + Self.lensBent[n]) {
                XCTAssertEqual(mine[0], theirs[0], accuracy: 1e-9, "bend \(n)")
                XCTAssertEqual(mine[1], theirs[1], accuracy: 1e-9, "bend \(n)")
            }
            // A barrel: straightened, a corner lies further out.
            XCTAssertLessThan(moved[0][0], Self.lensCorners[0][0])
            XCTAssertGreaterThan(back[0][0], Self.lensCorners[0][0])
            // There and back is where it was.
            let again = try ScanCore.moved(moved, columns: 6048, rows: 8064, by: bend, back: true)
            for (mine, was) in zip(again, Self.lensCorners) {
                XCTAssertEqual(mine[0], was[0], accuracy: 3e-5)
                XCTAssertEqual(mine[1], was[1], accuracy: 3e-5)
            }
        }
        // No picture, bytes that are not the picture said, a table of one
        // value: nothing is made of them.
        XCTAssertThrowsError(try ScanCore.straight(folder.appendingPathComponent("none.npy"), by: bends[0]))
        var short = [UInt8](repeating: 0, count: 10)
        XCTAssertThrowsError(try ScanCore.straight(&short, rows: 48, columns: 36, by: bends[0]))
        var whole = [UInt8](pixels)
        XCTAssertThrowsError(try ScanCore.straight(&whole, rows: 48, columns: 36, by: OwnBend(table: [0.01])))
        XCTAssertThrowsError(try ScanCore.moved([[0.1]], columns: 6048, rows: 8064, by: bends[0]))
    }

    /// Mateusz 2026-12-07 21:52 UTC: "jeżeli jedno ze zdjęć bocznych nie
    /// wyjdzie, to składaj obraz z 2 pozostałych". A side photograph whose
    /// file cannot be read is left out and the others are read; with none
    /// left there is no scan. The scan's note says how many it was given.
    func testASidePhotographThatCannotBeReadIsLeftOut() throws {
        let wall = try XCTUnwrap(PhoneScan.jpeg(of: Self.picture(rows: 320, columns: 240) { _, _, _ in 128 }))
        let broken = Data("no photograph".utf8)
        let read = try PhoneScan.read(
            first: wall, sides: [broken, wall], into: folder().appendingPathComponent("one")
        )
        XCTAssertEqual(read.sides.count, 1)
        XCTAssertEqual(read.unread, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: read.sides[0].path))
        let whole = try PhoneScan.read(first: wall, sides: [wall, wall], into: folder().appendingPathComponent("two"))
        XCTAssertEqual(whole.sides.count, 2)
        XCTAssertEqual(whole.unread, 0)
        XCTAssertThrowsError(try PhoneScan.read(
            first: wall, sides: [broken, broken], into: folder().appendingPathComponent("none")
        ))
        // The first photograph is the scan's own: without it there is none.
        XCTAssertThrowsError(try PhoneScan.read(
            first: broken, sides: [wall, wall], into: folder().appendingPathComponent("first")
        ))
        let corners = [[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]
        let made = try PhoneScan.make(read, corners: corners)
        XCTAssertEqual(made.given, 1)
        XCTAssertEqual(made.unread, 1)
        let told = try XCTUnwrap(JSONSerialization.jsonObject(
            with: PhoneScan.told(made, trace: [:], heat: (.nominal, .nominal))
        ) as? [String: Any])
        XCTAssertEqual(told["given"] as? Int, 1)
        XCTAssertEqual(told["unread"] as? Int, 1)
    }

    /// The scan the phone made is sent without its lens's bend, with what
    /// it was taken out by: the server then keeps the work as it came.
    /// Where nothing was taken off no picture goes, and no word of it.
    func testTheServerIsToldWhatAScanWasStraightenedBy() throws {
        let wall = try XCTUnwrap(PhoneScan.jpeg(of: Self.picture(rows: 320, columns: 240) { _, _, _ in 128 }))
        let read = try PhoneScan.read(first: wall, sides: [wall, wall], into: folder().appendingPathComponent("scan"))
        let corners = [[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]
        let bend = OwnBend(k1: Self.lensNumber)
        func told(_ made: PhoneScan.Made) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(
                with: PhoneScan.told(made, trace: [:], heat: (.nominal, .nominal))
            ) as? [String: Any])
        }
        let made = try PhoneScan.make(read, corners: corners, straight: bend)
        XCTAssertNil(made.picture)
        XCTAssertNil(made.straight)
        let bare = try told(made)
        XCTAssertNil(bare["straight"])

        var cleaned = made
        cleaned.note.used = 2
        cleaned.note.removed = 0.0412
        cleaned.picture = wall
        cleaned.straight = bend
        cleaned.straightened = 0.614
        var note = try told(cleaned)
        var said = try XCTUnwrap(note["straight"] as? [String: Any])
        // (Foundation writes and reads some numbers a last digit off:
        // -0.026 came back -0.026000000000000002. The server takes a
        // bend for its own within far more, `LensBend.same`.)
        XCTAssertEqual(try XCTUnwrap(said["k1"] as? Double), Self.lensNumber, accuracy: 1e-12)
        XCTAssertEqual((said["table"] as? [Double])?.count, 0)
        XCTAssertEqual(said["centre"] as? [Double], [0.5, 0.5])
        let phone = try XCTUnwrap(note["phone"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(phone["straight"] as? Double), 0.61, accuracy: 1e-9)
        XCTAssertLessThanOrEqual(phone.count, 32)  // the most the server takes

        cleaned.straight = OwnBend(table: Self.lensTable, centre: Self.lensCentre)
        note = try told(cleaned)
        said = try XCTUnwrap(note["straight"] as? [String: Any])
        let table = try XCTUnwrap(said["table"] as? [Double])
        let centre = try XCTUnwrap(said["centre"] as? [Double])
        XCTAssertEqual(table.count, Self.lensTable.count)
        for (told, was) in zip(table, Self.lensTable) { XCTAssertEqual(told, was, accuracy: 1e-12) }
        XCTAssertEqual(centre.count, 2)
        for (told, was) in zip(centre, Self.lensCentre) { XCTAssertEqual(told, was, accuracy: 1e-12) }
        XCTAssertEqual(said["k1"] as? Double, 0)
        // A scan as the photographs were taken says nothing of it.
        cleaned.straight = nil
        note = try told(cleaned)
        XCTAssertNil(note["straight"])
        XCTAssertNil((note["phone"] as? [String: Any])?["straight"])
    }

    // MARK: The scan made and sent

    /// A scan's photographs are read into files of their own and merged:
    /// the first whole, the sides the merge is made of. Where nothing
    /// could be laid over (a bare wall three times), no picture is made
    /// and the server is told so.
    func testAScanIsReadMergedAndToldToTheServer() throws {
        let wall = try XCTUnwrap(PhoneScan.jpeg(of: Self.picture(rows: 320, columns: 240) { _, _, _ in 128 }))
        let into = try folder().appendingPathComponent("scan")
        let read = try PhoneScan.read(first: wall, sides: [wall, wall], into: into)
        XCTAssertEqual(read.rows, 320)
        XCTAssertEqual(read.columns, 240)
        XCTAssertEqual(read.sides.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: read.first.path))
        let corners = [[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]
        let made = try PhoneScan.make(read, corners: corners)
        XCTAssertEqual(made.note.used, 0)
        XCTAssertNil(made.picture)
        XCTAssertEqual(made.corners, corners)
        // The merge's own file is not left behind.
        XCTAssertFalse(FileManager.default.fileExists(atPath: into.appendingPathComponent("made.npy").path))

        let told = PhoneScan.told(made, trace: ["first": 0.4, "turn": .nan], heat: (.nominal, .fair))
        let note = try XCTUnwrap(JSONSerialization.jsonObject(with: told) as? [String: Any])
        XCTAssertEqual(note["corners"] as? [[Double]], corners)
        XCTAssertEqual(note["used"] as? Int, 0)
        XCTAssertEqual(note["replaced"] as? Double, 0)
        XCTAssertEqual(note["doubt"] as? Bool, false)
        // How this app's core merges: the server makes a scan merged as
        // it no longer merges again.
        XCTAssertEqual(note["merging"] as? Int, PhoneScan.merging)
        // What is no number is not sent (the server takes none such).
        XCTAssertEqual(note["trace"] as? [String: Double], ["first": 0.4])
        let phone = try XCTUnwrap(note["phone"] as? [String: Any])
        for key in ["seconds", "took", "files", "jpeg", "built", "model", "system", "app", "cores", "memory_gb", "low_power", "heat"] {
            XCTAssertNotNil(phone[key], key)
        }
        XCTAssertNil(phone["bytes"])
        XCTAssertEqual(phone["heat"] as? [Int], [0, 1])
        XCTAssertLessThanOrEqual(phone.count, 32)  // the most the server takes

        // With a picture: how much went, and how large the file is.
        var cleaned = made
        cleaned.note.used = 2
        cleaned.note.removed = 0.0412
        cleaned.picture = wall
        let more = try XCTUnwrap(JSONSerialization.jsonObject(with: PhoneScan.told(cleaned, trace: [:], heat: (.nominal, .nominal))) as? [String: Any])
        XCTAssertEqual(more["replaced"] as? Double, 0.0412)
        XCTAssertEqual(more["used"] as? Int, 2)
        XCTAssertNil(more["trace"])
        XCTAssertEqual((more["phone"] as? [String: Any])?["bytes"] as? Int, wall.count)
    }

    /// The phone makes the scan only of the camera's own files of all its
    /// photographs, the first as large as the server keeps it.
    @MainActor
    func testThePhoneMakesTheScanOnlyOfTheCamerasOwnFiles() throws {
        let file = try XCTUnwrap(PhoneScan.jpeg(of: Self.picture(rows: 40, columns: 30) { _, _, _ in 90 }))
        let small = UIImage()
        var shots = OwnShots(first: small, sides: [small, small], files: [file, file, file])
        XCTAssertTrue(OwnPhoneScan.can(shots, size: (30, 40)))
        // The server keeps it smaller, or turned: its own merge then.
        XCTAssertFalse(OwnPhoneScan.can(shots, size: (40, 30)))
        XCTAssertFalse(OwnPhoneScan.can(shots, size: (15, 20)))
        // A photograph without its file (the demo's), or no scan at all.
        shots.files = [file, file]
        XCTAssertFalse(OwnPhoneScan.can(shots, size: (30, 40)))
        XCTAssertFalse(OwnPhoneScan.can(OwnShots(first: small, files: [file]), size: (30, 40)))
    }

    /// What stops the phone's scan is said (his second scan of 2026-12-06
    /// went on as the one photograph, and nothing told why): the
    /// photographs, or the memory the app may still take.
    @MainActor
    func testWhatStopsThePhonesScanIsSaid() throws {
        let file = try XCTUnwrap(PhoneScan.jpeg(of: Self.picture(rows: 40, columns: 30) { _, _, _ in 90 }))
        let small = UIImage()
        let shots = OwnShots(first: small, sides: [small, small], files: [file, file, file])
        XCTAssertNil(OwnPhoneScan.cannot(shots, size: (30, 40), available: 0))
        XCTAssertNil(OwnPhoneScan.cannot(shots, size: (30, 40), available: PhoneScan.wanted(pixels: 30 * 40)))
        let short = OwnPhoneScan.cannot(shots, size: (30, 40), available: 1000)
        XCTAssertEqual(short, .memory(spare: 1000, wanted: PhoneScan.wanted(pixels: 30 * 40)))
        XCTAssertEqual(
            OwnPhoneScan.Cannot.memory(spare: 1800 << 20, wanted: 2146 << 20).told,
            "memory: 1800 MB to spare of the 2146 MB a scan takes"
        )
        XCTAssertEqual(
            OwnPhoneScan.cannot(shots, size: (40, 30), available: 0),
            .photographs("the first photograph is 30 × 40, not 40 × 30")
        )
        XCTAssertEqual(
            OwnPhoneScan.cannot(OwnShots(first: small, files: [file]), size: (30, 40), available: 0),
            .photographs("no photographs from the sides")
        )
    }

    /// The scan the phone made goes to the server; a server that will not
    /// take it has answered (it then makes the scan itself), one that
    /// could not be reached may be asked again.
    @MainActor
    func testThePhonesScanIsSentAndAnAnswerToldFromALostWay() async throws {
        XCTAssertTrue(OwnPhoneScan.refused(BackendError.http(status: 422, body: "")))
        XCTAssertTrue(OwnPhoneScan.refused(BackendError.http(status: 404, body: "")))
        XCTAssertTrue(OwnPhoneScan.refused(BackendError.notFound))
        XCTAssertFalse(OwnPhoneScan.refused(BackendError.http(status: 502, body: "")))
        XCTAssertFalse(OwnPhoneScan.refused(BackendError.interrupted))
        XCTAssertFalse(OwnPhoneScan.refused(URLError(.networkConnectionLost)))

        let demo = DemoBackend()
        let wall = try XCTUnwrap(PhoneScan.jpeg(of: Self.picture(rows: 40, columns: 30) { _, _, _ in 128 }))
        let sent = try await demo.sendOwnPhoto(wall)
        let corners = [[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]
        func owed(_ token: String, replaced: Double, picture: Data?) throws -> OwnPhoneScan.Owed {
            let note = try JSONSerialization.data(withJSONObject: ["corners": corners, "used": 2, "replaced": replaced, "doubt": false])
            return OwnPhoneScan.Owed(token: token, note: note, picture: picture, outline: nil, trace: [:])
        }
        let whole = try owed(sent.token, replaced: 0.03, picture: wall)
        let kept = await OwnPhoneScan.deliver(whole, with: demo)
        XCTAssertEqual(kept, .kept)
        // Something taken off and no picture of it, or no such photograph.
        let bare = try owed(sent.token, replaced: 0.03, picture: nil)
        let none = await OwnPhoneScan.deliver(bare, with: demo)
        XCTAssertEqual(none, .refused)
        let other = try owed("0123456789abcdef01234567", replaced: 0, picture: nil)
        let unknown = await OwnPhoneScan.deliver(other, with: demo)
        XCTAssertEqual(unknown, .refused)
        // The phone's own photographs are let go of with the scan.
        let scan = OwnPhoneScan()
        let again = await scan.again(corners: corners)
        XCTAssertNil(again)
        scan.clear()
    }

    // MARK: A chart read by the phone in the sensor's light

    /// The made-up sensor's light (12 × 16 × RGB floats), the matrix of a
    /// chart read in it, and what the server's `rawchart.true` makes of
    /// the two (coded in sRGB), then `brightness.apply` of that at 0.3. A
    /// picture as the phone makes it (24 × 32), the same in a chart's
    /// colours, and what `rawchart.through` makes of the first by the way
    /// `rawchart.learn` finds between them. Held to the server by
    /// `tests/test_scan_core.py`.
    static let rawMatrix: [Double] = [9.5, -2.1, 0.3, -0.02, -1.2, 8.8, -1.4, -0.015, 0.4, -2.6, 10.1, -0.01]
    static let rawBright = 0.3
    /// The same below the chart's light: its dark tones as deep as they go.
    static let rawDeepAt = -1.0

    static let rawLight = """
        CtejPI/C9TzNzEw9zczMPI/C9TzNzEw9j8L1PI/C9TzNzEw9KVwPPY/C9TzNzEw9CtcjPY/C9TzNzEw97FE4PY/C9TzNzEw9
        zcxMPY/C9TzNzEw9rkdhPY/C9TzNzEw9j8J1PY/C9TzNzEw9uB6FPY/C9TzNzEw9KVyPPY/C9TzNzEw9mpmZPY/C9TzNzEw9
        CtejPY/C9TzNzEw9exSuPY/C9TzNzEw97FG4PY/C9TzNzEw9zcxMPs3MTD0K1yM8CtejPHE9Cj3NzEw9zczMPHE9Cj2kcE09
        j8L1PHE9Cj17FE49KVwPPXE9Cj1SuE49CtcjPXE9Cj0pXE897FE4PXE9Cj0AAFA9zcxMPXE9Cj3Xo1A9rkdhPXE9Cj2uR1E9
        j8J1PXE9Cj2F61E9uB6FPXE9Cj1cj1I9KVyPPXE9Cj0zM1M9mpmZPXE9Cj0K11M9CtejPXE9Cj3helQ9exSuPXE9Cj24HlU9
        7FG4PXE9Cj2PwlU9XI/CPXE9Cj1mZlY9CtejPJqZGT3NzEw9zczMPJqZGT17FE49j8L1PJqZGT0pXE89KVwPPZqZGT3Xo1A9
        CtcjPZqZGT2F61E97FE4PZqZGT0zM1M9zcxMPZqZGT3helQ9rkdhPZqZGT2PwlU9j8J1PZqZGT09Clc9uB6FPZqZGT3sUVg9
        KVyPPZqZGT2amVk9mpmZPZqZGT1I4Vo9CtejPZqZGT32KFw9exSuPZqZGT2kcF097FG4PZqZGT1SuF49XI/CPZqZGT0AAGA9
        CtejPMP1KD3NzEw9zczMPMP1KD1SuE49j8L1PMP1KD3Xo1A9KVwPPcP1KD1cj1I9CtcjPcP1KD3helQ97FE4PcP1KD1mZlY9
        zcxMPcP1KD3sUVg9rkdhPcP1KD1xPVo9j8J1PcP1KD32KFw9uB6FPcP1KD17FF49KVyPPcP1KD0AAGA9mpmZPcP1KD2F62E9
        CtejPcP1KD0K12M9exSuPcP1KD2PwmU97FG4PcP1KD0Urmc9XI/CPcP1KD2amWk9CtejPOxROD3NzEw9zczMPOxROD0pXE89
        j8L1POxROD2F61E9KVwPPexROD3helQ9CtcjPexROD09Clc97FE4PexROD2amVk9zcxMPexROD32KFw9rkdhPexROD1SuF49
        j8J1PexROD2uR2E9uB6FPexROD0K12M9KVyPPexROD1mZmY9mpmZPexROD3D9Wg9CtejPexROD0fhWs9exSuPexROD17FG49
        7FG4PexROD3Xo3A9XI/CPexROD0zM3M9CtejPBSuRz3NzEw9zczMPBSuRz0AAFA9j8L1PBSuRz0zM1M9KVwPPRSuRz1mZlY9
        CtcjPRSuRz2amVk97FE4PRSuRz3NzFw9zcxMPRSuRz0AAGA9rkdhPRSuRz0zM2M9j8J1PRSuRz1mZmY9uB6FPRSuRz2amWk9
        KVyPPRSuRz3NzGw9mpmZPRSuRz0AAHA9CtejPRSuRz0zM3M9exSuPRSuRz1mZnY97FG4PRSuRz2amXk9XI/CPRSuRz3NzHw9
        CtejPD0KVz3NzEw9zczMPD0KVz3Xo1A9j8L1PD0KVz3helQ9KVwPPT0KVz3sUVg9CtcjPT0KVz32KFw97FE4PT0KVz0AAGA9
        zcxMPT0KVz0K12M9rkdhPT0KVz0Urmc9j8J1PT0KVz0fhWs9uB6FPT0KVz0pXG89KVyPPT0KVz0zM3M9mpmZPT0KVz09Cnc9
        CtejPT0KVz1I4Xo9exSuPT0KVz1SuH497FG4PT0KVz2uR4E9XI/CPT0KVz0zM4M9CtejPGZmZj3NzEw9zczMPGZmZj2uR1E9
        j8L1PGZmZj2PwlU9KVwPPWZmZj1xPVo9CtcjPWZmZj1SuF497FE4PWZmZj0zM2M9zcxMPWZmZj0Urmc9rkdhPWZmZj32KGw9
        j8J1PWZmZj3Xo3A9uB6FPWZmZj24HnU9KVyPPWZmZj2amXk9mpmZPWZmZj17FH49CtejPWZmZj2uR4E9exSuPWZmZj0fhYM9
        7FG4PWZmZj2PwoU9XI/CPWZmZj0AAIg9CtejPI/CdT3NzEw9zczMPI/CdT2F61E9j8L1PI/CdT09Clc9KVwPPY/CdT32KFw9
        CtcjPY/CdT2uR2E97FE4PY/CdT1mZmY9zcxMPY/CdT0fhWs9rkdhPY/CdT3Xo3A9j8J1PY/CdT2PwnU9uB6FPY/CdT1I4Xo9
        KVyPPY/CdT0AAIA9mpmZPY/CdT1cj4I9CtejPY/CdT24HoU9exSuPY/CdT0Uroc97FG4PY/CdT1xPYo9XI/CPY/CdT3NzIw9
        CtejPFyPgj3NzEw9zczMPFyPgj1cj1I9j8L1PFyPgj3sUVg9KVwPPVyPgj17FF49CtcjPVyPgj0K12M97FE4PVyPgj2amWk9
        zcxMPVyPgj0pXG89rkdhPVyPgj24HnU9j8J1PVyPgj1I4Xo9uB6FPVyPgj3sUYA9KVyPPVyPgj0zM4M9mpmZPVyPgj17FIY9
        CtejPVyPgj3D9Yg9exSuPVyPgj0K14s97FG4PVyPgj1SuI49XI/CPVyPgj2amZE9CtejPHE9ij3NzEw9zczMPHE9ij0zM1M9
        j8L1PHE9ij2amVk9KVwPPXE9ij0AAGA9CtcjPXE9ij1mZmY97FE4PXE9ij3NzGw9zcxMPXE9ij0zM3M9rkdhPXE9ij2amXk9
        j8J1PXE9ij0AAIA9uB6FPXE9ij0zM4M9KVyPPXE9ij1mZoY9mpmZPXE9ij2amYk9CtejPXE9ij3NzIw9exSuPXE9ij0AAJA9
        7FG4PXE9ij0zM5M9XI/CPXE9ij1mZpY9AAAAAG8SAzuPwvU9zczMPIXrkT0K11M9j8L1PIXrkT1I4Vo9KVwPPYXrkT2F62E9
        CtcjPYXrkT3D9Wg97FE4PYXrkT0AAHA9zcxMPYXrkT09Cnc9rkdhPYXrkT17FH49j8J1PYXrkT1cj4I9uB6FPYXrkT17FIY9
        KVyPPYXrkT2amYk9mpmZPYXrkT24Ho09CtejPYXrkT3Xo5A9exSuPYXrkT32KJQ97FG4PYXrkT0Urpc9XI/CPYXrkT0zM5s9
        """

    static let rawTrued = """
        Ym6ucmyvgGqvjWevmGWwomOwq2GxtF6xvFyxxFmyy1ey0lSy2VGz306z5Uuz/6WaX3itcHatfnSui3KvlnCvoG6wqmywsmqx
        u2iywmayymOz0WG02F+03ly15Vm261e2XIGrbYCsfH6tiXyulHqvnnivqHawsXSxuXKywXCzyW600Gy112q23Wi35GW46mO5
        WIqpa4iqeoerh4WtkoOunYGvp4CwsH6yuHyzwHq0yHi1z3a21nS43HK543C66W27VZKnaJCpd4+qhY2skYutm4qvpYiwroay
        t4Szv4O1xoG2zn+41X2523u74nm86He9UZmlZZindZapg5Wrj5OtmpGupJCwrY6ytYy0voq2xYm3zYe51IW72oO84YG+53/A
        TaCjYp+lc52ogZyqjZqsmJmuopewq5WytJS0vJK2xJC4y46604282Yu+4InA5ofCSaehX6WkcKSmfqKpi6Grlp+uoJ6wqpyz
        s5u1u5m3w5e5ypa80ZS+2JLA35DC5Y/ERa2fXKyibqqlfKmoiaerlaatn6SwqKOzsaG1uqC4wp66yZy90Ju/15nC3pfE5JXG
        QLOdWbKga7Ckeq+nh62qk6ytnaqwp6mzsKe2uaa5waS7yKO+z6HB1p/D3Z7G45zIO7mbVbifaLaieLWmhbOpkbKtnLCwpq+z
        r622t6y5v6q8x6m/zqfC1aXF3KTI4qLLAAAAUr2dZbyhdbqlg7mpj7esmrawpLSzrbO3trG6vrC9xq7Bza3E1KvH26rK4ajN
        """

    static let rawLit = """
        ane8fHW9i3O9mXC9pW6+r2u+uWm/wma/y2S/02DA2l7A4lvA6VjB71TA9lHA/7KpZ4K7eoC7iH68lnu9onm9rXe+t3W+wHO/
        yXC/0G6/2WvA4GnB6GbB7mPC9WDD+17DZIy5doq5hoi6lIa7n4S8qoG8tX+9vn2+x3u/z3nA13bB33TC5nLD7HDE9GzF+mrG
        X5W2dJO3g5G4kY+6nY27qYu8s4q9vYe/xYXAzoPB1oHC3X/D5XzF63rG8njH+XXIXJ2zcJu1gJq2j5e4nJW5ppS7sZK8upC+
        xI2/zIzB04rC3IjE44bF6oTI8YHI93/JV6SxbaOzfqG1jKC3mZ25pZu6r5q8uZi+wZbAy5PC0pLD2pDF4o7H6IzI74rK9ofM
        U6uuaaqxe6i0iqe2l6W4oqO6raG8tp++wJ7AyJzC0ZrE2JfG4JbI55TK7pLM9JDOTrKsZrCveK+xh620lKy2oKq6q6i8taa/
        v6XBx6PDz6HF1p/I3p3K5ZvM7JnO8pjPSrmqYretdrWwhLSzkrK2n7G4qa+7s62+vKvAxarDzqjF1aXI3KTK46LN6qDP8Z7R
        Rb+nX72qcruvgrqykLi1nLe4p7S7sbO+urHBxLDEzK3G06zJ2qrM4qjO6afR76TTP8SlW8Opb8Gsf8Cwjb6zmry3pbq6r7m9
        ubfAwbbDybPG0rLJ2bDM4K7P563S7arVAAAAV8ima8eqfMWui8Ozl8G2o8C6rb69tr3BwLrEyLnH0LfL17bO37TR5rLU7LDX
        """

    static let rawDeep = """
        UlyTYFuVbVqWeViWg1eYjVaZllSbn1Kcp1Gdr0+ftk2fvUugxEiiykai0USj/KOYUWeVYWaWbmWYemSahGKbjmGcmGCdoF+f
        qV2hsFyhuFmjv1ikxlelzFSm1FKo2lCpUHGXYHGZbnCaem+chW2djmyemGugoWmhqWijsWakuWWmwWSnyGKpzmGq1V6s3Fyt
        TnyYYHqZbnqbe3mdhXefkHagmnaio3Slq3Oms3Gnu3Cpwm6qyW2tz2uu12qw3WexTYWYX4SbbYOceoKfhoCgkICjmn+ko32m
        rHuotHuqu3msw3iuynaw0HWy2HOz3nK1So2YXY2bbYudeoughoqikIijm4imo4aoq4SqtIOtvIKuxIGxy3+z0X202Hy333q5
        SJWYXJWbbJSeepOghZKjkJGlmpCno46qrI2stIyuvIqxw4izzIi20oa42YS634O8RZ6YWpybapyeeJqhhZqjj5inmpipo5as
        rZWvtZSxvZKzxJG2y4+40o662Yy934u/QaWYWKWbaaOed6KihKGlkKCnmp6qo56tq5yvtZuzvJm1w5i4y5e60pW92ZO/35HB
        PayXVqyaZ6qedqmig6ilj6eomKWroqSuq6KxtKK0vKC2w5+6yp290Zu/2ZvC35nEObOWUrKaZbGddbChga6kja2pmKysoquv
        q6mys6i1u6a4w6a7yqS+0aLB2KHF3p/IAAAAULiZYredcrWhgLWljLOol7KsobCvqrCzs663u626w6u+yqrB0ajE2KjH3qbK
        """

    static let rawPicture = """
        +K2i+Kyk96mt96rC9qnW9KDY8Yu59G959VM16joHyCoLky1CXjeNPD3PQDLnah3Spgaq3QCJ+wCG/wCa+wC34QvTtibjf0Tq
        R2DpGXjbAoPBCX+gInF8PGJbSVtES1o/9qmm9qin9Kav9KfC8qfV8J/W7Iq38HB58VQ35zwLxi4PlDFFYjyPQ0HORzflbyPR
        pw2p2wCI+ACE/wCW+gCz4Q/NuCjdg0TmTV/nIHXbCYDCD3ugJ257QGBZS1lCTVc97pe57Ze56pe85pnG4ZvP25bK14es2nF3
        3VpA10cdwD4jnEVUeFGXYVnOZlHhhD/Lryqk1hiC7g96+g6G+BSc5yC0xjLFmUbValrfQmrbK3DELWugPl92UFNQV002WUsw
        5YHe5IHd3YLW04XSyIfLvoa7uH2cuG5xvF5JvVMztVM9p2BpmHKjkX7Rl3vdqGzFvVid00R65TZs9DFv+zF99jSQ4jukwka+
        nlHTfFnZZFnGXlGeYkVuZzlAaDMjZzEd22j/2Wn/zmvwvm/crXPFnnWqlnSLlWxsmWRVoWJMqmtas3+Bu5WwxKXTy6fXzZu9
        zIiWznNx2WJc61dW/FFb/0xp/UeA60aj0kjGt0fXn0DIkDWdiCplgSAwehoPeBgIy0v/yEz/u1P4qFzakmW4gW+YeXd8eHZs
        f3RmjXhqpIZ6v52Y2bO67MPP88fM5r6y0a6NwpppxYlP2H4+8HY5/2xB/1xa/0+J8UO63TjXyCrNtiGfphxgmBcljhMAixIA
        syr3sC7zpTzfklDBfmagb3yEa450bZV0d5Z+ipqMpqabyLSt6cK+/svD/8y458ahxbqDqq1jpaNFtaArzp8a5JYc7n847GJy
        5Eax2C3byx3XvxyntCRjqi0iojAAoTAAlw25lhO2kCuqhU6WeXWAc5pydbhyfMWAiMeWmsWqssW1z8K66Ly59rWw8K+e1KqL
        r6Z0kKVbg6c9i7QbncACrr8AtaYfs3tkrkuxqSXmqRforCW3sUJutV4nt24AuHEAfwBufwBufyJsfVRnfIpjf71mieR2lfSP
        o/Sqseq/wtvH0sXB3ayx3pWcz4aHtIF3k4Rqdo5YZJ87Y7wVbNcAdOIAdMoSbZRdZlSzZiTxcxv3iDjGoGh7t5gyxrMHybgA
        cAAvcQAxdCA6d1xEep1Rgtlkkv+Apf+ft/+6xfvMzeLPz8DCy52qvX2Qp2l6jmNwdGhrW3hgSZNGRL0fSOUASvkAROcSNaxd
        KGSzKC/yPCn6X0/Nh4qGrMNBxeQZyusQcwAScwAWciYnbmQ8aqZUbuFxfv+Rmf+utf/DyejPz8/QyLTBt5mrn4KTg3CDameA
        U2eBQXN7NI5kN7o+QOcZRf8KPPUhJcBgDX6pA0vhE0TqOGTGZZmMkMtTq+kyse8siQodhxEiezQ2ZWpSTqRxRNSQUeysdOS9
        nsvEv7DHyaHHvp7App61iJ6qapekT4ioOXytLHqqLIyUQbFwXNpLbvU1ZPE9Qs1mGp2bAHXDAGjKFXeyO5SKX7Bkdb9NesJJ
        qCg+oy5DikhXYHF2NZyXGr20IMTGSqzGgYe9rmu1vmu1soS5lqe/dcLFV8jMO7XVJ5ncIIbZL4rFWKOlh8SCptxonuBhc9Jx
        ObmMB6CiAI6lAIaYFYSFL4NzO4BoPn9lw0lkvExom1x6ZHiXK5W1BKfNBKDTMHvEbU+soDSasUCbonGrgq/AX+DWRO/nLdjz
        HrD4H430OoTlb5HOqqiz0L2ZyciHmcyBV8qCGb+FAKmEAI6CAnKBE1mBGEeAGUOA0WJ/y2SCqm6PdYGmPZS+Fp3ME4/IOWiv
        bzyPmyR5pDV6jm6QaLOwROvPLvvkIuHtIbPuLonpTHjifX3ZsI3Nz6C9x66om72VXseEJcZ4BbFzA5B4EWmDIEaPJi6VJyiW
        026Sz2+Tt3iYkoekapevTZ+yR5SlYHWIhFNonEBTlk9Wdn9wTbmUKuW1He7HI9LHNqa+T321amm1iGu8oXfErIjFoJW8faSp
        ULGUK7ODHaV8J4qCPmqNVUyZYTifZDShzHKeynSdwH2asIyZoJyWkqaNi6N5lJFdoXtCom8yjHg2Y5ZQN7tzGNSSE9GdK7aT
        UZCAdW1ziFt6jFyQhWereXTBaX7GUoi7PZCoMpKXPIyPV36ReW2Xmlyer1Khs1Civ3ejv3mhwYKXx5CNzKCAzaxvyK9Xxqg+
        v50prpQei5YiXKQ4L7RVEbtuErB0NZdjZnlLjl8/mFBOhFFxY1ubRWW/NWvPL27HM2+0RG+gY2+WimyVsmmY12ab8WWc92Sc
        rIKhr4OeuYqUypaH3KF556pn6K1R46g81p8rvpghl5UhZ5ouOqBBHKBSGZRWOoBIaWs4jFg0jU1LbU12QVOnH1rNGFzaJVrK
        QVisZlaPkVaBt1iA2FqH9VyO/12R/12RmIuUm4yTp5GNupmHzqF/3aVz5aJk55hV4YtHz4A9rns2g343WIQ9NoZEKoBJPHRI
        WmZHcVlRa1JtTFKYJlfCDlreFVjfM1TBXU+WjEputkZb0UVd4kVr70V5/EV//0WAhJODhpODkZWEoJqIsJ+LwJ6Kz5OE3YF7
        5Wxw4FxkyVVXpltKfmZBWXA/QHJIPG1VRGZoSV+AP1ugJ13FEGDkCmHwIFzfTFaygE55skVI1Tsv4DQ13S9K1yth2Cdr2CZt
        cplydJh0fZh8hpuJkp2Xopeht4Wk0Wqg50+Y7zmK4zF3xzpeoktHeVw9VGZIPWhkL2eJI2WvFWXSBWjwAGr/CWj/LWLfZFmj
        oE9e00Ik7zMH6yYQ1BstvRJLsgpZsAlbZZ5oZ51qb5t2d5yJgpydk5OurXy2zl226z2w+iWi9ByK3CVouThIjk04YVtEPWJp
        ImWaDGfKAGrvAG7/AG//A2v/MWPgcliatU1N7D0M/yoA9xoA1A0ZsQE8nwBMnABPYp9lZJ5obJx1dJ2Jf5yfkJKwrHu5zVq7
        7Dq1/SGm9xeO4SBqvjRIkko3ZFlDPmFqH2WdCGjPAGv1AG//AHD/Amz/MmPgdViYukxJ8TwH/ygA+hgA1QoUrwA4mwBKmABN
        """

    static let rawTruth = """
        0K2u0Kywz6m6z6rTzqnqzaDsyovIzW9/zlMwxToAqioAfy0/VTeWOj3iPTL9Xh3ljga3ugCR0gCO1gCl0gDGvgvmmyb5b0T/
        QmD/HnjvC4PREX+sJXGCOmJcRFtCRlo8zqmyzqi0zaa9zafTy6foyp/qxorGynB/ylQzwjwAqC4FgDFDWDyYP0HgQjf7YiPk
        jw22uQCQ0ACL1gCg0gDBvg/fnSjyckT8R1/9I3XvEYDTFnusKW6BPWBaRlk/R1c6yJfIx5fIxZfMwpnXvpviuZbctoe5uHF8
        ulo9tkcVoz4chkVUalGhV1ngW1H2cz/dliqwtRiJyA+A0g6O0BSnwiDCqDLWhEboXlr0PmrvLHDVLmusO197SlNQT00yUUsr
        wYHzwIHyuoLqsoXlqofdoobLnX2nnW51oF5HoVMumlM6j2Bsg3Kvfn7kgnvykGzWoVioskSAwTZwzTFz0jGDzjSZvjuwpUbO
        iFHmbVntWlnXVVGpWEVyXDk9XTMcXDEVuWj/t2n/rmv/om/wlHPWiHW3gnSTgWxwhGRVimJLkmtbmX+In5W+pqXmrKfrrpvN
        rYigrnN1t2JdxldW01Fc1kxs1EeHxkavskjXnEfriUDZfTWodipocSAraxoFahgArEv/qkz/n1P/kFzufmXHcW+ianeCanZw
        b3RpenhtjYaAop2it7PJxsPizMfewr7Asa6WpZpsp4lOtn47ynY11mw+1lxb1k+RykPJujjrqirfmyGqjhxigxceexMAeRIA
        mSr/li7/jjz0flDRbmasYnyLX455YZV5aZaEeJqVjqamqrS6xMLO1cvU1szHwsatp7qKkq1ljqNDmqAlrp8RwJYUyH80xmJ3
        wEa/ti3vrB3rohy0miRlki0bizAAijAAgg3IghPFfSu3dE6ganWHZpp3Z7h3bcWHdseghcW3mMXEr8LJw7zIzrW+yq+ps6qT
        lqZ5faVccqc6ebQTh8AAlb8AmqYXmXtmlUu/kSX8kRf+kyXGl0Jyml4gnG4AnXEAbwBybwBybyJwblRqbYplb71pd+R7gfSY
        jPS3l+rPpdvYssXRuqy/u5Wnr4aPmoF8f4RtaI5ZWp83WbwMYNcAZuIAZsoIYZReW1TBWyT/Zhv/djjXimiBnJgtqLMAqrgA
        YwAqZAAsZiA2aVxCa51Rctlmfv+Hjv+qnP/Jp/veruLir8DTrJ23oX2Zj2mAe2N0ZmhvUnhiRJNEQL0XQ+UARfkAQOcINKxe
        KmTBKi//Oin/Vk/fdoqOk8M+p+QQq+sGZgAIZgANZSYgYmQ5XqZUYuF1bv+ahP+8mv/Uqujir8/jqrTRnJm4iYKdcnCKXmeH
        TGeIPnOBM45mNro7PecQQf8AOvUZJ8BiFH62DEv2GUT/NmTXWpmVfctTkuktl+8mdwoVdhEbbDQyWmpSSKR1QNSZSuy5ZuTN
        iMvVorDYqqHYop7Qjp7Edp63XpewSYi1N3y6LXq3LYyePrF0U9pKYvUwWvE6Ps1pHp2mCnXUCmjcGnfAOZSSVrBmZ79Ma8JH
        kCg7jC5BeEhYVnF7NJyhHr3CI8TXRazXcYfNlWvEomvEmITIgqfPZ8LWT8jeObXoKZnwI4btL4rWUKOxdsSJjtxriOBjZtJ1
        N7mVD6CuCo6xCoaiGoSML4N4OYBrO39opklmoExrhlyAWnihLJXEDaffDaDmMHvVYU+5ijSll0Cmi3G4cq/QVuDqQO/9Ltj/
        IrD/Io3/OIT7YpHgkqjBsL2jqsiPhMyIT8qJHr+MCqmLCo6JC3KIGVmIHUeHHkOHsWKGrGSJkm6YZ4GyOpTOG53eGY/ZN2i9
        YjyYhiR/jTWAe26ZXbO+QOviLvv6JeH/JLP/Lon/Rnj3bn3tlo3fr6DNqa61hr2fVceLJ8Z+DrF4DJB+F2mKI0aYKC6fKSig
        sm6br2+dnHiifoewXpe9R5/AQpSxVnWQc1NrhkBTgk9WaH90R7meK+XEIe7YJtLYNabOSX3EXmnEdmvMinfVk4jWipXMbqS2
        SrGeLLOKIaWCKYqJO2qWTkyjVziqWjStrXKpq3Soo32lloyjipygfqaWeaN/gJFeins/i28tengyWZZQNrt4HdSbGdGoLLad
        SpCHZ214dluAelyZdGe4anTRXn7XS4jLOpC1MpKhOoyYT36aam2hhVypllKtmVCuonevonmtpIKhqZCWraCHrqxzqq9YqKg7
        op0jlZQWeZYbU6Q0L7RVF7tyGLB5NJdlW3lKe188g1BNc1F1WVumQWXPNGviL27YMm/CQG+sWW+geGyfmGmitmamymWnz2Sn
        k4KtloOpnoqeq5aPuqF/wqpqw61Rv6g5tZ8lopgZgpUZXJooOKA+IKBSHpRWOIBGXms0elgvek1KYU17PlO0IlrfHVzuJ1rc
        Pli5W1aYflaInFiHtlqPzlyX1l2a1l2ag4uehoydj5GWnpmPrqGGuqV4waJmwphVvotFr4A6lXsycn4zUIQ6NYZCK4BHOnRG
        UmZFZFlRX1JxRlKiKFfTFVrzGlj0MlTRVE+gekpym0ZcsUVevkVvyUV/00WG1kWHc5OKdZOKfpWLipqQlp+To56Sr5OLuoGB
        wWx0vVxmqlVYjltJbmY+UXA8PXJGOm1VQGZrRF+HPFusKV3WFmD6EmH/I1z0RlbAcE5/mEVGtDsqvTQwui9JtitjtidvtiZx
        ZZl3Zph5bpiCdZuRfp2hi5etnIWwsWqswk+iyTmSvzF8qTpgi0tFalw6TWZGOmhmL2eRJmW9GmXlDmj/Cmr/EWj/LmL0Wlmv
        ik9gskIdyTMAxiYGsxsnoRJKmApalglcWp5rXJ1tYpt7aZyRcpyof5O8lHzFrl3Fxj2+0iWuzRySuiVrnjhGe000V1tCOmJs
        JWWlE2fcCmr/Cm7/Cm//DGv/MWP1ZVilmk1Mxj0B1ioAzxoAsw0QlwE5iQBLhgBOWJ9oWp5rYJx6Zp2Rb5yqfZK+k3vIrlrL
        xjrE1CGyzxeXviBtojRGfkozWllBO2FtImWoEGjiCmv/Cm//CnD/C2z/MmP1Z1iinkxHyjwA1igA0hgAtAoLlgA0hgBJgwBM
        """

    static let rawPut = """
        0a2u0ayx0Km60KrRz6nmzaDoy4vHzm+Cz1M2xjsAqisAfi1CVDiWOz3dPDL3XR7hjQa2uwCS1ACP1wCl0wDEvgzimifzbUT6
        QmD5JnjrH4PPIn+rLHGDPGJfRltER1o+z6mzz6i0zqa8zqfRzKflyp/mx4rFynCCy1Q4wzwAqC4AfzFGVzyYP0HcQjj1YSTg
        jg21uQCR0QCN1wCh0wDAvg/cnCntcET2Rl/3KXXrIYDQI3urL26CP2BdR1lCSFc8yJfHyJfHxZfKwpnVvpveuZbZtoe5uHF/
        u1pCtkgWoz4dhkVXaVGhVlndWVHxcj/ZlSuvtRmKyQ+C0w6P0RWnwyDBpzLTgkfkXVrvPmrrMHDSMmurPV99SlNSUE0zUUsr
        wYHvwIHuuoLmsoXiqYfaoYbJnH2nnG54oF5MoVMymlM9j2BvgnKufH7ggXvtj2zToFioskSCwTdzzjF21DGGzzWavzywpEfL
        hlHia1npWFnUVFGoWEV0XDo/XTMZXDEPuGj/t2n/rmv/oW/sk3PTh3W2gXSUgGxyg2RZimJOkWtfmH+KnpW9pqXjq6fnrZvL
        rYihrnN4uGJhxldb1FFh10xw1UiJxkevsUnUm0jnh0DWezanditqcCAraxsAaRkAq0v/qUz/nlP/j1zqfWXFcG+ianeEaXZy
        bnRseXhwjIaCop2jt7PIx8Pfzcfcwr7Asa6XpZpwp4lTt35Ay3Y712xE11xg10+Ty0PIujnnqSvcmyGqjh1kgxgdehQAeBMA
        lyv/lS7/jDzvfVDPbWarYXyNX457YJV7aJaGd5qWjaamqbS6xMLN1svS18zHw8aup7qNka1qjaNImqArrp8XwZYayX87x2J6
        wEe+ti3rqx7noh2zmSVokS0ZizAAijAAgQ3GgBTDeyy2c06ganWIZZp5Zrh6bMWJdcehhMW3l8XDr8LIxLzHz7W9yq+qs6qV
        laZ8fKVhcqc/eLQXh8ABlL8AmqYcmHtqlEu9jyb2jxj4kibEl0J0ml4jnG4AnXEAbgB0bgB0biJybVRsbIppbr1tduR/gPSa
        i/S4lurOpNvWscXQuqy+u5Wor4aRmYF/foRwZ45dWp88WbwOYNcAZuIAZsoMYJRiWlS/WSX/Yxz/dTnUiWiDnJgzqLMEqrgA
        YwApYwAsZiA4aFxFa51Vcdlsff+Ljf+sm//Jp/vcreLfr8DRrJ23oH2ajmmCemN2ZmhxU3hkRpNIQr0bReUAR/kBQucROKxi
        L2S/LS//OSr/VE/bdYqPk8NFp+Qeq+sVZQACZQAHZCcfYWQ7XqZZYeF6bf+dg/+8mf/Tqujfr8/gqbTQm5m4iIKdcXCLXmeI
        TGeJP3OCN45pOrpAP+caQ/8OPfUkL8BmIn61HUvxIkT6OGTUWpmWfMtZkuk3l+8xdwsQdREXazU0WmpVSaR4QdSbSuy5ZeTL
        h8vTobDWqqHWoZ7OjZ7CdZ62XZewSYi0OXy5MXq2MoyeQLF3U9pQYfU6WvFCQM1tKJ2mHnXRHmjYJXe+O5STVbBqZ79Ra8JN
        jyk+iy5Ed0lbVnF9N5yhKL3BKcTVRazUb4fKlGvCoWvCl4THgKfNZsLUTsjbOrXlLZnsKYbpMorTUKOxdcSLjtxwh+BpZdJ5
        OrmWIaCtH46wIIaiJ4SONIN6PIBuPn9qpUlqoExuhVyCWXihMJXCH6fcHqDiM3vSYE+4iDWklkCminG3cK/OVODmQO/4L9j/
        JrD/J43/OYT1YZHdkajAsL2lqsiSg8yLT8qLKL+OIKmNII6KIXKJJlmJKEiHKEOHsWKHrGSLkW6ZZoGyPJTLJZ3bJI/WOWi7
        YTyYhSWAjDaBem6ZXLO9QOvfMfv1KeH9KLP+MIn5RnjybH3plY3cr6DLqK61hb2gVMeOLsaAIrF6IZB/JWmLK0eYLi6eLymg
        sm6cr2+dm3ijfYewXZe7R5+/Q5SxVnWRclNuhkBWgU9aZ392SLmfMOXDKO7WK9LWN6bMSH3CXWnCdWvJiXfSkojTiJXKbKS1
        SrGeMbOMKqWEL4qKPWqWTkyjVjmpWTWsrXKpq3Soo32lloykiZyhfaaXeKOBf5FiintEi28weXg1WZZTObt7KNSdJdGpMbad
        S5CIZm16dVuBeFyZc2e3aXTPXH7US4jIPJC0NZKhPIyYT36baW2hhFyplVKsmFCtonevonmspIKiqZCXraCJrqx3qq9dqKhB
        op0plJQZeJYdU6Q5NLRaJbt1JrB8OJdoW3lNel8/g1BQclF3WFulQWXMNmveMm7VNW/BQW+rWG+gd2yfl2mjtmamy2Wn0GSn
        koKslYOpnYqfq5aRuqGCw6pvxK1XwKhAtZ8soZgegpUcXJosO6BCKqBWKZRaO4BKXWs3eVgyek1NYE19P1OyKVrbJVzqLFrY
        P1i4W1aYfFaJm1iIt1qQz1yY112b112bgouehYydjpGXnpmRrqGIu6V8waJrw5hbvotLr4A/lHs2cn43UYQ9OYZFMoBLPXRJ
        UmZIY1lTX1JzR1KiLVfPIFruI1jvNVTOVE+geUp0m0dfsUViv0VyykWB1EWI10WJcpOMdJOMfJWNiZqSlp+Vo56Ur5ONu4GE
        wWx3vVxqqlVcjltMbmZBUXA/P3JJPG1YQmZtRV+IPVurLl3TIGD0H2H/KFzvR1a+b06AmEVKtDwtvTU1uy9Ntixmtyhxtydz
        ZJl5Zph7bZiEdJuSfZ2iipesm4WwsWqrw0+jyTqUwDF/qTtjiktJalw8TWZJPWhpNGeSLGW7JGXhHWj/GWr/HWj/MGLvWVmu
        iU9is0IfyjMAxycAtBwqoBNNlwtdlgpfWp5uXJ1wYpt+aJyScJyofpO6k3zDrl3Dxj290yauzh2UuiZunTlKek03V1tEPWJu
        LGWkIWfYG2r/GG7/GG//Gmv/M2PwZFikmk1Qxz0A1ysA0BsAtA0QlwE7iABOhgBRWJ9rWZ5uX5x8ZZ2Sbpyqe5K9knvGrVrJ
        xzvC1SGy0BiYviBwoTVKfko2WllDPWFvKmWnIGjeGmv/GG//GHD/GWz/M2PwZliinkxLyzwA1ykA0xkAtAsHlQA3hQBLgwBP
        """

    /// Mateusz 2026-12-05 09:08 UTC: "Przeliczenie barw - zróbmy też na
    /// telefonie … Musimy przepisać szukanie karty i korektę koloru na
    /// telefon." The sensor's light is put in a chart's colours, lit as he
    /// chooses, and the phone's picture put through the way it learns, as
    /// the server would (within a level of the server's floats).
    func testAChartReadInTheSensorsLightIsPutAsTheServerPutsIt() throws {
        let light = try Self.held(Self.rawLight)
        XCTAssertEqual(light.count, 12 * 16 * 3 * 4)
        let floats = light.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        let chart = ScanCore.RawChart(
            corners: [[0, 0], [1, 0], [1, 1], [0, 1]], matrix: Self.rawMatrix, left: 0.01, used: 24
        )
        var trued = [UInt8](repeating: 0, count: 12 * 16 * 3)
        try floats.withUnsafeBufferPointer { from in
            try trued.withUnsafeMutableBufferPointer { into in
                try ScanCore.rawTrue(from.baseAddress!, rows: 12, columns: 16, channels: 3, by: chart, into: into.baseAddress!)
            }
        }
        try Self.near(trued, [UInt8](Self.held(Self.rawTrued)), "true")

        // Four channels (as Core Image draws them) are the same light.
        var four = [Float](repeating: 1, count: 12 * 16 * 4)
        for n in 0 ..< 12 * 16 { for c in 0 ..< 3 { four[n * 4 + c] = floats[n * 3 + c] } }
        var again = [UInt8](repeating: 0, count: trued.count)
        try four.withUnsafeBufferPointer { from in
            try again.withUnsafeMutableBufferPointer { into in
                try ScanCore.rawTrue(from.baseAddress!, rows: 12, columns: 16, channels: 4, by: chart, into: into.baseAddress!)
            }
        }
        XCTAssertEqual(again, trued)

        var lit = trued
        try ScanCore.bright(&lit, rows: 12, columns: 16, bright: Self.rawBright)
        try Self.near(lit, [UInt8](Self.held(Self.rawLit)), "bright")
        XCTAssertNotEqual(lit, trued)
        // Below the chart's light: deeper dark tones, nothing lighter.
        var deep = trued
        try ScanCore.bright(&deep, rows: 12, columns: 16, bright: Self.rawDeepAt)
        try Self.near(deep, [UInt8](Self.held(Self.rawDeep)), "deep")
        XCTAssertTrue(zip(deep, trued).allSatisfy { Int($0) <= Int($1) + 1 })
        XCTAssertNotEqual(deep, trued)

        let picture = try [UInt8](Self.held(Self.rawPicture)), truth = try [UInt8](Self.held(Self.rawTruth))
        let table = try ScanCore.rawLearn(picture: picture, truth: truth, rows: 24, columns: 32)
        XCTAssertEqual(table.count, ScanCore.rawTableCount)
        let at = try folder().appendingPathComponent("side.npy")
        try (ScanPicture.head(rows: 24, columns: 32) + Data(picture)).write(to: at)
        try ScanCore.rawThrough(at, by: table)
        let made = try Data(contentsOf: at)
        let shape = try XCTUnwrap(ScanPicture.shape(of: made))
        try Self.near([UInt8](made.suffix(from: made.startIndex + shape.from)), [UInt8](Self.held(Self.rawPut)), "through")
        // A way cut short puts nothing.
        XCTAssertThrowsError(try ScanCore.rawThrough(at, by: Array(table.prefix(100))))
    }

    /// The server is told the chart the phone read with the way for the
    /// side photographs, as `rawchart.RawChart` and `own_works` read them.
    func testTheServerIsToldTheChartThePhoneRead() throws {
        let chart = ScanCore.RawChart(
            corners: [[0.1, 0.2], [0.3, 0.2], [0.3, 0.4], [0.1, 0.4]], matrix: Self.rawMatrix, left: 0.012, used: 23
        )
        let made = PhoneChart.Made(
            file: Data(), shown: UIImage(), chart: chart, table: [0.123456789, 1], seconds: 1
        )
        let told = try XCTUnwrap(JSONSerialization.jsonObject(with: made.told) as? [String: Any])
        XCTAssertEqual(told["used"] as? Int, 23)
        XCTAssertEqual(told["left"] as? Double, 0.012)
        XCTAssertEqual((told["matrix"] as? [[Double]])?.count, 3)
        XCTAssertEqual((told["matrix"] as? [[Double]])?[1], [-1.2, 8.8, -1.4, -0.015])
        XCTAssertEqual((told["corners"] as? [[Double]])?[2], [0.3, 0.4])
        XCTAssertEqual(told["table"] as? [Double], [0.12346, 1])
    }

    /// A camera's table of its lens and what `lens.like` says of it (held
    /// by `tests/test_scan_core.py`): the bend is chosen on the phone.
    static let chosenTable: [Double] = [-0.0, -0.000149, -0.000597, -0.001344, -0.002389, -0.003733, -0.005375, -0.007316, -0.009556, -0.012094, -0.014931, -0.018066, -0.0215, -0.025233, -0.029264, -0.033594]
    static let chosenCentre: [Double] = [0.51, 0.49]
    static let chosenLike = -0.0323254031210486

    func testTheLensBendIsChosenAsTheServerChoosesIt() throws {
        let own = OwnBend(table: Self.chosenTable, centre: Self.chosenCentre)
        XCTAssertEqual(OwnLensChoice.like(own), Self.chosenLike, accuracy: 1e-9)
        // Further from the measurement than it may be: the measurement.
        XCTAssertEqual(OwnLensChoice.chosen(-0.023, table: Self.chosenTable, centre: Self.chosenCentre), OwnBend(k1: -0.023))
        XCTAssertEqual(
            OwnLensChoice.chosen(-0.031, table: Self.chosenTable, centre: Self.chosenCentre)?.table, Self.chosenTable
        )
        XCTAssertNil(OwnLensChoice.chosen(nil, table: Self.chosenTable, centre: Self.chosenCentre))
        var said = OwnLensSaid(
            model: "iPhone 18 Pro Max", lens: "iPhone 18 Pro Max back triple camera 6.93mm f/1.48", film: 24,
            width: 8064, height: 6048
        )
        XCTAssertEqual(OwnLensChoice.bend(said), OwnBend(k1: -0.023))
        said.zoom = 2
        XCTAssertNil(OwnLensChoice.bend(said))
        said.zoom = 1
        // Held on its side.
        (said.width, said.height) = (6048, 8064)
        XCTAssertEqual(OwnLensChoice.bend(said), OwnBend(k1: -0.023))
        // Cut square: not the sensor's whole picture.
        said.width = 8064
        XCTAssertNil(OwnLensChoice.bend(said))
        said.width = 6048
        said.model = "iPhone 16 Pro Max"
        XCTAssertNil(OwnLensChoice.bend(said))
    }

    /// The white balance he set where no chart was beside the work, put in
    /// on the phone as the server's `balance.apply` puts it (the scan made
    /// whole there, `OwnFinish`; held by `tests/test_scan_core.py`).
    static let balanceAt = 0.45
    static let balanceLevels: [Int] = [0, 1, 2, 4, 5, 6, 7, 8, 10, 11, 12, 13, 14, 15, 16, 17, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 122, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145, 146, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 174, 175, 176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 187, 188, 189, 190, 191, 192, 193, 194, 195, 196, 197, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 238, 239, 240, 241, 242, 243, 244, 245, 246, 247, 248, 249, 251, 252, 253, 254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176, 177, 178, 179, 180, 181, 181, 182, 183, 184, 185, 186, 187, 188, 189, 190, 191, 192, 193, 194, 195, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239, 240, 241, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 0, 1, 1, 2, 3, 3, 4, 5, 5, 6, 7, 7, 8, 9, 10, 10, 11, 12, 13, 14, 15, 16, 16, 17, 18, 19, 20, 21, 21, 22, 23, 24, 25, 26, 27, 27, 28, 29, 30, 31, 32, 32, 33, 34, 35, 36, 37, 38, 38, 39, 40, 41, 42, 43, 43, 44, 45, 46, 47, 48, 49, 49, 50, 51, 52, 53, 54, 54, 55, 56, 57, 58, 59, 59, 60, 61, 62, 63, 64, 65, 65, 66, 67, 68, 69, 70, 70, 71, 72, 73, 74, 75, 76, 76, 77, 78, 79, 80, 81, 81, 82, 83, 84, 85, 86, 87, 87, 88, 89, 90, 91, 92, 92, 93, 94, 95, 96, 97, 98, 98, 99, 100, 101, 102, 103, 103, 104, 105, 106, 107, 108, 108, 109, 110, 111, 112, 113, 114, 114, 115, 116, 117, 118, 119, 119, 120, 121, 122, 123, 124, 125, 125, 126, 127, 128, 129, 130, 130, 131, 132, 133, 134, 135, 136, 136, 137, 138, 139, 140, 141, 141, 142, 143, 144, 145, 146, 147, 147, 148, 149, 150, 151, 152, 152, 153, 154, 155, 156, 157, 157, 158, 159, 160, 161, 162, 163, 163, 164, 165, 166, 167, 168, 168, 169, 170, 171, 172, 173, 174, 174, 175, 176, 177, 178, 179, 179, 180, 181, 182, 183, 184, 185, 185, 186, 187, 188, 189, 190, 190, 191, 192, 193, 194, 195, 196, 196, 197, 198, 199, 200, 201, 201, 202, 203, 204, 205, 206, 206, 207, 208, 209, 210, 211, 212, 212, 213]

    func testTheWhiteBalanceIsPutInAsTheServerPutsIt() throws {
        let got = OwnBalance.levels(Self.balanceAt).map(Int.init)
        XCTAssertEqual(got.count, Self.balanceLevels.count)
        XCTAssertLessThanOrEqual(zip(got, Self.balanceLevels).map { abs($0 - $1) }.max() ?? 0, 1)
        var pixels: [UInt8] = [10, 128, 200, 255, 64, 0]
        OwnBalance.apply(&pixels, balance: Self.balanceAt)
        let want = [10, 256 + 128, 512 + 200, 255, 256 + 64, 512].map { UInt8(Self.balanceLevels[$0]) }
        try Self.near(pixels, want, "balance")
        var none: [UInt8] = [10, 128, 200]
        OwnBalance.apply(&none, balance: 0)
        XCTAssertEqual(none, [10, 128, 200])
    }

    /// The scan made whole: a scan with nothing more to do goes as it is;
    /// a photograph is drawn anew at its own size, in the balance he set.
    func testTheScanMadeWholeIsOnePictureOfItsSize() throws {
        let pixels = Data((0 ..< 8 * 6 * 3).map { UInt8($0 % 251) })
        let jpeg = try XCTUnwrap(PhoneScan.jpeg(pixels: pixels, rows: 6, columns: 8))
        let same = try XCTUnwrap(
            OwnFinish.make(first: Data(), merged: jpeg, mergedStraight: nil, bend: nil, balance: 0, bright: nil)
        )
        XCTAssertEqual(same.file, jpeg)
        let warmer = try XCTUnwrap(
            OwnFinish.make(first: jpeg, merged: nil, mergedStraight: nil, bend: nil, balance: 0.45, bright: 0.5)
        )
        XCTAssertNil(warmer.straight)
        XCTAssertFalse(warmer.evened)
        XCTAssertNotEqual(warmer.file, jpeg)
        let size = try XCTUnwrap(PhoneScan.size(of: warmer.file))
        XCTAssertEqual(size.columns, 8)
        XCTAssertEqual(size.rows, 6)
        // The room's light taken out of a scan that had nothing else to do.
        let light = ScanCore.Even(
            light: [0, -0.4, 0, 0, 0, 0], red: [0, 0, 0], blue: [0, 0, 0], at: [0.5, 0.5], left: 0.01, sides: 4,
            spread: 1.5
        )
        let even = try XCTUnwrap(
            OwnFinish.make(
                first: Data(), merged: jpeg, mergedStraight: nil, bend: nil, balance: 0, bright: nil, even: light
            )
        )
        XCTAssertTrue(even.evened)
        XCTAssertNotEqual(even.file, jpeg)
    }

    /// One JPEG of a scan (Mateusz 2026-12-06 09:16 UTC: "Jeden zapis
    /// JPEG… Zależy mi na jakości"): where the phone kept a picture pixel
    /// for pixel between the scan's steps, the finished scan is made of
    /// that, never of the JPEG beside it.
    func testTheFinishedScanIsMadeOfThePixelsKept() throws {
        let rows = 16, columns = 24
        let dark = Data(repeating: 20, count: rows * columns * 3)
        let light = Data(repeating: 200, count: rows * columns * 3)
        let jpeg = try XCTUnwrap(PhoneScan.jpeg(pixels: dark, rows: rows, columns: columns))
        let kept = try XCTUnwrap(OwnScanFile.keeping(pixels: light, rows: rows, columns: columns))
        let read = try XCTUnwrap(kept.pixels())
        XCTAssertEqual(read.rows, rows)
        XCTAssertEqual(read.columns, columns)
        XCTAssertEqual(Data(read.pixels), light)
        XCTAssertNil(OwnScanFile.keeping(pixels: light, rows: rows, columns: columns + 1))

        func level(_ file: Data) throws -> Double {
            let size = try XCTUnwrap(PhoneScan.size(of: file))
            XCTAssertEqual(size.columns, columns)
            XCTAssertEqual(size.rows, rows)
            let pixels = try XCTUnwrap(PhoneScan.pixels(of: file, columns: columns, rows: rows))
            return Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count)
        }
        // The merge's picture kept: the scan is of it, written the once.
        let merged = try XCTUnwrap(
            OwnFinish.make(
                first: Data(), merged: jpeg, mergedStraight: nil, bend: nil, balance: 0, bright: nil,
                mergedWhole: kept
            )
        )
        XCTAssertNotEqual(merged.file, jpeg)
        XCTAssertEqual(try level(merged.file), 200, accuracy: 2)
        // The one photograph (no merge): the chart's colours' picture kept.
        let single = try XCTUnwrap(
            OwnFinish.make(
                first: jpeg, merged: nil, mergedStraight: nil, bend: nil, balance: 0, bright: nil, firstWhole: kept
            )
        )
        XCTAssertEqual(try level(single.file), 200, accuracy: 2)
        // (And the first's is not what a merged scan is made of.)
        let other = try XCTUnwrap(
            OwnFinish.make(
                first: Data(), merged: jpeg, mergedStraight: nil, bend: nil, balance: 0, bright: nil,
                firstWhole: kept
            )
        )
        XCTAssertEqual(other.file, jpeg)

        // The merge reads the first photograph's kept pixels in its file's place.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kept-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = try PhoneScan.read(first: jpeg, sides: [], into: folder, whole: kept.at)
        XCTAssertEqual(scan.rows, rows)
        XCTAssertEqual(scan.columns, columns)
        let first = try Data(contentsOf: scan.first)
        let shape = try XCTUnwrap(ScanPicture.shape(of: first))
        XCTAssertEqual(first[(first.startIndex + shape.from)...].first, 200)
        // Gone with the last that holds it.
        var held: OwnScanFile? = try XCTUnwrap(OwnScanFile.keeping(pixels: dark, rows: rows, columns: columns))
        let at = try XCTUnwrap(held?.at)
        XCTAssertTrue(FileManager.default.fileExists(atPath: at.path))
        held = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: at.path))
    }

    /// What `evenness.find` and `apply` make of the wall drawn below (the
    /// server's `tests/test_scan_core.py` draws the same and holds these).
    static let evenLight: [Double] = [-1.001584, -0.659906, -0.878311, -0.094225, -0.244783, -0.165179]
    static let evenRed: [Double] = [0.027548, 0.00769, 0.010199]
    static let evenBlue: [Double] = [-0.056085, -0.015943, -0.021139]
    static let evenSpread = 2.158
    static let evenSums: [Int] = [458679, 433058, 408182]
    /// And of the work with a mount drawn below, on a dark wall in
    /// another light: the mount tells, not the wall.
    static let evenMountLight: [Double] = [-0.976403, -0.804359, -0.540352, -0.133037, -0.181285, -0.05003]
    static let evenMountSpread = 1.959
    static let evenMountSums: [Int] = [5906961, 5572748, 5296965]

    /// His cows of 2026-12-05 (19:13 UTC: "Szczególną uwagę zwróć na
    /// dzieło za szkłem (krowy)"): a white mount under glass in a deep
    /// frame on a dark wall, which lay in the frame's shade and said the
    /// light fell three times across the work. Where a work has a plain
    /// light border, that tells the light (`evenness._by_border`).
    func testAWorksOwnMountTellsTheLightAndNotTheWall() throws {
        let rows = 320, columns = 240
        var pixels = [UInt8](repeating: 0, count: rows * columns * 3)
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                let at = (y * columns + x) * 3
                if (72 ..< 168).contains(x), (92 ..< 228).contains(y) {
                    pixels[at] = UInt8(40 + (x * 7 + y * 3) % 120)
                    pixels[at + 1] = UInt8(30 + (x * 5 + y * 11) % 90)
                    pixels[at + 2] = UInt8(20 + (x * 13 + y * 7) % 70)
                } else if (60 ..< 180).contains(x), (80 ..< 240).contains(y) {
                    let mount = 215 - x / 4 - y / 8
                    pixels[at] = UInt8(mount)
                    pixels[at + 1] = UInt8(mount - 1)
                    pixels[at + 2] = UInt8(mount - 3)
                } else {
                    let wall = 120 - x / 4 - y / 6
                    pixels[at] = UInt8(wall)
                    pixels[at + 1] = UInt8(wall)
                    pixels[at + 2] = UInt8(wall)
                }
            }
        }
        let work: [[Double]] = [[0.25, 0.25], [0.75, 0.25], [0.75, 0.75], [0.25, 0.75]]
        let found = try ScanCore.evenField(
            in: pixels, rows: rows, columns: columns, work: work, surround: nil, chart: nil
        )
        let field = try XCTUnwrap(found)
        XCTAssertTrue(field.border)
        XCTAssertEqual(field.sides, 4)
        for (one, held) in zip(field.light, Self.evenMountLight) { XCTAssertEqual(one, held, accuracy: 3e-6) }
        XCTAssertEqual(field.spread, Self.evenMountSpread, accuracy: 0.002)
        XCTAssertEqual(field.told["border"] as? Bool, true)

        var made = pixels
        try ScanCore.even(&made, rows: rows, columns: columns, by: field)
        var sums = [0, 0, 0]
        for n in 0 ..< rows * columns {
            for c in 0 ..< 3 { sums[c] += Int(made[n * 3 + c]) }
        }
        for c in 0 ..< 3 { XCTAssertEqual(Double(sums[c]), Double(Self.evenMountSums[c]), accuracy: 600, "channel \(c)") }
        // The mount's lightest and darkest corners are as light as each other now.
        let top = Int(made[(84 * columns + 64) * 3 + 1]), foot = Int(made[(235 * columns + 175) * 3 + 1])
        XCTAssertEqual(Int(pixels[(84 * columns + 64) * 3 + 1]) - Int(pixels[(235 * columns + 175) * 3 + 1]), 46)
        XCTAssertLessThanOrEqual(abs(top - foot), 3)
    }

    /// What `evenness.by_light` makes of the wall drawn below, lit past a
    /// picture's white on the left (`tests/test_scan_core.py`).
    static let evenLitLight: [Double] = [0.185392, -1.353163, -0.463228, -0.857056, -0.57131, -0.065925]
    static let evenLitRed: [Double] = [0.007649, 0.009805, 0.003201]
    static let evenLitBlue: [Double] = [-0.015509, -0.020106, -0.006571]
    static let evenLitSpread = 2.48

    /// Mateusz 2026-12-08 17:23 UTC, of his Girl with a Pearl scanned
    /// under a lamp from the left and left as it was lit: "Spróbuj
    /// zadziałać w obydwu sytuacjach". The table left of the canvas was
    /// lighter than the chart's white, a picture shows nothing past its
    /// white, and so its wall told nothing; in the photograph's light as
    /// it was the same wall tells it (`evenness.by_light`).
    func testAWallLitPastThePicturesWhiteTellsTheLightInThePhotographsOwnLight() throws {
        let rows = 64, columns = 48
        var light = [Float](repeating: 0, count: rows * columns * 3)
        var pixels = [UInt8](repeating: 0, count: rows * columns * 3)
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                let at = (y * columns + x) * 3
                if (12 ..< 36).contains(x), (16 ..< 48).contains(y) {
                    light[at] = Float(40 + (x * 7 + y * 3) % 120) / 256
                    light[at + 1] = Float(30 + (x * 5 + y * 11) % 90) / 256
                    light[at + 2] = Float(20 + (x * 13 + y * 7) % 70) / 256
                } else {
                    let wall = 60 + 8 * (columns - 1 - x) + 2 * (rows - 1 - y)
                    light[at] = Float(wall) / 256
                    light[at + 1] = Float(wall - 2) / 256
                    light[at + 2] = Float(wall - 6) / 256
                }
                // As a picture shows it: nothing past its white.
                for c in 0 ..< 3 {
                    let v = Double(min(max(light[at + c], 0), 1))
                    let coded = v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
                    pixels[at + c] = UInt8((coded * 255).rounded())
                }
            }
        }
        // (The wall at the top left is more than twice a picture's white.)
        XCTAssertGreaterThan(light[1], 2)
        XCTAssertEqual(pixels[1], 255)
        let work: [[Double]] = [[0.25, 0.25], [0.75, 0.25], [0.75, 0.75], [0.25, 0.75]]
        XCTAssertNil(try ScanCore.evenField(in: pixels, rows: rows, columns: columns, work: work, surround: nil, chart: nil))
        let picture = UIImage(cgImage: try XCTUnwrap(PhoneChart.image(Data(pixels), rows: rows, columns: columns)))
        XCTAssertNil(OwnEven.twice(in: picture, work: work, surround: nil, chart: nil).field)

        let found = try ScanCore.evenField(
            light: light, rows: rows, columns: columns, work: work, surround: nil, chart: nil
        )
        let field = try XCTUnwrap(found)
        let mine = field.light + field.red + field.blue
        for (one, held) in zip(mine, Self.evenLitLight + Self.evenLitRed + Self.evenLitBlue) {
            XCTAssertEqual(one, held, accuracy: 3e-6)
        }
        XCTAssertEqual(field.at, [0.5, 0.5])
        XCTAssertEqual(field.sides, 4)
        XCTAssertFalse(field.border)
        XCTAssertEqual(field.spread, Self.evenLitSpread, accuracy: 0.002)
        XCTAssertTrue(OwnEven.uneven(field))

        // Read twice, as a wall is (`evenness.twice_by_light`).
        let lit = PhoneChart.Lit(pixels: light, rows: rows, columns: columns)
        let twice = OwnEven.twice(light: lit, work: work, surround: nil, chart: nil)
        XCTAssertEqual(twice.field, field)
        XCTAssertTrue(twice.sure)
        // No wall about the work tells nothing, here as in a picture.
        let whole: [[Double]] = [[0, 0], [1, 0], [1, 1], [0, 1]]
        XCTAssertNil(try ScanCore.evenField(light: light, rows: rows, columns: columns, work: whole, surround: nil, chart: nil))
        XCTAssertNil(OwnEven.twice(light: lit, work: whole, surround: nil, chart: nil).field)
        XCTAssertThrowsError(try ScanCore.evenField(light: light, rows: rows, columns: columns, work: [], surround: nil, chart: nil))
        XCTAssertThrowsError(try ScanCore.evenField(light: [0, 0, 0], rows: rows, columns: columns, work: work, surround: nil, chart: nil))

        // The light a chart's matrix makes of the sensor's is not cut
        // off at white (`rawchart.true` without its `within`).
        let matrix: [Double] = [20, -2, -1, -0.01, 0.5, 25, -1, -0.02, 0.25, 1, 36, -0.03]
        let sensor: [Float] = [0.05, 0.04, 0.03, 1, 0.01, 0.02, 0.06, 1]
        let made = try XCTUnwrap(PhoneChart.lit(sensor, rows: 1, columns: 2, channels: 4, by: matrix))
        XCTAssertEqual(made.rows, 1)
        XCTAssertEqual(made.columns, 2)
        let wanted: [Float] = [0.88, 0.975, 1.1025, 0.09, 0.425, 2.1525]
        for (one, held) in zip(made.pixels, wanted) { XCTAssertEqual(one, held, accuracy: 1e-5) }
        XCTAssertNil(PhoneChart.lit(sensor, rows: 1, columns: 2, channels: 4, by: [1, 0, 0]))
        XCTAssertNil(PhoneChart.lit(sensor, rows: 2, columns: 2, channels: 4, by: matrix))
    }

    /// Mateusz 2026-12-05 17:21 UTC, of the trial on his forest: "Próba
    /// którą pokazałeś wygląda super". The room's light is told by the
    /// wall about the work and taken out as the server's `evenness` does:
    /// a wall lighter at the top left, a work in its middle.
    func testTheRoomsLightIsToldByTheWallAndTakenOutAsTheServerDoes() throws {
        let rows = 64, columns = 48
        var pixels = [UInt8](repeating: 0, count: rows * columns * 3)
        for y in 0 ..< rows {
            for x in 0 ..< columns {
                let at = (y * columns + x) * 3
                if (12 ..< 36).contains(x), (16 ..< 48).contains(y) {
                    pixels[at] = UInt8(40 + (x * 7 + y * 3) % 120)
                    pixels[at + 1] = UInt8(30 + (x * 5 + y * 11) % 90)
                    pixels[at + 2] = UInt8(20 + (x * 13 + y * 7) % 70)
                } else {
                    let wall = 220 - x - y
                    pixels[at] = UInt8(wall)
                    pixels[at + 1] = UInt8(wall - 2)
                    pixels[at + 2] = UInt8(wall - 6)
                }
            }
        }
        let work: [[Double]] = [[0.25, 0.25], [0.75, 0.25], [0.75, 0.75], [0.25, 0.75]]
        let found = try ScanCore.evenField(
            in: pixels, rows: rows, columns: columns, work: work, surround: nil, chart: nil
        )
        let field = try XCTUnwrap(found)
        XCTAssertEqual(field.light.count, 6)
        XCTAssertEqual(field.red.count, 3)
        XCTAssertEqual(field.blue.count, 3)
        let mine = field.light + field.red + field.blue
        for (one, held) in zip(mine, Self.evenLight + Self.evenRed + Self.evenBlue) {
            XCTAssertEqual(one, held, accuracy: 3e-6)
        }
        XCTAssertEqual(field.at, [0.5, 0.5])
        XCTAssertEqual(field.sides, 4)
        XCTAssertFalse(field.border)
        XCTAssertEqual(field.spread, Self.evenSpread, accuracy: 0.002)
        XCTAssertTrue(OwnEven.uneven(field))
        XCTAssertFalse(OwnEven.uneven(nil))

        var made = pixels
        try ScanCore.even(&made, rows: rows, columns: columns, by: field)
        var sums = [0, 0, 0]
        for n in 0 ..< rows * columns {
            for c in 0 ..< 3 { sums[c] += Int(made[n * 3 + c]) }
        }
        for c in 0 ..< 3 { XCTAssertEqual(Double(sums[c]), Double(Self.evenSums[c]), accuracy: 60, "channel \(c)") }
        // The wall's lightest and darkest corners are as light as each other now.
        let top = Int(made[(2 * columns + 2) * 3 + 1]), foot = Int(made[(61 * columns + 45) * 3 + 1])
        XCTAssertEqual(Int(pixels[(2 * columns + 2) * 3 + 1]) - Int(pixels[(61 * columns + 45) * 3 + 1]), 102)
        XCTAssertLessThanOrEqual(abs(top - foot), 4)

        // No wall about the work tells nothing.
        let whole: [[Double]] = [[0, 0], [1, 0], [1, 1], [0, 1]]
        XCTAssertNil(try ScanCore.evenField(in: pixels, rows: rows, columns: columns, work: whole, surround: nil, chart: nil))
        XCTAssertThrowsError(try ScanCore.evenField(in: pixels, rows: rows, columns: columns, work: [], surround: nil, chart: nil))
        // A frame is gone by only where the work lies within it.
        XCTAssertNotNil(OwnEven.held([[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]], about: work))
        XCTAssertNil(OwnEven.held([[0.4, 0.4], [0.6, 0.4], [0.6, 0.6], [0.4, 0.6]], about: work))
        XCTAssertNil(OwnEven.held(nil, about: work))
    }

    /// What `evenness.by_lamp` says of the pair drawn below (the server's
    /// `tests/test_scan_core.py` draws the same and holds these).
    static let lampLight: [Double] = [-2.284356, -0.505035, 0.358463, 0.0, 0.0, 0.0]
    static let lampSpread = 1.656
    /// How far apart `evenLight` and `lampLight` are across the work of
    /// the wall's fixture (`evenness.apart`; the server's test holds it).
    static let evenApart = 1.461441

    /// Mateusz 2026-12-06 09:58 UTC: "Zastanów się jak możemy wyrównywać
    /// światło dla dzieł które nie wiszą na jednolitej ścianie"; 10:02:
    /// "Spróbujmy 2". Where no wall tells the room's light, the scan's
    /// pair does: a work of blocks on a wall in light that leans,
    /// photographed from the front and twice from 28° beside it, without
    /// a lamp at the lens and with one.
    func testThePhonesLampTellsTheRoomsLightWhereNoWallDoes() throws {
        func paint(_ x: Double, _ y: Double) -> Double {
            guard x >= 0.2, x < 0.8, y >= 0.3, y < 1.05 else { return 0.7 }
            let i = Int(floor(x * 40)), j = Int(floor(y * 40))
            let block: Int = (i * 73 + j * 151 + i * j * 7) % 97
            let share: Double = Double(block) / 97
            return 0.08 + 0.5 * share
        }
        func room(_ x: Double, _ y: Double) -> Double {
            let across: Double = -0.5 * (x - 0.5), down: Double = 0.35 * (y * 0.75 - 0.5)
            return exp(across + down)
        }
        let rows = 640, columns = 480
        var pixels = [UInt8](repeating: 0, count: rows * columns * 3)
        for py in 0 ..< rows {
            for px in 0 ..< columns {
                let x = (Double(px) + 0.5) / 480, y = (Double(py) + 0.5) / 480
                let light: Double = min(1, 0.6 * paint(x, y) * room(x, y))
                let curved: Double = 1.055 * pow(light, 1 / 2.4) - 0.055
                let coded: Double = light <= 0.0031308 ? light * 12.92 : curved
                let byte = UInt8((255 * coded).rounded(.toNearestOrEven))
                for c in 0 ..< 3 { pixels[(py * columns + px) * 3 + c] = byte }
            }
        }

        let pairRows = 768, pairColumns = 1024
        let focal = 24 / 43.27
        let length = focal * Double(pairColumns * pairColumns + pairRows * pairRows).squareRoot()
        let turn = 28.0 * Double.pi / 180
        let eye: (x: Double, y: Double, z: Double) = (0.5 + 1.25 * sin(turn), 640.0 / 480 / 2, -1.25 * cos(turn))
        // The lens looks at the work's middle: right (cos, 0, sin), up (0, 1, 0), ahead (-sin, 0, cos).
        func seen(_ u: Int, _ v: Int) -> (x: Double, y: Double, lamp: Double) {
            let a: Double = (Double(u) + 0.5 - 512) / length, b: Double = (Double(v) + 0.5 - 384) / length
            let long: Double = (a * a + b * b + 1).squareRoot()
            let ray: (Double, Double, Double) = (a / long, b / long, 1 / long)
            let across: Double = ray.0 * cos(turn) - ray.2 * sin(turn)
            let deep: Double = ray.0 * sin(turn) + ray.2 * cos(turn)
            let way: Double = -eye.z / deep
            return (eye.x + way * across, eye.y + way * ray.1, deep / (way * way))
        }
        let middle: Double = room(0.5, 640.0 / 480 / 2)
        let strong: Double = 2.0 * middle / seen(512, 384).lamp
        var bare = [Float](repeating: 0, count: pairRows * pairColumns)
        var lit = bare
        for v in 0 ..< pairRows {
            for u in 0 ..< pairColumns {
                let (x, y, lamp) = seen(u, v)
                let paper: Double = 0.3 * paint(x, y), here: Double = room(x, y)
                let both: Double = here + strong * lamp
                bare[v * pairColumns + u] = Float(paper * here)
                lit[v * pairColumns + u] = Float(paper * both / 3.0)
            }
        }
        let work = [[0.2, 0.225], [0.8, 0.225], [0.8, 0.7875], [0.2, 0.7875]]
        let found = try ScanCore.lampField(
            room: bare, lit: lit, pairRows: pairRows, pairColumns: pairColumns, scale: 3,
            in: pixels, rows: rows, columns: columns, work: work, chart: nil, focal: focal
        )
        let field = try XCTUnwrap(found)
        XCTAssertTrue(field.lamp)
        XCTAssertFalse(field.border)
        XCTAssertEqual(field.sides, 0)
        XCTAssertEqual(field.light.count, 6)
        for (one, held) in zip(field.light, Self.lampLight) { XCTAssertEqual(one, held, accuracy: 2e-3) }
        XCTAssertEqual(field.spread, Self.lampSpread, accuracy: 5e-3)
        XCTAssertEqual(field.red, [0, 0, 0])
        XCTAssertEqual(field.told["lamp"] as? Bool, true)
        XCTAssertTrue(OwnEven.uneven(field))

        // Beside a wall's word the lamp is a second witness
        // (`evenness.chosen`): further apart than `apartMost`, the one
        // that changes the scan less is gone by.
        var wall = ScanCore.Even(
            light: Self.evenLight, red: [0, 0, 0], blue: [0, 0, 0], at: [0.5, 0.5],
            left: 0.01, sides: 4, spread: Self.evenSpread
        )
        let lamp = ScanCore.Even(
            light: Self.lampLight, red: [0, 0, 0], blue: [0, 0, 0], at: [0.5, 0.5],
            left: 0.01, sides: 0, spread: Self.lampSpread, lamp: true
        )
        let square: [[Double]] = [[0.25, 0.25], [0.75, 0.25], [0.75, 0.75], [0.25, 0.75]]
        XCTAssertEqual(try XCTUnwrap(OwnEven.apart(wall, lamp, work: square)), Self.evenApart, accuracy: 1e-5)
        XCTAssertEqual(try XCTUnwrap(OwnEven.apart(wall, wall, work: square)), 1, accuracy: 1e-9)
        XCTAssertNil(OwnEven.apart(wall, lamp, work: []))
        XCTAssertEqual(OwnEven.chosen(wall, lamp: lamp, work: square), lamp)
        XCTAssertEqual(OwnEven.chosen(wall, lamp: nil, work: square), wall)
        XCTAssertEqual(OwnEven.chosen(nil, lamp: lamp, work: square), lamp)
        XCTAssertNil(OwnEven.chosen(nil, lamp: nil, work: square))
        // (The lamp says more than the wall: the wall's word stays.)
        var more = lamp
        more.spread = 2.5
        XCTAssertEqual(OwnEven.chosen(wall, lamp: more, work: square), wall)
        // (Near each other: the wall's.)
        var near = wall
        near.light[1] += 0.2
        near.lamp = true
        near.spread = 2.0
        XCTAssertEqual(OwnEven.chosen(wall, lamp: near, work: square), wall)
        // The wall read a second time from further out (`OwnEven.twice`):
        // far apart, the further ring's word and nothing sure; the same
        // from both, sure.
        var further = lamp
        further.lamp = false
        let unsure = OwnEven.settled(wall, further: further, work: square)
        XCTAssertEqual(unsure.field, further)
        XCTAssertFalse(unsure.sure)
        let sure = OwnEven.settled(wall, further: wall, work: square)
        XCTAssertEqual(sure.field, wall)
        XCTAssertTrue(sure.sure)
        // (A little apart: the wall's word as it was, not sure.)
        var nearby = wall
        nearby.light[2] += 0.6
        let off = try XCTUnwrap(OwnEven.apart(wall, nearby, work: square))
        XCTAssertTrue(off > OwnEven.ringSure && off <= OwnEven.ringDoubt)
        let doubted = OwnEven.settled(wall, further: nearby, work: square)
        XCTAssertEqual(doubted.field, wall)
        XCTAssertFalse(doubted.sure)
        XCTAssertFalse(OwnEven.settled(wall, further: nil, work: square).sure)
        XCTAssertNil(OwnEven.settled(nil, further: wall, work: square).field)
        let grown = OwnEven.grown(square, by: OwnEven.ringOut)
        XCTAssertEqual(grown[0][0], 0.235, accuracy: 1e-9)
        XCTAssertEqual(grown[2][1], 0.765, accuracy: 1e-9)
        // (A border's word is not doubted.)
        wall.border = true
        XCTAssertEqual(OwnEven.chosen(wall, lamp: lamp, work: square), wall)
        XCTAssertFalse(OwnEven.settled(wall, further: further, work: square).sure)
        XCTAssertEqual(OwnEven.settled(wall, further: further, work: square).field, wall)

        // A lamp that adds little beside the room tells nothing.
        let weak: [Float] = zip(bare, lit).map { (room: Float, lamp: Float) -> Float in
            let alone: Float = lamp * 3 - room
            return (room + 0.2 * alone) / 3
        }
        XCTAssertNil(try ScanCore.lampField(
            room: bare, lit: weak, pairRows: pairRows, pairColumns: pairColumns, scale: 3,
            in: pixels, rows: rows, columns: columns, work: work, chart: nil, focal: focal
        ))
        // A pair that is not of its size is no pair.
        XCTAssertThrowsError(try ScanCore.lampField(
            room: bare, lit: Array(lit.dropLast()), pairRows: pairRows, pairColumns: pairColumns, scale: 3,
            in: pixels, rows: rows, columns: columns, work: work, chart: nil, focal: focal
        ))
    }

    /// A pair's two photographs are at one measure by their times, their
    /// gains and what each DNG says of its own numbers, in the sensor's
    /// green (his fifteen ProRAWs of 2026-12-06).
    func testAPairsPhotographsAreBroughtToOneMeasure() {
        let room = OwnPairLight.Read(
            light: [], rows: 0, columns: 0, seconds: 1.0 / 59, iso: 320, baseline: -0.5035, lens: 24
        )
        let flash = OwnPairLight.Read(
            light: [], rows: 0, columns: 0, seconds: 1.0 / 24, iso: 80, baseline: -0.0538, lens: 24
        )
        // (His cows: 2.22.)
        XCTAssertEqual(room.measure / flash.measure, 2.222, accuracy: 0.005)
        let greens = OwnPairLight.greens([1, 1, 1, 1, 0.5, 0.2, 0.1, 1, -1, -1, -1, 0])
        XCTAssertEqual(greens.count, 3)
        XCTAssertEqual(Double(greens[0]), 1.009, accuracy: 1e-3)
        XCTAssertEqual(Double(greens[1]), 0.129 * 0.5 + 0.852 * 0.2 + 0.028 * 0.1, accuracy: 1e-6)
        XCTAssertEqual(greens[2], 0)
        XCTAssertEqual(OwnPair.names, ["room", "flash"])
        XCTAssertFalse(OwnLamp.measures)
    }

    /// What a scan was made of goes to the server under the names it
    /// keeps (`_SOURCE_FILE` in `own_works.py`), the note first and the
    /// sensor's light last (Mateusz 2026-12-05 17:21 UTC: "Na pewno
    /// zbieraj sobie komplet zdjęć na potrzeby testów").
    func testWhatAScanWasMadeOfIsNamedAsTheServerKeepsIt() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0]), heic = Data([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70])
        var lamp = OwnLampShot()
        lamp.frames = OwnLamp.names.map { OwnLampShot.Frame(name: $0, file: jpeg) }
        var pair = OwnPairShot()
        pair.frames = (OwnPair.names + ["other"]).map { OwnPairShot.Frame(name: $0, file: Data([2])) }
        let all = OwnSources(
            raw: Data([1]), first: heic, sides: [jpeg, heic], same: jpeg, lamps: [lamp, lamp, lamp], pair: pair,
            trued: jpeg, merged: jpeg, note: Data("{}".utf8)
        )
        XCTAssertEqual(
            all.files.map(\.name),
            [
                "sources.json", "first.heic", "side1.jpg", "side2.heic", "same.jpg",
                "lamp1-room.jpg", "lamp1-less.jpg", "lamp1-high.jpg",
                "lamp2-room.jpg", "lamp2-less.jpg", "lamp2-high.jpg",
                "merged.jpg", "true.jpg", "first.dng",
                "pair-room.dng", "pair-flash.dng",
            ]
        )
        let one = OwnSources(raw: nil, first: jpeg, note: Data("{}".utf8))
        XCTAssertEqual(one.files.map(\.name), ["sources.json", "first.jpg"])
        let known = try NSRegularExpression(
            pattern: #"^(first\.(dng|heic|jpg)|true\.jpg|merged\.jpg|side[1-9]\.(heic|jpg)|same\.jpg|lamp[12]-(room|dark|lit|less|high)\.jpg|pair-(room|torch|flash)\.dng|sources\.json)$"#
        )
        for name in all.files.map(\.name) {
            XCTAssertEqual(known.numberOfMatches(in: name, range: NSRange(name.startIndex..., in: name)), 1, name)
        }
    }

    /// A pair's note says what the camera was asked for and had, and
    /// nothing that is no number.
    func testAPairsNoteIsNumbersAndNames() throws {
        var frame = OwnPairShot.Frame(name: "flash", file: Data([1, 2, 3]))
        frame.told = ["seconds": 0.01, "iso": 64, "flash": 1, "asked_seconds": .infinity]
        var shot = OwnPairShot()
        shot.frames = [frame]
        shot.angle = -29.5
        XCTAssertTrue(JSONSerialization.isValidJSONObject(shot.told))
        let frames = try XCTUnwrap(shot.told["frames"] as? [[String: Any]])
        XCTAssertEqual(frames.first?["name"] as? String, "flash")
        XCTAssertEqual(frames.first?["bytes"] as? Int, 3)
        XCTAssertNil(frames.first?["asked_seconds"])
        XCTAssertEqual(shot.files.map(\.name), ["pair-flash.dng"])
        XCTAssertEqual(OwnPair.names, ["room", "flash"])
    }

    /// The room's light is measured with the phone's lamp with less
    /// light let in by a known number (`OwnLamp.lower`): the gain goes
    /// down first, as far as the camera has it, and the time makes up
    /// the rest, so that the two together are what was asked for; and
    /// what the phone knew at each picture goes into the scan's note.
    func testTheLampsPicturesLetInLessLightByAKnownNumber() throws {
        // A room by day: 1/60 s at ISO 400, a camera whose least gain is 50.
        var asked = OwnLamp.lower(seconds: 1.0 / 60, iso: 400, by: 4, isoLeast: 50, secondsLeast: 1e-5)
        XCTAssertEqual(asked.iso, 100, accuracy: 1e-9)
        XCTAssertEqual(asked.seconds, 1.0 / 60, accuracy: 1e-12)
        asked = OwnLamp.lower(seconds: 1.0 / 60, iso: 400, by: 16, isoLeast: 50, secondsLeast: 1e-5)
        XCTAssertEqual(asked.iso, 50, accuracy: 1e-9)
        XCTAssertEqual(asked.seconds, 1.0 / 120, accuracy: 1e-12)
        // By a window the gain is the least already: all by the time.
        asked = OwnLamp.lower(seconds: 1.0 / 200, iso: 50, by: 4, isoLeast: 50, secondsLeast: 1e-5)
        XCTAssertEqual(asked.iso, 50, accuracy: 1e-9)
        XCTAssertEqual(asked.seconds, 1.0 / 800, accuracy: 1e-12)
        for (seconds, iso) in [(1.0 / 60, 400.0), (1.0 / 30, 64.0), (1.0 / 1000, 800.0)] {
            for by in [4.0, OwnLamp.less] {
                let less = OwnLamp.lower(seconds: seconds, iso: iso, by: by, isoLeast: 50, secondsLeast: 1e-5)
                XCTAssertEqual(seconds * iso / (less.seconds * less.iso), by, accuracy: 1e-9)
            }
        }
        // Never a shorter time than the camera has, nor more light than before.
        asked = OwnLamp.lower(seconds: 1.0 / 20_000, iso: 50, by: 16, isoLeast: 50, secondsLeast: 1.0 / 50_000)
        XCTAssertEqual(asked.seconds, 1.0 / 50_000, accuracy: 1e-12)
        asked = OwnLamp.lower(seconds: 1.0 / 60, iso: 400, by: 1, isoLeast: 50, secondsLeast: 1e-5)
        XCTAssertEqual(asked.iso, 400)
        XCTAssertEqual(asked.seconds, 1.0 / 60)

        var shot = OwnLampShot()
        shot.angle = -31.5
        shot.work = [[0, 0, 0], [1, 0, 0], [1, 1, 0], [0, 1, 0]]
        var frame = OwnLampShot.Frame(name: "high", file: Data([0xFF, 0xD8]))
        frame.told = ["seconds": 0.004, "iso": 50, "lamp": 1, "asked_seconds": .nan]
        frame.pose = Array(repeating: 0, count: 16)
        frame.optics = Array(repeating: 1, count: 11)
        shot.frames = [frame, OwnLampShot.Frame(name: "other", file: Data())]
        XCTAssertTrue(JSONSerialization.isValidJSONObject(shot.told))
        let frames = try XCTUnwrap(shot.told["frames"] as? [[String: Any]])
        XCTAssertEqual(frames.first?["name"] as? String, "high")
        XCTAssertEqual(frames.first?["iso"] as? Double, 50)
        XCTAssertNil(frames.first?["asked_seconds"])
        XCTAssertEqual(shot.files(number: 2).map(\.name), ["lamp2-high.jpg"])
        XCTAssertEqual(OwnLamp.names, ["room", "less", "high"])
    }

    /// The camera says it has little light where his forest of
    /// 2026-12-05 was taken (1/25 s, ISO 500), not in a room by day.
    func testLittleLightIsSaidBeforeTheDetailIsLost() {
        XCTAssertTrue(OwnCameraSession.dim(seconds: 1.0 / 25, iso: 500))
        XCTAssertTrue(OwnCameraSession.dim(seconds: 1.0 / 30, iso: 250))
        XCTAssertTrue(OwnCameraSession.dim(seconds: 1.0 / 15, iso: 64))
        XCTAssertTrue(OwnCameraSession.dim(seconds: 1.0 / 120, iso: 1600))
        XCTAssertFalse(OwnCameraSession.dim(seconds: 1.0 / 60, iso: 200))
        XCTAssertFalse(OwnCameraSession.dim(seconds: 1.0 / 120, iso: 80))
    }

    /// The camera's running picture is read for the room's light (its two
    /// planes, or BGRA), and he is told of uneven light without the word
    /// flickering.
    func testTheCamerasRunningPictureIsReadForTheRoomsLight() throws {
        var made: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 8, 4, kCVPixelFormatType_32BGRA, nil, &made), kCVReturnSuccess)
        let plain = try XCTUnwrap(made)
        CVPixelBufferLockBaseAddress(plain, [])
        let row = CVPixelBufferGetBytesPerRow(plain)
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(plain)).assumingMemoryBound(to: UInt8.self)
        for y in 0 ..< 4 {
            for x in 0 ..< 8 {
                let at = y * row + x * 4
                bytes[at] = 30
                bytes[at + 1] = 20
                bytes[at + 2] = UInt8(10 + x)
                bytes[at + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(plain, [])
        let seen = try XCTUnwrap(OwnEven.pixels(of: plain))
        XCTAssertEqual(seen.rows, 4)
        XCTAssertEqual(seen.columns, 8)
        XCTAssertEqual(Array(seen.pixels[0 ..< 6]), [10, 20, 30, 11, 20, 30])

        var planes: CVPixelBuffer?
        XCTAssertEqual(
            CVPixelBufferCreate(nil, 8, 4, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &planes),
            kCVReturnSuccess
        )
        let camera = try XCTUnwrap(planes)
        CVPixelBufferLockBaseAddress(camera, [])
        let light = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(camera, 0)).assumingMemoryBound(to: UInt8.self)
        let colour = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(camera, 1)).assumingMemoryBound(to: UInt8.self)
        let lightRow = CVPixelBufferGetBytesPerRowOfPlane(camera, 0)
        let colourRow = CVPixelBufferGetBytesPerRowOfPlane(camera, 1)
        for y in 0 ..< 4 {
            for x in 0 ..< 8 { light[y * lightRow + x] = 100 }
        }
        for y in 0 ..< 2 {
            for x in 0 ..< 8 { colour[y * colourRow + x] = 128 }
        }
        // One place redder: more red, less green, the blue as it was.
        colour[1] = 178
        CVPixelBufferUnlockBaseAddress(camera, [])
        let grey = try XCTUnwrap(OwnEven.pixels(of: camera))
        XCTAssertEqual(grey.pixels.count, 4 * 8 * 3)
        XCTAssertEqual(Array(grey.pixels[0 ..< 3]), [179, 77, 100])
        XCTAssertEqual(Array(grey.pixels[9 ..< 12]), [100, 100, 100])
        // Nothing of a wall in it: no word of its light.
        XCTAssertNil(OwnEven.spread(in: camera, outline: [
            CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.8, y: 0.2), CGPoint(x: 0.8, y: 0.8), CGPoint(x: 0.2, y: 0.8),
        ]))

        XCTAssertTrue(OwnEven.said(1.7, was: false))
        XCTAssertFalse(OwnEven.said(1.5, was: false))
        XCTAssertTrue(OwnEven.said(1.5, was: true))
        XCTAssertFalse(OwnEven.said(1.3, was: true))
        XCTAssertFalse(OwnEven.said(nil, was: true))
    }

    private static func near(_ got: [UInt8], _ want: [UInt8], _ what: String) throws {
        XCTAssertEqual(got.count, want.count, what)
        let apart = zip(got, want).map { abs(Int($0) - Int($1)) }
        XCTAssertLessThanOrEqual(apart.max() ?? 0, 1, what)
        XCTAssertLessThan(Double(apart.filter { $0 > 0 }.count) / Double(max(apart.count, 1)), 0.02, what)
    }
}
