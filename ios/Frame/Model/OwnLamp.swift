import Foundation

/// The work in the light of the phone's own lamp (Mateusz 2026-12-06
/// 09:58 UTC: "Zastanów się jak możemy wyrównywać światło dla dzieł
/// które nie wiszą na jednolitej ścianie", 10:02: "Spróbujmy 2"; 11:47:
/// "Zastanów się też czy boczne zdjęcia z lampą nie są dla nas przydatne
/// do składania obrazu"). Where a side has its photograph the room
/// tracking's camera is told to let in little light and the lamp is lit:
/// the picture is then the work in the lamp's light almost alone, which
/// is known from where the phone stands, and the room's reflections in a
/// glass before the work are all but gone from it (the lamp's own lies
/// off the work from so far to the side).
///
/// His eight scans of 2026-12-06 (1.145.554) showed what such pictures
/// are good for. The room's light: the room's picture over the lamp's is
/// how the room's light goes across the work, whatever is painted there,
/// and from both sides together it agreed with the wall or the mount to
/// 7–8 %, not yet as near as those are (2–5 %). (The picture with the
/// lamp less the one without tells nothing: the tracking's camera makes
/// every picture about as light, whatever light it is told to let in.)
/// The reflections: behind glass the lamp's pictures were cleaner than
/// the scan made of the three; on oil paint the lamp from the side lays
/// a sheen on dark glossy paint, and they are of no use.
///
/// His five scans of 2026-12-06 (1.145.558) had the sensor's own light
/// from one place without the lamp and with it (`OwnPair`), and that
/// tells the room's light better than these: the pictures are no longer
/// taken, and a scan is the shorter for it. What is here still gives the
/// pair its way of letting less light in (`lower`).
enum OwnLamp {
    /// The pictures are taken.
    static let measures = false
    /// With the lamp the camera lets in this many times less light than
    /// it does for the room.
    static let less = 16.0
    /// The camera has the light it was asked for this long after
    /// (seconds), the lamp is fully on and the camera's light as asked
    /// this long after, and the sharp picture is waited for this long.
    static let settles: TimeInterval = 0.25
    static let lights: TimeInterval = 0.4
    static let patience: TimeInterval = 2
    /// No more of them in one scan than this: one from each side.
    static let most = 2

    /// What each picture is, in the order they are taken: the room as the
    /// side photographs have it, the lamp with little light let in as the
    /// tracking's running picture has it, and the same as its sharpest.
    static let names = ["room", "less", "high"]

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
