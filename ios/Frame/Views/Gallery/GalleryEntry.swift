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
              let root = window.rootViewController?.view,
              // What the window holds the app in: on iOS 27 the root view
              // lies in a shadow view of the system's (the probe's log,
              // 2026-11-30), and that is the card.
              let card = holder(of: root, in: window)
        else { return }
        // The bar on its own, then the page with no bar on it: the bar
        // goes down off the screen while the page steps back.
        let tabBar = find(UITabBar.self, in: root).flatMap { !$0.isHidden && $0.alpha > 0 ? $0 : nil }
        let bar = tabBar.flatMap { tabBar -> UIView? in
            guard let shot = tabBar.snapshotView(afterScreenUpdates: false) else { return nil }
            shot.frame = tabBar.convert(tabBar.bounds, to: window)
            shot.isUserInteractionEnabled = false
            return shot
        }
        if bar != nil { tabBar?.alpha = 0 }
        let page = window.snapshotView(afterScreenUpdates: bar != nil)
        tabBar?.alpha = 1
        guard let page else { return }
        playing = true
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
