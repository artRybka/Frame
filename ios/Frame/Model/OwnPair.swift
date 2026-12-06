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
/// So far the scan only takes them, when its last side has its
/// photograph and the room's tracking is done with the camera
/// (`OwnCameraSession.lampPair`), and sends them with what it was made of
/// (`OwnSources`); nothing of a scan changes by them. The lamp lit as a
/// torch and as a flash are both taken: which of them the camera keeps to
/// the light it is told is what the first pairs are to show.
enum OwnPair {
    /// The photographs are taken.
    static let takes = true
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
    static let names = ["room", "torch", "flash"]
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
