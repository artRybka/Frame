import SwiftUI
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

    /// A work on the whole screen, opened from its card, from whichever
    /// tab (Mateusz 2026-12-03 00:47: "dodaj obrót ekranu także do widoku
    /// pełnego ekranu (ten gdzie się wchodzi z karty dzieła)").
    /// Counted: a whole screen opened over another one (a detail of the
    /// work) closing leaves the one under it turning.
    static var viewersUp = 0 {
        didSet {
            guard (viewersUp > 0) != (oldValue > 0) else { return }
            changed()
        }
    }

    /// Cards on the screen, from whichever tab (Mateusz 2026-12-03 07:15:
    /// "karta dzieła - skoro już tak dobrze działa, to pozwólmy na jej
    /// obracanie wszędzie, nie tylko w trybie galerii").
    static var cardsUp = 0 {
        didSet {
            guard (cardsUp > 0) != (oldValue > 0) else { return }
            changed()
        }
    }

    /// Screens that stand upright wherever they are opened: the crop, the
    /// camera of a work of his own, the crops' check and lessons.
    static var uprightsUp = 0 {
        didSet {
            guard (uprightsUp > 0) != (oldValue > 0) else { return }
            changed()
        }
    }

    /// The whole app turns with the phone (Mateusz 2026-12-03 08:34:
    /// "Skoro efekt poziomu jest tak dobry, spróbujmy wprowadzić go w całej
    /// aplikacji, tj. całe odkrywaj, playlisty, ramka i szukaj"), but for
    /// the screens that stand upright. Off until he has seen every tab on
    /// its side live: a switch in Konfiguracja → Wyświetlanie
    /// (`TurningSection`; 12:00: "muszę to zobaczyć na żywo"), or
    /// `-turnEverywhere YES` (the probe).
    static var everywhere: Bool { UserDefaults.standard.bool(forKey: everywhereKey) }
    static let everywhereKey = "turnEverywhere"

    /// The switch moved: the screen shown may now turn, or stands up again.
    static func everywhereSwitched() { changed() }

    private static var turns: Bool {
        if everywhere { return (uprightsUp == 0 && !coverUp) || viewersUp > 0 }
        return ((galleryUp || cardsUp > 0) && !coverUp) || viewersUp > 0
    }

    /// Away from the screen (the scene not active): held the way it lies.
    /// Left free, the system turned the app in the background to stand it
    /// up with the home screen, laying it out anew there, and killed it
    /// after ten seconds of that (TestFlight 1.145.515, Mateusz 2026-12-03
    /// 16:22: 0x8BADF00D, "scene-update watchdog", "ProcessVisibility:
    /// Background"). Back on the screen it turns with the phone again.
    private static var held: UIInterfaceOrientationMask?

    /// The scene came to the screen or left it (`RootView`'s scene phase).
    static func scene(active: Bool) {
        if active {
            guard held != nil else { return }
            held = nil
        } else {
            guard held == nil else { return }
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            let lies: UIInterfaceOrientationMask = switch scene?.effectiveGeometry.interfaceOrientation {
            case .landscapeLeft: .landscapeLeft
            case .landscapeRight: .landscapeRight
            default: .portrait
            }
            held = lies
        }
        changed()
    }

    static var mask: UIInterfaceOrientationMask { held ?? (turns ? .allButUpsideDown : .portrait) }

    private static func changed() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                // And what is shown over it (the whole screen opened from
                // a card is a controller of its own).
                var shown = window.rootViewController
                while let controller = shown {
                    controller.setNeedsUpdateOfSupportedInterfaceOrientations()
                    shown = controller.presentedViewController
                }
            }
            if held == nil, !turns, scene.effectiveGeometry.interfaceOrientation != .portrait {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
            }
        }
    }
}

/// A screen that stands upright wherever it is opened (`Turning.uprightsUp`).
struct StandsUpright: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear { Turning.uprightsUp += 1 }
            .onDisappear { Turning.uprightsUp = max(Turning.uprightsUp - 1, 0) }
    }
}

extension View {
    func standsUpright() -> some View { modifier(StandsUpright()) }
}
