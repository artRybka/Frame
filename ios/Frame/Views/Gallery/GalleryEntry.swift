import SwiftUI
import UIKit

/// The way into Galeria from another tab (Mateusz 2026-11-30, variant B:
/// "Dzieło wyrasta jak karta"). The page left steps back into the dark,
/// the tab bar slides down off the screen, and the work rises over them
/// as a card that grows to the whole screen.
///
/// The tabs change at once and have nothing of their own to show for it,
/// so it is drawn as `GalleryView.leaveForDiscover` is: the screen as it
/// was is laid under the window's own view (Galeria by then), and that
/// view is the card. The card waits, hidden, till Galeria shows its work
/// (`ready`): till then only the page stepping back is seen, never a
/// black screen with a spinner.
@MainActor
enum GalleryEntry {
    /// Galeria shows its work on the whole screen (`GalleryView`).
    static var ready = false
    /// Galeria was left in its grid, which has the tab bar.
    static var inGrid = false

    /// The card's start: this much of the screen, this share of the
    /// screen down (from below its foot: it comes up where the bar went
    /// down, and never fades in over the page; faded in, the page was
    /// seen through it as Odkrywaj fading into the work, the probe's
    /// fifth run).
    static let cardScale: CGFloat = 0.86
    static let cardDrop: CGFloat = 0.62
    /// The page left: how far it steps back and how dark it gets.
    static let pageScale: CGFloat = 0.94
    static let pageDark: CGFloat = 0.75
    /// The longest the card waits for Galeria's work.
    static let patience: Duration = .milliseconds(900)
    /// How long the page takes to step back, and the card to rise: short,
    /// the way in is a step and not a show (Mateusz 2026-12-04: "Wejście w
    /// moduł Galeria - jest trochę za wolne", the animation itself; it took
    /// 0.4 s and 0.3 s + 0.6 s before).
    static let stepBack: TimeInterval = 0.28
    static let riseTime: TimeInterval = 0.4
    /// The least the page is seen stepping back before the card comes.
    static let least: Duration = .milliseconds(150)

    private static var playing = false

    /// Galeria made before its tab is first chosen (`prebuild`).
    static private(set) var prebuilding = false
    private static weak var cover: UIView?

    /// Galeria made soon after the start, so the first way in is as quick
    /// as the next (Mateusz 2026-12-04 22:29 UTC: "popraw także to czekanie
    /// po starcie"). Chosen first, its tab built it then, which held the
    /// main thread 0.24–0.67 s and kept the card waiting for its work
    /// 0.5–1.1 s after the tap (the films of 2026-12-04).
    ///
    /// SwiftUI builds a tab only once it is chosen (the tab bar's view
    /// controllers are empty hosts till then: the probe of 2026-12-04), so
    /// it is chosen, under a picture of the screen as it is: once no finger
    /// has touched it for a while, Galeria is chosen, made and laid at its
    /// work, and the tab left is chosen again before the picture goes.
    /// Meanwhile Galeria is not up (`onScreen`): no looks are counted,
    /// nothing cut ahead, the joke not asked, the phone not turned with it.
    static func prebuild(choose: @escaping (Bool) -> Void) async {
        guard !ready, !playing, cover == nil else { return }
        TouchClock.install()
        // A quiet moment: no finger for 1.2 s (the picture would hold a
        // scroll still), given up after 20 s.
        let giveUp = ContinuousClock.now + .seconds(20)
        while TouchClock.since < 1.2 || TouchClock.down {
            guard ContinuousClock.now < giveUp, !Task.isCancelled else { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard !ready, !playing, UIApplication.shared.applicationState == .active,
              let window = scenes.first?.keyWindow ?? scenes.first?.windows.first,
              let shot = window.snapshotView(afterScreenUpdates: false)
        else { return }
        let start = ContinuousClock.now
        GalleryLog.note("prebuild: Galeria chosen under a picture of the screen")
        shot.frame = window.bounds
        // Touches go to the picture, not to Galeria under it.
        shot.isUserInteractionEnabled = true
        shot.accessibilityElementsHidden = true
        window.addSubview(shot)
        cover = shot
        prebuilding = true
        choose(true)
        let until = ContinuousClock.now + .seconds(3)
        while !ready, ContinuousClock.now < until {
            try? await Task.sleep(for: .milliseconds(16))
        }
        GalleryLog.note("prebuild: \(ready ? "ready" : "not ready") after \(ContinuousClock.now - start)")
        choose(false)
        // The tab left drawn again before its picture goes.
        try? await Task.sleep(for: .milliseconds(50))
        prebuilding = false
        shot.removeFromSuperview()
        GalleryLog.note("prebuild: done after \(ContinuousClock.now - start)")
    }

    /// Called as the tab is chosen, in place of the change (`change`):
    /// the screen as it is now is what steps back, and the tab changes
    /// once it is taken.
    static func play(then change: @escaping () -> Void) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard !playing, !inGrid, !UIAccessibility.isReduceMotionEnabled,
              let window = scenes.first?.keyWindow ?? scenes.first?.windows.first,
              let root = window.rootViewController?.view,
              // What the window holds the app in: on iOS 27 the root view
              // lies in a shadow view of the system's (the probe's log,
              // 2026-11-30), and that is the card.
              let card = holder(of: root, in: window)
        else { return change() }
        // All of it taken now, in this turn: the tab bar has chosen
        // Galeria already, and the screen is Galeria's from the next
        // frame (the probe's third run: a page taken 34 ms later was
        // black, Galeria being made).
        let tabBar = find(UITabBar.self, in: root).flatMap { !$0.isHidden && $0.alpha > 0 ? $0 : nil }
        guard let page = window.snapshotView(afterScreenUpdates: false) else { return change() }
        playing = true
        let shape = tabBar.map { capsule(of: $0, in: window) }
        let bar = shape.flatMap { barShot(in: window, capsule: $0) }
        // Where the bar was, the page goes on under it: the strip just
        // above it, blurred, laid on the page in the capsule's shape.
        if let shape, bar != nil, let cover = patch(in: window, under: shape) { page.addSubview(cover) }
        run(window: window, card: card, page: page, bar: bar, change: change)
    }

    private static func run(window: UIWindow, card: UIView, page: UIView, bar: UIView?, change: @escaping () -> Void) {
        GalleryLog.note("entry: \(ready ? "ready" : "waits for its work")\(bar == nil ? ", no bar" : "")")
        let bounds = window.bounds
        let corner = ScreenCorner.radius(of: bounds.size)

        // The page left, under the app, and its shade.
        let back = UIView(frame: bounds)
        back.backgroundColor = .black
        back.isUserInteractionEnabled = false
        page.frame = bounds
        page.layer.cornerCurve = .continuous
        page.layer.masksToBounds = true
        back.addSubview(page)
        let shade = UIView(frame: bounds)
        shade.backgroundColor = .black
        shade.alpha = 0
        page.addSubview(shade)
        // Over the app while Galeria is made: the app is drawn as ever
        // under it (hidden by alpha, its pages were asked to the work 19
        // times before they lay there: the probe's fourth run).
        window.addSubview(back)
        if let bar { window.addSubview(bar) }
        let start = ContinuousClock.now
        // Galeria ready already at the tap (chosen before, or warmed): its
        // pages lie at the work, and the card need not wait for them.
        let readyAtTap = ready

        UIView.animate(withDuration: stepBack, delay: 0, options: [.curveEaseOut]) {
            page.transform = CGAffineTransform(scaleX: pageScale, y: pageScale)
            page.layer.cornerRadius = corner
            shade.alpha = pageDark
        }
        if let bar {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut]) {
                bar.transform = CGAffineTransform(translationX: 0, y: bar.bounds.height + 60)
            }
            UIView.animate(withDuration: 0.16, delay: 0.03, options: [.curveEaseIn]) { bar.alpha = 0 }
        }
        // The page and the bar on their way before Galeria is made: made
        // in the same turn, the first time it held the main thread up to
        // 1.7 s and these began only after it (the probe's fifth run).
        CATransaction.flush()
        DispatchQueue.main.async { change() }

        Task { @MainActor in
            // Galeria is drawn under the card first (a frame or two even
            // when it is ready: the tab is made after this turn).
            try? await Task.sleep(for: .milliseconds(34))
            let until = ContinuousClock.now + patience
            while !ready, ContinuousClock.now < until {
                try? await Task.sleep(for: .milliseconds(16))
            }
            // The pages a moment to lie at the work (they were seen
            // still scrolling to it in the card: the probe's third run),
            // and the tabs' own cross-fade over (Odkrywaj was seen fading
            // in the card: the fourth).
            if ready, !readyAtTap { try? await Task.sleep(for: .milliseconds(120)) }
            let soonest = start + least
            if ContinuousClock.now < soonest { try? await Task.sleep(until: soonest, clock: .continuous) }
            GalleryLog.note("entry: the card rises\(ready ? "" : ", its work not shown yet")")
            // The card: a picture of the app as it lies under the page, so
            // the app itself never moves. Moved, its safe area changed on
            // the way and the work and its caption sprang up some points
            // as it came to rest (the probe's sixth run).
            if let shot = card.snapshotView(afterScreenUpdates: false) {
                // Where the app lies, which need not be the window's own
                // bounds (laid on those, it was seen to grow a little and
                // move as it gave way to the app: the seventh run).
                shot.frame = card.frame
                GalleryLog.note("entry: the app at \(card.frame), the window \(bounds), the root \(card.subviews.first?.frame ?? .zero)")
                shot.isUserInteractionEnabled = false
                shot.layer.cornerCurve = .continuous
                shot.layer.cornerRadius = corner
                shot.layer.masksToBounds = true
                shot.transform = cardStart(bounds)
                window.insertSubview(shot, aboveSubview: back)
                rise(shot) {
                    // The app was there under it all along: the page and
                    // the picture go together.
                    back.removeFromSuperview()
                    shot.removeFromSuperview()
                    bar?.removeFromSuperview()
                    finish()
                }
                return
            }
            // No picture of it: the app itself moves.
            card.layer.cornerCurve = .continuous
            card.layer.cornerRadius = corner
            card.layer.masksToBounds = true
            card.transform = cardStart(bounds)
            window.insertSubview(back, belowSubview: card)
            rise(card) {
                card.transform = .identity
                card.layer.cornerRadius = 0
                card.layer.masksToBounds = false
                back.removeFromSuperview()
                bar?.removeFromSuperview()
                finish()
            }
        }
    }

    private static func rise(_ view: UIView, then done: @escaping () -> Void) {
        // A curve that ends where it ends: the spring's long tail held the
        // card at 95–98 % for 130–330 ms, and the app then sprang the rest
        // in one frame (the film of 2026-12-04, before and after).
        let rising = UIViewPropertyAnimator(
            duration: riseTime, controlPoint1: CGPoint(x: 0.2, y: 0.85), controlPoint2: CGPoint(x: 0.3, y: 1)
        ) {
            view.transform = .identity
        }
        rising.addCompletion { _ in done() }
        rising.startAnimation()
    }

    private static func finish() {
        playing = false
        GalleryLog.note("entry: done")
    }

    private static func cardStart(_ bounds: CGRect) -> CGAffineTransform {
        CGAffineTransform(scaleX: cardScale, y: cardScale).concatenating(CGAffineTransform(translationX: 0, y: bounds.height * cardDrop))
    }

    /// The bar's capsule on the screen (window points). Its height from
    /// the lens of the tab chosen, which lies in it a little in from its
    /// edges; its ends from its buttons; where neither is found, where
    /// the system lays it: inset from the screen's sides, its foot on
    /// the home indicator's edge.
    private static func capsule(of tabBar: UITabBar, in window: UIWindow) -> CGRect {
        let screen = window.bounds, inset = window.safeAreaInsets.bottom
        var rect = CGRect(x: 21, y: screen.height - max(inset, 20) + 2 - 62, width: screen.width - 42, height: 62)
        let lens = rounded(in: tabBar).map { tabBar.convert($0.bounds, from: $0) }
            .filter { (36 ... 80).contains($0.height) }
            .min { $0.height < $1.height }
        if let lens {
            let lensRect = tabBar.convert(lens, to: window)
            rect.size.height = lensRect.height + 8
            rect.origin.y = lensRect.midY - rect.height / 2
        }
        let buttons = controls(in: tabBar)
            .map { tabBar.convert($0.bounds, from: $0) }
            .map { tabBar.convert($0, to: window) }
            .filter { $0.width >= 24 && $0.width < screen.width * 0.6 }
        if let first = buttons.map(\.minX).min(), let last = buttons.map(\.maxX).max(), last - first > 100 {
            rect.origin.x = max(first - 4, 8)
            rect.size.width = min(last + 4, screen.width - 8) - rect.minX
        }
        GalleryLog.note(
            "entry: the bar's capsule \(Int(rect.minX)),\(Int(rect.minY)) \(Int(rect.width))×\(Int(rect.height))"
                + " (lens \(lens == nil ? "not found" : "found"), \(buttons.count) buttons)"
        )
        return rect
    }

    /// The bar as it is on the screen, cut out of it by its capsule.
    private static func barShot(in window: UIWindow, capsule: CGRect) -> UIView? {
        guard let shot = window.resizableSnapshotView(from: capsule, afterScreenUpdates: false, withCapInsets: .zero)
        else { return nil }
        shot.frame = capsule
        shot.isUserInteractionEnabled = false
        let mask = CAShapeLayer()
        mask.path = UIBezierPath(roundedRect: shot.bounds, cornerRadius: capsule.height / 2).cgPath
        shot.layer.mask = mask
        return shot
    }

    /// The page as if no bar lay on it: from the bar's top to the
    /// screen's foot, the strip of the page just above, blurred, fading in
    /// at its top edge (in the capsule's shape it was read as an empty
    /// bar: the probe's fifth run).
    private static func patch(in window: UIWindow, under capsule: CGRect) -> UIView? {
        let screen = window.bounds
        let place = CGRect(x: 0, y: capsule.minY - 16, width: screen.width, height: screen.maxY - capsule.minY + 16)
        let above = place.offsetBy(dx: 0, dy: -place.height)
        guard above.minY > 0,
              let strip = window.resizableSnapshotView(from: above, afterScreenUpdates: false, withCapInsets: .zero)
        else { return nil }
        let patch = UIView(frame: place)
        patch.isUserInteractionEnabled = false
        patch.clipsToBounds = true
        strip.frame = patch.bounds
        patch.addSubview(strip)
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .regular))
        blur.frame = patch.bounds
        patch.addSubview(blur)
        let fade = CAGradientLayer()
        fade.frame = patch.bounds
        fade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        fade.locations = [0, NSNumber(value: Double(28 / place.height))]
        patch.layer.mask = fade
        return patch
    }

    /// The bar's buttons: its controls, not those within them.
    private static func controls(in view: UIView) -> [UIView] {
        view.subviews.flatMap { sub -> [UIView] in
            guard !sub.isHidden, sub.alpha > 0.01 else { return [] }
            return sub is UIControl ? [sub] : controls(in: sub)
        }
    }

    /// Views rounded to half their height: the lens, the glass.
    private static func rounded(in view: UIView, depth: Int = 0) -> [UIView] {
        view.subviews.flatMap { sub -> [UIView] in
            guard !sub.isHidden, sub.alpha > 0.01 else { return [] }
            let height = sub.bounds.height
            let here = height > 0 && sub.layer.cornerRadius >= height * 0.4 ? [sub] : []
            return here + (depth < 6 ? rounded(in: sub, depth: depth + 1) : [])
        }
    }

    /// The window's own child the root view lies in (itself, where the
    /// window holds it directly).
    private static func holder(of root: UIView, in window: UIWindow) -> UIView? {
        var view: UIView? = root
        while let at = view, at.superview !== window { view = at.superview }
        return view
    }

    private static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let view = view as? T { return view }
        for sub in view.subviews {
            if let found = find(type, in: sub) { return found }
        }
        return nil
    }
}

/// When a finger last touched the screen: Galeria is made ahead only in a
/// quiet moment (`GalleryEntry.prebuild`). Never takes a touch.
@MainActor
enum TouchClock {
    private static var last = ContinuousClock.now
    private static var fingers = 0
    private static var installed = false

    static var since: Double {
        let gone = ContinuousClock.now - last
        return Double(gone.components.seconds) + Double(gone.components.attoseconds) / 1e18
    }

    static var down: Bool { fingers > 0 }

    static func install() {
        guard !installed else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first?.keyWindow ?? scenes.first?.windows.first else { return }
        installed = true
        window.addGestureRecognizer(Watcher())
    }

    fileprivate static func touched(_ count: Int) {
        last = .now
        fingers = max(0, fingers + count)
    }

    private final class Watcher: UIGestureRecognizer, UIGestureRecognizerDelegate {
        init() {
            super.init(target: nil, action: nil)
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            TouchClock.touched(touches.count)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            TouchClock.touched(-touches.count)
            if touches.count >= (event.allTouches?.count ?? 0) { state = .failed }
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            TouchClock.touched(-touches.count)
            if touches.count >= (event.allTouches?.count ?? 0) { state = .failed }
        }

        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
