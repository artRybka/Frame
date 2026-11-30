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

    /// The card's start: this much of the screen, this far down (points).
    static let cardScale: CGFloat = 0.86
    static let cardDrop: CGFloat = 60
    /// The page left: how far it steps back and how dark it gets.
    static let pageScale: CGFloat = 0.94
    static let pageDark: CGFloat = 0.75
    /// The longest the card waits for Galeria's work.
    static let patience: Duration = .milliseconds(900)

    private static var playing = false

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
        playing = true
        // The bar as it is on the screen, cut out by its own capsules.
        let tabBar = find(UITabBar.self, in: root).flatMap { !$0.isHidden && $0.alpha > 0 ? $0 : nil }
        let bar = tabBar.flatMap { barShot(of: $0, in: window) }
        // Then the page with no bar: a snapshot is of what is on the screen
        // (one asked for after its updates came after the tab's change,
        // and was Galeria: the probe's second run), so the bar is taken
        // off and the screen let draw once before the page is taken, and
        // the tab is changed only after that.
        if bar != nil { tabBar?.alpha = 0 }
        Task { @MainActor in
            if bar != nil { try? await Task.sleep(for: .milliseconds(34)) }
            let page = window.snapshotView(afterScreenUpdates: false)
            tabBar?.alpha = 1
            guard let page else {
                playing = false
                bar?.removeFromSuperview()
                return change()
            }
            run(window: window, card: card, page: page, bar: bar, change: change)
        }
    }

    private static func run(window: UIWindow, card: UIView, page: UIView, bar: UIView?, change: () -> Void) {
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
        window.insertSubview(back, belowSubview: card)
        if let bar { window.addSubview(bar) }

        // The card: the app itself, hidden till Galeria is ready.
        card.alpha = 0
        card.layer.cornerCurve = .continuous
        card.layer.cornerRadius = corner
        card.layer.masksToBounds = true
        card.transform = cardStart(bounds)
        change()

        UIView.animate(withDuration: 0.4, delay: 0, options: [.curveEaseOut]) {
            page.transform = CGAffineTransform(scaleX: pageScale, y: pageScale)
            page.layer.cornerRadius = corner
            shade.alpha = pageDark
        }
        if let bar {
            UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut]) {
                bar.transform = CGAffineTransform(translationX: 0, y: bar.bounds.height + 60)
                bar.alpha = 0
            }
        }

        Task { @MainActor in
            // Galeria is drawn under the card first (a frame or two even
            // when it is ready: the tab is made after this turn).
            try? await Task.sleep(for: .milliseconds(34))
            let until = ContinuousClock.now + patience
            while !ready, ContinuousClock.now < until {
                try? await Task.sleep(for: .milliseconds(16))
            }
            GalleryLog.note("entry: the card rises\(ready ? "" : ", its work not shown yet")")
            UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) { card.alpha = 1 }
            UIView.animate(
                withDuration: 0.55, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: []
            ) {
                card.transform = .identity
            } completion: { _ in
                card.transform = .identity
                card.alpha = 1
                card.layer.cornerRadius = 0
                card.layer.masksToBounds = false
                back.removeFromSuperview()
                bar?.removeFromSuperview()
                playing = false
                GalleryLog.note("entry: done")
            }
        }
    }

    private static func cardStart(_ bounds: CGRect) -> CGAffineTransform {
        CGAffineTransform(scaleX: cardScale, y: cardScale).concatenating(CGAffineTransform(translationX: 0, y: cardDrop))
    }

    /// The tab bar as it is on the screen, cut out of it by its capsules:
    /// each run of its buttons, rounded to half its height (the search
    /// button's circle is a run of its own). Its glass is the screen's own
    /// drawing; a snapshot of the bar's view alone had only the lens of
    /// the tab chosen (the probe, 2026-11-30).
    private static func barShot(of tabBar: UITabBar, in window: UIWindow) -> UIView? {
        let frame = tabBar.convert(tabBar.bounds, to: window).intersection(window.bounds)
        guard !frame.isEmpty,
              let shot = window.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero)
        else { return nil }
        shot.frame = frame
        shot.isUserInteractionEnabled = false
        let buttons = controls(in: tabBar)
            .map { tabBar.convert($0.bounds, from: $0) }
            .filter { (24 ... 100).contains($0.height) && $0.width >= 24 }
            .sorted { $0.minX < $1.minX }
        var runs: [CGRect] = []
        for button in buttons {
            if let last = runs.last, button.minX - last.maxX < 6 {
                runs[runs.count - 1] = last.union(button)
            } else {
                runs.append(button)
            }
        }
        let path = UIBezierPath()
        for run in runs.isEmpty ? [tabBar.bounds.insetBy(dx: 16, dy: 4)] : runs.map({ $0.insetBy(dx: -6, dy: -6) }) {
            path.append(UIBezierPath(roundedRect: run, cornerRadius: run.height / 2))
        }
        let mask = CAShapeLayer()
        mask.path = path.cgPath
        shot.layer.mask = mask
        GalleryLog.note("entry: the bar in \(runs.count) capsule\(runs.count == 1 ? "" : "s")")
        return shot
    }

    /// The bar's buttons: its controls, not those within them.
    private static func controls(in view: UIView) -> [UIView] {
        view.subviews.flatMap { sub -> [UIView] in
            guard !sub.isHidden, sub.alpha > 0.01 else { return [] }
            return sub is UIControl ? [sub] : controls(in: sub)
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
