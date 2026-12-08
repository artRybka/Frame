import SwiftUI

/// Galeria's gesture hints (Mateusz 2026-12-07 22:10 and 22:27 UTC: in place
/// of a guide over the whole screen, "mniej inwazyjnie"; "zawsze ikonka
/// (symbol tego co ma robić palec) i delikatny efekt (np. lekkie
/// przesunięcie)", "opis czynności w trochę wyraźniejszym dymku"; "ruch na
/// ikonkach musi być zgodny z tym jak rusza się karta pod spodem";
/// "włączenie przez ustawienia właściciela").
///
/// One bubble at a time, over the work's caption, only for a gesture not
/// used yet on this phone, at most one on the whole screen each time
/// Galeria comes. While it is up the pages make the gesture's move, a
/// little, and the finger in the bubble's icon makes it with them: both are
/// drawn from one clock (`TipMotion`). Each icon ends in what its gesture
/// gives, so a double tap (two rings, then a heart) is never taken for a
/// hold (a ring filling round a finger that stays, then the corners of the
/// whole work; Mateusz 2026-12-08 08:10: "zbyt podobne. Te animacje muszą
/// być żywsze", "dwukliku … na koniec zamieniać się w serduszko"). Nothing
/// takes a touch: the gesture made, its bubble goes and never comes again.
/// A single tap on a work, which does nothing else, brings the hold's
/// (the same message: "pojedyncze dotknięcie … pokazuj podpowiedź
/// przytrzymania"), and the owner's test (`testing`) plays them all.
enum GalleryTip: String, CaseIterable {
    case next, grid, heart, hold, away

    /// In the order they are hinted at on the whole screen. None in the
    /// grid (Mateusz 2026-12-08 17:21: "Rezygnujemy z podpowiedzi na
    /// siatce").
    static let onPages: [GalleryTip] = [.next, .grid, .heart, .hold, .away]

    var text: String {
        switch self {
        case .next: "Przesuń w górę: następne dzieło"
        case .grid: "Przeciągnij w prawo: siatka"
        case .heart: "Stuknij dwa razy: serce"
        case .hold: "Przytrzymaj: całe dzieło"
        case .away: "Przeciągnij w lewo: wyjście"
        }
    }

    /// One round of the gesture's move, in seconds: everything is at rest
    /// again at its end (`TipMotion`).
    var round: Double {
        switch self {
        case .next: 1.5
        case .grid, .away, .heart: 1.7
        case .hold: 2.0
        }
    }

    /// The owner's test on this phone (Konfiguracja, "Test podpowiedzi";
    /// `-galleryTipsTest YES`): every Galeria entry plays every hint, one
    /// after another, used or not, whether the household has them or not.
    static var testing: Bool {
        get { UserDefaults.standard.bool(forKey: "galleryTipsTest") }
        set { UserDefaults.standard.set(newValue, forKey: "galleryTipsTest") }
    }

    private static func key(_ tip: GalleryTip) -> String { "galleryTip.\(tip.rawValue)" }

    /// Made on this phone once at least: never hinted at again.
    var used: Bool { UserDefaults.standard.bool(forKey: Self.key(self)) }

    func use() {
        guard !used else { return }
        UserDefaults.standard.set(true, forKey: Self.key(self))
    }

    /// `-galleryTipsAnew YES`: every hint as if no gesture was made yet
    /// (the simulator's shots).
    static func anewIfAsked() {
        guard UserDefaults.standard.bool(forKey: "galleryTipsAnew") else { return }
        for tip in allCases { UserDefaults.standard.removeObject(forKey: key(tip)) }
    }
}

/// The owner's switch for the hints, for the whole household (`GET` and
/// `PUT /api/gallery/hints`).
struct GalleryHints: Codable, Equatable, Sendable {
    var on = false
}

/// Where a hint is at `clock` seconds into its round: the pages' move and
/// the icon's drawing are read from here, so the two go as one.
enum TipMotion {
    static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
    /// 0 before `from`, 1 after `to`, in a line between.
    static func part(_ t: Double, _ from: Double, _ to: Double) -> Double { clamp((t - from) / (to - from)) }
    static func out(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    static func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
    /// 0 to 1 past it and back: a pop.
    static func pop(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        return 1 + sin(x * .pi * 1.3) * (1 - x) * 0.6 - pow(1 - x, 3)
    }

    /// The two taps of a double tap, when they begin.
    static let taps: [Double] = [0.05, 0.38]

    struct Card: Equatable {
        var move = CGSize.zero
        var scale: CGFloat = 1
        /// How far the screen's corners are taken (0 to 1).
        var corner: CGFloat = 0
    }

    /// The pages' own share, for the way out alone: the whole screen goes
    /// left as it does when Galeria is left (`leaveForDiscover`), a little.
    /// The other gestures move the pages by their own real ways
    /// (`GalleryView.act`; Mateusz 2026-12-08 12:29: "Muszą wykonywać
    /// faktyczny ruch kart, a nie udawany … podpowiedzi będą
    /// prowokować/uruchamiać prawdziwą animację jak przy geście palcem").
    static func card(_ tip: GalleryTip?, _ clock: Double) -> Card {
        guard tip == .away else { return Card() }
        let p = out(part(clock, 0.15, 0.6)) - smooth(part(clock, 0.9, 1.4))
        return Card(move: CGSize(width: -54 * p, height: 0))
    }

    /// How far the pages are scrolled on, past the work (points), as a
    /// finger would draw them: up with the icon's finger and back.
    static func lift(_ clock: Double) -> CGFloat {
        CGFloat(out(part(clock, 0.12, 0.62)) - smooth(part(clock, 0.75, 1.25))) * 120
    }

    /// How far the work is drawn back into its tile (the camera's `z`), as
    /// a finger from the left edge would.
    static func drawn(_ clock: Double) -> CGFloat {
        CGFloat(out(part(clock, 0.15, 0.6)) - smooth(part(clock, 0.9, 1.4))) * 0.4
    }

    /// The hold's times: the finger down (the page pressed), the whole
    /// work (`hold`'s own 0.47 s or so after), and the finger lifted.
    static let pressedAt = 0.12
    static let wholeAt = 0.6
    static let liftedAt = 1.45

    /// When the heart is given, in the icon and in the corner.
    static let heartAt = 0.68
}

/// The pages' share of a hint, at `clock`: clipped to the screen's corners
/// as far as the move takes them (always clipped, at 0 when at rest, so the
/// pages are never made anew) and moved by an effect ignored by layout, as
/// the camera's own zoom is: the pages' scroll view never sees it.
struct TipPages: ViewModifier, Animatable {
    var tip: GalleryTip?
    var clock: Double
    /// The screen's corner radius.
    var corner: CGFloat

    var animatableData: Double {
        get { clock }
        set { clock = newValue }
    }

    func body(content: Content) -> some View {
        let card = TipMotion.card(tip, clock)
        content
            .clipShape(RoundedRectangle(cornerRadius: corner * card.corner, style: .continuous))
            .modifier(TipNudge(card: card).ignoredByLayout())
    }
}

struct TipNudge: GeometryEffect {
    var card: TipMotion.Card

    var animatableData: EmptyAnimatableData {
        get { EmptyAnimatableData() }
        set {}
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        return ProjectionTransform(
            CGAffineTransform(translationX: middle.x + card.move.width, y: middle.y + card.move.height)
                .scaledBy(x: card.scale, y: card.scale)
                .translatedBy(x: -middle.x, y: -middle.y)
        )
    }
}

/// The bubble: a light capsule with the gesture's icon and one sentence.
struct GalleryTipBubble: View {
    let tip: GalleryTip
    /// The same clock the pages move by.
    let clock: Double

    var body: some View {
        HStack(spacing: 10) {
            TipIcon(tip: tip, clock: clock)
            Text(bound: tip.text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.leading, 5)
        .padding(.trailing, 18)
        .padding(.vertical, 5)
        .background(Theme.matWhite.opacity(0.96), in: Capsule())
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .environment(\.colorScheme, .light)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// Where a hint is shown (Mateusz 2026-12-08 17:21: "tak żeby te
/// dotyczące krawędzi wychodziły z krawędzi ekranu, były przy niej.
/// Stuknięcie i przytrzymanie - ikonka animacji na środku"): a gesture
/// from an edge as a tab coming out of that edge, flat on it, half way
/// down; a tap or a hold as its icon, large, in the middle of the work,
/// a short line under it; the swipe up, made anywhere, in the bubble over
/// the caption.
struct GalleryTipShown: View {
    let tip: GalleryTip
    let clock: Double

    /// How much larger the icon is in the middle.
    static let large: CGFloat = 2.4

    var body: some View {
        Group {
            switch tip {
            case .next:
                GalleryTipBubble(tip: tip, clock: clock)
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 158)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(.opacity.combined(with: .offset(y: 14)))
            case .grid, .away:
                let leading = tip == .grid
                tab(leading: leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: leading ? .leading : .trailing)
                    .ignoresSafeArea(edges: .horizontal)
                    .transition(.move(edge: leading ? .leading : .trailing).combined(with: .opacity))
            case .heart, .hold:
                VStack(spacing: 16) {
                    TipIcon(tip: tip, clock: clock, scale: Self.large)
                        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
                    Text(bound: tip.text)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(Theme.matWhite.opacity(0.94), in: Capsule())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .environment(\.colorScheme, .light)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }

    /// Flat on the edge, round towards the middle, the icon at the edge.
    private func tab(leading: Bool) -> some View {
        let round: CGFloat = 26
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: leading ? 0 : round, bottomLeadingRadius: leading ? 0 : round,
            bottomTrailingRadius: leading ? round : 0, topTrailingRadius: leading ? round : 0,
            style: .continuous
        )
        return HStack(spacing: 10) {
            if leading { TipIcon(tip: tip, clock: clock) }
            Text(bound: tip.text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if !leading { TipIcon(tip: tip, clock: clock) }
        }
        .padding(.leading, leading ? 8 : 18)
        .padding(.trailing, leading ? 18 : 8)
        .padding(.vertical, 6)
        .background(Theme.matWhite.opacity(0.96), in: shape)
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }
}

/// The finger in the bubble, white on a dark circle, making the gesture as
/// the pages do and ending in what it gives (`TipMotion`).
struct TipIcon: View, Animatable {
    let tip: GalleryTip
    var clock: Double
    /// Drawn larger in the middle of the work (`GalleryTipShown`).
    var scale: CGFloat = 1

    var animatableData: Double {
        get { clock }
        set { clock = newValue }
    }

    static let size: CGFloat = 40

    var body: some View {
        Canvas { context, size in
            var context = context
            context.scaleBy(x: scale, y: scale)
            let pen = TipPen(
                context: context, middle: CGPoint(x: size.width / 2 / scale, y: size.height / 2 / scale)
            )
            pen.draw(tip, at: clock)
        }
        .frame(width: Self.size * scale, height: Self.size * scale)
        .background(Circle().fill(Theme.ink).environment(\.colorScheme, .light))
        .overlay {
            // The heart is the corner's own: its glass, red under it
            // (Mateusz 2026-12-08 12:29: "Serduszko zamień na takie jak w
            // rogu").
            if tip == .heart {
                let given = TipMotion.pop(TipMotion.part(clock, TipMotion.heartAt, TipMotion.heartAt + 0.27))
                    * (1 - TipMotion.part(clock, 1.4, 1.6))
                HeartMark(on: true, size: 20 * scale)
                    .scaleEffect(given)
                    .opacity(given > 0.01 ? 1 : 0)
            }
        }
    }
}

/// The icon's drawing, in points about its middle.
private struct TipPen {
    let context: GraphicsContext
    let middle: CGPoint

    private typealias M = TipMotion

    private func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: middle.x + x, y: middle.y + y) }

    private func circle(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: middle.x + x - r, y: middle.y + y - r, width: 2 * r, height: 2 * r))
    }

    private func white(_ a: Double) -> Color { .white.opacity(M.clamp(a)) }

    /// The finger down: whole at `down` 1, gone at 0.
    private func finger(_ x: Double, _ y: Double, _ down: Double) {
        guard down > 0 else { return }
        context.fill(circle(x, y, 5.2 - 1.2 * down), with: .color(white(down * 3)))
    }

    /// A tap's ring, spreading as `p` goes from 0 to 1.
    private func ripple(_ p: Double) {
        guard p > 0, p < 1 else { return }
        context.stroke(circle(0, 0, 5 + 8 * M.out(p)), with: .color(white(0.9 * (1 - p))), lineWidth: 1.6)
    }

    /// The way the finger came, fading behind it: `place` gives where it was
    /// at a time.
    private func trail(_ t: Double, _ place: (Double) -> CGPoint) {
        let steps = 8
        for i in 0 ..< steps {
            let a = place(t - 0.03 * Double(steps - i)), b = place(t - 0.03 * Double(steps - i - 1))
            var line = Path()
            line.move(to: a)
            line.addLine(to: b)
            let share = Double(i + 1) / Double(steps)
            context.stroke(line, with: .color(white(0.43 * share)),
                           style: StrokeStyle(lineWidth: 1.5 + 3 * share, lineCap: .round))
        }
    }

    private func edge(_ x: Double, _ a: Double) {
        guard a > 0 else { return }
        var line = Path()
        line.move(to: at(x, -9))
        line.addLine(to: at(x, 9))
        context.stroke(line, with: .color(white(0.67 * a)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
    }

    private func square(_ x: Double, _ y: Double, _ side: Double, _ round: Double, _ a: Double) {
        guard side > 0, a > 0 else { return }
        let box = CGRect(x: middle.x + x - side / 2, y: middle.y + y - side / 2, width: side, height: side)
        context.fill(Path(roundedRect: box, cornerRadius: round), with: .color(white(a)))
    }

    func draw(_ tip: GalleryTip, at t: Double) {
        switch tip {
        case .next:
            let place = { (t: Double) in self.at(0, 7 - 15 * M.out(M.part(t, 0.12, 0.62))) }
            if t > 0.12, t < 0.8 { trail(t, place) }
            let p = place(t)
            finger(p.x - middle.x, p.y - middle.y, M.part(t, 0, 0.12) - M.part(t, 0.62, 0.75))
            let shown = M.part(t, 0.55, 0.75) - M.part(t, 1.2, 1.4)
            if shown > 0 {
                let y = -9 - 3 * M.out(M.part(t, 0.55, 0.75))
                var chevron = Path()
                chevron.move(to: at(-5, y + 4))
                chevron.addLine(to: at(0, y - 1))
                chevron.addLine(to: at(5, y + 4))
                context.stroke(chevron, with: .color(white(shown)),
                               style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
            }
        case .grid, .away:
            let side: Double = tip == .grid ? 1 : -1
            edge(-13 * side, M.part(t, 0, 0.1) - M.part(t, 0.7, 0.85))
            let place = { (t: Double) in self.at((-9 + 16 * M.out(M.part(t, 0.15, 0.6))) * side, 0) }
            if t > 0.15, t < 0.75 { trail(t, place) }
            let p = place(t)
            finger(p.x - middle.x, 0, M.part(t, 0.05, 0.15) - M.part(t, 0.6, 0.7))
            let shown = min(1, 1.5 * (M.part(t, 0.65, 0.95) - M.part(t, 1.4, 1.6)))
            guard shown > 0 else { return }
            if tip == .grid {
                // Galeria's grid, three by three, coming square by square.
                let p = M.part(t, 0.65, 1.05)
                for row in 0 ..< 3 {
                    for column in 0 ..< 3 {
                        let from = Double(row + column) * 0.08
                        let q = M.out(M.part(p, from, from + 0.5))
                        square(Double(column - 1) * 5.8, Double(row - 1) * 5.8, 4.2 * q, 1, shown)
                    }
                }
            } else {
                // Out of Galeria: a frame open on its left and an arrow
                // leaving it the way the work goes (Mateusz 2026-12-08:
                // "wyjście … związaną z zamknięciem galerii, ale nie
                // przejściem do odkrywaj").
                let p = M.part(t, 0.65, 1.05)
                var frame = Path()
                frame.move(to: at(1, -5))
                frame.addLine(to: at(1, -8))
                frame.addLine(to: at(9, -8))
                frame.addLine(to: at(9, 8))
                frame.addLine(to: at(1, 8))
                frame.addLine(to: at(1, 5))
                context.stroke(frame, with: .color(white(shown * M.out(M.part(p, 0, 0.4)))),
                               style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                let q = M.out(M.part(p, 0.2, 1))
                if q > 0 {
                    let head = 5 - 15 * q
                    var arrow = Path()
                    arrow.move(to: at(5, 0))
                    arrow.addLine(to: at(head, 0))
                    arrow.move(to: at(head + 4, -4))
                    arrow.addLine(to: at(head, 0))
                    arrow.addLine(to: at(head + 4, 4))
                    context.stroke(arrow, with: .color(white(shown)),
                                   style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                }
            }
        case .heart:
            for from in M.taps {
                finger(0, 0, M.part(t, from, from + 0.06) - M.part(t, from + 0.14, from + 0.2))
                ripple(M.part(t, from, from + 0.3))
            }
            // The heart itself is the corner's (`TipIcon`'s overlay).
        case .hold:
            if t < M.wholeAt + 0.15 {
                let down = M.part(t, 0.05, M.pressedAt) - M.part(t, M.wholeAt + 0.05, M.wholeAt + 0.15)
                finger(0, 0, down)
                let p = M.smooth(M.part(t, M.pressedAt, M.wholeAt))
                if down > 0, p > 0 {
                    context.stroke(circle(0, 0, 11), with: .color(white(0.24)), lineWidth: 1)
                    var ring = Path()
                    ring.addArc(center: middle, radius: 11, startAngle: .degrees(-90),
                                endAngle: .degrees(-90 + 360 * p), clockwise: false)
                    context.stroke(ring, with: .color(.white), style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                }
            }
            // The whole work's corners, sprung out.
            let e = M.part(t, M.wholeAt, M.wholeAt + 0.3), a = 1 - M.part(t, M.liftedAt, M.liftedAt + 0.25)
            guard e > 0, a > 0 else { return }
            let o = 4 + 5 * M.pop(e), arm = 5.0
            for sx in [-1.0, 1.0] {
                for sy in [-1.0, 1.0] {
                    var corner = Path()
                    corner.move(to: at(sx * o, sy * o - sy * arm))
                    corner.addLine(to: at(sx * o, sy * o))
                    corner.addLine(to: at(sx * o - sx * arm, sy * o))
                    context.stroke(corner, with: .color(white(a)),
                                   style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}

/// The pages' UIKit scroll view, held weakly.
@MainActor final class PageScroll {
    weak var view: UIScrollView?
}

/// Finds the UIKit scroll view a SwiftUI one is drawn by: laid in its
/// content, the first scroll view above it.
struct ScrollHook: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> Hook { Hook(found: found) }
    func updateUIView(_ view: Hook, context: Context) {}

    final class Hook: UIView {
        let found: (UIScrollView) -> Void

        init(found: @escaping (UIScrollView) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let here = view {
                if let scroll = here as? UIScrollView {
                    found(scroll)
                    return
                }
                view = here.superview
            }
        }
    }
}
