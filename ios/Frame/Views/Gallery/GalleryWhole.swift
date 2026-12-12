import SwiftUI
import UIKit

/// How Galeria shows its works, each person's own choice on this phone
/// (Konfiguracja → Wyświetlanie; Mateusz 2026-12-11 21:42 UTC: "ustawienie
/// czy Galeria działa w trybie pełnego ekranu czy całego dzieła dajmy
/// w konfiguracji każdemu użytkownikowi a nie w ikonce na ekranie
/// galerii"). Whole works: each the whole of it on its glow, the caption
/// where it is on the cut work, a swipe up or down to the next whole one,
/// a hold straight into its card (sketches of 2026-12-11, layout B).
enum GalleryMode {
    static let wholeKey = "gallery.whole"
}

/// Where a whole work lies on its page (`GalleryPage.framed`): as large as
/// the room between the status bar and the caption, which keeps its place
/// low on the screen, in the middle of that room. Room is kept for a title
/// of two lines, so a work never moves when its Polish title comes.
struct FramedPlace: Equatable {
    let size: CGSize
    /// From the page's middle.
    let offset: CGSize

    /// Above the work and at its sides (points).
    static let gap: CGFloat = 12
    /// The caption's text and its foot under it (`GalleryCaptionText`):
    /// two lines of title (26 pt serif), the artist (19 pt) and 12 under
    /// them, with a little air above.
    static let caption: CGFloat = 2 * 31 + 6 + 23 + 12 + 16

    /// Turned, the caption lies beside the work where that leaves the work
    /// larger than under it (the critic's review of 2026-12-12: under it,
    /// a work on a phone on its side had some 270 points of height): where
    /// the caption ends, from the page's leading edge. Nil: under the work.
    let beside: CGFloat?

    /// The least room the caption has beside the work, from the screen's
    /// side, and what lies between the two.
    static let besideLeast: CGFloat = 220
    static let besideMost: CGFloat = 340
    static let besideGap: CGFloat = 24

    init(picture: CGSize, box: CGSize, insets: EdgeInsets) {
        let turned = box.width > box.height
        let top = max(insets.top, 20) + Self.gap
        // The caption's own foot (`GalleryPage.caption`).
        let foot = max(insets.bottom, turned ? 20 : 34)
        let side = max(Self.gap, insets.leading, insets.trailing)
        let wide = max(picture.width, 1), tall = max(picture.height, 1)
        let under = CGSize(width: max(box.width - side * 2, 1), height: max(box.height - top - foot - Self.caption, 1))
        let below = min(under.width / wide, under.height / tall)
        // Beside it: the work down to the caption's own foot line.
        let column = Self.besideLeast + Self.besideGap
        let free = CGSize(width: max(box.width - side * 2 - column, 1), height: max(box.height - top - foot - Self.gap, 1))
        let aside = min(free.width / wide, free.height / tall)
        if turned, aside > below {
            size = CGSize(width: wide * aside, height: tall * aside)
            // In the screen's middle where the caption has its room at the
            // side, else as far from it as the caption needs.
            let x = max((box.width - size.width) / 2, side + column)
            let y = top + (free.height - size.height) / 2
            offset = CGSize(
                width: x + size.width / 2 - box.width / 2,
                height: y + size.height / 2 - box.height / 2
            )
            beside = min(x - Self.besideGap, side + Self.besideMost)
            return
        }
        beside = nil
        size = CGSize(width: wide * below, height: tall * below)
        let x = side + (under.width - size.width) / 2
        let y = top + (under.height - size.height) / 2
        offset = CGSize(
            width: x + size.width / 2 - box.width / 2,
            height: y + size.height / 2 - box.height / 2
        )
    }
}

/// A whole work's glow, where its page has the work.
struct Lie {
    let edges: UIImage
    let size: CGSize
    let offset: CGSize

    struct Key: Equatable {
        let glow: ObjectIdentifier?
        let size: CGSize
        let offset: CGSize
    }
}

/// Galeria's ground under its whole works: how far the pages are scrolled
/// (in pages) and each work's glow, told by its page.
@MainActor @Observable final class FramedGround {
    var at: CGFloat = 0
    var lies: [String: Lie] = [:]
    /// The order they were told in: the oldest go first, never the ones
    /// about the work shown, which its pages told last.
    @ObservationIgnored private var told: [String] = []

    func keep(_ lie: Lie, for id: String) {
        told.removeAll { $0 == id }
        told.append(id)
        while told.count > Self.most { lies[told.removeFirst()] = nil }
        lies[id] = lie
    }

    static let most = 40
}

/// Under the whole works, lying still while they are scrolled: the ground
/// and the glow of the work shown, flowing into the next one's in step
/// with the finger, so that no edge between two grounds is ever seen
/// (Mateusz 2026-12-11 21:40 UTC: "gradient tła pomiędzy dziełami, przy
/// przewijaniu „przenika”, przelewa się płynnie?").
struct FramedGroundLayer: View {
    let ground: FramedGround
    let works: [RemoteItem]
    /// The joke's film on a work's page has a ground of its own, not that
    /// work's.
    let joke: JokeTurn
    let box: CGSize
    let insets: EdgeInsets
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let at = max(ground.at, 0)
        let first = Int(at.rounded(.down))
        let share = at - CGFloat(first)
        ZStack {
            Color.black
            if works.indices.contains(first) { layer(works[first]) }
            // Always there, the next one's, only unseen at rest: laid anew
            // at a swipe's start, its glow came in as if just told.
            if works.indices.contains(first + 1) {
                layer(works[first + 1]).opacity(share)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func layer(_ work: RemoteItem) -> some View {
        if joke.page == work.id { film } else { own(work) }
    }

    private var film: some View {
        ZStack {
            GalleryPage.toned(joke.tone ?? .black, light: scheme == .light)
            if let glow = joke.glow, let poster = joke.poster, box.width > 0 {
                let place = FramedPlace(picture: poster.size, box: box, insets: insets)
                Glow(edges: glow, size: place.size, offset: place.offset, spread: Glow.far)
                    .opacity(scheme == .light ? 0.62 : 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func own(_ work: RemoteItem) -> some View {
        ZStack {
            GalleryPage.ground(of: work, light: scheme == .light)
            // Told a moment after its page is laid: it comes in, never
            // all at once in the middle of a swipe.
            if let lie = ground.lies[work.id] {
                Glow(edges: lie.edges, size: lie.size, offset: lie.offset, spread: Glow.far)
                    .opacity(scheme == .light ? 0.62 : 1)
                    .transition(.opacity.animation(.easeOut(duration: 0.35)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }
}

/// Konfiguracja → Wyświetlanie: how Galeria shows its works, on this phone.
struct GalleryLookSection: View {
    @AppStorage(GalleryMode.wholeKey) private var whole = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Galeria", subtitle: "Tylko w aplikacji na tym telefonie")
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Galeria", selection: $whole) {
                        Text(bound: "Pełny ekran").tag(false)
                        Text(bound: "Całe dzieło").tag(true)
                    }
                    .pickerStyle(.segmented)
                    Text(bound: whole
                        ? "Każde dzieło w całości, na tle w jego barwach. Przytrzymanie otwiera kartę dzieła."
                        : "Dzieło wypełnia cały ekran. Przytrzymanie pokazuje je w całości, a pociągnięcie w górę otwiera kartę.")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
        }
    }
}
