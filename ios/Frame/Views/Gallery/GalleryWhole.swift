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

    init(picture: CGSize, box: CGSize, insets: EdgeInsets) {
        let turned = box.width > box.height
        let top = max(insets.top, 20) + Self.gap
        // The caption's own foot (`GalleryPage.caption`).
        let foot = max(insets.bottom, turned ? 20 : 34)
        let bottom = foot + Self.caption
        let side = max(Self.gap, insets.leading, insets.trailing)
        let room = CGSize(width: max(box.width - side * 2, 1), height: max(box.height - top - bottom, 1))
        let scale = min(room.width / max(picture.width, 1), room.height / max(picture.height, 1))
        size = CGSize(width: picture.width * scale, height: picture.height * scale)
        let x = side + (room.width - size.width) / 2
        let y = top + (room.height - size.height) / 2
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

    private func layer(_ work: RemoteItem) -> some View {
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
