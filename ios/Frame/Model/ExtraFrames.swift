import Foundation
import SwiftUI

/// How one kind of picture is framed on a further frame (the server's
/// `frames.models.Show`).
struct ExtraShow: Codable, Hashable, Sendable {
    /// "fill", "fit" or "auto" (over the whole frame when little of the
    /// work is cut off, else in a passe-partout).
    var fit: String
    var mat: String
    /// A share of the frame's short side.
    var margin: Double
    var label: Bool
}

/// How a further frame's pictures are tuned by eye, each from -1 to 1
/// (`frames.inked.InkLook`): 0 leaves the server's own tones.
struct InkLook: Codable, Hashable, Sendable {
    var lightness: Double = 0
    var contrast: Double = 0
    var saturation: Double = 0

    var isPlain: Bool { lightness == 0 && contrast == 0 && saturation == 0 }
}

/// A further frame and how it plays (`frames.models.ExtraFrame`): one that
/// fetches its picture itself, beside the main frame.
struct ExtraFrame: Codable, Hashable, Identifiable, Sendable {
    let id: String
    /// The secret in its address; "" for everyone but the owner.
    var token: String
    var kind: String
    var name: String
    var createdAt: String
    /// The playlist it plays; nil: Propozycje dnia.
    var playlistId: Int?
    var changeTimes: [String]
    var changeEveryDays: Int
    /// It also wakes every so many hours for what was sent from the app
    /// (0: only at its changes).
    var checkEveryHours: Int
    var shuffle: Bool
    var avoidRepeatDays: Int
    /// Hung upright (taller than wide).
    var upright: Bool
    /// Hung the other way up than its maker means it.
    var flipped: Bool
    var art: ExtraShow
    var photo: ExtraShow
    /// The button on its back shows the next work.
    var buttonNext: Bool
    var look: InkLook
    /// Of a frame its maker's cloud sends pictures to: which of the
    /// account's it is, and whether the server dithers them (else the cloud).
    var deviceId: String? = nil
    var dots: Bool? = nil
    /// No longer gone by nor offered (the inks are their plain fields',
    /// 1.145.627): what the server still keeps of a frame.
    var inksMixed: Bool?
    /// What it looks like in the app (`FrameMoulding`); "": none chosen, nil:
    /// a server that keeps none.
    var moulding: String? = nil

    /// The one chosen, else as frames of its kind hang on his walls: an
    /// OpenPaper L in light wood with a mount, an InkJoy in its own thin
    /// black (his photographs of 2026-12-27).
    var drawnMoulding: FrameMoulding {
        get { FrameMoulding.named(moulding) ?? (kind == ExtraFrameKind.inkJoy.rawValue ? .black : .wood) }
        set { moulding = newValue.id }
    }
}

/// What a further frame said of itself when it last asked (`frames.models.Seen`).
struct ExtraSeen: Codable, Hashable, Sendable {
    var at: String
    var status: Int
    var batteryMv: Int?
    var usb: Bool?
    var charging: Bool?
    var firmware: String?
    var display: String?
    /// "timer", "button", "motion" or "reset".
    var wakeup: String?
    var rssi: Int?
    var orientation: Int?
    /// What its maker's cloud says of a frame it speaks for: its battery
    /// (0-100) and "ONLINE", "OFFLINE", "SLEEPING" or "SHUTDOWN".
    var battery: Int? = nil
    var link: String? = nil
}

/// One of a frame's inks as it looks (`frames.models.InkSwatch`).
struct InkSwatch: Codable, Hashable, Sendable {
    var name: String
    var rgb: [Int]
}

/// A further frame for the app (`frames.models.FrameView`).
struct ExtraFrameView: Codable, Hashable, Identifiable, Sendable {
    var frame: ExtraFrame
    var kindName: String
    /// The address to give the frame; "" for everyone but the owner.
    var url: String
    /// The server sends it its pictures through its maker's cloud (an
    /// InkJoy): it has no address, no wakes and no button of ours.
    var pushed: Bool? = nil
    /// What it is to show was sent and is not on it yet.
    var sending: Bool? = nil
    var width: Int
    var height: Int
    /// Its panel's short side in millimetres; nil from a server before it.
    var shortMm: Double?
    @Boxed var current: ItemSummary? = nil
    /// "work", "notice" (the frame's first picture, a word from the
    /// server) or "chart" (its inks' chart).
    var currentWhat: String?
    /// Changes with the picture the frame shows.
    var picture: String?
    /// When the frame took what it shows; nil: it has not yet.
    var takenAt: String?
    /// A picture waiting for the frame to wake.
    @Boxed var waiting: ItemSummary? = nil
    var waitingWhat: String?
    var waitingPicture: String?
    var upcoming: [ItemSummary]
    /// Of each of `upcoming`: changes with how it is to lie on the frame
    /// (`tileRef`); nil from a server before it.
    var tiles: [String: String]? = nil
    /// Those of `upcoming` added from the app.
    var queued: [String]
    /// What it showed before, the newest first, and when each was put on it.
    var history: [ItemSummary]? = nil
    var historyAt: [String: String]? = nil
    /// The works' own ways on this frame ("fit", "fill", "description") by their ids; nil
    /// from a server before its line could be put in order.
    var fits: [String: String]? = nil
    /// The ways a work can lie on it; nil from a server that knows no
    /// "Opis" here.
    var modes: [String]? = nil
    var lastChangeAt: String?
    var nextChangeAt: String?
    /// When the frame is expected to ask next.
    var nextWakeAt: String?
    var seen: ExtraSeen?
    /// The frame did not ask when it was to.
    var missed: Bool
    var batteryLow: Bool
    /// 0-100, a rough measure; nil on its cable or before it said.
    var batteryLevel: Int?
    /// When its inks were read from a scan of its chart.
    var calibratedAt: String?
    /// Never true from 1.145.627: the inks by the chart's mixed fields
    /// are no longer his to switch to.
    var inksMixedRead: Bool?
    var inks: [InkSwatch]
    var lastError: String?

    var id: String { frame.id }
    var isPushed: Bool { pushed == true }
    var moulding: FrameMoulding { frame.drawnMoulding }
    var aspect: Double { height > 0 ? Double(width) / Double(height) : 4.0 / 3.0 }

    /// The server puts its line in order, keeps a work's own way on it and
    /// lets a work of its rotation go for the round.
    var arranges: Bool { fits != nil }

    /// "Opis" on this frame: the whole work and its text (Mateusz
    /// 2026-12-26), with none of the main frame's close-ups.
    var describes: Bool { modes?.contains("description") == true }

    /// "Tryb wyświetlania" of a work on it, as the main frame's.
    func fitOptions(_ item: ItemSummary) -> [String] {
        FrameFit.options(for: item).filter { $0 != "description" || describes }
    }

    /// "Tryb wyświetlania" by its settings, for a work like this one.
    func settingsFit(_ item: ItemSummary) -> String { item.kind == .photo ? frame.photo.fit : frame.art.fit }

    /// What the frame shows, in the work's own colours (Mateusz 2026-12-26:
    /// "Podglądu ramek muszą mieć dobre kolory (normalne dzieł, a nie
    /// symulacje)"), `width` px wide; asked again when the picture changes.
    func pictureRef(width: Int = 800) -> ImageRef? {
        guard let picture else { return nil }
        return .path("/api/frames/\(Self.escaped(frame.id))/picture?which=current&look=own&width=\(width)&v=\(Self.query(picture))")
    }

    /// The picture waiting for the frame to wake.
    func waitingRef(width: Int = 800) -> ImageRef? {
        guard let waitingPicture else { return nil }
        return .path("/api/frames/\(Self.escaped(frame.id))/picture?which=next&look=own&width=\(width)&v=\(Self.query(waitingPicture))")
    }

    /// A work of its line as it is to lie on the frame, made small by the
    /// server: over the whole tile, cut as the frame cuts it, or in its
    /// passe-partout. nil from a server that makes none.
    func tileRef(_ itemID: String, width: Int = 400) -> ImageRef? {
        guard let stamp = tiles?[itemID] else { return nil }
        return .path(
            "/api/frames/\(Self.escaped(frame.id))/tile/\(Self.escaped(itemID))?width=\(width)&v=\(Self.query(stamp))"
        )
    }

    /// Works may lie over the whole frame, cut about their subject.
    var fills: Bool {
        [frame.art.fit, frame.photo.fit].contains { ["fill", "auto"].contains($0) } || fits?.values.contains("fill") == true
    }

    /// A work framed as this frame shows it, in its own colours: what the
    /// crop screen lays its windows over (`ExtraFrameCrop`). `framing`:
    /// cuts to try in place of the kept ones; `version` changes the
    /// address, so a picture kept from before another cut is not shown.
    func cutPreviewRef(itemID: String, framing: FramingCrops?, version: String, width: Int = 1000) -> ImageRef {
        var path = "/api/frames/\(Self.escaped(frame.id))/framing/\(Self.escaped(itemID))/preview"
            + "?width=\(width)&v=\(Self.query(version))"
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        if let framing, let data = try? encoder.encode(framing) {
            path += "&framing=" + Self.query(String(decoding: data, as: UTF8.self))
        }
        return .path(path)
    }

    private static func query(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
    }

    static func escaped(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?"))) ?? id
    }
}

/// A work the server asks this phone to look at for the further frames
/// (`frames.aims.Wanted`): its thumbnail as it is now (`picture`), for
/// frames of these shapes (width to height).
struct AimWanted: Codable, Hashable, Sendable {
    var itemId: String
    var picture: String
    var shapes: [String: Double]

    /// Asked for by the picture it is: the one this phone kept may be from
    /// before the work was cut anew.
    var thumbRef: ImageRef {
        .path("/api/library/items/\(ExtraFrameView.escaped(itemId))/thumb?v=\(picture)")
    }
}

/// Where the subject is in it: fractions from its top left.
struct AimFound: Codable, Hashable, Sendable {
    var itemId: String
    var picture: String
    var points: [String: [Double]]
}

extension AimFound {
    /// `points`: one for each of `shapes`, in their order.
    init(_ work: AimWanted, shapes: [String], points: [UnitPoint]) {
        self.init(itemId: work.itemId, picture: work.picture, points: [:])
        for (shape, point) in zip(shapes, points) {
            // The server takes fractions of the picture alone.
            self.points[shape] = [point.x, point.y].map { min(max(Double($0), 0), 1) }
        }
    }
}

/// "Dodaj ramkę" (`frames.models.NewFrame`).
struct NewExtraFrame: Codable, Sendable {
    var name: String
    var kind = ExtraFrameKind.openPaper.rawValue
    var upright = false
    var flipped: Bool? = nil
    var playlistId: Int?
    /// The frame on its maker's account (an InkJoy).
    var deviceId: String? = nil
}

/// The kinds of further frames the app can add (`frames/kinds.py`).
enum ExtraFrameKind: String, CaseIterable, Sendable {
    case openPaper = "openpaper-l"
    case inkJoy = "inkjoy-13"

    var title: String {
        switch self {
        case .openPaper: "OpenPaper L (13,3″)"
        case .inkJoy: "InkJoy Muse (13,3″)"
        }
    }
}

/// His account at InkJoy as the server keeps it: never its password.
struct InkjoyAccount: Codable, Hashable, Sendable {
    var email: String?
    /// The kept password is no longer accepted.
    var refused: Bool
}

struct InkjoyAccountUpdate: Encodable, Sendable {
    var email: String
    var password: String
}

/// A frame on that account (`inkjoy_api.DeviceView`).
struct InkjoyDevice: Codable, Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    /// nil: of a size the server does not know.
    var kind: String?
    var width: Int
    var height: Int
    var status: String
    var battery: Int?
    /// How it hangs, as InkJoy's own app has it.
    var upright: Bool
    var flipped: Bool
    /// The further frame it is already.
    var frameId: String?

    var canBeAdded: Bool { kind != nil && frameId == nil }
}

/// What the app changes of a further frame: only what is given
/// (`frames.models.FrameUpdate`).
struct ExtraFrameUpdate: Codable, Sendable {
    var name: String?
    var playlistId: Int?
    /// `playlistId` nil is "leave it": this says "Propozycje dnia".
    var suggestions: Bool?
    var changeTimes: [String]?
    var changeEveryDays: Int?
    var checkEveryHours: Int?
    var shuffle: Bool?
    var avoidRepeatDays: Int?
    var upright: Bool?
    var flipped: Bool?
    var art: ExtraShow?
    var photo: ExtraShow?
    var buttonNext: Bool?
    var look: InkLook?
    var dots: Bool?
    var inksMixed: Bool?
    var moulding: String?

    /// What turns `old` into `new`.
    static func from(_ old: ExtraFrame, to new: ExtraFrame) -> ExtraFrameUpdate {
        var update = ExtraFrameUpdate()
        if new.name != old.name { update.name = new.name }
        if new.playlistId != old.playlistId {
            update.playlistId = new.playlistId
            if new.playlistId == nil { update.suggestions = true }
        }
        if new.changeTimes != old.changeTimes { update.changeTimes = new.changeTimes }
        if new.changeEveryDays != old.changeEveryDays { update.changeEveryDays = new.changeEveryDays }
        if new.checkEveryHours != old.checkEveryHours { update.checkEveryHours = new.checkEveryHours }
        if new.shuffle != old.shuffle { update.shuffle = new.shuffle }
        if new.avoidRepeatDays != old.avoidRepeatDays { update.avoidRepeatDays = new.avoidRepeatDays }
        if new.upright != old.upright { update.upright = new.upright }
        if new.flipped != old.flipped { update.flipped = new.flipped }
        if new.art != old.art { update.art = new.art }
        if new.photo != old.photo { update.photo = new.photo }
        if new.buttonNext != old.buttonNext { update.buttonNext = new.buttonNext }
        if new.look != old.look { update.look = new.look }
        if new.dots != old.dots { update.dots = new.dots }
        if new.inksMixed != old.inksMixed { update.inksMixed = new.inksMixed }
        if new.moulding != old.moulding { update.moulding = new.moulding }
        return update
    }
}

/// What a further frame's state is said to be, from what the server knows:
/// such a frame is asleep with its Wi-Fi off but for the half minute it asks.
enum ExtraFrameState {
    /// Its batteries' tile: the ring's level, and the line under it.
    static func batteryNote(_ view: ExtraFrameView) -> String {
        guard let seen = view.seen else { return "ramka jeszcze się nie odezwała" }
        if view.isPushed {
            if seen.charging == true { return "ładuje się" }
            guard seen.battery != nil else { return "brak odczytu" }
            return view.batteryLow ? "naładuj ją wkrótce" : "na baterii"
        }
        if seen.usb == true { return seen.charging == true ? "ładuje się" : "na kablu USB" }
        guard let millivolts = seen.batteryMv else { return "brak odczytu" }
        let volts = (Double(millivolts) / 1000).formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "pl_PL")))
        if millivolts < 4000 { return "\(volts) V · wymień baterie, obraz już się nie zmienia" }
        if view.batteryLow { return "\(volts) V · wymień baterie wkrótce" }
        return "\(volts) V"
    }

    /// Wi-Fi arcs (0-3) by the signal's strength when it last asked.
    static func arcs(_ rssi: Int?) -> Int? {
        guard let rssi else { return nil }
        if rssi >= -60 { return 3 }
        if rssi >= -72 { return 2 }
        if rssi >= -82 { return 1 }
        return 0
    }

    static func signal(_ rssi: Int?) -> String {
        switch arcs(rssi) {
        case 3: "mocny sygnał"
        case 2: "dobry sygnał"
        case 1: "słaby sygnał"
        case 0: "bardzo słaby sygnał"
        default: "brak odczytu"
        }
    }

    /// Why the frame woke when it last asked.
    static func wakeup(_ seen: ExtraSeen?) -> String? {
        switch seen?.wakeup {
        case "timer": "o swojej porze"
        case "button": "przycisk z tyłu"
        case "motion": "poruszenie ramki"
        case "reset": "po włączeniu"
        default: nil
        }
    }

    /// The frame asked for nothing when it was to, long enough to say so;
    /// or its batteries are too low for it to change its picture.
    static func troubled(_ view: ExtraFrameView) -> Bool {
        view.missed || empty(view)
    }

    /// Under 4.0 V the frame no longer changes its picture.
    static func empty(_ view: ExtraFrameView) -> Bool {
        guard let seen = view.seen, seen.usb != true, let millivolts = seen.batteryMv else { return false }
        return millivolts < 4000
    }

    /// The one sentence on what the frame does, on its page.
    static func sentence(_ view: ExtraFrameView) -> String {
        if view.seen == nil { return "Czeka na pierwsze połączenie" }
        if view.isPushed { return linked(view) }
        if empty(view) { return "Baterie wyczerpane · obraz się nie zmienia" }
        if view.missed { return "Nie odezwała się o swojej porze" }
        if let wake = When.at(view.nextWakeAt) { return "Śpi · pobudka \(wake)" }
        return "Śpi · obudzi ją przycisk z tyłu"
    }

    /// Of a frame its pictures are sent to: what its maker's cloud says.
    private static func linked(_ view: ExtraFrameView) -> String {
        switch view.seen?.link {
        case "SHUTDOWN": return "Wyłączona"
        case "SLEEPING": return "Śpi"
        case "ONLINE" where !view.missed: return view.sending == true ? "Obraz jest w drodze" : "Połączona"
        default: return "Brak połączenia z ramką"
        }
    }

    /// What stands in a work's place where the frame shows none.
    static func withoutWork(_ view: ExtraFrameView) -> String {
        switch view.currentWhat {
        case "chart": "Plansza barw"
        case "trial": view.isPushed ? "Próba barw" : "Próba wyglądu"
        default: "Jeszcze nic"
        }
    }

    /// The same in its block on Ramka: when its picture changes.
    static func blockSentence(_ view: ExtraFrameView) -> String {
        if view.seen == nil { return "Czeka na pierwsze połączenie" }
        if view.isPushed {
            guard view.seen?.link == "ONLINE", !view.missed, view.sending != true,
                  let change = When.schedule(view.nextChangeAt) else { return linked(view) }
            return "Zmiana \(change)"
        }
        if empty(view) { return "Baterie wyczerpane" }
        if view.missed { return "Nie odezwała się o swojej porze" }
        if let change = When.schedule(view.nextChangeAt) { return "Zmiana \(change)" }
        return "Śpi"
    }

    /// What waits for the frame to wake, in words; nil: nothing does.
    static func waiting(_ view: ExtraFrameView) -> String? {
        if view.isPushed {
            guard view.waitingWhat != nil else { return nil }
            return view.waiting.map { "Czeka na wysłanie: \($0.shownTitle)" } ?? "Czeka na wysłanie: nowy obraz"
        }
        switch view.waitingWhat {
        case "chart": return "Czeka na pobudkę: plansza barw"
        case .some:
            guard let title = view.waiting?.shownTitle else { return "Czeka na pobudkę: nowy obraz" }
            return "Czeka na pobudkę: \(title)"
        case nil: return nil
        }
    }
}
