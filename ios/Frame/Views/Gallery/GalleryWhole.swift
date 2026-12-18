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
    /// Whether the choice between the two was put before him on this
    /// phone (`GalleryChoice`).
    static let chosenKey = "gallery.chosen"

    static var chosen: Bool {
        get { UserDefaults.standard.bool(forKey: chosenKey) }
        set { UserDefaults.standard.set(newValue, forKey: chosenKey) }
    }

    /// Whether Galeria asks now: once on a phone. The demo's Galeria (the
    /// shots, the probes) is not asked unless told to (`-galleryChoice
    /// YES`, which asks once at every start).
    @MainActor static func asks(demo: Bool) -> Bool {
        if UserDefaults.standard.bool(forKey: "galleryChoice") { return !GalleryAsk.shared.answered }
        return !demo && !chosen
    }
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

    /// The heart in the screen's corner (`GalleryView.heartButton`): how
    /// far in from the trailing edge and down from the top it reaches,
    /// with a little air. A work never lies under it.
    static let heart = CGSize(width: 54, height: 46)

    init(picture: CGSize, box: CGSize, insets: EdgeInsets) {
        let turned = box.width > box.height
        let top = max(insets.top, 20) + Self.gap
        // The caption's own foot (`GalleryPage.caption`).
        let foot = max(insets.bottom, turned ? 20 : 34)
        let side = max(Self.gap, insets.leading, insets.trailing)
        let wide = max(picture.width, 1), tall = max(picture.height, 1)
        let heart = CGRect(
            x: box.width - insets.trailing - Self.heart.width, y: 0,
            width: insets.trailing + Self.heart.width, height: insets.top + Self.heart.height
        )
        // As large as the room has it, in its middle.
        func fit(_ room: CGRect) -> CGRect {
            let scale = min(max(room.width, 1) / wide, max(room.height, 1) / tall)
            let size = CGSize(width: wide * scale, height: tall * scale)
            return CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height)
        }
        // Clear of the heart: under it, or on a phone on its side beside
        // it where that leaves more of the work.
        func clear(_ room: CGRect) -> CGRect {
            let lies = fit(room)
            guard lies.intersects(heart) else { return lies }
            let lower = fit(CGRect(x: room.minX, y: heart.maxY, width: room.width, height: room.maxY - heart.maxY))
            guard turned else { return lower }
            let narrower = fit(CGRect(x: room.minX, y: room.minY, width: heart.minX - room.minX, height: room.height))
            return narrower.width > lower.width ? narrower : lower
        }
        let under = clear(CGRect(
            x: side, y: top, width: box.width - side * 2, height: box.height - top - foot - Self.caption
        ))
        // Beside it: the work down to the caption's own foot line, in the
        // middle of what the caption's column leaves.
        let column = Self.besideLeast + Self.besideGap
        let aside = clear(CGRect(
            x: side + column, y: top, width: box.width - side * 2 - column, height: box.height - top - foot - Self.gap
        ))
        let apart = turned && aside.width > under.width
        let lies = apart ? aside : under
        beside = apart ? min(lies.minX - Self.besideGap, side + Self.besideMost) : nil
        size = lies.size
        offset = CGSize(width: lies.midX - box.width / 2, height: lies.midY - box.height / 2)
    }
}

/// The ink of a whole work's caption: by how light its ground is under it
/// (the work's glow over the paper or the dark), not by the phone's mode
/// alone. On paper a dark work's glow is dark, and the dark ink on it was
/// hard to read (Vermeer's Allegory and the joke's Rembrandt in the
/// probe's shots of 2026-12-12); in the dark a drawing on white paper
/// glows light.
enum FramedInk {
    /// How light a picture is, all of it as one (0 to 1).
    nonisolated static func lightness(of picture: UIImage) -> CGFloat? {
        guard let image = picture.cgImage, let tone = JokeTurn.tone(of: image) else { return nil }
        return lightness(of: tone)
    }

    nonisolated static func lightness(of tone: UIColor) -> CGFloat {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        tone.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return 0.299 * red + 0.587 * green + 0.114 * blue
    }

    /// The mode whose ink is read on the ground of a work that light: on
    /// paper of 0.93 the work's colour and its glow over that
    /// (`FramedGroundLayer.paperTone` and `paperGlow`), in the dark the
    /// glow alone.
    static func scheme(lightness: CGFloat, light: Bool) -> ColorScheme {
        let ground = light ? 0.56 * lightness + 0.41 : 0.9 * lightness + 0.02
        return ground > least ? .light : .dark
    }

    /// The darkest ground the dark ink is read on.
    static let least: CGFloat = 0.55
}

/// A whole work's glow, where its page has the work.
struct Lie {
    let edges: UIImage
    let size: CGSize
    let offset: CGSize
    /// The work's colour, all of it as one: on paper the ground past the
    /// glow's reach is that colour's too (`FramedGroundLayer.paper`).
    var tone: UIColor?

    struct Key: Equatable {
        let glow: ObjectIdentifier?
        let size: CGSize
        let offset: CGSize
        var toned = false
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
            paper(GalleryPage.toned(joke.tone ?? .black, light: scheme == .light), joke.tone)
            if let glow = joke.glow, let poster = joke.poster, box.width > 0 {
                let place = FramedPlace(picture: poster.size, box: box, insets: insets)
                Glow(edges: glow, size: place.size, offset: place.offset, spread: Glow.far)
                    .opacity(scheme == .light ? Self.paperGlow : 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    /// How much of the work's colour the paper has all over, and how much
    /// of the glow lies on that: about the work the two are what the glow
    /// alone was on bare paper (0.62 of 0.9; with the paper as toned as
    /// that and the whole glow on it, every ground on paper was a grey
    /// and the paper gone, the probe's shots of 2026-12-12).
    static let paperTone: CGFloat = 0.35
    /// In the dark the whole glow lies on the ground, so the ground has
    /// nearly as much of the work's colour as the glow gives: with a
    /// third of it, a drawing on white paper still had a grey band at the
    /// screen's side past its glow (the probe's shots of 2026-12-12).
    static let darkTone: CGFloat = 0.8
    static let paperGlow: CGFloat = 0.4

    /// On paper the ground has the work's colour all over, as its glow
    /// gives it about the work: a small dark work's glow ended short of
    /// the screen's edge and the paper past it was a white band round a
    /// brown ground (the joke's film on a phone on its side, the probe's
    /// shots of 2026-12-12).
    private func paper(_ ground: Color, _ tone: UIColor?) -> Color {
        // In the dark too: a drawing on white paper glows light, and the
        // dark past its glow was a band at the screen's side.
        guard let tone else { return ground }
        return ground.mix(with: Color(tone), by: scheme == .light ? Self.paperTone : Self.darkTone)
    }

    private func own(_ work: RemoteItem) -> some View {
        ZStack {
            paper(GalleryPage.ground(of: work, light: scheme == .light), ground.lies[work.id]?.tone)
                .animation(GalleryEntry.covering ? nil : .easeOut(duration: 0.35), value: ground.lies[work.id]?.tone != nil)
            // Told a moment after its page is laid: it comes in, never
            // all at once in the middle of a swipe.
            if let lie = ground.lies[work.id] {
                Glow(edges: lie.edges, size: lie.size, offset: lie.offset, spread: Glow.far)
                    .opacity(scheme == .light ? Self.paperGlow : 1)
                    .transition(GalleryEntry.covering ? AnyTransition.identity : AnyTransition.opacity.animation(.easeOut(duration: 0.35)))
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

/// Konfiguracja → Wyświetlanie, the owner's: how long a quick run of
/// swipes brings the grid, for everyone (`GalleryPace`). Saved when the
/// slider is let go; not shown while the server has none to tell of (an
/// older one).
struct GalleryPaceSection: View {
    @Environment(AppModel.self) private var model
    /// As the server last said, nil until it has.
    @State private var saved: GalleryPaceSet?
    @State private var pace = GalleryPace.standard
    @State private var failed = false

    private func save(_ value: Double) {
        guard let before = saved, abs(before.pace - value) > 0.01 else { return }
        let wanted = GalleryPaceSet(pace: GalleryPace.held(value))
        saved = wanted
        Task {
            do {
                let set = try await model.backend.saveGalleryPace(wanted)
                saved = set
                pace = set.pace
                GalleryPace.keep(set)
                failed = false
            } catch {
                saved = before
                pace = before.pace
                failed = true
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if saved != nil {
                SectionHeader(title: "Siatka przy przewijaniu", subtitle: "U wszystkich domowników i gości, u Ciebie też")
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(bound: "Tempo przejścia w siatkę")
                        Slider(value: $pace, in: GalleryPace.range, step: GalleryPace.step) {
                            Text(bound: "Tempo przejścia w siatkę")
                        } minimumValueLabel: {
                            Text("Jak dotąd").font(.caption)
                        } maximumValueLabel: {
                            Text("Nigdy").font(.caption)
                        } onEditingChanged: { editing in
                            if !editing { save(pace) }
                        }
                        .tint(Theme.ink)
                        .accessibilityValue(GalleryPace.label(pace))
                        Text(bound: GalleryPace.label(pace))
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                        if abs(pace - GalleryPace.standard) > 0.01 {
                            Button("Przywróć domyślne") {
                                pace = GalleryPace.standard
                                save(pace)
                            }
                            .font(.caption)
                            .tint(Theme.ink)
                        }
                        if failed {
                            Text(bound: "Nie udało się zapisać. Spróbuj jeszcze raz.")
                                .font(.caption)
                                .foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
            }
        }
        .task {
            guard let set = try? await model.backend.galleryPace() else { return }
            saved = set
            pace = set.pace
            GalleryPace.keep(set)
        }
    }
}
