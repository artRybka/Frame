import UIKit

/// Which way the app may be turned: only Galeria, its works and its grid,
/// lies on its side with the phone (Mateusz 2026-12-02: "Telefon po
/// obróceniu pokazywałby galerię, ale dzieła kadrowane byłyby w poziomie.
/// Obrócenie dynamicznie zamieniałoby na widok pionowy. Podobnie dla
/// siatki dzieł."), and the cards opened from it, laid in two columns
/// (Mateusz 2026-12-03 00:10: "na pewno trzeba dorobić kartę w 2
/// kolumnach"). Everything else stands upright, and so do the cut and the
/// camera opened over a card (`coverUp`); left for it while the phone lies
/// on its side, the app is turned back upright at once.
@MainActor enum Turning {
    /// Galeria is on the screen, or a card opened from it.
    static var galleryUp = false {
        didSet {
            guard galleryUp != oldValue else { return }
            changed()
        }
    }

    /// Over a card, a screen that stands upright (the cut, the camera).
    static var coverUp = false {
        didSet {
            guard coverUp != oldValue else { return }
            changed()
        }
    }

    private static var turns: Bool { galleryUp && !coverUp }

    static var mask: UIInterfaceOrientationMask { turns ? .allButUpsideDown : .portrait }

    private static func changed() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            if !turns, scene.effectiveGeometry.interfaceOrientation != .portrait {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
    }
}
