import SwiftUI

/// What a frame looks like in the app, chosen on its own page (Mateusz
/// 2026-12-27 12:56 UTC: "W ustawieniach ramek dodaj opcję zmiany wyglądu
/// ramek"), after his three on their walls: the EM32DX's white moulding,
/// light wood with a broad mount, and thin black metal with a white border.
/// Only drawn: the picture on the frame is the same in any of them.
///
/// The measures are shares of the screen's shorter side, so a frame keeps
/// its proportions at any size: the preview on Teraz, the card or the study
/// and the large one in Kadr flying out of it are the same frame (Mateusz
/// 2026-11-07: a fixed width jumped as Kadr opened and closed).
struct FrameMoulding: Hashable, Identifiable, Sendable {
    /// Kept by the server by these names.
    enum Look: String, Sendable { case white, wood, black }

    let look: Look
    /// How much of its mount is there: the crop screen goes without (0),
    /// and it folds away as the frame flies there (`FramedArtwork`).
    var mounted: CGFloat = 1

    static let white = FrameMoulding(look: .white)
    static let wood = FrameMoulding(look: .wood)
    static let black = FrameMoulding(look: .black)
    /// Offered on a frame's page, in this order.
    static let all = [white, wood, black]

    var id: String { look.rawValue }

    /// As the server says it; nil where none was chosen, or one this app
    /// does not know.
    static func named(_ name: String?) -> FrameMoulding? {
        name.flatMap(Look.init(rawValue:)).map { FrameMoulding(look: $0) }
    }

    var title: String {
        switch look {
        case .white: "Biała"
        case .wood: "Jasne drewno"
        case .black: "Czarna"
        }
    }

    /// The moulding's own width; the white one's is about the EM32DX's
    /// (~14 mm around a 398 mm tall screen), the others' as on his walls.
    var share: CGFloat {
        switch look {
        case .white: 1.0 / 30
        case .wood: 0.083
        case .black: 0.02
        }
    }

    /// The mount between the moulding and the screen, a real one: at the
    /// ends of the longer side a little broader on the wooden frame.
    var mount: (side: CGFloat, end: CGFloat) {
        switch look {
        case .white: (0, 0)
        case .wood: (0.21 * mounted, 0.25 * mounted)
        case .black: (0.073 * mounted, 0.073 * mounted)
        }
    }

    var corner: CGFloat { look == .black ? 3 : 2 }

    var edge: Color {
        switch look {
        case .white: Theme.mouldingEdge
        case .wood: Theme.woodEdge
        case .black: Theme.metalEdge
        }
    }

    /// All there is around the screen, for a screen whose shorter side is 1.
    private func edges(_ aspect: CGFloat) -> CGSize {
        let side = share + mount.side, end = share + mount.end
        return aspect >= 1 ? CGSize(width: end, height: side) : CGSize(width: side, height: end)
    }

    /// The whole frame's shape, all around the screen included, for a
    /// screen of `aspect`.
    func frameAspect(_ aspect: CGFloat) -> CGFloat {
        let screen = aspect >= 1 ? CGSize(width: aspect, height: 1) : CGSize(width: 1, height: 1 / aspect)
        let around = edges(aspect)
        return (screen.width + 2 * around.width) / (screen.height + 2 * around.height)
    }

    /// The screen's shorter side in a frame of `size`.
    func screenSide(frame size: CGSize) -> CGFloat {
        max(min(size.width, size.height), 0) / (1 + 2 * (share + mount.side))
    }

    /// What lies at the screen's sides and over and under it, in a frame of
    /// `size` around a screen of `aspect`.
    func around(frame size: CGSize, aspect: CGFloat) -> CGSize {
        let unit = screenSide(frame: size), around = edges(aspect)
        return CGSize(width: around.width * unit, height: around.height * unit)
    }

    /// A frame's height at `width`.
    func height(width: CGFloat, aspect: CGFloat) -> CGFloat { width / frameAspect(aspect) }

    /// The frame as large as fits in `space`.
    func fitted(_ aspect: CGFloat, in space: CGSize) -> CGSize {
        let shape = frameAspect(aspect)
        guard space.width > 0, space.height > 0 else { return .zero }
        return space.width / space.height > shape
            ? CGSize(width: space.height * shape, height: space.height)
            : CGSize(width: space.width, height: space.width / shape)
    }

    /// How wide an upright frame is to be for its picture to stay as large
    /// as in a white one `width` wide, up to `most`: a mount takes its room
    /// from the wall before it takes any from the work.
    func standing(_ width: CGFloat, most: CGFloat) -> CGFloat {
        let white = Self.white
        return max(width, min(most, width * (1 + 2 * (share + mount.side)) / (1 + 2 * white.share)))
    }

    /// On the crop screen: without the mount, so the work being cropped is
    /// as large as it can be.
    var forCropping: FrameMoulding { FrameMoulding(look: look, mounted: 0) }
}

/// The frame itself, behind the screen.
struct MouldingView: View {
    let moulding: FrameMoulding
    let aspect: CGFloat

    var body: some View {
        switch moulding.look {
        case .white:
            LinearGradient(
                colors: [Theme.moulding, Theme.moulding.opacity(0.94)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        case .wood:
            Canvas { context, size in wood(&context, size) }
        case .black:
            Canvas { context, size in metal(&context, size) }
        }
    }

    // MARK: The mount

    /// The board in `inside` with the screen's window in it.
    private func mount(_ context: inout GraphicsContext, _ size: CGSize, inside: CGRect, unit: CGFloat) {
        context.fill(Path(inside), with: .color(Theme.mount))
        // The moulding stands over the board and throws its shadow on it,
        // from the light above and at the left.
        var shaded = context
        shaded.clip(to: Path(inside))
        // On a miniature no broader than a part of the board.
        let deep = min(max(1.5, unit * 0.02), moulding.mount.side * unit * 0.22)
        guard deep > 0 else { return }
        shaded.addFilter(.blur(radius: deep * 0.6))
        shaded.stroke(
            Path(inside.offsetBy(dx: deep * 0.35, dy: deep * 0.5)), with: .color(.black.opacity(0.28)), lineWidth: deep
        )
        shaded.stroke(Path(inside), with: .color(.black.opacity(0.16)), lineWidth: deep * 0.7)
    }

    private func window(_ size: CGSize) -> CGRect {
        let around = moulding.around(frame: size, aspect: aspect)
        return CGRect(origin: .zero, size: size).insetBy(dx: around.width, dy: around.height)
    }

    // MARK: Light wood

    private func wood(_ context: inout GraphicsContext, _ size: CGSize) {
        let unit = moulding.screenSide(frame: size)
        let width = moulding.share * unit
        let outer = CGRect(origin: .zero, size: size), inner = outer.insetBy(dx: width, dy: width)
        guard inner.width > 0, inner.height > 0 else { return }
        mount(&context, size, inside: inner, unit: unit)

        // The window is cut on a slant: its white core shows, in shadow
        // under its upper and left edges.
        let opening = window(size), slant = max(0.75, unit * 0.009)
        let cut = opening.insetBy(dx: -slant, dy: -slant)
        context.fill(Path(cut), with: .color(Theme.mountCore))
        context.stroke(Path(cut), with: .color(.black.opacity(0.13)), lineWidth: 0.5)

        // Four lengths, joined on a slant at the corners.
        for side in Side.allCases {
            let shape = side.length(outer, inner)
            var length = context
            length.clip(to: shape)
            length.fill(shape, with: .color(Theme.wood))
            length.fill(shape, with: .color(side.shade))
            grain(&length, side: side, outer: outer, width: width)
            context.stroke(shape, with: .color(Theme.woodEdge.opacity(0.55)), lineWidth: 0.5)
        }
    }

    /// The grain runs along each length: fine lines, a little wavy, the
    /// same at every drawing.
    private func grain(_ context: inout GraphicsContext, side: Side, outer: CGRect, width: CGFloat) {
        let lines = max(3, Int(width / 1.6))
        let along = side.lies ? outer.width : outer.height
        for line in 0 ..< lines {
            let seed = Double(line * 7 + side.rawValue * 31)
            let at = width * (CGFloat(line) + 0.5 + 0.35 * CGFloat(sin(seed * 1.7))) / CGFloat(lines)
            let wave = width * 0.05, slow = 1.2 + 0.8 * abs(sin(seed * 0.9))
            var path = Path()
            for step in 0 ... 24 {
                let far = along * CGFloat(step) / 24
                let off = at + wave * CGFloat(sin(Double(step) / 24 * .pi * 2 * slow + seed))
                let point = side.point(along: far, across: off, in: outer)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            let strong = 0.10 + 0.12 * abs(sin(seed * 2.3))
            context.stroke(path, with: .color(Theme.woodGrain.opacity(strong)), lineWidth: 0.35 + 0.35 * abs(sin(seed)))
        }
    }

    /// One of the four lengths of a moulding.
    private enum Side: Int, CaseIterable {
        case top, left, right, bottom

        var lies: Bool { self == .top || self == .bottom }

        /// Lit from above and the left.
        var shade: Color {
            switch self {
            case .top: .white.opacity(0.10)
            case .left: .white.opacity(0.03)
            case .right: .black.opacity(0.05)
            case .bottom: .black.opacity(0.08)
            }
        }

        func length(_ outer: CGRect, _ inner: CGRect) -> Path {
            let corners: [CGPoint] = switch self {
            case .top:
                [outer.origin, CGPoint(x: outer.maxX, y: outer.minY), CGPoint(x: inner.maxX, y: inner.minY), inner.origin]
            case .left:
                [outer.origin, inner.origin, CGPoint(x: inner.minX, y: inner.maxY), CGPoint(x: outer.minX, y: outer.maxY)]
            case .right:
                [
                    CGPoint(x: outer.maxX, y: outer.minY), CGPoint(x: outer.maxX, y: outer.maxY),
                    CGPoint(x: inner.maxX, y: inner.maxY), CGPoint(x: inner.maxX, y: inner.minY),
                ]
            case .bottom:
                [
                    CGPoint(x: outer.minX, y: outer.maxY), CGPoint(x: inner.minX, y: inner.maxY),
                    CGPoint(x: inner.maxX, y: inner.maxY), CGPoint(x: outer.maxX, y: outer.maxY),
                ]
            }
            var path = Path()
            path.addLines(corners)
            path.closeSubpath()
            return path
        }

        func point(along: CGFloat, across: CGFloat, in outer: CGRect) -> CGPoint {
            switch self {
            case .top: CGPoint(x: along, y: outer.minY + across)
            case .bottom: CGPoint(x: along, y: outer.maxY - across)
            case .left: CGPoint(x: outer.minX + across, y: along)
            case .right: CGPoint(x: outer.maxX - across, y: along)
            }
        }
    }

    // MARK: Black metal

    private func metal(_ context: inout GraphicsContext, _ size: CGSize) {
        let unit = moulding.screenSide(frame: size)
        // Never thinner than can be seen on a small picture.
        let width = max(1.5, moulding.share * unit)
        let outer = CGRect(origin: .zero, size: size), inner = outer.insetBy(dx: width, dy: width)
        guard inner.width > 0, inner.height > 0 else { return }
        context.fill(
            Path(outer),
            with: .linearGradient(
                Gradient(colors: [Theme.metalLit, Theme.metal, Theme.metal]),
                startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)
            )
        )
        // The light caught by its upper edge.
        var lit = Path()
        lit.move(to: CGPoint(x: outer.minX + 1, y: outer.maxY))
        lit.addLine(to: CGPoint(x: outer.minX + 1, y: outer.minY + 1))
        lit.addLine(to: CGPoint(x: outer.maxX, y: outer.minY + 1))
        context.stroke(lit, with: .color(.white.opacity(0.28)), lineWidth: 0.5)
        mount(&context, size, inside: inner, unit: unit)
        // The screen lies in a dark gap behind the border.
        let gap = max(0.75, unit * 0.007)
        context.fill(Path(window(size).insetBy(dx: -gap, dy: -gap)), with: .color(Color(hex: 0x24211E)))
    }
}

/// "Wygląd ramki" on a frame's page, the main one's and a further one's
/// alike: the work it shows, in each of the looks.
struct MouldingSection: View {
    @Binding var moulding: FrameMoulding
    let ref: ImageRef?
    let aspect: CGFloat

    private static let height: CGFloat = 112

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Wygląd ramki", subtitle: "Jak ramka jest rysowana w aplikacji")
            Card {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(FrameMoulding.all) { each in choice(each) }
                }
            }
        }
    }

    private func choice(_ each: FrameMoulding) -> some View {
        let selected = each == moulding
        return Button {
            withAnimation(.easeOut(duration: 0.2)) { moulding = each }
        } label: {
            VStack(spacing: 10) {
                FramedArtwork(ref: ref, aspectRatio: aspect, moulding: each, placeholder: Theme.matWhite, shadow: false)
                    .miniatureChoice(selected)
                    .frame(height: aspect < 1 ? Self.height : nil)
                    .frame(maxWidth: .infinity, minHeight: aspect < 1 ? Self.height : 72)
                Text(bound: each.title)
                    .font(.caption2.weight(selected ? .bold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(Theme.ink)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(each.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
