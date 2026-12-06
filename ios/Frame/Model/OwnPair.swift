import Foundation

/// The work from a side as the sensor took it, without the phone's lamp
/// and with it, one after the other from one place (Mateusz 2026-12-06
/// 11:47 UTC: "Zastanów się też czy boczne zdjęcia z lampą nie są dla nas
/// przydatne do składania obrazu").
///
/// The room tracking's pictures with the lamp (`OwnLamp`) showed where a
/// glass's reflections are and could not take them off: that camera makes
/// every picture its own way, and three ways of bringing its tones to the
/// first photograph's left a tint on the mount and took off two or three
/// times the light the scan of the three does (his cows of 2026-12-06,
/// 1.145.554). The sensor's light has no such way of its own: the room in
/// the glass is the same in both photographs of a pair, so what the lamp
/// adds is the work without it, and the photograph without the lamp over
/// that is the room's light on the work itself, glass or none. A pair by
/// the phone's own Camera, a little apart in place and time, bore the
/// first out.
///
/// The scan takes them when its last side has its photograph and the
/// room's tracking is done with the camera (`OwnCameraSession.lampPair`),
/// and sends them with what it was made of (`OwnSources`).
///
/// His five scans of 2026-12-06 (1.145.558) showed what a pair is good
/// for. The room's light: the flash lights evenly within the lens's view,
/// so where it falls on the work is known from where the phone stood, and
/// the room's photograph over the flash's light alone told how the
/// room's light leans across his cows to 5–6 % of what their mount said
/// (nothing done left 16 %). Where no wall and no mount tells the light,
/// the pair does (`OwnPairLight`, the core's `frame_scan_even_lamp`, the
/// server's `evenness.by_lamp`). The torch has a narrow beam and was a
/// third off: it is no longer taken. The reflections: taking them off by
/// the pair came out worse than the scan of the three (the pair is from
/// the side, where a mount and what is under it lie otherwise on each
/// other, and the lamp's light is of another colour than the room's):
/// the scan of the three stays.
///
/// A ProRAW's numbers are not the sensor's as they stand: each photograph
/// says in its DNG how much lighter it is to be shown (the baseline
/// exposure, from −1.6 to +4.7 stops in his fifteen), and keeps its red
/// and blue in its own white balance. Two photographs are at one measure
/// by their times, their gains and that number, in their green alone.
enum OwnPair {
    /// The photographs are taken.
    static let takes = true
    /// They are left out where the wall told the room's light surely in
    /// the scan's first photograph (`OwnAhead.spares`; Mateusz 2026-12-06
    /// 18:25 UTC: "na pewno 5 jeżeli zadziała"; 20:26: "Wolę szybszy skan
    /// gdy błysk nie jest potrzebny"). The pair is what showed that a
    /// wall's own word can be wrong (his bridge of that day: 3.3 times by
    /// the wall, 2.15 by the flash, and 1.9 by the same wall read a
    /// little further from the canvas's shadow), so a wall spares it only
    /// where it reads the same from that little further out
    /// (`OwnEven.twice`); what the first photograph told is in the scan's
    /// note (`first_light`).
    static let spared = true
    /// With the lamp the camera lets in this many times less light.
    static let less = 4.0
    /// The camera that the room's tracking had has its focus and light
    /// this long after (seconds), the light it is asked for this long
    /// after, and the lamp is fully on this long after.
    static let settles: TimeInterval = 0.6
    static let exposes: TimeInterval = 0.25
    static let lights: TimeInterval = 0.4
    /// A pair not taken in this long is given up, and the scan goes on.
    static let patience: TimeInterval = 12
    /// A photograph of at least this many pixels, and the least there is
    /// of those: what a pair tells is broad, and the hand moves the less
    /// between two the sooner they are written.
    static let pixels = 8_000_000

    /// What each photograph is, in the order they are taken: the room as
    /// it is, the lamp lit as a torch, the lamp as a flash.
    static let names = ["room", "flash"]
}

/// One pair: the photographs (DNG) and what the phone knew at each.
struct OwnPairShot: Sendable {
    struct Frame: Sendable {
        /// Which of `OwnPair.names` it is.
        var name: String
        var file: Data
        /// What the camera was asked for and what the photograph says it
        /// had (seconds, gain).
        var told: [String: Double] = [:]
    }

    var frames: [Frame] = []
    /// From how far to the side (degrees; negative: the work's left).
    var angle = 0.0

    /// As the scan's note has it (JSON; what is no number is left out).
    var told: [String: Any] {
        [
            "angle": angle.isFinite ? angle : 0,
            "frames": frames.map { frame -> [String: Any] in
                var one: [String: Any] = frame.told.filter { $0.value.isFinite }
                one["name"] = frame.name
                one["bytes"] = frame.file.count
                return one
            },
        ]
    }

    /// The photographs by the names the server keeps them under.
    var files: [(name: String, data: Data)] {
        frames.filter { OwnPair.names.contains($0.name) }.map { ("pair-\($0.name).dng", $0.file) }
    }
}
