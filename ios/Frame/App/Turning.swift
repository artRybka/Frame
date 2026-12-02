import UIKit

/// Which way the app may be turned: only Galeria, its works and its grid,
/// lies on its side with the phone (Mateusz 2026-12-02: "Telefon po
/// obróceniu pokazywałby galerię, ale dzieła kadrowane byłyby w poziomie.
/// Obrócenie dynamicznie zamieniałoby na widok pionowy. Podobnie dla
/// siatki dzieł."). Everything else stands upright; left for it while the
/// phone lies on its side, the app is turned back upright at once.
@MainActor enum Turning {
    /// Galeria is on the screen with nothing over it.
    static var galleryUp = false {
        didSet {
            guard galleryUp != oldValue else { return }
            changed()
        }
    }

    static var mask: UIInterfaceOrientationMask { galleryUp ? .allButUpsideDown : .portrait }

    private static func changed() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
            if !galleryUp, scene.effectiveGeometry.interfaceOrientation != .portrait {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
    }
}
