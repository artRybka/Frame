import SwiftUI
import UIKit

/// Whether the choice between Galeria's two ways is up: `RootView` puts
/// it up over everything when Galeria first comes, and Galeria counts no
/// look and gives no hint under it.
@MainActor @Observable final class GalleryAsk {
    static let shared = GalleryAsk()
    var up = false
    /// Answered since the app started: a probe's `-galleryChoice YES`
    /// asks once a start.
    var answered = false
}

/// The choice between Galeria's two ways with its works, asked once, the
/// first time Galeria comes after the update that brought the second
/// (Mateusz 2026-12-12 10:42 UTC: "Przy pierwszym uruchomieniu po
/// aktualizacji pokaż plansze wyboru sposobu wyświetlania galerii";
/// 10:45: "A dodasz jakoś do tego podgląd widoku siatki?"; 10:53, of the
/// second sketch: "Jest super. Buduj."): a card for each way with a work
/// and its grid as that way shows them, the way Galeria has now chosen
/// already, and "Gotowe". It is kept on this phone (`GalleryMode`) and
/// changed later in Konfiguracja.
struct GalleryChoice: View {
    let done: () -> Void

    @AppStorage(GalleryMode.wholeKey) private var whole = false
    @State private var pick: Bool?
    @State private var works: [Sample] = []

    /// A picture for the looks, with its colour as one.
    struct Sample: Identifiable {
        let id: Int
        let picture: UIImage
        let tone: UIColor
    }

    /// The pictures the looks are drawn with: the app's own (the demo's
    /// works), the first of them the work on the two pages.
    static let stems = [
        "aic_16571", "aic_27992", "aic_86204", "aic_4368", "aic_16568", "aic_2906", "aic_97439", "aic_87088",
        "aic_13405", "aic_61616", "aic_111436", "aic_80607", "aic_24645", "aic_14598",
    ]
    static let title = "Arrival of the Normandy Train, Gare Saint-Lazare"
    static let artist = "Claude Monet"

    /// The screen the looks are drawn as, before they are made small.
    static let screen = CGSize(width: 402, height: 874)
    static let insets = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
    /// The widest a look is (points), and what lies between two.
    static let widest: CGFloat = 92
    static let between: CGFloat = 10

    private var chosen: Bool { pick ?? whole }

    var body: some View {
        GeometryReader { geo in
            let turned = geo.size.width > geo.size.height
            ZStack {
                Theme.paper.ignoresSafeArea()
                if turned { onItsSide(geo.size) } else { upright(geo.size) }
            }
        }
        .task {
            guard works.isEmpty else { return }
            works = await Task.detached(priority: .userInitiated) { Self.samples() }.value
        }
    }

    private func upright(_ size: CGSize) -> some View {
        // What the head and the foot leave, between the two cards.
        let room = (size.height - 150 - 132 - 14) / 2 - 28
        let wide = min(Self.widest, max(room, 60) * Self.screen.width / Self.screen.height)
        return VStack(alignment: .leading, spacing: 0) {
            head
                .padding(.horizontal, 24)
                .padding(.top, 18)
            Spacer(minLength: 12)
            VStack(spacing: 14) {
                card(false, wide: wide)
                card(true, wide: wide)
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 12)
            foot
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
        }
    }

    private func onItsSide(_ size: CGSize) -> some View {
        let wide = min(Self.widest, max(size.height - 150, 60) * Self.screen.width / Self.screen.height)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 16) {
                head
                Spacer(minLength: 12)
                VStack(spacing: 6) {
                    button
                    later
                }
                .frame(width: 240)
            }
            HStack(spacing: 14) {
                card(false, wide: wide)
                card(true, wide: wide)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 6) {
            Eyebrow("Galeria", color: Theme.vermilion)
            Text(bound: "Jak chcesz oglądać dzieła?")
                .font(.serif(32, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var foot: some View {
        VStack(spacing: 10) {
            button
            later
        }
    }

    private var button: some View {
        Button {
            whole = chosen
            GalleryMode.chosen = true
            GalleryAsk.shared.answered = true
            done()
        } label: {
            Text(bound: "Gotowe")
        }
        .buttonStyle(PrimaryButtonStyle())
    }

    private var later: some View {
        Text(bound: "Zmienisz to później w Konfiguracji.")
            .font(.footnote)
            .foregroundStyle(Theme.inkSoft)
            .frame(maxWidth: .infinity)
    }

    /// One way's card: a work and its grid as that way shows them, its
    /// name and a few words, and whether it is the one chosen.
    private func card(_ way: Bool, wide: CGFloat) -> some View {
        let on = chosen == way
        let tall = wide * Self.screen.height / Self.screen.width
        return Button {
            withAnimation(.snappy(duration: 0.2)) { pick = way }
        } label: {
            HStack(alignment: .top, spacing: Self.between) {
                GalleryChoiceLook(works: works, whole: way, grid: false, wide: wide)
                GalleryChoiceLook(works: works, whole: way, grid: true, wide: wide)
                VStack(alignment: .leading, spacing: 8) {
                    Text(bound: way ? "Całe dzieło" : "Pełny ekran")
                        .font(.serif(21, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(bound: way
                        ? "Każde dzieło w całości, na tle w jego barwach. W siatce też całe."
                        : "Dzieło wypełnia ekran. W siatce kafle w kształcie ekranu.")
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSoft)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 24))
                        .foregroundStyle(on ? Theme.ink : Theme.inkSoft.opacity(0.7))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .padding(.leading, 6)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: tall)
            }
            .padding(14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(on ? Theme.ink : Theme.inkSoft.opacity(0.22), lineWidth: on ? 2.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(way ? "Całe dzieło" : "Pełny ekran")
        .accessibilityValue(on ? "wybrane" : "")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// The app's own pictures, small.
    nonisolated static func samples() -> [Sample] {
        var made: [Sample] = []
        for (n, stem) in stems.enumerated() {
            guard let url = Bundle.main.url(forResource: stem, withExtension: "jpg"),
                  let picture = UIImage(contentsOfFile: url.path),
                  picture.size.width > 0, picture.size.height > 0
            else { continue }
            // The first is a page's work, the others tiles.
            let side: CGFloat = n == 0 ? 600 : 200
            let scale = min(1, side / max(picture.size.width, picture.size.height))
            let small = picture.preparingThumbnail(
                of: CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
            ) ?? picture
            let tone = small.cgImage.flatMap { JokeTurn.tone(of: $0) } ?? .gray
            made.append(Sample(id: n, picture: small, tone: tone))
        }
        return made
    }
}

/// One look on a card: a screen of Galeria drawn as large as the phone's
/// and made small, a page with its work or the grid, in one of the two
/// ways. Laid by the same reckonings as Galeria itself (`Fill`,
/// `FramedPlace`, `GridMetrics`, `ColumnsLayout`), so it is what the way
/// gives.
struct GalleryChoiceLook: View {
    let works: [GalleryChoice.Sample]
    let whole: Bool
    let grid: Bool
    let wide: CGFloat

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let screen = GalleryChoice.screen
        let small = wide / screen.width
        let tall = screen.height * small
        ZStack {
            Color.black
            if grid {
                if whole { columns } else { tiles }
            } else if let work = works.first {
                if whole { framed(work) } else { cut(work) }
            }
        }
        .frame(width: screen.width, height: screen.height)
        .clipped()
        .scaleEffect(small, anchor: .topLeading)
        .frame(width: wide, height: tall, alignment: .topLeading)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.gray.opacity(0.45), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }

    /// The work cut to the screen, its caption low on it.
    private func cut(_ work: GalleryChoice.Sample) -> some View {
        let screen = GalleryChoice.screen
        return ZStack(alignment: .bottom) {
            Image(uiImage: work.picture)
                .resizable()
                .scaledToFill()
                .frame(width: screen.width, height: screen.height)
                .clipped()
            GalleryCaptionText(title: GalleryChoice.title, artist: GalleryChoice.artist)
                .padding(.bottom, GalleryChoice.insets.bottom)
        }
        .frame(width: screen.width, height: screen.height)
    }

    /// The whole work on its ground, its caption under it.
    private func framed(_ work: GalleryChoice.Sample) -> some View {
        let screen = GalleryChoice.screen, light = scheme == .light
        let place = FramedPlace(picture: work.picture.size, box: screen, insets: GalleryChoice.insets)
        let ground = GalleryPage.toned(work.tone, light: light)
            .mix(with: Color(work.tone), by: light ? FramedGroundLayer.paperTone : FramedGroundLayer.darkTone)
        return ZStack(alignment: .bottom) {
            ground
            Image(uiImage: work.picture)
                .resizable()
                .frame(width: place.size.width, height: place.size.height)
                .clipShape(RoundedRectangle(cornerRadius: GalleryPage.wholeCorner, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
                .offset(place.offset)
                .frame(width: screen.width, height: screen.height)
            GalleryCaptionText(
                title: GalleryChoice.title, artist: GalleryChoice.artist, plain: true,
                ink: FramedInk.scheme(lightness: FramedInk.lightness(of: work.tone), light: light)
            )
            .padding(.bottom, GalleryChoice.insets.bottom)
        }
        .frame(width: screen.width, height: screen.height)
    }

    /// The grid of small screens.
    private var tiles: some View {
        let metrics = GridMetrics(area: GalleryChoice.screen)
        return ZStack(alignment: .topLeading) {
            if !works.isEmpty {
                ForEach(0 ..< 12, id: \.self) { n in
                    let cell = metrics.cell(n)
                    Image(uiImage: works[n % works.count].picture)
                        .resizable()
                        .scaledToFill()
                        .frame(width: cell.width, height: cell.height)
                        .clipShape(RoundedRectangle(cornerRadius: metrics.corner, style: .continuous))
                        .offset(x: cell.minX, y: cell.minY)
                }
            }
        }
        .frame(width: GalleryChoice.screen.width, height: GalleryChoice.screen.height, alignment: .topLeading)
    }

    /// The columns of whole works.
    private var columns: some View {
        let metrics = GridMetrics(area: GalleryChoice.screen)
        // Twice over: the columns run past the screen's foot.
        let shown = works + works
        let laid = ColumnsLayout(
            aspects: shown.map { $0.picture.size.width / max($0.picture.size.height, 1) }, lead: 0, waiting: 0,
            metrics: metrics, insets: GalleryChoice.insets, round: GalleryPage.wholeCorner
        )
        return ZStack(alignment: .topLeading) {
            ForEach(shown.indices, id: \.self) { n in
                let cell = laid.cell(n)
                Image(uiImage: shown[n].picture)
                    .resizable()
                    .frame(width: cell.width, height: cell.height)
                    .clipShape(RoundedRectangle(cornerRadius: laid.corner(n), style: .continuous))
                    .offset(x: cell.minX, y: cell.minY)
            }
        }
        .frame(width: GalleryChoice.screen.width, height: GalleryChoice.screen.height, alignment: .topLeading)
    }
}
