import SwiftUI

/// Galeria's first-run guide (Mateusz 2026-12-07: "Przygotuj prostą animację
/// z krótką instrukcją jak obsługiwać moduł galeria"): six steps, each a
/// finger showing a gesture over Galeria's own works while the works do
/// what they would do under it. Played over the whole screen once, the
/// first time Galeria is up, and again when asked for in Konfiguracja
/// (`GuideSeen.forget(GalleryGuide.name)`).
///
/// Nothing of Galeria moves meanwhile: the scenes are drawn here from the
/// works' own pictures, and the guide takes every touch.
struct GalleryGuide: View {
    /// The works from the one shown on: the first is the guide's work.
    let works: [RemoteItem]
    let backend: any FrameBackend
    let close: () -> Void

    static let name = "gallery"

    static let steps = [
        GuideStep(title: "Następne dzieło", line: "Przesuń palcem w górę. W dół wracasz do poprzedniego."),
        GuideStep(
            title: "Siatka",
            line: "Przeciągnij od lewej krawędzi albo zsuń dwa palce. Szybkie przewijanie też ją otwiera."
        ),
        GuideStep(title: "Z powrotem do dzieła", line: "Stuknij kafelek w siatce albo rozsuń na nim dwa palce."),
        GuideStep(title: "Serce", line: "Stuknij dwa razy. Dzieła z sercem podpowiadają Galerii następne."),
        GuideStep(
            title: "Karta dzieła",
            line: "Przytrzymaj, żeby zobaczyć całe dzieło. Pociągnij w górę, a otworzysz jego kartę."
        ),
        GuideStep(title: "Odkrywaj", line: "Od prawej krawędzi w lewo wychodzisz z Galerii do Odkrywaj."),
    ]

    /// Each step's scene, played round and round (seconds).
    static let lengths: [Double] = [3.6, 3.0, 2.6, 2.8, 4.2, 3.0]
    /// A step goes on by itself after its scene was played this many times.
    static let rounds: Double = 2

    /// Shown the first time Galeria is up, never in the demo the tests and
    /// the screenshots run, unless asked for there (`-galleryGuide YES`).
    static var due: Bool {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "galleryGuide") { return true }
        if defaults.bool(forKey: "demo") { return false }
        return !GuideSeen.seen(name)
    }

    @State private var step = UserDefaults.standard.integer(forKey: "galleryGuideStep")
    @State private var start = Date.now
    @State private var images: [String: UIImage] = [:]

    /// A still of one moment of the step (`-galleryGuideAt 0.45`), for
    /// the screenshots.
    private let still: Double? = UserDefaults.standard.object(forKey: "galleryGuideAt") as? Double

    var body: some View {
        ZStack {
            GeometryReader { geometry in
                let size = geometry.size
                TimelineView(.animation(paused: still != nil)) { context in
                    let length = Self.lengths[step]
                    let t = still ?? context.date.timeIntervalSince(start)
                        .truncatingRemainder(dividingBy: length) / length
                    scene(t: t, in: size)
                }
            }
            .ignoresSafeArea()
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0), location: 0.5),
                    .init(color: .black.opacity(0.78), location: 0.72),
                    .init(color: .black.opacity(0.92), location: 1),
                ],
                startPoint: .top, endPoint: .bottom
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
            VStack {
                Spacer()
                GuideFooter(steps: Self.steps, index: step, skip: finish, next: advance)
            }
        }
        .background(.black)
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
        // Every touch is the guide's: nothing reaches Galeria under it.
        .onTapGesture {}
        .task { await load() }
        .task(id: step) {
            guard still == nil, step < Self.steps.count - 1 else { return }
            try? await Task.sleep(for: .seconds(Self.lengths[step] * Self.rounds))
            if !Task.isCancelled { advance() }
        }
        .accessibilityAddTraits(.isModal)
    }

    private func advance() {
        guard step < Self.steps.count - 1 else { return finish() }
        withAnimation(.easeOut(duration: 0.25)) { step += 1 }
        start = .now
    }

    private func finish() {
        GuideSeen.mark(Self.name)
        close()
    }

    /// The works' pictures: the one shown as large as its page has it, the
    /// rest as their thumbnails (the grid's).
    private func load() async {
        for (index, work) in works.prefix(9).enumerated() {
            if index == 0, let full = GalleryView.picture(of: work.item, backend),
               let image = ImageLoader.inMemory(for: full, maxPixel: GalleryPage.fullPixel) {
                images[work.id] = image
                continue
            }
            guard let request = GalleryView.thumb(of: work.item, backend) else { continue }
            if let image = ImageLoader.inMemory(for: request, maxPixel: GalleryPage.thumbPixel) {
                images[work.id] = image
            } else if let image = try? await ImageLoader.shared.image(
                for: request, maxPixel: GalleryPage.thumbPixel, priority: .high
            ) {
                images[work.id] = image
            }
        }
    }

    // MARK: The scenes

    @ViewBuilder
    private func scene(t: Double, in size: CGSize) -> some View {
        switch step {
        case 0: swipe(t, size)
        case 1: toGrid(t, size)
        case 2: fromGrid(t, size)
        case 3: heart(t, size)
        case 4: hold(t, size)
        default: away(t, size)
        }
    }

    /// Up to the next work, and down back to it.
    private func swipe(_ t: Double, _ size: CGSize) -> some View {
        let up = seg(t, 0.15, 0.42), down = seg(t, 0.60, 0.86)
        let offset = -size.height * (up - down)
        let going = t < 0.5
        let move = going ? up : down
        let from = going ? 0.70 : 0.28, to = going ? 0.28 : 0.70
        let y = lerp(from, to, move) * size.height
        let alpha = going ? seg(t, 0.08, 0.14) * (1 - seg(t, 0.43, 0.48)) : seg(t, 0.54, 0.60) * (1 - seg(t, 0.87, 0.92))
        let trail = (1 ... 5).reversed().map { k in
            CGSize(width: 0, height: lerp(from, to, max(0, move - Double(k) * 0.06)) * size.height - y)
        }
        return ZStack(alignment: .topLeading) {
            page(0, size).offset(y: offset)
            page(1, size).offset(y: offset + size.height)
            GuideFinger(press: 1, trail: trail)
                .position(x: size.width * 0.55, y: y)
                .opacity(alpha)
        }
        .frame(width: size.width, height: size.height)
    }

    /// From the left edge rightward: the work draws back into its tile.
    private func toGrid(_ t: Double, _ size: CGSize) -> some View {
        let p = seg(t, 0.15, 0.62)
        let x = lerp(6, size.width * 0.58, p)
        let trail = (1 ... 5).reversed().map { k in
            CGSize(width: lerp(6, size.width * 0.58, max(0, p - Double(k) * 0.07)) - x, height: 0)
        }
        return ZStack(alignment: .topLeading) {
            wall(size).overlay(Color.black.opacity(0.55 * (1 - p)))
            framed(0, between(full(size), tile(4, size), p), corner: lerp(Self.screenCorner, Self.tileCorner, p))
            if t < 0.7 {
                GuideFinger(press: 1, trail: trail)
                    .position(x: x, y: size.height * 0.5)
                    .opacity(seg(t, 0.06, 0.14) * (1 - seg(t, 0.62, 0.70)))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// A tap on the tile: the work grows out of it.
    private func fromGrid(_ t: Double, _ size: CGSize) -> some View {
        let p = seg(t, 0.38, 0.72)
        let centre = tile(4, size)
        return ZStack(alignment: .topLeading) {
            wall(size).overlay(Color.black.opacity(0.55 * p))
            framed(0, between(centre, full(size), p), corner: lerp(Self.tileCorner, Self.screenCorner, p))
            if t < 0.4 {
                GuideFinger(press: seg(t, 0.22, 0.27) * (1 - seg(t, 0.30, 0.35)))
                    .position(x: centre.midX, y: centre.midY)
                    .opacity(seg(t, 0.10, 0.18) * (1 - seg(t, 0.33, 0.40)))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// Two taps: a heart.
    private func heart(_ t: Double, _ size: CGSize) -> some View {
        let press = max(
            seg(t, 0.20, 0.23) * (1 - seg(t, 0.25, 0.28)),
            seg(t, 0.32, 0.35) * (1 - seg(t, 0.37, 0.40))
        )
        let q = (t - 0.36) / 0.3
        let grow = q < 0.4 ? 1.25 * ease(q / 0.4) : 1.25 - 0.25 * ease((q - 0.4) / 0.3)
        let given = t > 0.38
        let flash = given && t < 0.53 ? 1 + 0.35 * sin(.pi * min(1, (t - 0.38) / 0.15)) : 1
        return ZStack(alignment: .topLeading) {
            page(0, size)
            Image(systemName: given ? "heart.fill" : "heart")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(given ? Theme.heart : .white)
                .frame(width: 44, height: 44)
                .glassEffect(.regular, in: .circle)
                .scaleEffect(flash)
                .position(x: size.width - Theme.gutter - 22, y: 87)
            if t > 0.36 {
                Image(systemName: "heart.fill")
                    .font(.system(size: 96))
                    .foregroundStyle(Theme.heart)
                    .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                    .scaleEffect(max(0.01, grow))
                    .opacity(1 - seg(t, 0.62, 0.75))
                    .position(x: size.width * 0.5, y: size.height * 0.40)
            }
            if t < 0.5 {
                GuideFinger(press: press)
                    .position(x: size.width * 0.5, y: size.height * 0.45)
                    .opacity(seg(t, 0.08, 0.15) * (1 - seg(t, 0.43, 0.50)))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// A hold: the page presses in, the whole work comes on its colours;
    /// drawn up, its card.
    private func hold(_ t: Double, _ size: CGSize) -> some View {
        let press = seg(t, 0.08, 0.30)
        let whole = seg(t, 0.34, 0.42)
        let up = seg(t, 0.55, 0.82)
        let y = size.height * lerp(0.5, 0.25, up)
        let trail = t > 0.55
            ? (1 ... 5).reversed().map { k in
                CGSize(width: 0, height: size.height * lerp(0.5, 0.25, max(0, up - Double(k) * 0.06)) - y)
            }
            : []
        return ZStack(alignment: .topLeading) {
            Color.black
            page(0, size)
                .clipShape(RoundedRectangle(cornerRadius: Self.screenCorner, style: .continuous))
                .scaleEffect(1 - 0.045 * press)
                .opacity(1 - whole)
            wholeWork(size)
                .offset(y: -up * size.height * 0.5)
                .opacity(whole)
            card(size)
                .offset(y: lerp(size.height, size.height * 0.42, up))
            if t < 0.9 {
                GuideFinger(press: 1, trail: trail)
                    .position(x: size.width * 0.5, y: y)
                    .opacity(seg(t, 0.03, 0.08) * (1 - seg(t, 0.84, 0.90)))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    /// From the right edge leftward: out to Odkrywaj.
    private func away(_ t: Double, _ size: CGSize) -> some View {
        let p = seg(t, 0.18, 0.60)
        let x = lerp(size.width - 6, size.width * 0.35, p)
        let trail = (1 ... 5).reversed().map { k in
            CGSize(width: lerp(size.width - 6, size.width * 0.35, max(0, p - Double(k) * 0.07)) - x, height: 0)
        }
        return ZStack(alignment: .topLeading) {
            page(0, size)
                .overlay(Color.black.opacity(0.3 * p))
                .offset(x: -p * size.width * 0.3)
            Theme.paper
                .environment(\.colorScheme, .light)
                .overlay(alignment: .topLeading) {
                    Text(bound: "Odkrywaj")
                        .font(.serif(34, weight: .bold))
                        .foregroundStyle(Theme.ink)
                        .environment(\.colorScheme, .light)
                        .padding(.leading, Theme.gutter + 2)
                        .padding(.top, 100)
                }
                .frame(width: size.width, height: size.height)
                .offset(x: size.width * (1 - p))
            if t < 0.7 {
                GuideFinger(press: 1, trail: trail)
                    .position(x: x, y: size.height * 0.42)
                    .opacity(seg(t, 0.08, 0.16) * (1 - seg(t, 0.62, 0.70)))
            }
        }
        .frame(width: size.width, height: size.height)
    }

    // MARK: Parts

    private static let screenCorner: CGFloat = 55
    private static let tileCorner: CGFloat = 16
    private static let gap: CGFloat = 3

    private func picture(_ index: Int) -> UIImage? {
        guard !works.isEmpty else { return nil }
        return images[works[index % works.count].id]
    }

    /// A work cut to fill the size, as its page cuts it about the middle.
    @ViewBuilder
    private func page(_ index: Int, _ size: CGSize) -> some View {
        if let image = picture(index) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped()
        } else {
            Color(white: 0.14).frame(width: size.width, height: size.height)
        }
    }

    private func framed(_ index: Int, _ rect: CGRect, corner: CGFloat) -> some View {
        page(index, rect.size)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .offset(x: rect.minX, y: rect.minY)
    }

    private func full(_ size: CGSize) -> CGRect { CGRect(origin: .zero, size: size) }

    /// The grid's cells, three by three in the screen's shape; the guide's
    /// work in the middle one (4).
    private func tile(_ cell: Int, _ size: CGSize) -> CGRect {
        let width = (size.width - 2 * Self.gap) / 3, height = (size.height - 2 * Self.gap) / 3
        let column = CGFloat(cell % 3), row = CGFloat(cell / 3)
        return CGRect(x: column * (width + Self.gap), y: row * (height + Self.gap), width: width, height: height)
    }

    private func wall(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            ForEach(0 ..< 9, id: \.self) { cell in
                if cell != 4 {
                    framed(cell < 4 ? cell + 1 : cell, tile(cell, size), corner: Self.tileCorner)
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private var title: String {
        guard let work = works.first else { return "" }
        return work.titlePl ?? work.summary.shownTitle
    }

    private var artist: String {
        guard let work = works.first else { return "" }
        return Names.artist(work.item.artist)
    }

    /// The whole work on its own colours, the card's beginning under it.
    private func wholeWork(_ size: CGSize) -> some View {
        ZStack {
            page(0, size)
                .blur(radius: 40)
                .overlay(Color.black.opacity(0.35))
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    if let image = picture(0) {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Color(white: 0.2).aspectRatio(0.75, contentMode: .fit)
                    }
                }
                .frame(maxWidth: size.width * 0.84, maxHeight: size.height * 0.48)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)
                .frame(maxWidth: .infinity)
                Capsule()
                    .fill(.white.opacity(0.9))
                    .frame(width: 36, height: 5)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 22)
                Text(bound: title)
                    .font(.serif(26, weight: .semibold))
                    .lineLimit(2)
                    .padding(.top, 26)
                if !artist.isEmpty {
                    Text(bound: artist)
                        .font(.serif(19))
                        .lineLimit(1)
                        .padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, Theme.gutter + 2)
            .padding(.top, size.height * 0.14)
        }
        .frame(width: size.width, height: size.height)
    }

    private func card(_ size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(bound: title)
                .font(.serif(26, weight: .semibold))
                .lineLimit(2)
                .foregroundStyle(Theme.ink)
            if !artist.isEmpty {
                Text(bound: artist)
                    .font(.serif(19))
                    .foregroundStyle(Theme.inkSoft)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.gutter + 2)
        .padding(.top, 28)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(Theme.paper, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
        .environment(\.colorScheme, .light)
    }

    // MARK: Time

    private func ease(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        return x * x * (3 - 2 * x)
    }

    private func seg(_ t: Double, _ from: Double, _ to: Double) -> Double { ease((t - from) / (to - from)) }

    private func lerp(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * p }

    private func between(_ a: CGRect, _ b: CGRect, _ p: Double) -> CGRect {
        CGRect(
            x: lerp(a.minX, b.minX, p), y: lerp(a.minY, b.minY, p),
            width: lerp(a.width, b.width, p), height: lerp(a.height, b.height, p)
        )
    }
}
