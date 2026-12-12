import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// The owner's little joke in Galeria (Mateusz 2026-11-28: "Chciałbym dodać
/// jeszcze mały żarcik"): after so many works looked at, on the whole
/// screen or in the grid, a film comes on the whole screen as if it were
/// the next work, for everyone and the owner too. It cannot be swiped
/// past, gone back from or left while it plays; after its end it stays as
/// it ended, and a swipe goes on from it as from any work (22:17: "Nie
/// przewijaj też na końcu automatycznie po zakończeniu filmu. Pozwól by
/// zrobił to użytkownik"). Set in Konfiguracja → Wyświetlanie (`GET` and `PUT
/// /api/gallery/joke`).
struct GalleryJoke: Codable, Equatable, Sendable {
    var on = false
    /// Works looked at before the film comes.
    var after = 30

    static let afterRange = 3 ... 500
    /// What Konfiguracja's stepper goes by.
    static let afterStep = 5

    /// One step of the stepper from `after`: to the next multiple of the
    /// step, within the range.
    func stepped(up: Bool) -> Int {
        let step = Self.afterStep
        let next = up ? (after / step + 1) * step : (after - 1) / step * step
        return min(max(next, Self.afterRange.lowerBound), Self.afterRange.upperBound)
    }
}

/// The joke's turn in Galeria: the works counted, the page that wears the
/// film, and the film played.
@MainActor @Observable final class JokeTurn {
    /// The film, in the app itself.
    nonisolated static let film = Bundle.main.url(forResource: "GalleryJoke", withExtension: "mp4")
    /// What the film is shown as, a work like the others.
    nonisolated static let title = "Autoportret"
    nonisolated static let artist = "Rembrandt van Rijn"
    /// The film plays as soon as its page is the one shown (Mateusz
    /// 2026-11-28 22:17: "Jednak startuj wideo od razu. Bez zwłoki 0,8 s";
    /// its first frame stood 1.5 s, then 0.8 s, before). The phone is
    /// turned up this long into it: the slider is only just on the screen.
    nonisolated static let turnsUp: Duration = .milliseconds(120)
    /// The least the film is heard at, of the phone's loudest: a quieter
    /// phone is turned up to it for the film and back after (20:23: "A jak
    /// ktoś ma ściszony dźwięk to nic z tym nie zrobimy?"; 21:32: "głośność
    /// na 30%").
    nonisolated static let loud: Float = 0.3

    private static let keptKey = "gallery.joke"

    /// As the server had it last: Galeria starts by it before it is asked.
    var joke: GalleryJoke = JokeTurn.kept() {
        didSet {
            guard joke != oldValue else { return }
            if let data = try? JSONEncoder().encode(joke) { UserDefaults.standard.set(data, forKey: Self.keptKey) }
        }
    }

    /// Works looked at since the film was last played, or since the app
    /// was opened: counted anew for each person whenever they close it
    /// (Mateusz 2026-11-28 20:16: "ustawmy go jako resetujący dla każdego
    /// użytkownika gdy zamknie aplikację").
    private(set) var looked = 0
    @ObservationIgnored private var seen: Set<String> = []

    /// The work whose page wears the film: the one after the work shown.
    private(set) var page: String?
    /// The film's first frame, shown till the film plays and under the
    /// card before it.
    private(set) var poster: UIImage?
    /// Among whole works the film is one too, on a ground of its own: its
    /// first frame's glow and its colour, as a work's page tells them
    /// (`FramedGroundLayer`).
    private(set) var glow: UIImage?
    private(set) var tone: UIColor?
    /// Being played: nothing in Galeria answers a finger.
    private(set) var playing = false
    /// Played to its end and still on its page, as it ended: a swipe goes
    /// on from it, and it is gone once its page is left.
    private(set) var over = false
    /// On the page shown, playing or played: only a swipe to another work
    /// answers.
    var shown: Bool { playing || over }
    private(set) var player: AVPlayer?
    @ObservationIgnored private var making = false
    /// The system's own volume slider, on the film's page while it plays:
    /// the only way an app turns the phone up, and with it on the screen
    /// the system shows no volume mark of its own.
    @ObservationIgnored let volume = MPVolumeView(frame: CGRect(x: -400, y: -400, width: 200, height: 40))

    private var slider: UISlider? { volume.subviews.compactMap { $0 as? UISlider }.first }

    /// The phone turned up to `loud` if it is quieter; gives what it was
    /// at, to be put back.
    private func turnUp() -> Float? {
        let now = AVAudioSession.sharedInstance().outputVolume
        guard now < Self.loud - 0.01, let slider else { return nil }
        slider.setValue(Self.loud, animated: false)
        slider.sendActions(for: .valueChanged)
        GalleryLog.note("the joke turns the phone up from \(now)")
        return now
    }

    /// Back to where it was, unless a hand has changed it meanwhile.
    private func turnBack(to before: Float?) {
        guard let before, let slider else { return }
        guard abs(AVAudioSession.sharedInstance().outputVolume - Self.loud) < 0.04 else { return }
        slider.setValue(before, animated: false)
        slider.sendActions(for: .valueChanged)
    }

    private static func kept() -> GalleryJoke {
        guard let data = UserDefaults.standard.data(forKey: keptKey),
              let kept = try? JSONDecoder().decode(GalleryJoke.self, from: data)
        else { return GalleryJoke() }
        return kept
    }

    /// The film is to come with the next work.
    var due: Bool { joke.on && Self.film != nil && looked >= joke.after }

    /// Works looked at, each once.
    func look(_ ids: some Sequence<String>) {
        guard joke.on, !playing else { return }
        var new = 0
        for id in ids where seen.insert(id).inserted { new += 1 }
        guard new > 0 else { return }
        looked += new
    }

    /// The film is put on `id`'s page, once its first frame is had. A page
    /// that wears it already keeps it while `keep` says so.
    func place(on id: String?, keep: Bool) {
        guard due, !shown else { return }
        if page != nil, keep { return }
        guard let id else { page = nil; return }
        if poster != nil, player != nil { page = id; return }
        page = nil
        guard !making, let film = Self.film else { return }
        making = true
        Task {
            defer { making = false }
            let maker = AVAssetImageGenerator(asset: AVURLAsset(url: film))
            maker.appliesPreferredTrackTransform = true
            maker.requestedTimeToleranceBefore = .zero
            maker.requestedTimeToleranceAfter = .zero
            guard let first = try? await maker.image(at: .zero).image else { return }
            let player = AVPlayer(url: film)
            player.actionAtItemEnd = .pause
            self.player = player
            let frame = UIImage(cgImage: first)
            let ground = await Task.detached(priority: .utility) {
                (
                    Glow.edges(of: frame, reach: Glow.far, hold: Glow.farHold, fade: Glow.farFade, from: Glow.farSmall),
                    JokeTurn.tone(of: first)
                )
            }.value
            glow = ground.0
            tone = ground.1
            poster = frame
            if due, !shown, page == nil { page = id }
        }
    }

    /// The picture's colour, all of it as one.
    nonisolated static func tone(of picture: CGImage) -> UIColor? {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .medium
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return UIColor(
            red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1
        )
    }

    /// The film is not to come: turned off meanwhile.
    func drop() {
        guard !shown else { return }
        page = nil
    }

    /// The page that wears the film is the one shown.
    func begin() {
        guard page != nil, !shown, player != nil else { return }
        playing = true
        GalleryLog.note("the joke begins after \(looked) works")
    }

    /// The film played to its end, where it stays. Let go too when the
    /// film cannot be played, never holding Galeria for good.
    func play() async {
        guard playing, let player else { return }
        // Heard with the ringer off too (20:16: "Ma mówić zawsze").
        let sound = AVAudioSession.sharedInstance()
        try? sound.setCategory(.playback, mode: .moviePlayback)
        try? sound.setActive(true)
        defer {
            // Whatever played before goes on.
            try? sound.setActive(false, options: .notifyOthersOnDeactivation)
            try? sound.setCategory(.ambient)
        }
        await player.seek(to: .zero)
        player.play()
        let ended = Ended()
        let watch = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: player.currentItem, queue: .main
        ) { _ in ended.set() }
        defer { NotificationCenter.default.removeObserver(watch) }
        try? await Task.sleep(for: Self.turnsUp)
        if Task.isCancelled { return }
        let before = turnUp()
        let long = (try? await player.currentItem?.asset.load(.duration).seconds) ?? 10
        // Counted while the app runs: put aside, the film waits.
        var ticks = 0
        let most = Int((long.isFinite ? long : 10) + 8) * 10
        while !ended.isSet, ticks < most {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { turnBack(to: before); return }
            if player.currentItem?.status == .failed { break }
            if UIApplication.shared.applicationState == .active {
                ticks += 1
                if player.rate == 0, !ended.isSet { player.play() }
            }
        }
        GalleryLog.note("the joke is over")
        player.pause()
        turnBack(to: before)
        looked = 0
        seen = []
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            over = true
            playing = false
        }
    }

    /// Its page was left: the work under it is a work again.
    func gone() {
        guard over else { return }
        GalleryLog.note("the joke goes")
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            page = nil
            over = false
        }
        player?.seek(to: .zero) { _ in }
    }

    private final class Ended: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }
}

/// The film on its work's page: a card as the pages are, with a title and
/// an artist as a work has. Its first frame till it plays.
struct JokeFilm: View {
    let turn: JokeTurn
    /// The card's cut, as the page under has it.
    let foot: CGFloat
    let insets: EdgeInsets
    /// Among whole works: the whole of the film where a whole work lies
    /// (`FramedPlace`), its caption where theirs is, on Galeria's ground
    /// and not a card of its own (the critic's review of 2026-12-12: a
    /// black card as tall as the screen came up between whole works).
    var framed = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if framed { whole } else { card }
    }

    private var whole: some View {
        GeometryReader { geo in
            let place = FramedPlace(
                picture: turn.poster?.size ?? CGSize(width: 478, height: 1040), box: geo.size, insets: insets
            )
            ZStack {
                ZStack {
                    if let poster = turn.poster {
                        Image(uiImage: poster)
                            .resizable()
                            .frame(width: place.size.width, height: place.size.height)
                    }
                    if turn.shown, let player = turn.player {
                        FilmLayer(player: player, whole: true)
                        Loudness(slider: turn.volume).frame(width: 1, height: 1).opacity(0.02).allowsHitTesting(false)
                    }
                }
                .frame(width: place.size.width, height: place.size.height)
                .clipShape(RoundedRectangle(cornerRadius: GalleryPage.wholeCorner, style: .continuous))
                .offset(place.offset)
                if turn.shown {
                    let turned = geo.size.width > geo.size.height
                    let trailing = place.beside.map { max(geo.size.width - $0 - Theme.gutter - 2, 0) } ?? insets.trailing
                    GalleryCaptionText(
                        title: JokeTurn.title, artist: JokeTurn.artist, sides: (insets.leading, trailing), plain: true,
                        lines: place.beside == nil ? 2 : 4,
                        ink: turn.tone.map { FramedInk.scheme(lightness: FramedInk.lightness(of: $0), light: scheme == .light) }
                    )
                    .padding(.bottom, max(insets.bottom, turned ? 20 : 34))
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                    .transition(.opacity.animation(.easeOut(duration: 0.4).delay(0.1)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(JokeTurn.artist), \(JokeTurn.title)")
    }

    private var card: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let poster = turn.poster {
                    Image(uiImage: poster)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                // Only while it plays: under the card before it, the
                // player's layer was not laid as the page is (scaled, a
                // little down), and that card's foot was black (run 36).
                if turn.shown, let player = turn.player {
                    FilmLayer(player: player)
                    Loudness(slider: turn.volume).frame(width: 1, height: 1).opacity(0.02).allowsHitTesting(false)
                }
                // As a work's own: only on the page shown, coming in gently
                // (its shade made the card's edge under the work before it
                // black, run 37). It stays (Mateusz 2026-11-28 21:30: "Podpis
                // autora był ok").
                if turn.shown {
                    GalleryCaptionText(title: JokeTurn.title, artist: JokeTurn.artist)
                        .padding(.bottom, max(insets.bottom, 34))
                        .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
                        .transition(.opacity.animation(.easeOut(duration: 0.4).delay(0.1)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipShape(CardCut(foot: foot, corner: StackedPage.corner(geo.size)))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(JokeTurn.artist), \(JokeTurn.title)")
    }
}

/// The system's volume slider, in the window and out of sight.
private struct Loudness: UIViewRepresentable {
    let slider: MPVolumeView

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.clipsToBounds = false
        view.addSubview(slider)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// The player's own layer, filling the page as a work cut to the screen.
private struct FilmLayer: UIViewRepresentable {
    let player: AVPlayer
    /// The whole of the film in its place, not cut to fill it.
    var whole = false

    final class Screen: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var film: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.isUserInteractionEnabled = false
        view.film.videoGravity = whole ? .resizeAspect : .resizeAspectFill
        view.film.player = player
        return view
    }

    func updateUIView(_ view: Screen, context: Context) {
        if view.film.player !== player { view.film.player = player }
    }
}
