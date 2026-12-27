import CoreGraphics
import Foundation

// Mirrors the server models (server/src/frame_server/library/models.py,
// player.py, schedule.py, status.py). JSON keys are snake_case on the wire.

struct ColorSwatch: Codable, Hashable, Sendable {
    let hex: String
    let weight: Double
    /// An accent, not one of the picture's large colours.
    var accent: Bool?
    /// A painting's accent (server `library/tonal.py`): its place along the
    /// bar (0 to 1, on the mass it stands on in the picture) and how much
    /// of the picture it is, for the size of its dab.
    var at: Double?
    var amount: Double?
}

/// A picture's drawn contour (server `library/contour.py`): its lines'
/// colour, their free length (in the picture's short sides) and width (%
/// of the short side).
struct Contour: Codable, Hashable, Sendable {
    let hex: String
    let length: Double
    let width: Double
}

enum ItemKind: String, Codable, Hashable, Sendable, CaseIterable {
    case artwork, own, photo
}

struct PhotoInfo: Codable, Hashable, Sendable {
    var takenAt: String?
    var latitude: Double?
    var longitude: Double?
    var contributor: String?
    var caption: String?
    /// A few Polish words for what it shows, written by the language model:
    /// the title while the photo has no caption.
    var title: String? = nil
    /// The town its coordinates name ("Kraków", "Rzym, Włochy"), looked up
    /// by the server; "" when nothing was found.
    var place: String? = nil
}

struct Item: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var kind: ItemKind
    var source: String
    var sourceId: String
    var title: String
    var artist: String
    var artistBio: String
    var dateText: String
    var year: Int?
    var medium: String
    var classification: String
    var styles: [String]
    var subjects: [String]
    var culture: String
    var museum: String
    var credit: String
    var license: String
    var url: String
    var description: String
    var imageUrl: String
    var thumbUrl: String
    var width: Int?
    var height: Int?
    var colors: [ColorSwatch]
    /// Its drawn contour, if it has one (Matisse's black lines): the colour
    /// bar draws it round its paint (Mateusz 2026-11-13).
    var contour: Contour? = nil
    var colorTags: [String]
    var suitability: Double?
    var favorite: Bool
    var excluded: Bool
    var addedAt: String
    var lastShownAt: String?
    var showCount: Int
    var photo: PhotoInfo?
    /// A photo sent once from the camera roll ("Zdjęcie na ramkę"): shown
    /// with its own look, and never in a list or a rotation.
    var look: Look? = nil
    /// A sharper copy of the picture from another source, shown in place
    /// of the museum's own (the server found it when the card was opened).
    var sharper: SharperCopy? = nil
    /// Sent to "Restauracja PRO" and waiting for its drawing (only the
    /// card's own fetch says it; Mateusz 2026-11-26).
    var restoringPro: Bool? = nil
    /// The work cut out of the museum's photograph (a frame, an easel, a
    /// board around it; Mateusz 2026-11-14): nil when it never was.
    var cut: Cut? = nil
    /// The work shown with the colours time took given back by calculation
    /// (its aged varnish taken off, its sheet de-yellowed; Mateusz
    /// 2026-11-15): nil when it is shown as it came.
    var cleaned: Cleaned? = nil
    /// A photo's paintings ("Namaluj", Mateusz 2026-12-15), oldest first:
    /// the card's "Wersje". The one shown is `sharper` (`painted`). Nil
    /// from a server before 1.145.608.
    var paintings: [Painting]? = nil
    /// The photo as it came, kept before it was first painted (`owned:…`,
    /// also the id its thumbnail is asked by): "Zdjęcie" in "Wersje".
    var paintedPhoto: String? = nil
    /// Changes when the work's picture became another photograph with no
    /// copy in its place (its original kept from a mirror while the museum
    /// was down, the thumbnail made again from it; Mateusz 2026-11-17):
    /// "" or nil while it is the one first had.
    var pictureStamp: String? = nil
    /// A work of the owner's own ("Dodaj własne dzieło"): where it hangs,
    /// where it came from, its size as he measured it. Nil for the others.
    var own: OwnWork? = nil
    /// The museum the work is in ("Muzeum Narodowe w Warszawie"), not where
    /// its picture is from: "" when the server does not know it (yet), nil
    /// from a server before 1.81.
    var heldBy: String? = nil
    /// Szukaj's key of that museum (a Wikidata item, "Q160112"): what a hold
    /// on its name searches; nil from a server before 1.124.
    var heldAt: String? = nil
    /// The picture is a later copy of the work ("Chromolitografia") and
    /// `heldBy` is where the original is; nil or "": the work itself.
    var reproduction: String? = nil
    /// A fragment of another work (the museum's photograph of one part of
    /// a scroll, a Commons tile): that work's id, which part (from 1) of
    /// how many; nil or "" for a work, and from a server before 1.132.
    var partOf: String? = nil
    var part: Int? = nil
    var parts: Int? = nil

    /// One part of another work (`partOf`).
    var isFragment: Bool { !(partOf ?? "").isEmpty }
    /// The work whose fragments go with the picture shown: a Commons copy
    /// standing in for the work (its tile set), else the work itself.
    var fragmentsID: String {
        if let sharper, sharper.itemId.hasPrefix("wmc:") { return sharper.itemId }
        return id
    }

    /// The museum named on the card ("Kolekcja", "Teraz"): "" for a work
    /// whose museum is not known; a server before 1.81 names the source.
    var museumShown: String {
        guard kind == .artwork else { return museum }
        return heldBy ?? museum
    }

    /// The display-size original: the sharper copy's under its own address
    /// (the one before stays in the caches under the plain one).
    var originalRef: ImageRef {
        // With the photograph's stamp: a printed page's scan kept from
        // before is made again without its screen as the card opens, and
        // the card learns the new stamp (`ItemDetailView.sharpen`; Mateusz
        // 2026-11-26: „na żądanie – czyli po wejściu w kartę dzieła”). An
        // original that came as another photograph is asked for once more.
        let version = pictureVersion
        return version.isEmpty ? .image(id) : .original(id, version: version)
    }

    /// Which picture the work shows: the sharper copy's id ("" its own)
    /// with its photograph's stamp after "@" (`pictureStamp`), and the
    /// cut's stamp after "|" when it is cut. A change drops the pictures
    /// kept from before (`AppModel.pictureSeen`).
    var pictureVersion: String {
        let picture = ItemSummary.photograph(sharper?.itemId ?? "", stamp: pictureStamp)
        return Cleaned.version(Cut.version(picture: picture, cut: cutVersion), cleaned: cleanedVersion)
    }

    /// How the picture shown now is cleaned: nil without, or when it was
    /// read on another picture (`Item.cleaned_shown` on the server): another
    /// copy is another photograph and is shown as it comes, the restorer's
    /// drawing of the same one is cleaned the same (Mateusz 2026-11-15 18:54).
    var cleanedShown: Cleaned? {
        let key = sharper?.itemId ?? ""
        guard let cleaned, cleaned.picture == key || cleaned.drawn == key else { return nil }
        return cleaned
    }

    /// `Item.cleaned_version` on the server: changes with every change of it.
    var cleanedVersion: String {
        guard let cleaned = cleanedShown else { return "" }
        return cleaned.at.isEmpty ? cleaned.kind : cleaned.at
    }

    /// The cut of the picture shown now: nil without one, when the owner
    /// keeps the photograph whole, or when it was set on another picture.
    var cutShown: [[Double]]? {
        guard let cut, cut.picture == (sharper?.itemId ?? "") else { return nil }
        return cut.shown
    }

    var isCropped: Bool { cutShown != nil }

    /// `Item.cut_framed` on the server: the cut shown, or for the restorer's
    /// drawing of the museum's own photograph the cut set on that photograph
    /// (the drawing laid in its frame; Mateusz 2026-11-18).
    var cutFramed: [[Double]]? {
        if let shown = cutShown { return shown }
        guard let cut, sharper?.isRestored == true, cut.picture.isEmpty else { return nil }
        return cut.shown
    }

    /// The card's "W ramie" for the picture shown now: nil when there is
    /// nothing around the work to show.
    var framed: FramedLook? {
        guard let cut, cutFramed != nil, let kind = cut.framedKind, !kind.isEmpty,
              let aspect = cut.framedAspect, aspect > 0,
              let inner = cut.framedInner, inner.count == 4, inner[2] > inner[0], inner[3] > inner[1]
        else { return nil }
        return FramedLook(
            kind: kind, aspect: aspect,
            inner: CGRect(x: inner[0], y: inner[1], width: inner[2] - inner[0], height: inner[3] - inner[1])
        )
    }

    /// `Item.cut_version` on the server: changes with every change of the cut.
    var cutVersion: String {
        guard let cut, cutShown != nil else { return "" }
        return cut.at.isEmpty ? "cut" : cut.at
    }

    /// Width / height of the work as shown: the cut's, else nil. A work of
    /// his own has the shape of the size he gave (`OwnWork.ratio`).
    var cutAspect: Double? {
        guard let measured = cornersAspect else { return nil }
        return own?.ratio(measured) ?? measured
    }

    /// Width / height the cut's corners give, before his size is minded.
    var cornersAspect: Double? {
        guard let cut, let shown = cutShown else { return nil }
        return Cut.aspect(of: shown, photo: cut.aspect)
    }

    /// The title: for a photo its caption, else the model's words, else
    /// the day it was taken (as the server names it, `photo_text.py`).
    var displayTitle: String {
        guard kind == .photo else { return title }
        let named = [title, photo?.caption ?? "", photo?.title ?? ""].first { !$0.isEmpty }
        return named ?? PhotoText.day(of: self) ?? ""
    }

    /// A photo's line under its title: "29 października 2026 · Kraków",
    /// without what the title says already; "" for a work.
    var photoLine: String {
        guard kind == .photo else { return "" }
        let day = PhotoText.day(of: self).flatMap { $0 == displayTitle ? nil : $0 }
        return [day, photo?.place].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var summary: ItemSummary {
        // A work cut out of its photograph: the tile has the cut's shape.
        let shape = cutAspect.map { (width ?? 1000, Int((Double(width ?? 1000) / $0).rounded())) }
        return ItemSummary(
            id: id, kind: kind, source: source, title: displayTitle, artist: artist, dateText: dateText,
            year: year, colors: colors, width: shape?.0 ?? width, height: shape?.1 ?? height, favorite: favorite,
            suitability: suitability, heldBy: heldBy, heldAt: heldAt, picture: sharper?.itemId ?? "",
            pictureStamp: pictureStamp, subtitle: photoLine, restored: sharper?.isPro == true ? true : nil,
            restoredPro: sharper?.isPro == true ? true : nil,
            cropped: isCropped ? true : nil, cut: cutVersion,
            cleaned: cleanedShown?.kind, cleanedAt: cleanedShown == nil ? nil : cleanedVersion,
            painted: sharper?.isPainted == true ? true : nil, own: own,
            addedAt: addedAt
        )
    }
}

/// The card's "W ramie" (Mateusz 2026-11-17, variant C: a round button
/// beside "Oryginał / Na ramce"): the work shown in its frame, its
/// passe-partout or, for a print shown without it, its sheet, as the
/// museum photographed it. Only the app's view: the frame and the colours
/// keep the work alone.
struct FramedLook: Equatable, Sendable {
    /// "frame", "mount" or "paper".
    var kind: String
    /// The picture's width / height.
    var aspect: Double
    /// Where the work is in it (fractions of its width and height).
    var inner: CGRect

    /// What the button shows, said by VoiceOver and for a moment beside it.
    var name: String {
        switch kind {
        case "mount": "W passe-partout"
        case "paper": "Z marginesem"
        default: "W ramie"
        }
    }
}

/// `Cleaned` on the server: the work shown without its aged varnish
/// ("varnish") or with its sheet de-yellowed ("paper"), by calculation.
struct Cleaned: Codable, Hashable, Sendable {
    var kind: String
    /// How the app said the work is made: "oil", "paper" or "opaque".
    var made: String? = nil
    var strength: Double? = nil
    /// The picture it was read on: the copy's id, "" the work's own.
    var picture: String = ""
    /// The restorer's drawing of that picture it shows on too; nil without.
    var drawn: String? = nil
    var at: String = ""

    /// The picture's version with the cleaning's stamp after "~" when it
    /// is cleaned: the pictures kept from before are had anew.
    static func version(_ picture: String, cleaned: String) -> String {
        cleaned.isEmpty ? picture : "\(picture)~\(cleaned)"
    }
}

/// What the owner wrote of a work of his own beyond a museum's fields
/// (server `OwnWork`, Mateusz 2026-11-15).
struct OwnWork: Codable, Hashable, Sendable {
    var hangs: String = ""
    var origin: String = ""
    var heightCm: Double? = nil
    var widthCm: Double? = nil
    /// What it is made with and on, as he wrote the two ("olej", "płótno");
    /// `Item.medium` is the line written of them (`OwnTechnique.line`).
    /// Nil from a server that keeps the line alone (to 1.145.268), "" for
    /// a work described before: read off the line then (`OwnTechnique.parts`).
    var technique: String? = nil
    var support: String? = nil
    /// Who added it: a member's or guest's id; "" or nil for the owner.
    var by: String? = nil

    /// "46 × 55 cm" (height first, as museums give it); nil without both.
    var sizeText: String? {
        guard let heightCm, let widthCm else { return nil }
        return "\(Self.number(heightCm)) × \(Self.number(widthCm)) cm"
    }

    static func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0 ... 1)).locale(Locale(identifier: "pl_PL")))
    }

    /// The work's width / height from his size, as the server cuts it out
    /// of his photograph (Mateusz 2026-11-15: "Proporcje własnego dzieła
    /// trzeba wyliczać z podanego wymiaru"); `measured` is the shape the
    /// corners give. Nil without both sizes, or for one more than twice
    /// off it (a slip of the finger, not the work).
    func ratio(_ measured: Double) -> Double? {
        Self.ratio(heightCm: heightCm, widthCm: widthCm, measured: measured)
    }

    static func ratio(heightCm: Double?, widthCm: Double?, measured: Double) -> Double? {
        guard let heightCm, let widthCm, heightCm > 0, widthCm > 0, measured > 0 else { return nil }
        let given = widthCm / heightCm
        return (0.5 ... 2.0).contains(given / measured) ? given : nil
    }
}

extension Item {
    /// Added by the owner from a photograph of his own ("Moja kolekcja").
    var isOwnWork: Bool { kind == .own && source == "upload" }
}

extension ItemSummary {
    var isOwnWork: Bool { kind == .own && source == "upload" }
}

/// How a photo is named where a work shows its title and author.
enum PhotoText {
    /// "29 października 2026": the day the photo was taken.
    static func day(of item: Item) -> String? {
        for text in [item.photo?.takenAt ?? "", item.dateText] {
            let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3,
                  let date = Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            else { continue }
            return date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "pl_PL")))
        }
        return nil
    }
}

/// A work's Polish title and texts, written on the server by the language
/// model ("Polskie tytuły i opisy").
struct PolishText: Codable, Hashable, Sendable {
    var title: String
    var frame: String
    var full: String
    var medium: String
    var date: String
    /// "Holender, 1853–1890".
    var artistNote: String
    /// "translation" of the museum's description, or a "note" written from
    /// the picture and what is known about it.
    var written: String
    /// For a note: what it was written from ("obraz", "dane muzeum"...).
    var sources: [String]

    var isNote: Bool { written == "note" }
}

/// A work's Polish texts for its card.
struct PolishView: Codable, Hashable, Sendable {
    /// "ready"; "waiting" (being written, ask again); "none" (the model
    /// could not); "off" (no key, switched off, or no museum work).
    var status: String
    var text: PolishText?
    /// While "waiting": the Polish title, once written, ahead of the texts.
    var title: String? = nil
}

/// What the model saw in a work or photo, for its card.
/// Another source's copy of a work's picture, sharper than its own.
struct SharperCopy: Codable, Hashable, Sendable {
    var url: String
    /// The copy's id ("wmc:123"): the picture's version.
    var itemId: String
    var source: String
    /// Where the copy comes from ("Wikimedia Commons").
    var museum: String
    var width: Int
    var height: Int
    /// Picked by the owner ("Szukaj lepszej kopii"), not found by the server.
    var chosen: Bool? = nil
    /// Drawn again larger by the image model ("Kreatywny restaurator"):
    /// detail invented, not the museum's photograph.
    var restored: Bool? = nil
    /// Drawn by "Restaurator Pro", Google's model (Mateusz 2026-11-26), not
    /// by the server's own.
    var pro: Bool? = nil
    /// Of a drawing: the long side of the picture it was drawn from.
    var before: Int? = nil
    /// A photo painted after a work ("Namaluj"): that work's id; "" or nil
    /// for every other copy.
    var painted: String? = nil

    var isChosen: Bool { chosen == true }
    var isRestored: Bool { restored == true }
    var isPro: Bool { restored == true && pro == true }
    /// Drawn by our own model (on the phone): no mark, list or switch of its
    /// own (Mateusz 2026-11-27: "przestajemy oznaczać jako restaurator,
    /// zostają ze znaczkiem niskiej jakości"); marked as its picture was.
    var isPlain: Bool { restored == true && pro != true }
    var isPainted: Bool { !(painted ?? "").isEmpty }
}

/// A photo painted by Google's model after a work of the catalogue
/// ("Namaluj", Mateusz 2026-12-15): a version of the photo, as "Korekta
/// barw" is one of a work, switched in the card's "Wersje".
struct Painting: Codable, Hashable, Sendable, Identifiable {
    /// The painting's address (`owned:…`), also the copy's id its
    /// thumbnail is asked by.
    var url: String
    /// The work it is painted after: its id, title and artist.
    var after: String
    var title: String
    var artist: String
    var at: String
    var usd: Double
    var width: Int
    var height: Int
    /// The painter's idea of the picture, in Polish (Mateusz 2026-12-19:
    /// "Brakuje planu, pomysłu i zamysłu"); none before.
    var idea: String?

    var id: String { url }
}

/// The work in its museum photograph, without what is around it (a
/// frame, an easel, the board; server `Cut`, Mateusz 2026-11-14). Corners
/// (top-left, top-right, bottom-right, bottom-left) as fractions of the
/// photograph's width and height.
struct Cut: Codable, Hashable, Sendable {
    /// The work with what is part of it (a print's sheet); nil, the
    /// photograph whole.
    var work: [[Double]]? = nil
    /// A print without its paper, when known: what is shown, the sheet
    /// being its "W ramie" (Mateusz 2026-11-18: „Margines kartki traktujmy
    /// jak ramę”).
    var plate: [[Double]]? = nil
    /// The sheet shown too: only in cuts kept from before (the server
    /// turns them off).
    var paper: Bool = false
    /// "auto" (the model) or "owner".
    var by: String = "auto"
    /// The photograph's width / height.
    var aspect: Double = 0
    /// The copy it was set on ("" the museum's own picture).
    var picture: String = ""
    /// What was around the work ("frame", "easel", "paper_margin"…).
    var around: [String] = []
    var at: String = ""
    /// The card's "W ramie" (Mateusz 2026-11-17): what is around the work
    /// in the photograph, "frame", "mount" or "paper" (a print shown
    /// without its sheet); "" or nil (an older server): nothing to show.
    var framedKind: String? = nil
    /// That picture's width / height.
    var framedAspect: Double? = nil
    /// Where the work is in it: left, top, right, bottom (fractions).
    var framedInner: [Double]? = nil
    /// The outer edge of the frame or passe-partout on the photograph
    /// ("Popraw kadr" → "Rama"); nil when none is known.
    var surround: [[Double]]? = nil

    var shown: [[Double]]? { !paper && plate != nil ? plate : work }
    var byOwner: Bool { by == "owner" }
    /// A print or drawing on its sheet ("Pełny kadr" says so).
    var hasPaper: Bool { plate != nil || around.contains("paper_margin") || around.contains("page_text") }

    /// The picture's version: the copy's id, and the cut's stamp after "|".
    static func version(picture: String, cut: String) -> String {
        cut.isEmpty ? picture : "\(picture)|\(cut)"
    }

    /// Width / height of the part inside `quad` of a photograph of `photo`
    /// (width / height).
    static func aspect(of quad: [[Double]], photo: Double) -> Double? {
        guard quad.count == 4, quad.allSatisfy({ $0.count == 2 }), photo > 0 else { return nil }
        func side(_ a: Int, _ b: Int) -> Double {
            hypot((quad[b][0] - quad[a][0]) * photo, quad[b][1] - quad[a][1])
        }
        let width = max(side(0, 1), side(3, 2))
        let height = max(side(0, 3), side(1, 2))
        return height > 0 ? width / height : nil
    }

    /// What was around the work, in Polish, for "Pełny kadr". The backdrop
    /// only when it is all there was: a frame or an easel stands in front
    /// of something anyway ("na sztaludze", not "na sztaludze i na tle",
    /// Mateusz 2026-11-14).
    var aroundText: String {
        let names: [(String, String)] = [
            ("frame", "w ramie"), ("easel", "na sztaludze"), ("mount", "w passe-partout"),
            ("backdrop", "na tle"), ("colour_chart", "z tablicą barw"), ("paper_margin", "na arkuszu"),
            ("page_text", "na stronie z tekstem"),
        ]
        var said = names.filter { around.contains($0.0) }.map(\.1)
        if said.count > 1 { said.removeAll { $0 == "na tle" } }
        guard !said.isEmpty else { return "" }
        return said.count == 1 ? said[0] : said.dropLast().joined(separator: ", ") + " i " + said.last!
    }

    /// The line under "Pełny kadr": each sentence from a line of its own,
    /// a one-letter word ("i", "w", "z") never ending a line and the last
    /// word never alone on one ("…wykadrowane / dzieło.").
    static func fullPhotoLine(around: String, cropped: Bool) -> String {
        let place = around.isEmpty ? "z otoczeniem" : around
        var sentences = ["Muzeum sfotografowało dzieło \(place)."]
        if cropped { sentences.append("Prezentowane jest wykadrowane dzieło.") }
        return sentences.map(bound).joined(separator: "\n")
    }

    /// The line under "Pełny kadr" for a work on paper (Mateusz 2026-11-14,
    /// layout 1): what the museum photographed, then whether the work is
    /// shown with its paper's margin: always now (Mateusz 2026-11-21:
    /// „do kartki”). The work named by its technique ("pastel", "odbitkę"),
    /// "dzieło" when it says nothing.
    func paperLine(medium: String) -> String {
        let work = PaperWork(medium: medium, around: around)
        var places = Self.places(around.filter { $0 != "paper_margin" && $0 != "page_text" })
        places.append(around.contains("page_text") ? "na stronie z tekstem" : "z marginesem kartki")
        let shown = "z marginesem"
        return [
            "Muzeum sfotografowało \(work.accusative) \(Self.joined(places)).",
            "\(work.shownAs) jest \(work.name) \(shown).",
        ].map(Self.bound).joined(separator: "\n")
    }

    private static func places(_ around: [String]) -> [String] {
        let names: [(String, String)] = [
            ("frame", "w ramie"), ("easel", "na sztaludze"), ("mount", "w passe-partout"),
            ("backdrop", "na tle"), ("colour_chart", "z tablicą barw"),
        ]
        var said = names.filter { around.contains($0.0) }.map(\.1)
        if said.count > 1 { said.removeAll { $0 == "na tle" } }
        return said
    }

    private static func joined(_ said: [String]) -> String {
        guard let last = said.last else { return "" }
        return said.count == 1 ? last : said.dropLast().joined(separator: ", ") + " i " + last
    }

    /// Spaces after one-letter words, and before the last word, that do not break.
    static func bound(_ sentence: String) -> String {
        let words = sentence.split(separator: " ").map(String.init)
        guard words.count > 1 else { return sentence }
        var out = words[0]
        for i in 1..<words.count {
            let tie = words[i - 1].count == 1 || i == words.count - 1
            out += (tie ? "\u{00A0}" : " ") + words[i]
        }
        return out
    }
}

/// A work on paper named by its technique, for "Pełny kadr": "pastel",
/// "odbitka", "akwarela"… in the forms the sentence wants.
struct PaperWork: Equatable {
    var name: String
    var accusative: String
    /// "Prezentowany" / "Prezentowana" / "Prezentowane".
    var shownAs: String

    private static let kinds: [([String], PaperWork)] = [
        (["plakat", "poster", "affiche", "affisch"], PaperWork(name: "plakat", accusative: "plakat", shownAs: "Prezentowany")),
        (["litograf", "lithograph", "akwafort", "etching", "drzeworyt", "woodcut", "woodblock", "miedzioryt", "engrav", "rycin",
          "grafik", "print", "odbitk", "mezzotint", "aquatint", "akwatint", "linoryt", "linocut", "sitodruk", "screenprint",
          "serigraf", "drypoint", "sucha igla", "staloryt", "kseroryt"],
         PaperWork(name: "odbitka", accusative: "odbitkę", shownAs: "Prezentowana")),
        (["pastel"], PaperWork(name: "pastel", accusative: "pastel", shownAs: "Prezentowany")),
        (["gouach", "gwasz", "bodycol"], PaperWork(name: "gwasz", accusative: "gwasz", shownAs: "Prezentowany")),
        (["watercol", "aquarel", "akwarel", "acuarel", "acquerel"], PaperWork(name: "akwarela", accusative: "akwarelę", shownAs: "Prezentowana")),
        (["drawing", "rysun", "graphite", "grafit", "pencil", "olowek", "charcoal", "wegiel", "ink", "tusz", "chalk", "kred",
          "sanguin", "sangwin", "crayon", "pen ", "piorko"],
         PaperWork(name: "rysunek", accusative: "rysunek", shownAs: "Prezentowany")),
    ]

    static let work = PaperWork(name: "dzieło", accusative: "dzieło", shownAs: "Prezentowane")
    static let illustration = PaperWork(name: "ilustracja", accusative: "ilustrację", shownAs: "Prezentowana")

    init(name: String, accusative: String, shownAs: String) {
        self.name = name
        self.accusative = accusative
        self.shownAs = shownAs
    }

    init(medium: String, around: [String] = []) {
        if around.contains("page_text") {
            self = Self.illustration
            return
        }
        let folded = medium.replacingOccurrences(of: "ł", with: "l").replacingOccurrences(of: "Ł", with: "L")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) + " "
        self = Self.kinds.first(where: { kind in kind.0.contains { folded.contains($0) } })?.1 ?? Self.work
    }
}

/// The owner's cut ("Popraw kadr") or the paper switch.
struct CutUpdate: Codable, Hashable, Sendable {
    var corners: [[Double]]? = nil
    var paper: Bool? = nil
    /// The outer edge of the frame or passe-partout, as he set it.
    var frame: [[Double]]? = nil
    /// No frame nor passe-partout: what is around the work is background.
    var noFrame: Bool = false
}

/// A sharper copy of a work's picture, looked for as its card opens:
/// "found" (`sharper` says which), "looking" (ask again), "none", "fine"
/// (its own is good), "off" (photos, own works). `width` and `height`: the
/// picture shown now, as its source gave it (when the server has it).
struct SharperView: Codable, Hashable, Sendable {
    var status: String
    var sharper: SharperCopy?
    var width: Int? = nil
    var height: Int? = nil
    /// The museum the work is in: a copy from the museum itself names it.
    var heldBy: String? = nil
    /// Its key in Szukaj's "Muzeum".
    var heldAt: String? = nil
    /// `ItemSummary.lowSide`: the card's mark.
    var lowSide: Int? = nil
    /// The long side when "Restauracja" is offered (under 1800 px), else 0;
    /// nil from an older server.
    var restoreSide: Int? = nil
    /// `Item.pictureStamp` after the look: the original came as another
    /// photograph than the thumbnail while it ran; nil from an older server.
    var pictureStamp: String? = nil
}

/// The museum a work from Commons, Openverse or WikiArt is in, looked up as
/// its card opens: "found" (`name`), "looking" (ask again), "none", "off".
struct HolderView: Codable, Hashable, Sendable {
    var status: String
    var name: String = ""
    /// Its key in Szukaj's "Muzeum"; nil from a server before 1.124.
    var key: String? = nil
}

/// How a work is made, looked up as its card opens when its source does
/// not say (WikiArt, Commons, some of Europeana's): "found" (`medium`),
/// "looking" (ask again), "none", "off".
struct MediumView: Codable, Hashable, Sendable {
    var status: String
    var medium: String = ""
}

/// Whether the card may offer a work cleaned (`ColourRecovery`), read from
/// its picture by the server, no model asked: "varnish" ("Zdejmij
/// werniks"), "paper" ("Odżółć papier") or "none". (A server of
/// 1.145.155–161 says more, for the preview with a slider those apps had.)
struct RecoveryView: Codable, Hashable, Sendable {
    var kind: String
}

/// One copy of a work's picture from another source ("Szukaj lepszej
/// kopii"), as the server judged it.
struct CopyView: Codable, Hashable, Sendable, Identifiable {
    var itemId: String
    var source: String
    var museum: String
    /// The copy's page at its source.
    var url: String
    var width: Int
    var height: Int
    var bits: Double?
    var measured: Bool
    /// How many times sharper on the frame than the picture shown now.
    var gain: Double?
    /// "better", "warn" (sharper, other colours), "worse" (not sharper),
    /// "off" (a detail, a grey plate…: only to look at), "checking".
    var verdict: String
    /// Why: "whole", "colours", "fragment", "page", "turned", "grey",
    /// "coloured", "colour-off", "reproduction", "other" (another work with
    /// a like title), "unseen" (its thumbnail could not be had), "printed"
    /// (a scan of a printed page: its screen of dots).
    var notes: [String]
    /// "current" (shown now), "own" (the work's own, while a copy stands
    /// in for it), "larger" (the work's own in a larger file from its own
    /// museum than the one kept on the server), "copy".
    var role: String
    var chosen: Bool

    var id: String { itemId }
    var side: Int { max(width, height) }
    /// A Commons file with a tile set: sharp far closer in, in full screen.
    var hasTiles: Bool { notes.contains("tiles") }
    var isCurrent: Bool { role == "current" }
    var isOwn: Bool { role == "own" }
    /// The museum's own picture in a larger file (an AIC work kept at
    /// 1686 px before its download size was asked).
    var isLarger: Bool { role == "larger" }
    /// The work's own picture, whichever file: its thumbnail is the work's.
    var isMuseums: Bool { isOwn || isLarger }
    /// What can be picked: any copy once judged, those that do not fit too
    /// (the owner has seen it and decides), but not one whose picture could
    /// not be had.
    /// Not the whole work of which this one is a detail: in its place it
    /// would show the whole, in other proportions (server's "whole-work").
    var choosable: Bool {
        !isCurrent && verdict != "checking" && !notes.contains("unseen") && !notes.contains("whole-work")
    }
    /// The same picture whole: picked without a warning.
    var fits: Bool { ["better", "warn", "worse"].contains(verdict) }
    /// Whether a spot of it can be set beside the picture shown now: not
    /// one whose picture could not be had.
    var comparable: Bool { !notes.contains("unseen") }
}

/// One line of the copies' answer, as the sources answer: "start"
/// (`sources` asked), "copy" (new or judged: replaces the one with its
/// id), "drop" (another picture after all: `itemId`), "source" (`source`
/// answered: `found` copies, or `failed`), "end".
struct CopyLine: Codable, Hashable, Sendable {
    var kind: String
    var sources: [String]?
    var source: String?
    var found: Int?
    var failed: Bool?
    var copy: CopyView?
    var itemId: String?
}

/// One spot of the picture shown now and of a copy, at the frame's scale
/// (`x`, `y`: its centre; `w`, `h`: its size; fractions of the picture).
struct CopySpot: Codable, Hashable, Sendable {
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var current: Data
    var copy: Data
}

struct SeenView: Codable, Hashable, Sendable {
    /// As in PolishView.
    var status: String
    /// Polish words: things, places, the mood.
    var words: [String]
    /// The museum's styles and subjects in Polish, without those the words
    /// already say (nil from a server before 1.120.0).
    var tags: [String]?
    /// The kind of object and where it is from, in Polish ("" when not known).
    var classification: String?
    var culture: String?
}

struct ItemSummary: Codable, Identifiable, Hashable, Sendable {
    let id: String
    var kind: ItemKind
    var source: String
    var title: String
    var artist: String
    var dateText: String
    var year: Int?
    var colors: [ColorSwatch]
    var width: Int?
    var height: Int?
    var favorite: Bool
    var suitability: Double?
    /// The Polish title, in "Teraz" once the work has one.
    var titlePl: String?
    /// Width / height when the museum gives no size: the server measures it
    /// on the thumbnail (`RemoteItem.aspect`).
    var aspect: Double? = nil
    /// `Item.heldBy`: the museum the work is in, "" when not known.
    var heldBy: String? = nil
    /// `Item.heldAt`.
    var heldAt: String? = nil
    /// Which copy the work shows (`Item.sharper`'s id), "" its own; nil
    /// from a server before 1.97.2. A change drops the thumbnail kept.
    var picture: String? = nil
    /// `Item.pictureStamp`: changes when the work's picture became another
    /// photograph of its own. A change drops the thumbnail kept too.
    var pictureStamp: String? = nil
    /// A photo's line under its title: when and where ("29 października
    /// 2026 · Kraków"); "" for works, nil from an older server.
    var subtitle: String? = nil
    /// Its picture can be looked at far closer, in tiles ("Pod lupą"):
    /// a magnifier on its tile. Nil from a server before 1.138.
    var zoom: Bool? = nil
    /// Its picture's long side when known and small for the frame (under
    /// 1600 px, `low_res.LOW_SIDE`): a mark after the title. 0 or nil, none.
    var lowSide: Int? = nil
    /// Its picture was drawn again by the image model ("Kreatywny
    /// restaurator"): amber sparkles in place of the low resolution's dots.
    var restored: Bool? = nil
    /// Drawn by "Restaurator Pro": its own mark (`LowRes.proSymbol`).
    var restoredPro: Bool? = nil
    /// Its picture is cut out of the museum's photograph: the crop's mark
    /// after the date. Nil from a server before 1.146.
    var cropped: Bool? = nil
    /// Changes with every change of the cut ("" without one).
    var cut: String? = nil
    /// Its picture is shown cleaned by calculation: "varnish" or "paper";
    /// "" or nil when not. A mark after the title. `cleanedAt` changes
    /// with every change of it.
    var cleaned: String? = nil
    var cleanedAt: String? = nil
    /// A photo shown painted after a work ("Namaluj"): the palette's mark
    /// after the title (`PaintedMark`).
    var painted: Bool? = nil
    /// `Item.own`.
    var own: OwnWork? = nil
    /// `Item.addedAt`: the day's header in Szukaj's "Nowe w katalogu". Nil
    /// from a server before 1.145.501.
    var addedAt: String? = nil
    /// `Item.fit`: its own way on the frame ("fit", "fill", "description"),
    /// chosen on its tile in Teraz; nil as the settings say.
    var fit: String? = nil

    var isCropped: Bool { cropped == true }
    var isCleaned: Bool { !(cleaned ?? "").isEmpty }
    var isPainted: Bool { painted == true }

    /// `Item.pictureVersion`: the copy and the cut, for `pictureSeen`; nil
    /// from a server before 1.97.2.
    var pictureVersion: String? {
        picture.map {
            let picture = Self.photograph($0, stamp: pictureStamp)
            return Cleaned.version(Cut.version(picture: picture, cut: cut ?? ""), cleaned: cleanedAt ?? "")
        }
    }

    /// The copy's id ("" the work's own) with the photograph's stamp after
    /// "@" when it has one (`Item.pictureStamp`).
    static func photograph(_ copy: String, stamp: String?) -> String {
        guard let stamp, !stamp.isEmpty else { return copy }
        return "\(copy)@\(stamp)"
    }

    /// The title lists and "Teraz" show: Polish when there is one.
    var shownTitle: String { titlePl ?? title }

    /// Width / height, defaulting to landscape when unknown.
    var aspectRatio: Double {
        guard let width, let height, width > 0, height > 0 else {
            if let aspect, aspect > 0 { return aspect }
            return 4.0 / 3.0
        }
        return Double(width) / Double(height)
    }
}

/// What a work's card shows of its picture: the copy in its place, its
/// cut and its cleaning. A list loaded before the card changed one of them
/// kept the work's tile as it was, so a work just shown without its
/// varnish had no drop after its title there (Mateusz 2026-11-15 21:44:
/// "Brakuje ikonki widocznej na liście dzieł w odkrywaj"), and the tile
/// asked for the picture of before again. `AppModel.asOnCard` lays these
/// over a list's tile.
struct PictureMarks: Equatable, Sendable {
    var picture: String
    /// `Item.pictureStamp`: another photograph of its own since.
    var stamp: String
    var restored: Bool
    var restoredPro: Bool
    var cropped: Bool
    var cut: String?
    var cleaned: String?
    var cleanedAt: String?
    var painted: Bool
    /// Drawn by our own model: the side of the picture it was drawn from,
    /// marked as that one was (Mateusz 2026-11-27).
    var plainSide: Int?

    init(_ item: Item) {
        let summary = item.summary
        plainSide = item.sharper.flatMap { $0.isPlain ? $0.before.map(LowRes.side) : nil }
        picture = summary.picture ?? ""
        stamp = summary.pictureStamp ?? ""
        restored = summary.restored == true
        restoredPro = summary.restoredPro == true
        cropped = summary.isCropped
        cut = summary.cut
        cleaned = summary.cleaned
        cleanedAt = summary.cleanedAt
        painted = summary.isPainted
    }

    /// `tile` with the picture's marks as the card has them.
    func on(_ tile: ItemSummary) -> ItemSummary {
        var tile = tile
        // Another picture than the list knew: its pixels' count was the
        // other one's (the card goes by the same, `ItemDetailView.lowSide`).
        if let known = tile.picture, known != picture || (tile.pictureStamp ?? "") != stamp {
            tile.lowSide = nil
        }
        if let plainSide { tile.lowSide = plainSide }
        tile.picture = picture
        tile.pictureStamp = stamp.isEmpty ? nil : stamp
        tile.restored = restored ? true : nil
        tile.restoredPro = restoredPro ? true : nil
        tile.cropped = cropped ? true : nil
        tile.cut = cut
        tile.cleaned = cleaned
        tile.cleanedAt = cleanedAt
        tile.painted = painted ? true : nil
        return tile
    }
}

struct ItemPage: Codable, Sendable {
    let total: Int
    var items: [ItemSummary]
    /// "Słowa" answered with the words alone, Google's numbers of them
    /// still on their way: asked again in a moment, the works that look so
    /// come after them (Mateusz 2026-11-19).
    var later: Bool?
}

struct PlaylistRules: Codable, Hashable, Sendable {
    var query: String = ""
    var artists: [String] = []
    var styles: [String] = []
    var subjects: [String] = []
    /// Styles, subjects, periods and techniques of the server's vocabulary,
    /// e.g. "subject:sea", "years:1880-1914".
    var terms: [String] = []
    var colors: [String] = []
    var kinds: [ItemKind] = []
    var sources: [String] = []
    /// Museums left out: every one but these ("wszystkie poza Yale"), so a
    /// museum added later comes in on its own. Like `excludeIds`, alone it
    /// is no rule.
    var excludeSources: [String] = []
    /// Museums where the works are (Szukaj's "Muzeum"): Wikidata items
    /// ("Q190804"), or "name:…" for one Wikidata doesn't know yet.
    var places: [String] = []
    /// Museums left out, like `excludeSources`.
    var excludePlaces: [String] = []
    var yearFrom: Int?
    var yearTo: Int?
    var favoritesOnly: Bool = false
    /// Works taken out of a smart playlist although they match its rules.
    var excludeIds: [String] = []
    /// Words for how the works look ("mglisty poranek nad wodą"): of the
    /// works the other rules find, those that look so, nearest first
    /// (Mateusz 2026-11-13). The museums are asked by searches Haiku makes
    /// of it, what they bring judged by how it looks.
    var look: String = ""
    /// A work's title, or words of it: works with it in their title, not
    /// those only mentioning it (Mateusz 2026-11-13).
    var title: String = ""
    /// A work's id: the works that look like it, nearest first, the other
    /// rules narrowing them ("Szukaj podobnych" on a work's card, Mateusz
    /// 2026-11-13). Only the catalogue's works: no museum is asked.
    var like: String = ""
    /// What "like" is by (`LikeBy`): subject and style together (""), the
    /// subject or the style alone (Mateusz 2026-11-17), the colours alone
    /// ("colours", "Barwy" with neither, Mateusz 2026-11-21).
    var likeBy: String = ""
    /// "Barwy" beside "Treść" or "Forma" (Mateusz 2026-11-21): of the works
    /// alike so, those of near colours (the server's `like_colours`).
    var likeColours: Bool = false
    /// With `query`: also the works that look as the words say, after
    /// those with the words (Szukaj's "Słowa", Mateusz 2026-11-19: one row
    /// for the words, keywords and the look). Rules saved before keep their
    /// words alone until words are added to them.
    var seen: Bool = false

    /// Whether there are no rules; exceptions (`excludeIds`,
    /// `excludeSources`) don't count.
    var isEmpty: Bool {
        query.isEmpty && look.isEmpty && like.isEmpty && title.isEmpty && artists.isEmpty && styles.isEmpty && subjects.isEmpty && terms.isEmpty
            && colors.isEmpty
            && kinds.isEmpty && sources.isEmpty && places.isEmpty && yearFrom == nil && yearTo == nil
            && !favoritesOnly
    }

    /// Only the owner's own works ("Moje"): favourites or those on
    /// playlists, which no museum can bring.
    var asksMine: Bool { terms.contains { MineTerm.named($0) != nil } }
}

extension PlaylistRules {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        query = try c.decode(String.self, forKey: .query)
        artists = try c.decode([String].self, forKey: .artists)
        styles = try c.decode([String].self, forKey: .styles)
        subjects = try c.decode([String].self, forKey: .subjects)
        terms = try c.decodeIfPresent([String].self, forKey: .terms) ?? []  // older servers
        colors = try c.decode([String].self, forKey: .colors)
        kinds = try c.decode([ItemKind].self, forKey: .kinds)
        sources = try c.decode([String].self, forKey: .sources)
        excludeSources = try c.decodeIfPresent([String].self, forKey: .excludeSources) ?? []  // older servers
        places = try c.decodeIfPresent([String].self, forKey: .places) ?? []  // before 1.124
        excludePlaces = try c.decodeIfPresent([String].self, forKey: .excludePlaces) ?? []
        yearFrom = try c.decodeIfPresent(Int.self, forKey: .yearFrom)
        yearTo = try c.decodeIfPresent(Int.self, forKey: .yearTo)
        favoritesOnly = try c.decode(Bool.self, forKey: .favoritesOnly)
        excludeIds = try c.decodeIfPresent([String].self, forKey: .excludeIds) ?? []  // older servers
        look = try c.decodeIfPresent(String.self, forKey: .look) ?? ""  // before 1.145.96
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""  // before 1.145.98
        like = try c.decodeIfPresent(String.self, forKey: .like) ?? ""  // before 1.145.106
        likeBy = try c.decodeIfPresent(String.self, forKey: .likeBy) ?? ""  // before 1.145.231
        likeColours = try c.decodeIfPresent(Bool.self, forKey: .likeColours) ?? false  // "Barwy", 2026-11-21
        seen = try c.decodeIfPresent(Bool.self, forKey: .seen) ?? false  // before 1.145.268
    }
}

enum PlaylistKind: String, Codable, Hashable, Sendable {
    case smart, manual
    case album  // mirrors a shared iCloud album
}

/// In which order an album playlist shows its photos.
enum AlbumOrder: String, Codable, Hashable, Sendable, CaseIterable, Identifiable {
    case random, newest, oldest, added

    var id: Self { self }

    var title: String {
        switch self {
        case .random: "Losowo"
        case .newest: "Najnowsze"
        case .oldest: "Najstarsze"
        case .added: "Ostatnio dodane"
        }
    }

    var explanation: String {
        switch self {
        case .random: "Zdjęcia w losowej kolejności, bez powtórek, dopóki nie pokażą się wszystkie."
        case .newest: "Od zrobionych najpóźniej do najstarszych. Nowe zdjęcia w albumie idą na początek."
        case .oldest: "Od najstarszych zdjęć do najnowszych, jak w kronice."
        case .added: "Najpierw te, które ktoś niedawno dodał do albumu."
        }
    }
}

/// What "Podobne do" finds alike (`PlaylistRules.likeBy`): a work's subject
/// and style together, or one of them (Mateusz 2026-11-17: "Podobne
/// tematem" and "Podobne stylem", chosen in Szukaj; the style is shown as
/// "Treść" and "Forma" since 2026-11-18).
enum LikeBy: String, CaseIterable, Identifiable, Sendable {
    case both = ""
    case subject
    case style
    /// Neither: "Barwy" alone (`PlaylistRules.likeColours`, 2026-11-21).
    case colours

    var id: Self { self }

    var title: String {
        switch self {
        case .both: "Treść i forma"
        case .subject: "Treść"
        case .style: "Forma"
        case .colours: "Barwy"
        }
    }
}

/// The order of a playlist's works, in the app and on the frame when it
/// does not shuffle (server: models.PlaylistSort; Mateusz 2026-11-12).
struct PlaylistSort: Codable, Hashable, Sendable {
    enum Key: String, CaseIterable, Identifiable, Sendable {
        case artist, year, added, format, quality

        var id: Self { self }

        var title: String {
            switch self {
            case .artist: "Artysta"
            case .year: "Rok powstania"
            case .added: "Data dodania"
            case .format: "Format"
            case .quality: "Jakość"
            }
        }

        var systemImage: String {
            switch self {
            case .artist: "person"
            case .year: "calendar"
            case .added: "clock"
            case .format: "rectangle.portrait"
            case .quality: "square.grid.3x3.square"
            }
        }

        /// The way round, as the menu offers it: `reverse` false is the key's own.
        func direction(reverse: Bool) -> String {
            switch self {
            case .artist: reverse ? "Z–A" : "A–Z"
            case .year: reverse ? "Od najnowszych" : "Od najstarszych"
            case .added: reverse ? "Od najdawniej dodanych" : "Od ostatnio dodanych"
            case .format: reverse ? "Najpierw poziome" : "Najpierw pionowe"
            case .quality: reverse ? "Najpierw najmniejsze" : "Najpierw największe"
            }
        }
    }

    /// As the server sends it; a key this app does not know is kept as is.
    var key: String
    var reverse = false

    init(_ key: Key, reverse: Bool = false) {
        self.key = key.rawValue
        self.reverse = reverse
    }

    var known: Key? { Key(rawValue: key) }

    /// Under the playlist's count: "Według roku, od najstarszych".
    var caption: String? {
        guard let known else { return nil }
        let direction = known.direction(reverse: reverse).lowercased()
        return switch known {
        case .artist: "Według artysty, \(known.direction(reverse: reverse))"
        case .year: "Według roku, \(direction)"
        case .added: reverse ? "W kolejności dodawania" : "Ostatnio dodane na początku"
        case .format: known.direction(reverse: reverse)
        case .quality: "Według rozdzielczości, \(direction)"
        }
    }

    /// Over the playlist's works, short: "Rok, od najstarszych".
    var shortCaption: String? {
        guard let known else { return nil }
        let direction = known.direction(reverse: reverse).lowercased()
        return switch known {
        case .artist: "Artysta, \(known.direction(reverse: reverse))"
        case .year: "Rok, \(direction)"
        case .added: reverse ? "Kolejność dodania" : "Ostatnio dodane"
        case .format: known.direction(reverse: reverse)
        case .quality: reverse ? "Najpierw najmniejsze" : "Najpierw największe"
        }
    }
}

/// The shared iCloud album an album playlist mirrors.
struct AlbumSource: Codable, Hashable, Sendable {
    var url: String
    var order: AlbumOrder = .random
}

/// `POST /api/albums/check`
struct AlbumCheck: Codable, Hashable, Sendable {
    let name: String
    let count: Int
}

/// Body for creating or updating a playlist.
struct Playlist: Codable, Hashable, Sendable {
    var id: Int?
    var name: String
    var description: String = ""
    var kind: PlaylistKind = .smart
    var rules = PlaylistRules()
    var itemIds: [String] = []
    var album: AlbumSource?
    /// The Discover theme the playlist was made from.
    var theme: String?
    /// "Wspólna": the household sees it too. Nil leaves it as the server has it.
    var shared: Bool?
    /// "Doszukuj w tle": a smart playlist the server adds museum works to
    /// now and then, also while the frame shows another (Mateusz
    /// 2026-11-22; `Player.grow_playlists`). Nil leaves it as the server has it.
    var grows: Bool?
    /// "Ulubione", the owner's hearts: always there, never deleted.
    var isFavorites: Bool { kind == .smart && rules.favoritesOnly }

    /// A smart playlist takes all that match (no "Ile dzieł" since
    /// 2026-11-14); saving asks the museums for more up to this many.
    static let fillTarget = 100

    /// The photos sent once (server: player.SENT_NAME).
    static let sentName = "Historia przesłanych"
}

struct PlaylistSummary: Codable, Identifiable, Hashable, Sendable {
    let id: Int
    var name: String
    var description: String
    var kind: PlaylistKind
    var rules: PlaylistRules
    var itemCount: Int
    var coverItemIds: [String]
    /// The main colour of each cover work; nil from older servers.
    var coverColors: [ColorSwatch]? = nil
    var album: AlbumSource?
    var albumSync: AlbumSync?
    var theme: String?
    /// Who made it, from servers with people (users.py); nil from older ones.
    var ownerName: String?
    var shared: Bool?
    var mine: Bool?
    /// The order of its works; nil for an album, and from older servers.
    var sort: PlaylistSort?
    /// "Doszukuj w tle" (`Playlist.grows`).
    var grows: Bool?
    /// "Kolekcja prywatna" as the frame plays it (never among the cards).
    var ownWorks: Bool?

    var isFavorites: Bool { kind == .smart && rules.favoritesOnly }
    /// Made by this phone's person: only they change it.
    var isMine: Bool { mine ?? true }

    /// The photos sent once (server: player.SENT_NAME).
    static let sentName = "Historia przesłanych"
    /// This person's "Historia przesłanych".
    var isSentHistory: Bool { isMine && name == Self.sentName }
    /// The works restored for this person (server: restorer.PLAYLIST_NAME;
    /// Mateusz 2026-11-26: "folder „Restaurator” gdzie będą trafiać
    /// wszystkie restaurowane dzieła").
    static let restorerName = "Restaurator"
    var isRestorer: Bool { isMine && kind == .manual && name == Self.restorerName }
    /// Not among the cards while nothing was sent (Mateusz 2026-11-25), or
    /// nothing restored.
    var isHiddenCard: Bool { (isSentHistory || isRestorer) && itemCount == 0 }
}

struct PlaylistDetail: Codable, Sendable {
    let playlist: PlaylistSummary
    let itemIds: [String]
    let items: [ItemSummary]
}

/// One of the person's manual playlists holding a work ("Do playlisty"):
/// `itemId` is the copy it holds, which may be another source's copy of it.
struct PlaylistHolding: Codable, Hashable, Sendable {
    let playlistId: Int
    let itemId: String
}

struct Hold: Codable, Hashable, Sendable {
    var until: String?
    var forever: Bool
}

/// How long a picture stays on the frame after "show now".
enum HoldSpec: Hashable, Sendable, CaseIterable, Identifiable {
    case untilNextChange, oneHour, threeHours, oneDay, forever

    var id: Self { self }

    var label: String {
        switch self {
        case .untilNextChange: "Do następnej zmiany"
        case .oneHour: "Na godzinę"
        case .threeHours: "Na 3 godziny"
        case .oneDay: "Na dobę"
        case .forever: "Na stałe"
        }
    }

    /// Value of the server's `hold` parameter.
    var wireValue: String {
        switch self {
        case .untilNextChange: "next"
        case .oneHour: "60"
        case .threeHours: "180"
        case .oneDay: "1440"
        case .forever: "forever"
        }
    }
}

struct NowShowing: Codable, Hashable, Sendable {
    var title: String
    var description: String
    var source: String
    var created: String
    var previewUrl: String
    /// On the heap: a work whole is some 1.3 KB (`Boxed`).
    @Boxed var item: Item? = nil
    /// The work's Polish title and texts, once written; nil from older servers.
    var polish: PolishText?
}

/// Copied at every read of NowView's `player`: its works and the playlist
/// on the heap, so a copy is small (`Boxed`; 1.145.524's Ramka crash).
struct PlayerView: Codable, Sendable {
    @Boxed var playlist: PlaylistSummary? = nil
    @Boxed var current: NowShowing? = nil
    var upcoming: [ItemSummary]
    /// Those of `upcoming` added with "Dodaj do kolejki"; nil from older servers.
    var queued: [String]? = nil
    var history: [ItemSummary]
    var hold: Hold?
    var lastChangeAt: String?
    var nextChangeAt: String?
    var busy: Bool
    var lastError: String?
    var progress: DisplayProgress?  // nil from older servers
    @Boxed var delivery: Delivery? = nil  // nil from older servers
    /// When each picture of `history` went on the frame, and who put it
    /// there, by item id; nil from older servers.
    var historyMarks: [String: ShownMark]? = nil
}

/// When a picture went on the frame, and who put it there.
struct ShownMark: Codable, Hashable, Sendable {
    var at: String
    var origin: String  // schedule, app

    var fromSchedule: Bool { origin == "schedule" }
}

/// Whether `current` reached the panel: the server knows which picture the
/// panel downloaded last, and why a push did not get there.
struct Delivery: Codable, Hashable, Sendable {
    var state: String  // shown, sending, waiting, failed, unknown
    /// What the panel shows instead of `current`.
    var onFrame: NowShowing?
    var failedAt: String?
    var failure: String?  // "timeout" or "error"
    var message: String?
    /// Waiting in deep sleep (Wi-Fi off): HH:MM of the panel's alarm, and
    /// the moment it rings (servers before the economy mode: nil).
    var asleepUntil: String?
    var asleepUntilAt: String?
    /// Economy mode: a wake the frame did not show up for.
    var missedWakeAt: String?
    /// Waiting with the Wi-Fi off (economy, quiet hours); false: asleep with
    /// the Wi-Fi on and Wake-on-LAN did not reach it (missing before 0.27).
    var deepSleep: Bool?
    /// Waiting for a frame asleep deeply by itself: unplugged, it sleeps at
    /// once and no wake signal wakes it, only the button (0.36+).
    var wifiLost: Bool?
    /// The frame does not run the Frame app and the server cannot build it:
    /// the Samsung certificates are missing on the server.
    var noApp: Bool?

    var isShown: Bool { state == "shown" || state == "unknown" }
    var isWaiting: Bool { state == "waiting" }
    var isFailed: Bool { state == "failed" }

    /// "Teraz" over the picture that did not reach the frame.
    var headline: String {
        switch state {
        case "sending": return "W drodze na ramkę"
        case "waiting":
            if noApp == true { return "Ramka nie ma aplikacji Frame" }
            if let missed = When.clock(missedWakeAt) { return "Ramka nie obudziła się o \(missed)" }
            if let wake = When.at(asleepUntilAt) { return "Pojawi się \(wake)" }
            if deepSleep == true { return "Czeka na przycisk ramki" }
            return "Czeka na ramkę"
        case "failed": return "Nie dotarł na ramkę"
        default: return "Teraz na ramce"
        }
    }

    static let noCertificates = "Na serwerze brakuje certyfikatów Samsunga, więc nie zbuduje aplikacji dla ramki. Wgraj author.p12 i distributor.p12 w Konfiguracji → Aplikacja ramki."

    /// Why it is not on the frame (yet).
    var explanation: String {
        let why: String
        switch state {
        case "waiting":
            let button = "Aby pokazać obraz wcześniej, naciśnij przycisk na ramce."
            if noApp == true {
                why = Self.noCertificates
            } else if missedWakeAt != nil, let wake = When.at(asleepUntilAt) {
                why = "Spróbuje znowu \(wake). \(button)"
            } else if wifiLost == true {
                let alarm = When.at(asleepUntilAt).map { " Inaczej pobierze go \($0)." } ?? ""
                why = "Ramka śpi głęboko (tak zasypia po odpięciu zasilacza) i sygnał budzenia jej nie budzi. Naciśnij przycisk na ramce, obraz trafi na nią zaraz potem.\(alarm)"
            } else if deepSleep == true, asleepUntilAt == nil {
                why = "Ramka śpi bez Wi-Fi. Naciśnij przycisk na ramce, obraz trafi na nią zaraz potem."
            } else if asleepUntilAt != nil, deepSleep == false {
                why = "Ramka śpi i nie odpowiedziała na sygnał budzenia. Pobierze obraz przy najbliższej pobudce. \(button)"
            } else if asleepUntilAt != nil {
                why = button  // "Pojawi się dziś o 10:00" above says when
            } else {
                why = asleepUntil.map { "Ramka śpi do \($0), obraz trafi na nią po przebudzeniu." }
                    ?? "Ramka nie odpowiada, obraz trafi na nią, gdy się obudzi. \(button)"
            }
        case "failed":
            let when = When.schedule(failedAt).map { " (\($0))" } ?? ""
            switch failure {
            case "timeout": why = "Wysyłka\(when) nie udała się: ramka nie pobrała obrazu."
            case "error": why = "Wysyłka\(when) nie udała się: błąd połączenia z ramką."
            default: why = "Ramka nie pobrała jeszcze tego obrazu."
            }
        default:
            why = " "
        }
        return why
    }
}

/// A picture on its way to the frame (GET /api/progress): processing on the
/// server, loading onto the panel, the panel redrawing its e-paper. The
/// redraw is estimated: the panel does not say when it is done.
struct DisplayProgress: Codable, Hashable, Sendable {
    var stage: String
    var phase: String?
    var active: Bool
    var title: String
    var fraction: Double
    /// Of the current phase alone, so the bar fills one part per phase
    /// (1.127.1+; nil from older servers).
    var phaseFraction: Double? = nil
    var secondsLeft: Int?
    var startedAt: String?
    var finishedAt: String?
    var message: String?
    /// Who changed the picture: schedule or app; nil when the server does not say.
    var origin: String? = nil
    /// The work on its way, when it is one (older servers: nil).
    var itemId: String? = nil
    /// Waiting: when the frame wakes and asks for the picture (1.101.1+).
    var wakesAt: String? = nil

    static let idle = DisplayProgress(stage: "idle", active: false, title: "", fraction: 0)

    /// The three parts of the bar, in order.
    static let phases: [(key: String, label: String)] = [
        ("processing", "Przygotowanie"), ("loading", "Wysyłanie"), ("displaying", "Rysowanie"),
    ]

    var isDone: Bool { stage == "done" }
    var isFailed: Bool { stage == "failed" }
    var isWaiting: Bool { stage == "waiting" }

    /// Index of the current part of the bar; past the last one when done.
    var phaseIndex: Int? {
        if isDone { return Self.phases.count }
        return phase.flatMap { key in Self.phases.firstIndex { $0.key == key } }
    }

    /// How full the part of the bar for phase `index` is, 0…1: the ones
    /// before the current are full, the ones after empty. Older servers
    /// give no share of the phase: the whole way's stands in for it.
    func phaseFill(_ index: Int) -> Double {
        guard let current = phaseIndex else { return 0 }
        if index < current { return 1 }
        if index > current { return 0 }
        if isFailed || isWaiting { return min(max(phaseFraction ?? 0, 0), 1) }
        return min(max(phaseFraction ?? fraction, 0), 1)
    }

    var stageLabel: String {
        switch stage {
        case "rendering": "Przygotowuję obraz dla e-papieru"
        case "sending": "Łączę się z ramką"
        case "waking": "Budzę ramkę"
        case "downloading": "Ramka pobiera obraz"
        case "refreshing": "Ramka rysuje obraz"
        case "done": "Obraz jest na ramce"
        case "waiting": When.at(wakesAt).map { "Pojawi się \($0)" } ?? "Obraz poczeka, aż ramka się obudzi"
        case "failed": "Nie udało się wysłać obrazu"
        default: ""
        }
    }
}

struct DeviceStatus: Codable, Hashable, Sendable {
    var configured: Bool
    var reachable: Bool?
    var checkedAt: String?
    var lastSeen: String?
    var batteryLevel: Int?
    var charging: Bool?
    var powerSource: String?
    var batteryRaw: String?
    var networkStandby: Bool?
    var firmware: String?
    var model: String?
    var serial: String?
    var name: String?
    var error: String?
    var lastPushAt: String?
    var lastFetchAt: String?
    var wakesAt: String?
    /// The same alarm as a moment, for "Teraz" (missing before 0.26).
    var wakeAt: String?
    /// "online" | "standby" | "deep_sleep" | "offline"; missing from servers before 0.12.
    var powerState: String?
    /// Not answering, yet still on the Wi-Fi (answers ARP): asleep, not gone.
    /// Nil when not asked or when the server cannot tell; missing before 0.15.
    var onNetwork: Bool?
    /// The frame runs the Frame app: it asks for its pictures and wakes by
    /// its own alarm. False: not seen asking yet, the server is starting it.
    var panelApp: Bool?
    /// Its Wi-Fi as the Frame app last read it; nil before the app reported
    /// it and from servers before 0.26.
    var wifi: PanelWifi?
    /// The Samsung certificates the app is signed with expire soon (or did).
    var certificatesExpireAt: String?
    /// The power mode ("online", "economy") set while the frame sleeps: it
    /// takes it on at its next wake. Nil when nothing waits.
    var modePending: String?
    /// How fast the battery runs down: percent a day at the schedule set
    /// and the days left at that rate. Nil on the charger, and from servers
    /// before 0.31 (until 0.41 also until half a day was measured).
    var batteryPerDay: Double?
    var batteryDays: Double?
    /// The same with its likely range and what each thing costs (0.41+).
    var battery: BatteryEstimate?
    /// "Głęboki sen" chosen in the app: the Wi-Fi off and no changes until
    /// this moment; `switchedOff`: "Wyłącz ramkę", no alarm at all. Only the
    /// button on the frame ends either sooner.
    var restUntil: String?
    var switchedOff: Bool?
    /// Asleep deeply by itself: unplugged, the frame sleeps at once and no
    /// wake signal wakes it (even back on the Wi-Fi), only the button (0.36+).
    var wifiLost: Bool?
    /// The frame answers the server, yet the Frame app on it has not asked
    /// for a picture since this moment: it does not run or hangs (0.37+).
    var appSilentSince: String?
}

/// How long the battery lasts at the schedule set: the server learns what
/// each thing costs from the readings on battery, starting from what was
/// measured on other EM32DX frames, so the range narrows day by day.
struct BatteryEstimate: Codable, Hashable, Sendable {
    var perDay: Double
    /// Days left on battery (nil on the charger), and on a full battery,
    /// each with the low and high ends of its likely range.
    var days: Double?
    var daysLow: Double?
    var daysHigh: Double?
    var fullDays: Double
    var fullDaysLow: Double
    var fullDaysHigh: Double
    /// Hours on battery and readings behind the costs.
    var hoursMeasured: Double
    var readings: Int
    var costs: BatteryCosts
    var day: BatteryDay
    /// Asleep the frame reads nothing and its level stands still: the level
    /// now, estimated from what it has done since the last reading on
    /// battery (`readLevel` at `readAt`). Nil while that reading holds.
    var level: Int? = nil
    var readLevel: Int? = nil
    var readAt: String? = nil
    /// The readings on battery of the last week, oldest first (1.103.1+).
    var recent: [BatteryReading]? = nil
    /// The last day on battery: used against what the costs make of it.
    var check: BatteryCheck? = nil
}

/// One reading of the level on battery; the server sends `["<ISO>", 87]`.
struct BatteryReading: Codable, Hashable, Sendable {
    var at: String
    var level: Int

    init(at: String, level: Int) {
        self.at = at
        self.level = level
    }

    init(from decoder: Decoder) throws {
        var pair = try decoder.unkeyedContainer()
        at = try pair.decode(String.self)
        level = try pair.decode(Int.self)
    }

    func encode(to encoder: Encoder) throws {
        var pair = encoder.unkeyedContainer()
        try pair.encode(at)
        try pair.encode(level)
    }

    var date: Date? { When.date(at) }
}

/// The last day on battery: percent used, and what the costs learnt say it
/// should have been for what the frame did.
struct BatteryCheck: Codable, Hashable, Sendable {
    var hours: Double
    var used: Double
    var expected: Double
}

/// In percent of a full battery; `learnt` 0 (still the assumption) to 1
/// (measured), in the order standby, deep sleep, wake, change.
struct BatteryCosts: Codable, Hashable, Sendable {
    var standbyPerDay: Double
    var deepPerDay: Double
    var perWake: Double
    var perChange: Double
    var learnt: [Double]
    /// A scheduled change whole, an empty economy check, and the minutes
    /// each keeps the frame up (1.103.1+).
    var perChangeWake: Double? = nil
    var perCheck: Double? = nil
    var appAwakeMinutes: Double? = nil
    var checkMinutes: Double? = nil
}

/// A day at the schedule set and what each part of it costs (percent).
struct BatteryDay: Codable, Hashable, Sendable {
    var standbyHours: Double
    var deepHours: Double
    var wakes: Double
    var changes: Double
    var standbyCost: Double
    var deepCost: Double
    var wakesCost: Double
    var changesCost: Double
    /// What makes the day, most costly first (1.103.1+).
    var lines: [BatteryLine]? = nil
}

/// One thing in a day of the frame's: `kind` standby, deep, checks,
/// changes, wakes or sends; `count` (hours for standby and deep), what each
/// costs (per hour for those two) and the day's total, in percent.
struct BatteryLine: Codable, Hashable, Sendable, Identifiable {
    var kind: String
    var count: Double
    var each: Double
    var cost: Double
    var id: String { kind }
}

/// "Głęboki sen" / "Wyłącz ramkę": until when (nil: switched off), and
/// whether the frame takes it now ("soon") or, asleep without the Wi-Fi
/// already, at its next wake ("at_wake").
struct RestResult: Codable, Hashable, Sendable {
    var until: String?
    var applies: String
}

/// The frame's Wi-Fi, read by the Frame app on the panel at every wake.
struct PanelWifi: Codable, Hashable, Sendable {
    var readAt: String
    /// 0–1; from `level` (0–5) when the panel gives bars.
    var signal: Double?
    var level: Int?
    var ssid: String?
    var ip: String?
    /// MHz: 2437 is 2.4 GHz (channel 6).
    var frequency: Int?
    /// Where the server looks for the frame, and the network it was last
    /// on at that address.
    var expectedIp: String?
    var homeSsid: String?
    /// On another network: the server reaches it neither over MDC nor with
    /// Wake-on-LAN.
    var wrongNetwork: Bool?

    var band: String? {
        switch frequency ?? 0 {
        case 2400..<2500: "2,4 GHz"
        case 4900..<5925: "5 GHz"
        case 5925..<7200: "6 GHz"
        default: nil
        }
    }

    /// How many arcs of the Wi-Fi icon are lit (0–3), as on the iPhone:
    /// the panel's 0–5 bars, 1 for one, 2 for two or three, 3 for more.
    var arcs: Int? {
        if let level { return level <= 0 ? 0 : level == 1 ? 1 : level <= 3 ? 2 : 3 }
        guard let signal else { return nil }
        return signal < 0.1 ? 0 : signal < 0.3 ? 1 : signal < 0.7 ? 2 : 3
    }

    var strength: String? {
        guard let signal else { return nil }
        let word = signal < 0.35 ? "słaby" : signal < 0.65 ? "średni" : "dobry"
        if let level { return "sygnał \(word) (\(level)/5)" }
        return "sygnał \(word) (\(Int((signal * 100).rounded())) %)"
    }

    /// Why it is on the wrong network, in a sentence; nil when it is not.
    var warning: String? {
        guard wrongNetwork == true else { return nil }
        if let ssid, let homeSsid, ssid != homeSsid {
            return "Ramka połączyła się z siecią \(ssid) zamiast \(homeSsid): serwer jej nie obudzi ani nie wyśle obrazu. Wybierz \(homeSsid) w ustawieniach Wi-Fi ekranu."
        }
        if let ip, let expectedIp {
            return "Ramka ma adres \(ip), a serwer szuka jej pod \(expectedIp). Popraw adres poniżej albo przywróć stały adres w routerze."
        }
        return "Ramka jest w innej sieci niż zwykle."
    }
}

/// The Frame app on the panel (Samsung "Custom" content source): the only
/// way pictures reach the frame.
struct PanelAppView: Codable, Hashable, Sendable {
    var active: Bool
    var package: PanelAppPackage?
    var state: PanelAppState
    /// The Samsung certificates on the server; missing before 0.27.
    var certificates: [PanelCertificate]?
    /// Set when they expire within two months (or already have).
    var certificatesExpireAt: String?
}

/// The frame's screen as its app drew it (640×360, smooth colours, not the
/// e-paper's dots), taken only while the frame is on the charger.
struct PanelScreenshot: Codable, Hashable, Sendable {
    /// Asked for and not in yet.
    var askedAt: String?
    /// The last one the server holds.
    var takenAt: String?
    var onCharger: Bool
    /// Asleep: its next alarm, when it takes one ordered on battery.
    var wakeAt: String? = nil
}

/// The package the server built and signed for the panel.
struct PanelAppPackage: Codable, Hashable, Sendable {
    var version: String
    var size: Int
    var uploadedAt: String
}

/// Renewed Samsung certificates picked in Files, on their way to the server.
struct PanelCertificatesUpload: Sendable {
    var author: Data
    var distributor: Data
    var password: String
    /// Another author key than the one on the server, on purpose.
    var newAuthor = false
}

/// Why renewed certificates did not go in.
enum CertificatesUploadError: Equatable, Sendable {
    /// The author key differs from the stored one (the server's words).
    case authorChanged(String)
    case failed(String)
}

/// One of the two Samsung certificates (author, distributor).
struct PanelCertificate: Codable, Hashable, Sendable {
    var role: String
    var subject: String
    var expiresAt: String
}

struct PanelAppState: Codable, Hashable, Sendable {
    var active: Bool
    var seenAt: String?
    var build: String?
    var asleep: Bool?
    var wakeAt: String?
    var standby: Bool?
}

/// "Obudź ramkę": whether the magic packets went out and the panel answered.
struct WakeResult: Codable, Hashable, Sendable {
    var sent: Bool
    var woke: Bool?  // missing from servers before 0.11
    var asleepUntil: String?
    /// The same alarm as a moment (ISO).
    var asleepUntilAt: String?
    var reason: String?
    /// "no_certificates" | "no_mac": why nothing could be tried (0.27+).
    var problem: String?
    /// The panel was up but its app did not ask: started again (0.32+).
    var started: Bool?
    /// Asleep with the Wi-Fi off: nothing was sent; `wifiLost`: it went
    /// off by itself (unplugged), only the button wakes it (0.36+).
    var deepSleep: Bool?
    var wifiLost: Bool?
}

/// How the server reaches the panel (Ramka → Ekran); the PIN is never sent back.
struct PanelConfig: Codable, Hashable, Sendable {
    var host: String?
    var mac: String?
    var port: Int
    var pinSet: Bool
    /// Saved in the app; otherwise taken from frame.env or the add-on options.
    var fromApp: Bool
}

/// How much disk the library takes on the server and how much it may take
/// (Ramka → trybik → Konfiguracja). Sizes in bytes; limits in MB, as the
/// server counts them (1 MB = 1 MiB).
struct LibraryStorage: Codable, Hashable, Sendable {
    struct Usage: Codable, Hashable, Sendable {
        /// Thumbnails of the catalogue browsed in the app.
        var catalogueBytes: Int64
        /// Display-size originals the server can download again: museum
        /// works and shared-album photos.
        var originalsBytes: Int64
        /// Uploads and photos it cannot: always kept, outside the limits.
        var ownBytes: Int64
        /// Pictures prepared for the panel and their previews.
        var panelBytes: Int64
        var databaseBytes: Int64
        var totalBytes: Int64
        var freeBytes: Int64?
        var measuredAt: Double
    }

    var usage: Usage
    var catalogueMb: Int
    /// From frame.env or the add-on options.
    var catalogueDefaultMb: Int
    var catalogueFromApp: Bool
    var originalsMb: Int
    var originalsDefaultMb: Int
    var originalsFromApp: Bool
    /// The catalogue reached its limit: the server takes no more works in
    /// itself, none to replace others. Nil from a server before 1.122.0.
    var catalogueFull: Bool? = nil

    /// Full, by the server's word or, from an older one, by the sizes.
    var isCatalogueFull: Bool {
        catalogueFull ?? (catalogueMb > 0 && usage.catalogueBytes >= Int64(catalogueMb) * 1_048_576)
    }
}

/// How many works the server has gathered (Konfiguracja → Miejsce na
/// serwerze, Mateusz 2026-11-10); hidden ones and fragments left out.
struct CatalogueCounts: Codable, Hashable, Sendable {
    /// Museum works, each once (other copies, details and photos of it on a
    /// wall not counted).
    var works: Int
    /// Museum pictures in all, copies and details counted.
    var pictures: Int
    /// Works whose large picture (the original, not the thumbnail) is on the server.
    var originals: Int
    /// Of those, the ones at least as large as the frame (2560 px).
    var frameSize: Int
    /// Uploaded works and photos.
    var own: Int
    var countedAt: Double
}

/// The server's night (Konfiguracja → Zadania nocne): its tasks in order,
/// how each last went, and what runs now.
struct NightTasks: Codable, Hashable, Sendable {
    struct LastRun: Codable, Hashable, Sendable {
        /// ISO time, UTC.
        var at: String
        /// Seconds.
        var took: Double
        var failed: Bool
        /// How many it did, when the task counts.
        var count: Int?
        /// It found nothing to do (an index still fresh, nothing new).
        var nothing: Bool
        /// Started from the app, not at night.
        var asked: Bool
        /// Done by day in the background, while nobody used the app.
        var idle: Bool?
        /// What it did, in words ("41 kopii, 14 detali"); nil when the task
        /// only counts.
        var summary: String?
    }

    struct Entry: Codable, Hashable, Sendable, Identifiable {
        var name: String
        var label: String
        /// Asks Claude (at the cost of the owner's key).
        var paid: Bool
        /// Its package (`Group.key`); nil from an older server.
        var group: String?
        /// The step of a work's way it belongs to (`Stage.key`); nil for
        /// what runs beside the way, and from an older server.
        var stage: String?
        var last: LastRun?

        var id: String { name }
    }

    /// A step every work goes through (Mateusz 2026-11-30: "ciąg logiczny
    /// prac"): its tasks, and how many works wait for it.
    struct Stage: Codable, Hashable, Sendable, Identifiable {
        struct Part: Codable, Hashable, Sendable, Identifiable {
            var key: String
            var label: String
            var waiting: Int

            var id: String { key }
        }

        var key: String
        var label: String
        var about: String
        /// Its tasks' names, in the night's order.
        var tasks: [String]
        /// Tasks that are no step of a work's way, listed with this one
        /// (the museums' indexes with the new works…); nil from a server
        /// that lists them apart.
        var beside: [String]?
        /// Works waiting for the step; nil while the server counts.
        var waiting: Int?
        var parts: [Part]?

        var id: String { key }
    }

    /// A package of tasks started at once (Mateusz 2026-11-11: "pakiety
    /// działań, np. związanych z duplikatami, utrzymaniem katalogu").
    struct Group: Codable, Hashable, Sendable, Identifiable {
        var key: String
        var label: String
        /// What its tasks do, in a sentence.
        var about: String
        /// Its tasks' names, in the night's order.
        var tasks: [String]

        var id: String { key }
    }

    struct Running: Codable, Hashable, Sendable {
        var tasks: [String]
        /// Started from the app; else the night's own run.
        var asked: Bool
        var startedAt: String
        var current: String?
        var done: [String]
        var stopping: Bool
        /// How long the whole way started from the app may take, in
        /// seconds (the time he chose); nil for anything else, and from an
        /// older server.
        var seconds: Double?
    }

    /// A length the whole way can be started for by day, and about how
    /// many new works the server takes in in that time (Mateusz 2026-12-01:
    /// "wskazując czas… i na tej podstawie dobrać ilość dzieł").
    struct Length: Codable, Hashable, Sendable, Identifiable {
        var seconds: Int
        var works: Int

        var id: Int { seconds }
    }

    var tasks: [Entry]
    /// The packages; nil or empty from an older server (one long list then).
    var groups: [Group]?
    /// The steps of a work's way, in order; nil from an older server.
    var stages: [Stage]?
    /// The tasks the last night did not get to.
    var left: [String]?
    /// The tasks that go on by day while nobody uses the app; nil from an
    /// older server (it works at night only).
    var background: [String]?
    var running: Running?
    /// "00:00", in the frame's time zone; the owner sets it (a night may go
    /// past midnight).
    var nightStart: String
    var nightEnd: String
    /// How long the new works have of the night set, minutes (the other
    /// tasks' parts grow and shrink with it too); nil from an older server.
    var catalogueMinutes: Int?
    /// The night last worked through ("2026-11-10").
    var lastNight: String?
    /// The lengths the whole way can be started for; nil from an older
    /// server (it runs it for two hours, most of them on new works).
    var lengths: [Length]?

    func label(_ name: String?) -> String? {
        guard let name else { return nil }
        return tasks.first { $0.name == name }?.label ?? name
    }

    /// `stage`'s tasks, in order.
    func entries(of stage: Stage) -> [Entry] {
        stage.tasks.compactMap { name in tasks.first { $0.name == name } }
    }

    /// What is listed with `stage` and is no step of a work's way.
    func beside(of stage: Stage) -> [Entry] {
        (stage.beside ?? []).compactMap { name in tasks.first { $0.name == name } }
    }

    /// `group`'s tasks, in order.
    func entries(of group: Group) -> [Entry] {
        group.tasks.compactMap { name in tasks.first { $0.name == name } }
    }
}

/// The night's hours the owner sets ("23:00", "06:00", the frame's time;
/// Mateusz 2026-12-09: "Dodaj w konfiguracji ustawienie okna (godzin)
/// nocy. Czas na zadania dziel proporcjonalnie.").
struct NightHours: Encodable, Sendable {
    var start: String
    var end: String
}

/// The night's tasks to start now; nil for all of them.
struct NightStart: Encodable, Sendable {
    var tasks: [String]?
    /// A step of a work's way instead: all its tasks.
    var stage: String?
    /// About how many new works to take in ("Nowe dzieła" started by day).
    var works: Int?
    /// How long the whole way may take: the server shares it among the
    /// steps and takes in as many new works as fit.
    var seconds: Int?
}

/// Which of its steps a work has behind it (`GET /api/library/items/{id}/way`,
/// the owner's): why a work has no cut or no text yet.
struct ItemWay: Codable, Hashable, Sendable {
    struct Step: Codable, Hashable, Sendable, Identifiable {
        var key: String
        var label: String
        /// "done", "waits" or "none" (not this work's step).
        var state: String
        /// What of the step it waits for ("Polski opis").
        var waits: [String]

        var id: String { key }
    }

    struct LeftOut: Codable, Hashable, Sendable {
        var why: String
        var label: String
    }

    var steps: [Step]
    /// The step it waits for; nil when it is through.
    var at: String?
    /// Why it goes no further (a spare copy, a detail, set aside).
    var leftOut: LeftOut?
    var done: Int
    var of: Int
}

/// Requests to each art source (Konfiguracja → Diagnostyka): today and over
/// the last `days` days, what the source turned away and what the server
/// held back itself (library/policy.py on the server). The sources most
/// asked come first; hosts of no source (`name` nil) last.
struct SourceRequests: Codable, Hashable, Sendable {
    struct Counts: Codable, Hashable, Sendable {
        var sent: Int
        /// Turned away by a bot wall (Cloudflare, Imperva).
        var walled: Int
        /// "Too many requests" (429).
        var throttled: Int
        /// 401, 403 or a server error (5xx).
        var failed: Int
        /// Not sent: the source was resting or its quota spent.
        var refused: Int
        var bytes: Int64

        /// What the source itself refused.
        var turnedAway: Int { walled + throttled + failed }
    }

    struct Quota: Codable, Hashable, Sendable {
        var spent: Int
        var of: Int
        /// The share the background may use; the rest is kept for the owner.
        var background: Int
        var hours: Double
    }

    struct Row: Codable, Hashable, Sendable, Identifiable {
        var name: String?
        var today: Counts
        var week: Counts
        var quota: Quota?
        /// Seconds until the source is asked again; 0 when it may be now.
        var resting: Double
        /// Requests sent by what they were for ("Szukaj", "Odkrywaj", "noc",
        /// "katalog"…), today and over the days; nil from an older server.
        var whyToday: [String: Int]?
        var whyWeek: [String: Int]?

        var id: String { name ?? "" }

        /// The few biggest askers, most first: today's when there are any.
        var askers: [(String, Int)] {
            let counts = (whyToday?.isEmpty == false ? whyToday : whyWeek) ?? [:]
            return counts.filter { $0.value > 0 }
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map { ($0.key, $0.value) }
        }
        var quiet: Bool { week.sent == 0 && week.refused == 0 && resting == 0 }
    }

    var days: Int
    var sources: [Row]
}

/// Updating the server from the app: only where the `frame updater` helper
/// runs next to it (Synology, deploy/synology/docker-compose.yml).
struct ServerUpdate: Codable, Hashable, Sendable {
    struct LastUpdate: Codable, Hashable, Sendable {
        var at: String
        var toVersion: String?
        var ok: Bool
        var error: String?
    }

    /// The running server.
    var version: String
    /// A Home Assistant add-on: HA updates it.
    var addon: Bool
    /// The helper answers; without it the app explains the one-time setup.
    var updater: Bool
    /// idle, checking, updating or failed.
    var state: String
    var updateAvailable: Bool
    var latestVersion: String?
    var latestRevision: String?
    var checkedAt: String?
    var error: String?
    var lastUpdate: LastUpdate?
    /// Asked for ("check" or "update"), not picked up by the helper yet.
    var pending: String?
    /// While updating: the version being replaced. The new server answers
    /// before the helper is done with it, so `version` is already the new
    /// one then (older servers leave it out).
    var updatingFrom: String?

    /// The helper is on it.
    var busy: Bool { pending != nil || state == "checking" || state == "updating" }

    /// A newer server than this one. Servers before 0.37.1 also offered the
    /// version they already ran after a rebuild in Container Manager between
    /// the helper's checks.
    var offersUpdate: Bool { updateAvailable && latestVersion != version }
}

/// One limit or both; the default value goes back to frame.env.
struct LibraryStorageUpdate: Encodable, Sendable {
    var catalogueMb: Int?
    var originalsMb: Int?
}

/// Claude (Anthropic's API) working for the library: keywords for what
/// pictures show and Polish texts. The key itself never comes back.
/// Konfiguracja's list: what its rows say of Claude and Gemini
/// (`GET /api/ai/summary`), without the whole view the pages ask for, which
/// goes through the catalogue (11–17 s on the NAS, 2026-11-30).
struct AiSummary: Codable, Hashable, Sendable {
    var keySet: Bool
    var spentUsd: Double
    var geminiKeySet: Bool?
    var geminiSpentUsd: Double?
    var reviewCount: Int?
    /// The task run from the app going now, in its words.
    var running: String?
}

extension AiSummary {
    init(_ ai: AiSettings) {
        self.init(
            keySet: ai.keySet,
            spentUsd: ai.spentUsd,
            geminiKeySet: ai.geminiKeySet,
            geminiSpentUsd: ai.geminiSpentUsd,
            reviewCount: ai.reviewCount,
            running: ai.leftoverState?.uses?.first(where: { $0.run?.running == true })?.label
        )
    }
}

struct AiSettings: Codable, Hashable, Sendable {
    struct Progress: Codable, Hashable, Sendable {
        /// Items with an up-to-date answer.
        var done: Int
        /// Items the server will still ask about in the background.
        var waiting: Int
        /// Refused or unreadable answers, not asked again.
        var refused: Int
        /// Questions in batches (the night's orders) not yet answered.
        var batchItems: Int
        var batchDone: Int
    }

    var keySet: Bool
    /// The key's last characters, to tell which one is saved.
    var keyTail: String?
    /// Saved in the app, not taken from frame.env or the add-on options.
    var keyFromApp: Bool
    var plText: Bool
    var keywordsArtworks: Bool
    var keywordsPhotos: Bool
    /// Discover's work of the day written by Claude; nil from older servers.
    var daily: Bool?
    /// Polish words typed in Szukaj translated for the museums abroad; nil
    /// from older servers.
    var searchWords: Bool?
    /// Discover's curator: two cards of "Dziś dla Ciebie"; nil from older servers.
    var curator: Bool?
    /// Copies and details the pictures could not tell apart, judged at
    /// night (Haiku, then Haiku as the critic); nil from older servers.
    var twinsJudge: Bool? = nil
    /// The catalogue's gatekeeper: pictures from Commons, Europeana, Openverse
    /// and WikiArt that are no artwork (Haiku and its critic, at night); nil
    /// from older servers.
    var gatekeeper: Bool? = nil
    /// Szukaj wyglądem (SigLIP on the server): how many works have their
    /// numbers (Konfiguracja → Diagnostyka). Nil from older servers.
    var looksDone: Int? = nil
    var looksTotal: Int? = nil
    /// The study's "Droga dzieła" (Haiku); nil from older servers.
    var journey: Bool? = nil
    /// Facts from the web woven into new studies (Sonnet with the web
    /// search); nil from older servers.
    var webFacts: Bool? = nil
    /// The study's "Jak powstawał" drawn by the image model; nil from
    /// older servers.
    var stages: Bool? = nil
    /// "Błękit pod werniksem": Haiku asked at night whether a green under
    /// yellowed varnish is a blue; nil from older servers.
    var varnishBlue: Bool? = nil
    /// Works on "Do sprawdzenia"; nil from older servers.
    var reviewCount: Int? = nil
    var monthlyLimitUsd: Double
    /// This month.
    var spentUsd: Double
    var keywordsProgress: Progress
    /// Nil until the server writes Polish texts.
    var plTextProgress: Progress?
    /// The Polish texts kept, looked over at a tap: here the curator's
    /// notes in the five old styles, rewritten 500 at a time; nil from older
    /// servers.
    var textReview: TextReview? = nil
    /// Why the server paused asking, if it did.
    var error: String?
    /// Google's key for the image model that draws the study sheets of the
    /// analyses of composition: whether the server has one, its last
    /// characters. Nil from servers before the drawn sheets.
    var geminiKeySet: Bool? = nil
    var geminiKeyTail: String? = nil
    /// "Arkusze kompozycji z modelu graficznego"; nil from older servers.
    var drawn: Bool? = nil
    /// About what one drawn sheet costs at once, and through Google's Batch.
    var drawnUsd: Double? = nil
    var drawnBatchUsd: Double? = nil
    /// The sheets of the studies saved before go through the Batch: how
    /// many still wait for it, and how many are in it now.
    var drawnWaiting: Int? = nil
    var drawnInBatch: Int? = nil
    /// Why no sheet is drawn now: "no_credit" (the key's prepaid credit is
    /// used up), "key_rejected", "limit" (the image model's month's).
    var geminiError: String? = nil
    /// The image model's own month (Konfiguracja → Gemini): its limit and
    /// what its answers cost so far, by what asked for them. Nil from
    /// servers that count it with Claude's.
    var geminiMonthlyLimitUsd: Double? = nil
    var geminiSpentUsd: Double? = nil
    var geminiSpentByKind: [String: Double]? = nil
    /// The image model's day's limit the server goes by (Mateusz
    /// 2026-12-09: "Limit w aplikacji daj dzienny") and what today cost so
    /// far (the server's day, UTC). Nil from older servers.
    var geminiDailyLimitUsd: Double? = nil
    var geminiSpentTodayUsd: Double? = nil
    /// The day of the month Claude's period begins on (the credit's
    /// renewal), and the period now as ISO dates. Nil from older servers.
    var periodDay: Int? = nil
    var periodStart: String? = nil
    var periodEnd: String? = nil
    /// "Resztka miesiąca na studia" (Mateusz 2026-11-13): the switch, the
    /// period's last days it works in, the reserve it leaves, and how it is
    /// getting on. Nil from older servers.
    var leftover: Bool? = nil
    var leftoverDays: Int? = nil
    var leftoverReserveUsd: Double? = nil
    var leftoverState: LeftoverState? = nil
    /// "Koszty" (Mateusz 2026-11-16: "podaj koszt dla każdej pozycji za
    /// ostatnie dni"): each thing's money over the last `costDays` days and
    /// the period so far, Claude's and Google's apart. Nil from older servers.
    var costDays: Int? = nil
    var claudeCosts: [AiCost]? = nil
    var geminiCosts: [AiCost]? = nil
}

/// One row of "Koszty": a thing the models do, in the owner's words; its key
/// is its switch's where it has one ("pl_text", "crops", "drawn"…).
struct AiCost: Codable, Hashable, Sendable, Identifiable {
    var key: String
    var label: String
    var daysUsd: Double
    var periodUsd: Double

    var id: String { key }
}

/// What the month's rest does: studies ordered at night in the period's
/// last days, then the catalogue's keywords and Polish texts.
struct LeftoverState: Codable, Hashable, Sendable {
    /// When studies may be ordered this period (ISO dates), and whether now.
    var opens: String
    var closes: String
    var open: Bool
    /// What the limit leaves above the reserve, less what is on its way.
    var freeUsd: Double
    /// What a study is reckoned to cost; measured on this server or not yet.
    var perStudyUsd: Double
    var measured: Bool
    /// This period's studies: ordered, on their way, made, failed.
    var ordered: Int
    var inFlight: Int
    var made: Int
    var failed: Int
    /// Works the curator found fit and did not choose, waiting for a study.
    var candidates: Int
    /// What the rest goes on, in the owner's order (Mateusz 2026-11-15,
    /// "Lista z kolejnością"). Nil from older servers.
    var uses: [LeftoverUse]? = nil
    /// What a run on demand may be given now: the limit less the reserve,
    /// the period's spending and what is ordered. Nil from older servers.
    var nowFreeUsd: Double? = nil
    /// Ordered and held by the runs going, not spent yet; what a task's
    /// amounts a night and a period may be set to. Nil from older servers.
    var plannedUsd: Double? = nil
    var nightUsdChoices: [Double]? = nil
    var periodUsdChoices: [Double]? = nil
}

/// One thing the month's rest may go on; the server pays them from the top
/// while the money lasts.
struct LeftoverUse: Codable, Hashable, Sendable, Identifiable {
    var key: String
    /// The catalogue's keywords or Polish texts: counted on a thread of their
    /// own, so a while without a count. Two tasks since 2026-11-17 (Mateusz:
    /// "czy to nie dwa, odrębne procesy?"); an older server's one is
    /// "descriptions".
    var isCatalogueText: Bool { ["keywords", "pl_text", "descriptions"].contains(key) }
    var label: String
    var about: String
    /// The owner's switch here, and whether the use's own switch (and what
    /// it needs) lets it run.
    var on: Bool
    var able: Bool
    /// How many wait for it (nil: more than tell), about what one costs and
    /// what all of them would; how many it may take a night.
    var waiting: Int?
    var eachUsd: Double
    var waitingUsd: Double?
    var aNight: Int?
    /// What it ordered this period, and about what it cost.
    var done: Int
    var doneUsd: Double
    /// What the owner may set `aNight` to (nil: fixed), and what a night
    /// takes of what waits and about for how much (Mateusz 2026-11-15: the
    /// whole catalogue's "824,84 USD" is no night's). Nil from older servers.
    var aNightOptions: [Int]? = nil
    var tonight: Int? = nil
    var tonightUsd: Double? = nil
    /// Run now for an amount, at the full price (Mateusz 2026-11-17, "na
    /// żądanie, w trybie zwykłym"): about what a work costs so (nil: it
    /// cannot be run now, or an older server), and the run going or the
    /// last one.
    var nowEachUsd: Double? = nil
    var run: OnDemandRun? = nil
    /// The owner's settings of it as a task (Mateusz 2026-11-17,
    /// "Zadania"): when it runs, the works a night he may choose, what a
    /// night and the period may spend on it (nil: no amount of its own), how
    /// it asks and how it may, and what it cost this period. Nil from older
    /// servers.
    var when: TaskWhen? = nil
    var aNightChoices: [Int]? = nil
    var nightUsd: Double? = nil
    var periodUsd: Double? = nil
    var mode: TaskMode? = nil
    var modes: [TaskMode]? = nil
    var periodSpentUsd: Double? = nil
    /// When it may run (nil: an older server, any): the night's small
    /// checks only every night or off (Mateusz 2026-11-17, the audit of
    /// Zadania).
    var whens: [TaskWhen]? = nil
    /// The night's tasks its "Uruchom teraz" starts when it has no run of
    /// its own on demand: through the Batch API, as at night.
    var nightTasks: [String]? = nil

    var id: String { key }
    /// A check of what comes in (the catalogue's tidying): nothing to count
    /// or spend of the month's rest.
    var isCheck: Bool { whens.map { !$0.contains(.rest) && aNight == nil } ?? false }
}

/// When a task of the month's rest runs.
enum TaskWhen: String, Codable, Hashable, Sendable, CaseIterable {
    /// In the period's last days, from what the limit leaves.
    case rest
    case night
    /// Only when the owner runs it ("Uruchom teraz").
    case demand
    case off
}

/// How a task asks: through the Batch API (half the price, within hours)
/// or now, at the full price.
enum TaskMode: String, Codable, Hashable, Sendable {
    case batch, normal
}

/// One task's change; 0 is "no limit of its own".
struct TaskUpdate: Encodable, Sendable {
    var when: TaskWhen? = nil
    var aNight: Int? = nil
    var nightUsd: Double? = nil
    var periodUsd: Double? = nil
    var mode: TaskMode? = nil
}

/// A use of the month's rest run now for the owner's amount: asked one work
/// after another at the full price until the amount is spent, nothing waits,
/// the limit (less its reserve) is reached or he stops it.
struct OnDemandRun: Codable, Hashable, Sendable {
    var label: String
    /// The amount given, and what it cost so far.
    var usd: Double
    var spentUsd: Double
    /// Works done; of them changed (described, cut); failed.
    var done: Int
    var changed: Int = 0
    var failed: Int = 0
    /// Works waiting when it began, and still to go (while it runs).
    var waiting: Int? = nil
    var left: Int? = nil
    var running: Bool
    var stopping: Bool = false
    /// When it began and ended (ISO), and why it ended, in Polish.
    var started: String? = nil
    var ended: String? = nil
    var why: String? = nil
    /// The night started it (the task's mode "Zwykły").
    var night: Bool? = nil
}

/// Only what is set changes.
/// The curator's notes kept in one of the five old styles, written anew in
/// the new forms a random 500 at a tap (Mateusz 2026-11-26: "przywróć
/// przycisk. Ale jako losowe partie po 500"), through Claude's Batch.
struct TextReview: Codable, Hashable, Sendable {
    /// Notes still in the old styles; how many one tap takes, about what it costs.
    var oldForm: Int = 0
    var rewriteBatch: Int = 0
    var rewriteUsd: Double = 0
    /// An order is under way, and the notes being written in it.
    var running: Bool = false
    var writing: Int = 0
    /// Notes written anew so far.
    var written: Int = 0
}

struct AiSettingsUpdate: Encodable, Sendable {
    var plText: Bool?
    var keywordsArtworks: Bool?
    var keywordsPhotos: Bool?
    var daily: Bool?
    var searchWords: Bool?
    var curator: Bool?
    var twinsJudge: Bool?
    var gatekeeper: Bool?
    var journey: Bool?
    var webFacts: Bool?
    var stages: Bool?
    var varnishBlue: Bool?
    var monthlyLimitUsd: Double?
    var drawn: Bool?
    var geminiMonthlyLimitUsd: Double?
    var geminiDailyLimitUsd: Double?
    var periodDay: Int?
    var leftover: Bool?
    var leftoverDays: Int?
    var leftoverReserveUsd: Double?
    /// The uses of the month's rest in the owner's order, and those off.
    var leftoverOrder: [String]?
    var leftoverOff: [String]?
    /// The catalogue's keywords and Polish texts a night at most, works.
    var leftoverTextsANight: Int?
}

/// `GET /api/ai/review`: "Do sprawdzenia", what the gatekeeper set aside and
/// what the night audit found, newest first.
/// "Popraw opis": the Polish texts mended where the audit's remark says,
/// shown before they are kept.
struct PolishDraft: Codable, Hashable, Sendable {
    /// The text on the frame (whole sentences that fit) and the card's.
    var frame: String
    var full: String
}

struct AiReview: Codable, Hashable, Sendable {
    struct Problem: Codable, Hashable, Sendable {
        /// title | artist | date | polish | picture
        var field: String
        /// Its Polish name ("Tytuł").
        var name: String
        var problem: String
        /// For a title, a maker or a date: the corrected value ("Popraw na…");
        /// "" until the audit or "suggest" gave one, nil from an older server.
        var fix: String? = nil
        /// For a title: the corrected Polish title.
        var fixPl: String? = nil

        /// Mended with a value ("Popraw").
        var valued: Bool { ["title", "artist", "date"].contains(field) }
        var proposal: String? { fix.flatMap { $0.isEmpty ? nil : $0 } }
    }

    struct Entry: Codable, Hashable, Sendable, Identifiable {
        var item: ItemSummary
        var at: String
        /// "gatekeeper" or "audit".
        var by: String
        var seenAs: String = ""
        /// What the gatekeeper saw it as, in Polish.
        var seenAsName: String = ""
        var why: String = ""
        var problems: [Problem] = []

        var id: String { by + ":" + item.id }
    }

    var setAside: [Entry]
    var findings: [Entry]

    var isEmpty: Bool { setAside.isEmpty && findings.isEmpty }
}

/// `GET /api/looks`: whether Szukaj may offer searching by how works look
/// (Google's key and the switch: `enabled`; works with their numbers:
/// `ready`).
struct LooksStatus: Codable, Hashable, Sendable {
    var enabled: Bool
    var ready: Bool
    var done: Int
    var total: Int
}

/// Works found by how they look (words, a photograph, a work), nearest
/// first, with how near each is (0-1).
struct LooksAnswer: Codable, Hashable, Sendable {
    var items: [ItemSummary]
    var scores: [Double]
    /// On a work's looks: how many of them Szukaj's "Podobne do" shows,
    /// what "Szukaj podobnych" counts (nil from an older server).
    var alike: Int?
}

/// `POST /api/looks/photo`: the key a photograph searched is asked by,
/// as `PlaylistRules.like` ("photo:…").
struct LooksPhoto: Codable, Hashable, Sendable {
    var key: String
}

struct AiKeyUpdate: Encodable, Sendable {
    var key: String
}

/// A source's key or token (Konfiguracja → Źródła dzieł). The server checks
/// it with the source before keeping it and sends back only its last characters.
struct SourceKey: Codable, Hashable, Sendable, Identifiable {
    var source: String
    var name: String
    /// What the source brings and what happens without a key.
    var about: String
    /// Where a free key is made.
    var signup: String
    var keySet: Bool
    var keyTail: String?
    /// Saved in the app, not taken from frame.env.
    var keyFromApp: Bool

    var id: String { source }
}

/// The household's Tailscale auth key (`/api/tailnet`): the whole key for the
/// phone to join the tailnet with, its last characters for Konfiguracja.
struct TailnetKey: Codable, Hashable, Sendable {
    var keySet: Bool
    var keyTail: String?
    var key: String?
    var savedAt: String?
    /// The server's address in the tailnet, found by the owner's phone
    /// (`AppModel.placeServer`); nil on older servers and until then.
    var address: String?
}

/// Konfiguracja → "Restauracja dzieła": the favourites under 1600 px the
/// server's own model would draw again (`items`, for nothing since
/// 2026-11-26: `usd` 0), those waiting, and the works drawn so far.
struct RestorerState: Codable, Hashable, Sendable {
    var enabled: Bool
    var items: Int
    var usd: Double
    var waiting: Int
    var restored: Int
    /// "Restaurator Pro" can draw (Google's key in Konfiguracja); nil from
    /// a server before it.
    var pro: Bool? = nil
}

/// A work ordered of "Restaurator Pro" (server `ProOrder`): sent now (false:
/// it waits already), and how many more may be ordered today (nil: no limit).
/// What the "Namaluj" sheet offers for a photo (Mateusz 2026-12-15): three
/// works like it and three of other, characteristic manners (named in
/// `manners`); whether Google's key is there, about what one painting
/// costs and what is left of the image model's day (USD).
struct PaintStyles: Codable, Hashable, Sendable {
    var enabled: Bool
    var usd: Double
    var left: Double
    var alike: [ItemSummary]
    var other: [ItemSummary]
    var manners: [String]
    /// Photos this person may still have painted today (nil: no limit).
    var paintsLeft: Int? = nil
    /// Where each of `other` is looked at closer on its tile (x, y, as
    /// fractions of the square).
    var focus: [[Double]]? = nil
}

struct ProOrder: Codable, Hashable, Sendable {
    var sent: Bool
    var left: Int?
}

struct PanelConfigUpdate: Encodable, Sendable {
    var host: String?
    /// Left out keeps the PIN on the server, "" removes it.
    var pin: String?
    var port: Int

    /// The host is always written (null clears it); the PIN only when typed.
    /// No MAC: the server takes the frame's own Wi-Fi one.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(host, forKey: .host)
        try container.encodeIfPresent(pin, forKey: .pin)
        try container.encode(port, forKey: .port)
    }

    private enum CodingKeys: String, CodingKey { case host, pin, port }
}

/// The EM32DX's screen: 2560×1440 pixels at a 0.272 mm pitch. A
/// passe-partout's width is stored as a share of the short side.
enum Panel {
    static let shortSideMillimetres = 1440 * 0.272  // 391.68

    static func millimetres(_ margin: Double) -> Double { margin * shortSideMillimetres }

    static func margin(mm: Double) -> Double { mm / shortSideMillimetres }

    /// "Opis": the one margin round its text and close-ups, never the
    /// owner's to change (server: layout.DESCRIPTION_MARGIN).
    static let descriptionMillimetres = 13.0
    static let descriptionMargin = margin(mm: descriptionMillimetres)

    /// Photos: the passe-partout they start with, and Multi's narrowest
    /// (server: schedule.Settings.photo, grids.MIN_MARGIN).
    static let photoMillimetres = 10.0
    static let photoMargin = margin(mm: photoMillimetres)
}

/// The same checks the server makes, to point at a typo before saving.
enum PanelAddress {
    /// A bare address: "http://203.0.113.152/" becomes 203.0.113.152; nil if it cannot be one.
    static func host(_ text: String) -> String? {
        var host = text.trimmingCharacters(in: .whitespaces)
        if let scheme = host.range(of: "://") { host = String(host[scheme.upperBound...]) }
        host = String(host.prefix { $0 != "/" })
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        guard host.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return host
    }
}

struct ServerStatus: Codable, Hashable, Sendable {
    var version: String
    var uptimeS: Int
    var libraryCount: Int
    var playlists: Int
    var jobsRunning: Int
    var palette: String
}

struct StatusView: Codable, Sendable {
    var device: DeviceStatus
    var server: ServerStatus
}

struct Presentation: Codable, Hashable, Sendable {
    var preset: String
    var fit: String  // "fit" | "fill" | "description"; photos: "fit" | "fill" | "multi"
    var mat: String = "white"  // "white" | "cream" | "grey" | "black" | "picture" | "picture_dark"
    var margin: Double
    var label: Bool
    /// "multi": photos on one board (2–8), or a random number each time,
    /// and the grid's letter (MultiGrid.all) or "auto" (by the photos' shapes).
    var multiCount: Int = 4
    var multiRandom: Bool = false
    var multiGrid: String = "auto"

    var key: String { "\(preset),\(fit),\(mat),\(margin),\(label),\(multiCount),\(multiRandom),\(multiGrid)" }

    init(preset: String, fit: String, mat: String = "white", margin: Double, label: Bool) {
        self.preset = preset
        self.fit = fit
        self.mat = mat
        self.margin = margin
        self.label = label
    }

    private enum CodingKeys: String, CodingKey {
        case preset, fit, mat, margin, label, multiCount, multiRandom, multiGrid
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preset = try c.decode(String.self, forKey: .preset)
        fit = try c.decode(String.self, forKey: .fit)
        mat = try c.decodeIfPresent(String.self, forKey: .mat) ?? "white"  // older servers
        margin = try c.decode(Double.self, forKey: .margin)
        label = try c.decode(Bool.self, forKey: .label)
        multiCount = try c.decodeIfPresent(Int.self, forKey: .multiCount) ?? 4
        multiRandom = try c.decodeIfPresent(Bool.self, forKey: .multiRandom) ?? false
        multiGrid = try c.decodeIfPresent(String.self, forKey: .multiGrid) ?? "auto"
    }
}

/// How a photo sent once ("Zdjęcie na ramkę") is shown, in place of the
/// settings' presentation for photos; its style is always automatic.
struct Look: Codable, Hashable, Sendable {
    var fit = "fill"  // "fill" | "fit" (in a passe-partout)
    var mat = "white"
    var margin = 0.05

    var key: String { "\(fit),\(mat),\(margin)" }

    /// To start with: the settings' presentation for photos, or the whole
    /// frame where that is several photos to a board.
    init(_ photo: Presentation) {
        fit = photo.fit == "fit" ? "fit" : "fill"
        mat = photo.mat
        margin = max(photo.margin, Panel.photoMargin)
    }
}

extension Presentation {
    /// This presentation for photos as a photo sent once with `look` gets it.
    func with(_ look: Look) -> Presentation {
        var presentation = self
        presentation.preset = "auto"
        presentation.fit = look.fit
        presentation.mat = look.mat
        presentation.margin = look.margin
        presentation.label = false
        return presentation
    }
}

struct FrameSettings: Codable, Hashable, Sendable {
    /// The playlist the frame plays (an album playlist shows its photos); nil: Suggestions.
    var playlistId: Int?
    /// Times of day ("HH:MM") the picture changes at, the same on the
    /// charger and on battery; every day or every 2nd/3rd day.
    var changeTimes: [String]
    var changeEveryDays: Int
    /// Quiet hours run from here until the next change time (the morning one).
    var quietStart: String?
    var shuffle: Bool
    var avoidRepeatDays: Int
    var orientation: String  // "landscape" | "portrait"
    var rotation: Int
    var art: Presentation
    var photo: Presentation
    var timezone: String
    var statusPollMinutes: Int
    /// Only seen at home: also freely licensed works, works still in
    /// copyright that their collections publish, and WikiArt. (The test
    /// switches WikiArt and "Bez limitu 70 lat" went into it in 1.111.0.)
    var privateUse: Bool? = nil
    /// Collections of everyone's pictures turned off in Konfiguracja →
    /// Źródła dzieł ("wmc", "europeana", "openverse", "wikiart"); nil: a
    /// server before 1.124.
    var sourcesOff: [String]? = nil
    /// The frame's name in the app; nil: the name the panel reports.
    var name: String? = nil
    /// "online" or "economy" ("Oszczędny": on battery the frame sleeps with
    /// the Wi-Fi off between its own wakes); nil: a server before it.
    var powerMode: String? = nil
    /// Economy: also wake every so many hours after each change until the
    /// next one, to show what was sent from the app; 0: only at the changes.
    var checkEveryHours: Int? = nil
    /// Economy: no checks from here until `checkQuietEnd` (the changes still
    /// wake the frame); nil: checks all night too.
    var checkQuietStart: String? = nil
    /// nil: a server before economy quiet hours.
    var checkQuietEnd: String? = nil
    /// The photos Prezentacja tries Multi grids on (at most eight, in the
    /// order chosen); nil or empty: those that would join the one previewed.
    var multiPhotos: [String]? = nil
    /// What the frame looks like in the app (`FrameMoulding`); nil: a
    /// server before it. Never part of `presentationKey`: the picture on
    /// the frame is the same.
    var moulding: String? = nil

    var isEconomy: Bool { powerMode == "economy" }

    /// Changes whenever the way pictures are framed on the panel changes;
    /// used to refresh cached "on the frame" previews.
    var presentationKey: String {
        [orientation, String(rotation), art.key, photo.key].joined(separator: "|")
    }

    /// Changes when the screen is turned; only then the server redraws the
    /// picture on the frame. A new presentation waits for the next picture.
    var screenKey: String { [orientation, String(rotation)].joined(separator: "|") }

    static let defaults = FrameSettings(
        playlistId: nil, changeTimes: ["07:00"], changeEveryDays: 1,
        quietStart: "22:00", shuffle: true, avoidRepeatDays: 14,
        orientation: "landscape", rotation: 90,
        art: Presentation(preset: "auto", fit: "fit", margin: 0.05, label: false),
        photo: Presentation(preset: "auto", fit: "fill", margin: Panel.photoMargin, label: false),
        timezone: "Europe/Warsaw", statusPollMinutes: 15, powerMode: "online", checkEveryHours: 0,
        checkQuietStart: "22:00", checkQuietEnd: "07:00", moulding: "white"
    )
}

extension FrameSettings {
    /// These settings, an edit of `base`, made on `current` instead: what
    /// the edit did not touch follows `current`. A draft opened before a
    /// playlist was presented elsewhere must not bring the old one back.
    func rebased(from base: FrameSettings, onto current: FrameSettings) -> FrameSettings {
        var out = self
        func follow<T: Equatable>(_ field: WritableKeyPath<FrameSettings, T>) {
            if self[keyPath: field] == base[keyPath: field] { out[keyPath: field] = current[keyPath: field] }
        }
        follow(\.playlistId)
        follow(\.changeTimes)
        follow(\.changeEveryDays)
        follow(\.quietStart)
        follow(\.shuffle)
        follow(\.avoidRepeatDays)
        follow(\.orientation)
        follow(\.rotation)
        follow(\.art)
        follow(\.photo)
        follow(\.timezone)
        follow(\.statusPollMinutes)
        follow(\.privateUse)
        follow(\.sourcesOff)
        follow(\.name)
        follow(\.powerMode)
        follow(\.checkEveryHours)
        follow(\.checkQuietStart)
        follow(\.checkQuietEnd)
        follow(\.multiPhotos)
        follow(\.moulding)
        return out
    }
}

extension FrameSettings {
    private enum CodingKeys: String, CodingKey {
        case playlistId, changeTimes, changeEveryDays, quietStart, shuffle, avoidRepeatDays
        case orientation, rotation, art, photo, timezone, statusPollMinutes, privateUse, name
        case sourcesOff
        case powerMode, checkEveryHours, checkQuietStart, checkQuietEnd
        case multiPhotos, moulding
        case quietEnd  // older servers: decoded only
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playlistId = try c.decodeIfPresent(Int.self, forKey: .playlistId)
        // Older servers have intervals instead: their changes start at the end of quiet hours.
        let quietEnd = try c.decodeIfPresent(String.self, forKey: .quietEnd)
        changeTimes = try c.decodeIfPresent([String].self, forKey: .changeTimes) ?? [quietEnd ?? "07:00"]
        changeEveryDays = try c.decodeIfPresent(Int.self, forKey: .changeEveryDays) ?? 1
        quietStart = try c.decodeIfPresent(String.self, forKey: .quietStart)
        shuffle = try c.decode(Bool.self, forKey: .shuffle)
        avoidRepeatDays = try c.decode(Int.self, forKey: .avoidRepeatDays)
        orientation = try c.decode(String.self, forKey: .orientation)
        rotation = try c.decode(Int.self, forKey: .rotation)
        art = try c.decode(Presentation.self, forKey: .art)
        photo = try c.decode(Presentation.self, forKey: .photo)
        timezone = try c.decode(String.self, forKey: .timezone)
        statusPollMinutes = try c.decode(Int.self, forKey: .statusPollMinutes)
        privateUse = try c.decodeIfPresent(Bool.self, forKey: .privateUse)
        sourcesOff = try c.decodeIfPresent([String].self, forKey: .sourcesOff)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        powerMode = try c.decodeIfPresent(String.self, forKey: .powerMode)
        checkEveryHours = try c.decodeIfPresent(Int.self, forKey: .checkEveryHours)
        checkQuietStart = try c.decodeIfPresent(String.self, forKey: .checkQuietStart)
        checkQuietEnd = try c.decodeIfPresent(String.self, forKey: .checkQuietEnd)
        multiPhotos = try c.decodeIfPresent([String].self, forKey: .multiPhotos)
        moulding = try c.decodeIfPresent(String.self, forKey: .moulding)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(playlistId, forKey: .playlistId)
        try c.encode(changeTimes, forKey: .changeTimes)
        try c.encode(changeEveryDays, forKey: .changeEveryDays)
        try c.encode(quietStart, forKey: .quietStart)  // null turns quiet hours off
        try c.encode(shuffle, forKey: .shuffle)
        try c.encode(avoidRepeatDays, forKey: .avoidRepeatDays)
        try c.encode(orientation, forKey: .orientation)
        try c.encode(rotation, forKey: .rotation)
        try c.encode(art, forKey: .art)
        try c.encode(photo, forKey: .photo)
        try c.encode(timezone, forKey: .timezone)
        try c.encode(statusPollMinutes, forKey: .statusPollMinutes)
        try c.encodeIfPresent(privateUse, forKey: .privateUse)
        try c.encodeIfPresent(sourcesOff, forKey: .sourcesOff)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(powerMode, forKey: .powerMode)
        try c.encodeIfPresent(checkEveryHours, forKey: .checkEveryHours)
        if let end = checkQuietEnd {
            try c.encode(checkQuietStart, forKey: .checkQuietStart)  // null: checks all night
            try c.encode(end, forKey: .checkQuietEnd)
        }
        try c.encodeIfPresent(multiPhotos, forKey: .multiPhotos)
        try c.encodeIfPresent(moulding, forKey: .moulding)
    }

    /// Economy: the short wakes between the changes, every `checkEveryHours`
    /// from midnight (0:00, 4:00, 8:00, …), but not at a change time nor in
    /// `checkQuiet`, as minutes after midnight. As the server counts them
    /// (`schedule.check_times`).
    var checkMinutes: [Int] {
        guard isEconomy, let every = checkEveryHours, every > 0 else { return [] }
        let changes = Set(changeMinutes)
        return stride(from: 0, to: 24 * 60, by: every * 60)
            .filter { !changes.contains($0) && !inCheckQuiet($0) }
    }

    /// Economy: when there are no checks, in minutes after midnight (`end`
    /// may be before `start`: across midnight).
    var checkQuiet: (start: Int, end: Int)? {
        guard let start = checkQuietStart.flatMap(Self.minutes),
              let end = Self.minutes(checkQuietEnd ?? "07:00"), start != end else { return nil }
        return (start, end)
    }

    private func inCheckQuiet(_ minutes: Int) -> Bool {
        guard let quiet = checkQuiet else { return false }
        return quiet.start < quiet.end
            ? (quiet.start ..< quiet.end).contains(minutes)
            : minutes >= quiet.start || minutes < quiet.end
    }

    private static func minutes(_ hhmm: String) -> Int? {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
    }

    /// The change times as minutes after midnight, sorted.
    var changeMinutes: [Int] {
        Array(Set(changeTimes.compactMap(Self.minutes))).sorted()
    }

    /// When quiet hours end: the first change time after their start.
    var quietEnd: String? {
        guard let start = quietStart, let first = changeTimes.sorted().first else { return nil }
        let end = changeTimes.sorted().first { $0 > start } ?? first
        return end == start ? nil : end
    }
}

struct Museum: Codable, Hashable, Sendable, Identifiable {
    let key: String
    let name: String
    var id: String { key }
}

/// A work's fragments (`GET /api/library/items/<id>/fragments`): the work a
/// fragment is part of (on a fragment's card), and all of that work's
/// fragments in order; none for most works.
struct FragmentsView: Codable, Hashable, Sendable {
    var whole: RemoteItem?
    var fragments: [RemoteItem]
    /// Where fragments lie on the whole, when that is known (a Commons tile
    /// set): the full-screen viewer lays them on it while zooming. Absent
    /// from older servers.
    var places: [FragmentPlace]? = nil

    /// A Commons tile set laid on the work in full screen ("Pod lupą"):
    /// its tiles are not listed as "Fragmenty" (Mateusz 2026-11-10).
    var tiled: Bool { places?.isEmpty == false }
}

/// A work's details (`GET /api/library/items/<id>/details`; Mateusz
/// 2026-11-11): pictures of a part of it the server keeps apart from the
/// catalogue as copies; on a detail's card, the work it is a detail of.
/// None for most works.
struct DetailsView: Codable, Hashable, Sendable {
    var whole: RemoteItem?
    var details: [RemoteItem]
}

/// A fragment's place on its whole work: left, top, width and height as
/// fractions of the whole's.
struct FragmentPlace: Codable, Hashable, Sendable {
    var id: String
    var x: Double
    var y: Double
    var w: Double
    var h: Double

    var unit: CGRect { CGRect(x: x, y: y, width: w, height: h) }
}

/// A work of the owner's own at the size his photograph has it
/// (`GET /api/library/items/<id>/fine`; Mateusz 2026-11-16: "zdecydowanie
/// wyższą jakość niż 4000px"): tiles the full-screen viewer lays on the
/// original while zooming in. No tiles: the original is all there is.
struct FineView: Codable, Hashable, Sendable {
    var width = 0
    var height = 0
    /// Changes when the tiles do (another photograph, another cut).
    var stamp = ""
    var tiles: [Tile] = []

    struct Tile: Codable, Hashable, Sendable {
        var id: String
        var x: Double
        var y: Double
        var w: Double
        var h: Double
        /// How wide the tile's picture is.
        var pixels: Int

        var unit: CGRect { CGRect(x: x, y: y, width: w, height: h) }
    }
}

struct RemoteItem: Codable, Hashable, Sendable, Identifiable {
    var item: Item
    var inLibrary: Bool
    /// What copies of one work from several sources share (artist's surname
    /// and title); empty when the server can't tell.
    var work: String? = nil
    /// The library's copy of the work, when this one is from a more
    /// reliable source (the catalogue shows that copy already).
    var twin: String? = nil
    /// In a search's later answers: the worse copy, come before, that this
    /// one takes the place of.
    var replaces: String? = nil
    /// Width / height, also when the museum gives no size (the server
    /// measures the thumbnail); nil when not known yet.
    var aspect: Double? = nil
    /// Its picture can be looked at far closer, in tiles ("Pod lupą").
    var zoom: Bool? = nil
    /// `ItemSummary.lowSide`.
    var lowSide: Int? = nil
    /// `ItemSummary.restored`: the library's copy was drawn again.
    var restored: Bool? = nil
    /// The work's Polish title, once its Polish texts are written: the
    /// tile shows it in place of the museum's (Mateusz 2026-11-22).
    var titlePl: String? = nil
    var id: String { item.id }

    /// The tile's summary, with the measured shape: without it every work
    /// of a museum that gives no size would come as landscape.
    var summary: ItemSummary {
        var summary = item.summary
        summary.aspect = aspect
        summary.zoom = zoom
        summary.lowSide = lowSide
        if restored == true { summary.restored = true }
        if let titlePl, !titlePl.isEmpty { summary.titlePl = titlePl }
        return summary
    }

    /// The same work, maybe from another source (copies' years differ by
    /// two at most).
    func isSameWork(as other: RemoteItem) -> Bool {
        if id == other.id { return true }
        guard let work, !work.isEmpty, work == other.work, item.source != other.item.source else {
            return false
        }
        if let year = item.year, let otherYear = other.item.year { return abs(year - otherYear) <= 2 }
        return true
    }

    /// Always the server's copy, also of a work the catalogue does not hold:
    /// the server downloads each thumbnail once, at the museum's pace, and
    /// keeps it. Straight from the museum, the phone at home asked from the
    /// server's own address, a grid's worth at once and uncounted, which is
    /// what the museums' bot walls turn away (2026-11-07).
    var thumb: ImageRef { .thumb(id) }

    /// The thumbnail as a cover tile shows it: the work without the paper
    /// or mount around it (Mateusz 2026-11-12: Goya's etchings were a
    /// small plate on a wide sheet and looked like errors).
    var tile: ImageRef { .tile(id) }

    /// No other address to try: the server's copy is the only one.
    var thumbFallback: ImageRef? { nil }
}

extension Array where Element == RemoteItem {
    /// These and the works of the next page not here yet: the server leaves
    /// copies out within a page, this across pages. A better copy takes the
    /// place of the one it `replaces`.
    func adding(_ more: [RemoteItem]) -> [RemoteItem] {
        var result = self
        for candidate in more {
            if let old = candidate.replaces, let index = result.firstIndex(where: { $0.id == old }) {
                if !result.contains(where: { $0.id == candidate.id }) { result[index] = candidate }
            } else if !result.contains(where: { $0.isSameWork(as: candidate) }) {
                result.append(candidate)
            }
        }
        return result
    }
}

/// A row of Discover, `GET /api/suggestions`.
/// `GET /api/suggestions/day`: Propozycje dnia, the first works of each card
/// of "Dziś dla Ciebie" in fours, as the frame shows them.
struct DayPicks: Codable, Hashable, Sendable {
    let day: String
    /// The cards they come from, in the order of "Dziś dla Ciebie".
    let cards: [ArtTheme]
    let items: [RemoteItem]

    /// One work of each of the first four fours: the cover shows four cards.
    var cover: [RemoteItem] {
        let firsts = stride(from: 0, to: items.count, by: 4).prefix(4).map { items[$0] }
        return firsts.count == 4 ? firsts : Array(items.prefix(4))
    }

    /// The works four by four, as they come.
    var fours: [[RemoteItem]] {
        stride(from: 0, to: items.count, by: 4).map { Array(items[$0 ..< min($0 + 4, items.count)]) }
    }
}

struct SuggestionRow: Codable, Hashable, Sendable, Identifiable {
    let key: String  // "for-you" | "like:<theme>" | "theme"
    let title: String
    var subtitle: String
    /// The theme to browse further (the theme of the day).
    var theme: String?
    var items: [RemoteItem]
    /// Of `items`, the works for its card's cover (the theme of the day in
    /// "Dziś dla Ciebie"), picked by the server as a theme's cover is:
    /// paintings first. Nil from older servers and for other rows.
    var cover: [String]?
    var id: String { key }
}

/// Discover's work of the day, `GET /api/daily`: the tile at the top of
/// Propozycje and its own page, written by Claude once a day (without a key
/// only what the museum says).
struct DailyWork: Codable, Hashable, Sendable {
    /// A place on the picture: fractions of its width and height.
    struct Spot: Codable, Hashable, Sendable {
        var x: Double
        var y: Double
    }

    struct Point: Codable, Hashable, Sendable {
        var x: Double
        var y: Double
        var title: String
        var text: String
    }

    struct Line: Codable, Hashable, Sendable {
        var label: String
        var points: [Spot]
    }

    /// A pencil mark on the picture with its label around it. Shapes:
    /// arrow and line (a path), loop (centre and a corner of the box it
    /// fits), triangle (three corners), rect (two opposite corners),
    /// underline (start and end, drawn as a wave).
    struct Mark: Codable, Hashable, Sendable {
        var shape: String
        var points: [Spot]
        var title: String
        var text: String
    }

    /// One stroke of the pen sketch on a take's study sheet: a line through
    /// its points (fractions of the take's field), bent smoothly or, when
    /// `sharp`, straight from point to point; `closed` back to its start.
    /// The server draws it into the sheet; the app follows it to lay the
    /// pen's layer down as if drawn before the reader (`SheetLayers`).
    struct Stroke: Codable, Hashable, Sendable {
        var points: [Spot]
        var sharp: Bool? = nil
        var closed: Bool? = nil
    }

    /// The take on the composition ("Analiza kompozycji"; older servers sent
    /// "Geometria" and "Geometria detali"): its marks and a grid under them
    /// ("none", "golden", "thirds", "halves", "3x2", "2x3").
    struct Take: Codable, Hashable, Sendable {
        var title: String
        var grid: String
        var text: String
        var marks: [Mark]
        /// The sheet's pen sketch (nil from servers before the sheet).
        var sketch: [Stroke]? = nil
        /// The picture's own field on a reproduction with margins (a print
        /// on its paper): the sheet shows only it, the grid divides it. The
        /// marks stay fractions of the whole reproduction. Nil: the whole
        /// picture, and from servers before the study sheet.
        var field: Field? = nil

        /// A box on the reproduction, fractions from its top left.
        struct Field: Codable, Hashable, Sendable {
            var x: Double
            var y: Double
            var w: Double
            var h: Double

            static let whole = Field(x: 0, y: 0, w: 1, h: 1)

            /// A place on the whole reproduction, as a fraction of the field.
            func inside(_ spot: Spot) -> Spot {
                Spot(x: w > 0 ? (spot.x - x) / w : spot.x, y: h > 0 ? (spot.y - y) / h : spot.y)
            }
        }

        /// The field the sheet shows: the one given when it is a real part
        /// of the picture, else all of it.
        var shownField: Field {
            guard let field, field.w > 0.05, field.h > 0.05,
                  field.x >= 0, field.y >= 0, field.x + field.w <= 1.001, field.y + field.h <= 1.001
            else { return .whole }
            return field
        }

        /// The marks as fractions of the field, as the sheet draws them.
        var marksInField: [Mark] {
            let field = shownField
            guard field != .whole else { return marks }
            return marks.map { mark in
                var moved = mark
                moved.points = mark.points.map(field.inside)
                return moved
            }
        }
    }

    struct Composition: Codable, Hashable, Sendable {
        /// Nil from 0.42 servers, which send only the points and lines.
        var views: [Take]?
        var points: [Point]
        var lines: [Line]

        /// The takes, or the old points and lines as one: a loop around
        /// each point and the lines unlabelled.
        var takes: [Take] {
            if let views, !views.isEmpty { return views }
            guard !points.isEmpty else { return [] }
            let loops = points.map { point in
                Mark(shape: "loop", points: [Spot(x: point.x, y: point.y), Spot(x: point.x + 0.05, y: point.y + 0.04)], title: point.title, text: point.text)
            }
            let paths = lines.map { Mark(shape: "line", points: $0.points, title: "", text: "") }
            return [Take(title: "Spojrzenie", grid: "none", text: "", marks: loops + paths)]
        }
    }

    struct Similar: Codable, Hashable, Sendable {
        var item: RemoteItem
        var why: String
    }

    /// A fragment worth a close look ("Detale"): a box on the picture
    /// (fractions, from the top left) and its cut from the original.
    struct Detail: Codable, Hashable, Sendable {
        var title: String
        var text: String
        var x: Double
        var y: Double
        var w: Double
        var h: Double
        /// Server path of the cut.
        var image: String
    }

    /// A later work, artist or movement that drew on this one.
    struct Legacy: Codable, Hashable, Sendable {
        var year: String
        var who: String
        var title: String
        var text: String
        var quote: String
        /// A copy of the later work: the catalogue's, else a museum's.
        var item: RemoteItem?
    }

    struct Brief: Codable, Hashable, Sendable {
        var day: String
        var item: RemoteItem
        var title: String
    }

    /// A moment of the artist's life, on the line under their name.
    struct Milestone: Codable, Hashable, Sendable {
        var year: Int
        var text: String
    }

    /// A paint the work is made with, as its sources name it or the likely one.
    struct Pigment: Codable, Hashable, Sendable {
        var name: String
        var hex: String
        var `where`: String
        var text: String
        /// Named by the sources; false: the likely paint for one of the
        /// picture's colours (server 1.85); nil from a server before.
        var sure: Bool? = nil
    }

    /// A take's study sheet as an image model drew it: the work as a study
    /// in watercolour and pen on the light page's paper, and over it the
    /// analysis's marks, each drawn by the model with a coloured pencil of
    /// its own and sent as a layer of its own (Mateusz 2026-11-12 21:59:
    /// "świetnie wyglądają kolorowe linie i bardzo poprawiają czytelność!
    /// Absolutnie muszą zostać i będziemy je stosować w aplikacji").
    struct Drawn: Codable, Hashable, Sendable {
        /// Where a number stands (fractions of the field).
        struct Number: Codable, Hashable, Sendable {
            var x: Double
            var y: Double
        }

        /// One of the take's marks as the model drew it.
        struct Pencilled: Codable, Hashable, Sendable {
            /// Which of the take's marks it is (its place among them).
            var mark: Int
            /// Server path of its line alone (a picture the field's size,
            /// clear but for the pencil); "" when the model left the mark
            /// out: the app draws it itself, in the mark's colour.
            var layer: String
            /// "#rrggbb": the line's colour, its number's and its note's.
            var colour: String
            /// Where its number stands on its line: once, or at each ring
            /// of an echo, at the first and the last beat of a rhythm.
            var numbers: [Number]
        }

        /// Server path of the study, with the page's margin on each side
        /// of the field (`bleed` of the field's width), where one wash
        /// and one line run out.
        var sheet: String
        var bleed: Double
        /// The field's width over its height.
        var aspect: Double
        var marks: [Pencilled]
    }

    /// One of the analyses of the composition the page has had (server
    /// 1.88): the owner picks the one it shows.
    struct CompositionVersion: Codable, Hashable, Sendable {
        /// When it was made (ISO time).
        var made: String
        /// The one the page shows.
        var shown: Bool
    }

    /// How big the work really is, in centimetres.
    struct RealSize: Codable, Hashable, Sendable {
        var height: Double
        var width: Double
    }

    /// "2026-10-30".
    var day: String
    var item: RemoteItem
    /// The Polish title when there is one.
    var title: String
    /// When the work was made, in Polish once its texts are ("ok.
    /// 1830–1832"); nil from servers before 1.92.0.
    var date: String?
    /// One sentence that fits the tile's two lines.
    var teaser: String
    /// Where the tile's band is cropped around; nil from 0.42 servers.
    var focus: Spot?
    var whyToday: String
    /// Claude is writing the page now.
    var writing: Bool
    /// Claude wrote the page; else only the museum's text.
    var written: Bool
    /// The title of the text ("Co mówi muzeum" without Claude).
    var headline: String?
    var context: [String]
    /// A short note about the artist.
    var artist: String?
    var composition: Composition?
    /// Server path of the study sheet the analysis is drawn on: the
    /// picture's field in stains of its colours with a pen sketch over
    /// them, on the page's colour ("&dark=1" for the dark page). Nil or
    /// empty from servers before the sheet: the marks go on the picture.
    var compositionSheet: String? = nil
    /// The sheet can be had as its two layers too ("&layer=wash", the
    /// stains; "&layer=pen", what the pen drew, clear around it), which the
    /// app lays down one after the other. Nil from servers before that:
    /// the whole sheet at once.
    var compositionLayers: Bool? = nil
    /// The layers can be had with the page's margin beside the field too
    /// ("&layer=wash-bleed", "&layer=pen-bleed"): wider than the field by
    /// this much of its width on each side, where a stain runs out to the
    /// screen's edge and a stroke goes on past the frame. Nil from servers
    /// before that: the layers end at the frame.
    var compositionBleed: Double? = nil
    /// Every analysis of the composition the page has had, oldest first,
    /// once the owner asked for one anew (else empty; nil from servers
    /// before 1.88).
    var compositionVersions: [CompositionVersion]? = nil
    /// The take's study sheet as the image model drew it, where the owner
    /// gave the server Google's key: shown in place of the sheet above
    /// (`DrawnSheet`). Nil while the take has none, and from servers before it.
    var compositionDrawn: Drawn? = nil
    /// That sheet is being drawn now (a new page's, an analysis made anew;
    /// a minute or two): the page is asked for again until it is here.
    var compositionDrawnPending: Bool? = nil
    /// The owner asked for the analysis anew and Claude is making it.
    var compositionPending: Bool? = nil
    /// The owner asked for the details to be checked ("Popraw detale") and
    /// Claude is at it (nil from servers before 1.92.0).
    var detailsPending: Bool? = nil
    var colour: String
    /// Nil from 0.42 servers.
    var details: [Detail]?
    var onFrame: String
    var similar: [Similar]
    var legacy: [Legacy]
    /// Other works by the artist ("Inne prace artysty"); nil from servers before 1.56.
    var byArtist: [RemoteItem]?
    var sources: [String]
    var model: String
    /// The days before, from servers before 1.56; no longer shown.
    var previous: [Brief]? = nil
    /// The later works' copies (or the artist's other works) are being
    /// looked up in the museums now.
    var legacyPending: Bool?
    /// The page without the lists under its text (similar works, what it
    /// led to, other works by the artist): asked for the text first, which
    /// the server has at once; the lists come with the next answer.
    var partial: Bool? = nil
    /// Works made a few years either side, elsewhere and by others ("W tym
    /// samym czasie"); nil from servers before 1.83.
    var sameTime: [RemoteItem]? = nil
    /// The artist's years (the museum's, else the page's), moments of
    /// their life and the work's paints; nil from servers before 1.83.
    var born: Int? = nil
    var died: Int? = nil
    var milestones: [Milestone]? = nil
    var pigments: [Pigment]? = nil
    /// One or two historical events in the artist's lifetime (server 1.85).
    var events: [Milestone]? = nil
    /// "Prawdziwy rozmiar": from the museum or Wikidata, when it has the
    /// picture's proportions (server 1.83).
    var size: RealSize? = nil
    /// "Droga dzieła": how the work went from its maker to where it is now,
    /// from the museum's provenance (server 1.141).
    var journey: Journey? = nil
    /// "Jak powstawał": how the work was painted, in two to four sentences,
    /// from a published technical study the server found (Mateusz
    /// 2026-11-13 21:42: no pictures, no word on where it came from).
    /// Nil from servers before 1.145.102; `howMadePending` while written.
    var howMade: String? = nil
    var howMadePending: Bool? = nil

    /// The work's way, stop by stop, as the museum's record tells it.
    struct Journey: Codable, Hashable, Sendable {
        struct Stop: Codable, Hashable, Sendable {
            /// "1900", "1884–1886", "przed 1891".
            var year: String
            var place: String
            var lat: Double
            var lon: Double
            /// made, shown, home, inherited, sold, gift, travel, war, stolen, restored, museum.
            var kind: String
            /// The work comes to a new owner here.
            var owner: Bool
            /// An exhibition it came back from.
            var detour: Bool
            /// One sentence, the telling words between ** and **.
            var text: String
        }

        var headline: String
        var lead: String
        var stops: [Stop]
        var years: Int?
        var km: Int?
        /// "z Paryża": where `km` is counted from.
        var fromWhere: String
        var hands: Int?
        var exhibitions: Int?
        /// "Art Institute of Chicago", "Wikidata".
        var source: String
    }

    /// Today as `day` names it, "2026-11-02" (the phone's day, the server's
    /// in the same house).
    static var today: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

/// A work with a study or a work of the day's page, `GET /api/studies`:
/// Discover's row "Studia dzieł".
struct StudyBrief: Codable, Hashable, Sendable, Identifiable {
    var item: RemoteItem
    /// The Polish title the study gives it.
    var title: String
    /// A study of the day: its (last) day; nil: a study asked for (and
    /// from servers before the studies of the day were listed).
    var day: String? = nil

    var id: String { item.id }

    /// Its study; the day's page when the server has no study of it (a
    /// server from before the day's page became the work's study).
    var route: DailyRoute { DailyRoute(day: day, study: id) }
}

/// The study of the day, opened from the tile at the top of Odkrywaj; or a
/// study of any work (the day's studies too, once written).
struct DailyRoute: Hashable {
    /// Nil: today.
    var day: String?
    /// The work whose study this is; with `day`, that day's page stands in
    /// when the server has no study of it.
    var study: String? = nil
}

/// A study of a work, `GET`/`POST /api/study/<id>`: the work of the day's
/// page for any work, written by Claude when asked for and kept.
struct StudyView: Codable, Hashable, Sendable {
    /// "off" (no key), "none" (not asked for), "later" (ordered for later,
    /// for less: "Przygotuj na później"), on its way ("waiting", "sources",
    /// "writing", "details"), "ready" or "failed".
    var status: String
    /// Why it failed, in Polish.
    var error: String
    /// On its way: the part it is at (study.py `PARTS`), and since when
    /// Claude writes it and when it should be done (nil from a server
    /// before 1.118.0, and while it waits).
    var part: String? = nil
    var startedAt: Date? = nil
    var expectedEnd: Date? = nil
    /// The page, once ready.
    var work: DailyWork?
    /// What one costs, about (USD): now, and ordered for later (nil from a
    /// server before "Przygotuj na później").
    var costUsd: Double
    var laterCostUsd: Double? = nil
    /// Studies this person may still order today, after this one (nil: no
    /// limit); "Mój dostęp" and the card's button follow it.
    var studiesLeft: Int? = nil

    static let pending: Set<String> = ["waiting", "sources", "writing", "details"]

    var isPending: Bool { Self.pending.contains(status) }

    /// Ordered for later: the server says "Studium gotowe" when it is.
    var isLater: Bool { status == "later" }

    /// As the Lock Screen card shows it.
    var activityState: StudyActivityAttributes.ContentState {
        .init(
            status: status, error: error, part: part?.isEmpty == false ? part : nil,
            startedAt: startedAt, expectedEnd: expectedEnd
        )
    }
}

/// `POST`/`GET`/`PUT /api/study/{id}/composition`: the work's analysis of
/// the composition asked for anew (the owner, held "Analiza kompozycji").
struct CompositionAgain: Codable, Hashable, Sendable {
    /// Claude is making it.
    var pending: Bool
    /// How many analyses the work's page has had.
    var versions: Int
}

/// `POST`/`GET /api/study/{id}/details`: the work's details checked over
/// their cuts, a box that misses drawn anew (the owner, held "Detale").
struct DetailsAgain: Codable, Hashable, Sendable {
    /// Claude is checking them.
    var pending: Bool
    /// The titles of the details drawn anew; nil when the check came to nothing.
    var moved: [String]?
}

/// `PUT /api/study/{id}/composition`: which analysis the page shows.
struct CompositionPick: Codable, Hashable, Sendable {
    var shown: Int
}

/// `PUT /api/study/{id}/activity`: the Lock Screen card's push token.
struct StudyActivityToken: Codable, Hashable, Sendable {
    var token: String
    var sandbox: Bool
}

/// `PUT /api/notifications/send-activity`: the send bar's push token and
/// the picture it shows.
struct SendActivityToken: Codable, Hashable, Sendable {
    var token: String
    var title: String
    var sandbox: Bool
}

/// An idea for a playlist, `GET /api/themes`: browsed live from the
/// museums, or made into a smart playlist with its rules.
struct ArtTheme: Codable, Hashable, Sendable, Identifiable {
    let key: String
    let name: String
    let description: String
    /// "Kierunki i style", "Tematy", …
    var group: String?
    /// Works in the catalogue that fit, and four of them for the cover.
    var count: Int?
    var cover: [RemoteItem]?
    /// The playlist already made from it.
    var playlistId: Int?
    var rules: PlaylistRules?
    /// The part of its group's page it stands in ("Starożytność i
    /// Bizancjum"); nil from older servers and for groups of one part.
    var section: String?
    /// That part's years ("od 1250").
    var sectionYears: String?
    var id: String { key }

    /// The artist of the week's key starts with it (`library/themes.py`).
    static let weekArtistPrefix = "week-artist-"
}

/// `POST /api/themes/{key}/playlist`
struct ThemePlaylist: Codable, Sendable {
    let playlist: PlaylistSummary
    /// Fetching its first works from the museums, if that started.
    var jobId: String?
}

/// A style, subject, period or technique, `GET /api/vocabulary`.
struct TermInfo: Codable, Hashable, Sendable, Identifiable {
    let key: String
    let kind: String  // style | subject | period | technique
    let name: String
    var words: [String] = []
    var yearFrom: Int?
    var yearTo: Int?
    /// Named periods: their group in Epoka ("europe", "poland", "east-asia");
    /// the pieces of the time line have none.
    var region: String?
    var id: String { key }
}

/// What typed words could mean, `GET /api/terms?q=`.
struct TermHit: Codable, Hashable, Sendable, Identifiable {
    let kind: String  // artist | title | style | subject | period | technique | country | word
    let key: String
    let name: String
    var detail: String = ""
    var count: Int = 0
    /// A title's work, for its thumbnail (kind "title").
    var item: String?
    /// A title the words typed are (not only part of): Return picks it.
    var exact: Bool?
    var id: String { kind + ":" + key }

    var token: SearchToken { SearchToken(kind: kind, key: key, name: name) }
}

/// What the museums have for words the catalogue doesn't know, `GET /api/terms/museums?q=`.
struct MuseumHint: Codable, Sendable {
    let total: Int
    let artists: [TermHit]
    let items: [RemoteItem]
    var failed: [String]?
}

/// The owner's own works, the "Moje" group of older apps: terms the server
/// knows although they are not in its vocabulary (no museum has them). Older
/// playlists keep them, shown in the search field; new ones can't pick them.
struct MineTerm: Sendable, Identifiable {
    let key: String
    let name: String
    let icon: String
    var id: String { key }

    static let favorites = MineTerm(key: "mine:favorites", name: "Ulubione", icon: "heart")
    static let playlists = MineTerm(key: "mine:playlists", name: "Playlisty", icon: "rectangle.stack")
    /// Szukaj's "Nowe w katalogu" (the owner's, Mateusz 2026-12-02): the
    /// catalogue's works the latest added first, a header over each day.
    /// No museum is asked for it (`asksMine`).
    static let new = MineTerm(key: "mine:new", name: "Nowe w katalogu", icon: "sparkles")
    static let all = [favorites, playlists, new]

    static func named(_ key: String) -> MineTerm? { all.first { $0.key == key } }
}

/// One chip of a search or of a smart playlist's rules.
struct SearchToken: Codable, Hashable, Sendable, Identifiable {
    /// artist | word | look | title | style | subject | period | technique | mine
    /// | museum | museum-out (a museum left out) | color, or for rules of older
    /// playlists: legacy-style | legacy-subject (museum facet values).
    let kind: String
    let key: String
    let name: String
    var id: String { kind + ":" + key }

    var kindName: String {
        switch kind {
        case "artist": "Artysta"
        case "style", "legacy-style": "Styl"
        case "subject", "legacy-subject": "Temat"
        case "period": "Epoka"
        case "technique": "Technika"
        case "country": "Kraj"
        case "tag": "Wyróżnienie"
        case "mine": "Moje"
        case "museum": "Muzeum"
        case SearchToken.museumOut: "Bez muzeum"
        case "color": "Kolor"
        case SearchToken.lookKind: "Wygląd"
        case SearchToken.titleKind: "Tytuł"
        case SearchToken.likeKind: "Podobne"
        // The words in the works' descriptions and what they show, one
        // kind (Mateusz 2026-11-19).
        default: "Słowa"
        }
    }

    /// The system symbol; Epoka, Styl, Temat, Muzeum and "Podobne do
    /// dzieła" are drawn (`GroupMark`, `image`), this is only their stand-in.
    /// The kinds' icons as Mateusz chose them 2026-11-19 (`ikony-4.png`).
    var icon: String {
        switch kind {
        case "artist": "person.crop.circle"
        case "style", "legacy-style": "paintpalette"
        case "subject", "legacy-subject": "photo"
        case "period": "calendar"
        case "technique": "scribble.variable"
        // Drawn as the country's own flag where there is room (`CountryFlag`).
        case "country": "flag"
        case "tag": "star.fill"
        case "mine": MineTerm.named(key)?.icon ?? "person.crop.circle"
        case "museum", SearchToken.museumOut: "building.columns"
        case "color": "circle.fill"
        case SearchToken.likeKind: "photo.on.rectangle.angled"
        case SearchToken.lookKind: "eye"
        // A work's own miniature in a circle where there is room for it.
        case SearchToken.titleKind: "photo.circle"
        default: "text.magnifyingglass"
        }
    }

    /// The kind as `GroupMark` draws it: a work's look-alikes have their
    /// own mark, a photograph's the system's two photographs.
    var markKind: String {
        kind == SearchToken.likeKind && !SearchToken.isPhoto(key) ? SearchToken.likeWorkMark : kind
    }
}

extension SearchToken {
    /// The kind of a museum left out: every museum but it is asked
    /// ("wszystkie poza Yale").
    static let museumOut = "museum-out"

    /// The kind of words for how the works look (`PlaylistRules.look`).
    static let lookKind = "look"

    /// Words searched by how the works look, as a chip in the field.
    static func look(_ words: String) -> SearchToken {
        SearchToken(kind: lookKind, key: words, name: words)
    }

    /// The kind of a work's title asked (`PlaylistRules.title`).
    static let titleKind = "title"

    /// A title asked, as a chip in the field.
    static func title(_ title: String) -> SearchToken {
        SearchToken(kind: titleKind, key: title, name: title)
    }

    /// The kind of a work whose look-alikes are asked (`PlaylistRules.like`).
    static let likeKind = "like"

    /// `GroupMark`'s kind for the works like a work (not a photograph).
    static let likeWorkMark = "like-work"

    /// The works that look like the work `id`, as a chip in the field: the
    /// work's title alone by its mark of two pictures (Mateusz 2026-11-19:
    /// "skoro dajemy ikonę, to nie piszmy już „Podobne do:”").
    static func like(_ id: String, title: String) -> SearchToken {
        if isPhoto(id) { return SearchToken(kind: likeKind, key: id, name: "Zdjęcie") }
        return SearchToken(kind: likeKind, key: id, name: title.isEmpty ? "Podobne do dzieła" : title)
    }

    /// Whether a look-alike's key is a photograph searched ("Szukaj
    /// zdjęciem", `POST /api/looks/photo`), not a work's id.
    static func isPhoto(_ key: String) -> Bool { key.hasPrefix("photo:") }

    /// The key of a look-alike chip's title in the names given to
    /// `PlaylistRules.tokens(names:)`.
    static func likeName(_ id: String) -> String { "like:" + id }

    /// A museum's chip: asked alone (with the others picked) or left out
    /// ("bez Yale").
    static func museum(_ key: String, name: String, out: Bool = false) -> SearchToken {
        SearchToken(kind: out ? museumOut : "museum", key: key, name: out ? "bez \(name)" : name)
    }

    /// Whether a museum's key is a place (a Wikidata item, "Q190804", or
    /// "name:…"), not a source of pictures ("wmc", or an older app's "rijks").
    static func isPlace(_ key: String) -> Bool {
        if key.hasPrefix("name:") { return true }
        guard key.first == "Q", key.count > 1 else { return false }
        return key.dropFirst().allSatisfy(\.isNumber)
    }
}

extension PlaylistRules {
    /// The museums' chips: places first, then sources still chosen (an
    /// older search's, or Commons, which gathers many museums' pictures).
    func museumTokens(name: (String) -> String, sources: [String]? = nil) -> [SearchToken] {
        places.map { SearchToken.museum($0, name: name($0)) }
            + (sources ?? self.sources).map { SearchToken.museum($0, name: name($0)) }
            + excludePlaces.map { SearchToken.museum($0, name: name($0), out: true) }
            + excludeSources.map { SearchToken.museum($0, name: name($0), out: true) }
    }

    /// Sets the museums from the chips: places to `places`, sources to the
    /// sources returned (the caller keeps them where it does).
    mutating func setMuseums(_ tokens: [SearchToken]) -> [String] {
        let picked = tokens.filter { $0.kind == "museum" }.map(\.key)
        let out = tokens.filter { $0.kind == SearchToken.museumOut }.map(\.key)
        places = picked.filter(SearchToken.isPlace)
        excludePlaces = out.filter(SearchToken.isPlace)
        excludeSources = out.filter { !SearchToken.isPlace($0) }
        return picked.filter { !SearchToken.isPlace($0) }
    }
}

/// A museum Szukaj's "Muzeum" offers (`GET /api/places`).
struct PlaceHit: Codable, Hashable, Sendable, Identifiable {
    let key: String
    let name: String
    var city: String = ""
    /// A work of the catalogue in it, shown behind its name; "" none.
    var itemId: String = ""
    /// Its own collection is one of the server's sources ("rijks").
    var source: String = ""
    /// A picture of a work in it from Wikidata, for a museum with none in
    /// the catalogue; "" not known (yet).
    var picture: String = ""
    var id: String { key }

    init(key: String, name: String, city: String = "", itemId: String = "", source: String = "", picture: String = "") {
        self.key = key
        self.name = name
        self.city = city
        self.itemId = itemId
        self.source = source
        self.picture = picture
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = try c.decode(String.self, forKey: .key)
        name = try c.decode(String.self, forKey: .name)
        city = try c.decodeIfPresent(String.self, forKey: .city) ?? ""
        itemId = try c.decodeIfPresent(String.self, forKey: .itemId) ?? ""
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        picture = try c.decodeIfPresent(String.self, forKey: .picture) ?? ""
    }
}

/// `GET /api/places/<key>/picture`
struct PlacePicture: Codable, Hashable, Sendable {
    var picture: String = ""
}

/// Words typed in Szukaj as its chips (server `library/phrases.py`): a
/// chip is one phrase, its words next to each other ("nocna straż"), and
/// each further chip narrows the search, never "any of them" (Mateusz
/// 2026-11-09). The rules keep them as one text: a phrase of several words
/// in double quotes, one word bare. Words outside quotes are each a chip,
/// as a query saved before phrases meant them.
enum SearchPhrases {
    static func tokens(_ query: String) -> [String] {
        var found: [String] = []
        var rest = Substring(query)
        while let start = rest.firstIndex(where: { !$0.isWhitespace }) {
            rest = rest[start...]
            let text: Substring
            if rest.first == "\"" {
                let body = rest.dropFirst()
                let end = body.firstIndex(of: "\"") ?? body.endIndex
                text = body[..<end]
                rest = end < body.endIndex ? body[body.index(after: end)...] : body[end...]
            } else {
                let end = rest.firstIndex(where: \.isWhitespace) ?? rest.endIndex
                text = rest[..<end]
                rest = rest[end...]
            }
            let words = clean(String(text))
            if !words.isEmpty, !found.contains(words) { found.append(words) }
        }
        return found
    }

    static func query(_ phrases: [String]) -> String {
        phrases.map(clean).filter { !$0.isEmpty }
            .map { $0.contains(" ") ? "\"\($0)\"" : $0 }
            .joined(separator: " ")
    }

    /// The phrase's words, each a chip of its own ("Szukaj słów osobno").
    static func words(_ phrase: String) -> [String] {
        clean(phrase).split(separator: " ").map(String.init)
    }

    private static func clean(_ text: String) -> String {
        text.replacingOccurrences(of: "\"", with: " ")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension PlaylistRules {
    /// The rules' artists, terms and words as chips; `names` gives the
    /// Polish names of terms.
    func tokens(names: [String: String]) -> [SearchToken] {
        var tokens = artists.map { SearchToken(kind: "artist", key: $0, name: $0) }
        tokens += terms.map { key in
            let kind = key.hasPrefix("years:") ? "period" : String(key.prefix { $0 != ":" })
            let name = names[key] ?? MineTerm.named(key)?.name ?? Self.yearsName(key) ?? key
            return SearchToken(kind: kind, key: key, name: name)
        }
        tokens += styles.map { SearchToken(kind: "legacy-style", key: $0, name: $0) }
        tokens += subjects.map { SearchToken(kind: "legacy-subject", key: $0, name: $0) }
        tokens += SearchPhrases.tokens(query).map { SearchToken(kind: "word", key: $0, name: $0) }
        if !title.isEmpty { tokens.append(.title(title)) }
        if !look.isEmpty { tokens.append(.look(look)) }
        if !like.isEmpty { tokens.append(.like(like, title: names[SearchToken.likeName(like)] ?? "")) }
        return tokens
    }

    /// Puts chips back into the rules.
    mutating func setTokens(_ tokens: [SearchToken]) {
        artists = tokens.filter { $0.kind == "artist" }.map(\.key)
        terms = tokens.filter { ["style", "subject", "period", "technique", "country", "tag", "mine"].contains($0.kind) }.map(\.key)
        styles = tokens.filter { $0.kind == "legacy-style" }.map(\.key)
        subjects = tokens.filter { $0.kind == "legacy-subject" }.map(\.key)
        let before = Set(SearchPhrases.tokens(query))
        let words = tokens.filter { $0.kind == "word" }.map(\.key)
        query = SearchPhrases.query(words)
        // New words are "Słowa": also what the works show. Rules saved
        // with words alone keep them so until words are added.
        if query.isEmpty {
            seen = false
        } else if words.contains(where: { !before.contains($0) }) {
            seen = true
        }
        // One look at a time: the last words asked.
        look = tokens.last { $0.kind == SearchToken.lookKind }?.key ?? ""
        title = tokens.last { $0.kind == SearchToken.titleKind }?.key ?? ""
        like = tokens.last { $0.kind == SearchToken.likeKind }?.key ?? ""
        if like.isEmpty {
            likeBy = ""
            likeColours = false
        }
    }

    /// "years:1880-1914" as "1880–1914".
    static func yearsName(_ key: String) -> String? {
        guard key.hasPrefix("years:") else { return nil }
        return key.dropFirst("years:".count).replacingOccurrences(of: "-", with: "–")
    }

    /// A name for a playlist made from these rules.
    func suggestedName(names: [String: String]) -> String {
        tokens(names: names).prefix(3).map(\.name).joined(separator: " · ")
    }
}

/// `GET /api/themes/{key}?page=`
struct ArtThemePage: Codable, Sendable {
    let items: [RemoteItem]
    let more: Bool
    /// The page to ask for next: the server skips searches that found
    /// nothing (an older server sends none, then it is the following one).
    var nextPage: Int?
}

/// A line of `GET /api/themes/<key>/stream`: one museum search's works as
/// it answers; the last line (`end`) says whether there is more.
struct ThemeLine: Codable, Sendable {
    var items: [RemoteItem] = []
    var end = false
    var more = false
    var nextPage: Int?
    /// Every search asked failed (on the last line).
    var failed = false
}

struct RemotePage: Codable, Sendable {
    let total: Int
    let items: [RemoteItem]
    /// Museums that did not answer a search of all of them.
    var failed: [String]?
}

/// A page of one museum's works for Discover's search, a line of
/// `GET /api/discover/search/stream`.
struct MuseumAnswer: Codable, Sendable {
    /// The museum's key ("all" when a server answers for every museum at once).
    let source: String
    let total: Int
    let items: [RemoteItem]
    var failed: [String]?
    /// The page to ask the museum for more; nil when it has no more.
    var next: Int?
}

/// A background import on the server, `GET /api/jobs/{id}`.
struct JobStatus: Codable, Hashable, Sendable {
    let id: String
    var total: Int
    var done: Int
    var failed: Int
    var skipped: Int?
    var finished: Bool
    var error: String
    var itemIds: [String]
}

struct DisplayResponse: Codable, Sendable {
    var pushed: Bool
    var fetched: Bool?
    var message: String?
}

struct Health: Codable, Sendable {
    let ok: Bool
    let version: String
    let palette: String
}

/// Library listing filters (all optional).
struct LibraryQuery: Hashable, Sendable {
    var text = ""
    var artists: [String] = []
    var styles: [String] = []
    var subjects: [String] = []
    var colors: [String] = []
    var kinds: [ItemKind] = []
    /// Terms of the server's vocabulary, as in `PlaylistRules.terms`.
    var terms: [String] = []
    var sources: [String] = []
    /// Sources left out, as in `PlaylistRules.excludeSources`.
    var excludeSources: [String] = []
    /// Museums, as in `PlaylistRules.places`.
    var places: [String] = []
    var excludePlaces: [String] = []
    var yearFrom: Int?
    var yearTo: Int?
    var favoritesOnly = false
    /// Only works the owner kept, not those the server added to the catalogue.
    var keptOnly = false
    /// Words for how the works look, as in `PlaylistRules.look`.
    var look = ""
    /// A title, as in `PlaylistRules.title`.
    var title = ""
    /// A work's id, as in `PlaylistRules.like`.
    var like = ""
    /// As in `PlaylistRules.likeBy`.
    var likeBy = ""
    /// As in `PlaylistRules.likeColours`.
    var likeColours = false
    /// As in `PlaylistRules.seen`.
    var seen = false
    /// "Podobne do" this many steps less near than its floor (Szukaj's list
    /// scrolled to its end; the server's `like_further`).
    var likeFurther = 0
    /// Only this playlist's works, all of them, in its own order (the
    /// magnifier on a playlist's page; the server's `playlist`).
    var playlist: Int?
    /// With `playlist`: the words being typed in its field, the works that
    /// anything its suggestions name finds (the server's `typed`).
    var typed = ""
    var sort = "artist"
    var offset = 0
    var limit = 200

    /// Works of the catalogue and library that fit `rules`.
    init(rules: PlaylistRules, sort: String = "suitability", limit: Int = 60) {
        text = rules.query
        artists = rules.artists
        styles = rules.styles
        subjects = rules.subjects
        colors = rules.colors
        kinds = rules.kinds
        terms = rules.terms
        sources = rules.sources
        excludeSources = rules.excludeSources
        places = rules.places
        excludePlaces = rules.excludePlaces
        yearFrom = rules.yearFrom
        yearTo = rules.yearTo
        look = rules.look
        title = rules.title
        like = rules.like
        likeBy = rules.likeBy
        likeColours = rules.likeColours
        seen = rules.seen
        self.sort = sort
        self.limit = limit
    }

    init() {}
}

/// The last synchronisation of an album playlist with its album.
struct AlbumSync: Codable, Hashable, Sendable {
    var at: String
    var name: String
    var count: Int
    var added: Int?
    var error: String?
}

// MARK: Framing (server/src/frame_server/web/library_api.py)

/// Which part of a picture a window shows: centre as fractions of the
/// picture, zoom 1 = the largest part of the window's shape.
struct Crop: Codable, Hashable, Sendable {
    var x: Double = 0.5
    var y: Double = 0.5
    var zoom: Double = 1
    /// Passe-partout only: the window's shape (width / height); nil keeps the picture's.
    var aspect: Double?
}

struct FramingWindow: Codable, Hashable, Sendable {
    let role: String  // "picture" (passe-partout, opis) | "fill" | "detail"
    let aspect: Double
    var crop: Crop
    let custom: Bool
    /// Where the window is on the canvas: x, y, width, height as fractions
    /// of it. Nil from older servers.
    var rect: [Double]?
    /// Passe-partout: where a window of another shape would be centred.
    var area: [Double]?

    var frame: CGRect? { Self.unit(rect) }
    var areaFrame: CGRect? { Self.unit(area) }

    private static func unit(_ values: [Double]?) -> CGRect? {
        guard let values, values.count == 4 else { return nil }
        return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
    }
}

/// Crops for one orientation, by mode (server: library.models.Framing). Sent
/// with a preview to try crops before they are saved.
struct FramingCrops: Codable, Hashable, Sendable {
    var fill: Crop?
    var detail: Crop?  // "description": its close-up
    var picture: Crop?  // "description": the part of the picture shown
    var fit: Crop?  // "fit": the part shown and the window's shape
    var more: [Crop]?  // "description": its further close-ups

    /// `crops` as edited in a framing view of resolved mode `mode`.
    init(mode: String, crops: [Crop]) {
        switch mode {
        case "fill": fill = crops.first
        case "description":  // the picture, then its close-ups, if any
            picture = crops.first
            if crops.count > 1 { detail = crops[1] }
            if crops.count > 2 { more = Array(crops[2...]) }
        case "fit": fit = crops.first
        default: break
        }
    }

    init(fill: Crop? = nil, detail: Crop? = nil, picture: Crop? = nil, fit: Crop? = nil, more: [Crop]? = nil) {
        self.fill = fill
        self.detail = detail
        self.picture = picture
        self.fit = fit
        self.more = more
    }
}

/// `GET /api/library/items/{id}/board`: a Multi board for the app to draw
/// from the thumbnails it has, at once and for every grid, while the
/// server's preview renders.
struct PhotoBoard: Codable, Hashable, Sendable {
    struct Window: Codable, Hashable, Sendable {
        let photo: Int  // index in `photos`
        let rect: [Double]  // x, y, w, h as fractions of the canvas
        let crop: [Double]  // x, y, w, h of the photo shown, as fractions of it
    }

    struct Layout: Codable, Hashable, Sendable {
        let orientation: String
        let grid: String  // as asked: "auto" or a grid's letter
        let shown: String  // the grid drawn
        let windows: [Window]
    }

    let photos: [String]
    let mat: String  // "#rrggbb"
    let layouts: [Layout]

    func layout(portrait: Bool, grid: String) -> Layout? {
        let orientation = portrait ? "portrait" : "landscape"
        return layouts.first { $0.orientation == orientation && $0.grid == grid }
    }
}

/// `GET /api/library/items/{id}/framing`
struct FramingView: Codable, Hashable, Sendable {
    let orientation: String
    let fit: String  // resolved: "fit" | "fill" | "description"
    let width: Int
    let height: Int
    var windows: [FramingWindow]
}

// MARK: Notifications (APNs from the server)

/// One thing the server can tell the phone, with the texts of its toggle.
struct NotificationKind: Codable, Hashable, Identifiable, Sendable {
    let key: String
    let title: String
    let hint: String
    var id: String { key }
}

/// The APNs key on the server (never the key itself).
struct PushKey: Codable, Hashable, Sendable {
    let keyId: String
    let teamId: String
    let addedAt: String
}

/// This phone as the server knows it.
struct PushDevice: Codable, Hashable, Sendable {
    let token: String
    let sandbox: Bool
    var kinds: [String]
    let name: String?
    let lastSentAt: String?
    let lastError: String?
}

/// GET /api/notifications.
struct NotificationSettings: Codable, Hashable, Sendable {
    var key: PushKey?
    let kinds: [NotificationKind]
    var device: PushDevice?
    var devices: Int
}

struct PushDeviceUpdate: Codable, Hashable, Sendable {
    let sandbox: Bool
    /// nil keeps what the server has (a new phone gets every kind).
    var kinds: [String]?
    var name: String = ""
}

struct PushTestRequest: Codable, Sendable {
    let device: String
}

struct PushTestResult: Codable, Hashable, Sendable {
    let ok: Bool
    let error: String?
}


/// The ways a work can be laid out on the frame by itself (server:
/// `player.item_fits`), chosen on its tile in Teraz (Mateusz 2026-12-18).
enum FrameFit {
    static func name(_ fit: String) -> String {
        switch fit {
        case "fill": "Wypełnij"
        case "description": "Opis"
        case "multi": "Multi"
        case "auto": "Automatycznie"  // a further frame's
        default: "Passe-partout"
        }
    }

    /// A photo: a passe-partout or the whole frame; a work also "Opis".
    static func options(for item: ItemSummary) -> [String] {
        item.kind == .photo ? ["fit", "fill"] : ["fit", "fill", "description"]
    }
}
