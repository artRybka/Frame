import SwiftUI

// What every frame's block on Ramka is made of, the main frame's
// (`NowView`) and each further one's (`ExtraFrameModule`): Mateusz
// 2026-12-26: "Chciałbym aby wszystkie ramki były traktowane w ten sam
// sposób. Czyli ramka Samsung tak samo jak ramki dodatkowe".

/// All there is about one frame, on one card (Mateusz 2026-12-26, of the
/// name on the page, the picture, a card with the title and the line on the
/// page again: "Teraz jest dość chaotycznie"; his choice of the sketch "A:
/// jedna karta na ramkę"): its name and picture on the wall (`frameWall`),
/// under them the work, then "Następne" (`frameSection`).
struct FrameCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: Content

    /// Lit from above: at the top of the page the picture's glow can be the
    /// wall's own colour, and the card had no edge there.
    private var rim: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: .white.opacity(scheme == .dark ? 0.16 : 0.75), location: 0),
                .init(color: Theme.hairline.opacity(0.7), location: 0.6),
            ],
            startPoint: .top, endPoint: .bottom
        )
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FrameCardLook.corner, style: .continuous)
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card)
            // The line of pictures and one swiped away end at its edge.
            .clipShape(shape)
            .overlay { shape.strokeBorder(rim).allowsHitTesting(false) }
            // Cast by a shape behind: the card's own content scrolls inside.
            .background { shape.fill(Theme.card).shadow(color: .black.opacity(0.1), radius: 14, y: 5) }
    }
}

enum FrameCardLook {
    static let corner: CGFloat = 24
    /// How wide the picture of a frame standing up is: lower than it was
    /// alone on the page, so its card's title is seen with it.
    static let standing: CGFloat = 232
}

extension View {
    /// The upper part of a frame's card: the wall the frame hangs on.
    /// `bottom`: the shadow the frame casts has its room in the spacing
    /// over the buttons, there whether they are shown or not.
    func frameWall(bottom: CGFloat = 14) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 16)
            .padding(.bottom, bottom)
            .background(LinearGradient(colors: [Theme.wall, Theme.wallLow], startPoint: .top, endPoint: .bottom))
    }

    /// A part of a frame's card under the wall; `divided`: a line over it.
    func frameSection(divided: Bool = false) -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
            .padding(.top, divided ? 16 : 20)
            .padding(.bottom, 16)
            .background(Theme.card)  // over the frame's shadow
            .overlay(alignment: .top) {
                if divided { Rectangle().fill(Theme.hairline.opacity(0.8)).frame(height: 1) }
            }
    }
}

/// Over a frame's picture: its name (never its product's), when it
/// changes, its battery and signal, and the arrow to its own page, where
/// its state and settings are.
struct FrameHead<Route: Hashable>: View {
    let name: String
    /// "Zmiana jutro, 07:00"; nil: said elsewhere.
    var line: String?
    var troubled = false
    let marks: FrameMarks
    let route: Route

    var body: some View {
        NavigationLink(value: route) {
            VStack(alignment: .leading, spacing: 2) {
                // One line through the middle of the name's capitals, the
                // ring, the number, the arcs and the arrow (Mateusz
                // 2026-12-26: "wyrównanie nazwy, ikon etc."), "Zmiana…"
                // on a line of its own under them.
                HStack(alignment: .capitals, spacing: 12) {
                    Text(bound: name)
                        .font(.serif(28, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .onCapitals()
                    Spacer(minLength: 0)
                    marks
                    TileBadge(systemImage: "chevron.right", fill: Theme.card.opacity(0.8))
                }
                if let line {
                    Text(bound: line)
                        .font(.subheadline)
                        .foregroundStyle(troubled ? Theme.warn : Theme.inkSoft)
                        .multilineTextAlignment(.leading)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Otwiera stan i ustawienia tej ramki")
    }
}

extension VerticalAlignment {
    private enum Capitals: AlignmentID {
        static func defaultValue(in context: ViewDimensions) -> CGFloat { context[VerticalAlignment.center] }
    }

    /// Through the middle of a line's capitals and digits (`onCapitals`);
    /// of anything but text, its middle. A line of text's own middle lies
    /// lower than its letters', more so the larger it is.
    static let capitals = VerticalAlignment(Capitals.self)
}

extension View {
    /// A text on `VerticalAlignment.capitals`: in the system's faces, the
    /// serif one too, a capital is some 0.74 of the ascent.
    func onCapitals() -> some View {
        alignmentGuide(.capitals) { line in line[.firstTextBaseline] * (1 - 0.74 / 2) }
    }
}

/// A frame's battery and signal in one line: the ring and the arcs of its
/// page's Bateria and Sieć tiles, made small.
struct FrameMarks: View {
    /// 0-100; nil: not known, or on its cable.
    var level: Int?
    var charging = false
    var plugged = false
    /// Wi-Fi arcs, 0-3.
    var arcs: Int?

    /// The ring's empty part and the arcs not lit: seen on the wall behind
    /// the page's top as well as on a card (a faint top arc made the icon
    /// look as if it hung low).
    static let unlit = Theme.ink.opacity(0.2)

    var body: some View {
        HStack(alignment: .capitals, spacing: 10) {
            if let level {
                HStack(alignment: .capitals, spacing: 6) {
                    SmallRing(level: level)
                    Text("\(level)%")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                        .onCapitals()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Bateria \(level)%")
            }
            if charging || plugged {
                Image(systemName: charging ? "bolt.fill" : "powerplug")
                    .font(.footnote)
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityLabel(charging ? "Ładuje się" : "Na kablu")
            }
            if let arcs {
                WifiStrengthIcon(
                    arcs: arcs, color: arcs > 1 ? Theme.good : Theme.warn, scale: 0.76, unlit: Self.unlit
                )
                    .accessibilityLabel("Wi-Fi: \(arcs) z 3")
            }
        }
        .fixedSize()
    }
}

extension FrameMarks {
    init(_ view: ExtraFrameView) {
        self.init(
            level: view.batteryLevel, charging: view.seen?.charging == true, plugged: view.seen?.usb == true,
            arcs: ExtraFrameState.arcs(view.seen?.rssi)
        )
    }

    init(_ device: DeviceStatus?) {
        self.init(
            level: device?.battery?.level ?? device?.battery?.readLevel ?? device?.batteryLevel,
            charging: device?.charging == true, arcs: device?.wifi?.arcs
        )
    }
}

/// `BatteryRing`'s ring alone, 20 points across.
struct SmallRing: View {
    let level: Int

    static func color(_ level: Int) -> Color {
        level <= 15 ? Theme.bad : level <= 35 ? Theme.warn : Theme.good
    }

    var body: some View {
        ZStack {
            Circle().stroke(FrameMarks.unlit, lineWidth: 3.6)
            Circle()
                .trim(from: 0, to: Double(level) / 100)
                .stroke(Self.color(level), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 17, height: 17)
        .padding(1.8)
    }
}

/// A picture of a frame's browsed to with a swipe.
struct Browsed: Equatable {
    let summary: ItemSummary
    let offset: Int  // where it was when browsed to: −n back, +n ahead
}

/// What a frame showed, shows and will show, to be browsed place by place.
struct FrameTimeline {
    /// The work on the frame.
    var now: String?
    var history: [ItemSummary]  // newest first
    var upcoming: [ItemSummary]

    func summary(at offset: Int) -> ItemSummary? {
        if offset < 0, -offset <= history.count { return history[-offset - 1] }
        if offset > 0, offset <= upcoming.count { return upcoming[offset - 1] }
        return nil
    }

    /// Places from the picture on the frame to the one browsed to. The lists
    /// move when the frame changes, so the picture is looked up again.
    func offset(of browsed: Browsed?) -> Int {
        guard let browsed else { return 0 }
        let id = browsed.summary.id
        if id == now { return 0 }
        if summary(at: browsed.offset)?.id == id { return browsed.offset }
        if let index = upcoming.firstIndex(where: { $0.id == id }) { return index + 1 }
        if let index = history.firstIndex(where: { $0.id == id }) { return -(index + 1) }
        return browsed.offset  // on its way to the frame
    }

    /// There is a picture one place back (−1) or ahead (+1).
    func canGo(_ direction: Int, from offset: Int) -> Bool {
        let target = offset + direction
        return target == 0 || summary(at: target) != nil
    }

    func browsed(at offset: Int) -> Browsed? {
        offset == 0 ? nil : summary(at: offset).map { Browsed(summary: $0, offset: offset) }
    }
}

/// The picture follows the finger sideways; let go far enough (or
/// flicked), it goes off that side and the next one comes in from the
/// other: to the left is ahead, to the right is back, as pages turn.
/// Where there is nothing more, it only gives a little. A finger that
/// moves up or down first scrolls the page as before.
struct BrowseSwipe: ViewModifier {
    let enabled: Bool
    let canGo: (Int) -> Bool
    let browse: (Int) -> Void

    /// How far the picture follows the finger, browsing sideways.
    @State private var swipe: CGFloat = 0
    /// The finger moved sideways first: the swipe is a browse, not a scroll.
    @State private var axis: Axis?

    func body(content: Content) -> some View {
        content
            .offset(x: swipe)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .simultaneousGesture(gesture, including: enabled ? .all : .subviews)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: browse(1)
                case .decrement: browse(-1)
                @unknown default: break
                }
            }
    }

    private var gesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width, dy = value.translation.height
                if axis == nil { axis = abs(dx) > abs(dy) ? .horizontal : .vertical }
                guard axis == .horizontal else { return }
                swipe = canGo(dx < 0 ? 1 : -1) ? dx : dx / 4
            }
            .onEnded { value in
                defer { axis = nil }
                guard axis == .horizontal else { return }
                let dx = value.translation.width
                let flung = value.predictedEndTranslation.width
                let direction = dx < 0 ? 1 : -1
                let far = abs(dx) > 70 || abs(flung) > 180
                guard far, canGo(direction) else {
                    withAnimation(.spring(duration: 0.3)) { swipe = 0 }
                    return
                }
                let away: CGFloat = 420 * (dx < 0 ? -1 : 1)
                withAnimation(.easeIn(duration: 0.14)) { swipe = away } completion: {
                    var instant = Transaction()
                    instant.disablesAnimations = true
                    withTransaction(instant) {
                        browse(direction)
                        swipe = -away
                    }
                    withAnimation(.spring(duration: 0.32, bounce: 0.12)) { swipe = 0 }
                }
            }
    }
}

/// Under a picture browsed to: "Teraz", "Pomiń" (for one in the queue) and
/// "Pokaż na ramce". Titles where the row has room, else "Pomiń" and then
/// "Teraz" lose theirs.
struct BrowseButtons: View {
    let itemID: String?
    let target: FrameTarget
    /// Ahead of the picture on the frame, not back.
    let ahead: Bool
    let sending: Bool
    let enabled: Bool
    let back: () -> Void
    /// nil: it cannot be skipped.
    var skip: (() -> Void)?
    let show: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(titles: 2)
            row(titles: 1)
            row(titles: 0)
        }
    }

    private func row(titles: Int) -> some View {
        HStack(spacing: 12) {
            Button(action: back) {
                Label("Teraz", systemImage: ahead ? "arrow.uturn.left" : "arrow.uturn.right")
            }
            .buttonStyle(ActionButtonStyle(wide: false, iconOnly: titles < 1))
            .disabled(sending)
            .accessibilityLabel("Wróć do obrazu na ramce")
            .transition(.opacity)
            if let skip {
                Button(action: skip) {
                    Label("Pomiń", systemImage: "forward.end")
                }
                .buttonStyle(ActionButtonStyle(wide: false, iconOnly: titles < 2))
                .disabled(sending)
                .accessibilityLabel("Pomiń ten obraz w kolejce")
                .transition(.opacity)
            }
            Button(action: show) {
                Label {
                    Text("Pokaż na ramce")
                } icon: {
                    if sending {
                        ProgressView().tint(Theme.paper)
                    } else {
                        Image(systemName: "photo.fill")
                    }
                }
            }
            .buttonStyle(ActionButtonStyle(prominent: true))
            .disabled(!enabled || sending)
            .opacity(enabled || sending ? 1 : 0.45)
            // Held: the picture browsed on another frame, as on a work's card.
            .modifier(OtherFramesHold(itemID: itemID, except: target))
        }
    }
}
