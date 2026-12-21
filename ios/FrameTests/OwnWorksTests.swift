import ImageIO
import UIKit
import simd
import XCTest
@testable import Frame

/// "Dodaj własne dzieło": the technique's line and chips, the size's words,
/// and what the server sends of his work.
final class OwnWorksTests: XCTestCase {
    /// The frame around his work, where the model saw none (Mateusz
    /// 2026-11-22: „kadrowane jest tylko dzieło a rama obrazu nie?”): of
    /// the rectangles the phone sees, the least that holds the work and is
    /// a frame's size around it; never the work's own edge nor a wall.
    func testTheFrameIsTheLeastRectangleAroundTheWork() {
        func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [[Double]] {
            [[x0, y0], [x1, y0], [x1, y1], [x0, y1]]
        }
        let work = box(0.3, 0.3, 0.7, 0.7)
        let frame = box(0.25, 0.25, 0.75, 0.75)
        let seen = [
            box(0.3, 0.3, 0.7, 0.7),  // the work itself
            box(0.0, 0.0, 1.0, 1.0),  // the photograph
            box(0.22, 0.22, 0.78, 0.78),  // a wider edge of the same frame
            frame,
            box(0.5, 0.25, 0.9, 0.75),  // beside it, holding half
        ]
        XCTAssertEqual(OwnLocalCut.frame(of: seen, around: work), frame)
        // Corners the other way round, a work's corner a hair outside.
        let turned = Array(frame.reversed())
        XCTAssertEqual(OwnLocalCut.frame(of: [turned], around: box(0.245, 0.3, 0.7, 0.7)), turned)
        XCTAssertNil(OwnLocalCut.frame(of: [box(0.0, 0.0, 1.0, 1.0), work], around: work))
        XCTAssertNil(OwnLocalCut.frame(of: [box(0.35, 0.25, 0.75, 0.75)], around: work))
    }

    /// The technique and the support are a field each, and the card's
    /// "Technika" is written of the two (Mateusz 2026-11-19 20:38 UTC:
    /// "zrób dwa osobne pola i składaj z nich potem pole technika na
    /// karcie dzieła").
    func testTheCardsTechniqueIsWrittenOfTheTwoFields() {
        XCTAssertEqual(OwnTechnique.line(technique: "olej", support: "płótno"), "olej na płótnie")
        XCTAssertEqual(OwnTechnique.line(technique: " Olej ", support: "Płótno"), "Olej na płótnie")
        XCTAssertEqual(OwnTechnique.line(technique: "akwarela", support: ""), "akwarela")
        XCTAssertEqual(OwnTechnique.line(technique: "", support: "papier"), "na papierze")
        // He wrote the "na …" himself: as he wrote it.
        XCTAssertEqual(OwnTechnique.line(technique: "olej", support: "na desce lipowej"), "olej na desce lipowej")
        // A support whose "na …" is not known: as museums list the two.
        XCTAssertEqual(OwnTechnique.line(technique: "akryl", support: "płyta HDF"), "akryl, płyta HDF")
        XCTAssertEqual(OwnTechnique.line(technique: "", support: "płyta HDF"), "płyta HDF")
        XCTAssertEqual(OwnDescription(technique: "olej", support: "płótno").medium, "olej na płótnie")
        // The hints' words are the menus' words.
        XCTAssertEqual(OwnTechnique.name("oil"), "olej")
        XCTAssertEqual(OwnTechnique.support("canvas"), "płótno")
        XCTAssertNil(OwnTechnique.name("unknown"))
        XCTAssertNil(OwnTechnique.support("unknown"))
    }

    /// A work described when the technique was one field: the two are
    /// read off its line, and the line written of them is the same line.
    func testTheTwoFieldsAreReadOffALineWrittenBefore() throws {
        XCTAssertTrue(OwnTechnique.parts("olej na płótnie") == ("olej", "płótno"))
        XCTAssertTrue(OwnTechnique.parts("Akwarela") == ("Akwarela", ""))
        XCTAssertTrue(OwnTechnique.parts("na papierze") == ("", "papier"))
        XCTAssertTrue(OwnTechnique.parts("tusz na papierze czerpanym") == ("tusz", "papier czerpany"))
        // His own words stay whole, as the technique.
        XCTAssertTrue(OwnTechnique.parts("olej i złoto na desce lipowej") == ("olej i złoto na desce lipowej", ""))
        XCTAssertTrue(OwnTechnique.parts("") == ("", ""))
        for line in ["olej na płótnie", "Akwarela", "na papierze", "olej i złoto na desce lipowej", "akryl, płyta HDF", ""] {
            let two = OwnTechnique.parts(line)
            XCTAssertEqual(OwnTechnique.line(technique: two.technique, support: two.support), line)
        }
        // None of the "na …" known ends in another: a line's end names one.
        for known in OwnTechnique.laid {
            XCTAssertFalse(OwnTechnique.laid.contains { $0.on != known.on && $0.on.hasSuffix(" " + known.on) }, known.on)
            XCTAssertTrue(OwnTechnique.parts("olej " + known.on) == ("olej", known.name), known.on)
        }

        // "Edytuj opis": the two as the server keeps them, read off the
        // line where it keeps none (a work described before, an older server).
        func work(_ own: [String: Any]) throws -> Item {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "DemoFramed", withExtension: "json"))
            let file = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            var fields = try XCTUnwrap((file["items"] as? [[String: Any]])?.first)
            fields["kind"] = "own"
            fields["source"] = "upload"
            fields["medium"] = "akryl, płyta HDF"
            var whole: [String: Any] = ["hangs": "", "origin": ""]
            whole.merge(own) { _, given in given }
            fields["own"] = whole
            return try LiveBackend.decoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        let kept = try work(["technique": "akryl", "support": "płyta HDF"])
        XCTAssertEqual(OwnDescription(kept).technique, "akryl")
        XCTAssertEqual(OwnDescription(kept).support, "płyta HDF")
        XCTAssertEqual(OwnDescription(kept).medium, kept.medium)
        let none: [[String: Any]] = [[:], ["technique": "", "support": ""]]
        for before in none {
            let read = OwnDescription(try work(before))
            XCTAssertEqual(read.technique, "akryl, płyta HDF")
            XCTAssertEqual(read.support, "")
            XCTAssertEqual(read.medium, "akryl, płyta HDF")
        }
    }

    /// The authors of his earlier works are offered once he has written
    /// three letters of one (Mateusz 2026-11-19 20:38 UTC: "proponuj z już
    /// wcześniej dodanych Własnych dzieł gdy zaczynam wpisywać (po 3
    /// znakach)").
    func testTheAuthorsOfHisOtherWorksAreOfferedFromThreeLetters() {
        let authors = ["Stefan Nowak", "Zofia Wyczółkowska-Lis", "Stanisław Wyspiański", "Jan Stanisławski"]
        XCTAssertEqual(OwnAuthors.offered(for: "St", among: authors), [])
        XCTAssertEqual(OwnAuthors.offered(for: "Ste", among: authors), ["Stefan Nowak"])
        // A word of the name, whatever the letters' case and marks.
        XCTAssertEqual(OwnAuthors.offered(for: "now", among: authors), ["Stefan Nowak"])
        XCTAssertEqual(OwnAuthors.offered(for: "wyczol", among: authors), ["Zofia Wyczółkowska-Lis"])
        XCTAssertEqual(OwnAuthors.offered(for: "lis", among: authors), ["Zofia Wyczółkowska-Lis"])
        XCTAssertEqual(OwnAuthors.offered(for: "STAN", among: authors), ["Stanisław Wyspiański", "Jan Stanisławski"])
        // Not the middle of a word, and not the one written whole already.
        XCTAssertEqual(OwnAuthors.offered(for: "owak", among: authors), [])
        XCTAssertEqual(OwnAuthors.offered(for: "stefan nowak ", among: authors), [])
        XCTAssertEqual(OwnAuthors.offered(for: "   ", among: authors), [])
        XCTAssertEqual(OwnAuthors.offered(for: "a b", among: ["A B C"]), ["A B C"])
        // No more than a few.
        let many = (1 ... 9).map { "Anna Nowak \($0)" }
        XCTAssertEqual(OwnAuthors.offered(for: "Anna", among: many).count, OwnAuthors.most)
    }

    func testEachAuthorOfHisWorksIsKnownOnce() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        func work(_ id: Int, _ artist: String) throws -> ItemSummary {
            let json = """
            {"id": "upload:\(id)", "kind": "own", "source": "upload", "title": "", "artist": "\(artist)",
             "date_text": "", "colors": [], "favorite": false}
            """
            return try decoder.decode(ItemSummary.self, from: Data(json.utf8))
        }
        let works = try [work(1, "Stefan Nowak"), work(2, ""), work(3, " stefan nowak"), work(4, "Zofia Lis")]
        XCTAssertEqual(OwnAuthors.known(works), ["Stefan Nowak", "Zofia Lis"])
    }

    /// The title is written over as many lines as it takes; "return" in
    /// such a field would be a new line, and lines pasted in become one.
    func testATitleOfSeveralLinesIsOneLine() {
        XCTAssertEqual(OwnDescriptionForm.oneLine("Spacer po klifie\n"), "Spacer po klifie")
        XCTAssertEqual(OwnDescriptionForm.oneLine("Spacer \npo klifie"), "Spacer po klifie")
        XCTAssertEqual(OwnDescriptionForm.oneLine("Spacer\n\n  po klifie\r\nw Pourville"), "Spacer po klifie w Pourville")
        XCTAssertEqual(OwnDescriptionForm.oneLine("\n"), "")
    }

    func testTheSizeIsHeightByWidthInCentimetres() {
        XCTAssertEqual(OwnWork(heightCm: 46, widthCm: 55.5).sizeText, "46 × 55,5 cm")
        XCTAssertNil(OwnWork(heightCm: 46).sizeText)
        XCTAssertEqual(Names.ownCollection("Salon"), "Moja kolekcja · Salon")
        XCTAssertEqual(Names.ownCollection(""), "Moja kolekcja")
    }

    func testHisWorkComesWithWhatHeWrote() throws {
        let json = """
        {"id": "upload:1", "kind": "own", "source": "upload", "title": "Klif", "artist": "Stefan Nowak",
         "date_text": "ok. 1965", "medium": "olej na płótnie", "colors": [], "favorite": false,
         "own": {"hangs": "Salon", "origin": "Po dziadku", "height_cm": 46, "width_cm": 55}}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let summary = try decoder.decode(ItemSummary.self, from: Data(json.utf8))
        XCTAssertTrue(summary.isOwnWork)
        XCTAssertEqual(summary.own?.hangs, "Salon")
        XCTAssertEqual(summary.own?.sizeText, "46 × 55 cm")
    }

    /// The scan of a work that is no flat one comes in doubt, and the
    /// photograph from the front is then the one chosen at first (Mateusz
    /// 2026-11-17 22:43 UTC: "w sytuacji gdzie podejrzewasz płaskorzeźbę
    /// albo dzieło które wymaga pojedynczego zdjęcia ustawiaj je jako
    /// domyślne").
    func testAScanInDoubtComesWithTheMerge() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let relief = #"{"token": "a1", "width": 3024, "height": 4032, "used": 2, "replaced": 0.18, "doubt": true}"#
        let made = try decoder.decode(OwnMerged.self, from: Data(relief.utf8))
        XCTAssertEqual(made.doubt, true)
        XCTAssertEqual(made.used, 2)
        // A server before the choice says nothing of it: no doubt.
        let before = #"{"token": "a1", "width": 3024, "height": 4032, "used": 2, "replaced": 0.03}"#
        XCTAssertNil(try decoder.decode(OwnMerged.self, from: Data(before.utf8)).doubt)
    }

    func testAColourChartBesideTheWorkComesWithThePhotograph() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let with = """
        {"token": "a1", "width": 3024, "height": 4032, "corners": null, "shape": "",
         "chart": [[0.7, 0.1], [0.9, 0.1], [0.9, 0.4], [0.7, 0.4]]}
        """
        XCTAssertEqual(try decoder.decode(OwnIncoming.self, from: Data(with.utf8)).chart?.count, 4)
        // A server before the chart, or a photograph without one.
        let without = #"{"token": "a1", "width": 3024, "height": 4032, "corners": null, "shape": ""}"#
        XCTAssertNil(try decoder.decode(OwnIncoming.self, from: Data(without.utf8)).chart)
    }

    func testTheDescriptionGoesInTheServersWords() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let text = OwnDescription(
            title: " Klif ", dateText: "1965", technique: " olej", support: "płótno ", heightCm: 46, widthCm: 55
        )
        let sent = try JSONSerialization.jsonObject(with: encoder.encode(text.trimmed)) as? [String: Any]
        XCTAssertEqual(sent?["title"] as? String, "Klif")
        XCTAssertEqual(sent?["date_text"] as? String, "1965")
        XCTAssertEqual(sent?["height_cm"] as? Double, 46)
        // The two fields, and the card's line written of them beside.
        XCTAssertEqual(sent?["technique"] as? String, "olej")
        XCTAssertEqual(sent?["support"] as? String, "płótno")
        XCTAssertEqual(sent?["medium"] as? String, "olej na płótnie")
        // No size given: none sent.
        let bare = try JSONSerialization.jsonObject(with: encoder.encode(OwnDescription())) as? [String: Any]
        XCTAssertNil(bare?["height_cm"])
        XCTAssertEqual(bare?["medium"] as? String, "")
    }

    func testHisSizeGivesTheWorkItsShape() throws {
        // The corners give 1.25; he measured 46 × 55 cm: the work is 55 / 46.
        XCTAssertEqual(try XCTUnwrap(OwnWork(heightCm: 46, widthCm: 55).ratio(1.25)), 55.0 / 46.0, accuracy: 1e-9)
        // No size, or one far off the photograph (a slip), leaves the corners' shape.
        XCTAssertNil(OwnWork(heightCm: 46).ratio(1.25))
        XCTAssertNil(OwnWork(heightCm: 46, widthCm: 550).ratio(1.25))
    }

    /// The LiDAR's depth of a wall turned a little away, the phone upright:
    /// the work's corners on the photograph give its size on the wall.
    func testTheWorksSizeIsMeasuredOnTheWallFromItsCorners() throws {
        let width = 256, height = 192
        let fx = 200.0, cx = 128.0, cy = 96.0
        // The wall: z = 1.2 + 0.2·x (metres along the lens).
        var values = [Float](repeating: 0, count: width * height)
        for row in 0 ..< height {
            for col in 0 ..< width {
                let rx = (Double(col) + 0.5 - cx) / fx
                values[row * width + col] = Float(1.2 / (1 - 0.2 * rx))
            }
        }
        let depth = OwnDepth(width: width, height: height, values: values, fx: fx, fy: fx, cx: cx, cy: cy, orientation: .right)
        // 50 cm along the sensor's x (up and down on the upright photograph), 40 across.
        let along = SIMD3(1, 0, 0.2) / simd_length(SIMD3(1, 0, 0.2))
        let across = SIMD3(0.0, 1, 0)
        func corner(_ a: Double, _ b: Double) -> [Double] {
            let p = SIMD3(0, 0, 1.2) + along * a + across * b
            let xs = (fx * p.x / p.z + cx) / Double(width), ys = (fx * p.y / p.z + cy) / Double(height)
            return [1 - ys, xs]  // upright: u = 1 − y, v = x
        }
        let corners = [corner(-0.25, 0.2), corner(-0.25, -0.2), corner(0.25, -0.2), corner(0.25, 0.2)]
        XCTAssertLessThan(corners[0][0], corners[1][0])  // top left, then top right
        XCTAssertLessThan(corners[1][1], corners[2][1])  // top, then bottom
        let size = try XCTUnwrap(depth.size(corners))
        XCTAssertEqual(size, OwnDepth.Size(heightCm: 50, widthCm: 40))

        // No depth there: no size, nothing guessed.
        let blind = OwnDepth(width: width, height: height, values: [Float](repeating: .nan, count: width * height),
                             fx: fx, fy: fx, cx: cx, cy: cy, orientation: .right)
        XCTAssertNil(blind.size(corners))
        XCTAssertEqual(OwnDepth.round(12.3), 12.5)
        XCTAssertEqual(OwnDepth.round(64.6), 65)
    }

    /// The upright photograph's point on the map, however the phone was held.
    func testAnUprightPointLiesOnTheSensorAsThePhoneWasTurned() {
        func at(_ orientation: CGImagePropertyOrientation) -> [Double] {
            let depth = OwnDepth(width: 100, height: 50, values: [], fx: 1, fy: 1, cx: 0, cy: 0, orientation: orientation)
            let point = depth.sensor([0.1, 0.2])
            return [point.x, point.y]
        }
        XCTAssertEqual(at(.up), [10, 10])
        XCTAssertEqual(at(.right), [20, 45])  // upright: the sensor turned a quarter clockwise
        XCTAssertEqual(at(.left), [80, 5])
        XCTAssertEqual(at(.down), [90, 40])
    }

    /// What the camera says of its lens for a photograph (Mateusz
    /// 2026-11-19 08:09 UTC: "a nie ma natywnego rozwiązania od Apple w tym
    /// zakresie?"): its table as numbers, and the lens's middle where it
    /// is on the photograph standing upright, however the phone was held.
    func testTheCamerasWordOfItsLensGoesWithThePhotograph() throws {
        let said: [Float32] = [0, -0.0004, -0.0015, -0.0034, -0.006, -0.0094, -0.0135, -0.0184, -0.024]
        var bytes = Data()
        for value in said {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
        }
        // The sensor's own picture lies: 4032 across, 3024 down.
        let reference = CGSize(width: 4032, height: 3024)
        let middle = CGPoint(x: 2056.32, y: 1481.76)  // 0.51 across, 0.49 down
        let lens = try XCTUnwrap(OwnLens(table: bytes, centre: middle, reference: reference, orientation: .right))
        XCTAssertEqual(lens.table.count, said.count)
        for (got, want) in zip(lens.table, said) { XCTAssertEqual(got, Double(want), accuracy: 1e-9) }
        // The phone upright: the sensor's left is the photograph's top.
        XCTAssertEqual(lens.centre[0], 0.51, accuracy: 1e-6)
        XCTAssertEqual(lens.centre[1], 0.51, accuracy: 1e-6)
        func centre(_ orientation: CGImagePropertyOrientation) throws -> [Double] {
            try XCTUnwrap(OwnLens(table: bytes, centre: middle, reference: reference, orientation: orientation)).centre
        }
        XCTAssertEqual(try centre(.up)[1], 0.49, accuracy: 1e-6)
        XCTAssertEqual(try centre(.left)[0], 0.49, accuracy: 1e-6)
        XCTAssertEqual(try centre(.left)[1], 0.49, accuracy: 1e-6)
        XCTAssertEqual(try centre(.down)[0], 0.49, accuracy: 1e-6)
        // The other way of `OwnDepth.sensor`, however it was held.
        for orientation in [CGImagePropertyOrientation.up, .right, .left, .down] {
            let depth = OwnDepth(width: 100, height: 50, values: [], fx: 1, fy: 1, cx: 0, cy: 0, orientation: orientation)
            let on = depth.sensor([0.1, 0.2])
            let back = OwnLens.upright(x: on.x / 100, y: on.y / 50, orientation)
            XCTAssertEqual(back[0], 0.1, accuracy: 1e-9)
            XCTAssertEqual(back[1], 0.2, accuracy: 1e-9)
        }

        // As the server takes it: a table and a middle, as JSON.
        let told = try XCTUnwrap(lens.told)
        let note = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(told.utf8)) as? [String: Any])
        XCTAssertEqual((note["table"] as? [Double])?.count, said.count)
        XCTAssertEqual((note["centre"] as? [Double])?.count, 2)
        XCTAssertEqual(Set(note.keys), ["centre", "table"])

        // What is no table: cut short, no numbers, a sensor of no size.
        XCTAssertNil(OwnLens(table: bytes.prefix(6), centre: middle, reference: reference, orientation: .right))
        XCTAssertNil(OwnLens(table: bytes.prefix(13), centre: middle, reference: reference, orientation: .right))
        XCTAssertNil(OwnLens(table: bytes, centre: middle, reference: .zero, orientation: .right))
        var none = Data()
        for value in [Float32.nan, 0, 0] {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { none.append(contentsOf: $0) }
        }
        XCTAssertNil(OwnLens(table: none, centre: middle, reference: reference, orientation: .right))
    }

    /// The server says with a photograph what its lens's bend is, where it
    /// knows (Mateusz 2026-11-19 09:52 UTC: "prostowanie obiektywu. Czy
    /// tego także nie lepiej robić na iPhone?"): the measured number, or
    /// the camera's own table. He is shown the photograph without it and
    /// sets the corners on that; they go on as they are on the one taken.
    @MainActor
    func testThePhotographComesWithItsLensBendAndTheCornersGoAsTaken() throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let head = #"{"token": "0123456789abcdef01234567", "width": 6048, "height": 8064, "shape": "", "phone": true"#
        let number = head + #", "straight": {"k1": -0.023, "table": [], "centre": [0.5, 0.5]}}"#
        let table = head + #", "straight": {"k1": 0.0, "table": [0.0, -0.001, -0.004, -0.009, -0.016, -0.025, -0.03, -0.031], "centre": [0.512, 0.488]}}"#
        let measured = try decoder.decode(OwnIncoming.self, from: Data(number.utf8))
        XCTAssertEqual(measured.straight, OwnBend(k1: -0.023))
        let own = try XCTUnwrap(decoder.decode(OwnIncoming.self, from: Data(table.utf8)).straight)
        XCTAssertEqual(own.table.count, 8)
        XCTAssertEqual(own.centreX, 0.512)
        XCTAssertEqual(own.centreY, 0.488)
        // Not known, or a server that straightens the work itself: none.
        XCTAssertNil(try decoder.decode(OwnIncoming.self, from: Data((head + #", "straight": null}"#).utf8)).straight)
        let plain = try decoder.decode(OwnIncoming.self, from: Data((head + "}").utf8))
        XCTAssertNil(plain.straight)
        // A middle that is none is the photograph's.
        XCTAssertEqual(OwnBend(k1: -0.02, centre: []).centreX, 0.5)
        XCTAssertEqual(try decoder.decode(OwnBend.self, from: Data(#"{"k1": -0.02}"#.utf8)), OwnBend(k1: -0.02))

        // The corners: a barrel straightened, the work's corners lie
        // further out on what he is shown; said back as taken.
        let corners = [[0.1, 0.1], [0.9, 0.1], [0.9, 0.9], [0.1, 0.9]]
        let shown = try XCTUnwrap(OwnWorkFlow.shown(corners, of: measured))
        XCTAssertLessThan(shown[0][0], 0.1)
        XCTAssertGreaterThan(shown[2][1], 0.9)
        let taken = try XCTUnwrap(OwnWorkFlow.taken(shown, of: measured))
        for (back, was) in zip(taken, corners) {
            XCTAssertEqual(back[0], was[0], accuracy: 3e-5)
            XCTAssertEqual(back[1], was[1], accuracy: 3e-5)
        }
        // No bend known: as they are, either way; none stay none.
        XCTAssertEqual(OwnWorkFlow.shown(corners, of: plain), corners)
        XCTAssertEqual(OwnWorkFlow.taken(corners, of: plain), corners)
        XCTAssertNil(OwnWorkFlow.shown(nil, of: measured))
    }

    /// What he is shown of a photograph is without its lens's bend too:
    /// the same picture, its lines where the server's work will have them.
    func testWhatHeIsShownIsWithoutTheLensBend() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 90, height: 120)
        let drawn = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            context.fill(CGRect(x: 6, y: 8, width: 78, height: 104))
        }
        let straight = try XCTUnwrap(OwnPicture.straight(drawn, by: OwnBend(k1: -0.2)))
        XCTAssertEqual(straight.size, drawn.size)
        XCTAssertEqual(straight.cgImage?.width, 90)
        XCTAssertEqual(straight.cgImage?.height, 120)
        XCTAssertNotEqual(straight.pngData(), drawn.pngData())
        // No bend to speak of: the picture as it was, to a level.
        let same = try XCTUnwrap(OwnPicture.straight(drawn, by: OwnBend(k1: 1e-12)))
        XCTAssertEqual(same.size, drawn.size)
        // A table that is none: nothing shown of it.
        XCTAssertNil(OwnPicture.straight(drawn, by: OwnBend(table: [0.01])))
    }

    /// The table goes to the server with the photograph it is of; the
    /// demo's photographs, and one picked from Photos, have none.
    func testThePhotographIsSentWithItsLensOrWithout() async throws {
        let demo = DemoBackend()
        let wall = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 30, height: 40))
        }.jpegData(compressionQuality: 0.9))
        let plain = try await demo.sendOwnPhoto(wall)
        var bytes = Data()
        for value in [Float32](repeating: -0.01, count: 8) {
            withUnsafeBytes(of: value.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
        }
        let lens = OwnLens(
            table: bytes, centre: CGPoint(x: 2, y: 1.5), reference: CGSize(width: 4, height: 3), orientation: .right
        )
        XCTAssertNotNil(lens)
        let with = try await demo.sendOwnPhoto(wall, lens: lens)
        XCTAssertNotEqual(plain.token, with.token)
        XCTAssertEqual(with.width, plain.width)
    }

    /// Mateusz 2026-11-16: "Dla własnych dzieł ustaw zdecydowanie wyższą
    /// jakość niż 4000px": the server is sent the camera's own files, and
    /// the work comes back in tiles of every pixel for the full screen.
    func testThePhotographsAreSentAsTheCameraWroteThem() {
        let picture = UIImage()
        var shots = OwnShots(first: picture, files: [Data([1])])
        XCTAssertEqual(shots.file(0), Data([1]))
        shots.sides.append(picture)
        // A side photograph without its file: none is trusted to be in step.
        XCTAssertNil(shots.file(0))
        shots.files.append(Data([2]))
        XCTAssertEqual(shots.file(1), Data([2]))
        XCTAssertNil(shots.file(2))
        XCTAssertNil(OwnShots(first: picture).file(0))  // the demo's
        XCTAssertFalse(OwnPicture.sendable(Data([0, 1, 2])))
    }

    func testAWorkOfHisOwnComesInTilesOfEveryPixel() throws {
        let json = """
        {"width": 4838, "height": 4014, "stamp": "ab12cd34",
         "tiles": [{"id": "0-0", "x": 0, "y": 0, "w": 0.5, "h": 0.5, "pixels": 2419},
                   {"id": "0-1", "x": 0.5, "y": 0, "w": 0.5, "h": 0.5, "pixels": 2419}]}
        """
        let fine = try LiveBackend.decoder().decode(FineView.self, from: Data(json.utf8))
        XCTAssertEqual(fine.tiles.count, 2)
        XCTAssertEqual(fine.tiles[1].unit, CGRect(x: 0.5, y: 0, width: 0.5, height: 0.5))
        // The whole is as wide as its tiles' pixels reach: twice the 2419.
        let across = fine.tiles.map { CGFloat($0.pixels) / $0.unit.width }.max()
        XCTAssertEqual(across, 4838)
        let none = try LiveBackend.decoder().decode(
            FineView.self, from: Data(#"{"width": 0, "height": 0, "stamp": "", "tiles": []}"#.utf8)
        )
        XCTAssertTrue(none.tiles.isEmpty)
    }

    /// The helper frame of the side photographs (Mateusz 2026-11-16: "z
    /// ramką pomocniczą na ekranie pokazująca gdzie ma się znajdować
    /// dzieło"): the work's outline as it shows from 30° to the side.
    func testTheHelperFrameIsTheWorkSeenFromTheSide() throws {
        let front = [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3), CGPoint(x: 0.8, y: 0.7), CGPoint(x: 0.2, y: 0.7)]
        // From the front it is itself.
        for (seen, was) in zip(OwnScanView.seen(front, from: 0), front) {
            XCTAssertEqual(seen.x, was.x, accuracy: 1e-9)
            XCTAssertEqual(seen.y, was.y, accuracy: 1e-9)
        }
        // From the left its left side is nearer: taller, and the whole narrower.
        let left = OwnScanView.seen(front, from: -OwnScanView.side)
        XCTAssertGreaterThan(left[3].y - left[0].y, 0.4 * 1.1)
        XCTAssertLessThan(left[2].y - left[1].y, 0.4 * 0.95)
        XCTAssertLessThan(left[1].x - left[0].x, 0.6 * 0.95)
        // From the right, the mirror of it.
        let right = OwnScanView.seen(front, from: OwnScanView.side)
        XCTAssertEqual(right[2].y - right[1].y, left[3].y - left[0].y, accuracy: 1e-9)
        XCTAssertEqual(1 - right[1].x, left[0].x, accuracy: 1e-9)
        // The angle is read back off the outline, and the outline lies in its frame.
        XCTAssertEqual(try XCTUnwrap(OwnScanView.angle(of: left, front: front)), -30, accuracy: 0.5)
        let nearly = OwnScanView.seen(front, from: -27)
        XCTAssertEqual(try XCTUnwrap(OwnScanView.angle(of: nearly, front: front)), -27, accuracy: 0.5)
        XCTAssertTrue(OwnScanView.near.contains(27))
        XCTAssertLessThan(OwnScanView.off(nearly, frame: left), 0.03)
        XCTAssertGreaterThan(OwnScanView.off(front, frame: left), 0.05)
    }

    /// From where the phone sees the work is read off its outline alone,
    /// however far away it stands (Mateusz 2026-11-16: "kąt wykonywania
    /// kolejnych ujęć jest zbyt mały"; the helper counts the angle itself).
    func testTheAngleIsReadOffTheOutlineWhateverTheDistance() throws {
        let front = [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3), CGPoint(x: 0.8, y: 0.7), CGPoint(x: 0.2, y: 0.7)]
        let shape = try XCTUnwrap(OwnScanView.shape(of: front))
        XCTAssertEqual(shape, 0.4 / 0.75 / 0.6, accuracy: 1e-9)
        for degrees in [-38.0, -30, -22, 0, 12, 30] {
            let outline = OwnScanView.seen(front, from: degrees)
            XCTAssertEqual(try XCTUnwrap(OwnScanView.turn(of: outline, shape: shape)), degrees, accuracy: 0.01)
            XCTAssertEqual(try XCTUnwrap(OwnScanView.away(outline, front: front)), 1, accuracy: 0.001)
        }
        // Twice as far away the work is half as large: the same angle.
        let small = front.map { CGPoint(x: 0.5 + ($0.x - 0.5) / 2, y: 0.5 + ($0.y - 0.5) / 2) }
        XCTAssertEqual(try XCTUnwrap(OwnScanView.turn(of: OwnScanView.seen(small, from: -30), shape: shape)), -30, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(OwnScanView.away(small, front: front)), 2, accuracy: 0.001)
        // The phone on its side: a wide picture, the lens as many half-widths shorter.
        let wide = [CGPoint(x: 0.25, y: 0.2), CGPoint(x: 0.75, y: 0.2), CGPoint(x: 0.75, y: 0.8), CGPoint(x: 0.25, y: 0.8)]
        let lens = OwnScanView.focal * 0.75
        let seen = OwnScanView.seen(wide, from: 30, aspect: 4.0 / 3, focal: lens)
        let wideShape = try XCTUnwrap(OwnScanView.shape(of: wide, aspect: 4.0 / 3))
        XCTAssertEqual(try XCTUnwrap(OwnScanView.turn(of: seen, shape: wideShape, aspect: 4.0 / 3, focal: lens)), 30, accuracy: 0.01)
    }

    /// Mateusz 2026-12-06 17:13 UTC: "Zdjęcia małych dzieł »np. 10x10
    /// cm«. Wychodzą teraz nieostre." The helper asked him nearer than
    /// the lens focuses: it goes by how far the work is and by the least
    /// distance the lens says it focuses at, where both are known.
    func testASmallWorkIsNotAskedNearerThanTheLensFocuses() throws {
        let front = [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3), CGPoint(x: 0.8, y: 0.7), CGPoint(x: 0.2, y: 0.7)]
        let small = front.map { CGPoint(x: 0.5 + ($0.x - 0.5) / 2, y: 0.5 + ($0.y - 0.5) / 2) }
        // Far from the lens's least distance, a small work is asked nearer as ever.
        XCTAssertEqual(OwnScanView.first(small, metres: 1.2, least: 0.2), .nearer)
        XCTAssertEqual(OwnScanView.first(small, metres: 0.33, least: 0.2), .nearer)
        // Near enough to it, it is taken as small as it is.
        XCTAssertEqual(OwnScanView.first(small, metres: 0.3, least: 0.2), .hold)
        XCTAssertEqual(OwnScanView.first(small, metres: 0.24, least: 0.2), .hold)
        // Nearer than the lens focuses, he is asked back, whatever the work's size.
        XCTAssertEqual(OwnScanView.first(small, metres: 0.22, least: 0.2), .close)
        XCTAssertEqual(OwnScanView.first(front, metres: 0.15, least: 0.2), .close)
        XCTAssertEqual(OwnScanView.first(front, metres: 0.5, least: 0.2), .hold)
        // A work cut off is cut off first; one not seen is not seen.
        XCTAssertEqual(OwnScanView.first(front.map { CGPoint(x: $0.x - 0.2, y: $0.y) }, metres: 0.15, least: 0.2), .farther)
        XCTAssertEqual(OwnScanView.first(nil, metres: 0.15, least: 0.2), .lost)
        // Where the LiDAR or the lens says nothing, nothing changes.
        XCTAssertEqual(OwnScanView.first(small, metres: nil, least: 0.2), .nearer)
        XCTAssertEqual(OwnScanView.first(small, metres: 0.3, least: nil), .nearer)
        XCTAssertEqual(OwnScanView.first(front, metres: 0.1, least: nil), .hold)
        XCTAssertNil(OwnReach.least(millimetres: -1))
        XCTAssertNil(OwnReach.least(millimetres: 0))
        XCTAssertEqual(OwnReach.least(millimetres: 200), 0.2)
        XCTAssertNil(OwnReach.times(metres: 0, least: 0.2))

        // How far the work is: the middle one of the depths about the
        // middle of the LiDAR's picture, its holes left out.
        let width = 20, height = 10
        var depths = [Float](repeating: 2.5, count: width * height)
        for y in 4 ..< 6 {
            for x in 8 ..< 12 { depths[y * width + x] = 0.3 }
        }
        XCTAssertEqual(try XCTUnwrap(OwnReach.middle(depths, width: width, height: height)), 0.3, accuracy: 1e-6)
        depths[4 * width + 8] = .nan
        depths[4 * width + 9] = 0
        depths[5 * width + 10] = 0.31
        XCTAssertEqual(try XCTUnwrap(OwnReach.middle(depths, width: width, height: height)), 0.3, accuracy: 1e-6)
        // Too few of them known tells nothing; nor does a picture that is none.
        for x in 8 ..< 12 { depths[4 * width + x] = .nan }
        depths[5 * width + 8] = .infinity
        XCTAssertNil(OwnReach.middle(depths, width: width, height: height))
        XCTAssertNil(OwnReach.middle(depths, width: width, height: height + 1))
        XCTAssertNil(OwnReach.middle([], width: 0, height: 0))
    }

    /// What is begun of a scan's first photograph while he walks round
    /// the work stays through its side photographs (1.145.560 let go of
    /// it at the first of them, and nothing was sooner), and goes with
    /// the photograph.
    func testWhatIsBegunOfTheFirstPhotographStaysThroughTheSides() {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { _ in }
        let first = Data([1, 2, 3]), other = Data([1, 2, 4])
        let begun = OwnAhead(file: first, raw: nil, picture: picture)
        XCTAssertEqual(OwnAhead.kept(begun, first: first)?.file, first)
        XCTAssertNil(OwnAhead.kept(begun, first: other))
        XCTAssertNil(OwnAhead.kept(begun, first: nil))
        XCTAssertNil(OwnAhead.kept(nil, first: first))
        begun.drop()
    }

    /// The scan's pair with the phone's flash is for where no wall and no
    /// mount tells the room's light (Mateusz 2026-12-06 18:25 UTC: "na
    /// pewno 5 jeżeli zadziała"): the wall's word in the first photograph
    /// spares it, a mount's does not (under glass the room lies on it
    /// there), nor does no word at all.
    func testTheWallsWordSparesTheScanItsPair() {
        var told = ScanCore.Even(
            light: [0, -0.3, 0.2, 0, 0, 0], red: [0, 0, 0], blue: [0, 0, 0], at: [0.5, 0.5],
            left: 0.03, sides: 4, spread: 1.5
        )
        // (A wall's word, the same from a little further out.)
        XCTAssertTrue(OwnAhead.spares(OwnAhead.Light(field: told, sure: true)))
        // What the scan notes of it, and of a photograph that told nothing.
        let said = OwnAhead.Light(field: told, sure: true, seconds: 1.234).told
        XCTAssertEqual(said["sure"] as? Bool, true)
        XCTAssertEqual(said["seconds"] as? Double, 1.23)
        XCTAssertEqual(said["spread"] as? Double, 1.5)
        XCTAssertEqual(said["border"] as? Bool, false)
        XCTAssertNil(said["why"])
        let nothing = OwnAhead.Light(seconds: 2, why: "cut").told
        XCTAssertEqual(nothing["why"] as? String, "cut")
        XCTAssertEqual(nothing["sure"] as? Bool, false)
        XCTAssertNil(nothing["spread"])
        XCTAssertFalse(OwnAhead.spares(OwnAhead.Light(field: told, sure: false)))
        told.border = true
        XCTAssertFalse(OwnAhead.spares(OwnAhead.Light(field: told, sure: true)))
        told.border = false
        told.lamp = true
        XCTAssertFalse(OwnAhead.spares(OwnAhead.Light(field: told, sure: true)))
        XCTAssertFalse(OwnAhead.spares(OwnAhead.Light()))
        XCTAssertFalse(OwnAhead.spares(nil))
        XCTAssertTrue(OwnPair.spared)

        // His two scans of 1.145.563: the model found no work in the
        // first photograph, or one that leant as the camera's outline did
        // not, and no light was read. It is read by the outline then.
        let outline: [[Double]] = [[0.2, 0.3], [0.8, 0.3], [0.8, 0.9], [0.2, 0.9]]
        let alone = OwnAhead.reads(nil, outline: outline, aspect: 0.75)
        XCTAssertEqual(alone?.by, "outline")
        XCTAssertEqual(alone?.work, outline)
        XCTAssertNil(alone?.surround)
        XCTAssertNil(OwnAhead.reads(nil, outline: nil, aspect: 0.75))
        // The model's corners, borne out by the outline, are the ones gone by.
        let model = OwnLocalCut.Found(work: [[0.21, 0.31], [0.79, 0.31], [0.79, 0.89], [0.21, 0.89]], surround: nil)
        let borne = OwnAhead.reads(model, outline: outline, aspect: 0.75)
        XCTAssertNil(borne?.by)
        XCTAssertEqual(borne?.work, model.work)
        XCTAssertEqual(OwnAhead.reads(model, outline: nil, aspect: 0.75)?.work, model.work)
        // …and ones that lean as it did not give way to it.
        let leaning = OwnLocalCut.Found(work: [[0.2, 0.2], [0.8, 0.35], [0.8, 0.75], [0.2, 0.9]], surround: nil)
        XCTAssertEqual(OwnAhead.reads(leaning, outline: outline, aspect: 0.75)?.by, "outline")
        XCTAssertEqual(OwnAhead.Light(field: told, sure: true, by: "outline").told["by"] as? String, "outline")
    }

    /// What the helper says (Mateusz 2026-11-16 09:52 UTC: "Czy pomocnik
    /// przy aparacie mówi żeby zbliżyć się do dzieła, oddalić? Mógłby to
    /// robić?").
    func testTheHelperSaysWhereToStand() throws {
        let front = [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3), CGPoint(x: 0.8, y: 0.7), CGPoint(x: 0.2, y: 0.7)]
        // The first photograph: whole, large enough, from the front.
        XCTAssertEqual(OwnScanView.first(nil), .lost)
        XCTAssertEqual(OwnScanView.first(front), .hold)
        XCTAssertEqual(OwnScanView.first(OwnScanView.seen(front, from: -3)), .hold)
        XCTAssertEqual(OwnScanView.first(front.map { CGPoint(x: 0.5 + ($0.x - 0.5) / 2, y: 0.5 + ($0.y - 0.5) / 2) }), .nearer)
        XCTAssertEqual(OwnScanView.first(front.map { CGPoint(x: $0.x - 0.2, y: $0.y) }), .farther)
        XCTAssertEqual(OwnScanView.first(OwnScanView.seen(front, from: -12)), .straight)
        // A further frame's chart of inks is taken a little from the side
        // too (Mateusz 2026-12-20 22:33 UTC: "zdjęcie na wprost lub pod
        // lekkim kątem"), and from no further.
        XCTAssertEqual(OwnScanView.first(OwnScanView.seen(front, from: -12), askew: OwnScanView.slight), .hold)
        XCTAssertEqual(OwnScanView.first(OwnScanView.seen(front, from: 15), askew: OwnScanView.slight), .hold)
        XCTAssertEqual(OwnScanView.first(OwnScanView.seen(front, from: -30), askew: OwnScanView.slight), .straight)
        let leaning = [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3), CGPoint(x: 0.74, y: 0.7), CGPoint(x: 0.26, y: 0.7)]
        XCTAssertEqual(OwnScanView.first(leaning), .level)
        // The phone says itself how it leans: with its top and bottom
        // unlike and the phone upright all the same, the work is no
        // rectangle, and its photograph is taken (Mateusz 2026-11-19
        // 10:24 UTC, a photograph with its corners cut off, as the camera
        // outlined it: "Takiego zdjęcia nie mogę zeskanować").
        let cut = [CGPoint(x: 0.237, y: 0.172), CGPoint(x: 0.725, y: 0.224), CGPoint(x: 0.803, y: 0.811), CGPoint(x: 0.195, y: 0.803)]
        XCTAssertEqual(OwnScanView.first(cut), .level)
        XCTAssertEqual(OwnScanView.first(cut, lean: 12), .level)
        XCTAssertEqual(OwnScanView.first(cut, lean: -7), .level)
        XCTAssertEqual(OwnScanView.first(cut, lean: 2.5), .hold)
        XCTAssertEqual(OwnScanView.first(cut, lean: -OwnScanView.plumb), .hold)
        XCTAssertEqual(OwnScanView.first(leaning, lean: 0), .hold)
        // Upright says nothing of the side it is seen from, of its size,
        // or of a work the camera does not see.
        XCTAssertEqual(OwnScanView.first(OwnScanView.seen(front, from: -12), lean: 0), .straight)
        XCTAssertEqual(OwnScanView.first(front.map { CGPoint(x: $0.x - 0.2, y: $0.y) }, lean: 0), .farther)
        XCTAssertEqual(OwnScanView.first(nil, lean: 0), .lost)
        XCTAssertEqual(OwnScanView.first(front, lean: 30), .hold)
        // A work lying on a table, the phone over it (Mateusz 2026-11-19
        // 11:04 UTC: "może także gdy poziomo - np. odbitka leżąca na
        // stole"): level, the photograph is taken whatever the outline's
        // sides, for the phone is square over the work both ways. Not
        // level, it is the phone that leans, whichever sides differ.
        XCTAssertEqual(OwnScanView.first(cut, lean: 88), .hold)
        XCTAssertEqual(OwnScanView.first(cut, lean: -(90 - OwnScanView.plumb)), .hold)
        XCTAssertEqual(OwnScanView.first(cut, lean: 80), .level)
        XCTAssertEqual(OwnScanView.first(OwnScanView.seen(front, from: -12), lean: 89), .hold)
        XCTAssertEqual(OwnScanView.first(OwnScanView.seen(front, from: -12), lean: 70), .level)
        XCTAssertEqual(OwnScanView.first(front, lean: 70), .hold)
        XCTAssertEqual(OwnScanView.first(front.map { CGPoint(x: $0.x - 0.2, y: $0.y) }, lean: 90), .farther)
        XCTAssertTrue(OwnScanView.down(60))
        XCTAssertTrue(OwnScanView.down(-90))
        XCTAssertFalse(OwnScanView.down(30))
        XCTAssertFalse(OwnScanView.down(nil))
        // Before a rectangle on the wall its outline asks no more of him
        // than upright does, but where it all but fills the picture.
        let pitched = { (height: Double, degrees: Double) -> Double in
            2 * height / 0.75 / OwnScanView.focal * sin(degrees * .pi / 180)
        }
        XCTAssertLessThan(pitched(0.8, OwnScanView.plumb), OwnScanView.askew)
        XCTAssertGreaterThan(pitched(0.9, OwnScanView.plumb), OwnScanView.askew)
        // How the phone leans, by its own sense of gravity: upright, on
        // its side, leaning back, looking down at a table.
        XCTAssertEqual(try XCTUnwrap(OwnScanGuide.leaning(gravity: (0, -1, 0))), 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(OwnScanGuide.leaning(gravity: (1, 0, 0))), 0, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(OwnScanGuide.leaning(gravity: (-0.6, -0.8, 0))), 0, accuracy: 1e-9)
        let back = 10 * Double.pi / 180
        XCTAssertEqual(try XCTUnwrap(OwnScanGuide.leaning(gravity: (0, -cos(back), -sin(back)))), 10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(OwnScanGuide.leaning(gravity: (cos(back), 0, sin(back)))), -10, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(OwnScanGuide.leaning(gravity: (0, 0, -1))), 90, accuracy: 1e-9)
        XCTAssertNil(OwnScanGuide.leaning(gravity: (0, 0, 0)))

        // Seen and not taken for a while (asked to stand before it, as it
        // should be and not lasting, the outline in and out of sight): he
        // is given the shutter. What he can mend himself starts the count
        // anew, and so does the work out of sight for long.
        var stuck = OwnScanStuck()
        let then = Date(timeIntervalSinceReferenceDate: 1000)
        XCTAssertFalse(stuck.take(.straight, at: then))
        XCTAssertFalse(stuck.take(.hold, at: then + 2))
        XCTAssertFalse(stuck.take(.lost, lost: 0.4, at: then + 3))
        XCTAssertFalse(stuck.take(.level, at: then + OwnScanStuck.patience))
        XCTAssertTrue(stuck.take(.straight, at: then + OwnScanStuck.patience + 0.2))
        XCTAssertFalse(stuck.take(.nearer, at: then + 8))
        XCTAssertFalse(stuck.take(.level, at: then + 13))
        XCTAssertFalse(stuck.take(.lost, lost: 2, at: then + 14))
        XCTAssertFalse(stuck.take(.level, at: then + 19.5))
        XCTAssertFalse(stuck.take(.hold, at: then + 20.5))
        XCTAssertTrue(stuck.take(.hold, at: then + 26))
        XCTAssertFalse(stuck.take(.farther, at: then + 27))
        XCTAssertFalse(stuck.take(.lost, at: then + 40))
        // And told so, under the word that says what the camera waits for.
        var asked = OwnScanLook(number: 1)
        asked.advice = .level
        XCTAssertEqual(asked.pill?.text, "Trzymaj telefon prosto")
        // (The one line under the picture is the step's, whatever is asked.)
        XCTAssertEqual(asked.said(), "Stań na wprost dzieła. Zdjęcie zrobi się samo.")
        asked.manual = true
        XCTAssertEqual(asked.pill?.text, "Trzymaj telefon prosto")
        XCTAssertEqual(asked.said(), "Zrób zdjęcie przyciskiem")
        asked.advice = .straight
        XCTAssertEqual(asked.pill?.text, "Stań na wprost")
        XCTAssertEqual(asked.said(), "Zrób zdjęcie przyciskiem")
        asked.manual = false
        asked.advice = .hold
        XCTAssertEqual(asked.pill?.text, "Nie ruszaj telefonu")
        XCTAssertEqual(asked.said(taking: .front), "Robię zdjęcie na wprost")

        // The one from the left: on to the left, there, too far, back.
        let left = -OwnScanView.side
        XCTAssertEqual(OwnScanView.side(target: left, angle: 0), .go(left: true))
        XCTAssertEqual(OwnScanView.side(target: left, angle: -15), .go(left: true))
        XCTAssertEqual(OwnScanView.side(target: left, angle: -24), .hold)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -36), .hold)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -45), .go(left: false))
        // The one from the right starts where the left one was taken.
        XCTAssertEqual(OwnScanView.side(target: OwnScanView.side, angle: -30), .go(left: false))
        XCTAssertEqual(OwnScanView.side(target: OwnScanView.side, angle: 29), .hold)
        XCTAssertEqual(OwnScanView.side(target: OwnScanView.side, angle: 44), .go(left: true))
        // Standing right, but too far away or with the work cut off.
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, away: 1.5), .nearer)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, away: 1.2), .hold)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, fits: false), .farther)
        // Standing right with the phone looking past the work: the work's
        // middle is to be in the sight (Mateusz 2026-11-16 13:35 UTC).
        XCTAssertEqual(OwnScanView.offAim(front), 0, accuracy: 1e-9)
        XCTAssertEqual(OwnScanView.offAim(front.map { CGPoint(x: $0.x + 0.2, y: $0.y) }), 0.2, accuracy: 1e-9)
        XCTAssertEqual(OwnScanView.offAim(front.map { CGPoint(x: $0.x, y: $0.y + 0.15) }), 0.2, accuracy: 1e-9)
        XCTAssertEqual(OwnScanView.offAim(front.map { CGPoint(x: $0.x + 0.15, y: $0.y) }, aspect: 4.0 / 3), 0.2, accuracy: 1e-9)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, aim: 0.05), .hold)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, aim: 0.2), .aim)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, aim: 0.13), .aim)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, aim: 0.13, held: true), .hold)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -10, aim: 0.2), .go(left: true))
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, fits: false, aim: 0.3), .aim)
        // And its four corners seen ("łapanie narożników"): on the way
        // there they are not waited for.
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, seen: false), .corners)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, seen: false, held: true), .corners)
        XCTAssertEqual(OwnScanView.side(target: left, angle: -10, seen: false), .go(left: true))
        // Walking to the left turns the phone to the right. Turned to the
        // left instead (the way the arrows point), it was turned, not
        // walked with ("Odruchem przy pokazanych strzałkach jest samo
        // przekręcenie telefonu w lewo").
        XCTAssertEqual(OwnScanView.side(target: left, angle: 0, stray: 14), .turned(left: true))
        XCTAssertEqual(OwnScanView.side(target: left, angle: 0, stray: 6), .go(left: true))
        XCTAssertEqual(OwnScanView.side(target: left, angle: -12, stray: -14), .go(left: true))
        XCTAssertEqual(OwnScanView.side(target: OwnScanView.side, angle: -30, stray: -14), .turned(left: false))
        XCTAssertEqual(OwnScanView.side(target: OwnScanView.side, angle: -10, stray: 20), .go(left: false))
        // Too far to the left and coming back: the phone turns to the left.
        XCTAssertEqual(OwnScanView.side(target: left, angle: -45, stray: 12), .go(left: false))
        XCTAssertEqual(OwnScanView.side(target: left, angle: -30, stray: 14), .hold)

        // The words: no shutter but when the work's edges are not found.
        var look = OwnScanLook(number: 2)
        // The first photograph is taken: round the work, either way
        // (Mateusz 2026-11-18 14:03 UTC: "po zdjęciu na wprost można
        // pójść w lewo albo w prawo").
        look.advice = .either
        look.angle = 0
        XCTAssertNil(look.pill)
        XCTAssertTrue(look.either)
        XCTAssertNil(look.walk)
        XCTAssertEqual(look.said(), "Obejdź dzieło łukiem. Zdjęcia zrobią się same.")
        look.advice = .go(left: true)
        look.angle = -10
        XCTAssertNil(look.pill)
        XCTAssertFalse(look.either)
        XCTAssertEqual(look.said(), "Obejdź dzieło łukiem. Zdjęcia zrobią się same.")
        XCTAssertEqual(look.walk, true)
        // Beyond where the photograph is taken: back a little.
        look.advice = .go(left: false)
        look.angle = -45
        XCTAssertEqual(look.pill?.text, "Wróć trochę")
        XCTAssertEqual(look.walk, false)
        // The left has its photograph: the right now.
        look.left = true
        look.angle = -30
        XCTAssertEqual(look.said(), "Lewa strona gotowa. Teraz prawa.")
        look.left = false
        look.right = true
        look.advice = .go(left: true)
        look.angle = 30
        XCTAssertEqual(look.said(), "Prawa strona gotowa. Teraz lewa.")
        look.right = false
        look.angle = -10
        // The phone turned where he was to walk, or held another way than
        // at the first photograph (Mateusz 2026-11-16 15:02 UTC).
        look.advice = .turned(left: true)
        XCTAssertEqual(look.pill?.text, "Nie obracaj telefonu")
        XCTAssertEqual(look.walk, true)
        look.advice = .rolled
        XCTAssertEqual(look.pill?.text, "Nie obracaj telefonu")
        XCTAssertNil(look.walk)
        look.advice = .nearer
        XCTAssertEqual(look.pill?.text, "Podejdź bliżej")
        // A sign in the work's middle says the same (`OwnStepSign`): the
        // work is to grow in the picture, or to be smaller in it.
        XCTAssertEqual(look.grows, true)
        look.advice = .aim
        XCTAssertEqual(look.pill?.text, "Wyceluj w dzieło")
        XCTAssertNil(look.grows)
        look.advice = .corners
        XCTAssertEqual(look.pill?.text, "Pokaż całe dzieło")
        look.manual = true
        XCTAssertEqual(look.said(), "Zrób zdjęcie przyciskiem, gdy widać całe dzieło")
        look.manual = false
        look.advice = .farther
        XCTAssertEqual(look.pill?.text, "Odsuń się")
        XCTAssertEqual(look.grows, false)
        look.advice = .close
        XCTAssertEqual(look.grows, false)
        look.advice = .hold
        XCTAssertTrue(look.matched)
        XCTAssertEqual(look.said(taking: .side), "Robię zdjęcie z boku")
        XCTAssertEqual(look.said(taking: .last), "Ostatnie zdjęcia, lampa błyśnie")
        look.advice = .lost
        XCTAssertNil(look.pill)
        look.manual = true
        XCTAssertEqual(look.said(), "Zrób zdjęcie przyciskiem, gdy widać całe dzieło")
        // Little light is said in the step's line, and stays there.
        look.manual = false
        look.dim = true
        XCTAssertEqual(look.said(), "Mało światła. Doświetl dzieło, jeśli możesz.")

        // The way to step: three arrowheads in the work's middle, the far
        // one small at the top and the near one large, pointing into the
        // picture and lit from the near one for "come nearer", pointing
        // out of it and lit from the far one for "step back".
        let square = [CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.25), CGPoint(x: 0.75, y: 0.75), CGPoint(x: 0.25, y: 0.75)]
        let field = CGSize(width: 400, height: 400)
        let sign = OwnStepSign.large
        let into = OwnStepSign.marks(nearer: true, in: sign)
        let away = OwnStepSign.marks(nearer: false, in: sign)
        XCTAssertEqual(into.count, 3)
        XCTAssertEqual(away.count, 3)
        for row in 0 ..< 3 {
            XCTAssertLessThan(into[row].tip.y, into[row].from.y)
            XCTAssertGreaterThan(away[row].tip.y, away[row].from.y)
            XCTAssertEqual(into[row].tip.x, sign.width / 2, accuracy: 1e-9)
            XCTAssertEqual(into[row].from.y, into[row].to.y, accuracy: 1e-9)
            XCTAssertEqual(into[row].step, 2 - row)
            XCTAssertEqual(away[row].step, row)
            // (Each within the sign, its line's width and all.)
            for mark in [into[row], away[row]] {
                let slack: CGFloat = mark.line / 2 - 1e-6
                let right: CGFloat = sign.width - slack
                let foot: CGFloat = sign.height - slack
                for point in [mark.from, mark.tip, mark.to] {
                    XCTAssertGreaterThanOrEqual(point.x, slack)
                    XCTAssertLessThanOrEqual(point.x, right)
                    XCTAssertGreaterThanOrEqual(point.y, slack)
                    XCTAssertLessThanOrEqual(point.y, foot)
                }
            }
        }
        for row in 1 ..< 3 {
            let wide: CGFloat = into[row].to.x - into[row].from.x
            let before: CGFloat = into[row - 1].to.x - into[row - 1].from.x
            XCTAssertGreaterThan(wide, before)
            XCTAssertGreaterThan(into[row].tip.y, into[row - 1].from.y)
            XCTAssertGreaterThan(away[row].from.y, away[row - 1].tip.y)
        }
        XCTAssertTrue(OwnStepSign.marks(nearer: true, in: .zero).isEmpty)
        XCTAssertEqual(OwnStepSign.marks(nearer: true, in: OwnStepSign.small).count, 3)
        // It stands in the work's middle, and within the picture where
        // the work is half out of it.
        XCTAssertEqual(OwnStepSign.place(square, in: field), CGPoint(x: 200, y: 200))
        let aside = square.map { CGPoint(x: $0.x - 0.6, y: $0.y + 0.6) }
        let held = OwnStepSign.place(aside, in: field)
        XCTAssertEqual(held?.x ?? 0, sign.width / 2 + 8, accuracy: 1e-9)
        XCTAssertEqual(held?.y ?? 0, 400 - sign.height / 2 - 8, accuracy: 1e-9)
        XCTAssertNil(OwnStepSign.place(Array(square.prefix(3)), in: field))
        XCTAssertNil(OwnStepSign.place(square, in: CGSize(width: 100, height: 100)))
        // The chart's tick stands on its line's corner, right and down.
        XCTAssertEqual(OwnChartMark.place(square, in: field), CGPoint(x: 300 + OwnChartMark.gap, y: 300 + OwnChartMark.gap))
    }

    /// The outline's corners in their order, on the screen and as the world
    /// stands when the phone is held on its side; the work among other
    /// rectangles in the picture.
    func testTheOutlineIsOrderedTurnedAndFollowed() {
        let front = [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3), CGPoint(x: 0.8, y: 0.7), CGPoint(x: 0.2, y: 0.7)]
        XCTAssertEqual(OwnScanView.ordered([front[2], front[0], front[3], front[1]]), front)
        for quarter in [1, -1, 0] {
            for corner in front {
                let back = OwnScanView.shown(OwnScanView.upright(corner, quarter: quarter), quarter: quarter)
                XCTAssertEqual(back.x, corner.x, accuracy: 1e-9)
                XCTAssertEqual(back.y, corner.y, accuracy: 1e-9)
            }
        }
        // The phone's top to the left: the screen's top edge is the world's
        // left, its right edge the world's top (Mateusz 2026-11-16: "Nie
        // obsługuje robienia zdjęcia w poziomie": they were the other way
        // round, the world upside down).
        let turned = OwnScanView.upright(CGPoint(x: 0.2, y: 0.3), quarter: 1)
        XCTAssertEqual(turned.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(turned.y, 0.8, accuracy: 1e-9)
        let top = OwnScanView.upright(CGPoint(x: 0.5, y: 0.05), quarter: 1)
        XCTAssertLessThan(top.x, 0.1)
        let right = OwnScanView.upright(CGPoint(x: 0.95, y: 0.5), quarter: 1)
        XCTAssertLessThan(right.y, 0.1)
        // Its top to the right: the other way.
        XCTAssertGreaterThan(OwnScanView.upright(CGPoint(x: 0.5, y: 0.05), quarter: -1).x, 0.9)
        // A tall work on the screen is a tall work in the world with the
        // phone upright only: on its side the outline is ordered anew.
        let world = OwnScanView.ordered(front.map { OwnScanView.upright($0, quarter: 1) })
        XCTAssertEqual(world[0].x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(world[0].y, 0.2, accuracy: 1e-9)
        XCTAssertEqual(world[2].x, 0.7, accuracy: 1e-9)
        XCTAssertEqual(world[2].y, 0.8, accuracy: 1e-9)
        // A work seen from the left on the screen of a phone on its side
        // is seen from the left in the world: its left side the taller.
        let seen = OwnScanView.seen(front, from: -30, aspect: 4.0 / 3, focal: OwnScanView.focal * 0.75)
        let screen = seen.map { OwnScanView.shown($0, quarter: 1) }
        let back = OwnScanView.ordered(screen.map { OwnScanView.upright($0, quarter: 1) })
        let sides = OwnScanView.sides(back, aspect: 4.0 / 3)
        XCTAssertGreaterThan(sides.left, sides.right)
        // On the screen that taller side lies along the top edge.
        XCTAssertLessThan(screen[0].y, 0.5)
        XCTAssertLessThan(screen[3].y, 0.5)

        // The largest rectangle is the work, until one is followed.
        let door = [CGPoint(x: 0.05, y: 0.1), CGPoint(x: 0.95, y: 0.1), CGPoint(x: 0.95, y: 0.95), CGPoint(x: 0.05, y: 0.95)]
        XCTAssertEqual(OwnCameraSession.area(front), 0.24, accuracy: 1e-9)
        XCTAssertEqual(OwnCameraSession.work(among: [front, door], last: nil), door)
        let moved = front.map { CGPoint(x: $0.x + 0.03, y: $0.y - 0.02) }
        XCTAssertNil(OwnCameraSession.work(among: [], last: front))
        // One a little larger about it (its frame) does not take over.
        let framed = [CGPoint(x: 0.27, y: 0.17), CGPoint(x: 0.73, y: 0.17), CGPoint(x: 0.73, y: 0.83), CGPoint(x: 0.27, y: 0.83)]
        XCTAssertEqual(OwnCameraSession.work(among: [framed, moved], last: front), moved)
        // His painting of bottles, 2026-11-16: the rectangle painted in
        // its middle was followed; the work about it takes over.
        XCTAssertTrue(OwnCameraSession.part(front, of: door))
        XCTAssertFalse(OwnCameraSession.part(front, of: framed))
        XCTAssertFalse(OwnCameraSession.part(moved.map { CGPoint(x: $0.x + 0.3, y: $0.y) }, of: door))
        XCTAssertEqual(OwnCameraSession.work(among: [door, moved], last: front), door)
        // The wall about the work, running out of the picture, is not it,
        // whether first seen or followed.
        let wall = [CGPoint(x: 0, y: 0.08), CGPoint(x: 0.97, y: 0.12), CGPoint(x: 0.97, y: 0.9), CGPoint(x: 0.1, y: 0.95)]
        XCTAssertFalse(OwnCameraSession.whole(wall))
        XCTAssertEqual(OwnCameraSession.work(among: [wall, front], last: nil), front)
        XCTAssertEqual(OwnCameraSession.work(among: [wall, front], last: wall), front)
        XCTAssertEqual(OwnCameraSession.work(among: [wall], last: nil), wall)
        // The work slips a look and a part of it is found: it stays for a
        // few looks, then the part is what there is.
        var shown: [CGPoint]? = door
        var missed = 0
        for _ in 0 ..< OwnCameraSession.patience {
            (shown, missed) = OwnCameraSession.kept(OwnCameraSession.work(among: [front], last: shown), was: shown, missed: missed)
            XCTAssertEqual(shown, door)
        }
        (shown, missed) = OwnCameraSession.kept(OwnCameraSession.work(among: [front], last: shown), was: shown, missed: missed)
        XCTAssertEqual(shown, front)
        XCTAssertEqual(missed, 0)
        // Nothing found is nothing shown, at once.
        XCTAssertNil(OwnCameraSession.kept(nil, was: door, missed: 0).outline)
    }

    /// Mateusz 2026-12-07 08:34 UTC: "Gdy w kadrze jest kilka dzieł - to
    /// czy możemy jakoś wybrać to które chcemy skanować? Teraz ramka
    /// skacze między dziełami."
    func testAmongSeveralWorksTheOneAimedAtOrPointedAtIsTheWork() {
        func box(_ left: Double, _ top: Double, _ right: Double, _ bottom: Double) -> [CGPoint] {
            [CGPoint(x: left, y: top), CGPoint(x: right, y: top), CGPoint(x: right, y: bottom), CGPoint(x: left, y: bottom)]
        }
        // The one he aims at, and a larger one beside it.
        let aimed = box(0.2, 0.3, 0.62, 0.7), beside = box(0.66, 0.1, 0.97, 0.9)
        XCTAssertGreaterThan(OwnCameraSession.area(beside), OwnCameraSession.area(aimed))
        XCTAssertTrue(OwnCameraSession.holds(aimed, CGPoint(x: 0.5, y: 0.5)))
        XCTAssertFalse(OwnCameraSession.holds(beside, CGPoint(x: 0.5, y: 0.5)))
        XCTAssertEqual(OwnCameraSession.work(among: [beside, aimed], last: nil), aimed)
        // Two works lie apart; a work and its frame do not.
        let frame = box(0.17, 0.27, 0.65, 0.73)
        XCTAssertTrue(OwnCameraSession.apart(aimed, beside))
        XCTAssertFalse(OwnCameraSession.apart(aimed, frame))
        XCTAssertTrue(OwnCameraSession.several([aimed, beside]))
        XCTAssertFalse(OwnCameraSession.several([aimed, frame]))
        XCTAssertFalse(OwnCameraSession.several([aimed]))
        // The one followed slips a look: the outline does not go to the
        // other at once, and does when it stays away.
        var shown: [CGPoint]? = aimed
        var missed = 0
        for _ in 0 ..< OwnCameraSession.away {
            (shown, missed) = OwnCameraSession.kept(OwnCameraSession.work(among: [beside], last: shown), was: shown, missed: missed)
            XCTAssertEqual(shown, aimed)
        }
        (shown, missed) = OwnCameraSession.kept(OwnCameraSession.work(among: [beside], last: shown), was: shown, missed: missed)
        XCTAssertEqual(shown, beside)
        XCTAssertEqual(missed, 0)
        // He points at the one beside: only what lies about the point counts.
        let point = CGPoint(x: 0.8, y: 0.5)
        XCTAssertEqual(OwnCameraSession.pointed([aimed, beside], paper: aimed, at: point).found, [beside])
        XCTAssertNil(OwnCameraSession.pointed([aimed, beside], paper: aimed, at: point).paper)
        XCTAssertEqual(OwnCameraSession.pointed([aimed, beside], paper: aimed, at: CGPoint(x: 0.4, y: 0.5)).paper, aimed)
        // One he pointed at stays the work where it runs out of the
        // picture beside a whole one, and for a while when it is not found.
        let cut = box(0.7, 0.1, 1.0, 0.9)
        XCTAssertFalse(OwnCameraSession.whole(cut))
        XCTAssertEqual(OwnCameraSession.work(among: [aimed, cut], last: cut), aimed)
        XCTAssertEqual(OwnCameraSession.work(among: [aimed, cut], last: cut, held: true), cut)
        XCTAssertEqual(OwnCameraSession.kept(nil, was: beside, missed: 0, chosen: true).outline, beside)
        XCTAssertNil(OwnCameraSession.kept(nil, was: beside, missed: OwnCameraSession.stays, chosen: true).outline)
        XCTAssertNil(OwnCameraSession.kept(nil, was: beside, missed: 0).outline)
        // And he is told he can point, under the picture.
        var look = OwnScanLook()
        look.several = true
        XCTAssertEqual(look.said(), "Kilka dzieł w kadrze. Stuknij to, które skanujesz.")
    }

    /// Mateusz 2026-12-07 08:34 UTC: "gdy przy pierwszym zdjęciu w trakcie
    /// licznika ruszę telefonem, to przerwij proces robienia skanu."
    func testThePhoneMovingWhileTheFirstPhotographIsTakenGivesItUp() {
        let none = (x: 0.0, y: 0.0, z: 0.0)
        // A hand that holds it still: it trembles, and is not moved.
        var held = OwnShotStill()
        for n in 0 ..< 120 {
            let way = n % 2 == 0 ? 1.0 : -1.0
            XCTAssertFalse(held.moved(rate: (0.03 * way, -0.02 * way, 0.01 * way), push: (0.01, 0.02 * way, 0), at: Double(n) / 30))
        }
        // Turned slowly away: given up once it looks elsewhere.
        var turning = OwnShotStill()
        var when: Double?
        for n in 0 ..< 90 where when == nil {
            if turning.moved(rate: (0, 0.03, 0), push: none, at: Double(n) / 30) { when = Double(n) / 30 }
        }
        XCTAssertEqual(when ?? 0, OwnShotStill.turn * .pi / 180 / 0.03, accuracy: 0.1)
        XCTAssertGreaterThan(turning.turned, OwnShotStill.turn)
        // A jolt: at once, but for the moment the shutter is pressed in.
        var jolted = OwnShotStill()
        XCTAssertFalse(jolted.moved(rate: (0.7, 0, 0), push: none, at: 0))
        XCTAssertTrue(jolted.moved(rate: (0.7, 0, 0), push: none, at: OwnShotStill.grace + 0.01))
        // A step to the side: the phone is pushed along.
        var stepped = OwnShotStill()
        var pushed = false
        for n in 0 ..< 12 { pushed = stepped.moved(rate: none, push: (0.3, 0, 0), at: Double(n) / 30) }
        XCTAssertTrue(pushed)
        // The press of the shutter alone is none.
        var pressed = OwnShotStill()
        for n in 0 ..< 30 {
            XCTAssertFalse(pressed.moved(rate: none, push: (n < 4 ? 0.3 : 0, 0, 0), at: Double(n) / 30))
        }
        // He is told, and the word stays to be read before another asks
        // something; held still again, the photograph is taken anew at once.
        let start = Date(timeIntervalSince1970: 1_000)
        var steady = OwnScanSteady()
        steady.say(.moved, at: start)
        XCTAssertEqual(steady.take(.nearer, at: start + 0.1), .moved)
        XCTAssertEqual(steady.take(.nearer, at: start + 0.5), .moved)
        XCTAssertEqual(steady.take(.nearer, at: start + 1.3), .nearer)
        steady.say(.moved, at: start)
        XCTAssertEqual(steady.take(.hold, at: start + 0.1), .moved)
        XCTAssertEqual(steady.take(.hold, at: start + 0.4), .hold)
        var look = OwnScanLook()
        look.advice = .moved
        XCTAssertEqual(look.pill?.text, "Telefon się poruszył")
        XCTAssertEqual(look.said(), "Zdjęcie przerwane. Zrobię je od nowa.")
    }

    /// His scans of 2026-12-06: the model's corners of a mount under glass
    /// and of a canvas with a chart on its edge leant as the photograph
    /// did not, and he set them again each time. The outline the camera
    /// followed tells such corners from those he kept.
    func testCornersThatLeanAsTheCamerasOutlineDidNotAreNotGoneBy() {
        let aspect = 0.75
        // A mount under glass: the model's top edge ran up to the right.
        let mount = [[0.10092, 0.27726], [0.88994, 0.21405], [0.88374, 0.82468], [0.10401, 0.81528]]
        let mountSeen = [[0.09867, 0.24986], [0.86063, 0.24452], [0.86061, 0.81396], [0.10797, 0.81026]]
        XCTAssertFalse(OwnLocalCut.borneOut(mount, by: mountSeen, aspect: aspect))
        // A canvas with a chart on its edge.
        let canvas = [[0.21771, 0.19407], [0.71484, 0.05562], [0.98764, 0.84611], [0.23268, 0.95345]]
        let canvasSeen = [[0.22104, 0.17539], [0.89316, 0.1871], [0.87222, 0.83943], [0.22873, 0.84791]]
        XCTAssertFalse(OwnLocalCut.borneOut(canvas, by: canvasSeen, aspect: aspect))
        // The same canvas taken from a little below: both lean alike.
        let kept = [[0.10083, 0.2005], [0.91622, 0.19354], [0.89618, 0.95481], [0.1536, 0.97206]]
        let keptSeen = [[0.125, 0.20703], [0.90972, 0.21094], [0.88194, 0.94922], [0.15972, 0.96484]]
        XCTAssertTrue(OwnLocalCut.borneOut(kept, by: keptSeen, aspect: aspect))
        // Nothing followed (a picture from Photos): nothing to doubt them by.
        XCTAssertTrue(OwnLocalCut.borneOut(mount, by: nil, aspect: aspect))
        XCTAssertFalse(OwnLocalCut.borneOut([[0, 0], [1, 0]], by: mountSeen, aspect: aspect))
        // A still life the camera followed as a slanting shape that is no
        // work's (2026-12-06 14:08 UTC): it says nothing of the model's.
        let slanting = [[0.401, 0.24], [0.874, 0.223], [0.885, 0.922], [0.146, 0.949]]
        let still = [[0.168, 0.251], [0.874, 0.259], [0.865, 0.914], [0.165, 0.923]]
        XCTAssertNil(PhoneScan.valid(slanting))
        XCTAssertTrue(OwnLocalCut.borneOut(still, by: slanting, aspect: 4.0 / 3.0))
        XCTAssertNotNil(PhoneScan.valid(mountSeen))
        XCTAssertNotNil(PhoneScan.valid(canvasSeen))
    }

    /// His painting of a tram, 2026-12-06: the colour chart stood on its
    /// top edge, its case was the one rectangle found, and the camera
    /// drew the work's outline about the chart ("aparat łapie w prostokąt
    /// kartę koloru a nie obraz"). A chart known for one is no work.
    func testAColourChartIsNotTakenForTheWork() {
        func box(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [CGPoint] {
            [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x1, y: y1), CGPoint(x: x0, y: y1)]
        }
        // As in his screenshot: the case lying open, the 24 patches in
        // its right half, the canvas under it.
        let lying = box(0.266, 0.065, 0.679, 0.289)
        let patches = box(0.50, 0.08, 0.66, 0.27)
        let canvas = box(0.14, 0.29, 0.855, 0.97)
        XCTAssertTrue(OwnChartSeen.isChart(lying, patches: patches))
        XCTAssertTrue(OwnChartSeen.isChart(patches, patches: patches))
        // (The case's one half with the patches in it.)
        XCTAssertTrue(OwnChartSeen.isChart(box(0.48, 0.065, 0.679, 0.289), patches: patches))
        XCTAssertFalse(OwnChartSeen.isChart(canvas, patches: patches))
        // A work the chart leans against is the work.
        XCTAssertFalse(OwnChartSeen.isChart(box(0.1, 0.05, 0.9, 0.95), patches: patches))
        XCTAssertEqual(OwnChartSeen.without([lying, canvas], patches: patches), [canvas])
        XCTAssertEqual(OwnChartSeen.without([lying, canvas], patches: nil), [lying, canvas])

        // With no chart known, as it was: the case is all there is.
        XCTAssertEqual(OwnCameraSession.work(among: [lying], paper: nil, last: nil, chart: nil), lying)
        // Known, nothing is the work (he takes the photograph himself) …
        XCTAssertNil(OwnCameraSession.work(among: [lying], paper: nil, last: nil, chart: patches))
        XCTAssertNil(OwnCameraSession.work(among: [lying], paper: lying, last: lying, chart: patches))
        // … or the canvas is, found as a rectangle or as the sheet, also
        // where the chart was followed a moment ago.
        XCTAssertEqual(OwnCameraSession.work(among: [lying, canvas], paper: nil, last: lying, chart: patches), canvas)
        XCTAssertEqual(OwnCameraSession.work(among: [lying], paper: canvas, last: lying, chart: patches), canvas)
        // The sensor's picture lies on its side: its top left is the
        // upright picture's top right.
        XCTAssertEqual(OwnChartSeen.upright(x: 0, y: 0), CGPoint(x: 1, y: 0))
        XCTAssertEqual(OwnChartSeen.upright(x: 1, y: 0), CGPoint(x: 1, y: 1))
    }

    /// Mateusz 2026-11-18 08:08 UTC, a canvas with no frame ("ani z jednego
    /// ani drugiego kąta dzieło nie zostało wykryte automatycznie i
    /// musiałem robić zdjęcie ręcznie"): the rectangles found nothing in
    /// most looks, and what Vision takes for a sheet was the canvas in
    /// every one. The numbers are that scan's.
    func testACanvasWithNoFrameIsFoundAsASheet() {
        func q(_ c: [(Double, Double)]) -> [CGPoint] { c.map { CGPoint(x: $0.0, y: $0.1) } }
        let canvas = q([(0.0903, 0.0586), (0.9375, 0.0664), (0.9097, 0.8203), (0.1111, 0.8164)])
        let fromLeft = q([(0.201, 0.070), (0.875, 0.203), (0.819, 0.781), (0.188, 0.894)])
        // No rectangle: the sheet, from the front and from the side.
        XCTAssertEqual(OwnCameraSession.work(among: [], paper: canvas, last: nil), canvas)
        XCTAssertEqual(OwnCameraSession.work(among: [], paper: fromLeft, last: canvas), fromLeft)
        // From 27° to the left, as he stood: the side photograph's angle.
        let shape = OwnScanView.shape(of: canvas)!
        let turn = OwnScanView.turn(of: fromLeft, shape: shape)! - OwnScanView.turn(of: canvas, shape: shape)!
        XCTAssertEqual(turn, -27, accuracy: 2)
        XCTAssertTrue(OwnScanView.near.contains(abs(turn)))
        // The rectangles come first: a frame's outer edge stays the work
        // with the picture in it found as the sheet, and with the sheet
        // taking in the work hanging beside it (his relief, from the right).
        let frame = q([(0.10, 0.10), (0.90, 0.10), (0.90, 0.80), (0.10, 0.80)])
        let picture = q([(0.16, 0.16), (0.84, 0.16), (0.84, 0.74), (0.16, 0.74)])
        XCTAssertEqual(OwnCameraSession.work(among: [frame], paper: picture, last: nil), frame)
        let both = q([(0.03, 0.12), (0.92, 0.08), (0.92, 0.82), (0.03, 0.78)])
        XCTAssertEqual(OwnCameraSession.work(among: [frame], paper: both, last: frame), frame)
        // A rectangle that is a part of the sheet gives way to it (the
        // relief's upper half, down to the glasses on it).
        let upper = q([(0.17, 0.15), (0.78, 0.15), (0.78, 0.38), (0.17, 0.38)])
        let relief = q([(0.16, 0.14), (0.79, 0.14), (0.79, 0.77), (0.16, 0.77)])
        XCTAssertEqual(OwnCameraSession.work(among: [upper], paper: relief, last: nil), relief)
        XCTAssertEqual(OwnCameraSession.work(among: [upper], paper: relief, last: upper), relief)
        // A sheet running out of the picture, or a scrap, is none.
        let cut = q([(0.0, 0.0), (0.95, 0.0), (0.2, 0.98), (0.0, 0.98)])
        XCTAssertNil(OwnCameraSession.work(among: [], paper: cut, last: nil))
        let scrap = q([(0.05, 0.22), (0.37, 0.22), (0.37, 0.35), (0.05, 0.35)])
        XCTAssertFalse(OwnCameraSession.large(scrap))
        XCTAssertNil(OwnCameraSession.work(among: [], paper: scrap, last: nil))
        XCTAssertEqual(OwnCameraSession.work(among: [frame], paper: scrap, last: nil), frame)
        // No sheet: as it was.
        XCTAssertEqual(OwnCameraSession.work(among: [frame], paper: nil, last: nil), frame)
        XCTAssertNil(OwnCameraSession.work(among: [], paper: nil, last: frame))
    }

    /// Mateusz 2026-11-16 16:44 UTC ("etap „łączę trzy zdjęcia, usuwam
    /// odblaski” trwa bardzo długo"): each photograph of a scan goes to
    /// the server when it is taken, the sides one after another under the
    /// first's token, and the work is looked for in the first meanwhile.
    @MainActor
    func testAScansPhotographsAreSentAsTheyAreTaken() async throws {
        let demo = DemoBackend()
        func picture() -> UIImage {
            UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
                UIColor.gray.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
            }
        }
        let sending = OwnSending()
        // Nothing taken: no side photographs with the server, none looked at.
        let none = await sending.sidesSent()
        XCTAssertFalse(none)
        let unseen = await sending.looked()
        XCTAssertNil(unseen)

        var shots = OwnShots(first: picture())
        sending.send(shots, with: demo)
        let first = try await sending.photo()
        // One photograph is no scan.
        let alone = await sending.sidesSent()
        XCTAssertFalse(alone)
        shots.sides.append(picture())
        // (Each with the angle the phone counted, when it did.)
        XCTAssertNil(shots.angle(0))
        shots.angles.append(-28.4)
        XCTAssertEqual(shots.angle(0), -28.4)
        sending.send(shots, with: demo)
        shots.sides.append(picture())
        shots.angles.append(31)
        sending.send(shots, with: demo)
        // All of them again (the third taken, the steps go on): none twice.
        sending.send(shots, with: demo)
        let sent = await sending.sidesSent()
        XCTAssertTrue(sent)
        let same = try await sending.photo()
        XCTAssertEqual(same.token, first.token)
        let looked = await sending.looked()
        XCTAssertEqual(looked?.token, first.token)
        let merged = try await demo.mergeOwnPhotos(token: first.token, outline: nil, trace: ["pinned": 2.4])
        XCTAssertEqual(merged.used, 2)
        // "Na wprost": the first photograph waits again as it was taken.
        try await demo.keepOwnFirstPhoto(token: first.token)
        do {
            try await demo.keepOwnFirstPhoto(token: "none")
            XCTFail("no such photograph waits")
        } catch {}
    }

    /// "Zrób zdjęcie ponownie": the way there closes at once, and the
    /// new photograph is kept behind the work's card, which takes the
    /// work as kept (Mateusz 2026-11-16 21:48 UTC, the long "Dalej").
    @MainActor
    func testANewPhotographIsKeptBehindTheCard() async throws {
        let model = AppModel()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 30)).image { context in
            UIColor.gray.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        }
        let data = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
        let first = try await model.backend.sendOwnPhoto(data)
        let work = try await model.backend.addOwnWork(NewOwnWork(token: first.token, text: OwnDescription()))
        let next = try await model.backend.sendOwnPhoto(data)
        model.retakeOwnWork(itemID: work.id, OwnPhotoCut(token: next.token))
        XCTAssertTrue(model.ownRetaking.contains(work.id))
        XCTAssertNil(model.ownRetaken[work.id])
        for _ in 0 ..< 100 where model.ownRetaking.contains(work.id) {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertFalse(model.ownRetaking.contains(work.id))
        XCTAssertEqual(model.ownRetaken[work.id]?.id, work.id)
    }

    /// The white balance he sets where no colour chart is beside the work
    /// (Mateusz 2026-11-17 16:27 UTC: "Gdy przy robieniu zdjęcia dzieła nie
    /// zostanie wykryta karta koloru dodaj suwak regulacji balansu
    /// bieli"): the phone draws the picture as the server will make it
    /// (`imaging/balance.py`), and the number goes with the cut.
    /// The slider's middle draws the knob to itself (Mateusz 2026-11-17
    /// 21:32 UTC: "Gdy suwak jest w punkcie „0” (domyślnym) to stuknij
    /// haptyką i delikatnie przyciągnij"): near it the balance is none,
    /// past the pull it is where the finger is, and no further than the ends.
    func testTheWhiteBalanceSliderIsDrawnToTheMiddle() {
        let pull = OwnBalanceSlider.pull
        XCTAssertEqual(OwnBalanceSlider.settled(0), 0)
        XCTAssertEqual(OwnBalanceSlider.settled(pull * 0.9), 0)
        XCTAssertEqual(OwnBalanceSlider.settled(-pull * 0.9), 0)
        XCTAssertEqual(OwnBalanceSlider.settled(pull * 1.1), pull * 1.1, accuracy: 1e-12)
        XCTAssertEqual(OwnBalanceSlider.settled(-0.45), -0.45, accuracy: 1e-12)
        XCTAssertEqual(OwnBalanceSlider.settled(3), 1)
        XCTAssertEqual(OwnBalanceSlider.settled(-3), -1)
        // Gently: the pull is a small part of the way, a few points of the track.
        XCTAssertLessThanOrEqual(pull, 0.1)
        XCTAssertGreaterThanOrEqual(pull, 0.04)
    }

    /// Mateusz 2026-12-07 21:03 UTC, of a dark portrait at the chart's own
    /// light: "wyszedł zdecydowanie zbyt blady". The brightness goes below
    /// the chart's light to deeper dark tones, starts a third of the way
    /// there (21:29: "E to za mocno. 1/3 z tego wzmocnienia."), and the
    /// knob stops of itself there and at the chart's light.
    func testTheBrightnessGoesBelowTheChartsLightToDeeperDarkTones() {
        let pull = OwnBalanceSlider.pull
        XCTAssertEqual(OwnBright.middle, -0.33)
        XCTAssertEqual(OwnBrightSlider.stops, [-0.33, 0])
        XCTAssertEqual(OwnBrightSlider.settled(-3), -1)
        XCTAssertEqual(OwnBrightSlider.settled(3), 1)
        XCTAssertEqual(OwnBrightSlider.settled(-0.33 + pull * 0.9), -0.33)
        XCTAssertEqual(OwnBrightSlider.settled(-0.33 - pull * 0.9), -0.33)
        XCTAssertEqual(OwnBrightSlider.settled(pull * 0.9), 0)
        XCTAssertEqual(OwnBrightSlider.settled(-pull * 0.9), 0)
        XCTAssertEqual(OwnBrightSlider.settled(-0.7), -0.7, accuracy: 1e-12)
        XCTAssertEqual(OwnBrightSlider.settled(0.4), 0.4, accuracy: 1e-12)
        // The two stops are apart: the knob is never between two pulls.
        XCTAssertGreaterThan(abs(OwnBright.middle), 3 * pull)
        XCTAssertEqual(OwnBrightSlider.along(-1), 0)
        XCTAssertEqual(OwnBrightSlider.along(0), 0.5)
        XCTAssertEqual(OwnBrightSlider.along(1), 1)
        XCTAssertEqual(OwnBrightSlider.said(OwnBright.middle), "głębsze ciemne tony")
        XCTAssertEqual(OwnBrightSlider.said(0), "jak według wzornika")
        XCTAssertEqual(OwnBrightSlider.said(0.5), "jaśniej, jak w telefonie")
    }

    /// Mateusz 2026-12-08 17:01 UTC, of two scans of his Girl with a
    /// Pearl four minutes apart: "Sprawdź dlaczego efekt różni się
    /// kolorystycznie, który jest prawidłowy i co możemy z tym zrobić."
    /// The second was lit from the left, 3.1 times by its wall: the camera
    /// promised to even it, the pair was spared, and the scan made found
    /// no field and stayed as it was lit, with no word of it. 17:23:
    /// "Spróbuj zadziałać w obydwu sytuacjach": the camera's word and the
    /// spared pair stay, the wall is read in the photograph's light
    /// (`PhoneScanTests`), and where even that tells nothing he is told.
    func testLightLeftUnevenIsSaidAndASureWallSparesThePairHoweverUneven() {
        var look = OwnScanLook(number: 1)
        look.uneven = true
        XCTAssertEqual(look.said(), "Światło pada na dzieło nierówno. Wyrównam je w skanie.")

        var told = ScanCore.Even(
            light: [0, -0.9, 0.2, 0, 0, 0], red: [0, 0, 0], blue: [0, 0, 0], at: [0.5, 0.5],
            left: 0.06, sides: 4, spread: 2.4
        )
        XCTAssertTrue(OwnAhead.spares(OwnAhead.Light(field: told, sure: true)))
        told.spread = 3.123
        XCTAssertTrue(OwnAhead.spares(OwnAhead.Light(field: told, sure: true)))
        XCTAssertFalse(OwnAhead.spares(OwnAhead.Light(field: told, sure: false)))

        // The scan's page: the first photograph said the light differs
        // and nothing told the scan made how.
        XCTAssertTrue(OwnEven.left(first: 3.123, told: false))
        XCTAssertTrue(OwnEven.left(first: 1.6, told: false))
        XCTAssertFalse(OwnEven.left(first: 3.123, told: true))
        XCTAssertFalse(OwnEven.left(first: 1.5, told: false))
        XCTAssertFalse(OwnEven.left(first: nil, told: false))
        XCTAssertEqual(
            OwnScanResult.unevenSaid,
            "Światło padało nierówno i nie dało się go wyrównać. Najlepiej powtórz skan w równym świetle."
        )
    }

    /// Mateusz 2026-12-07 21:52 UTC: "jeżeli jedno ze zdjęć bocznych nie
    /// wyjdzie, to składaj obraz z 2 pozostałych". The scan's page says
    /// of how many photographs the scan is.
    func testTheScansPageSaysOfHowManyPhotographsTheScanIs() {
        func said(_ single: Bool, _ doubt: Bool, _ nothing: Bool, _ sides: Int) -> String {
            OwnScanResult.said(single: single, doubt: doubt, nothing: nothing, sides: sides)
        }
        XCTAssertEqual(said(false, false, false, 2), "Odbicia usunięte z trzech zdjęć")
        XCTAssertEqual(said(false, false, false, 1), "Odbicia usunięte z dwóch zdjęć")
        XCTAssertEqual(said(false, false, true, 2), "Trzy zdjęcia nie pokazały odbić")
        XCTAssertEqual(said(false, false, true, 1), "Dwa zdjęcia nie pokazały odbić")
        XCTAssertEqual(said(false, true, false, 1), "Z dwóch zdjęć, choć dzieło nie wygląda na płaskie")
        XCTAssertEqual(said(false, true, false, 2), "Z trzech zdjęć, choć dzieło nie wygląda na płaskie")
        // The photograph from the front is the one photograph, whatever the scan was of.
        XCTAssertEqual(said(true, false, false, 1), said(true, false, false, 2))
        XCTAssertEqual(said(true, true, false, 1), "Na wprost, bo dzieło nie wygląda na płaskie")
    }

    func testTheWhiteBalanceIsDrawnAsTheServerMakesItAndGoesWithTheCut() throws {
        // The server's numbers.
        let cool = OwnBalance.gains(-1), warm = OwnBalance.gains(0.5)
        XCTAssertEqual(cool.red, 0.6010027, accuracy: 1e-6)
        XCTAssertEqual(cool.green, 0.9899608, accuracy: 1e-6)
        XCTAssertEqual(cool.blue, 2.2743328, accuracy: 1e-6)
        XCTAssertEqual(warm.red, 1.2391982, accuracy: 1e-6)
        XCTAssertEqual(warm.blue, 0.6370184, accuracy: 1e-6)
        let none = OwnBalance.gains(0), far = OwnBalance.gains(7)
        XCTAssertEqual(none.red, 1, accuracy: 1e-12)
        XCTAssertEqual(none.blue, 1, accuracy: 1e-12)
        XCTAssertEqual(far.red, OwnBalance.gains(1).red, accuracy: 1e-12)

        // A grey picture, warmer and cooler: the server makes 128 of each
        // colour (141, 126, 104) at 0.5 and (101, 127, 186) at -1.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let grey = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8), format: format).image { context in
            UIColor(red: 128 / 255, green: 128 / 255, blue: 128 / 255, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        func colour(_ image: UIImage) throws -> [Int] {
            var bytes = [UInt8](repeating: 0, count: 4)
            let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
            let picture = try XCTUnwrap(image.cgImage)
            try bytes.withUnsafeMutableBytes { buffer in
                let context = try XCTUnwrap(CGContext(
                    data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            return bytes.prefix(3).map { Int($0) }
        }
        XCTAssertTrue(OwnBalance.tinted(grey, balance: 0) === grey)
        for (balance, made) in [(0.5, [141, 126, 104]), (-1.0, [101, 127, 186])] {
            let drawn = try colour(OwnBalance.tinted(grey, balance: balance))
            for (one, other) in zip(drawn, made) {
                XCTAssertEqual(Double(one), Double(other), accuracy: 3, "\(balance): \(drawn)")
            }
        }

        // It goes to the server with the corners; none says "as taken".
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let cut = OwnPhotoCut(token: "a1", balance: -0.4)
        let sent = try JSONSerialization.jsonObject(with: encoder.encode(cut)) as? [String: Any]
        XCTAssertEqual(sent?["balance"] as? Double, -0.4)
        let work = NewOwnWork(token: "a1", text: OwnDescription())
        let plain = try JSONSerialization.jsonObject(with: encoder.encode(work)) as? [String: Any]
        XCTAssertEqual(plain?["balance"] as? Double, 0)
    }

    /// The scan in one arc (Mateusz 2026-11-18 13:35 UTC: "może da się to
    /// zbudować jeszcze lepiej, intuicyjniej i szybciej"; 14:03 UTC: "po
    /// zdjęciu na wprost można pójść w lewo albo w prawo"): either side
    /// first, a side done with a photograph from where they were always
    /// taken, one more in passing on the way out.
    /// Mateusz 2026-11-18 16:11 UTC: "Może fajnie gdyby obrót w lewo/prawo
    /// się wypełniał (jak przy skanowaniu pierwszego faceID)".
    func testTheWayFillsUpAsHeWalksIt() {
        var arc = OwnScanArc()
        XCTAssertEqual(arc.filled(left: true), 0)
        XCTAssertEqual(arc.filled(left: false), 0)
        // As far as he has been, and no less for a step back.
        arc.walked(to: -9)
        arc.walked(to: -14)
        arc.walked(to: -11)
        XCTAssertEqual(arc.filled(left: true), 14)
        XCTAssertEqual(arc.filled(left: false), 0)
        // One taken in passing does not fill the side.
        arc.took(-15)
        XCTAssertEqual(arc.filled(left: true), 15)
        // The side's photograph does, to the end of where it is taken.
        arc.took(-24)
        XCTAssertEqual(arc.filled(left: true), 38)
        // On the way back the other side fills from the front.
        arc.walked(to: -10)
        XCTAssertEqual(arc.filled(left: false), 0)
        arc.walked(to: 7)
        XCTAssertEqual(arc.filled(left: false), 7)
        // No further than where a photograph is taken.
        arc.walked(to: 55)
        XCTAssertEqual(arc.filled(left: false), 38)
    }

    func testTheScanIsOneArcEitherWay() {
        var arc = OwnScanArc()
        // In front of the work: either way will do.
        XCTAssertNil(arc.target(at: 0))
        XCTAssertNil(arc.target(at: -4))
        // The side he walks to is the one meant.
        XCTAssertEqual(arc.target(at: -8), -30)
        XCTAssertEqual(arc.target(at: 9), 30)
        // On the way out one more is taken in passing, once a side.
        XCTAssertFalse(arc.early(at: 9))
        XCTAssertTrue(arc.early(at: 15))
        XCTAssertFalse(arc.early(at: 21))
        arc.took(15.2)
        XCTAssertFalse(arc.early(at: 16))
        XCTAssertTrue(arc.early(at: -16))
        // It does not make the side done: only one from 22–38° does.
        XCTAssertFalse(arc.done(left: false))
        XCTAssertEqual(arc.target(at: 18), 30)
        arc.took(27.5)
        XCTAssertTrue(arc.done(left: false))
        XCTAssertFalse(arc.done(left: true))
        XCTAssertFalse(arc.finished)
        // The right came first: the left is meant now, wherever he stands.
        XCTAssertEqual(arc.target(at: 27), -30)
        XCTAssertEqual(arc.target(at: 0), -30)
        XCTAssertEqual(OwnScanView.side(target: -30, angle: 27), .go(left: true))
        arc.took(-35)
        XCTAssertTrue(arc.finished)
        XCTAssertNil(arc.target(at: -35))
        XCTAssertEqual(arc.taken, [15.2, 27.5, -35])
        // The shutter pressed with no count of where he stands: the left, then the right.
        var byHand = OwnScanArc()
        XCTAssertEqual(byHand.next, -30)
        byHand.took(byHand.next)
        XCTAssertEqual(byHand.next, 30)
        byHand.took(byHand.next)
        XCTAssertTrue(byHand.finished)
        // A server from before it takes the first two that come: no
        // extra ones for it, nor for one that has not said which it is.
        XCTAssertTrue(OwnScanArc.extras(server: OwnScanArc.server))
        XCTAssertTrue(OwnScanArc.extras(server: "1.146.0"))
        XCTAssertFalse(OwnScanArc.extras(server: "1.145.240"))
        XCTAssertFalse(OwnScanArc.extras(server: nil))
        // A side one is taken as soon as the phone has been still a moment.
        XCTAssertFalse(OwnScanGuide.still(since: nil, now: 10))
        XCTAssertFalse(OwnScanGuide.still(since: 9.9, now: 10))
        XCTAssertTrue(OwnScanGuide.still(since: 9.8, now: 10))

        // The plan: a stretch on either side where its photograph is
        // taken, within what the dot can reach.
        let plan = CGSize(width: 300, height: 64)
        let from = OwnScanPlan.place(-OwnScanView.near.lowerBound, in: plan)
        let to = OwnScanPlan.place(-OwnScanView.near.upperBound, in: plan)
        XCTAssertLessThan(to.x, from.x - 30)
        XCTAssertLessThan(to.y, from.y)
        XCTAssertGreaterThan(to.x, 9)
    }

    /// What the hand feels on the way (Mateusz 2026-11-18 14:03 UTC:
    /// "coraz szybsze tykanie i potwierdzenie wykonania danej strony.
    /// Zaczyna tykać gdy zaczyna się ruch w porządanym kierunku. (jak
    /// przy szukaniu airtaga)").
    func testTheWayToASideTicksFasterAndFaster() {
        // Where the ticks are felt: every 4° far from where the
        // photograph is taken, then closer and closer together.
        XCTAssertEqual(OwnScanTicks.places.count, 22)
        XCTAssertEqual(OwnScanTicks.places.first, 58)
        XCTAssertEqual(OwnScanTicks.places.last!, 1.51, accuracy: 0.01)
        XCTAssertEqual(OwnScanTicks.places, OwnScanTicks.places.sorted(by: >))
        XCTAssertEqual(OwnScanTicks.behind(60), 0)
        XCTAssertEqual(OwnScanTicks.behind(52), 2)
        XCTAssertEqual(OwnScanTicks.behind(22), 10)
        XCTAssertEqual(OwnScanTicks.behind(16), 11)
        XCTAssertEqual(OwnScanTicks.behind(0), 22)
        XCTAssertEqual(OwnScanTicks.strength(52), 0.35, accuracy: 1e-9)
        XCTAssertEqual(OwnScanTicks.strength(0), 1, accuracy: 1e-9)

        var ticks = OwnScanTicks()
        let start = Date(timeIntervalSinceReferenceDate: 3000)
        // In front of the work with no side chosen: nothing.
        XCTAssertNil(ticks.walked(to: 0, target: nil, at: start))
        XCTAssertNil(ticks.walked(to: 3, target: nil, at: start + 0.1))
        // To the left, a degree every tenth of a second.
        var felt: [(angle: Double, strength: Double)] = []
        var time = start + 1
        for step in 6 ... 22 {
            time += 0.1
            if let strength = ticks.walked(to: -Double(step), target: -30, at: time) { felt.append((Double(step), strength)) }
        }
        // It starts as he sets off, and comes faster and stronger to
        // where the photograph is taken.
        XCTAssertEqual(felt.first?.angle, 6)
        XCTAssertEqual(felt.last?.angle, 21)
        XCTAssertGreaterThanOrEqual(felt.count, 9)
        let early = felt.prefix(4), late = felt.suffix(4)
        XCTAssertGreaterThan(early.last!.angle - early.first!.angle, late.last!.angle - late.first!.angle)
        XCTAssertEqual(felt.map { $0.strength }, felt.map { $0.strength }.sorted())
        XCTAssertLessThan(felt.first!.strength, 0.7)
        XCTAssertGreaterThan(felt.last!.strength, 0.95)
        // Standing there, beyond it, and walking back: nothing. On again: again.
        XCTAssertNil(ticks.walked(to: -22, target: -30, at: time + 1))
        XCTAssertNil(ticks.walked(to: -24, target: -30, at: time + 1.5))
        XCTAssertNil(ticks.walked(to: -15, target: -30, at: time + 2))
        XCTAssertNotNil(ticks.walked(to: -20, target: -30, at: time + 3))
        // The left has its photograph and he stands there still: nothing.
        // The way to the right ticks from his first steps, lightly so far away.
        XCTAssertNil(ticks.walked(to: -30, target: 30, at: time + 4))
        XCTAssertNil(ticks.walked(to: -29, target: 30, at: time + 4.1))
        XCTAssertEqual(ticks.walked(to: -27, target: 30, at: time + 4.2)!, 0.35, accuracy: 1e-9)
        // Never two at once.
        XCTAssertNil(ticks.walked(to: -9, target: 30, at: time + 4.22))
        XCTAssertNotNil(ticks.walked(to: -9, target: 30, at: time + 4.3))
        // Both done: nothing more.
        XCTAssertNil(ticks.walked(to: 30, target: nil, at: time + 6))
    }

    /// What the helper draws and counts after the first test on the phone
    /// (Mateusz 2026-11-16 12:53 UTC): the word held a moment, the
    /// gyroscope and the outline as one angle, the plan's dot, the ring.
    func testTheHelperIsSteadyAndInTheMiddle() {
        // The word changes only once something else has been true a moment.
        var steady = OwnScanSteady()
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        XCTAssertEqual(steady.take(.go(left: true), at: start), .lost)
        XCTAssertEqual(steady.take(.go(left: true), at: start + 0.3), .go(left: true))
        XCTAssertEqual(steady.take(.hold, at: start + 0.4), .go(left: true))
        XCTAssertEqual(steady.take(.go(left: true), at: start + 0.5), .go(left: true))
        XCTAssertEqual(steady.take(.hold, at: start + 0.6), .go(left: true))
        XCTAssertEqual(steady.take(.hold, at: start + 0.9), .hold)
        // A word that asks something stays to be read before another that
        // asks something else (Mateusz 2026-12-06 18:35 UTC: "drobne,
        // szybko zmieniające się komunikaty ciężko czytać"); what asks
        // nothing comes as soon as it is true.
        var read = OwnScanSteady()
        XCTAssertEqual(read.take(.nearer, at: start), .lost)
        XCTAssertEqual(read.take(.nearer, at: start + 0.3), .nearer)
        XCTAssertEqual(read.take(.straight, at: start + 0.4), .nearer)
        XCTAssertEqual(read.take(.straight, at: start + 0.8), .nearer)
        XCTAssertEqual(read.take(.straight, at: start + 0.3 + OwnScanSteady.read), .straight)
        XCTAssertEqual(read.take(.hold, at: start + 1.6), .straight)
        XCTAssertEqual(read.take(.hold, at: start + 1.9), .hold)
        XCTAssertEqual(read.take(.level, at: start + 2.0), .hold)
        XCTAssertEqual(read.take(.level, at: start + 2.3), .level)
        XCTAssertEqual(read.take(.lost, at: start + 2.4), .level)
        XCTAssertEqual(read.take(.lost, at: start + 2.7), .lost)
        // A photograph being taken goes on a little beyond the edge.
        XCTAssertEqual(OwnScanView.side(target: -30, angle: -20), .go(left: true))
        XCTAssertEqual(OwnScanView.side(target: -30, angle: -20, held: true), .hold)
        XCTAssertEqual(OwnScanView.side(target: -30, angle: -17, held: true), .go(left: true))

        // The gyroscope's count, drawn towards the outline's when they agree.
        var stands = OwnScanAngle()
        XCTAssertEqual(stands.fuse(gyro: -10, seen: nil).angle, -10)
        let first = stands.fuse(gyro: -10, seen: -14)
        XCTAssertTrue(first.seen)
        XCTAssertEqual(first.angle!, -11, accuracy: 1e-9)
        // Another rectangle on the wall is not believed.
        let other = stands.fuse(gyro: -10, seen: 40)
        XCTAssertFalse(other.seen)
        XCTAssertEqual(other.angle!, -11, accuracy: 1e-9)
        // Without a gyroscope the outline alone; with neither, nothing.
        var bare = OwnScanAngle()
        XCTAssertEqual(bare.fuse(gyro: nil, seen: -25).angle, -25)
        XCTAssertNil(bare.fuse(gyro: nil, seen: nil).angle)
        // Between the camera's looks the outline is the last one: the
        // count is not drawn to it, and the phone turned away from the
        // work in that while is seen to have turned.
        var turning = OwnScanAngle()
        XCTAssertEqual(turning.fuse(gyro: 0, seen: 0).stray, 0)
        let between = turning.fuse(gyro: 9, seen: 0, fresh: false)
        XCTAssertTrue(between.seen)
        XCTAssertEqual(between.angle!, 9, accuracy: 1e-9)
        XCTAssertEqual(between.stray, 9, accuracy: 1e-9)
        let away = turning.fuse(gyro: 25, seen: nil, fresh: false)
        XCTAssertFalse(away.seen)
        XCTAssertEqual(away.stray, 25, accuracy: 1e-9)
        // Back at the work, the camera finds it: nothing has strayed.
        XCTAssertEqual(turning.fuse(gyro: 2, seen: 0).stray, 0)
        // A photograph taken where the camera does not find the work: from there.
        turning.rest(gyro: -30)
        XCTAssertEqual(turning.fuse(gyro: -20, seen: nil).stray, 10, accuracy: 1e-9)

        // The plan: the work above, the place in front under it in the
        // middle, the side places up the arc to either side.
        let plan = CGSize(width: 300, height: 64)
        let before = OwnScanPlan.place(0, in: plan)
        XCTAssertEqual(before.x, 150, accuracy: 1e-9)
        XCTAssertEqual(before.y, 47, accuracy: 1e-9)
        let leftward = OwnScanPlan.place(-30, in: plan), rightward = OwnScanPlan.place(30, in: plan)
        XCTAssertLessThan(leftward.x, 60)
        XCTAssertGreaterThan(leftward.x, 17)
        XCTAssertLessThan(leftward.y, before.y - 10)
        XCTAssertEqual(leftward.x + rightward.x, 300, accuracy: 1e-9)
        XCTAssertEqual(leftward.y, rightward.y, accuracy: 1e-9)
        // The dot stays on the plan however far he goes.
        XCTAssertEqual(OwnScanPlan.place(-80, in: plan), OwnScanPlan.place(-37.5, in: plan))
        XCTAssertGreaterThan(OwnScanPlan.place(-80, in: plan).x, 9)
        // The ring: the holding and the taking are one way round it, by
        // the parts the photograph is taken in, and it is never full
        // before the photograph is (Mateusz 2026-12-06 18:35 UTC: "kółko
        // postępu, odliczanie").
        let since = Date(timeIntervalSinceReferenceDate: 2000)
        let front = OwnShotTaking.Kind.front
        let lead = OwnShotRing.time / (OwnShotRing.time + front.time)
        XCTAssertEqual(OwnShotRing.filled(since: nil, taking: nil, coming: front, now: since), 0)
        XCTAssertEqual(
            OwnShotRing.filled(since: since, taking: nil, coming: front, now: since + OwnShotRing.time / 2), lead / 2,
            accuracy: 1e-9
        )
        XCTAssertEqual(OwnShotRing.filled(since: since, taking: nil, coming: front, now: since + 5), lead, accuracy: 1e-9)
        var shot = OwnShotTaking(kind: front, since: since)
        XCTAssertEqual(OwnShotRing.filled(since: nil, taking: shot, coming: .side, now: since), lead, accuracy: 1e-9)
        XCTAssertEqual(OwnShotRing.left(since: nil, taking: shot, coming: .side, now: since), 3)
        // A part that takes longer than it does about creeps on, within itself.
        let slow = shot.filled(at: since + 3)
        XCTAssertLessThan(slow, front.parts[0] / front.time)
        XCTAssertGreaterThan(slow, 0.9 * front.parts[0] / front.time)
        // The next part starts where the one before ends, whenever it comes.
        shot.next(at: since + 0.2)
        XCTAssertEqual(shot.filled(at: since + 0.2), front.parts[0] / front.time, accuracy: 1e-9)
        shot.next(at: since + 1)
        shot.next(at: since + 1.1)
        XCTAssertEqual(shot.part, 2)
        XCTAssertLessThan(shot.filled(at: since + 60), 1)
        XCTAssertEqual(OwnShotRing.left(since: nil, taking: shot, coming: .side, now: since + 60), 1)
        // A side's is a moment: no seconds are counted.
        XCTAssertNil(OwnShotRing.left(since: since, taking: nil, coming: .side, now: since))
        XCTAssertEqual(OwnShotRing.left(since: since, taking: nil, coming: .last, now: since), 6)
        let last = OwnShotTaking(kind: .last, part: 1, since: since)
        XCTAssertEqual(last.filled(at: since), OwnShotTaking.Kind.last.parts[0] / OwnShotTaking.Kind.last.time, accuracy: 1e-9)

        // The gyroscope: before a wall about the gravity's line, over a
        // table about the phone's own upright.
        let wall = OwnScanGuide.turning(rate: (0, 1, 0), gravity: (0, -1, 0), quarter: 0)
        XCTAssertEqual(wall!, 1, accuracy: 1e-9)
        let onItsSide = OwnScanGuide.turning(rate: (1, 0, 0), gravity: (-1, 0, 0), quarter: 1)
        XCTAssertEqual(onItsSide!, 1, accuracy: 1e-9)
        let table = OwnScanGuide.turning(rate: (0, 1, 0), gravity: (0, 0, -1), quarter: 0)
        XCTAssertEqual(table!, 1, accuracy: 1e-9)
        let tableOnItsSide = OwnScanGuide.turning(rate: (1, 0, 0), gravity: (0, 0, -1), quarter: 1)
        XCTAssertEqual(tableOnItsSide!, 1, accuracy: 1e-9)
        XCTAssertNil(OwnScanGuide.turning(rate: (0, 1, 0), gravity: (0, 0, 0), quarter: 0))
    }

    /// Before the first photograph (Mateusz 2026-12-07 19:03 UTC): the
    /// work's outline is drawn steadied, and a found colour chart has a
    /// line round it with a small tick on the line's corner (21:03: "Trzeba
    /// jednak zaznaczyć samą kartę").
    func testTheWorksOutlineIsDrawnSteadyAndTheChartHasItsTick() {
        let work = [CGPoint(x: 0.2, y: 0.3), CGPoint(x: 0.8, y: 0.3), CGPoint(x: 0.8, y: 0.7), CGPoint(x: 0.2, y: 0.7)]
        func moved(_ by: Double) -> [CGPoint] { work.map { CGPoint(x: $0.x + by, y: $0.y) } }
        var shown = OwnOutlineShown()
        shown.see(work, held: false)
        XCTAssertEqual(shown.corners, work)
        // A tremble is left out.
        shown.see(moved(OwnOutlineShown.still / 2), held: false)
        XCTAssertEqual(shown.corners, work)
        // A move is followed part of the way, and not while the phone is held.
        shown.see(moved(0.05), held: true)
        XCTAssertEqual(shown.corners, work)
        shown.see(moved(0.05), held: false)
        XCTAssertEqual(Double(shown.corners?[0].x ?? 0), 0.2 + 0.05 * OwnOutlineShown.follows, accuracy: 1e-9)
        // Another work: there at once, held or not.
        shown.see(moved(0.3), held: true)
        XCTAssertEqual(shown.corners, moved(0.3))
        shown.see(nil, held: false)
        XCTAssertNil(shown.corners)
        // Drawn a little way off the work, each corner out from its middle.
        let size = CGSize(width: 400, height: 533)
        let apart = OwnOutlineShown.apart(work, in: size)
        XCTAssertEqual(Double(apart[0].x), 0.2 - Double(OwnOutlineShown.gap) / 400, accuracy: 1e-9)
        XCTAssertEqual(Double(apart[0].y), 0.3 - Double(OwnOutlineShown.gap) / 533, accuracy: 1e-9)
        XCTAssertEqual(Double(apart[2].x), 0.8 + Double(OwnOutlineShown.gap) / 400, accuracy: 1e-9)
        XCTAssertEqual(Double(apart[2].y), 0.7 + Double(OwnOutlineShown.gap) / 533, accuracy: 1e-9)

        // The chart: a line a little way off its patches, the tick on the
        // line's corner right and down the screen, whole within the picture.
        let chart = [CGPoint(x: 0.6, y: 0.1), CGPoint(x: 0.9, y: 0.1), CGPoint(x: 0.9, y: 0.25), CGPoint(x: 0.6, y: 0.25)]
        let line = OwnChartMark.apart(chart, in: size)
        XCTAssertEqual(Double(line[0].x), 0.6 - Double(OwnChartMark.gap) / 400, accuracy: 1e-9)
        XCTAssertEqual(Double(line[0].y), 0.1 - Double(OwnChartMark.gap) / 533, accuracy: 1e-9)
        XCTAssertEqual(Double(line[2].x), 0.9 + Double(OwnChartMark.gap) / 400, accuracy: 1e-9)
        XCTAssertEqual(Double(line[2].y), 0.25 + Double(OwnChartMark.gap) / 533, accuracy: 1e-9)
        let tick = OwnChartMark.place(chart, in: size)
        XCTAssertEqual(Double(tick.x), 360 + Double(OwnChartMark.gap), accuracy: 1e-6)
        XCTAssertEqual(Double(tick.y), 0.25 * 533 + Double(OwnChartMark.gap), accuracy: 1e-6)
        // The phone on its side: the same corner of the screen, whichever comes first in the list.
        XCTAssertEqual(OwnChartMark.place(Array(chart.reversed()), in: size), tick)
        let edge = chart.map { CGPoint(x: $0.x + 0.1, y: $0.y + 0.75) }
        let kept = OwnChartMark.place(edge, in: size)
        XCTAssertEqual(Double(kept.x), 400 - Double(OwnChartMark.tick) / 2 - 4, accuracy: 1e-6)
        XCTAssertEqual(Double(kept.y), 533 - Double(OwnChartMark.tick) / 2 - 4, accuracy: 1e-6)
        XCTAssertLessThan(OwnChartMark.tick, 30)
    }
}
