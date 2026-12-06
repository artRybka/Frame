import Foundation

/// The room's light on a work measured with the phone's own lamp, for
/// works that hang on no plain wall and have no mount to tell it
/// (`OwnEven`; Mateusz 2026-12-06 09:58 UTC: "Zastanów się jak możemy
/// wyrównywać światło dla dzieł które nie wiszą na jednolitej ścianie",
/// 10:02: "Spróbujmy 2"). A picture with the lamp less the same without it
/// is the work in the lamp's light alone, which is known from where the
/// phone stands; the picture without it over that is the room's light,
/// whatever is painted there. His five pairs of that morning, taken with
/// the phone's own Camera, agreed with the wall to a tenth: the camera set
/// its light anew for the lamp and did not say by how much, and the lamp
/// glared on the paint from so little to the side.
///
/// So far the scan only takes the pictures (`OwnArSession.lamp`): where
/// each side has its photograph, with the camera's light set by hand and
/// noted, from the farthest he stands to the side. They go to the server
/// with what the scan was made of (`OwnSources`), and nothing of a scan
/// changes by them until they have agreed with the wall and the mount on
/// his own scans.
enum OwnLamp {
    /// The pictures are taken.
    static let measures = true
    /// With the lamp the camera lets in this many times less light than
    /// it does for the room, and then this many: the lamp is some one to
    /// five times the room's light by a window, and far more in a dim room.
    static let less = [4.0, 16.0]
    /// The camera has the light it was asked for this long after
    /// (seconds), and the lamp is fully on this long after.
    static let settles: TimeInterval = 0.25
    static let lights: TimeInterval = 0.35
    /// No more of them in one scan than this: one from each side.
    static let most = 2

    /// What each picture is, in the order they are taken: the room as the
    /// side photographs have it, the room with less light let in, the lamp
    /// with the same, the lamp with less still.
    static let names = ["room", "dark", "lit", "less"]

    /// The camera's time and gain for `by` times less light: the gain
    /// first, down to the least it has (the room's lamps flicker, and a
    /// short time catches them between two flashes), then the time.
    static func lower(
        seconds: Double, iso: Double, by: Double, isoLeast: Double, secondsLeast: Double
    ) -> (seconds: Double, iso: Double) {
        guard seconds > 0, iso > 0, by > 1 else { return (seconds, iso) }
        let gain = max(min(isoLeast, iso), iso / by)
        let left = by * gain / iso
        return (max(min(secondsLeast, seconds), seconds / left), gain)
    }
}

/// One measuring: the pictures and what the phone knew at each.
struct OwnLampShot: Sendable {
    struct Frame: Sendable {
        /// Which of `OwnLamp.names` it is.
        var name: String
        var file: Data
        /// What the camera was asked for and what the picture says it
        /// had (seconds, gain), whether the lamp was on, and where the
        /// phone was in the room (its camera's place and optics, as the
        /// room's tracking gives them).
        var told: [String: Double] = [:]
        var pose: [Double] = []
        var optics: [Double] = []
    }

    var frames: [Frame] = []
    /// From how far to the side (degrees; negative: the work's left).
    var angle = 0.0
    /// The pinned work's corners in the room (metres; top left, top
    /// right, bottom right, bottom left).
    var work: [[Double]] = []

    /// As the scan's note has it (JSON; what is no number is left out).
    var told: [String: Any] {
        [
            "angle": angle.isFinite ? angle : 0,
            "work": work,
            "frames": frames.map { frame -> [String: Any] in
                var one: [String: Any] = frame.told.filter { $0.value.isFinite }
                one["name"] = frame.name
                one["pose"] = frame.pose.map { $0.isFinite ? $0 : 0 }
                one["optics"] = frame.optics.map { $0.isFinite ? $0 : 0 }
                return one
            },
        ]
    }

    /// The pictures by the names the server keeps them under, as the
    /// `number`-th measuring of a scan (1, 2).
    func files(number: Int) -> [(name: String, data: Data)] {
        frames.filter { OwnLamp.names.contains($0.name) }.map { ("lamp\(number)-\($0.name).jpg", $0.file) }
    }
}
