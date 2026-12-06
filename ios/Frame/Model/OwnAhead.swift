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
    /// the corners the model found and in the chart's colours where there
    /// are any), once both are there, and whether the wall tells it
    /// surely; none where nothing tells it. Where the wall about the work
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
    }

    /// `raw`: the sensor's light of the photograph (ProRAW), where the
    /// camera gave it; `picture`: the photograph upright; `outline`: what
    /// the camera followed as it took it (the model's corners are doubted
    /// by it, `OwnLocalCut.borneOut`).
    init(file: Data, raw: Data?, picture: UIImage, outline: [[Double]]? = nil) {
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
        light = Task.detached(priority: .utility) { () -> Light in
            guard let found = await cut.value, OwnLocalCut.borneOut(found.work, by: outline, aspect: aspect)
            else { return Light() }
            let made = await chart.value
            guard !Task.isCancelled else { return Light() }
            let told = OwnEven.twice(
                in: made?.shown ?? picture, work: found.work,
                surround: OwnEven.held(found.surround, about: found.work), chart: made?.chart.corners
            )
            return Light(field: told.field, sure: told.sure)
        }
    }

    /// Whether `light` spares the scan its pair: the wall told it, the
    /// same from a little further out.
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
