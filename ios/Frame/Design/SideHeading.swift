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
    /// on the page there, `SideHeading`). `root`: a tab's first page, whose
    /// top on its side is its own (`upWithoutTheBar`).
    func titleUpright(_ title: String, root: Bool = false) -> some View {
        modifier(TitleUpright(title: title, root: root))
    }
}

private struct TitleUpright: ViewModifier {
    @Environment(\.verticalSizeClass) private var vertical
    let title: String
    let root: Bool

    func body(content: Content) -> some View {
        content
            .modifier(SteadyUnderTheBar(root: root))
            .navigationTitle(vertical == .compact ? "" : title)
    }
}

extension View {
    /// A page opened on a stack, on its side: where the bar ends, also on
    /// the way in.
    func steadyUnderTheBar() -> some View {
        modifier(SteadyUnderTheBar(root: false))
    }
}

/// On its side the bar covers a page down to 78 points (the bar 24 points
/// from the screen's top, 54 high), but while a page slides in the system
/// gives it 54 and only at the end 78 (run 39 on the Mac: "side heading
/// top" 78, 54, then 78 0.55 s later, with a bar on the page below or
/// none): the page dropped as it arrived (Mateusz 2026-12-03 21:55:
/// "nagle wszystko trochę opada w dół").
///
/// Its bar did the same over a tab's page with none (`upWithoutTheBar`):
/// laid out from the screen's very top on the way in, 24 points lower at
/// its end (Mateusz 2026-12-04 00:11, his film: the back button came down
/// as the page arrived). There the page comes in with no bar, and its bar
/// shows once it is in, where it stays.
///
/// The page's top on its side is its own, not the system's: where the bar
/// rests (`restingTop`), whether the bar is there yet or not. Kept by what
/// the system gave, a step behind it, the page still went down and up as
/// the bar showed, and the study's work grew and shrank with the height
/// left to it (Mateusz 2026-12-04 07:04: "guziki u góry wchodzą po chwili
/// skalując dzieło z lewej i skacze", "guzik cofnij który przesuwa
/// wszystko w dół"). Only more than that moves it (a search's field under
/// the bar).
///
/// Nothing fades under the bar on its side: no words are there, and the
/// works went under a blur (Mateusz 2026-12-04 07:04: "Gradient zawsze
/// musi być za tekstem").
private struct SteadyUnderTheBar: ViewModifier {
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.overBarless) private var overBarless
    /// A tab's first page: its top is its own on its side.
    let root: Bool
    /// What the system gives the page under the bar now.
    @State private var given: CGFloat = 0
    /// Since when the page shows (the bar is at rest a while after).
    @State private var since = Date.distantFuture
    /// How many pages over the tab's page with no bar this one came: 1 is
    /// the first, its bar waits for the way in to end.
    @State private var level: Int?
    @State private var arrived = false
    /// The page's top on its side, fixed while it shows.
    @State private var top = SteadyUnderTheBar.restingTop

    /// The way in, as the system's push takes it (0.53 s on his film).
    private static let wayIn: Duration = .milliseconds(560)
    /// Where the bar ends on its side, once seen (78 on the 18 Pro Max);
    /// kept, so the first page after a launch has it too (the reviewer's
    /// note: a phone with a lower bar would have the first page lower).
    nonisolated(unsafe) private static var restingTop: CGFloat = {
        let kept = UserDefaults.standard.double(forKey: "sideBarRest")
        return kept > 0 ? kept : 78
    }() {
        didSet {
            guard restingTop != oldValue else { return }
            UserDefaults.standard.set(Double(restingTop), forKey: "sideBarRest")
        }
    }

    func body(content: Content) -> some View {
        let compact = vertical == .compact
        let side = compact && !root
        let waiting = side && (level ?? overBarless) == 1 && !arrived
        content
            .safeAreaPadding(.top, side ? max(top, given) : 0)
            .ignoresSafeArea(.container, edges: side ? .top : [])
            .scrollEdgeEffectHidden(compact, for: .top)
            .toolbarVisibility(waiting ? .hidden : .automatic, for: .navigationBar)
            // What the system gives (outside the page's own top).
            .background {
                Color.clear
                    .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { now in
                        given = now
                        // The bar at rest: where it ends, for the next pages.
                        if side, !waiting, Date.now.timeIntervalSince(since) > 1.2, (60 ... 100).contains(now) {
                            Self.restingTop = now
                        }
                        GalleryLog.trace("steady top: given \(now), top \(top), bar waits \(waiting)")
                    }
            }
            .onAppear {
                if level == nil { level = overBarless }
                if since == .distantFuture { since = .now }
                top = Self.restingTop
                guard !arrived else { return }
                Task {
                    try? await Task.sleep(for: Self.wayIn)
                    withAnimation(.easeOut(duration: 0.2)) { arrived = true }
                    GalleryLog.trace("steady top: the way in ended, the bar shows")
                }
            }
            .onChange(of: vertical) { top = Self.restingTop }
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
