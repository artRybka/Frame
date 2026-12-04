import SwiftUI
import UIKit

/// On its side (`Turning.everywhere`) a page has no title in its bar: the
/// tabs' pages none at all, a page opened from Odkrywaj its name at the top
/// of the page as a playlist's is, with what it does in a column at the
/// right (Mateusz 2026-12-03 21:33: "We wszystkich kartach (odkrywaj,
/// playlisty, wewnątrz propozycji z odkrywaj) bez nagłówka. Wewnątrz
/// propozycji dajemy go jak tytuł playlisty").
struct SideHeading<Trailing: View>: View {
    var eyebrow: String?
    let title: String
    var description: String?
    let trailing: Trailing

    init(eyebrow: String? = nil, title: String, description: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.eyebrow = eyebrow
        self.title = title
        self.description = description
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 14) {
                if let eyebrow, !eyebrow.isEmpty {
                    Eyebrow(eyebrow, color: Theme.vermilion)
                }
                Text(bound: title)
                    .font(.serif(32, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                if let description, !description.isEmpty {
                    Text(bound: description)
                        .font(.serif(17))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            Spacer(minLength: 0)
            if Trailing.self != EmptyView.self {
                trailing.frame(width: PlaylistDetailView.sideColumn)
            }
        }
        // The probe's film of the way in (`-galleryTrace YES`).
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
            GalleryLog.trace("side heading top \(top)")
        }
    }
}

extension SideHeading where Trailing == EmptyView {
    init(eyebrow: String? = nil, title: String, description: String? = nil) {
        self.init(eyebrow: eyebrow, title: title, description: description) { EmptyView() }
    }
}

extension View {
    /// The page's title in its bar upright, none on its side (its name is
    /// on the page there, `SideHeading`).
    func titleUpright(_ title: String) -> some View {
        modifier(TitleUpright(title: title))
    }
}

private struct TitleUpright: ViewModifier {
    @Environment(\.verticalSizeClass) private var vertical
    let title: String

    func body(content: Content) -> some View {
        content
            .steadyUnderTheBar()
            .navigationTitle(vertical == .compact ? "" : title)
    }
}

extension View {
    /// A page opened on a stack, on its side: where the bar ends, also on
    /// the way in.
    func steadyUnderTheBar() -> some View {
        modifier(SteadyUnderTheBar())
    }
}

/// On its side the bar covers a page down to 78 points (the bar 24 points
/// from the screen's top, 54 high), but while a page slides in the system
/// gives it 54 and only at the end 78 (run 39 on the Mac: "side heading
/// top" 78, 54, then 78 0.55 s later, with a bar on the page below or
/// none): the page dropped as it arrived (Mateusz 2026-12-03 21:55:
/// "nagle wszystko trochę opada w dół"). For a moment after it shows the
/// page keeps the most the bar has covered, then goes by the system again
/// (a search under the bar opening and closing moves it).
///
/// Its bar did the same over a tab's page with none (`upWithoutTheBar`):
/// laid out from the screen's very top on the way in, 24 points lower at
/// its end (Mateusz 2026-12-04 00:11, his film: the back button came down
/// as the page arrived). There the page comes in with no bar, and its bar
/// shows once it is in, where it stays; the page keeps the bar's room all
/// along (`restingTop`).
private struct SteadyUnderTheBar: ViewModifier {
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.overBarless) private var overBarless
    /// What the system gives the page under the bar now.
    @State private var given: CGFloat = 0
    /// What the page keeps.
    @State private var kept: CGFloat = 0
    /// Until when it keeps the most, after it shows.
    @State private var holding = Date.distantPast
    /// How many pages over the tab's page with no bar this one came: 1 is
    /// the first, its bar waits for the way in to end.
    @State private var level: Int?
    @State private var arrived = false

    private static let hold: TimeInterval = 1.2
    /// The way in, as the system's push takes it (0.53 s on his film).
    private static let wayIn: Duration = .milliseconds(560)
    /// Where the bar ends on its side, once seen (78 on the 18 Pro Max).
    @MainActor private static var restingTop: CGFloat = 78

    func body(content: Content) -> some View {
        let side = vertical == .compact
        let waiting = side && (level ?? overBarless) == 1 && !arrived
        content
            .safeAreaPadding(.top, side ? max(kept - given, 0) : 0)
            // What scrolls up under the bar's buttons fades there, as on the
            // work's card (run 49 on the Mac: a playlist's sort and titles
            // went under them sharp).
            .scrollEdgeEffectStyle(side ? .soft : nil, for: .top)
            .toolbarVisibility(waiting ? .hidden : .automatic, for: .navigationBar)
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { top in
                given = top
                kept = side && Date.now < holding ? max(kept, top) : top
                if side, !waiting, Date.now >= holding, top > 0 { Self.restingTop = top }
                GalleryLog.trace("steady top: given \(top), kept \(kept), bar waits \(waiting)")
            }
            .onAppear {
                holding = .now.addingTimeInterval(Self.hold)
                if level == nil { level = overBarless }
                kept = side && level == 1 && !arrived ? max(given, Self.restingTop) : given
                guard !arrived else { return }
                Task {
                    try? await Task.sleep(for: Self.wayIn)
                    withAnimation(.easeOut(duration: 0.2)) { arrived = true }
                    GalleryLog.trace("steady top: the way in ended, the bar shows")
                }
            }
            .onChange(of: vertical) { kept = given }
            .background { if GalleryLog.tracing { BarTrace() } }
    }
}

extension EnvironmentValues {
    /// On its side, over a tab's page with no bar (`upWithoutTheBar`): how
    /// many pages are on it (its stack's path), 0 where the tab's page has
    /// its bar. A page opened sees 1 if it is the first (`SteadyUnderTheBar`).
    @Entry var overBarless = 0
}

/// The probe's film of the way in (`-galleryTrace YES`): where the bar and
/// its first button are, frame by frame, for 1.5 s after the page shows
/// (Mateusz 2026-12-04 00:11: on its side the back button came down 24
/// points at the end of the way into a list).
private struct BarTrace: UIViewRepresentable {
    func makeUIView(context: Context) -> Tracer {
        let tracer = Tracer()
        tracer.isUserInteractionEnabled = false
        return tracer
    }

    func updateUIView(_ tracer: Tracer, context: Context) {}

    final class Tracer: UIView {
        private var link: CADisplayLink?
        private var until = Date.distantPast

        override func didMoveToWindow() {
            super.didMoveToWindow()
            link?.invalidate()
            link = nil
            guard window != nil else { return }
            until = .now.addingTimeInterval(1.5)
            let link = CADisplayLink(target: self, selector: #selector(step))
            link.add(to: .main, forMode: .common)
            self.link = link
        }

        @objc private func step() {
            guard Date.now < until, let window else {
                link?.invalidate()
                link = nil
                return
            }
            var next: UIResponder? = self
            while let responder = next, !(responder is UINavigationController) { next = responder.next }
            guard let stack = next as? UINavigationController else { return }
            let bar = stack.navigationBar
            let button = Self.buttons(in: bar).first.map { "\($0.convert($0.bounds, to: window))" } ?? "none"
            GalleryLog.note(
                "bar at \(bar.convert(bar.bounds, to: window)), hidden \(stack.isNavigationBarHidden), "
                    + "first button \(button), pages \(stack.viewControllers.count)"
            )
        }

        private static func buttons(in view: UIView) -> [UIView] {
            view.subviews.flatMap { sub -> [UIView] in
                guard !sub.isHidden, sub.alpha > 0.05 else { return [] }
                if String(describing: type(of: sub)).contains("Button"), sub.bounds.width > 10 { return [sub] }
                return buttons(in: sub)
            }
        }
    }
}
