import SwiftUI
import UIKit

/// Where the system put Szukaj's field, asked of the window: on its side
/// Mateusz's iPhone has it in the tab bar at the bottom, the other tabs
/// folded into one beside it (TestFlight 1.145.522), the simulator in the
/// navigation bar at the top right. Below, the groups go up to the very
/// top of the screen (Mateusz 2026-12-03 21:55: "Chyba że może zostać u
/// dołu (w lini pozostałych pozycji menu), a grupy podjadą do samej góry
/// ekranu?").
struct SearchFieldPlace: UIViewRepresentable {
    /// The field has the keyboard: it rides above it, wherever it lies.
    let typing: Bool
    let found: (Bool) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.found = found
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.found = found
        // The keyboard gone: the field is back in its place.
        if probe.typing, !typing { probe.lookSoon() }
        probe.typing = typing
    }

    final class Probe: UIView {
        var found: (Bool) -> Void = { _ in }
        var typing = false
        private var size = CGSize.zero

        override func didMoveToWindow() {
            super.didMoveToWindow()
            lookSoon()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // Turned (or the bars changed the page): look again.
            guard bounds.size != size else { return }
            size = bounds.size
            lookSoon()
        }

        /// Now and again as the bars settle (a turn takes some 0.4 s).
        func lookSoon() {
            for delay in [0.0, 0.35, 1.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.look() }
            }
        }

        private func look() {
            guard let window, !typing else { return }
            let fields = Self.fields(in: window).filter { Self.shown($0, in: window) }
            guard !fields.isEmpty, !fields.contains(where: \.isFirstResponder) else { return }
            let frames = fields.map { $0.convert($0.bounds, to: window) }
            let below = frames.contains { $0.midY > window.bounds.midY }
            GalleryLog.note("search field at \(frames), below \(below)")
            found(below)
        }

        private static func fields(in view: UIView) -> [UISearchTextField] {
            view.subviews.flatMap { sub -> [UISearchTextField] in
                if let field = sub as? UISearchTextField { return [field] }
                return fields(in: sub)
            }
        }

        private static func shown(_ view: UIView, in window: UIWindow) -> Bool {
            var next: UIView? = view
            while let shown = next {
                if shown.isHidden || shown.alpha < 0.05 { return false }
                next = shown.superview
            }
            let frame = view.convert(view.bounds, to: window)
            return frame.width > 40 && window.bounds.intersects(frame)
        }
    }
}

extension View {
    /// A tab's first page on its side with no bar and from the screen's
    /// very top, whatever the bars do: a page opened from it brings its
    /// bar in, and back the bar goes, and this page moves with neither
    /// (Mateusz 2026-12-03 21:55: "Wejście w którąś listę z karty odkrywaj
    /// owocuje przeskokiem (nagle wszystko trochę opada w dół)"; run 39:
    /// Odkrywaj with no bar slid 24 points down on the way back). No bar,
    /// not an empty one over the page: that took every tap under it, 24 to
    /// 78 points from the top (run 42), and turned upright the page stayed
    /// under a small bar.
    /// `edge`: a bar of the page's own at its top (Szukaj's row of groups,
    /// a `safeAreaBar`) keeps the scroll's edge under it, so what is
    /// scrolled there fades (run 50 on the Mac: "3 dzieła" sharp over the
    /// row at the screen's top).
    func upWithoutTheBar(_ up: Bool, edge: Bool = false) -> some View {
        ignoresSafeArea(.container, edges: up ? .top : [])
            .scrollEdgeEffectHidden(up && !edge, for: .top)
            .toolbarVisibility(up ? .hidden : .automatic, for: .navigationBar)
    }
}
