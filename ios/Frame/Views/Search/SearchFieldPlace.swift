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
    /// A tab's first page on its side from the screen's very top, under
    /// its bar: the bar stays (with its buttons, its title gone), so a
    /// page opened from it, with its back button, brings no bar in and
    /// nothing drops (Mateusz 2026-12-03 21:55: "Wejście w którąś listę z
    /// karty odkrywaj owocuje przeskokiem (nagle wszystko trochę opada w
    /// dół)"; 1.145.523 had no bar there at all). `topAgain`: a scrolled
    /// page at its top on its side is at its top, its title big, when
    /// turned upright again (run 41: under a small bar, 52 points down).
    func upUnderTheBar(_ up: Bool, topAgain: Bool = false) -> some View {
        modifier(UpUnderTheBar(up: up, topAgain: topAgain))
    }
}

private struct UpUnderTheBar: ViewModifier {
    @Environment(\.verticalSizeClass) private var vertical
    let up: Bool
    let topAgain: Bool
    @State private var position = ScrollPosition(edge: .top)
    /// On its side, the page at its top (read only there: the turn itself
    /// moves it).
    @State private var atTop = true

    func body(content: Content) -> some View {
        let under = content
            .ignoresSafeArea(.container, edges: up ? .top : [])
            .scrollEdgeEffectHidden(up, for: .top)
        if topAgain {
            under
                .scrollPosition($position)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top < 2
                } action: { _, top in
                    if vertical == .compact { atTop = top }
                }
                .onChange(of: vertical) { old, new in
                    guard old == .compact, new != .compact, atTop else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(60))
                        position.scrollTo(edge: .top)
                        GalleryLog.note("upright again at the top")
                    }
                }
        } else {
            under
        }
    }
}
