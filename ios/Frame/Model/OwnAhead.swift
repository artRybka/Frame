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

    /// `raw`: the sensor's light of the photograph (ProRAW), where the
    /// camera gave it; `picture`: the photograph upright.
    init(file: Data, raw: Data?, picture: UIImage) {
        self.file = file
        // Below the room's tracking, which the side photographs need now;
        // whoever waits for it lifts it.
        chart = Task.detached(priority: .utility) { () -> PhoneChart.Made? in
            guard let raw else { return nil }
            return try? PhoneChart.make(raw: raw, picture: file)
        }
        cut = Task { await OwnLocalCut.find(file: file, picture: picture) }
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
    }
}
