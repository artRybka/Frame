import XCTest
@testable import Frame

/// "Kolor i światło" painted in the work's technique (Mateusz 2026-11-11
/// 11:09: „Musielibyśmy stworzyć osobne style malowania dla
/// olejnych/akrylu/tempery razem i dla kolorowych szkiców - tak żeby
/// paleta odpowiadała rzeczywistej technice dzieła”).
final class PaintTests: XCTestCase {
    private func shares(_ list: [(String, Double)]) -> [PaintShare] {
        list.map { PaintShare(rgb: Paint.rgb($0.0) ?? [0, 0, 0], weight: $0.1) }
    }

    private var jatte: [PaintShare] {
        shares([("#7C8F45", 0.28), ("#49603A", 0.19), ("#C9B36B", 0.15), ("#3F4A78", 0.13), ("#D8824A", 0.11), ("#A8463A", 0.08),
                ("#E4D8B4", 0.06)])
    }

    /// The pixel at a point of the bar (from its upper left corner).
    private func pixel(_ x: Double, _ y: Double) -> (Int, Int) {
        (Int((x + Paint.pad) * Double(Paint.scale)), Int((y + Paint.pad) * Double(Paint.scale)))
    }

    private func covered(_ frame: PaintFrame) -> Double {
        var sum = 0.0
        for k in 0..<(frame.wide * frame.high) { sum += Double(frame.bytes[4 * k + 3]) / 255 }
        return sum
    }

    func testTheMediumNamesTheWayItIsPainted() {
        let oil = ["Oil on canvas", "olej na płótnie", "Huile sur toile", "Öl auf Leinwand", "olieverf op doek", "Olio su tela",
                   "Tempera and gold on wood", "Acrylic on canvas", "akryl, płótno", "Oil and tempera on panel"]
        let water = ["akwarela, papier", "Aquarelle et gouache", "Aquarell auf Papier", "farba wodna, papier"]
        // Opaque paint: gouache, bodycolour, gum tempera (Mateusz 2026-11-14 19:29, sketch 40).
        let gouache = ["Gouache et aquarelle", "gwasz, tektura", "Opaque watercolor and gold on paper", "Bodycolour on vellum",
                       "Gum tempera on paper", "Dekverf op papier"]
        let dry = ["kredka, papier", "black chalk", "Red chalk on laid paper", "kreda, papier", "Sanguine on paper"]
        // Pastel is rubbed and laid with the side, no hatching (Mateusz 2026-11-15, sketch 45 G1b).
        let pastel = ["pastel on paper", "Pastel over watercolour", "pastel, papier naklejony na tekturę", "Pastel und Kreide"]
        // Ink with colours, and whatever names something that is no paint: flat.
        let flat = ["Bronze", "papier", "Porcelain", "mixed media"]
        // A photograph: its tones under grain (Mateusz 2026-11-12 10:47:
        // „fotografia - gradientowy pasek z lekkim ziarnem”).
        let photo = ["Gelatin silver print", "Oil print", "Albumen silver print", "Platinum print",
                     "Salted paper print from a paper negative", "Chromogenic print", "fotografia"]
        for text in photo { XCTAssertEqual(PaintStyle.of(medium: text), .photo, text) }
        for text in oil { XCTAssertEqual(PaintStyle.of(medium: text), .oil, text) }
        for text in water { XCTAssertEqual(PaintStyle.of(medium: text), .water, text) }
        for text in gouache { XCTAssertEqual(PaintStyle.of(medium: text), .gouache, text) }
        for text in dry { XCTAssertEqual(PaintStyle.of(medium: text), .dry, text) }
        for text in pastel { XCTAssertEqual(PaintStyle.of(medium: text), .pastel, text) }
        for text in flat { XCTAssertNil(PaintStyle.of(medium: text), text) }
        // What kind of thing it is counts too: a print is no painting.
        XCTAssertEqual(PaintStyle.of(medium: "oil colours on paper", classification: "Prints"), .woodblock)
        XCTAssertEqual(PaintStyle.of(medium: "Oil on canvas", classification: "Paintings"), .oil)
        // A museum that names no paint (the Getty: only "Painting";
        // Mateusz 13:50: „może w takiej sytuacji da jednak jakoś radę
        // ustalić ze to obraz olejny”): a painting is in oil, unless its
        // medium says what else it is; canvas is painted in oil.
        XCTAssertEqual(PaintStyle.of(medium: "", classification: "Painting"), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "", classification: "Malarstwo"), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "wood", classification: "Paintings"), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "canvas"), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "płótno"), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "Watercolor", classification: "Paintings"), .water)
        XCTAssertEqual(PaintStyle.of(medium: "Ink and color on silk", classification: "Paintings"), .water)
        // What the server looks up where the source names nothing (Wikidata's
        // materials, WikiArt's "media", Commons' {{Technique}}, Europeana's
        // record): Wyspiański's "Śpiący Staś" came from WikiArt as a painting.
        XCTAssertEqual(PaintStyle.of(medium: "pastel, paper", classification: "Painting"), .pastel)
        XCTAssertEqual(PaintStyle.of(medium: "paper, pastel", classification: "Painting"), .pastel)
        XCTAssertEqual(PaintStyle.of(medium: "oil paint, poplar panel", classification: "Painting"), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "watercolor paint, paper", classification: "Painting"), .water)
        XCTAssertEqual(PaintStyle.of(medium: "pastel on cardboard", classification: "Painting"), .pastel)
        XCTAssertEqual(PaintStyle.of(medium: "Olja på duk", classification: "Painting"), .oil)
        XCTAssertNil(PaintStyle.of(medium: "paper", classification: "Paintings"))
        XCTAssertNil(PaintStyle.of(medium: "fresco", classification: "Paintings"))
        XCTAssertNil(PaintStyle.of(medium: "", classification: "Drawing"))
        XCTAssertEqual(PaintStyle.of(medium: "", classification: "Photograph"), .photo)
        XCTAssertNil(PaintStyle.of(medium: "", classification: "Illuminated Manuscript"))
        // Nothing at all about how it is made: paint (Mateusz 2026-11-12
        // 12:25, of the "View of Delft" that came without a medium: „Chyba
        // musimy założyć że w takiej sytuacji dajemy farbę”).
        XCTAssertEqual(PaintStyle.of(medium: "", classification: ""), .oil)
        XCTAssertEqual(PaintStyle.of(medium: ""), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "", classification: "Stadsgezicht"), .oil)
        // Only what it is painted on: paint too.
        XCTAssertEqual(PaintStyle.of(medium: "panel (wood by form)"), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "paneel"), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "cardboard"), .oil)
        // Not what is of one colour (rather a print or a drawing), nor what is filed as a drawing or an object.
        XCTAssertNil(PaintStyle.of(medium: "", classification: "", mono: true))
        XCTAssertNil(PaintStyle.of(medium: "", classification: "Ceramics"))
        XCTAssertNil(PaintStyle.of(medium: "", classification: "Textiles"))
        XCTAssertNil(PaintStyle.of(medium: "", classification: "clocks"))
        XCTAssertEqual(PaintStyle.of(medium: "Six-panel folding screen; ink, color and gold on paper"), .gouache)
        XCTAssertFalse(PaintStyle.sculpted(medium: "", classification: ""))
        XCTAssertTrue(PaintStyle.sculpted(medium: "", classification: "Sculpture"))
    }

    /// Mateusz 2026-11-12 07:26: „dla rycin, rysunków, grafik, plakatów
    /// chciałbym opracować inny wygląd paska kolorów. Ten teraz w żaden
    /// sposób nie ma sensu”; 07:55, of the two looks of sketch 35:
    /// „Wdrażamy oba. Jest super.”
    func testAPrintOrADrawingIsShownInItsLinesOrItsInks() {
        // A print of one colour: a scale of tones in the engraver's lines; in colours: its inks.
        for text in ["Etching", "Engraving", "miedzioryt", "akwaforta, papier", "Kupferstich",
                     "Radierung", "ets", "Mezzotint", "rycina", "drzeworyt sztorcowy", "Holzstich"] {
            XCTAssertEqual(PaintStyle.of(medium: text, mono: true), .burin, text)
            XCTAssertEqual(PaintStyle.of(medium: text), .woodblock, text)
        }
        // Cut in a block (Mateusz 2026-11-14 20:09, of sketch 41: „Drzeworyt C”): a block of black with its cuts.
        for text in ["Woodcut", "drzeworyt", "Linocut", "linoryt, papier", "Holzschnitt", "houtsnede"] {
            XCTAssertEqual(PaintStyle.of(medium: text, mono: true), .woodcut, text)
            XCTAssertEqual(PaintStyle.of(medium: text), .woodblock, text)
        }
        for text in ["Color woodblock print; ink and color on paper", "drzeworyt barwny", "Farbholzschnitt", "kleurenhoutsnede"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .woodblock, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "", classification: "Prints", mono: true), .burin)
        // From the stone: the inks with the crayon's grain; of one colour, the stone's grain; said to be in colours, its inks.
        for text in ["litografia barwna", "Colour lithograph after a pastel", "Chromolithograph", "Lithograph in black and red",
                     "plakat; litografia barwna"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .litho, text)
            XCTAssertEqual(PaintStyle.of(medium: text, mono: true), text.contains("black") ? .grain : .litho, text)
        }
        // Through a screen: flat opaque inks, in black too (Mateusz 2026-11-14, of Lex Drewinski's poster:
        // „Technika to sitodruk, czarno-biały, papier. Pasek koloru nie pasuje do tej techniki”).
        for text in ["sitodruk, czarno-biały, papier", "Screenprint", "serigrafia", "Sérigraphie", "Siebdruck", "Color silkscreen",
                     "Screen print on paper", "silk screen", "pochoir"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .screen, text)
            XCTAssertEqual(PaintStyle.of(medium: text, classification: "Plakat", mono: true), .screen, text)
        }
        // In offset, and a poster that says no more: flat inks, the lighter in dots.
        for text in ["offset", "druk offsetowy, papier", "Offset lithograph", "Photomechanical print", "plakat"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .offset, text)
            XCTAssertEqual(PaintStyle.of(medium: text, mono: true), .offset, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "", classification: "Posters"), .offset)
        XCTAssertEqual(PaintStyle.of(medium: "papier", classification: "Plakat", mono: true), .offset)
        // A poster that says only that it is printed.
        XCTAssertEqual(PaintStyle.of(medium: "druk (proces), papier", classification: "Poster", mono: true), .offset)
        XCTAssertEqual(PaintStyle.of(medium: "machinale druk", classification: "poster", mono: true), .offset)
        // A folding screen is no screenprint; a poster cut in wood is a woodcut.
        XCTAssertNotEqual(PaintStyle.of(medium: "Pair of six-panel folding screens; ink and color on paper"), .screen)
        XCTAssertEqual(PaintStyle.of(medium: "plakat, linoryt", mono: true), .woodcut)
        // A drawing in pen and ink, whatever chalk is under it.
        for text in ["Pen and brown ink, over black chalk", "tusz, papier", "piórko, atrament", "Plume et encre brune", "Feder in Braun",
                     "Ink on paper"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .pen, text)
            XCTAssertEqual(PaintStyle.of(medium: text, classification: "Drawings", mono: true), .pen, text)
        }
        // Washes of ink, and ink laid with a brush: washes, whatever chalk or pencil is under them (sketch 40).
        for text in ["Pen and brown ink, brown wash, over black chalk", "Black chalk, pen and brown ink, grey wash", "tusz lawowany, papier",
                     "Plume, encre brune, lavis", "pen en penseel in bruin", "Feder in Braun, laviert", "Brush and black ink on paper",
                     "Graphite and gray wash"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .wash, text)
            XCTAssertEqual(PaintStyle.of(medium: text, classification: "Drawings", mono: true), .wash, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "Watercolor wash over graphite"), .waterPencil)
        // Ink with colours is a painting; in ink alone, a brush's tones are a pen's.
        XCTAssertEqual(PaintStyle.of(medium: "Ink, colour and wash on silk", classification: "Paintings"), .water)
        // Ink and colours (Mateusz 2026-11-15 00:23, of Sakai Hōitsu's screen): opaque on paper and gold, thin on silk.
        XCTAssertEqual(PaintStyle.of(medium: "Ink and color on silk", classification: "Paintings"), .water)
        XCTAssertEqual(PaintStyle.of(medium: "Two-panel folding screen; ink and color on gilded paper", classification: "Painting"), .gouache)
        XCTAssertEqual(Gold.kind(medium: "Two-panel folding screen; ink and color on gilded paper", style: .gouache), .leaf)
        XCTAssertEqual(PaintStyle.of(medium: "tusz i barwniki na papierze"), .gouache)
        // Colours alone on paper or silk: Kano Hideyori's screen (Mateusz 2026-11-15 00:35).
        XCTAssertEqual(PaintStyle.of(medium: "Color on paper", classification: "Painting"), .gouache)
        XCTAssertEqual(PaintStyle.of(medium: "Colors on silk"), .water)
        XCTAssertEqual(PaintStyle.of(medium: "Color on paper", classification: "Drawing"), nil)
        XCTAssertEqual(PaintStyle.of(medium: "Paper", classification: "Painting"), nil)
        XCTAssertNil(PaintStyle.of(medium: "Hanging scroll; ink on paper", classification: "Paintings"))
        XCTAssertEqual(PaintStyle.of(medium: "Hanging scroll; ink on paper", classification: "Paintings", mono: true), .pen)
        // A soft point; a paint over it is what the work is in.
        for text in ["Graphite on paper", "ołówek, papier", "rysunek ołówkiem", "Charcoal", "węgiel, papier", "Bleistift", "Pencil on wove paper",
                     "Silverpoint on prepared paper"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .pencil, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "Watercolor over graphite"), .waterPencil)
        XCTAssertEqual(PaintStyle.of(medium: "Pencil, pen and ink"), .pen)
        XCTAssertEqual(PaintStyle.of(medium: "black chalk and graphite"), .dry)
        // A drawing that names no tool goes by its colours: of one colour, the pen for a brown, the pencil for a grey.
        XCTAssertNil(PaintStyle.of(medium: "", classification: "Drawing"))
        XCTAssertEqual(PaintStyle.of(medium: "", classification: "Drawing", mono: true), .pencil)
        XCTAssertEqual(PaintStyle.of(medium: "papier", classification: "Rysunek", mono: true, warm: true), .pen)
        // A painting of one colour is still painted.
        XCTAssertEqual(PaintStyle.of(medium: "Oil on panel", classification: "Paintings", mono: true), .oil)
        XCTAssertEqual(PaintStyle.of(medium: "Gelatin silver print", classification: "Photographs", mono: true), .photo)
        // A print the medium says is in colours is its inks, though its colours came out faded; one coloured by hand
        // afterwards and one printed in black ink („farba drukarska”) are not.
        for text in ["Color woodblock print; oban", "drzeworyt barwny, nishiki-e, tusz, farba wodna, papier", "color lithograph",
                     "colored lithograph printed in orange on wove paper", "Farbholzschnitt"] {
            XCTAssertNotEqual(PaintStyle.of(medium: text, mono: true), .burin, text)
            XCTAssertNotEqual(PaintStyle.of(medium: text, mono: true), .pencil, text)
        }
        // A print coloured by hand: its lines and loose washes of its colours, however faint they came out;
        // a print on handmade paper is not.
        for text in ["hand-colored engraving", "Etching, hand-coloured", "miedzioryt kolorowany", "Handgekleurde ets", "Ets, met de hand gekleurd", "Gravure coloriée à la main"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .handColoured, text)
            XCTAssertEqual(PaintStyle.of(medium: text, mono: true), .handColoured, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "Etching on handmade paper", mono: true), .burin)
        XCTAssertEqual(PaintStyle.of(medium: "drzeworyt poprzeczny, druk (proces), farba drukarska, papier gazetowy", mono: true), .burin)
        // A department of prints and drawings says nothing of which a work is: its medium does.
        let department = "Prints and Drawings"
        XCTAssertEqual(PaintStyle.of(medium: "Watercolor and gouache over graphite on medium, slightly textured, cream laid paper",
                                     classification: department, mono: true), .waterPencil)
        XCTAssertEqual(PaintStyle.of(medium: "Graphite on medium, smooth, cream wove paper", classification: department, mono: true), .pencil)
        XCTAssertEqual(PaintStyle.of(medium: "Pen and black ink, brown ink, and graphite", classification: department, mono: true), .pen)
        XCTAssertEqual(PaintStyle.of(medium: "Etching", classification: department, mono: true), .burin)
        // Which tool or press each is.
        XCTAssertEqual(PaintStyle.allCases.compactMap(\.tool).count, 3)
        XCTAssertEqual(PaintStyle.allCases.compactMap(\.press).count, 4)
        XCTAssertTrue(PaintStyle.allCases.allSatisfy { $0.tool == nil || $0.press == nil })
    }

    private var engraving: [PaintShare] { shares([("#918d78", 0.28), ("#4c4a3c", 0.26), ("#5f5c4b", 0.24), ("#78745f", 0.22)]) }
    private var wave: [PaintShare] {
        shares([("#d9cdb0", 0.34), ("#c8bc9d", 0.22), ("#1f3a5f", 0.16), ("#3d5f86", 0.12), ("#8fa7b8", 0.09), ("#e9e2cf", 0.07)])
    }

    /// The pixel at a point of a printed or drawn bar.
    private func dot(_ x: Double, _ y: Double) -> (Int, Int) {
        (Int((x + Paint.pad) * Double(PrintPaint.scale)), Int((y + Paint.pad) * Double(PrintPaint.scale)))
    }

    /// How dark a picture is between two places along the bar, 0 (paper) … 1.
    private func darkness(_ frame: PaintFrame, from: Double, to: Double, paper: [Double]) -> Double {
        var sum = 0.0, count = 0.0
        for x in stride(from: from + 1, to: to - 1, by: 0.4) {
            for y in stride(from: 3.0, to: 23.0, by: 0.4) {
                let (i, j) = dot(x, y)
                sum += 1 - PrintPaint.lightness([frame.colour(i, j).red, frame.colour(i, j).green, frame.colour(i, j).blue]) / PrintPaint.lightness(paper)
                count += 1
            }
        }
        return sum / count
    }

    func testTheColoursOfOneColourAreToldFromThoseOfSeveral() {
        // His engraving, a pen's browns, a pencil's greys, red chalk.
        XCTAssertTrue(PrintPaint.oneColour(engraving.map(\.rgb)))
        XCTAssertTrue(PrintPaint.oneColour(shares([("#c9b79a", 0.4), ("#a9856a", 0.27), ("#8a5a44", 0.2), ("#6b3f30", 0.13)]).map(\.rgb)))
        XCTAssertTrue(PrintPaint.oneColour(shares([("#d2cec4", 0.46), ("#a9a59c", 0.26), ("#7d7a74", 0.18), ("#55534f", 0.1)]).map(\.rgb)))
        XCTAssertTrue(PrintPaint.oneColour(shares([("#e0cdb0", 0.5), ("#c08a6a", 0.3), ("#a0523a", 0.2)]).map(\.rgb)))
        XCTAssertTrue(PrintPaint.oneColour([]))
        // The Great Wave's indigo beside its paper, a poster, the Grande Jatte.
        XCTAssertFalse(PrintPaint.oneColour(wave.map(\.rgb)))
        XCTAssertFalse(PrintPaint.oneColour(shares([("#1d1a17", 0.3), ("#e8dcc0", 0.28), ("#c8a23a", 0.18), ("#b5432b", 0.14)]).map(\.rgb)))
        XCTAssertFalse(PrintPaint.oneColour(jatte.map(\.rgb)))
        XCTAssertEqual(PrintPaint.lightness([255, 255, 255]), 1, accuracy: 0.001)
        XCTAssertEqual(PrintPaint.lightness([0, 0, 0]), 0, accuracy: 0.001)
    }

    func testAWorkOfOneColourIsAScaleOfItsTonesInLines() {
        for tool in [LineTool.burin, .pen, .pencil] {
            let plan = LineStrip.plan(engraving, width: 350, seed: 5, tool: tool)
            // Lightest to darkest, each as wide as its share, end to end.
            XCTAssertEqual(plan.tones.map(\.colour), [0, 3, 2, 1])
            XCTAssertEqual(plan.tones.first?.from ?? -1, 0, accuracy: 0.001)
            XCTAssertEqual(plan.tones.last?.to ?? 0, 350, accuracy: 0.001)
            for (tone, next) in zip(plan.tones, plan.tones.dropFirst()) {
                XCTAssertEqual(tone.to, next.from, accuracy: 0.001)
                XCTAssertLessThan(tone.cover, next.cover)
            }
            XCTAssertEqual((plan.tones[0].to - plan.tones[0].from) / 350, 0.28, accuracy: 0.001)
            // The paper is lighter than the lightest of the work's colours, the ink darker than the darkest.
            XCTAssertGreaterThan(PrintPaint.lightness(plan.paper), PrintPaint.lightness(engraving[0].rgb))
            XCTAssertLessThan(PrintPaint.lightness(plan.ink), PrintPaint.lightness(engraving[1].rgb))
            // A light tone is lines one way; the darkest is crossed, with more of them.
            func lines(_ tone: Int, _ layer: Int) -> Int {
                plan.strokes.filter { $0.layer == layer && ($0.ax + $0.bx) / 2 >= plan.tones[tone].from && ($0.ax + $0.bx) / 2 < plan.tones[tone].to }.count
            }
            XCTAssertGreaterThan(lines(0, 0), 12, "\(tool)")
            XCTAssertEqual(lines(0, 1), 0, "\(tool)")
            XCTAssertGreaterThan(lines(3, 1), 12, "\(tool)")
            XCTAssertGreaterThan(Double(lines(3, 0)) / (plan.tones[3].to - plan.tones[3].from),
                                 Double(lines(0, 0)) / (plan.tones[0].to - plan.tones[0].from), "\(tool)")
            // One line after another, all down by the bar's time, which is the same for any work of as many tones.
            XCTAssertEqual(plan.last, LineStrip.time(4), accuracy: 0.001)
            XCTAssertEqual(plan.last, LineStrip.plan(engraving, width: 350, seed: 41, tool: tool).last, accuracy: 0.001)
            for (stroke, next) in zip(plan.strokes, plan.strokes.dropFirst()) { XCTAssertLessThanOrEqual(stroke.at, next.at) }
            XCTAssertGreaterThanOrEqual(plan.strokes.first?.at ?? 0, PrintPaint.appear - 0.001)
            XCTAssertLessThanOrEqual((plan.strokes.last?.at ?? 9) + LineStrip.takes, plan.last + 0.001)

            let strip = LineStrip(shares: engraving, width: 350, seed: 5, tool: tool)
            XCTAssertEqual(strip.length, plan.last, accuracy: 0.001)
            XCTAssertEqual(covered(strip.frame(age: 0)), 0)
            // First the paper alone, then the lines over it; the paper goes on past the bar's ends.
            let bare = strip.frame(age: PrintPaint.appear), half = strip.frame(age: strip.length / 2), whole = strip.frame(age: strip.length)
            XCTAssertEqual(whole.wide, (350 + 2 * Int(Paint.pad)) * PrintPaint.scale)
            XCTAssertEqual(whole.cover(dot(175, 13).0, dot(175, 13).1), 1, accuracy: 0.01)
            XCTAssertEqual(whole.cover(dot(-4, 13).0, dot(-4, 13).1), 1, accuracy: 0.01)
            XCTAssertEqual(whole.cover(dot(-14, 13).0, dot(-14, 13).1), 0, accuracy: 0.01)
            XCTAssertLessThan(darkness(bare, from: 0, to: 350, paper: plan.paper), 0.03, "\(tool)")
            XCTAssertGreaterThan(darkness(half, from: 0, to: 350, paper: plan.paper), 0.03, "\(tool)")
            XCTAssertLessThan(darkness(half, from: 0, to: 350, paper: plan.paper), darkness(whole, from: 0, to: 350, paper: plan.paper), "\(tool)")
            // Each tone darker than the one before it, and no line outside the bar.
            let dark = plan.tones.map { darkness(whole, from: $0.from + 6, to: $0.to - 6, paper: plan.paper) }
            for (tone, next) in zip(dark, dark.dropFirst()) { XCTAssertLessThan(tone + 0.02, next, "\(tool) \(dark)") }
            XCTAssertLessThan(darkness(whole, from: -6, to: -1.5, paper: plan.paper), 0.03, "\(tool)")
            // Done is done: the same picture ever after, and again when asked from the start.
            XCTAssertEqual(strip.frame(age: strip.length + 3).bytes, whole.bytes)
            XCTAssertEqual(strip.frame(age: strip.length / 2).bytes, half.bytes)
            XCTAssertEqual(LineStrip(shares: engraving, width: 350, seed: 5, tool: tool).frame(age: 9).bytes, whole.bytes)
        }
        // No colours: no bar. One colour: one tone.
        XCTAssertEqual(covered(LineStrip(shares: [], width: 350, seed: 5, tool: .burin).frame(age: 1)), 0)
        XCTAssertEqual(LineStrip.plan(Array(engraving.prefix(1)), width: 350, seed: 5, tool: .pen).tones.count, 1)
    }

    /// Kiyonaga's "Uma no Naishi": aged paper and the key block's browns,
    /// with a salmon and a yellow on a twentieth of it each (Mateusz
    /// 2026-11-12 11:35: „jeżeli pojawią się plama barwna, to nasza skala
    /// koloru musi ją uwzględniać”).
    private var kiyonaga: [PaintShare] {
        shares([("#c7bc9a", 0.431), ("#7e6e52", 0.179), ("#9d7f5a", 0.171), ("#ac9c77", 0.138), ("#c06e4f", 0.044), ("#aa8e38", 0.043)])
    }

    func testAPatchOfColourIsToldFromTheTonesOfTheOneColour() {
        // The salmon and the yellow are patches, the browns the tones; and the work is still one of tones.
        XCTAssertEqual(PrintPaint.patches(kiyonaga) ?? [], [false, false, false, false, true, true])
        XCTAssertTrue(PrintPaint.mostlyOne(kiyonaga))
        XCTAssertFalse(PrintPaint.oneColour(kiyonaga.map(\.rgb)))
        // A work of one colour has none.
        for tones in [engraving,
                      shares([("#c9b79a", 0.4), ("#a9856a", 0.27), ("#8a5a44", 0.2), ("#6b3f30", 0.13)]),
                      shares([("#d2cec4", 0.46), ("#a9a59c", 0.26), ("#7d7a74", 0.18), ("#55534f", 0.1)]),
                      shares([("#e0cdb0", 0.5), ("#c08a6a", 0.3), ("#a0523a", 0.2)])] {
            XCTAssertEqual(PrintPaint.patches(tones)?.contains(true), false)
            XCTAssertTrue(PrintPaint.mostlyOne(tones))
        }
        // A pale colour is a patch as well: the green of a lithograph in colours among its greys.
        let bathers = shares([("#f3ebe3", 0.484), ("#d0cec4", 0.325), ("#aeb1a5", 0.122), ("#909489", 0.069), ("#b0bd99", 0.044)])
        XCTAssertEqual(PrintPaint.patches(bathers) ?? [], [false, false, false, false, true])
        XCTAssertTrue(PrintPaint.mostlyOne(bathers))
        // A tint the server found on the pale sheet is a patch though nearer the tones (14:28: „zieleni i
        // błękitu powinno być chyba więcej na pasku a nie taki mały kwadracik?”): its sky, a grey that is
        // blue beside its paper. The same grey among a drawing's tones is a tone.
        let sky = PaintShare(rgb: Paint.rgb("#9cabac") ?? [0, 0, 0], weight: 0.071)
        var tinted = shares([("#f3ebe3", 0.484), ("#d0cec4", 0.325), ("#aeb1a5", 0.122), ("#909489", 0.069), ("#b0bd99", 0.105)])
        tinted[4].accent = true
        XCTAssertEqual(PrintPaint.patches(tinted + [sky]) ?? [], [false, false, false, false, true, false])
        XCTAssertEqual(PrintPaint.patches(tinted + [PaintShare(rgb: sky.rgb, weight: sky.weight, accent: true)]) ?? [],
                       [false, false, false, false, true, true])
        XCTAssertTrue(PrintPaint.mostlyOne(tinted + [PaintShare(rgb: sky.rgb, weight: sky.weight, accent: true)]))
        // A work in colours is not a scale of tones with patches: there is too much colour in it.
        XCTAssertFalse(PrintPaint.mostlyOne(wave))
        XCTAssertFalse(PrintPaint.mostlyOne(shares([("#1d1a17", 0.3), ("#e8dcc0", 0.28), ("#c8a23a", 0.18), ("#b5432b", 0.14)])))
        XCTAssertFalse(PrintPaint.mostlyOne(jatte))
        XCTAssertEqual(PrintPaint.patches([]) ?? [true], [])
    }

    func testAPatchOfColourIsPrintedOnTheScaleOfTones() {
        for tool in [LineTool.burin, .pen, .pencil] {
            let plan = LineStrip.plan(kiyonaga, width: 350, seed: 5, tool: tool)
            // Every colour keeps its place by lightness and its share; the patches are marked.
            XCTAssertEqual(plan.tones.count, 6)
            XCTAssertEqual(plan.tones.filter(\.patch).map(\.colour).sorted(), [4, 5])
            XCTAssertEqual(plan.tones.last?.to ?? 0, 350, accuracy: 0.001)
            // The paper and the ink are the browns', not a patch's.
            let alone = LineStrip.plan(Array(kiyonaga.prefix(4)), width: 350, seed: 5, tool: tool)
            XCTAssertEqual(plan.paper, alone.paper)
            XCTAssertEqual(plan.ink, alone.ink)
            // The lines over a patch are thin enough for its colour to be seen.
            for tone in plan.tones where tone.patch { XCTAssertLessThanOrEqual(tone.cover, LineStrip.over.most + 0.001) }

            let strip = LineStrip(shares: kiyonaga, width: 350, seed: 5, tool: tool)
            XCTAssertEqual(strip.length, LineStrip.time(6), accuracy: 0.001)
            let bare = strip.frame(age: PrintPaint.appear), whole = strip.frame(age: strip.length)
            /// How far the middle of a tone is from the paper in colour (red against blue), on the average.
            func tint(_ frame: PaintFrame, _ tone: LineStrip.Tone) -> Double {
                var sum = 0.0, count = 0.0
                for x in stride(from: tone.from + 3, to: tone.to - 3, by: 0.5) {
                    for y in stride(from: 5.0, to: 21.0, by: 0.5) {
                        let (i, j) = dot(x, y), colour = frame.colour(i, j)
                        sum += (colour.red - colour.blue) - (plan.paper[0] - plan.paper[2])
                        count += 1
                    }
                }
                return sum / count
            }
            for tone in plan.tones {
                // Paper alone at first; at the end a patch is its own colour, a tone is the paper under grey lines.
                XCTAssertLessThan(abs(tint(bare, tone)), 6, "\(tool)")
                if tone.patch {
                    XCTAssertGreaterThan(tint(whole, tone), 35, "\(tool) \(tone.colour)")
                } else {
                    XCTAssertLessThan(abs(tint(whole, tone)), 14, "\(tool) \(tone.colour)")
                }
            }
            // The patches are printed before the lines are far along, one after another.
            let early = strip.frame(age: PrintPaint.appear + LineStrip.printed.after + LineStrip.printed.takes)
            let patches = plan.tones.filter(\.patch)
            XCTAssertGreaterThan(tint(early, patches[0]), 35, "\(tool)")
            XCTAssertLessThan(tint(early, patches[1]), tint(whole, patches[1]) - 10, "\(tool)")
            // Done is done.
            XCTAssertEqual(strip.frame(age: strip.length + 3).bytes, whole.bytes)
            XCTAssertEqual(LineStrip(shares: kiyonaga, width: 350, seed: 5, tool: tool).frame(age: 9).bytes, whole.bytes)
        }
    }

    func testAColourPrintIsItsInksPressedOneAfterAnother() {
        for press in [InkPress.wood, .stone] {
            let strip = InkStrip(shares: wave, width: 350, seed: 5, press: press)
            XCTAssertEqual(strip.length, InkStrip.time(6), accuracy: 0.001)
            XCTAssertEqual(covered(strip.frame(age: 0)), 0)
            // Each ink in its share's place, a little out of register.
            let spans = Paint.spans(wave, width: 350)
            XCTAssertEqual(strip.places.count, 6)
            for (place, span) in zip(strip.places, spans) {
                XCTAssertEqual(place.from, span.0, accuracy: 0.001)
                XCTAssertEqual(place.to, span.1, accuracy: 0.001)
                XCTAssertLessThanOrEqual(abs(place.shift.x), 1.7)
                XCTAssertLessThanOrEqual(abs(place.shift.y), 1.6)
            }
            XCTAssertGreaterThan(Set(strip.places.map { Int($0.shift.x * 100) }).count, 3)
            func colour(_ frame: PaintFrame, _ x: Double, _ y: Double) -> [Double] {
                let (i, j) = dot(x, y), c = frame.colour(i, j)
                return [c.red, c.green, c.blue]
            }
            func far(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }
            // The paper first, then the first ink, the third not yet.
            let early = strip.frame(age: PrintPaint.appear + InkStrip.takes), whole = strip.frame(age: strip.length)
            let third = (spans[2].0 + spans[2].1) / 2, first = (spans[0].0 + spans[0].1) / 2
            XCTAssertLessThan(far(colour(early, third, 13), InkStrip.paper), 14, "\(press)")
            XCTAssertLessThan(far(colour(early, first, 13), colour(whole, first, 13)), 3, "\(press)")
            // In the end each ink's own colour in the middle of its place, a little of the paper through it.
            for (share, span) in zip(wave, spans) {
                let seen = colour(whole, (span.0 + span.1) / 2, 13)
                XCTAssertLessThan(far(seen, share.rgb), 46, "\(press) \(share.rgb) \(seen)")
                XCTAssertLessThan(PrintPaint.lightness(seen), PrintPaint.lightness(InkStrip.paper))
            }
            // The paper beyond the inks, and nothing beyond the paper.
            XCTAssertLessThan(far(colour(whole, 175, -3.5), InkStrip.paper), 14)
            XCTAssertEqual(whole.cover(dot(175, -3.5).0, dot(175, -3.5).1), 1, accuracy: 0.01)
            XCTAssertEqual(whole.cover(dot(175, -14).0, dot(175, -14).1), 0, accuracy: 0.01)
            XCTAssertEqual(strip.frame(age: 30).bytes, whole.bytes)
        }
        // The stone's print has the printer's register marks at its ends; the block's has none.
        let stone = InkStrip(shares: wave, width: 350, seed: 5, press: .stone).frame(age: 9)
        let wood = InkStrip(shares: wave, width: 350, seed: 5, press: .wood).frame(age: 9)
        let mark = dot(350 + 3.6 + 2.3 * 0.6, 13)
        XCTAssertGreaterThan(wood.colour(mark.0, mark.1).red, 200)
        XCTAssertLessThan(stone.colour(mark.0, mark.1).red, wood.colour(mark.0, mark.1).red - 40)
        XCTAssertEqual(covered(InkStrip(shares: [], width: 350, seed: 5, press: .wood).frame(age: 1)), 0)
    }

    /// Mateusz 2026-11-14, of Lex Drewinski's black and white screenprinted
    /// poster drawn in a crayon's lines: „Pasek koloru nie pasuje do tej techniki.”
    func testAScreenprintIsFlatOpaqueInkAndAnOffsetPrintsLighterTonesInDots() {
        let poster = shares([("#1d1b1b", 0.72), ("#e9e8e3", 0.14), ("#5a5957", 0.08), ("#a5a4a0", 0.06)])
        func colour(_ frame: PaintFrame, _ x: Double, _ y: Double) -> [Double] {
            let (i, j) = dot(x, y), c = frame.colour(i, j)
            return [c.red, c.green, c.blue]
        }
        func far(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }
        let spans = Paint.spans(poster, width: 350)
        // Through the screen: the lighter inks first, the black last; each opaque, its own colour, the paper not through it.
        let screen = InkStrip(shares: poster, width: 350, seed: 5, press: .screen)
        XCTAssertEqual(screen.order, [1, 3, 2, 0])
        let whole = screen.frame(age: screen.length)
        for (share, span) in zip(poster, spans) {
            XCTAssertLessThan(far(colour(whole, (span.0 + span.1) / 2, 13), share.rgb), 24, "\(share.rgb)")
        }
        XCTAssertLessThanOrEqual(abs(screen.places[0].shift.x), InkPress.screen.register.x)
        // The stencil's edge is clean: a point or two past it the paper, inside it the ink.
        let edge = spans[0].1 + screen.places[0].shift.x + 1.3
        XCTAssertLessThan(PrintPaint.lightness(colour(whole, edge - 2, 13)), 0.4)
        // In offset black stays solid, the greys are black's dots on the paper, the white is the paper's own.
        XCTAssertEqual(OffsetTint.of(poster[0].rgb, paper: InkStrip.paper)?.cover, 1)
        XCTAssertNil(OffsetTint.of([236, 230, 212], paper: InkStrip.paper))
        let grey = try? XCTUnwrap(OffsetTint.of(poster[2].rgb, paper: InkStrip.paper))
        XCTAssertEqual(grey?.cover ?? 0, 0.63, accuracy: 0.03)
        XCTAssertLessThan(grey.map { PrintPaint.lightness($0.ink) } ?? 1, 0.15)
        // A vivid colour is its own ink all over; a pastel a deeper ink's dots, as much of the paper as makes it.
        XCTAssertEqual(OffsetTint.of([216, 52, 44], paper: InkStrip.paper)?.cover, 1)
        let pink = try? XCTUnwrap(OffsetTint.of([231, 185, 166], paper: InkStrip.paper))
        XCTAssertLessThan(pink?.cover ?? 1, 0.4)
        let offset = InkStrip(shares: poster, width: 350, seed: 5, press: .offset).frame(age: 9)
        let middle = (spans[2].0 + spans[2].1) / 2
        let seen = (0..<40).map { PrintPaint.lightness(colour(offset, middle - 6 + 0.3 * Double($0), 13)) }
        // Dots: dark and light points side by side, and seen from afar the grey.
        XCTAssertLessThan(seen.min() ?? 1, 0.3)
        XCTAssertGreaterThan(seen.max() ?? 0, 0.75)
    }

    /// Sketch 40 (Mateusz 2026-11-14 19:29: „Tak, przygotuj szkice dla
    /// 1,2,3,5 i złotego akcentu”): washes of ink, gouache, a print
    /// coloured by hand.
    func testWashesOfInkGouacheAndAPrintColouredByHand() {
        func colour(_ frame: PaintFrame, _ x: Double, _ y: Double) -> [Double] {
            let (i, j) = dot(x, y), c = frame.colour(i, j)
            return [c.red, c.green, c.blue]
        }
        func light(_ frame: PaintFrame, _ x: Double, _ y: Double) -> Double { PrintPaint.lightness(colour(frame, x, y)) }
        func far(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max() ?? 0 }
        // A drawing in bistre washes: the lightest tone is the paper, each wash darker than the one before, down to the darkest ink.
        let bistre = shares([("#efe6d2", 0.42), ("#cdb796", 0.2), ("#a1825d", 0.17), ("#6e5136", 0.13), ("#3a2a1c", 0.08)])
        let wash = WashStrip(shares: bistre, width: 350, seed: 5)
        XCTAssertEqual(PaintStyle.wash.barTime(bistre, width: 350), wash.length, accuracy: 0.001)
        XCTAssertEqual(covered(wash.frame(age: 0)), 0)
        let washed = wash.frame(age: wash.length), spans = Paint.spans(bistre, width: 350)
        let middles = spans.map { (($0.0 + $0.1) / 2) }
        let seen = middles.map { x in (0..<9).map { light(washed, x - 4 + Double($0), 6 + 2 * Double($0)) }.reduce(0, +) / 9 }
        for k in 1..<seen.count { XCTAssertLessThan(seen[k], seen[k - 1] - 0.03, "\(seen)") }
        XCTAssertLessThan(far(colour(washed, middles[0], 13), bistre[0].rgb), 16)
        XCTAssertLessThan(abs(seen[4] - PrintPaint.lightness(bistre[4].rgb)), 0.12, "\(seen)")
        // The pen's lines only over the darker half: none on the first wash, a pen's strokes on the third.
        func lines(_ x: Double) -> Double {
            let row = (0..<120).map { light(washed, x - 15 + 0.25 * Double($0), 13) }
            return (row.max() ?? 0) - (row.min() ?? 0)
        }
        XCTAssertLessThan(lines(middles[1]), 0.08)
        XCTAssertGreaterThan(lines(middles[3]), 0.12)
        // Before the pen the washes are laid one after another, from the left.
        let early = wash.frame(age: PrintPaint.appear + WashStrip.apart + 0.2)
        XCTAssertLessThan(light(early, middles[1], 13), PrintPaint.lightness(bistre[0].rgb) - 0.04)
        XCTAssertGreaterThan(light(early, middles[4], 13), PrintPaint.lightness(bistre[3].rgb))

        // Gouache: each colour opaque and its own, the paper not through it, laid one after another.
        let miniature = shares([("#b8442f", 0.24), ("#ded0aa", 0.22), ("#3f6b4a", 0.18), ("#2a3d6b", 0.14), ("#c9a24a", 0.12), ("#1c1a17", 0.10)])
        let gouache = GouacheStrip(shares: miniature, width: 350, seed: 5)
        XCTAssertEqual(PaintStyle.gouache.barTime(miniature, width: 350), gouache.last, accuracy: 0.001)
        let painted = gouache.frame(age: gouache.length), placed = Paint.spans(miniature, width: 350)
        for (share, span) in zip(miniature, placed) {
            XCTAssertLessThan(far(colour(painted, (span.0 + span.1) / 2, 13), share.rgb), 20, "\(share.rgb)")
        }
        let first = gouache.frame(age: PrintPaint.appear + GouacheStrip.takes)
        XCTAssertLessThan(far(colour(first, (placed[0].0 + placed[0].1) / 2, 13), miniature[0].rgb), 20)
        XCTAssertLessThan(far(colour(first, (placed[5].0 + placed[5].1) / 2, 13), InkStrip.paper), 20)

        // A print coloured by hand: the engraver's lines in its ink's tones, its colours washed over them once printed.
        let print = shares([("#e9dfc8", 0.45), ("#b9ab8f", 0.22), ("#7d705a", 0.16), ("#4a4034", 0.17), ("#b5523a", 0.12), ("#6e8c5a", 0.1),
                            ("#5d7fa6", 0.08)])
        let parts = HandColouredStrip.split(print)
        XCTAssertEqual(parts.tones.count, 4)
        XCTAssertEqual(parts.colours.map(\.rgb), [[181, 82, 58], [110, 140, 90], [93, 127, 166]])
        let coloured = HandColouredStrip(shares: print, width: 350, seed: 5)
        XCTAssertEqual(PaintStyle.handColoured.barTime(print, width: 350), coloured.last, accuracy: 0.001)
        func red(_ frame: PaintFrame) -> Double {
            var sum = 0.0
            for k in 0..<60 {
                let c = colour(frame, 30 + Double(k), 8 + 0.15 * Double(k))
                sum += c[0] - c[2]
            }
            return sum / 60
        }
        let printed = coloured.frame(age: LineStrip.time(4)), done = coloured.frame(age: coloured.length)
        XCTAssertLessThan(red(printed), 30)
        XCTAssertGreaterThan(red(done), red(printed) + 25)
        XCTAssertLessThan((0..<60).map { light(done, 30 + Double($0), 13) }.min() ?? 1, 0.5)
    }

    /// Sketch 45 G1b (Mateusz 2026-11-15 10:25: „gdy mamy np. Błękit, to
    /// jego segment składa się z części rozmazanej, rysowanej bokiem i części
    /// kreska”): each colour rubbed, then laid with the side, then drawn with the tip.
    func testAPastelIsRubbedThenLaidWithTheSideThenDrawnWithTheTip() {
        func coverage(_ frame: PaintFrame) -> Double { covered(frame) / Double(frame.wide * frame.high) }
        func mean(_ frame: PaintFrame, _ from: Double, _ to: Double) -> (rgb: [Double], cover: Double) {
            var sum = [0.0, 0, 0], cover = 0.0, count = 0.0
            for x in stride(from: from + 1, to: to - 1, by: 0.5) {
                for y in stride(from: 4.0, to: 22.0, by: 0.5) {
                    let (i, j) = pixel(x, y), c = frame.colour(i, j), w = frame.cover(i, j)
                    sum[0] += c.red * w; sum[1] += c.green * w; sum[2] += c.blue * w
                    cover += w; count += 1
                }
            }
            return (sum.map { $0 / max(cover, 1e-6) }, cover / count)
        }
        // Wyspiański's „Śpiące dziecko na poduszce”: browns and a pale beige, a red and a violet.
        let child = shares([("#8c7462", 0.27), ("#b5a28f", 0.23), ("#d8d0c3", 0.22), ("#a28e7b", 0.13), ("#85705f", 0.15),
                            ("#cf6c53", 0.03), ("#6a4f9a", 0.02)])
        XCTAssertEqual(PaintStyle.pastel.barTime(jatte, width: 350), PastelStrip(shares: jatte, width: 350, seed: 5).length, accuracy: 0.001)
        XCTAssertEqual(coverage(PastelStrip(shares: [], width: 350, seed: 5).frame(age: 1)), 0)
        let mains = child.indices.filter { !Paint.accents(child)[$0] }
        var pressed: [Double] = []
        for dark in [false, true] {
            let strip = PastelStrip(shares: child, width: 350, seed: 5, dark: dark), done = strip.frame(age: strip.length)
            XCTAssertEqual(PaintStyle.pastel.barTime(child, width: 350), strip.length, accuracy: 0.001)
            XCTAssertEqual(coverage(strip.frame(age: 0)), 0)
            XCTAssertLessThan(coverage(strip.frame(age: 0.3 * strip.length)), coverage(done))
            pressed.append(coverage(done))
            for (n, part) in PastelStrip.parts(child, width: 350).enumerated() {
                let colour = child[mains[n]].rgb
                // The rubbed part is the colour itself, laid nearly whole.
                let rubbed = mean(done, part.from + 2, part.rubbed - 2)
                XCTAssertGreaterThan(rubbed.cover, 0.8, "\(colour)")
                for c in 0..<3 { XCTAssertLessThan(abs(rubbed.rgb[c] - colour[c]), 18, "\(colour)") }
                XCTAssertGreaterThan(mean(done, part.rubbed, part.side).cover, 0.8, "\(colour)")
            }
            // A light colour's lines are drawn darker than it.
            let pale = PastelStrip.parts(child, width: 350)[2]
            XCTAssertLessThan(PrintPaint.lightness(mean(done, pale.side, pale.to).rgb),
                              PrintPaint.lightness(mean(done, pale.from + 2, pale.rubbed - 2).rgb) - 0.05)
        }
        // On the dark page it is pressed harder.
        XCTAssertGreaterThan(pressed[1], pressed[0])
        // Crayon and chalk keep their hatching.
        XCTAssertEqual(PaintStyle.of(medium: "kredka, papier"), .dry)
        XCTAssertEqual(PaintStyle.of(medium: "pastel, papier"), .pastel)
    }

    /// Sketch 49 (Mateusz 2026-11-15 16:42: „B”): a drawing with
    /// watercolour is its paper with the drawing's loose lines for the
    /// sheet's bare share, the rest laid in watercolour over them, the
    /// accents dropped on the clean paper (16:16, of Henryk Stażewski's
    /// „Karta ze szkicownika I”, „ołówek, akwarela, papier”, shown as a
    /// watercolour wash: „trzeba dostosować pasek koloru dla takich
    /// technik mieszanych”).
    func testADrawingWithWatercolourIsItsPaperLinesAndWashes() {
        for text in ["ołówek, akwarela, papier", "Watercolor over graphite", "Black chalk and watercolor", "kredka, ołówek, akwarela, papier",
                     "technika rysunkowo-malarska, ołówek, farba wodna, papier", "Watercolor and gouache over graphite"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .waterPencil, text)
            XCTAssertEqual(PaintStyle.of(medium: text, classification: "Drawing", mono: true), .waterPencil, text)
        }
        for text in ["Watercolour with pen and ink", "tusz, akwarela, papier", "pióro, piórko, tusz, akwarela, papier",
                     "Pen and brown ink with gray washes and watercolor"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .waterPen, text)
        }
        XCTAssertEqual(PaintStyle.waterPencil.drawn, .pencil)
        XCTAssertEqual(PaintStyle.waterPen.drawn, .pen)
        // Pastel over watercolour is pastel, oil is paint, ink and colour on silk a painting of East Asia.
        XCTAssertEqual(PaintStyle.of(medium: "Pastel over watercolour"), .pastel)
        XCTAssertEqual(PaintStyle.of(medium: "malowanie, papier, jedwab, tusz, farba wodna"), .water)
        // White gouache that only heightens a drawing is not what it is made in; white gouache alone is.
        XCTAssertEqual(PaintStyle.of(medium: "pen and black ink and brush and brown wash, heightened with white gouache"), .washLit)
        XCTAssertEqual(PaintStyle.of(medium: "Graphite, highlighted with white gouache"), .heightened)
        XCTAssertEqual(PaintStyle.of(medium: "Pen and brown ink, with brush and brown wash and touches of white gouache"), .washLit)
        XCTAssertEqual(PaintStyle.of(medium: "Brown and white gouache on cream board"), .gouache)
        XCTAssertEqual(PaintStyle.of(medium: "gwasz, tusz, piórko, akwarela, ołówek, brystol"), .waterPen)
        // A print with watercolour on it was coloured by hand; one printed in colours with water-based ink was not.
        for text in ["etching, with watercolour", "akwaforta, akwarela, gwasz, papier", "Engraving, brush and watercolor on paper"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .handColoured, text)
            XCTAssertEqual(PaintStyle.of(medium: text, mono: true), .handColoured, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "drzeworyt barwny, nishiki-e, tusz, farba wodna, papier"), .woodblock)

        // Stażewski's sheet (MNW 536911): 85 % bare paper, its pencil averaged with it, three drops of colour.
        let sheet = [PaintShare(rgb: [217, 191, 160], weight: 0.855), PaintShare(rgb: [194, 170, 143], weight: 0.099),
                     PaintShare(rgb: [213, 124, 49], weight: 0.020, accent: true), PaintShare(rgb: [207, 98, 56], weight: 0.017, accent: true),
                     PaintShare(rgb: [227, 163, 49], weight: 0.015, accent: true)]
        let parts = TintedStrip.split(sheet)
        XCTAssertEqual(parts.paper?.rgb, [217, 191, 160])
        XCTAssertEqual(parts.washes.map(\.rgb), [[194, 170, 143]])
        XCTAssertEqual(parts.drops.count, 3)
        let places = TintedStrip.places(sheet, width: 350)
        XCTAssertEqual(places.washes?.at ?? 0, 350 * 0.855 / 1.006, accuracy: 0.5)
        for drop in places.drops {
            XCTAssertGreaterThanOrEqual(drop.long, TintedStrip.drop.least)
            XCTAssertLessThan(drop.at + drop.long, places.washes?.at ?? 0)
        }
        let strip = TintedStrip(shares: sheet, width: 350, seed: 5, tool: .pencil)
        XCTAssertEqual(PaintStyle.waterPencil.barTime(sheet, width: 350), strip.last, accuracy: 0.001)
        let done = strip.frame(age: strip.length), paper = LineStrip.plan([sheet[0]], width: 350, seed: 5, tool: .pencil).paper
        // The paper's part is lines on paper, the drops are colour, the wash darkens the bar's end.
        let red = places.drops[1], middle = red.at + red.long / 2
        let (i, j) = dot(middle, 13)
        let drop = done.colour(i, j)
        XCTAssertGreaterThan(drop.red - drop.blue, 80)
        XCTAssertLessThan(darkness(done, from: 190, to: 215, paper: paper), 0.2)
        XCTAssertGreaterThan(darkness(done, from: 315, to: 345, paper: paper), darkness(done, from: 190, to: 215, paper: paper))
        // The drawing is there before the watercolour.
        let early = strip.frame(age: LineStrip.time(1) * TintedStrip.washes.from - 0.01)
        XCTAssertLessThan(early.colour(i, j).red - early.colour(i, j).blue, 70)
    }

    /// Mateusz 2026-11-15 17:08, of Daniel Huntington's „Pani Sheppard
    /// Gandy w pozycji siedzącej” (graphite, black and brown crayon and
    /// white chalk on blue paper), shown as grey crayon hatched over the
    /// whole bar: „Kolejny nietypowy przykład paska koloru.” A drawing on
    /// tinted paper is that paper bare, the drawing's lines on it, its
    /// lights white chalk and a colour of its own that colour's chalk.
    func testADrawingOnTintedPaperIsThatPaperItsLinesAndItsChalk() {
        for text in ["graphite, black crayon, brown crayon and white chalk on blue paper",
                     "Black chalk, highlighted with  traces of white chalk, on blue-gray paper", "Red, black and white chalks on pale grey paper.",
                     "Graphite and white heightening on grey-blue paper", "Red chalk, heightened with white, on beige paper",
                     "pędzel, kredka, czarna kredka, światła bielą, papier", "Graphite, white chalk on brown wove"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .heightened, text)
            XCTAssertEqual(PaintStyle.of(medium: text, classification: "Drawing", mono: true), .heightened, text)
        }
        for text in ["Black chalk on gray paper", "Graphite on tan wove paper", "charcoal on gray laid paper", "Black crayon, on tan tracing paper",
                     "red chalk on brown laid paper", "kreda czarna na niebieskim papierze", "craie noire sur papier bleu", "Silverpoint on blue prepared paper"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .toned, text)
        }
        // White paper is no heightening; touches of black crayon are no lights; the paper laid down on is not drawn on.
        XCTAssertEqual(PaintStyle.of(medium: "Black chalk on white paper"), .dry)
        XCTAssertEqual(PaintStyle.of(medium: "Graphite on white wove paper"), .pencil)
        XCTAssertEqual(PaintStyle.of(medium: "Charcoal with stumping and touches of black crayon on ivory laid paper"), .dry)
        XCTAssertEqual(PaintStyle.of(medium: "Black chalk, on cream laid paper, laid down on tan laid paper"), .dry)
        XCTAssertEqual(PaintStyle.of(medium: "Graphite on cream wove paper, tipped onto gray wove paper"), .pencil)
        // In ink, in wash, in pastel or in watercolour it is what it was.
        XCTAssertEqual(PaintStyle.of(medium: "Pen and brown ink, heightened with white gouache on blue paper"), .pen)
        XCTAssertEqual(PaintStyle.of(medium: "Pastel on blue paper"), .pastel)
        XCTAssertEqual(PaintStyle.of(medium: "Brush and gouache on blue paper"), .gouache)

        // Huntington's colours as near as a photograph of the card tells: the paper, a light, the dark and the brown.
        let sheet = [PaintShare(rgb: [138, 155, 163], weight: 0.62), PaintShare(rgb: [201, 205, 198], weight: 0.12),
                     PaintShare(rgb: [75, 78, 82], weight: 0.14), PaintShare(rgb: [125, 106, 88], weight: 0.07)]
        let parts = TonedStrip.parts(sheet, lit: true)
        XCTAssertEqual(parts.paper, [138, 155, 163])
        XCTAssertEqual(Set(parts.sticks.keys), [1, 3], "the light is white chalk, the brown a brown crayon, the dark the drawing's")
        XCTAssertEqual(parts.shares.count, 4, "it has its lights: none added")
        let strip = TonedStrip(shares: sheet, width: 350, seed: 5, lit: true)
        XCTAssertEqual(PaintStyle.heightened.barTime(sheet, width: 350), strip.last, accuracy: 0.001)
        let done = strip.frame(age: strip.length)
        let spans = LineStrip.plan(parts.shares, width: 350, seed: 5, tool: .pencil, paper: parts.paper, shades: parts.shades).tones
        func mean(_ colour: Int) -> [Double] {
            guard let tone = spans.first(where: { $0.colour == colour }) else { return [] }
            var sum = [0.0, 0.0, 0.0], count = 0.0
            for x in stride(from: tone.from + 3, to: tone.to - 3, by: 0.5) {
                for y in stride(from: 4.0, to: 22.0, by: 0.5) {
                    let (i, j) = dot(x, y), c = done.colour(i, j)
                    sum = [sum[0] + c.red, sum[1] + c.green, sum[2] + c.blue]
                    count += 1
                }
            }
            return sum.map { $0 / count }
        }
        // The paper's part is the blue paper, the lines over it few; the light lighter, the brown warmer, the dark darker.
        let paper = mean(0)
        XCTAssertGreaterThan(paper[2] - paper[0], 15, "\(paper)")
        XCTAssertLessThan(abs(PrintPaint.lightness(paper) - PrintPaint.lightness([138, 155, 163])), 0.06)
        XCTAssertGreaterThan(PrintPaint.lightness(mean(1)), PrintPaint.lightness(paper) + 0.04)
        XCTAssertGreaterThan(mean(3)[0] - mean(3)[2], paper[0] - paper[2] + 20)
        XCTAssertLessThan(PrintPaint.lightness(mean(2)), PrintPaint.lightness(paper) - 0.08)

        // Heightened with white but nothing in its colours lighter than its paper: the white chalk is there all the same.
        let laid = [PaintShare(rgb: [116, 129, 126], weight: 0.8), PaintShare(rgb: [96, 105, 102], weight: 0.2)]
        XCTAssertEqual(TonedStrip.parts(laid, lit: true).shares.count, 3)
        XCTAssertEqual(TonedStrip.parts(laid, lit: false).shares.count, 2)
        XCTAssertEqual(TonedStrip.parts(laid, lit: true).sticks[2], TonedStrip.lights.white)
    }

    /// Sketch 46 (Mateusz 2026-11-15 15:03: „A”): a lithograph of one
    /// colour is the stone's grain the crayon caught, not a pencil's lines
    /// (14:50, of Géricault's „Konie jadące na jarmark”: „Czy to właściwy
    /// pasek koloru dla litografii?”).
    func testALithographOfOneColourIsTheStonesGrain() {
        XCTAssertEqual(PaintStyle.of(medium: "Lithograph", mono: true), .grain)
        XCTAssertEqual(PaintStyle.of(medium: "litografia, papier", mono: true), .grain)
        XCTAssertEqual(PaintStyle.of(medium: "Lithograph"), .litho)
        // A drawing in pencil keeps its lines.
        XCTAssertEqual(PaintStyle.of(medium: "ołówek, papier"), .pencil)
        // An aquatint of one colour is grain too, bitten into a plate (16:01: „Tak, dodaj do akwatinty”), with an
        // etched line or without; in colours, its inks; coloured by hand, its washes.
        for text in ["Etching and aquatint", "Aquatint", "akwatinta, papier", "akwaforta i akwatinta", "Radierung und Aquatinta",
                     "aguatinta", "sugar-lift aquatint and drypoint"] {
            XCTAssertEqual(PaintStyle.of(medium: text, mono: true), .aquatint, text)
            XCTAssertEqual(PaintStyle.of(medium: text), .woodblock, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "Mezzotint", mono: true), .burin)
        XCTAssertEqual(PaintStyle.of(medium: "Hand-colored aquatint", mono: true), .handColoured)
        XCTAssertEqual(PaintStyle.aquatint.barTime(engraving, width: 350), StoneStrip(shares: engraving, width: 350, seed: 5, etched: true).length,
                       accuracy: 0.001)
        // Its tones stopped out: they meet more sharply than a lithograph's.
        let tones = LineStrip.plan(engraving, width: 350, seed: 5, tool: .burin).tones, seam = tones[0].to
        let soft = StoneStrip.cover(tones, at: seam - 6), sharp = StoneStrip.cover(tones, at: seam - 6, blend: StoneStrip.stopped)
        XCTAssertEqual(sharp, tones[0].cover, accuracy: 0.001)
        XCTAssertGreaterThan(soft, sharp + 0.01)
        let bitten = StoneStrip(shares: engraving, width: 350, seed: 5, etched: true), plate = bitten.frame(age: bitten.length)
        XCTAssertGreaterThan(darkness(plate, from: 330, to: 348, paper: LineStrip.plan(engraving, width: 350, seed: 5, tool: .burin).paper), 0.3)
        // Géricault's print (Met, 1821): a pale paper and three greys.
        let horses = shares([("#ddd8ca", 0.30), ("#b2aea4", 0.18), ("#7d7972", 0.28), ("#42403c", 0.24)])
        let strip = StoneStrip(shares: horses, width: 350, seed: 5)
        XCTAssertEqual(PaintStyle.grain.barTime(horses, width: 350), strip.length, accuracy: 0.001)
        XCTAssertEqual(StoneStrip(shares: [], width: 350, seed: 5).frame(age: 1).bytes.filter { $0 > 0 }.count, 0)
        XCTAssertEqual(strip.frame(age: 0).bytes.filter { $0 > 0 }.count, 0)
        let plan = LineStrip.plan(horses, width: 350, seed: 5, tool: .pen), done = strip.frame(age: strip.length)
        // Lightest to darkest, each tone darker than the one before it, the darkest nearly the ink.
        let dark = plan.tones.map { darkness(done, from: $0.from + 4, to: $0.to - 4, paper: plan.paper) }
        for (a, b) in zip(dark, dark.dropFirst()) { XCTAssertGreaterThan(b, a + 0.05, "\(dark)") }
        XCTAssertLessThan(dark[0], 0.25)
        XCTAssertGreaterThan(dark[3], 0.5)
        // Grain, not lines: in a middle tone the specks change from one pixel to the next everywhere, across the bar and along it.
        let middle = plan.tones[2], S = Double(PrintPaint.scale)
        func light(_ x: Double, _ y: Double) -> Double {
            let (i, j) = dot(x, y), c = done.colour(i, j)
            return PrintPaint.lightness([c.red, c.green, c.blue])
        }
        let x0 = (middle.from + middle.to) / 2
        let along = (0..<60).map { light(x0 + Double($0) / S, 13) }, across = (0..<60).map { light(x0, 3 + Double($0) / S) }
        for row in [along, across] {
            let jumps = zip(row, row.dropFirst()).filter { abs($0 - $1) > 0.08 }.count
            XCTAssertGreaterThan(jumps, 12)
        }
        // The grain comes out from the light end: part way, the dark end is still paper.
        let early = strip.frame(age: PrintPaint.appear + (strip.length - PrintPaint.appear) * 0.25)
        XCTAssertLessThan(darkness(early, from: 330, to: 348, paper: plan.paper), 0.05)
        XCTAssertGreaterThan(darkness(early, from: 2, to: 30, paper: plan.paper), 0.5 * dark[0])
        // A patch of colour in it is printed in its colour, the grain thin over it.
        let red = shares([("#ddd8ca", 0.30), ("#b2aea4", 0.18), ("#b5523f", 0.08), ("#7d7972", 0.2), ("#42403c", 0.24)])
        let tinted = StoneStrip(shares: red, width: 350, seed: 5), printed = tinted.frame(age: tinted.length)
        guard let patch = LineStrip.plan(red, width: 350, seed: 5, tool: .pen).tones.first(where: \.patch) else {
            return XCTFail("the red is a patch")
        }
        var sum = (red: 0.0, blue: 0.0)
        for x in stride(from: patch.from + 4, to: patch.to - 4, by: 0.4) {
            for y in stride(from: 4.0, to: 22.0, by: 0.4) {
                let (i, j) = dot(x, y), c = printed.colour(i, j)
                sum = (sum.red + c.red, sum.blue + c.blue)
            }
        }
        XCTAssertGreaterThan(sum.red, sum.blue * 1.6)
        // Thin: the patch is lighter than the grey after it, however dark its colour.
        XCTAssertLessThan(StoneStrip.cover(LineStrip.plan(red, width: 350, seed: 5, tool: .pen).tones, at: (patch.from + patch.to) / 2), 0.12)
    }

    /// Sketch 41 (Mateusz 2026-11-14 20:09: „Drzeworyt C. Złoto super.”).
    func testAWoodcutIsABlockWithItsCutsAndTheGoldShinesAsThePhoneTurns() {
        func light(_ frame: PaintFrame, _ x: Double, _ y: Double) -> Double {
            let (i, j) = dot(x, y), c = frame.colour(i, j)
            return PrintPaint.lightness([c.red, c.green, c.blue])
        }
        // A woodcut in black: the paper bare where the block ends, the block black with its cuts, and two clearings of paper.
        let woodcut = shares([("#eee7d8", 0.34), ("#1b1a18", 0.44), ("#5e5b55", 0.13), ("#a8a39a", 0.09)])
        let strip = WoodcutStrip(shares: woodcut, width: 350, seed: 5)
        XCTAssertEqual(PaintStyle.woodcut.barTime(woodcut, width: 350), strip.last, accuracy: 0.001)
        XCTAssertEqual(strip.start, Paint.spans(woodcut.sorted { PrintPaint.lightness($0.rgb) > PrintPaint.lightness($1.rgb) }, width: 350)[1].0,
                       accuracy: 0.001)
        XCTAssertEqual(strip.clearings.count, 2)
        let printed = strip.frame(age: strip.length)
        XCTAssertGreaterThan(light(printed, strip.start / 2, 13), 0.85)
        for clearing in strip.clearings {
            // A clearing is mostly paper: gouge strokes side by side, thin ridges of wood between them.
            let row = (0..<Int(clearing.rx)).map { light(printed, clearing.x - clearing.rx / 2 + Double($0), clearing.y) }
            XCTAssertGreaterThan(Double(row.filter { $0 > 0.7 }.count) / Double(row.count), 0.45)
            XCTAssertLessThan(row.min() ?? 1, 0.4)
        }
        // Away from the clearings the darkest tone is black, with only the gouge's thin lines in it.
        let dark = (0..<200).map { light(printed, 330 - 0.3 * Double($0), 13) }
        XCTAssertGreaterThan(Double(dark.filter { $0 < 0.3 }.count) / 200, 0.5)
        // Pulled from the left: half way, the right end is still bare.
        let half = strip.frame(age: PrintPaint.appear + (strip.length - PrintPaint.appear) * 0.3)
        XCTAssertGreaterThan(light(half, 340, 13), 0.85)

        // Gold: named in the medium, of a painted bar; its colour the warm yellow of some strength that is no accent.
        XCTAssertEqual(Gold.kind(medium: "tempera and gold on wood", style: .oil), .leaf)
        XCTAssertEqual(Gold.kind(medium: "Gum tempera, ink, and gold on paper", style: .gouache), .shell)
        XCTAssertEqual(Gold.kind(medium: "watercolor and gold paint on parchment", style: .water), .shell)
        XCTAssertEqual(Gold.kind(medium: "tempera i złoto na desce", style: .oil), .leaf)
        XCTAssertNil(Gold.kind(medium: "Oil on canvas", style: .oil))
        // Of any bar: a drawing's or a print's gold too.
        XCTAssertEqual(Gold.kind(medium: "Folding fan; ink on gold paper", style: .pen), .shell)
        let icon = shares([("#7a2e22", 0.26), ("#c9a24a", 0.34), ("#2f3b55", 0.18), ("#3a2a20", 0.14), ("#d9c8a0", 0.08)])
        XCTAssertEqual(Gold.colour(icon), 1)
        XCTAssertNil(Gold.colour(shares([("#7a2e22", 0.5), ("#2f3b55", 0.5)])))
        let place = try? XCTUnwrap(Gold.place(icon, style: .oil, width: 350, kind: .leaf))
        // On oil, where the gold's pulls lie: after the red's.
        XCTAssertEqual(place?.from ?? 0, 344 * 0.26 / 0.92, accuracy: 0.5)
        let gouache = try? XCTUnwrap(Gold.place(icon, style: .gouache, width: 350, kind: .shell))
        XCTAssertEqual(gouache?.from ?? 0, Paint.spans(icon, width: 350)[1].0 - 1, accuracy: 0.001)
        // No gold colour of its own (the Cleveland Tuti-nama leaf: its yellow an accent beside four beiges and a
        // grey-green): a short piece of gold all the same, on the colour nearest to gold, of every bar.
        var leaf = shares([("#bf9f7a", 0.189), ("#5b605e", 0.173), ("#9f7a6d", 0.172), ("#b58b6f", 0.164), ("#d5ad61", 0.065),
                           ("#be5d45", 0.031), ("#445786", 0.017)])
        for i in 4..<7 { leaf[i].accent = true }
        XCTAssertNil(Gold.colour(leaf))
        let yellow = Paint.spans(leaf, width: 350)[4]
        let miniature = try? XCTUnwrap(Gold.place(leaf, style: .gouache, width: 350, kind: .shell))
        XCTAssertEqual(((miniature?.from ?? 0) + (miniature?.to ?? 0)) / 2, (yellow.0 + yellow.1) / 2, accuracy: 0.001)
        XCTAssertEqual((miniature?.to ?? 0) - (miniature?.from ?? 0), Gold.short, accuracy: 0.001)
        for style in [PaintStyle.oil, .water, .pen] {
            let piece = Gold.place(leaf, style: style, width: 350, kind: .leaf)
            XCTAssertEqual((piece?.to ?? 0) - (piece?.from ?? 0), Gold.short, accuracy: 0.001, "\(style)")
            XCTAssertGreaterThanOrEqual(piece?.from ?? -1, 2)
            XCTAssertLessThanOrEqual(piece?.to ?? 999, 348)
        }
        // The light travels along it as the phone turns; held straight it is brightest in the middle.
        guard let place else { return }
        for kind in [Gold.Kind.leaf, .shell] {
            let leaf = GoldLeaf(place: Gold.Place(from: place.from, to: place.to, kind: kind), seed: 5)
            func bright(_ tilt: Double, _ x: Double) -> Double {
                let frame = leaf.frame(tilt: tilt), S = Double(PrintPaint.scale)
                var sum = 0.0
                for k in 0..<20 {
                    let c = frame.colour(Int((x - leaf.origin.x) * S), Int((4 + Double(k) - leaf.origin.y) * S))
                    sum += PrintPaint.lightness([c.red, c.green, c.blue])
                }
                return sum / 20
            }
            let left = place.from + 8, middle = (place.from + place.to) / 2, right = place.to - 8
            XCTAssertGreaterThan(bright(0, middle), bright(0, left) + 0.03, "\(kind)")
            XCTAssertGreaterThan(bright(0.8, right), bright(-0.8, right) + 0.05, "\(kind)")
            XCTAssertGreaterThan(bright(-0.8, left), bright(0.8, left) + 0.05, "\(kind)")
            XCTAssertEqual(leaf.frame(tilt: 0).cover(leaf.wide / 2, leaf.high / 2), 1, accuracy: 0.01)
            XCTAssertEqual(leaf.frame(tilt: 0).cover(1, leaf.high / 2), 0, accuracy: 0.01)
        }
    }

    func testTheGoldIsOneOfTheBarsPaintsAsHighAsItAndUnderItsContour() {
        // Mateusz 2026-11-15 00:27: „czy ono zasłania pasek koloru czy jest jego elementem? … Jeżeli jest elementem - to trzeba
        // go dać do wysokości paska? Nawet chyba pod czarna linia konturu”.
        func shares(_ list: [(String, Double)]) -> [PaintShare] { list.map { PaintShare(rgb: Paint.rgb($0.0)!, weight: $0.1, accent: false) } }
        let icon = shares([("#7a2e22", 0.26), ("#c9a24a", 0.34), ("#2f3b55", 0.18), ("#3a2a20", 0.14), ("#d9c8a0", 0.08)])
        let line = ContourLine(hex: "#1c1612", length: 3.4, width: 1.17)!
        let oil = ContouredStrip(OilStrip(shares: icon, width: 350, seed: 5, dark: false, relief: Paint.calm.plain), line: line, style: .oil,
                                 seed: 5)
        let bed = GoldBed.of(oil)
        guard let paint = bed.paint, let drawn = bed.line, let place = Gold.place(icon, style: .oil, width: 350, kind: .leaf) else {
            return XCTFail("no bed")
        }
        let leaf = GoldLeaf(place: place, seed: 5, bed: bed), frame = leaf.frame(tilt: 0), S = Double(PrintPaint.scale)
        func at(_ x: Double, _ y: Double) -> (cover: Double, light: Double) {
            let i = Int((x - leaf.origin.x) * S), j = Int((y - leaf.origin.y) * S), c = frame.colour(i, j)
            return (frame.cover(i, j), PrintPaint.lightness([c.red, c.green, c.blue]))
        }
        // Where the paint is, the gold; where it is not, nothing: as high as the paint, in its shape.
        var both = 0, gold = 0, bare = 0, over = 0
        for x in stride(from: place.from + 4, to: place.to - 4, by: 1.0) {
            for y in stride(from: -4.5, to: Paint.bar + 4.5, by: 0.5) {
                let there = GoldBed.sample(paint, x, y).alpha, seen = at(x, y).cover
                if there > 0.98 { both += 1; if seen > 0.95 { gold += 1 } }
                if there < 0.02 { bare += 1; if seen > 0.05 { over += 1 } }
            }
        }
        XCTAssertGreaterThan(both, 1000)
        XCTAssertGreaterThan(Double(gold) / Double(both), 0.97)
        XCTAssertEqual(Double(over) / Double(max(1, bare)), 0, accuracy: 0.03)
        // The contour, drawn round the paint, lies over the gold: dark where it runs.
        var lined = 0, dark = 0
        for x in stride(from: place.from + 4, to: place.to - 4, by: 1.0) {
            for y in stride(from: -4.5, to: Paint.bar + 4.5, by: 0.5) where GoldBed.sample(drawn, x, y).alpha > 0.9 {
                lined += 1
                if at(x, y).light < 0.3 { dark += 1 }
            }
        }
        XCTAssertGreaterThan(lined, 20)
        XCTAssertGreaterThan(Double(dark) / Double(lined), 0.8)
        // A gouache's gold, without a bed, fills the bar's height and no more.
        let flat = GoldLeaf(place: place, seed: 5).frame(tilt: 0)
        XCTAssertEqual(flat.cover(leaf.wide / 2, Int((Paint.bar / 2 + 5) * S)), 1, accuracy: 0.01)
        XCTAssertEqual(flat.cover(leaf.wide / 2, Int(3 * S)), 0, accuracy: 0.01)
    }

    func testAPaintsSwatchOfAPrintOrADrawingIsASlipOfItsPaper() {
        let middle = Int(Paint.half) * PrintPaint.scale
        var painters = [(String, PaintPainter)]()
        for tool in [LineTool.burin, .pen, .pencil] { painters.append(("\(tool)", LinePatch(rgb: [40, 60, 120], index: 1, seed: 5, tool: tool))) }
        for press in [InkPress.wood, .stone, .screen, .offset] { painters.append(("\(press)", InkStamp(rgb: [40, 60, 120], index: 1, seed: 5, press: press))) }
        painters.append(("gouache", GouacheDab(rgb: [40, 60, 120], index: 1, seed: 5)))
        for (name, painter) in painters {
            XCTAssertEqual(painter.wide, Int(2 * Paint.half) * PrintPaint.scale, name)
            XCTAssertGreaterThan(painter.length, 0.4, name)
            XCTAssertLessThan(painter.length, 1.6, name)
            XCTAssertEqual(covered(painter.frame(age: 0)), 0, name)
            let whole = painter.frame(age: painter.length)
            // A slip of paper about the swatch's size, with the paint on it: blue over cream.
            XCTAssertEqual(whole.cover(middle, middle), 1, accuracy: 0.01, name)
            XCTAssertEqual(whole.cover(2, 2), 0, accuracy: 0.01, name)
            var blue = 0, paper = 0
            for j in stride(from: middle - 24, through: middle + 24, by: 1) {
                for i in stride(from: middle - 24, through: middle + 24, by: 1) {
                    let c = whole.colour(i, j)
                    if c.red - c.blue < 10 { blue += 1 }
                    if c.red > 200, c.red > c.blue + 12 { paper += 1 }
                }
            }
            XCTAssertGreaterThan(blue, 300, name)
            if ["wood", "stone", "screen", "offset"].contains(name) { XCTAssertGreaterThan(blue, 1600, name) } else { XCTAssertGreaterThan(paper, 20, name) }
            let corner = whole.colour(middle - 33, middle)
            XCTAssertGreaterThan(corner.red, 200, name)
        }
    }

    func testTheNoiseIsTheSameEachTimeAndStaysInItsBounds() {
        for k in 0..<400 {
            let x = Double(k) * 0.37 - 30, y = Double(k) * 0.91 - 70
            let value = Paint.noise(x, y, 41)
            XCTAssertGreaterThanOrEqual(value, 0)
            XCTAssertLessThanOrEqual(value, 1)
            XCTAssertEqual(value, Paint.noise(x, y, 41))
        }
        var one = PaintRandom(22), two = PaintRandom(22)
        for _ in 0..<50 {
            let value = one.next()
            XCTAssertEqual(value, two.next())
            XCTAssertGreaterThanOrEqual(value, 0)
            XCTAssertLessThan(value, 1)
        }
        XCTAssertEqual(Paint.rgb("#7C8F45") ?? [], [124, 143, 69])
        XCTAssertNil(Paint.rgb("zielony"))
        XCTAssertEqual(Paint.seed("met-436535"), Paint.seed("met-436535"))
        XCTAssertTrue((1...60).contains(Paint.seed("met-436535")))
    }

    /// Mateusz 2026-11-12 10:47: „przeróbmy akwarele i pastele tak, żeby
    /// akcenty leżały "na wierzchu"”; 11:02: „akwarela, gwasz - chyba
    /// akcenty trzeba robić na czystym papierze - zostawiać niezamalowane
    /// kółeczko”.
    func testWatercolourFillsTheBarWithItsBigColoursAndLeavesPaperForTheSmall() {
        let strip = WaterStrip(shares: jatte, width: 350, seed: 5)
        XCTAssertEqual(strip.wide, 382 * Paint.scale)
        XCTAssertEqual(strip.high, 58 * Paint.scale)
        XCTAssertEqual(covered(strip.frame(age: 0)), 0)
        // The four big colours are washes over the whole bar, the three small ones accents.
        let mains = Array(jatte.prefix(4)), spans = WaterStrip.spans(mains, width: 350)
        XCTAssertEqual(spans.last?.1 ?? 0, 350, accuracy: 0.001)
        XCTAssertEqual(strip.touches.map(\.rgb), [jatte[4].rgb, jatte[5].rgb, jatte[6].rgb])
        /// A place in a wash that is clear of the accents.
        func clear(_ span: (Double, Double)) -> Double {
            stride(from: span.0 + 8, to: span.1 - 8, by: 2).first { x in strip.touches.allSatisfy { abs($0.x - x) > $0.round + 4 } } ?? span.0 + 8
        }
        // Half a second in only the first stroke is down.
        let early = strip.frame(age: 0.3)
        XCTAssertGreaterThan(early.cover(pixel(clear((6, 40)), 13).0, pixel(clear((6, 40)), 13).1), 0.8)
        XCTAssertEqual(early.cover(pixel(spans[3].0 + 10, 13).0, pixel(spans[3].0 + 10, 13).1), 0)
        let dry = strip.frame(age: strip.length)
        for (i, span) in spans.enumerated() {
            let at = pixel(clear(span), 13)
            XCTAssertGreaterThan(dry.cover(at.0, at.1), 0.85, "colour \(i)")
            let colour = dry.colour(at.0, at.1)
            XCTAssertEqual(colour.red, mains[i].rgb[0], accuracy: 45, "colour \(i)")
            XCTAssertEqual(colour.green, mains[i].rgb[1], accuracy: 45, "colour \(i)")
            XCTAssertEqual(colour.blue, mains[i].rgb[2], accuracy: 45, "colour \(i)")
        }
        // The washes go round each accent's place: when they are down it is paper still, with only a half tone
        // of the wash on it (14:28 that day: „kropka akcentu akwareli niech zostawia mniej pustego papieru lub
        // delikatnie go wybarwia półtonem”).
        let washed = strip.frame(age: (strip.touches.first?.at ?? 0) - 0.01)
        for (n, touch) in strip.touches.enumerated() {
            XCTAssertTrue((16...19).contains(2 * touch.round), "accent \(n)")
            XCTAssertGreaterThan(touch.x - touch.round, 5)
            XCTAssertLessThan(touch.x + touch.round, 345)
            XCTAssertGreaterThan(touch.y - touch.round, 1)
            XCTAssertLessThan(touch.y + touch.round, Paint.bar - 1)
            for other in strip.touches.dropFirst(n + 1) { XCTAssertGreaterThan(abs(other.x - touch.x), other.round + touch.round + 4) }
            let middle = pixel(touch.x, touch.y)
            XCTAssertEqual(washed.cover(middle.0, middle.1), WaterStrip.round.pale, accuracy: 0.06, "accent \(n)")
            // Paint on both sides of it.
            for side in [-1.0, 1.0] {
                let at = pixel(touch.x + side * (touch.round + 2.5), touch.y)
                XCTAssertGreaterThan(washed.cover(at.0, at.1), 0.8, "accent \(n), \(side)")
            }
            // Then its own paint in it, pure: nothing is under it.
            XCTAssertGreaterThan(dry.cover(middle.0, middle.1), 0.85, "accent \(n)")
            let colour = dry.colour(middle.0, middle.1)
            XCTAssertEqual(colour.red, touch.rgb[0], accuracy: 30, "accent \(n)")
            XCTAssertEqual(colour.green, touch.rgb[1], accuracy: 30, "accent \(n)")
            XCTAssertEqual(colour.blue, touch.rgb[2], accuracy: 30, "accent \(n)")
            // On one side it stops short of the wash, and a little of the pale paper stays between them.
            let off = (touch.lean.x * touch.lean.x + touch.lean.y * touch.lean.y).squareRoot()
            XCTAssertTrue((1.7...2.5).contains(off), "accent \(n)")
            XCTAssertGreaterThan(abs(touch.lean.x), abs(touch.lean.y), "accent \(n)")
            func along(_ far: Double) -> (Int, Int) { pixel(touch.x + far * touch.lean.x / off, touch.y + far * touch.lean.y / off) }
            let bare = stride(from: 0.5, through: 3, by: 0.5).map { dry.cover(along($0 - touch.round).0, along($0 - touch.round).1) }.min() ?? 1
            XCTAssertLessThan(bare, WaterStrip.round.pale + 0.08, "accent \(n)")
            XCTAssertGreaterThan(bare, 0.15, "accent \(n)")
            // On the other it lies over the wash and has run into it (Mateusz 2026-11-12 11:21: „plamka
            // akcentu może częściowo nachodzić/zlewać się z resztą paska”): the wash there has taken its colour.
            let taken = stride(from: 0.5, through: 3, by: 0.5).compactMap { far -> Double? in
                let at = along(touch.round + far)
                guard washed.cover(at.0, at.1) > 0.85, dry.cover(at.0, at.1) > 0.85 else { return nil }
                let was = washed.colour(at.0, at.1), now = dry.colour(at.0, at.1)
                return abs(now.red - was.red) + abs(now.green - was.green) + abs(now.blue - was.blue)
            }.max() ?? 0
            XCTAssertGreaterThan(taken, 40, "accent \(n)")
        }
        // The accents come one after another when the washes are down.
        XCTAssertEqual(strip.touches.map(\.at), strip.touches.map(\.at).sorted())
        XCTAssertGreaterThan(strip.touches[0].at, 3 * WaterStrip.apart + WaterStrip.stroke)
        XCTAssertEqual(strip.last, (strip.touches.last?.at ?? 0) + WaterStrip.accents.spread, accuracy: 0.001)
        // A work of big colours only is washes side by side, as it was.
        let plain = WaterStrip(shares: Array(jatte.prefix(3)), width: 350, seed: 5)
        XCTAssertTrue(plain.touches.isEmpty)
        XCTAssertEqual(plain.last, 2 * WaterStrip.apart + WaterStrip.stroke, accuracy: 0.001)
        // Nothing far off the bar, and nothing changes once it is dry.
        XCTAssertEqual(dry.cover(2, 2), 0)
        XCTAssertEqual(strip.frame(age: 999).bytes, dry.bytes)
    }

    /// The colour about a point of the bar, 0…255 each: the mean of a few pixels, so that no one bristle's streak decides.
    private func colour(_ frame: PaintFrame, _ x: Double, _ y: Double) -> (red: Double, green: Double, blue: Double) {
        var sum = (0.0, 0.0, 0.0), count = 0.0
        for dy in stride(from: -3.0, through: 3.0, by: 1) {
            for dx in stride(from: -1.0, through: 1.0, by: 1) {
                let at = pixel(x + dx, y + dy), colour = frame.colour(at.0, at.1)
                sum = (sum.0 + colour.red, sum.1 + colour.green, sum.2 + colour.blue)
                count += 1
            }
        }
        return (sum.0 / count, sum.1 / count, sum.2 / count)
    }

    /// Mateusz 2026-11-11 18:59: „Same farby na pasku jednak bliżej
    /// siebie, mogą się trochę mieszać ze sobą i dawać płynniejsze
    /// przejście. Tak jakby malarz poszczególnymi pociągnięciami malował
    /// gradient. Akcenty z końca jako pacnięcia na wierzchu.”
    func testOilIsOneBandOfPullsWithTheSmallColoursAsTouchesOnTop() {
        let pulls = OilStrip.pulls(jatte, width: 350, seed: 5)
        let mains = pulls.filter { !$0.on && !$0.over }, accents = pulls.filter(\.on)
        // The four big colours are pulls (the widest in two), the three small ones touches on top.
        XCTAssertEqual(mains.count, 5)
        XCTAssertEqual(accents.map(\.rgb), [jatte[4].rgb, jatte[5].rgb, jatte[6].rgb])
        XCTAssertEqual(mains.map(\.rgb), [jatte[0].rgb, jatte[0].rgb, jatte[1].rgb, jatte[2].rgb, jatte[3].rgb])
        XCTAssertEqual(mains[0].a, 0)
        XCTAssertNil(mains[0].under)
        for (before, after) in zip(mains, mains.dropFirst()) {
            // Each begun in the wet paint of the one before, with that paint on the brush.
            XCTAssertEqual(after.a, before.e - OilStrip.Look.current.back, accuracy: 0.001)
            XCTAssertEqual(after.under, before.rgb)
            XCTAssertGreaterThan(after.blend, 0.3)
            XCTAssertGreaterThan(after.at, before.at)
        }
        XCTAssertLessThanOrEqual(mains[mains.count - 1].e, 350)
        // The accents come last, on the body of a pull: not across the place where one begins, not on each other.
        let seams = mains.dropFirst().map(\.a)
        for (n, accent) in accents.enumerated() {
            XCTAssertTrue(accent.touch)
            XCTAssertNil(accent.under)
            XCTAssertGreaterThanOrEqual(accent.at, mains[mains.count - 1].at + mains[mains.count - 1].takes)
            XCTAssertGreaterThan(accent.a, 0)
            XCTAssertLessThan(accent.e, 350 - 16)
            for seam in seams { XCTAssertFalse(seam + 3 > accent.a - 5 && seam + 3 < accent.e + 10, "accent \(n)") }
            for other in accents.prefix(n) { XCTAssertTrue(accent.a > other.e + 8 || accent.e < other.a - 8, "accent \(n)") }
        }
        // Enough of the picture stays in the pulls: of eight equal colours only three are accents, and one colour alone is a pull.
        let equal = shares((0..<8).map { _ in ("#6A7F9A", 0.125) })
        XCTAssertEqual(OilStrip.pulls(equal, width: 350, seed: 5).filter(\.on).count, 3)
        XCTAssertEqual(OilStrip.pulls(shares([("#6A7F9A", 1)]), width: 350, seed: 5).filter(\.on).count, 0)
        XCTAssertTrue(OilStrip.pulls([], width: 350, seed: 5).isEmpty)

        let strip = OilStrip(shares: jatte, width: 350, seed: 5, dark: false)
        XCTAssertEqual(strip.last, pulls.map { $0.at + $0.takes }.max() ?? 0, accuracy: 0.001)
        XCTAssertEqual(strip.length, strip.last + OilStrip.lag + OilStrip.soak, accuracy: 0.001)
        XCTAssertEqual(covered(strip.frame(age: 0)), 0)
        let early = strip.frame(age: 0.3)
        let first = pixel(mains[0].a + 8, 13), fourth = pixel(mains[3].a + 24, 13)
        XCTAssertGreaterThan(early.cover(first.0, first.1), 0.9)
        XCTAssertEqual(early.cover(fourth.0, fourth.1), 0)
        // All the paint down: one band, no paper between the pulls; only the last one runs dry.
        let wet = strip.frame(age: strip.last), last = mains[mains.count - 1]
        for x in stride(from: 6.0, to: last.a + 0.4 * (last.e - last.a), by: 4) {
            let at = pixel(x, 13)
            XCTAssertGreaterThan(wet.cover(at.0, at.1), 0.9, "at \(x)")
        }
        let green = wet.colour(first.0, first.1)
        XCTAssertEqual(green.green, jatte[0].rgb[1], accuracy: 60)
        XCTAssertGreaterThan(green.green, green.blue + 30)
        // An accent is on top of the paint that was there: green before it, orange after.
        let orange = accents[0], spot = (x: orange.a + 0.45 * (orange.e - orange.a), y: 13 + orange.dy)
        let under = colour(strip.frame(age: orange.at), spot.x, spot.y), over = colour(wet, spot.x, spot.y)
        XCTAssertGreaterThan(under.green, under.red + 10)
        XCTAssertGreaterThan(over.red, over.green + 40)
        // On a dark page the same paint.
        let dark = OilStrip(shares: jatte, width: 350, seed: 5, dark: true).frame(age: 99)
        XCTAssertEqual(dark.cover(first.0, first.1), wet.cover(first.0, first.1), accuracy: 0.01)
    }

    func testOilColoursGoOverIntoEachOther() {
        // Two colours, each wide enough for three pulls.
        let two = shares([("#B03020", 0.5), ("#2040B0", 0.5)])
        let pulls = OilStrip.pulls(two, width: 350, seed: 5).filter { !$0.over }
        XCTAssertEqual(pulls.count, 6)
        XCTAssertFalse(pulls.contains(where: \.on))
        // The pull next to the other colour has some of it on the brush; the ones away from it are pure.
        XCTAssertEqual(pulls[0].rgb, two[0].rgb)
        XCTAssertEqual(pulls[5].rgb, two[1].rgb)
        XCTAssertGreaterThan(pulls[2].rgb[2], two[0].rgb[2] + 5)
        XCTAssertLessThan(pulls[2].rgb[0], two[0].rgb[0] - 5)
        XCTAssertGreaterThan(pulls[3].rgb[0], two[1].rgb[0] + 10)
        XCTAssertLessThan(pulls[3].rgb[2], two[1].rgb[2] - 10)
        for (mixed, pure) in zip(OilStrip.mixed(two[0].rgb, two[1].rgb, 0), two[0].rgb) { XCTAssertEqual(mixed, pure, accuracy: 0.001) }
        // Along the bar red gives way to blue by degrees: no place where one stops and the other begins.
        let done = OilStrip(shares: two, width: 350, seed: 5, dark: false).frame(age: 99)
        func warm(_ x: Double) -> Double {
            let here = colour(done, x, 13)
            return here.red / max(1, here.red + here.blue)
        }
        let left = warm(40), right = warm(pulls[5].a + 0.6 * (pulls[5].e - pulls[5].a))
        XCTAssertGreaterThan(left, 0.75)
        XCTAssertLessThan(right, 0.3)
        let between = stride(from: pulls[2].a + 10, through: pulls[4].a + 30, by: 6).map(warm)
        XCTAssertGreaterThanOrEqual(between.filter { $0 > right + 0.12 && $0 < left - 0.12 }.count, 5)
        for (here, next) in zip(between, between.dropFirst()) { XCTAssertLessThan(abs(here - next), 0.36) }
    }

    /// Mateusz 2026-11-15 15:10: „Pasek koloru dla farb jest zbyt
    /// agresywny. Chciałbym żeby bardziej zamykał się w prostokącie? A w
    /// ramach jednego odcinka koloru zawierał może więcej pociągnięć
    /// pędzla?”; 16:03, of sketch 48: „D”.
    func testTheLaidOilBarKeepsToItsRectangleWithMorePullsInEachColour() {
        XCTAssertEqual(OilStrip.Look.current, .laid)
        let pulls = OilStrip.pulls(jatte, width: 350, seed: 5)
        let grounds = pulls.filter { !$0.on && !$0.over }, overs = pulls.filter(\.over), accents = pulls.filter(\.on)
        // Each colour laid in, then gone over with short pulls partly across the bar, a little lighter or darker.
        XCTAssertGreaterThanOrEqual(overs.count, 15)
        for pull in overs {
            XCTAssertFalse(pull.on)
            XCTAssertLessThanOrEqual(pull.e - pull.a, 28.001)
            XCTAssertLessThan(pull.wide, 0.65 * Paint.bar / 2)
            XCTAssertLessThanOrEqual(abs(pull.dy) + pull.wide, Paint.bar / 2)
            XCTAssertGreaterThanOrEqual(pull.a, 0)
            XCTAssertLessThanOrEqual(pull.e, 350)
            XCTAssertGreaterThanOrEqual(pull.at, grounds.map(\.at).max() ?? 0)
            XCTAssertNotNil(pull.under)
        }
        XCTAssertTrue(overs.contains { $0.rgb[0] > ($0.under ?? [])[0] } && overs.contains { $0.rgb[0] < ($0.under ?? [])[0] })
        // The accents still come last, on top.
        for accent in accents { XCTAssertGreaterThanOrEqual(accent.at, overs.map(\.at).max() ?? 0) }

        let laid = OilStrip(shares: jatte, width: 350, seed: 5, dark: false).frame(age: 99)
        let before = OilStrip(shares: jatte, width: 350, seed: 5, dark: false, look: .before).frame(age: 99)
        func alpha(_ frame: PaintFrame, _ x: Int, _ y: Int) -> UInt8 { frame.bytes[4 * (y * frame.wide + x) + 3] }
        // No dry brush at the bar's end: the paint is whole up to where it stops, and stops there.
        func end(_ frame: PaintFrame) -> Double {
            var sum = 0.0, count = 0.0
            for x in stride(from: 332.0, through: 341, by: 0.5) {
                for y in stride(from: 6.0, through: 20, by: 0.5) {
                    let at = pixel(x, y)
                    sum += frame.cover(at.0, at.1)
                    count += 1
                }
            }
            return sum / count
        }
        XCTAssertGreaterThan(end(laid), 0.9)
        XCTAssertGreaterThan(end(laid), end(before) + 0.15)
        let past = pixel(350 - 6 + 5, 13)
        XCTAssertLessThan(laid.cover(past.0, past.1), 0.05)
        // Its top and foot keep to a line: they wander less than the old bar's.
        func wander(_ frame: PaintFrame) -> Double {
            var tops = [Int](), feet = [Int]()
            for x in stride(from: 30 * Paint.scale, to: frame.wide - 60 * Paint.scale, by: 2) {
                let painted = (0..<frame.high).filter { alpha(frame, x, $0) > 200 }
                if let top = painted.first, let foot = painted.last {
                    tops.append(top)
                    feet.append(foot)
                }
            }
            func spread(_ values: [Int]) -> Double { Double((values.max() ?? 0) - (values.min() ?? 0)) / Double(Paint.scale) }
            return max(spread(tops), spread(feet))
        }
        XCTAssertLessThan(wander(laid), 0.6 * wander(before))
        XCTAssertLessThan(wander(laid), 4)
        // Its contour is thinner than the picture's lines give.
        let line = ContourLine(rgb: [30, 27, 24], length: 5, width: 1.1)
        let contoured = ContouredStrip(OilStrip(shares: jatte, width: 350, seed: 5, dark: false), line: line, style: .oil, seed: 5)
        XCTAssertEqual(contoured.line.thick, 0.6 * line.thick, accuracy: 0.001)
        // A paint's swatch is one touch, as it was.
        XCTAssertEqual(OilStrip(touch: jatte[0].rgb, index: 0, seed: 5, dark: false).look, .before)
    }

    /// Thick paint (sketch 50 F, Mateusz 2026-11-15 19:15: „Raczej F, ale te
    /// spokojne partie mogą być mniej 3D. Malowane bardziej płasko”): each
    /// colour a calm, flatter part and a part of many short pulls. Smooth
    /// paint and paint of no known manner as in 1.145.157 („Wersja Vermeer - super”).
    func testThickOilPaintHasACalmFlatPartAndAPartOfManyPullsInEachColour() {
        for relief in [Paint.calm.smooth, Paint.calm.even, Paint.calm.plain] {
            let even = Paint.even(relief: relief), thick = OilStrip.thick(relief: relief)
            XCTAssertEqual(thick, 0)
            let now = OilStrip.pulls(jatte, width: 350, seed: 5, even: even, thick: thick)
            let was = OilStrip.pulls(jatte, width: 350, seed: 5, even: even, thick: thick, look: .gone)
            XCTAssertEqual(now.map(\.a), was.map(\.a))
            XCTAssertEqual(now.map(\.rgb), was.map(\.rgb))
        }
        XCTAssertEqual(OilStrip.thick(relief: Paint.calm.late), 1)
        XCTAssertEqual(OilStrip.thick(relief: Paint.calm.thick), 1)
        let pulls = OilStrip.pulls(jatte, width: 350, seed: 5, thick: 1)
        let gone = OilStrip.pulls(jatte, width: 350, seed: 5, thick: 1, look: .gone)
        let overs = pulls.filter(\.over)
        // Many more short pulls, but in parts: long stretches of the bar have none over them.
        XCTAssertGreaterThan(overs.count, gone.filter(\.over).count + 15)
        var calm = [(from: Double, to: Double)](), x = 0.0
        while x < 344 {
            let clear = !overs.contains { $0.a - 1 < x && x < $0.e + 1 }
            if clear, let last = calm.last, last.to >= x - 0.5 { calm[calm.count - 1].to = x } else if clear { calm.append((x, x)) }
            x += 0.5
        }
        let long = calm.filter { $0.to - $0.from >= 20 }
        XCTAssertGreaterThanOrEqual(long.count, 3)
        let still = long.reduce(0) { $0 + $1.to - $1.from }
        XCTAssertGreaterThan(still, 0.3 * 344)
        XCTAssertLessThan(still, 0.75 * 344)
        // The accents keep their places.
        XCTAssertEqual(pulls.filter(\.on).map(\.a), gone.filter(\.on).map(\.a))
        // The calm parts lie flatter: less light and shade on them than the same pulls at full height.
        var raised = OilStrip.Look.laid
        raised.flat = 0
        let flat = OilStrip(shares: jatte, width: 350, seed: 5, dark: false, relief: Paint.calm.thick).frame(age: 99)
        let full = OilStrip(shares: jatte, width: 350, seed: 5, dark: false, relief: Paint.calm.thick, look: raised).frame(age: 99)
        /// How much the lightness changes from a point to the one under it, on the average.
        func shading(_ frame: PaintFrame) -> Double {
            var sum = 0.0, count = 0.0
            for part in long {
                for x in stride(from: part.from + 8, through: part.to - 8, by: 0.5) {
                    for y in stride(from: 5.0, through: Paint.bar - 5.5, by: 0.5) {
                        let at = pixel(x, y), q = 4 * (at.1 * frame.wide + at.0), under = q + 4 * frame.wide
                        let here = Double(frame.bytes[q]) + Double(frame.bytes[q + 1]) + Double(frame.bytes[q + 2])
                        let there = Double(frame.bytes[under]) + Double(frame.bytes[under + 1]) + Double(frame.bytes[under + 2])
                        sum += abs(here - there)
                        count += 1
                    }
                }
            }
            return sum / max(count, 1)
        }
        XCTAssertLessThan(shading(flat), 0.8 * shading(full))
    }

    /// Mateusz 2026-11-11 18:59: „Przy lini kolorów robionych farba
    /// olejna także dodaj „tłustą plamę” na papierze pod spodem.”
    func testThePaperUnderTheOilBarSoaksTheOilUp() {
        let strip = OilStrip(shares: jatte, width: 350, seed: 5, dark: false)
        func count(_ frame: PaintFrame, _ range: ClosedRange<UInt8>) -> Int {
            var count = 0
            for k in 0..<(frame.wide * frame.high) where range.contains(frame.bytes[4 * k + 3]) { count += 1 }
            return count
        }
        // A faint stain round the paint that was not there when the first pulls were just down, and comes slowly.
        let begun = strip.frame(age: 0.5), wet = strip.frame(age: strip.last), soaked = strip.frame(age: strip.length)
        XCTAssertLessThan(count(begun, 12...80), 1200)
        // Round the paint: paper bare when the paint was down, stained once soaked. (Counted outside the paint:
        // the laid bar's soft hem has faint paint of its own at its edge.)
        func stained(_ frame: PaintFrame) -> Int {
            var count = 0
            for k in 0..<(frame.wide * frame.high) where wet.bytes[4 * k + 3] < 5 && frame.bytes[4 * k + 3] >= 12 { count += 1 }
            return count
        }
        XCTAssertGreaterThan(stained(soaked), 800)
        XCTAssertLessThan(stained(wet), 100)
        let half = strip.frame(age: strip.last + OilStrip.soak / 2)
        XCTAssertGreaterThan(count(half, 12...80), count(wet, 12...80))
        XCTAssertLessThan(count(half, 5...80), count(soaked, 5...80))
        // The paint itself is as it was, and the stain stays near it.
        XCTAssertEqual(Double(count(soaked, 201...255)), Double(count(wet, 201...255)), accuracy: 60)
        XCTAssertEqual(soaked.cover(2, 2), 0)
        XCTAssertEqual(soaked.cover(soaked.wide / 2, 4), 0)
        XCTAssertEqual(strip.frame(age: 999).bytes, soaked.bytes)
        // On a dark page too.
        let dark = OilStrip(shares: jatte, width: 350, seed: 5, dark: true).frame(age: 99)
        XCTAssertGreaterThan(count(dark, 12...80), 3000)
    }

    /// Mateusz 2026-11-12 13:46: „"3d" farby olejnej jest zbyt duże, trochę
    /// musimy je uspokoić. Co prawda świetnie wygląda np. u Van Gogha, ale
    /// źle sprawdza się w baroku czy gotyku. chyba że jesteśmy w stanie to
    /// zróżnicować i dostosować do obrazu (tego jak gładko czy ostro jest
    /// malowany)?”
    func testTheOilPaintIsAsHighAsTheWorkIsPainted() {
        // By the style a museum names, by tempera, else by the year.
        XCTAssertEqual(Paint.relief(year: 1889, styles: ["Post-Impressionism"]), Paint.calm.thick)
        XCTAssertEqual(Paint.relief(year: 1905, styles: ["Fauvism"]), Paint.calm.thick)
        XCTAssertEqual(Paint.relief(year: 1874, styles: ["Impressionism", "19th century"]), Paint.calm.loose)
        XCTAssertEqual(Paint.relief(year: 1660, styles: ["Baroque", "Dutch Golden Age"]), Paint.calm.smooth)
        XCTAssertEqual(Paint.relief(year: 1931, styles: ["Surrealism"]), Paint.calm.smooth)
        XCTAssertEqual(Paint.relief(year: nil, medium: "Tempera and gold on panel"), Paint.calm.smooth)
        XCTAssertEqual(Paint.relief(year: 1440), Paint.calm.smooth)
        XCTAssertEqual(Paint.relief(year: 1650), Paint.calm.smooth)
        XCTAssertEqual(Paint.relief(year: 1830), Paint.calm.even)
        XCTAssertEqual(Paint.relief(year: 1875), Paint.calm.loose)
        XCTAssertEqual(Paint.relief(year: 1889), Paint.calm.late)
        XCTAssertEqual(Paint.relief(year: nil), Paint.calm.plain)
        XCTAssertLessThan(Paint.calm.smooth, Paint.calm.even)
        XCTAssertLessThan(Paint.calm.even, Paint.calm.plain)
        XCTAssertLessThan(Paint.calm.plain, Paint.calm.loose)
        XCTAssertLessThan(Paint.calm.loose, Paint.calm.late)
        XCTAssertLessThanOrEqual(Paint.calm.late, Paint.calm.thick)
        // The same paint in the same places (thick paint's calm parts aside, `.gone`); the lower it is,
        // the less its light and shade.
        let thick = OilStrip(shares: jatte, width: 350, seed: 5, dark: false, relief: Paint.calm.thick, look: .gone).frame(age: 99)
        let plain = OilStrip(shares: jatte, width: 350, seed: 5, dark: false, relief: Paint.calm.plain, look: .gone).frame(age: 99)
        let smooth = OilStrip(shares: jatte, width: 350, seed: 5, dark: false, relief: Paint.calm.smooth, look: .gone).frame(age: 99)
        /// How much the paint's lightness changes from a pixel to the one under it, on the average.
        func rough(_ frame: PaintFrame) -> Double {
            var sum = 0.0, count = 0.0
            for y in 0..<(frame.high - 1) {
                for x in 0..<frame.wide {
                    let q = 4 * (y * frame.wide + x), under = q + 4 * frame.wide
                    guard frame.bytes[q + 3] == 255, frame.bytes[under + 3] == 255 else { continue }
                    let here = Double(frame.bytes[q]) + Double(frame.bytes[q + 1]) + Double(frame.bytes[q + 2])
                    let there = Double(frame.bytes[under]) + Double(frame.bytes[under + 1]) + Double(frame.bytes[under + 2])
                    sum += abs(here - there)
                    count += 1
                }
            }
            return sum / max(count, 1)
        }
        func solid(_ frame: PaintFrame) -> Int {
            var count = 0
            for k in 0..<(frame.wide * frame.high) where frame.bytes[4 * k + 3] == 255 { count += 1 }
            return count
        }
        XCTAssertEqual(solid(thick), solid(plain))
        XCTAssertLessThan(rough(plain), 0.8 * rough(thick))
        XCTAssertLessThan(rough(smooth), 0.6 * rough(thick))
        XCTAssertGreaterThan(rough(smooth), 0)
    }

    /// Mateusz 2026-11-12 14:28: „dla baroku i gotyku - uspokójmy także
    /// 'linie' farby - mniej ekspresyjnie, równiej, z miększymi
    /// przejściami.”
    func testASmoothPaintIsLaidWithAnEvenHand() {
        XCTAssertEqual(Paint.even(relief: Paint.calm.smooth), 1)
        XCTAssertEqual(Paint.even(relief: Paint.calm.plain), 0)
        XCTAssertEqual(Paint.even(relief: Paint.calm.thick), 0)
        XCTAssertTrue((0.3...0.5).contains(Paint.even(relief: Paint.calm.even)))
        // A lively hand's pulls are those of sketch 30, as they were.
        let lively = OilStrip.pulls(jatte, width: 350, seed: 5).filter { !$0.over }
        let even = OilStrip.pulls(jatte, width: 350, seed: 5, even: 1).filter { !$0.over }
        XCTAssertEqual(OilStrip(shares: jatte, width: 350, seed: 5, dark: false, relief: Paint.calm.late).pulls.filter { !$0.over }.map(\.tilt),
                       lively.map(\.tilt))
        // As many pulls at the same times, of the same colours' places.
        XCTAssertEqual(even.count, lively.count)
        XCTAssertEqual(even.map(\.at), lively.map(\.at))
        func spread(_ values: [Double]) -> Double { (values.max() ?? 0) - (values.min() ?? 0) }
        let mains = lively.indices.filter { !lively[$0].on }
        XCTAssertEqual(mains.map { even[$0].e }, mains.map { lively[$0].e })
        XCTAssertEqual(even.map(\.on), lively.map(\.on))
        // Straighter, level, alike in width, narrowing less.
        for index in lively.indices {
            XCTAssertLessThanOrEqual(abs(even[index].tilt), 0.3 * abs(lively[index].tilt) + 0.000_001)
            XCTAssertLessThanOrEqual(abs(even[index].dy), 0.3 * abs(lively[index].dy) + 0.000_001)
            XCTAssertLessThan(even[index].sway, 0.3 * lively[index].sway)
            XCTAssertLessThan(even[index].taper, 0.3 * lively[index].taper)
        }
        XCTAssertLessThan(spread(mains.map { even[$0].wide }), 0.3 * spread(mains.map { lively[$0].wide }))
        // Softer where one goes over into the next: begun further back in its wet paint, with more of it
        // on the brush, carried further.
        for index in mains.dropFirst() {
            XCTAssertEqual(even[index].a, lively[index].a - OilStrip.evened.back, accuracy: 0.001)
            XCTAssertGreaterThan(even[index].blend, lively[index].blend + 0.2)
            XCTAssertGreaterThan(even[index].carry.0, 1.5 * lively[index].carry.0)
        }
        // The last pull does not run as dry.
        // (Only where the last pull runs dry at all: the laid bar stops before.)
        if let end = mains.last, OilStrip.Look.current.tail { XCTAssertGreaterThan(even[end].full, lively[end].full) }
        // In the picture: the sides of the paint wander less.
        func edge(_ frame: PaintFrame) -> Double {
            // How much the paint's upper edge moves from one column to the next, on the average.
            var tops = [Int]()
            for x in stride(from: 40 * Paint.scale, to: frame.wide - 80 * Paint.scale, by: 1) {
                if let top = (0..<frame.high).first(where: { frame.bytes[4 * ($0 * frame.wide + x) + 3] > 200 }) { tops.append(top) }
            }
            guard tops.count > 1 else { return 0 }
            return zip(tops, tops.dropFirst()).reduce(0.0) { $0 + abs(Double($1.1 - $1.0)) } / Double(tops.count - 1)
        }
        let rough = OilStrip(shares: jatte, width: 350, seed: 5, dark: false, relief: Paint.calm.plain).frame(age: 99)
        let calm = OilStrip(shares: jatte, width: 350, seed: 5, dark: false, relief: Paint.calm.smooth).frame(age: 99)
        XCTAssertLessThan(edge(calm), 0.8 * edge(rough))
    }

    func testAPaintsSwatchIsATouchADabOrAScribbleOfItsColour() {
        let rgb = Paint.rgb("#3B4FA0") ?? [0, 0, 0]
        // In oil a touch of the brush, as the bar's small colours are
        // (13:50: „kropki kolorów farb olejnych / akryli etc. rób
        // pacnieciami jak na pasku przy niewielkiej ilości koloru”).
        let sure = OilStrip(touch: rgb, index: 0, seed: 5, dark: false)
        XCTAssertEqual(sure.pulls.count, 1)
        XCTAssertTrue(sure.pulls[0].touch)
        XCTAssertEqual(sure.wide, 58 * Paint.scale)
        XCTAssertEqual(sure.high, 58 * Paint.scale)
        XCTAssertEqual(covered(sure.frame(age: 0)), 0)
        XCTAssertGreaterThan(covered(sure.frame(age: 99)), covered(sure.frame(age: 0.1)))
        let middle = sure.frame(age: 99).colour(sure.wide / 2, sure.high / 2)
        XCTAssertGreaterThan(middle.blue, middle.red + 40)
        // A little bigger than the dot it was (13:51: „mogą być trochę
        // większe niż obecne kropki”): that was 20 points across.
        func solid(_ frame: PaintFrame) -> Double {
            var count = 0.0
            for k in 0..<(frame.wide * frame.high) where frame.bytes[4 * k + 3] > 200 { count += 1 }
            return count / Double(Paint.scale * Paint.scale)
        }
        XCTAssertGreaterThan(solid(sure.frame(age: 99)), 360)
        XCTAssertLessThan(solid(sure.frame(age: 99)), 600)
        // Round it the paper soaks a little oil up, slowly (13:51: „Wokół
        // nich tło może trochę nasiąkać jak przy farbach olejnych”): a
        // faint stain that was not there when the touch was just down.
        func faint(_ frame: PaintFrame) -> Int {
            var count = 0
            for k in 0..<(frame.wide * frame.high) where frame.bytes[4 * k + 3] > 12 && frame.bytes[4 * k + 3] < 80 { count += 1 }
            return count
        }
        let down = sure.frame(age: sure.last), soaked = sure.frame(age: sure.length)
        // (Smaller than it was at first: 13:46 the next day, „rozlewa się za bardzo”.)
        XCTAssertGreaterThan(faint(soaked), faint(down) + 150)
        XCTAssertEqual(solid(soaked), solid(down), accuracy: 15)
        XCTAssertEqual(sure.frame(age: 999).bytes, soaked.bytes)
        XCTAssertEqual(sure.length, sure.last + OilStrip.soak, accuracy: 0.001)
        let wet = WaterDab(rgb: rgb, index: 0, seed: 5)
        XCTAssertEqual(covered(wet.frame(age: 0)), 0)
        // As wide as the swatch's place, 26 points across, or a little over.
        XCTAssertGreaterThan(solid(wet.frame(age: 99)), 300)
        XCTAssertEqual(wet.frame(age: 99).bytes, wet.frame(age: wet.length).bytes)
    }

    /// Mateusz 2026-11-11 22:54: „akcenty na linii kolorów większe (teraz
    /// są zbyt drobne)”.
    func testAnAccentIsBigEnoughToBeSeen() {
        // The Little Street: bricks, greys, and a hundredth of the picture in the shutter's red.
        let street = shares([("#7d543e", 0.284), ("#b3a590", 0.194), ("#cfc3ad", 0.18), ("#544133", 0.144), ("#c4a87f", 0.074),
                             ("#9c3e26", 0.013)])
        // In oil a touch of the brush on top, well over a point of the finger long and nearly as high as the bar.
        let touches = OilStrip.pulls(street, width: 350, seed: 5).filter(\.on)
        XCTAssertEqual(touches.map(\.rgb), [street[4].rgb, street[5].rgb])
        for touch in touches {
            XCTAssertGreaterThanOrEqual(touch.e - touch.a, 30)
            XCTAssertLessThanOrEqual(touch.e - touch.a, 42)
            XCTAssertGreaterThan(touch.wide, 0.6 * Paint.bar / 2)
        }
        // In watercolour a round of clean paper with its paint in it, most of the bar's height across.
        let water = WaterStrip(shares: street, width: 350, seed: 5)
        XCTAssertEqual(water.touches.map(\.rgb), [street[4].rgb, street[5].rgb])
        for touch in water.touches { XCTAssertGreaterThanOrEqual(2 * touch.round, 16) }
        // In pastel a patch of strokes pressed hard, low on the bar and out under its foot (Mateusz 2026-11-12
        // 11:02: „akcent - mocniej docisnąć. może być trochę niżej i wystawać pod linię ogólnego gradientu”).
        let pastel = DryPlan(shares: street, width: 350, seed: 5)
        XCTAssertFalse(pastel.strokes.filter { $0.colour < 4 }.contains(where: \.press))
        let hatching = pastel.strokes.filter { $0.colour < 4 && abs($0.to.y - $0.from.y) > Paint.bar }
        XCTAssertTrue(hatching.allSatisfy { ($0.to.x - $0.from.x) * ($0.to.y - $0.from.y) < 0 })
        for i in [4, 5] {
            let patch = pastel.strokes.filter { $0.colour == i }
            XCTAssertGreaterThanOrEqual(patch.count, 8)
            XCTAssertTrue(patch.allSatisfy(\.press))
            XCTAssertTrue(patch.allSatisfy { $0.alpha > 0.5 })
            // The other way than the hatching under it (11:21: „po skosie w drugą stronę (tak jak poprzednio)”).
            XCTAssertTrue(patch.allSatisfy { ($0.to.x - $0.from.x) * ($0.to.y - $0.from.y) > 0 })
            let ends = patch.flatMap { [$0.from, $0.to] }
            XCTAssertGreaterThanOrEqual((ends.map(\.x).max() ?? 0) - (ends.map(\.x).min() ?? 0), 16)
            XCTAssertGreaterThan(ends.map(\.y).max() ?? 0, Paint.bar + 4)
            XCTAssertLessThan(ends.map(\.y).max() ?? 0, Paint.bar + 9)
            XCTAssertGreaterThan(ends.map(\.y).min() ?? 0, 0.2 * Paint.bar)
        }
        // Colours side by side each have a place as wide as a finger's tip at least; the others make room by their shares.
        let spans = Paint.spans(street, width: 350)
        XCTAssertEqual(spans[5].1 - spans[5].0, Paint.least, accuracy: 0.001)
        XCTAssertEqual(spans[0].0, 0)
        XCTAssertEqual(spans[5].1, 350, accuracy: 0.001)
        for (before, after) in zip(spans, spans.dropFirst()) { XCTAssertEqual(before.1, after.0, accuracy: 0.001) }
        XCTAssertEqual((spans[0].1 - spans[0].0) / (spans[1].1 - spans[1].0), 0.284 / 0.194, accuracy: 0.001)
        XCTAssertEqual(WaterStrip.spans(street, width: 350).map(\.1), spans.map(\.1))
        // Colours that all have room keep their shares; more colours than there is room for share the bar.
        let even = Paint.spans(jatte, width: 350)
        XCTAssertEqual(even[6].1 - even[6].0, 350 * 0.06, accuracy: 0.001)
        let many = Paint.spans(shares((0..<8).map { _ in ("#6A7F9A", 0.125) }), width: 80)
        XCTAssertEqual(many.map { $0.1 - $0.0 }, Array(repeating: 10, count: 8))
        XCTAssertTrue(Paint.spans([], width: 350).isEmpty)
    }

    func testPastelIsHatchedColourByColour() {
        let plan = DryPlan(shares: jatte, width: 350, seed: 5)
        for i in jatte.indices { XCTAssertGreaterThanOrEqual(plan.strokes.filter { $0.colour == i }.count, 4, "colour \(i)") }
        for stroke in plan.strokes {
            XCTAssertLessThanOrEqual(plan.made(stroke, age: 0), 0)
            XCTAssertGreaterThanOrEqual(plan.made(stroke, age: plan.length), 1)
            XCTAssertTrue((0.25...1).contains(stroke.alpha))
        }
        // The first colour's strokes are all begun before the last colour's first.
        let firstDone = plan.strokes.filter { $0.colour == 0 }.map { Double($0.turn) * DryPlan.apart + $0.part * DryPlan.stroke }.max() ?? 0
        XCTAssertLessThan(firstDone, Double(jatte.count - 1) * DryPlan.apart)
        // The small colours are hatched over the others, when those are down.
        let over = plan.strokes.filter(\.press), under = plan.strokes.filter { !$0.press }
        XCTAssertEqual(Set(over.map(\.colour)), [4, 5, 6])
        XCTAssertGreaterThan(over.map(\.turn).min() ?? 0, under.map(\.turn).max() ?? 9)
        XCTAssertEqual((plan.strokes.map(\.turn).max() ?? 0) + 1, jatte.count)
        // The others fill the bar from end to end.
        XCTAssertLessThan(under.map { min($0.from.x, $0.to.x) }.min() ?? 9, 2)
        XCTAssertGreaterThan(under.map { max($0.from.x, $0.to.x) }.max() ?? 0, 348)
        // A paint's scribble is a close hatching across its swatch, never
        // a line or two; a likely paint's is the same (Mateusz 2026-11-11
        // 18:39: „zawsze duże (nawet gdy niepewne)”), so there is one kind.
        for index in 0..<6 {
            let scribble = DryPlan.scribble(index: index, seed: 5)
            XCTAssertEqual(scribble.count, 8)
            let across = (scribble.map(\.x).max() ?? 0) - (scribble.map(\.x).min() ?? 0)
            XCTAssertGreaterThan(across, 17)
            XCTAssertLessThan(across, 27)
        }
        let tooth = DryPlan.tooth(wide: 40, high: 40, seed: 5)
        XCTAssertEqual(tooth.count, 1600)
        XCTAssertGreaterThanOrEqual(tooth.min() ?? 0, 96)
        XCTAssertGreaterThan(tooth.max() ?? 0, 240)
    }

    /// Mateusz 2026-11-12 10:47: „fotografia - gradientowy pasek z lekkim
    /// ziarnem”.
    func testAPhotographIsItsTonesInOneGradientUnderGrain() {
        let tones = shares([("#C9C2B4", 0.3), ("#2A2826", 0.25), ("#8A847A", 0.3), ("#565049", 0.15)])
        let strip = PhotoStrip(shares: tones, width: 350, seed: 7)
        // From the darkest to the lightest, each about its share's middle.
        XCTAssertEqual(strip.stops.count, 4)
        XCTAssertEqual(strip.stops.map(\.at), strip.stops.map(\.at).sorted())
        let lights = strip.stops.map { PrintPaint.lightness($0.rgb) }
        XCTAssertEqual(lights, lights.sorted())
        XCTAssertEqual(strip.stops[0].at, 350 * 0.125, accuracy: 3)
        // No seams: the tone grows lighter all the way along.
        var last = -1.0
        for x in stride(from: 0.0, through: 350, by: 2) {
            let light = PrintPaint.lightness(strip.tone(at: x))
            XCTAssertGreaterThanOrEqual(light, last - 0.0001, "\(x)")
            last = light
        }
        // There at once, and still.
        XCTAssertEqual(PaintStyle.photo.barTime(tones, width: 350), PrintPaint.appear)
        let whole = strip.frame(age: strip.length), later = strip.frame(age: strip.length + 3)
        XCTAssertEqual(whole.bytes, later.bytes)
        let S = Double(PrintPaint.scale)
        func at(_ x: Double, _ y: Double) -> Int { 4 * (Int((y + Paint.pad) * S) * whole.wide + Int((x + Paint.pad) * S)) }
        // Whole inside, nothing outside, round at the corners.
        XCTAssertEqual(whole.bytes[at(175, 13) + 3], 255)
        XCTAssertEqual(whole.bytes[at(175, -3) + 3], 0)
        XCTAssertEqual(whole.bytes[at(0.2, 0.2) + 3], 0)
        // Grain: neighbours of one tone differ a little, never much.
        var least = 255, most = 0
        for k in 0..<30 {
            let green = Int(whole.bytes[at(330 + Double(k) / 3, 6 + Double(k) / 2) + 1])
            least = min(least, green)
            most = max(most, green)
        }
        XCTAssertGreaterThan(most - least, 6)
        XCTAssertLessThan(most - least, 60)
        // Its paints' swatches: small squares of the same grain.
        let chip = PhotoChip(rgb: [140, 132, 122], index: 0, seed: 7)
        let made = chip.frame(age: chip.length)
        XCTAssertEqual(made.bytes[4 * (made.high / 2 * made.wide + made.wide / 2) + 3], 255)
        XCTAssertEqual(made.bytes[3], 0)
    }

    /// Mateusz 2026-11-12 10:47: „rzeźba - bez paska”.
    func testASculptureIsToldByItsKindOrByWhatItIsMadeOf() {
        for kind in ["Sculpture", "Sculpture-Bronze", "Rzeźba", "Statuettes", "Busts", "Reliefs", "beeldhouwwerk", "Skulptur", "Netsuke",
                     "płaskorzeźba"] {
            XCTAssertTrue(PaintStyle.sculpted(medium: "", classification: kind), kind)
        }
        // Painted or not: a sculpture's colours are not a picture's.
        XCTAssertTrue(PaintStyle.sculpted(medium: "Polychromed wood", classification: "Sculpture"))
        for medium in ["Bronze", "brąz", "odlew z brązu", "Marble", "marmur kararyjski", "Terracotta", "Painted plaster", "gips patynowany",
                       "Alabaster", "Limestone", "Ivory"] {
            XCTAssertTrue(PaintStyle.sculpted(medium: medium), medium)
        }
        // What is painted, drawn or printed is none, whatever it lies on.
        for (medium, kind) in [("Oil on canvas", "Paintings"), ("Watercolor on ivory", ""), ("Oil on marble", ""), ("", ""), ("", "Painting"),
                               ("Woodcut", "Relief print"), ("tusz, papier brązowy", ""), ("papier brązowy", ""), ("Gelatin silver print", ""),
                               ("Pen and brown ink", "Drawings"), ("Porcelain", "Ceramics"),
                               // A museum's department of both.
                               ("Oil on canvas", "Paintings and Sculpture"), ("Oil on panel", "Paintings and Sculpture")] {
            XCTAssertFalse(PaintStyle.sculpted(medium: medium, classification: kind), "\(medium) \(kind)")
        }
    }

    func testThePaintsBeginWhileTheBarIsPaintedOneAfterAnother() {
        let three = Array(jatte.prefix(3))
        for style in PaintStyle.allCases {
            // With no bar the first is there at once.
            XCTAssertEqual(style.barTime([], width: 350), 0)
            XCTAssertEqual(style.swatchDelay(bar: 0, index: 0), 0)
            XCTAssertGreaterThan(style.swatchDelay(bar: 0, index: 1), 0.2)
            let bar = style.barTime(jatte, width: 350), first = style.swatchDelay(bar: bar, index: 0)
            XCTAssertGreaterThan(style.swatchDelay(bar: bar, index: 1), first + 0.2)
            XCTAssertLessThan(style.swatchDelay(bar: bar, index: 1), first + 0.3)
            // A photograph is not made colour by colour: it is there.
            if style == .photo {
                XCTAssertEqual(bar, PrintPaint.appear)
                continue
            }
            XCTAssertGreaterThan(bar, style.barTime(three, width: 350))
            // They do not wait for the bar's last stroke (Mateusz 2026-11-11
            // 18:39: „muszą się pojawiać trochę wcześniej”): the first begins
            // about half way through the bar, when its first colours are down.
            XCTAssertLessThan(first, 0.7 * bar, "\(style)")
            XCTAssertGreaterThan(first, 0.3 * bar, "\(style)")
        }
        // The bar's time is the time its painter takes over its paint.
        XCTAssertEqual(PaintStyle.oil.barTime(jatte, width: 350), OilStrip(shares: jatte, width: 350, seed: 5, dark: false).last, accuracy: 0.001)
        XCTAssertEqual(PaintStyle.oil.barTime(jatte, width: 350), OilStrip(shares: jatte, width: 350, seed: 41, dark: true).last, accuracy: 0.001)
        XCTAssertEqual(PaintStyle.water.barTime(jatte, width: 350), WaterStrip(shares: jatte, width: 350, seed: 5).last, accuracy: 0.001)
        XCTAssertEqual(PaintStyle.dry.barTime(jatte, width: 350), DryPlan(shares: jatte, width: 350, seed: 5).last, accuracy: 0.001)
        XCTAssertEqual(PaintStyle.pastel.barTime(jatte, width: 350), PastelStrip(shares: jatte, width: 350, seed: 5).length, accuracy: 0.001)
        XCTAssertEqual(PaintStyle.pen.barTime(jatte, width: 350), LineStrip(shares: jatte, width: 350, seed: 5, tool: .pen).last, accuracy: 0.001)
        XCTAssertEqual(PaintStyle.litho.barTime(jatte, width: 350), InkStrip(shares: jatte, width: 350, seed: 5, press: .stone).last, accuracy: 0.001)
    }
    /// Mateusz 2026-11-13 10:34: „dlaczego paski koloru różnią się od
    /// siebie składowymi?” Teraz paints its narrow bar twice as wide
    /// (`slim`); the same colours are accents there and on the card.
    func testABarShowsTheSameAccentsWhateverItsWidth() {
        // Delacroix's study for the Massacre at Chios: four browns and greys, two ochres, a red, a blue, a white.
        let chios = shares([("#c0b08f", 0.228), ("#8b6b5a", 0.202), ("#a29074", 0.2), ("#5a5252", 0.194), ("#c4a155", 0.087),
                            ("#b54f43", 0.028), ("#2a6083", 0.03), ("#f7f1cd", 0.05)])
        let card = Paint.accents(chios)
        XCTAssertEqual(card, [false, false, false, false, true, true, true, true])
        for width in [330.0, 400, 716, 800] {
            XCTAssertEqual(OilStrip.pulls(chios, width: width, seed: 5).filter(\.on).map(\.rgb),
                           OilStrip.pulls(chios, width: 350, seed: 5).filter(\.on).map(\.rgb), "\(width)")
            XCTAssertEqual(WaterStrip(shares: chios, width: width, seed: 5).touches.map(\.rgb).sorted { $0.lexicographicallyPrecedes($1) },
                           chios.indices.filter { card[$0] }.map { chios[$0].rgb }.sorted { $0.lexicographicallyPrecedes($1) }, "\(width)")
        }
    }

    /// Mateusz 2026-11-13 10:37, of Axentowicz's poster for „Sztuka”, a
    /// colour lithograph drawn in grey crayon: „podobny problem tu. Brak
    /// czerwieni.”
    func testAWorkTheServerFindsColourfulIsNotOfOneColour() {
        let poster = shares([("#985047", 0.266), ("#d1af90", 0.187), ("#988071", 0.165), ("#b2987c", 0.148)])
            + [PaintShare(rgb: [29, 58, 84], weight: 0.013, accent: true)]
        // Its colours alone lie on a line from a greyish paper to a red ink, as red chalk's would.
        XCTAssertTrue(PrintPaint.mostlyOne(poster))
        XCTAssertTrue(PaintStyle.mono([], poster))
        XCTAssertTrue(PaintStyle.mono(["monochrome"], poster))
        // The server saw red, ochre and blue in it: its inks, printed.
        XCTAssertFalse(PaintStyle.mono(["red", "colorful"], poster))
        XCTAssertEqual(PaintStyle.of(medium: "litografia barwna, papier", mono: PaintStyle.mono(["colorful"], poster)), .litho)
        // Its medium says it is in colours: its inks, however one colour's its colours came out.
        XCTAssertEqual(PaintStyle.of(medium: "litografia barwna, papier", mono: PaintStyle.mono([], poster)), .litho)
        XCTAssertEqual(PaintStyle.of(medium: "litografia, papier", mono: PaintStyle.mono([], poster)), .grain)
    }

    /// Mateusz 2026-11-15 21:36, of Géricault's „Turecki jeździec w walce”
    /// (brush and brown wash heightened with white gouache over black chalk,
    /// on brown paper), shown as grey washes on a cream paper under a pen's
    /// hatching: „Zwłaszcza brakuje bieli.” A wash drawing on tinted paper
    /// or heightened with white is its own paper, its lines, its washes and
    /// the white over them.
    func testAWashDrawingHeightenedWithWhiteIsItsPaperWashesAndWhite() {
        for text in ["Brush and brown wash, heightened with white gouache over black chalk, with blue wash on brown laid paper",
                     "Black and white chalk, brush and gray ink on brown paper", "Brush and gray wash, white heightening, graphite on paper"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .washLitChalk, text)
            XCTAssertEqual(PaintStyle.of(medium: text, classification: "Drawing", mono: true), .washLitChalk, text)
        }
        for text in ["Pen and brown ink, brush and brown wash, heightened with white gouache on blue paper",
                     "pen and brown ink with gray-brown wash heightened with white on gray-blue paper"] {
            XCTAssertEqual(PaintStyle.of(medium: text), .washLit, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "Brush and brown wash over black chalk on light brown laid paper"), .washTonedChalk)
        XCTAssertEqual(PaintStyle.of(medium: "Pen and black ink and gray wash on thin, smooth, brown wove paper"), .washToned)
        // On a white or cream paper, not heightened: the washes as they were.
        XCTAssertEqual(PaintStyle.of(medium: "Pen and brown ink, brush and brown wash on cream laid paper"), .wash)
        XCTAssertEqual(PaintStyle.washLitChalk.drawn, .pencil)
        XCTAssertEqual(PaintStyle.washLit.drawn, .pen)
        XCTAssertTrue(PaintStyle.washLit.lit && !PaintStyle.washToned.lit)

        // Géricault's colours as the server finds them now: a white among them.
        let gericault = [PaintShare(rgb: [81, 73, 58], weight: 0.29), PaintShare(rgb: [100, 91, 73], weight: 0.2),
                         PaintShare(rgb: [129, 119, 99], weight: 0.16), PaintShare(rgb: [153, 144, 125], weight: 0.14),
                         PaintShare(rgb: [123, 101, 71], weight: 0.24, accent: true), PaintShare(rgb: [231, 232, 224], weight: 0.04, accent: true)]
        let parts = LitWashStrip.parts(gericault, lit: true)
        XCTAssertEqual(parts.paper.rgb, [153, 144, 125], "the brown paper, the lightest that is no white")
        XCTAssertEqual(parts.whites.map(\.rgb), [[231, 232, 224]])
        XCTAssertEqual(parts.washes.count, 4)
        XCTAssertFalse(parts.washes.contains { $0.own }, "a warmer brown is the ink's still")
        // None in the data, but heightened: white is added; not heightened, none.
        let plain = Array(gericault.dropLast())
        XCTAssertEqual(LitWashStrip.parts(plain, lit: true).whites.count, 1)
        XCTAssertEqual(LitWashStrip.parts(plain, lit: false).whites.count, 0)
        // A blue wash in it lies in its own place.
        let blue = gericault + [PaintShare(rgb: [127, 138, 150], weight: 0.06, accent: true)]
        XCTAssertEqual(LitWashStrip.parts(blue, lit: true).washes.filter(\.own).map(\.share.rgb), [[127, 138, 150]])

        let strip = LitWashStrip(shares: gericault, width: 350, seed: 5, lit: true, tool: .pencil)
        XCTAssertEqual(PaintStyle.washLitChalk.barTime(gericault, width: 350), strip.last, accuracy: 0.001)
        let done = strip.frame(age: strip.length)
        var lightest = 0.0, darkest = 1.0
        for x in stride(from: 2.0, to: 348, by: 1) {
            for y in stride(from: 3.0, to: 23, by: 1) {
                let (i, j) = dot(x, y), c = done.colour(i, j), light = PrintPaint.lightness([c.red, c.green, c.blue])
                lightest = max(lightest, light)
                darkest = min(darkest, light)
            }
        }
        XCTAssertGreaterThan(lightest, 0.88, "the white gouache is there")
        XCTAssertLessThan(darkest, PrintPaint.lightness([81, 73, 58]) + 0.03, "the washes reach the darkest")
        // The paper is the work's brown, not a cream: at the bar's end, outside the washes.
        let (i, j) = dot(200, -2), edge = done.colour(i, j)
        XCTAssertLessThan(PrintPaint.lightness([edge.red, edge.green, edge.blue]), 0.8)
        // The white comes last.
        XCTAssertGreaterThanOrEqual(strip.last, LineStrip.time(1))
    }

    /// Mateusz 2026-11-15 21:50, of a chiaroscuro woodcut after Veronese
    /// („drzeworyt, czterema płytami (chiaroscuro)”), shown as a black
    /// woodcut's block: blocks of one colour's tones, the paper's white,
    /// the key block's lines.
    func testAChiaroscuroWoodcutIsItsToneBlocksAndThePapersWhite() {
        for text in ["drzeworyt, czterema płytami (chiaroscuro)", "Chiaroscuro woodcut printed from three blocks", "clair-obscur woodcut",
                     "Woodcut printed from four blocks in shades of brown"] {
            XCTAssertEqual(PaintStyle.of(medium: text, mono: true), .chiaroscuro, text)
        }
        XCTAssertEqual(PaintStyle.of(medium: "Woodcut", mono: true), .woodcut)
        XCTAssertEqual(PaintStyle.of(medium: "Color woodcut printed from four blocks"), .woodblock)
        XCTAssertEqual(PaintStyle.of(medium: "chiaroscuro woodcut"), .chiaroscuro)
        // Jackson after Veronese (Europeana): its medium only "Woodcut process", its description says the blocks.
        let jackson = "Woodcut process, Woodcut print, Engraving process, woodcut (process)"
        let told = "Lectura gravorului este selectivă, mult simplificată și redusă la monocromie. Cu patru plăci a imprimat tonurile de umbra naturală."
        XCTAssertEqual(PaintStyle.of(medium: jackson, classification: "Drawing", mono: true, about: told), .chiaroscuro)
        XCTAssertEqual(PaintStyle.of(medium: jackson, classification: "Drawing", mono: true), .woodcut)
        XCTAssertEqual(PaintStyle.of(medium: "Woodcut", mono: true, about: "A chiaroscuro woodcut after Parmigianino."), .chiaroscuro)
        // Light and shade the description speaks of, or blocks of a print in colours, are not it.
        XCTAssertEqual(PaintStyle.of(medium: "Woodcut", mono: true, about: "Dürer's strong chiaroscuro models the figures."), .woodcut)
        XCTAssertEqual(PaintStyle.of(medium: "Color woodcut", about: "Printed from four blocks."), .woodblock)
        XCTAssertEqual(PaintStyle.of(medium: "Etching", mono: true, about: "Printed from two plates."), .burin)

        let veronese = shares([("#967746", 0.236), ("#795e37", 0.233), ("#b29360", 0.175), ("#574126", 0.15)])
        let tones = ChiaroscuroStrip.tones(veronese)
        XCTAssertEqual(tones.paper.rgb, InkStrip.paper, "no paper among its colours: the paper's white is added")
        XCTAssertEqual(tones.blocks.map(\.rgb), [[178, 147, 96], [150, 119, 70], [121, 94, 55], [87, 65, 38]])
        let strip = ChiaroscuroStrip(shares: veronese, width: 350, seed: 5)
        XCTAssertEqual(PaintStyle.chiaroscuro.barTime(veronese, width: 350), strip.last, accuracy: 0.001)
        let done = strip.frame(age: strip.length)
        func light(_ x: Double) -> Double {
            let (i, j) = dot(x, 13), c = done.colour(i, j)
            return PrintPaint.lightness([c.red, c.green, c.blue])
        }
        XCTAssertGreaterThan(light(8), 0.9, "the paper's white at the light end")
        XCTAssertLessThan(light(200), light(60), "darker along the bar")
    }

    /// A painting's bar (server `tonal.bar`, Mateusz 2026-11-21): its
    /// masses are bands however narrow, its accents lie where the server
    /// puts them, a dab as large as there is of the colour, two beside
    /// each other sharing at most a fifth of their dabs.
    func testAPaintingsAccentsLieInTheirPlacesAsLargeAsThereIsOfThem() {
        var tulp = shares([("#120d0a", 0.42), ("#2b2018", 0.3), ("#6b5440", 0.16), ("#8f5439", 0.015), ("#cbb38b", 0.042),
                           ("#f0ebe3", 0.06)])
        for (k, (at, amount)) in [(0.74, 0.003), (0.75, 0.05), (0.9, 0.1)].enumerated() {
            tulp[3 + k].accent = true
            tulp[3 + k].at = at
            tulp[3 + k].amount = amount
        }
        XCTAssertEqual(Paint.accents(tulp), [false, false, false, true, true, true])
        let width = 354.0, room = width - 6
        let dabs = OilStrip.pulls(tulp, width: width, seed: 5).filter(\.on).sorted { $0.a < $1.a }
        XCTAssertEqual(dabs.count, 3)
        let longs = dabs.map { $0.e - $0.a }
        XCTAssertEqual(longs[0], Paint.dab(amount: 0.003).long, accuracy: 0.5)
        XCTAssertLessThan(longs[0], longs[1])
        XCTAssertEqual(longs[2], 42, accuracy: 0.5)
        XCTAssertLessThan(dabs[0].wide, dabs[2].wide)
        XCTAssertEqual((dabs[2].a + dabs[2].e) / 2, 0.9 * room, accuracy: 25)
        for k in 0..<2 {
            let centre = (dabs[k].a + dabs[k].e) / 2, next = (dabs[k + 1].a + dabs[k + 1].e) / 2
            XCTAssertGreaterThanOrEqual(next - centre, 0.8 * (longs[k] + longs[k + 1]) / 2 - 0.5)
        }
        XCTAssertEqual(Paint.apart([100, 100], longs: [40, 40], room: 348), [84, 116])
    }
}
