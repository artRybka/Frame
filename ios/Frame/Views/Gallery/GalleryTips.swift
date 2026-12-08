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
/// Galeria comes. While it is up the pages make the gesture's move twice,
/// a little, and the finger in the bubble's icon makes it with them: both
/// are drawn from one number (`beat`). Nothing takes a touch: the gesture
/// made, its bubble goes and never comes again.
enum GalleryTip: String, CaseIterable {
    case next, grid, back, heart, hold, away

    /// In the order they are hinted at on the whole screen; `back` is the
    /// grid's own.
    static let onPages: [GalleryTip] = [.next, .grid, .heart, .hold, .away]

    var text: String {
        switch self {
        case .next: "Przesuń w górę: następne dzieło"
        case .grid: "Od lewej krawędzi: siatka"
        case .back: "Stuknij kafelek: wracasz do dzieła"
        case .heart: "Stuknij dwa razy: serce"
        case .hold: "Przytrzymaj: całe dzieło"
        case .away: "Od prawej krawędzi: Odkrywaj"
        }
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

/// The pages' share of a hint: the gesture's move, a little, at `beat`
/// (0 at rest, 1 at its furthest). Ignored by layout, as the camera's own
/// zoom is: the pages' scroll view never sees it.
struct TipNudge: GeometryEffect {
    var tip: GalleryTip?
    var beat: CGFloat

    var animatableData: CGFloat {
        get { beat }
        set { beat = newValue }
    }

    /// How far each gesture's move goes (points), and how much smaller.
    static let lift: CGFloat = 44
    static let aside: CGFloat = 30
    static let drawnBack: CGFloat = 0.06
    static let pressed: CGFloat = 0.045
    static let beatUp: CGFloat = 0.02

    func effectValue(size: CGSize) -> ProjectionTransform {
        var moved = CGSize.zero, scale: CGFloat = 1
        switch tip {
        case .next: moved.height = -Self.lift * beat
        case .grid:
            moved.width = Self.aside * beat
            scale = 1 - Self.drawnBack * beat
        case .heart: scale = 1 + Self.beatUp * beat
        case .hold: scale = 1 - Self.pressed * beat
        case .away: moved.width = -Self.aside * beat
        case .back, nil: break
        }
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        return ProjectionTransform(
            CGAffineTransform(translationX: middle.x + moved.width, y: middle.y + moved.height)
                .scaledBy(x: scale, y: scale)
                .translatedBy(x: -middle.x, y: -middle.y)
        )
    }

    /// Drawn back or pressed in, the pages have the screen's corners.
    static func cornered(_ tip: GalleryTip?) -> Bool { tip == .grid || tip == .hold }
}

/// The bubble: a light capsule with the gesture's icon and one sentence.
struct GalleryTipBubble: View {
    let tip: GalleryTip
    /// The same number the pages move by.
    let beat: CGFloat

    var body: some View {
        HStack(spacing: 10) {
            TipIcon(tip: tip, beat: beat)
            Text(bound: tip.text)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.leading, 7)
        .padding(.trailing, 18)
        .padding(.vertical, 7)
        .background(Theme.matWhite.opacity(0.96), in: Capsule())
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .environment(\.colorScheme, .light)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

/// The finger in the bubble: a dot in a dark circle, making the gesture's
/// move as the pages do.
private struct TipIcon: View {
    let tip: GalleryTip
    let beat: CGFloat

    private static let size: CGFloat = 34
    private static let dot: CGFloat = 9
    /// How far the dot goes (points).
    private static let reach: CGFloat = 9

    var body: some View {
        ZStack {
            // The light page's ink, dark whatever the phone's look.
            Circle().fill(Theme.ink).environment(\.colorScheme, .light)
            guide
            Circle()
                .fill(.white)
                .frame(width: Self.dot, height: Self.dot)
                .scaleEffect(dotScale)
                .offset(dotMove)
            if tip == .heart || tip == .back || tip == .hold {
                Circle()
                    .stroke(.white.opacity(0.75 * Double(beat)), lineWidth: 1.5)
                    .frame(width: Self.dot + 12 * beat, height: Self.dot + 12 * beat)
            }
        }
        .frame(width: Self.size, height: Self.size)
    }

    /// Where the gesture starts from: the line of a screen's edge.
    @ViewBuilder private var guide: some View {
        switch tip {
        case .grid:
            Capsule().fill(.white.opacity(0.55)).frame(width: 2, height: 16).offset(x: -11)
        case .away:
            Capsule().fill(.white.opacity(0.55)).frame(width: 2, height: 16).offset(x: 11)
        case .next:
            Capsule().fill(.white.opacity(0.3)).frame(width: 2, height: 18)
        default:
            EmptyView()
        }
    }

    private var dotMove: CGSize {
        switch tip {
        case .next: CGSize(width: 0, height: Self.reach / 2 - Self.reach * beat)
        case .grid: CGSize(width: -6 + Self.reach * beat * 1.4, height: 0)
        case .away: CGSize(width: 6 - Self.reach * beat * 1.4, height: 0)
        default: .zero
        }
    }

    private var dotScale: CGFloat {
        switch tip {
        case .hold, .back, .heart: 1 - 0.25 * beat
        default: 1
        }
    }
}
