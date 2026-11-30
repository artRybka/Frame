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

    /// Called as the tab is chosen, before it changes: the screen as it is
    /// now is what steps back.
    static func play() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard !playing, !inGrid, !UIAccessibility.isReduceMotionEnabled,
              let window = scenes.first?.keyWindow ?? scenes.first?.windows.first,
              let root = window.rootViewController?.view, root.superview === window,
              let page = window.snapshotView(afterScreenUpdates: false)
        else { return }
        playing = true
        GalleryLog.note("entry: \(ready ? "ready" : "waits for its work")")
        let bounds = window.bounds
        let corner = ScreenCorner.radius(of: bounds.size)

        // The page left, under the window's own view, and its shade.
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
        window.insertSubview(back, belowSubview: root)

        // The bar, cut out of the screen as it was, over everything.
        let bar = barShot(in: window, root: root)
        if let bar { window.addSubview(bar) }

        // The card: the window's own view, hidden till Galeria is ready.
        root.alpha = 0
        root.layer.cornerCurve = .continuous
        root.layer.cornerRadius = corner
        root.layer.masksToBounds = true
        root.transform = cardStart(bounds)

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
            UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut]) { root.alpha = 1 }
            UIView.animate(
                withDuration: 0.55, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0, options: []
            ) {
                root.transform = .identity
            } completion: { _ in
                root.transform = .identity
                root.alpha = 1
                root.layer.cornerRadius = 0
                root.layer.masksToBounds = false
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

    /// The tab bar as it was on the screen: its glass only, cut by its
    /// own shapes (the page between and round them stays with the page).
    private static func barShot(in window: UIWindow, root: UIView) -> UIView? {
        guard let tabBar = find(UITabBar.self, in: root), !tabBar.isHidden, tabBar.alpha > 0 else { return nil }
        let frame = tabBar.convert(tabBar.bounds, to: window).intersection(window.bounds)
        guard !frame.isEmpty,
              let shot = window.resizableSnapshotView(from: frame, afterScreenUpdates: false, withCapInsets: .zero)
        else { return nil }
        shot.frame = frame
        shot.isUserInteractionEnabled = false
        // Its glass: the rounded pieces it is drawn on, where they are found.
        let pieces = platters(in: tabBar).map { tabBar.convert($0.bounds, from: $0) }
        let path = UIBezierPath()
        for piece in pieces.isEmpty ? [tabBar.bounds.insetBy(dx: 16, dy: 4)] : pieces {
            path.append(UIBezierPath(roundedRect: piece, cornerRadius: min(piece.height, piece.width) / 2))
        }
        let mask = CAShapeLayer()
        mask.path = path.cgPath
        shot.layer.mask = mask
        return shot
    }

    /// The bar's capsules: views about a finger high, rounded to half
    /// their height, the largest that do not lie in one another.
    private static func platters(in bar: UIView) -> [UIView] {
        var found: [UIView] = []
        func walk(_ view: UIView, depth: Int) {
            for sub in view.subviews where !sub.isHidden && sub.alpha > 0.01 {
                let size = sub.bounds.size
                if (40 ... 110).contains(size.height), size.width >= size.height * 0.9,
                   sub.layer.cornerRadius >= size.height * 0.4 {
                    found.append(sub)
                    continue
                }
                if depth < 4 { walk(sub, depth: depth + 1) }
            }
        }
        walk(bar, depth: 0)
        return found
    }

    private static func find<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let view = view as? T { return view }
        for sub in view.subviews {
            if let found = find(type, in: sub) { return found }
        }
        return nil
    }
}
