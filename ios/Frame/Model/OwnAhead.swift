import UIKit

/// What is made of a scan's first photograph while he walks round the
/// work (Mateusz 2026-12-06 18:01 UTC: "Zastanów się jak możemy
/// przyspieszyć, uprościć proces robienia skanu bez straty jakości"):
/// the colour chart read in its sensor's light and the work looked for
/// by the phone's model. Both waited for the camera to close, some 2.7 s
/// of his scans of that day under "Ustawiam barwy według karty…", while
/// the phone had nothing to do for the fifteen seconds of the arc. The
/// same two as before, of the same photograph: only sooner.
struct OwnAhead {
    /// The first photograph's file: whose these are.
    let file: Data
    /// The photograph in its chart's colours (`PhoneChart.make`); none
    /// where the camera gave no sensor's light or no chart is in it.
    let chart: Task<PhoneChart.Made?, Never>
    /// The work the phone's model found in it (`OwnLocalCut.find`).
    let cut: Task<OwnLocalCut.Found?, Never>

    /// The room's light as this photograph tells it (`OwnEven.twice`, by
    /// the corners the model found or the camera's outline, `reads`), and
    /// whether the wall tells it
    /// surely; none where nothing tells it. In the phone's own picture
    /// and not in the chart's colours: read beside the room's tracking
    /// the chart takes 8.7 to 9 s (2.5 s once the camera is closed), his
    /// arcs of 2026-12-06 were walked in 8 to 13, and no scan of
    /// 1.145.562 had its light in time to spare its pair. The chart is
    /// kept out of the wall by where the camera saw it (`seen`), and
    /// this light only says whether the wall is sure: what the scan is
    /// evened by is read anew in the picture he sees. Where the wall about the work
    /// tells it surely (`spares`), the scan's pair with the phone's flash
    /// is not taken (Mateusz 2026-12-06 18:25 UTC: "na pewno 5 jeżeli
    /// zadziała"; 20:26: "Wolę szybszy skan gdy błysk nie jest
    /// potrzebny"; `OwnPair.spared`): the pair is for where no wall and
    /// no mount tells the light, and a second witness beside a wall
    /// whose word is not the same from a little further out. A mount's
    /// word spares no pair: under glass the room lies on it in this
    /// photograph, and his cows' pair was the one that bore their mount
    /// out.
    let light: Task<Light, Never>

    /// What the first photograph tells of the room's light.
    struct Light: Equatable, Sendable {
        var field: ScanCore.Even?
        /// A wall's word, the same from a ring further out (`OwnEven.settled`).
        var sure = false
        /// Seconds after the photograph it was known.
        var seconds = 0.0
        /// Why it tells nothing: the model found no work (`cut`), its
        /// corners lean as the camera's outline did not (`outline`), the
        /// photograph was let go of (`dropped`), no wall tells (`wall`).
        var why: String?
        /// "outline" where it was read by what the camera followed and
        /// not by the model's corners (`reads`).
        var by: String?

        /// What the scan notes of it (`first_light`).
        var told: [String: Any] {
            var said: [String: Any] = ["sure": sure, "seconds": (seconds * 100).rounded() / 100]
            if let field {
                said["spread"] = field.spread
                said["left"] = field.left
                said["sides"] = field.sides
                said["border"] = field.border
            }
            if let why { said["why"] = why }
            if let by { said["by"] = by }
            return said
        }
    }

    /// `raw`: the sensor's light of the photograph (ProRAW), where the
    /// camera gave it; `picture`: the photograph upright; `outline`: what
    /// the camera followed as it took it (the model's corners are doubted
    /// by it, `OwnLocalCut.borneOut`); `seen`: where it saw a colour
    /// chart's patches.
    init(file: Data, raw: Data?, picture: UIImage, outline: [[Double]]? = nil, seen: [[Double]]? = nil) {
        self.file = file
        // Below the room's tracking, which the side photographs need now;
        // whoever waits for it lifts it.
        let chart = Task.detached(priority: .utility) { () -> PhoneChart.Made? in
            guard let raw else { return nil }
            return try? PhoneChart.make(raw: raw, picture: file)
        }
        let cut = Task { await OwnLocalCut.find(file: file, picture: picture) }
        self.chart = chart
        self.cut = cut
        let aspect = Double(picture.size.width / max(picture.size.height, 1))
        let began = ProcessInfo.processInfo.systemUptime
        light = Task.detached(priority: .utility) { () -> Light in
            func said(_ field: ScanCore.Even?, sure: Bool = false, why: String? = nil, by: String? = nil) -> Light {
                Light(field: field, sure: sure, seconds: ProcessInfo.processInfo.systemUptime - began, why: why, by: by)
            }
            let found = await cut.value
            guard let reads = Self.reads(found, outline: outline, aspect: aspect) else {
                return said(nil, why: found == nil ? "cut" : "outline")
            }
            guard !Task.isCancelled else { return said(nil, why: "dropped") }
            let told = OwnEven.twice(in: picture, work: reads.work, surround: reads.surround, chart: seen)
            return said(told.field, sure: told.sure, why: told.field == nil ? "wall" : nil, by: reads.by)
        }
    }

    /// The corners the first photograph's light is read by: the model's
    /// where it found the work and the camera's outline bears them out,
    /// else what the camera followed itself (`by` "outline"). In his two
    /// scans of 1.145.563 the model found no work in one (a canvas with a
    /// colour chart above it) and took the chart for a part of the other,
    /// so neither had its light and both took their pairs, though the
    /// wall of the first was sure by his corners. The outline is what the
    /// first photograph was taken by: in his scans of 2026-12-05 to 07 a
    /// wall that was sure by it told the light within 1.5 % of the same
    /// wall by his own corners (0d26, 81d2, b709, 70ea, 30bd). This light
    /// only says whether the pair is taken; what the scan is evened by is
    /// read by his corners.
    static func reads(_ found: OwnLocalCut.Found?, outline: [[Double]]?, aspect: Double)
        -> (work: [[Double]], surround: [[Double]]?, by: String?)? {
        if let found, OwnLocalCut.borneOut(found.work, by: outline, aspect: aspect) {
            return (found.work, OwnEven.held(found.surround, about: found.work), nil)
        }
        guard let seen = PhoneScan.valid(outline) else { return nil }
        return (seen, nil, "outline")
    }

    /// Whether `light` spares the scan its pair: the wall told it, the
    /// same from a little further out. (However uneven: his Girl with a
    /// Pearl of 2026-12-08 was sure at 3.1 times in this photograph and
    /// had no field in the scan made, its wall past the picture's white;
    /// that wall is read in the photograph's light since,
    /// `OwnEven.twice(light:)`.)
    static func spares(_ light: Light?) -> Bool {
        guard let light, let field = light.field else { return false }
        return light.sure && !field.border && !field.lamp
    }

    /// What stays of `was` when the scan's photographs so far begin with
    /// `first` (nil: the scan is begun anew, or is not made here): itself
    /// where it is that photograph's, and nothing, let go of, where it is
    /// not. (1.145.560 let go of it at every side photograph, two seconds
    /// after the first: the chart was read a second time when the camera
    /// closed, as before, and nothing was sooner.)
    static func kept(_ was: OwnAhead?, first: Data?) -> OwnAhead? {
        guard let was else { return nil }
        guard let first, was.file == first else {
            was.drop()
            return nil
        }
        return was
    }

    /// The photograph was let go of: what is still being made is not waited for.
    func drop() {
        chart.cancel()
        cut.cancel()
        light.cancel()
    }
}
