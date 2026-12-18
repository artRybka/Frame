import CoreImage
import SwiftUI

/// "Galeria", the first tab (Mateusz 2026-11-23): works one after another on
/// the whole screen, cut to fill it. A swipe up brings the next, down the one
/// before; the order is the person's own (`GET /api/gallery`: their hearts,
/// works like them, new ones).
///
/// Two views and no more (2026-11-24 18:31: "Zrezygnujmy chyba z widoku
/// „całego dzieła”, bo wprowadza zamieszanie"): the work on the whole
/// screen, with its title, its artist and the glass heart, and the grid of
/// small screens (`GalleryGrid`), the works seen above the one shown and
/// the works coming below. The grid has the tab bar: it is the way out of
/// the whole screen. Between the two the work only shrinks into its tile or
/// grows out of it (`GalleryCamera`).
///
/// To the grid: a quick run of swipes (the work draws back while still on
/// its way, `sweep`), a swipe down from the screen's upper part
/// (`SwipeZone`; lower down it is the work before), or two fingers drawn
/// together. Back: a tap on a tile, or two fingers spread on it. A tap on
/// the work does nothing; two give a heart (19:12, 18:51). A hold shows
/// the whole work on its own colours while the finger lies, and the finger
/// drawn up from there opens the work's card (18:51).
struct GalleryView: View {
    /// Out of Galeria to Odkrywaj: the tabs' own change (`RootView`).
    let toDiscover: () -> Void

    init(toDiscover: @escaping () -> Void = {}) {
        self.toDiscover = toDiscover
    }

    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var vertical
    /// The works not seen yet when the app was last left: shown at once on
    /// the next launch while the server is asked for more (Mateusz
    /// 2026-11-23: "czarny ekran zaraz po otwarciu").
    @State private var works: [RemoteItem] = GalleryView.remembered()
    /// Whole works (`GalleryMode`), and the ground lying under them.
    @AppStorage(GalleryMode.wholeKey) private var framed = false
    @State private var grounds = FramedGround()
    @State private var columnsKeep = ColumnsKeep()
    @State private var position: String?
    @State private var loading = false
    @State private var failed = false
    @State private var path: [String] = []
    /// The grid under the pages (`grid`), and at rest with the pages gone
    /// into it (`gridOpen`): the tab bar is there then.
    @State private var grid = false
    @State private var gridOpen = false
    /// The tab bar and the status bar, the grid's own: there from the
    /// moment the work is let go into the grid, and never brought in by an
    /// animation (the bar's shade then flew down the screen to its place;
    /// the film of 2026-11-24).
    @State private var bars = false
    /// The first work in the grid, the empty cells before it, and how far
    /// the grid is scrolled when it comes (`layGrid`).
    @State private var gridFirst = 0
    @State private var gridLead = 0
    @State private var gridStart: CGFloat = 0
    /// A grid was laid before: its first work stays its first (`layGrid`).
    @State private var gridKept = false
    /// The work whose tile was tapped, and how far the grid was scrolled
    /// then: back from that work, the grid lies as it was left.
    @State private var gridLeft: (id: String, offset: CGFloat)?
    /// Fingers spread on a tile: the grid does not scroll meanwhile.
    @State private var gridLocked = false
    /// The pages drawn over the grid: on the way out of a work always, on
    /// the way into one once its page has its picture.
    @State private var windowShown = true
    /// The work the grid is going back into, and the page last ready.
    @State private var returning: String?
    @State private var readyPage: String?
    /// What moves the camera now.
    @State private var hand = Hand.idle
    /// A gesture of Galeria's own under way: the pages' scroll gives way.
    @State private var pulling = false
    @State private var heartShown = true
    /// The work a finger lies on, on its way to the hold: pressed in a
    /// little (`GalleryPage.pressedIn`).
    @State private var pressed: String?
    @State private var camera = GalleryCamera()
    @State private var coast = Coast()
    @State private var track = GridTrack()
    @State private var stock = GridStock()
    /// How fast the pages are swiped, for the grid to flow on as fast.
    @State private var flow = SwipeFlow()
    @State private var run = SwipeRun()
    /// The screen.
    @State private var area = CGRect.zero
    /// The work held: shown whole while the finger lies (and while its
    /// card, opened from there, is up).
    @State private var peek: String?
    @State private var pull = GalleryPull()
    /// The held work's card opened by the finger drawn up.
    @State private var engaged = false
    /// The card, drawn down, is being taken from over the whole work: the
    /// work goes closer a moment after that, not with it (`open`).
    @State private var landing = false
    /// The phone's taps: the hold, the card.
    @State private var ticks = 0
    /// The end page's glow over the first new work as it fades away.
    @State private var surfacing = false
    /// Double taps given, for the corner heart's flash.
    @State private var flashes = 0
    /// The works ahead being cut down to the work, one at a time.
    @State private var cutting: Task<Void, Never>?
    /// Works looked at for a cut here since the app started.
    @MainActor private static var looked: Set<String> = []
    /// How many works past the one shown are cut down ahead (`cutAhead`).
    static let cutSpan = 4
    /// Works cut down here, whose pictures Galeria has had anew already.
    @State private var cutHere: Set<String> = []
    /// Scrolled to the work it starts with (`begin`): shown from then on.
    @State private var begun = false
    /// The gesture hints, if the owner turned them on (`GalleryTips`): the
    /// one up now, its clock, whether one came on the whole screen since
    /// Galeria came, the owner's test's played, and the one a tap brought.
    @State private var hintsOn = false
    @State private var tip: GalleryTip?
    @State private var tipClock: Double = 0
    @State private var tipShown = false
    /// How far the hint is out, 0 to 1: its way in and out (`GalleryTipShown`).
    @State private var tipOut: Double = 0
    @State private var tested: Set<GalleryTip> = []
    @State private var tapHint: Task<Void, Never>?
    /// A hint's real move (`act`): its frames, its steps, the pages' own
    /// scroll view, the pages scrolled by it and the corner's heart lit by
    /// it.
    @State private var tipCoast = Coast()
    @State private var tipSteps: Task<Void, Never>?
    @State private var pageScroll = PageScroll()
    @State private var tipScrolling = false
    @State private var tipHeart = false
    /// Touches since Galeria came, and when one last took a hint away
    /// (`touched`).
    @State private var tipEpoch = 0
    @State private var tipTakenAt: Date?
    /// The owner's joke: a film that comes as the next work (`JokeTurn`).
    @State private var joke = JokeTurn()
    @State private var onScreen = false
    /// The choice between the two ways with a work is up (`GalleryChoice`,
    /// put up by `RootView`: a cover of Galeria's own, even one never up,
    /// kept its pages from being laid out at all on the simulator, black
    /// with "not there" in the log, 2026-12-12).
    private var choosing: Bool { GalleryAsk.shared.up }
    /// Of whole works, the one shown has its ground (its glow told): the
    /// card Galeria comes in on waits for that too.
    private var grounded: Bool { !framed || shown.map { grounds.lies[$0.id] != nil } ?? false }
    /// Galeria shows a work and nothing is over it: the time to ask. Not
    /// at the app's start under whatever opened it (a notification's page
    /// on another tab, an invitation's sheet, which a cover up already
    /// would keep from coming at all).
    private var asking: Bool {
        begun && onScreen && scenePhase == .active && path.isEmpty && !joke.shown
            && model.invitation == nil && model.playlistAsk == nil && model.studySheet == nil
    }
    /// How long each work is looked at (`GalleryLooks`).
    @State private var meter = LookMeter()
    /// The work on the screen while nothing moved it but a finger, and the
    /// one kept on the screen while the phone turns (`resized`): the pages'
    /// scroll is in points, and a page of one height lies elsewhere at the
    /// other.
    @State private var steady: String?
    @State private var turningTo: String?

    private struct Asked: Equatable {
        let shown: Bool
        let active: Bool
    }

    private enum Hand {
        /// `gone`: on its way to the grid with no finger's say any more
        /// (drawn all the way while the finger still lies, or asked for
        /// by the grid's button).
        case idle, sweep, swipe, edge, gone, pinch, spread, back
    }

    /// Works asked for at once, and how near the end the next are asked for.
    /// Asked for well before the end (Mateusz 2026-11-24: "niech aplikacja
    /// wcześniej prosi o kolejne"), so the end is seldom reached, and the
    /// grid has its thumbnails when it first comes (2026-11-25: "Na start
    /// mogłoby być ciut więcej gotowych miniatur").
    private static let batch = 24
    private static let ahead = 30
    /// Works had ahead, their thumbnails fetched, a moment after Galeria
    /// starts: the grid's first screens.
    private static let early = 54
    /// The page after the last work, while more are on their way.
    static let endID = "gallery.end"

    private var shown: RemoteItem? {
        if position == Self.endID { return nil }
        return works.first { $0.id == position } ?? works.first
    }

    /// A gesture made: its hint never comes again, and goes if it is up.
    private func used(_ gesture: GalleryTip) {
        gesture.use()
        if tip == gesture { hideTip() }
    }

    private func hideTip() {
        stopAct()
        // Drawn back in (`tipOut` to 0), then gone, unless another came.
        withAnimation(.easeIn(duration: 0.35)) {
            tipOut = 0
        } completion: {
            guard tipOut == 0 else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                tip = nil
                tipClock = 0
            }
        }
    }

    /// One hint, if one is due: after the work has lain still 3 s (never
    /// in the grid), the hint comes (`GalleryTipShown`), the gesture is made
    /// three times by the pages and the bubble's finger together, and the
    /// bubble goes. Moved meanwhile (the task asked anew), it goes. With
    /// the owner's test on, every hint instead (`test`).
    private func hint() async {
        let testing = GalleryTip.testing
        guard hintsOn || testing, onScreen, !choosing, begun, tip == nil, peek == nil, path.isEmpty, !joke.shown,
              hand == .idle, !works.isEmpty
        else { return }
        if testing {
            await test()
            return
        }
        guard !gridOpen, !tipShown, let gesture = GalleryTip.onPages.first(where: { !$0.used }) else { return }
        do {
            try await Task.sleep(for: .seconds(3))
            guard peek == nil, path.isEmpty, hand == .idle, !joke.shown, !gridOpen else { return }
            tipShown = true
            try await play(gesture, rounds: 3)
        } catch {}
        if tip == gesture { hideTip() }
    }

    /// The owner's test (`GalleryTip.testing`): each hint of the pages once
    /// each time Galeria comes, one after
    /// another, used or not. Moved meanwhile, it goes on where it was.
    private func test() async {
        guard !gridOpen else { return }
        let order = GalleryTip.onPages
        do {
            try await Task.sleep(for: .seconds(1.5))
            for gesture in order where !tested.contains(gesture) {
                guard peek == nil, path.isEmpty, hand == .idle, !joke.shown else { return }
                tested.insert(gesture)
                try await play(gesture, rounds: 2)
                hideTip()
                try await Task.sleep(for: .seconds(0.8))
            }
        } catch {}
        if tip != nil { hideTip() }
    }

    /// The bubble up and its gesture made `rounds` times: the clock runs
    /// through a round (`TipMotion`), at rest at both ends, and starts anew.
    private func play(_ gesture: GalleryTip, rounds: Int) async throws {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            tipClock = 0
            tipOut = 0
            tip = gesture
        }
        // Poured out (`tipOut`): slow enough to be seen flowing.
        withAnimation(.spring(duration: 0.75, bounce: 0.18)) { tipOut = 1 }
        try await Task.sleep(for: .seconds(0.7))
        for _ in 0 ..< rounds {
            guard tip == gesture else { return }
            withAnimation(.linear(duration: gesture.round)) { tipClock = gesture.round }
            act(gesture)
            try await Task.sleep(for: .seconds(gesture.round + 0.25))
            withTransaction(still) { tipClock = 0 }
        }
        try await Task.sleep(for: .seconds(0.6))
    }

    /// A round of the hint's gesture made by the pages' own ways, as a
    /// finger would make it (Mateusz 2026-12-08 12:29: "Muszą wykonywać
    /// faktyczny ruch kart, a nie udawany (np. podnosi też kartę pod
    /// spodem)"): the pages scrolled on and back, the work drawn back
    /// towards its tile, the page pressed and the whole work shown, the
    /// corner's heart lit. Nothing is given or kept: no heart, no look,
    /// no grid. The way out moves the whole screen (`TipPages`).
    private func act(_ gesture: GalleryTip) {
        stopAct()
        switch gesture {
        case .next:
            guard let scroll = pageScroll.view, hand == .idle, !grid, peek == nil else { return }
            let base = scroll.contentOffset.y
            tipScrolling = true
            tipCoast.run { now in
                guard now < 1.3 else {
                    scroll.contentOffset.y = base
                    tipScrolling = false
                    return false
                }
                scroll.contentOffset.y = base + TipMotion.lift(now)
                return true
            }
        case .grid:
            guard hand == .idle, !grid, peek == nil, lies(at: shown?.id) else { return }
            drawBack(.edge)
            guard hand == .edge else { return }
            tipCoast.run { now in
                guard hand == .edge else { return false }
                guard now < 1.45 else {
                    settle(toGrid: false, seconds: 0.05, curve: { $0 })
                    return false
                }
                camera.pose(TipMotion.drawn(now))
                return true
            }
        case .hold:
            guard canHold, let work = shown else { return }
            tipSteps = Task {
                do {
                    try await Task.sleep(for: .seconds(TipMotion.pressedAt))
                    guard canHold else { return }
                    pressed = work.id
                    try await Task.sleep(for: .seconds(TipMotion.wholeAt - TipMotion.pressedAt))
                    // Of whole works the press alone: a hold opens the card,
                    // which a hint never does.
                    if framed {
                        try await Task.sleep(for: .seconds(TipMotion.liftedAt - TipMotion.wholeAt))
                    } else {
                        pressed = nil
                        guard canHold else { return }
                        whole(work)
                        try await Task.sleep(for: .seconds(TipMotion.liftedAt - TipMotion.wholeAt))
                    }
                } catch {}
                if pressed == work.id { pressed = nil }
                letGo()
            }
        case .heart:
            guard let work = shown else { return }
            tipSteps = Task {
                do {
                    try await Task.sleep(for: .seconds(TipMotion.heartAt))
                    if model.liked(work.summary) { flashes += 1 } else { tipHeart = true }
                    try await Task.sleep(for: .seconds(0.75))
                } catch {}
                tipHeart = false
            }
        case .away:
            break
        }
    }

    /// A finger on the screen, whatever it does: a hint up goes at once and
    /// its move stops, the owner's test is over for this time, and the
    /// next hint waits for the work to lie still again (Mateusz 2026-12-08
    /// 17:21: "jakiekolwiek machnięcie czy stuknięcie musi zatrzymywać i
    /// chować podpowiedzi").
    private func touched() {
        tipEpoch += 1
        guard tip != nil || tipSteps != nil || tipCoast.running else { return }
        tipTakenAt = .now
        tested = Set(GalleryTip.onPages)
        tapHint?.cancel()
        tapHint = nil
        hideTip()
    }

    /// A hint's move cut short (it went): everything as it was.
    private func stopAct() {
        tipSteps?.cancel()
        tipSteps = nil
        guard tipCoast.running else { return }
        tipCoast.stop()
        if tipScrolling {
            tipScrolling = false
            if let scroll = pageScroll.view, area.height > 0 {
                scroll.contentOffset.y = (scroll.contentOffset.y / area.height).rounded(.down) * area.height
            }
        }
        if hand == .edge { settle(toGrid: false, seconds: 0.3, curve: { GalleryCamera.ease($0) }) }
    }

    /// The whole work for a hint, as a hold shows it, and nothing kept of
    /// it (`hold` without `used` and the look's weight).
    private func whole(_ work: RemoteItem) {
        pulling = true
        engaged = false
        pull.up = 0
        pull.signless = false
        pull.most = GalleryPage.turned(area.size) ? max(Self.insets.top, 20) + 8 : .infinity
        withAnimation(GalleryPage.toWhole) { peek = work.id }
    }

    /// One tap on a work does nothing else: it brings the hold's hint, while
    /// the hints are on (Mateusz 2026-12-08 08:10: "pojedyncze dotknięcie -
    /// teraz nie robi nic. Jeżeli ktoś tak zrobi, to pokazuj podpowiedź
    /// przytrzymania").
    private func tapped() {
        // The tap that took a hint away brings none.
        if let taken = tipTakenAt, Date.now.timeIntervalSince(taken) < 0.8 { return }
        guard hintsOn || GalleryTip.testing, tip == nil, !grid, hand == .idle, peek == nil, path.isEmpty,
              !joke.shown
        else { return }
        tapHint?.cancel()
        tapHint = Task {
            do { try await play(.hold, rounds: 2) } catch {}
            if tip == .hold { hideTip() }
        }
    }

    private var shownIndex: Int? {
        guard position != Self.endID, !works.isEmpty else { return nil }
        return works.firstIndex { $0.id == position } ?? 0
    }

    /// The glow the end page and a work coming out of it are made of: the
    /// last works' colours.
    private var endColours: [Color] {
        works.suffix(4).compactMap { $0.item.colors.first?.hex }.compactMap { Color(hexString: $0) }
    }

    private var metrics: GridMetrics { GridMetrics(area: area.size, scale: displayScale) }

    /// Whole works lie in columns in the grid, each in its own shape.
    private var columns: ColumnsLayout? {
        guard framed else { return nil }
        return columnsKeep.layout(
            works.dropFirst(gridFirst), lead: gridLead, waiting: GalleryGrid.waiting, metrics: metrics,
            insets: Self.insets, stock: stock
        )
    }

    private var places: GridPlaces { GridPlaces(metrics: metrics, columns: columns) }

    /// The grid's places were it laid with the work at `first` its first.
    private func laid(first: Int, lead: Int) -> GridPlaces {
        guard framed else { return GridPlaces(metrics: metrics, columns: nil) }
        return GridPlaces(metrics: metrics, columns: columnsKeep.layout(
            works.dropFirst(max(first, 0)), lead: lead, waiting: GalleryGrid.waiting, metrics: metrics,
            insets: Self.insets, stock: stock
        ))
    }

    /// Where a whole work's tile has its picture in the cell: fitted, by the
    /// thumbnail's own shape where the grid has it (the tile's is kept from
    /// before it came, `ColumnsKeep`).
    private func picture(in cell: CGRect, of id: String?) -> CGRect {
        guard framed, let id, let size = stock.images[id]?.size, size.width > 0, size.height > 0, cell.width > 0
        else { return cell }
        let scale = min(cell.width / size.width, cell.height / size.height)
        let fits = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: cell.midX - fits.width / 2, y: cell.midY - fits.height / 2, width: fits.width, height: fits.height)
    }

    private func picture(in cell: CGRect, n: Int) -> CGRect {
        let at = gridFirst + n - gridLead
        return picture(in: cell, of: works.indices.contains(at) ? works[at].id : nil)
    }

    /// The camera's tile for a cell lying at `cell` on the screen. Of a
    /// whole work it is where the whole page lies when its work lies in
    /// the cell: the page and its work shrink together into it, and the
    /// grid grown about it has the cell where the page has the work.
    private func seat(_ cell: CGRect) -> CGRect {
        guard framed, area.width > 0, cell.width > 0 else { return cell }
        let place = FramedPlace(picture: cell.size, box: area.size, insets: Self.insets)
        let work = CGRect(
            x: area.midX + place.offset.width - place.size.width / 2,
            y: area.midY + place.offset.height - place.size.height / 2,
            width: place.size.width, height: place.size.height
        )
        guard work.width > 0 else { return cell }
        let scale = cell.width / work.width
        return CGRect(
            x: cell.minX - (work.minX - area.minX) * scale, y: cell.minY - (work.minY - area.minY) * scale,
            width: area.width * scale, height: area.height * scale
        )
    }

    /// The window's size now: while the phone turns, the window's is the
    /// new one before Galeria's own is.
    private static var screenSize: CGSize? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first?.keyWindow ?? scenes.first?.windows.first)?.bounds.size
    }

    /// Galeria laid out anew: the phone turned, the same work stays on the
    /// screen, cut to the other shape (Mateusz 2026-12-02: "Obrócenie
    /// dynamicznie zamieniałoby na widok pionowy").
    private func resized(to now: CGRect) {
        let was = area
        area = now
        guard begun, was.width > 0, now.width > 0,
              GalleryPage.turned(was.size) != GalleryPage.turned(now.size)
        else { return }
        let keep = steady ?? position
        guard let keep, let at = works.firstIndex(where: { $0.id == keep }) else { return }
        turningTo = keep
        grounds.at = CGFloat(at)
        recamera()
        GalleryLog.note(
            "turned \(GalleryPage.turned(now.size) ? "on its side" : "upright") at \(at), \(keep), "
                + "\(Int(now.width))×\(Int(now.height)), window \(Self.screenSize.map { "\(Int($0.width))×\(Int($0.height))" } ?? "-")"
        )
        Task { await settle(at: at) }
    }

    /// The grid up while the phone turns: the work's page, shrunk into its
    /// tile over the grid, goes to where its tile lies now, on the screen
    /// as it is now (the probe's run of 2026-12-02: left where the tile lay
    /// on the screen turned, it came back upright as a wide box over the
    /// wall).
    private func recamera() {
        guard grid, camera.on, let n = camera.cell, area.width > 0 else { return }
        let cell = picture(in: places.cell(n), n: n)
        camera.screen = area
        camera.tile = seat(CGRect(
            x: area.minX + cell.minX, y: area.minY + cell.minY - track.offset, width: cell.width, height: cell.height
        ))
        camera.pose(1)
    }

    /// The pages brought back to the work kept while the phone turned.
    private func settle(at index: Int) async {
        guard works.indices.contains(index) else {
            turningTo = nil
            return
        }
        let id = works[index].id
        for _ in 0 ..< 40 where !(flow.tall >= CGFloat(index + 1) * area.height - 1) {
            try? await Task.sleep(for: .milliseconds(25))
        }
        var asked = 0
        for _ in 0 ..< 20 where !lies(at: id) || position != id {
            // The same id set twice is no change, and no scroll: by way of
            // a work beside it.
            let beside = index > 0 ? index - 1 : min(index + 1, works.count - 1)
            if position == id, beside != index { withTransaction(Self.quiet) { position = works[beside].id } }
            try? await Task.sleep(for: .milliseconds(16))
            withTransaction(Self.quiet) { position = id }
            asked += 1
            try? await Task.sleep(for: .milliseconds(30))
        }
        run.reset(at: index)
        recamera()
        grounds.at = CGFloat(index)
        turningTo = nil
        steady = id
        GalleryLog.note("turned: at \(index) again, asked \(asked) times" + (lies(at: id) ? "" : ", not there"))
    }

    /// The screen's own edges (the status bar, the home indicator),
    /// whatever bars are shown: the pages are laid out by these, so nothing
    /// on them moves when the tab bar comes or goes.
    private static var insets: EdgeInsets {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.first?.keyWindow ?? scenes.first?.windows.first
        guard let insets = window?.safeAreaInsets else { return EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0) }
        // The sides too: turned, the Dynamic Island is at one of them.
        return EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                // The grid over the black, not beside it in the stack: laid
                // out as wide as the screen it was made for, it held the
                // stack that wide, and turned upright from the grid Galeria
                // stayed 874 by 874 (the probe's runs of 2026-12-02).
                Color.black
                    // Whole works: their ground lies still under them and
                    // flows from one work's into the next one's as they
                    // are scrolled; under the grid, going as the work
                    // draws back into it.
                    .overlay {
                        FramedGroundShown(
                            ground: grounds, works: works, camera: camera, framed: framed, grid: grid,
                            joke: joke, box: area.size, insets: Self.insets
                        )
                        // The way out's hint moves the whole screen: the
                        // works' ground with them.
                        .modifier(TipPages(tip: tip, clock: tipClock, corner: 0))
                    }
                    .overlay(alignment: .topLeading) {
                        if grid { wall }
                    }
                // A hint's move, a little (`TipPages`): always there, at
                // rest when no hint is up, so the pages are never made anew.
                pages
                    .modifier(TipPages(tip: tip, clock: tipClock, corner: ScreenCorner.radius(of: area.size)))
            }
            // All of it on the whole screen, set before the safe area is
            // let go of: set after it, a shape is only as large as the safe
            // area (Mateusz 2026-11-24 17:23: "Czarne paski od góry i dołu").
            .onGeometryChange(for: CGRect.self) {
                CGRect(origin: $0.frame(in: .global).origin, size: $0.size)
            } action: { resized(to: $0) }
            // Any finger takes a hint away (`touched`), never holding a
            // gesture back.
            .gesture(TouchWatch { touched() })
            .ignoresSafeArea()
            .overlay(alignment: .topTrailing) {
                // Its own for each work: swiped to a work given a heart
                // before, the red is there already, not pouring in.
                if let shown, heartShown || heartRides, !joke.shown {
                    heartButton(shown).id(shown.id).transition(.opacity)
                        // Of whole works it goes and comes with the
                        // caption, by the camera's way.
                        .modifier(CameraFade(camera: framed ? camera : nil, rest: 1))
                }
            }
            .overlay {
                if works.isEmpty { emptyState }
            }
            .overlay(alignment: .bottom) {
                if let tip { GalleryTipShown(tip: tip, clock: tipClock, out: tipOut) }
            }
            .overlay {
                // The first of the new works coming out of the glow.
                if surfacing {
                    GalleryWaiting(colours: endColours)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: shown?.id)
            .sensoryFeedback(.impact(weight: .medium), trigger: ticks)
            .toolbarVisibility(.hidden, for: .navigationBar)
            // Over the card upright; on its side the card has it folded at
            // its lower left (`TabFold`, Mateusz 2026-12-04 15:08, in place
            // of 2026-12-03 08:34: "zostają guziki").
            .toolbarVisibility(
                (path.isEmpty ? bars : vertical != .compact) && !joke.shown ? .visible : .hidden,
                for: .tabBar
            )
            .statusBarHidden(!bars)
            .navigationDestination(for: String.self) { id in
                ItemDetailView(itemID: id)
            }
        }
        // Its stock waits while another tab is up: the covers there go
        // first (Mateusz 2026-11-27: "Miniaturki okładek playlist i w
        // odkrywaj wczytują się wolniej").
        .onAppear { ImageLoader.holdAhead(false); onScreen = true; cutAhead() }
        // It turns with the phone, and so do the cards opened from it,
        // laid in two columns on their side (`Turning`).
        .onChange(of: onScreen, initial: true) { _, up in Turning.galleryUp = up }
        .onDisappear { ImageLoader.holdAhead(true); onScreen = false }
        .task {
            // Those kept from the last launch: their thumbnails too.
            prefetch(works)
            // With works kept from before, at once: no black screen while
            // the server is asked for more.
            if works.count > Self.above { await begin() }
            if works.count < Self.batch { await more() }
            await begin()
            await staged()
        }
        .task {
            // After the first work's own pictures: the grid's first screens.
            try? await Task.sleep(for: .seconds(1.5))
            for _ in 0 ..< 3 where !Task.isCancelled && works.count - (shownIndex ?? 0) < Self.early {
                if loading { try? await Task.sleep(for: .milliseconds(300)) }
                await more()
            }
        }
        .onChange(of: model.pictureChanges) { before, now in
            // A work's picture made anew elsewhere (cut down on its card):
            // Galeria's own is had anew too.
            for (id, count) in now where before[id] != count { repictured(id) }
        }
        .backToRoot { path.removeAll() }
        .onChange(of: path) { _, now in
            // Back from the card: the work held there is cut to the screen
            // again, as when a finger lets it go.
            guard now.isEmpty, peek != nil, !landing else { return }
            engaged = false
            pulling = false
            withAnimation(GalleryPage.fromWhole) {
                peek = nil
                pull.up = 0
            }
        }
        .task(id: position == Self.endID) {
            // On the end page: asked again till the works come.
            while position == Self.endID, !Task.isCancelled {
                await more()
                guard position == Self.endID else { return }
                try? await Task.sleep(for: .seconds(4))
            }
        }
        // What the owner set, for everyone: asked whenever Galeria comes.
        .task(id: Asked(shown: onScreen, active: scenePhase == .active)) {
            guard onScreen, scenePhase == .active, !joke.shown else { return }
            if let set = try? await model.backend.galleryJoke() { joke.joke = set }
            if !joke.joke.on { joke.drop() }
        }
        .task(id: joke.playing) { await joke.play() }
        // The owner's switch for the hints, asked whenever Galeria comes.
        .task(id: onScreen) {
            guard onScreen else { return }
            GalleryTip.anewIfAsked()
            tipShown = false
            tested = []
            if let set = try? await model.backend.galleryHints() { hintsOn = set.on }
            // The owner's pace for the grid; an older server's none leaves
            // the one kept (`GalleryPace`).
            if let set = try? await model.backend.galleryPace() { GalleryPace.keep(set) }
        }
        // A hint, once the work (or the grid) has lain still a moment.
        .task(id: "\(hintsOn) \(onScreen) \(choosing) \(begun) \(gridOpen) \(position ?? "") \(tipEpoch)") { await hint() }
        .onChange(of: gridOpen) { _, open in if open { used(.grid) } }
        // The work Galeria begins with is looked at too.
        .onChange(of: begun) { _, _ in lookedAtShown() }
        .onChange(of: choosing) { _, now in if !now { lookedAtShown() } }
        .onChange(of: asking, initial: true) { _, now in
            if now, GalleryMode.asks(demo: model.backend.isDemo) { GalleryAsk.shared.up = true }
        }
        // Its work on the screen: the card it comes in on may rise.
        .onChange(of: begun && windowShown && readyPage == shown?.id && grounded, initial: true) { _, now in
            GalleryEntry.ready = now
            GalleryLog.note(
                "entry ready \(now): begun \(begun), window \(windowShown), shown \(shown?.id ?? "-"), ready page \(readyPage ?? "-")"
            )
        }
        // Left in the grid, it is come back to there, the tab bar with it:
        // a tab like the others then, with no card (`GalleryEntry`).
        .onChange(of: bars, initial: true) { _, now in GalleryEntry.inGrid = now }
        .onChange(of: joke.shown) { _, now in if !now { lookedAtShown() } }
        // The work looked at now, for how long each is (Mateusz 2026-12-01):
        // none while the grid, a card, the joke, another tab or the
        // background is up.
        .onChange(of: watched, initial: true) { _, id in meter.watch(id, index: shownIndex) }
        .onChange(of: scenePhase) { _, now in if now == .background { sendLooks(all: true) } }
        .onDisappear { sendLooks(all: true) }
        .onChange(of: position) { _, id in
            // Turning, the pages pass other works on their way back.
            guard turningTo == nil, Self.screenSize == nil || Self.screenSize == area.size else { return }
            steady = id
        }
        .onChange(of: position) { _, id in
            guard turningTo == nil else { return }
            guard let id, let index = works.firstIndex(where: { $0.id == id }) else { return }
            if begun { remember() }
            // Swiped to another work: the first hint is had.
            if begun, !grid, hand == .idle { used(.next) }
            if begun, !grid {
                if id == joke.page, hand == .idle, path.isEmpty, peek == nil {
                    pressed = nil
                    joke.begin()
                } else {
                    joke.look([id])
                    placeJoke(after: index, keep: true)
                }
            }
            if index >= works.count - Self.ahead { Task { await more() } }
            cutAhead()
        }
        // Hearts given here change what comes next: a fresh batch is asked
        // for when the library changes, after the works not seen yet.
    }

    private var pages: some View {
        let insets = Self.insets
        return ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(works.enumerated()), id: \.element.id) { index, work in
                    // The first on top: a page below lies under the one
                    // shown, a card on a stack (`StackedPage`).
                    page(work, at: index, insets: insets)
                        .zIndex(StackedPage.left(2) ? 0 : Double(-index))
                }
                // At the end of what came, only the glow, flowing, till the
                // next works are here (Mateusz 2026-11-24: "łuny … tańczą
                // organicznie"; "Bez kwadracików i tekstu - sama łuna").
                if !works.isEmpty {
                    GalleryWaiting(colours: endColours)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(Self.endID)
                }
            }
            .scrollTargetLayout()
            // The pages' own UIKit scroll view, for a hint to scroll them
            // as a finger does (`act`).
            .background(ScrollHook { pageScroll.view = $0 })
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $position)
        .scrollDisabled(pulling || grid || joke.playing)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in scrolled(y) }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, tall in flow.tall = tall }
        .onScrollGeometryChange(for: [CGFloat].self) {
            [$0.contentInsets.top, $0.contentInsets.bottom, $0.containerSize.height]
        } action: { _, now in
            GalleryLog.trace("pages' insets \(Int(now[0])) and \(Int(now[1])), \(Int(now[2])) tall")
        }
        .onScrollPhaseChange { _, phase in
            GalleryLog.trace("pages' scroll \(phase)")
            // At rest, the work after the one shown, whatever the swipe said.
            if phase == .idle, let at = shownIndex, underAt != at + 1 { underAt = at + 1 }
            // The joke's film, played, goes once its page is left.
            if phase == .idle, joke.over, position != joke.page { joke.gone() }
        }
        .onChange(of: shownIndex, initial: true) { _, at in
            if let at, hand == .idle, underAt != at + 1, abs(underAt - at - 1) > 1 { underAt = at + 1 }
        }
        .task(id: grid) {
            guard !grid else {
                // Once the card's foot has gone (`bare`): before, the next
                // work's edge under it went in one frame.
                try? await Task.sleep(for: .seconds(Self.undress + 0.05))
                guard !Task.isCancelled, grid else { return }
                withTransaction(Self.quiet) { stacking = false }
                return
            }
            guard !stacking else { return }
            try? await Task.sleep(for: Self.stackAfter)
            guard !Task.isCancelled, !grid else { return }
            withTransaction(Self.quiet) { stacking = true }
            GalleryLog.trace("pages stacked")
        }
        .onChange(of: bars) { _, now in GalleryLog.trace("bars \(now ? "come" : "go")") }
        .scrollIndicators(.hidden)
        .background {
            if carded, !StackedPage.left(8), works.indices.contains(underAt) {
                // Always there: pressed, the page's own black lies over it.
                StackUnder(work: works[underAt], instead: works[underAt].id == joke.page ? joke.poster : nil)
            }
        }
        .modifier(WindowZoom(camera: camera))
        .opacity(windowShown && begun ? 1 : 0)
        // Not by `grid`: it comes while a finger of the pages' own is still
        // down (the swipe down, the pinch), and that gesture is to go on.
        .allowsHitTesting(!gridOpen && returning == nil)
    }

    /// The pages are cards on a stack: not under the grid, but already on
    /// the way back from it, the tile growing into a card (Mateusz
    /// 2026-11-27 18:47: "Gdy wracam z siatki do pełnego ekranu nie podoba
    /// mi się że dolną krawędź dopiero pojawia się po chwili").
    private var carded: Bool { (!bare || returning != nil) && !framed }

    /// The pages without their caption and card's foot: the grid is up.
    /// Not quietly with `grid`, which goes in one frame (Mateusz
    /// 2026-11-30 19:11, a film of the way into the grid: "jest skok
    /// (zmiana wysokości (redukcja podcięcia pod dziełem) i usunięcie
    /// przyciemnienia, tytułu i autora) to trzeba zrobić płynnie"): they
    /// go as the work draws back (`layGrid`).
    @State private var bare = false

    /// The pages laid as a stack: not under the grid, and back from it
    /// only once the pages lie still and have their pictures. Laid at once,
    /// the work under came as a black box, then a page uncut, then square
    /// corners, for some 0.4 s (the probe's run 11); till then the next
    /// work's edge is its thumbnail (`StackUnder`), the same to the eye.
    @State private var underAt = 1
    @State private var stacking = true
    nonisolated static let stackAfter: Duration = .milliseconds(500)
    /// How long the caption and the card's foot take to go on the way into
    /// the grid.
    nonisolated static let undress: Double = 0.3

    private func page(_ work: RemoteItem, at index: Int, insets: EdgeInsets) -> some View {
        GalleryPage(
            work: work, current: work.id == shown?.id, whole: peek == work.id, pressed: pressed == work.id, still: grid,
            bare: bare, card: carded, framed: framed, grounds: grounds, camera: camera,
            insets: insets, pull: pull, stock: stock,
            above: index > 0 ? works[index - 1] : nil,
            below: index + 1 < works.count ? works[index + 1] : nil,
            ready: { pageReady(work.id) }
        )
        // Among whole works the film is the work on this page: the page's
        // own work and caption are not under it.
        .opacity(framed && joke.page == work.id ? 0 : 1)
        // The joke's film, a card as this page is, till it has gone up off it.
        .overlay {
            if joke.page == work.id {
                JokeFilm(turn: joke, foot: carded ? StackedPage.peek : 0, insets: insets, framed: framed)
                    .ignoresSafeArea()
                    .transition(.identity)
            }
        }
        // A card on a stack, the next work's edge under it (`StackedPage`).
        .modifier(StackedPage(
            on: carded,
            // Not on the way back from the grid: the camera's pages lie
            // anywhere then, and laid under, a page above came over the
            // tile as a dark box (run 7). Nor whole works: a page round
            // one is its ground and hides nothing laid under it (the next
            // work lay there, dark, behind the one shown; the probe's
            // films of 2026-12-11), so the next comes up from below.
            stacked: stacking && !framed
        ))
        .containerRelativeFrame([.horizontal, .vertical])
        .contentShape(Rectangle())
        // Two taps give a heart; one does nothing but bring the hold's hint
        // (Mateusz 2026-11-24 19:12: "pojedyncze kliknięcie na pełnym
        // ekranie nie robi nic"; `tapped`).
        .onTapGesture(count: 2) { if !joke.shown { heart(work) } }
        .onTapGesture { tapped() }
        // UIKit's gestures, beside the scroll, never holding it back
        // (14:06: "nie łapie machnięcia palca").
        .gesture(DownSwipe(
            on: !gridOpen && !joke.shown,
            began: { drawBack(.swipe) },
            changed: { dragged($0) },
            ended: { move, speed in dropped(move, speed) }
        ))
        .gesture(GalleryPinch(
            on: !gridOpen && !joke.shown,
            began: { _ in drawBack(.pinch) },
            changed: { pinched($0) },
            ended: { scale, speed in unpinched(scale, speed) }
        ))
        .gesture(HoldPull(
            on: !grid && !joke.shown, offEdge: SideSwipe.Coordinator.edge, ready: { canHold },
            pressing: { pressed = $0 ? work.id : nil },
            began: { hold() }, moved: { held($0) }, ended: { letGo() }
        ))
        // A swipe to the left: out of Galeria, to Odkrywaj (Mateusz
        // 2026-11-26 00:16: "Czy na pełnym ekranie w galerii możemy dodać
        // gest przeciągnięcia od prawej do lewej który zamykałby galerie
        // i przechodził do „Odkrywaj”?"). Not with a work held.
        // Only from the screen's right edge (Mateusz 2026-11-27 23:02: "tak
        // żeby działał tylko od krawędzi a nie jak teraz np. od środka").
        .gesture(SideSwipe(fromEdge: true, leftward: true, on: !gridOpen && peek == nil && pressed == nil && !joke.shown) {
            leaveForDiscover()
        })
        // From the left edge rightward, the grid: there is no button for it
        // in the corner any more (23:02: "usuwamy guzik siatki z rogu …
        // dodajemy gest od lewej krawędzi ekranu w prawo który pokaże
        // siatkę").
        .gesture(SideSwipe(
            // Not off while the page is pressed: a slow start from the
            // edge is a press first, and turned off in the middle of the
            // touch the swipe never began (run 33).
            fromEdge: true, holds: true, on: !gridOpen && peek == nil && !joke.shown,
            led: SideSwipe.Led(
                began: { edgeBegan() }, changed: { edgeDragged($0) }, ended: { move, speed in edgeDropped(move, speed) }
            )
        ) {})
        .accessibilityAction(named: "Pokaż siatkę") { if !joke.shown { showGrid() } }
        .id(work.id)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            if failed {
                Text(bound: "Nie udało się wczytać dzieł.")
                    .foregroundStyle(.white.opacity(0.8))
                Button("Spróbuj ponownie", systemImage: "arrow.clockwise") {
                    Task { await more() }
                }
                .buttonStyle(.glass)
            } else {
                ProgressView().tint(.white)
            }
        }
    }

    /// The heart as on the tiles' corners (Mateusz 2026-11-23 16:32:
    /// "Szklane serduszko - jak w narożnikach miniatur"), lighting up on a
    /// double tap (16:41: "rozbłysk, wypełnienie czerwienią").
    /// Of whole works the heart is there all the way between the page and
    /// the grid, seen by how far the camera is (`CameraFade`), as the
    /// caption is: gone by a clock at the way's start, it left the caption
    /// alone under the work for a moment (the critic's note to the probe's
    /// film of 2026-12-12).
    private var heartRides: Bool {
        framed && camera.on && (!gridOpen || returning != nil || hand == .spread)
    }

    private func heartButton(_ work: RemoteItem) -> some View {
        // A hint's heart lights it for a moment and gives nothing (`act`).
        let liked = model.liked(work.summary)
        let on = liked || tipHeart
        return Button {
            Task { await model.like(work.summary, !liked) }
        } label: {
            GalleryHeart(on: on, flashes: flashes)
                // Seen on the light paper too.
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                .padding(10)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: liked)
        .accessibilityLabel(liked ? "Usuń z ulubionych" : "Dodaj do ulubionych")
        .padding(.trailing, Theme.gutter - 10)
        .padding(.top, 2)
    }

    private func heart(_ work: RemoteItem) {
        guard !grid else { return }
        used(.heart)
        // Two taps on a work with a heart take it away (23:02: "podwójne
        // stuknięcie gdy dzieło ma serduszko … usuwa z ulubionych").
        let summary = work.summary
        let liked = model.liked(summary)
        Task { await model.like(summary, !liked) }
        flashes += 1
    }

    /// A change with no animation at all.
    private static var quiet: Transaction {
        var quiet = Transaction(animation: nil)
        quiet.disablesAnimations = true
        return quiet
    }

    // MARK: The grid

    /// How much closer a work starts on its page than the whole of it, and
    /// its tile in the grid with it.
    static let closer: CGFloat = 1.06

    /// The thumbnails' size in the grid, also fetched ahead.
    static let gridPixel: CGFloat = 420
    /// Works the grid has ready ahead of the one shown when it comes
    /// (14:06: "Powinien być też większy - teraz ściana szybko się kończy").
    static let gridReady = 160
    /// Works asked for at once while the grid is up.
    static let gridBatch = 40
    /// Works seen before, above the one shown, at most.
    nonisolated static let seen = 61

    /// How many of the works before the one at `index` the grid shows
    /// above it: so many that its first row is full and the work lies in
    /// the middle column, with no empty squares before the first (Mateusz
    /// 2026-11-25: "Gdy oddalę do siatki, a jestem na początku
    /// przeglądania, to widać puste kwadraty"). One or two of the oldest
    /// are left out for it: Galeria starts with two works above the first
    /// shown (`begin`), so those are never ones just looked at. The very
    /// first work of all has none above and lies in the left column.
    nonisolated static func history(before index: Int) -> Int {
        guard index > 0 else { return 0 }
        let most = min(index, seen)
        return most - (most - 1) % GridMetrics.columns
    }

    /// The same for a grid laid before with the work at `first` its first:
    /// that one stays the first while the work at `index` is in it, so no
    /// work changes its square between two looks at the grid.
    nonisolated static func kept(first: Int?, for index: Int) -> Int {
        guard let first, first >= 0, index >= first else { return history(before: index) }
        return index - first
    }

    private var wall: some View {
        GalleryGrid(
            lead: gridLead, works: Array(works.dropFirst(gridFirst)), metrics: metrics, columns: columns,
            start: gridStart,
            stock: stock, track: track, camera: camera, locked: gridLocked,
            pick: { closeGrid(on: $0) },
            more: { Task { await more(count: Self.gridBatch) } }
        )
        // Not made again when only the bars come or go: every tile on the
        // screen was, in the first frame of the way (run 28).
        .equatable()
        .gesture(GalleryPinch(
            began: { spread(at: $0) },
            changed: { spreading($0) },
            ended: { scale, speed in spreadEnded(scale, speed) }
        ))
        .modifier(WallZoom(camera: camera))
        .allowsHitTesting(gridOpen || hand == .spread)
        .transition(.identity)
    }

    /// The grid laid out under the pages, unseen yet: the work at `index`
    /// with its row's top `top` points below the screen's (above it, when
    /// less than 0), the works seen before it above. The first time the
    /// work lies in the middle column; after that every work stays in the
    /// square it had, whichever work the grid is come back to (Mateusz
    /// 2026-11-28 13:04: "dzieło na siatce się podmienia"; laid anew round
    /// each work shown, all of them had moved a square or two since he
    /// left it). The camera stands on the page still. Gives how far the
    /// grid is scrolled when it lies so.
    @discardableResult
    private func layGrid(at index: Int, top: CGFloat) -> CGFloat {
        // As it was laid before, while the work is one of its own; else
        // the work in the middle column, a full row before it (`history`).
        let seen = Self.kept(first: gridKept ? gridFirst : nil, for: index)
        let lead = 0
        let cell = picture(in: laid(first: index - seen, lead: lead).cell(lead + seen), of: works[index].id)
        // The grid cannot lie lower than its own first row at the top.
        let top = min(top, cell.minY)
        coast.stop()
        track.ready = false
        track.touched = { [coast] in coast.stop() }
        camera.screen = area
        camera.tile = seat(CGRect(x: area.minX + cell.minX, y: area.minY + top, width: cell.width, height: cell.height))
        camera.cell = lead + seen
        camera.entering = true
        camera.pose(0)
        camera.on = true
        withTransaction(Self.quiet) {
            gridFirst = index - seen
            gridKept = true
            gridLead = lead
            gridStart = cell.minY - top
            windowShown = true
            returning = nil
            grid = true
        }
        withAnimation(.easeOut(duration: 0.15)) { heartShown = false }
        withAnimation(.easeOut(duration: Self.undress)) { bare = true }
        stockFor(index)
        GalleryLog.note("grid laid at \(index): top \(Int(top)), start \(Int(cell.minY - top)), lead \(lead)")
        return cell.minY - top
    }

    /// The work's tile where the grid has it now.
    private func tile(of index: Int) -> CGRect {
        let cell = picture(in: places.cell(gridLead + index - gridFirst), of: works[index].id)
        return seat(CGRect(
            x: area.minX + cell.minX, y: area.minY + cell.minY - track.offset, width: cell.width, height: cell.height
        ))
    }

    // MARK: A quick run of swipes

    /// How the grid flows on after the swipes: as a flicked list slows
    /// (`UIScrollView`'s usual), so far as the speed carries it, at least a
    /// little (Mateusz 2026-11-24 14:06: "Prędkość powinna być zgodna z
    /// ostatnim machnięciem. Nawet kosztem kilku dzieł").
    static let slowing: CGFloat = 0.5
    static let least: CGFloat = 700
    /// Seconds the work takes to shrink into its tile, on its way.
    static let sweepZoom: CGFloat = 0.6

    /// Swiped past too fast to look: the work coming in draws back while it
    /// is still on its way up, and the wall of works flows on upwards as
    /// fast as the swipes went, slowing (Mateusz 2026-11-24 19:12: "wolałem
    /// rozwiązanie z oddaleniem"; the film of 19:20, "oddala się już w
    /// biegu i ściana płynie dalej w górę"). The work's top edge keeps the
    /// one motion throughout: the page's own at first, the grid's scroll
    /// once the work is a tile. It is past the screen's top by then, the
    /// works coming under it.
    private func sweep(to index: Int) {
        guard hand == .idle, !grid, works.indices.contains(index), area.height > 0 else { return }
        let height = area.height, slowing = Self.slowing, zoom = Self.sweepZoom
        // Points gone after `t` seconds, for each point a second at first.
        let gone = { (t: CGFloat) in slowing * (1 - exp(-t / slowing)) }
        let metrics = metrics
        // No faster than the grid is laid out for above the screen.
        let most = (metrics.above - metrics.pitch * 0.5) / gone(zoom)
        let fast = min(max(flow.speed, Self.least), max(most, Self.least))
        let left = max(CGFloat(index) * height - flow.y, 0)
        hand = .sweep
        let laid = layGrid(at: index, top: left - fast * gone(zoom))
        let screen = area, id = works[index].id
        GalleryLog.note("sweep to \(index): speed \(Int(flow.speed)) taken as \(Int(fast)), \(Int(left)) left")
        var began: CFTimeInterval?
        var from: CGFloat = 0
        var swift = fast
        var tile = camera.tile
        var start = laid
        var settled = false
        coast.run { seconds in
            // Till the grid lies where it is to: a frame or two, no more
            // (the work is on its way; it draws back over the black then,
            // towards where the grid is to lie).
            guard let began0 = began ?? (track.ready || seconds > 0.05 ? seconds : nil) else { return true }
            if began == nil {
                began = began0
                // With the work's first step back, not over it while it waits.
                withTransaction(Self.quiet) { bars = true }
                if track.ready {
                    // Where the grid really is.
                    start = track.offset
                    tile = self.tile(of: index)
                    camera.tile = tile
                }
                // The page by now.
                from = max(CGFloat(index) * height - flow.y, 0)
                swift = (from - (tile.minY - screen.minY)) / gone(zoom)
                GalleryLog.note(
                    "sweep began after \(Int(seconds * 1000)) ms, grid \(track.ready ? "ready" : "to come"): "
                        + "\(Int(from)) left, tile at \(Int(tile.minY))"
                )
            }
            let t = CGFloat(seconds - began0)
            if t < zoom {
                let inner = max(CGFloat(index) * height - flow.y, 0)
                let width = screen.width * pow(tile.width / screen.width, GalleryCamera.ease(t / zoom))
                let scale = width / screen.width
                // Towards its tile's own column: the grid keeps its squares
                // (`kept`), and the work is not always in the middle one.
                // Held to the middle, the wall lay a column aside, black
                // where it ended, till the work was its tile (Mateusz
                // 2026-11-28 14:41: "Czarny pas przy wejściu w siatkę po
                // szybkim przerzucaniu dzieł").
                let share = screen.width > tile.width ? (screen.width - width) / (screen.width - tile.width) : 1
                let middle = screen.midX + (tile.midX - screen.midX) * share
                let hero = CGRect(
                    x: middle - width / 2, y: screen.minY + from - swift * gone(t),
                    width: width, height: screen.height * scale
                )
                camera.hero = hero
                camera.window = hero.offsetBy(dx: 0, dy: -inner * scale)
                GalleryLog.trace("sweep \(Int(t * 1000)) ms: top \(Int(hero.minY)), wide \(Int(width)), page \(Int(inner)) left")
                return true
            }
            if !settled {
                settled = true
                GalleryLog.note("sweep settled: \(Int(max(CGFloat(index) * height - flow.y, 0))) of the page left")
                gridSettled(on: id)
                Task { await stockUp(from: index) }
            }
            // No further than the last work's row at the screen's foot:
            // past it there are only the places of works to come, a
            // screen of plain colours when no more do.
            let tall = places.height(of: gridLead + works.count - gridFirst)
            let last = max(tall + GalleryGrid.foot - screen.height, 0)
            let to = min(max(start + swift * (gone(t) - gone(zoom)), 0), min(track.most, max(last, start)))
            // Where the tile is now, and where the scroll was a frame ago.
            GalleryLog.trace(
                "sweep \(Int(t * 1000)) ms: top \(Int(tile.minY - (to - start))), grid at \(Int(track.offset)) to \(Int(to))"
            )
            track.scroll?(to)
            return t < slowing * 6
        }
    }

    /// The pages' scroll moved: its speed is kept, and a quick run of
    /// swipes down the works brings the grid.
    private func scrolled(_ y: CGFloat) {
        flow.note(y)
        // Not while the phone turns: the pages are as tall as the new
        // screen and scrolled as far as on the old one for a moment, and
        // the ground was another work's.
        if let turningTo, let at = works.firstIndex(where: { $0.id == turningTo }) {
            grounds.at = CGFloat(at)
        } else if area.height > 0 {
            grounds.at = y / area.height
        }
        // The work whose edge lies under the card: the one after the page
        // that is coming, as soon as a swipe begins. Changed when the swipe
        // had settled, the card that came lay on its own thumbnail and the
        // next work's edge came at once, a moment late (Mateusz 2026-11-28
        // 08:06: "U dołu nadal coś miga i skacze").
        if area.height > 0, !grid {
            let under = Int((y / area.height - 0.002).rounded(.up)) + 1
            if under != underAt { underAt = under }
        }
        // Every frame, in tenths of a point: a swipe's evenness is read off
        // these (Mateusz 2026-11-27 18:47: "nie jest płynna. Odrobinę
        // skacze?").
        GalleryLog.trace("pages at \(String(format: "%.1f", y))")
        // The phone turning moves the pages, no finger: no swipe.
        guard turningTo == nil else { return }
        if returning != nil { showWindow() }
        guard !grid, hand == .idle, peek == nil, path.isEmpty, !joke.shown, !tipScrolling else { return }
        guard let index = run.scrolled(to: y, height: area.height), works.indices.contains(index) else { return }
        sweep(to: index)
    }

    // MARK: Drawn back by hand

    /// How far a finger goes down for the whole way to the tile, and how
    /// much of the finger's way the work follows. The finger takes the
    /// work all the way, evenly: at the way's end the grid is there under
    /// it, and let go before, the work goes on as fast as the finger went
    /// (Mateusz 2026-11-25 00:39: it "jakby zatrzymuje skalowanie w
    /// połowie … pomaga tylko puszczenie palca", the work stopped at 30%
    /// and waited for the finger to lift; 07:09, of the work going the
    /// rest by itself from there: "nadal nie jest płynne. Mniej więcej w
    /// połowie „wskakuje”").
    static let swipeFull: CGFloat = 300
    static let swipeFollow: CGFloat = 0.35
    /// The slowest the work goes on once let go (of the way, a second),
    /// and the seconds that may take.
    static let swipeSlowest: CGFloat = 2.5
    static let swipeSeconds: ClosedRange<Double> = 0.2 ... 0.45
    /// How the work slows once let go (`GalleryCamera.out`'s power): it
    /// starts `swipePower` times as fast as it goes on average.
    static let swipePower: CGFloat = 3
    /// Seconds of the sprung ways: to the grid by the swipe from the left
    /// edge, and out of a tile tapped. Most of either is gone in a third
    /// of it; the rest is the spring settling.
    static let sprungToGrid = 0.55
    static let sprungToPage = 0.5
    /// How much smaller the fingers' span for the whole way to the tile,
    /// and how much larger for the whole way out of one.
    static let pinchFull: CGFloat = 0.6
    static let spreadFull: CGFloat = 1.5

    /// A swipe down from the upper part, or two fingers drawn together:
    /// the work shown starts back into its tile, in the middle of the
    /// screen, the works seen above it.
    private func drawBack(_ way: Hand) {
        guard hand == .idle, !grid, peek == nil, path.isEmpty, area.height > 0, let index = shownIndex else { return }
        hand = way
        pulling = true
        // Back from a work come to by its tile: the grid as it was left.
        var top = metrics.pitch
        if let left = gridLeft, left.id == works[index].id, gridKept, index >= gridFirst {
            top = places.cell(index - gridFirst).minY - left.offset
        }
        gridLeft = nil
        layGrid(at: index, top: top)
        GalleryLog.note("drawn back by \(way) at \(index)")
    }

    private func dragged(_ move: CGFloat) {
        guard hand == .swipe else { return }
        let z = min(max(move / Self.swipeFull, 0), 1)
        camera.pose(z, drop: max(move, 0) * Self.swipeFollow * (1 - z))
        GalleryLog.trace("drawn \(Int(move)): \(Int(z * 100))% of the way")
        guard z >= 1 else { return }
        // All the way, the finger still down: the grid, with no step.
        hand = .gone
        GalleryLog.note("drawn all the way: the grid under the finger")
        gridSettled(on: shown?.id)
    }

    /// Let go on the way: on to the grid, or back when the finger had
    /// hardly moved or was going back up; as fast at first as the finger
    /// went, so letting go is no step either.
    private func dropped(_ move: CGFloat, _ speed: CGFloat) {
        guard hand == .swipe else { return }
        let toGrid = speed > 250 || (move > 40 && speed > -250)
        let left = max(toGrid ? 1 - camera.z : camera.z, 0.05)
        let pace = max(abs(speed) / Self.swipeFull, Self.swipeSlowest)
        let seconds = min(
            max(Double(Self.swipePower * left / pace), Self.swipeSeconds.lowerBound), Self.swipeSeconds.upperBound
        )
        GalleryLog.note(
            "let go at \(Int(camera.z * 100))%, \(Int(speed)) pt/s: "
                + "\(toGrid ? "the grid" : "back") in \(Int(seconds * 1000)) ms"
        )
        settle(toGrid: toGrid, lasting: seconds, curve: { GalleryCamera.out($0, power: Self.swipePower) })
    }

    /// The grid by its own button on the page's corner (Mateusz 2026-11-25
    /// 07:09: "szklaną ikonkę pokazania siatki - kolejny sposób na wejście
    /// w siatkę 3x3"): as a swipe down from the top, by itself.
    private func showGrid() {
        // Not while the pages move: turned off then, their scroll ran on
        // by itself inside the page drawing back.
        guard hand == .idle, !grid, lies(at: shown?.id) else { return }
        drawBack(.gone)
        guard hand == .gone else { return }
        ticks += 1
        settle(toGrid: true, seconds: Self.sprungToGrid, curve: { GalleryCamera.sprung($0) }, sprung: true)
    }

    /// How far a finger goes rightward from the left edge for the whole
    /// way to the tile.
    static let edgeFull: CGFloat = 240

    /// A swipe rightward from the left edge: the work draws back under
    /// the finger from its first move, as with the swipe down from the
    /// top; till 1.145.421 nothing moved before the finger let go (Mateusz
    /// 2026-11-28 16:49).
    private func edgeBegan() {
        // Not while the pages move (`showGrid`).
        guard hand == .idle, !grid, peek == nil, lies(at: shown?.id) else { return }
        // The finger's slow start had pressed the page in: the swipe has it.
        pressed = nil
        drawBack(.edge)
        if hand == .edge { ticks += 1 }
    }

    private func edgeDragged(_ move: CGFloat) {
        guard hand == .edge else { return }
        let z = min(max(move / Self.edgeFull, 0), 1)
        camera.pose(z)
        guard z >= 1 else { return }
        hand = .gone
        gridSettled(on: shown?.id)
    }

    /// Let go: on to the grid as a spring, or back when the finger had
    /// hardly moved or was going back.
    private func edgeDropped(_ move: CGFloat, _ speed: CGFloat) {
        guard hand == .edge else { return }
        let toGrid = speed > 250 || (move > 40 && speed > -250)
        GalleryLog.note("edge swipe let go at \(Int(camera.z * 100))%, \(Int(speed)) pt/s: \(toGrid ? "the grid" : "back")")
        if toGrid {
            settle(toGrid: true, seconds: Self.sprungToGrid, curve: { GalleryCamera.sprung($0) }, sprung: true)
        } else {
            settle(toGrid: false, seconds: 0.3, curve: { GalleryCamera.ease($0) })
        }
    }

    private func pinched(_ scale: CGFloat) {
        guard hand == .pinch else { return }
        camera.pose((1 - scale) / Self.pinchFull)
    }

    private func unpinched(_ scale: CGFloat, _ speed: CGFloat) {
        guard hand == .pinch else { return }
        settle(toGrid: camera.z > 0.3 || speed < -0.6, seconds: 0.32)
    }

    /// Two fingers spread on a tile: that work grows out of it.
    private func spread(at point: CGPoint) {
        guard hand == .idle, grid, gridOpen, returning == nil else { return }
        let inGrid = CGPoint(x: point.x - area.minX, y: point.y - area.minY + track.offset)
        guard let n = places.index(at: inGrid), n >= gridLead, works.indices.contains(gridFirst + n - gridLead),
              aim(works[gridFirst + n - gridLead])
        else { return }
        hand = .spread
        gridLocked = true
    }

    private func spreading(_ scale: CGFloat) {
        guard hand == .spread else { return }
        camera.pose(1 - (scale - 1) / Self.spreadFull)
    }

    private func spreadEnded(_ scale: CGFloat, _ speed: CGFloat) {
        guard hand == .spread else { return }
        settle(toGrid: camera.z > 0.7 && speed < 0.8, seconds: 0.32)
    }

    /// The camera the rest of its way, to the tile or to the page.
    /// `seconds` for the whole way, less for a part of it; `lasting`:
    /// just that long.
    private func settle(
        toGrid: Bool, seconds: Double = 0, lasting: Double? = nil,
        curve: @escaping (CGFloat) -> CGFloat = { GalleryCamera.out($0) }, sprung: Bool = false
    ) {
        let from = camera.z, drop = camera.drop
        let to: CGFloat = toGrid ? 1 : 0
        let seconds = lasting ?? seconds * Double(max(abs(to - from), 0.4))
        let id = returning ?? shown?.id
        if toGrid { withTransaction(Self.quiet) { bars = true } }
        coast.run { now in
            let t = min(CGFloat(now / seconds), 1)
            let done = curve(t)
            camera.pose(from + (to - from) * done, drop: drop * (1 - min(done, 1)), sprung: sprung)
            if !toGrid {
                GalleryLog.trace(
                    "to the page \(Int(now * 1000)) ms: pages at \(Int(flow.y)), \(lies(at: id) ? "there" : "not there"), "
                        + "window \(windowShown ? "shown" : "hidden")"
                )
            }
            guard t >= 1 else { return true }
            if toGrid { gridSettled(on: id) } else { pageSettled() }
            return false
        }
    }

    /// The work is its tile: the pages go, the grid is all there is, with
    /// the tab bar.
    private func gridSettled(on id: String?) {
        camera.pose(1)
        withTransaction(Self.quiet) {
            windowShown = false
            bars = true
            if let id, position != id, hand == .sweep { position = id }
        }
        hand = .idle
        pulling = false
        gridLocked = false
        returning = nil
        gridOpen = true
        GalleryLog.note("grid open at \(Int(track.offset))")
    }

    /// The work fills the screen: the grid goes, once the page has its own
    /// picture (a moment more at most, the tile grown large meanwhile).
    private func pageSettled() {
        let id = returning
        Task { @MainActor in
            if let id {
                let until = ContinuousClock.now + .milliseconds(600)
                while readyPage != id || !lies(at: id), ContinuousClock.now < until {
                    try? await Task.sleep(for: .milliseconds(16))
                }
                GalleryLog.trace("pages at \(Int(flow.y)), \(lies(at: id) ? "there" : "not there")")
            }
            // Not quietly: the page's caption comes back in gently. Before
            // `returning` goes, so the card stays one (`carded`): the other
            // way round, a frame of the page uncut (the probe's run 12).
            grid = false
            bare = false
            withTransaction(Self.quiet) {
                windowShown = true
                gridOpen = false
                bars = false
                returning = nil
            }
            camera.on = false
            hand = .idle
            pulling = false
            gridLocked = false
            run.reset(at: shownIndex ?? 0)
            withAnimation(.easeOut(duration: 0.25)) { heartShown = true }
            GalleryLog.note("page settled\(id == nil ? "" : readyPage == id ? ", ready" : ", not ready")")
        }
    }

    /// A tile tapped: it grows to the whole screen at once, its page under
    /// it by the end (Mateusz 2026-11-24 17:23: "Powrót z siatki … bardzo
    /// skacze"; nothing is waited for before it moves now).
    private func closeGrid(on work: RemoteItem) {
        guard hand == .idle, grid, gridOpen, returning == nil, aim(work) else { return }
        meter.picked(work.id)
        hand = .back
        settle(toGrid: false, seconds: Self.sprungToPage, curve: { GalleryCamera.sprung($0) }, sprung: true)
    }

    /// The camera set on a work's tile, its page put under it: shown as
    /// soon as it has its picture.
    private func aim(_ work: RemoteItem) -> Bool {
        guard let index = works.firstIndex(where: { $0.id == work.id }), index >= gridFirst, area.width > 0
        else { return false }
        coast.stop()
        camera.screen = area
        camera.tile = tile(of: index)
        camera.cell = gridLead + index - gridFirst
        camera.entering = false
        camera.pose(1)
        camera.on = true
        returning = work.id
        gridLeft = (work.id, track.offset)
        // The works the grid showed are looked at too, and the joke's film
        // comes after the work gone back to.
        let last = min(gridFirst - gridLead + places.reached(track.offset + area.height), works.count)
        joke.look(works[gridFirst ..< max(last, gridFirst)].map(\.id))
        placeJoke(after: index, keep: false)
        withTransaction(Self.quiet) {
            windowShown = readyPage == work.id && position == work.id && lies(at: work.id)
            position = work.id
        }
        gridOpen = false
        withAnimation(GalleryPage.toWhole) { bars = false }
        GalleryLog.note("aimed at \(index), tile at \(Int(camera.tile.minY)), page \(windowShown ? "ready" : "to come")")
        return true
    }

    /// The joke's film on the page after the work at `index`, once enough
    /// works were looked at. Swiped on, the page that wears it keeps it
    /// while it lies ahead (put on the page just left by a swipe back, it
    /// would come over a work still seen); back from the grid it is always
    /// the next page.
    private func placeJoke(after index: Int, keep: Bool) {
        guard joke.due, !joke.shown else { return }
        let ahead = joke.page.flatMap { page in works.firstIndex { $0.id == page } }.map { $0 > index } ?? false
        joke.place(on: index + 1 < works.count ? works[index + 1].id : nil, keep: keep && ahead)
    }

    private func lookedAtShown() {
        guard begun, !choosing, !grid, let shown, let index = shownIndex else { return }
        joke.look([shown.id])
        placeJoke(after: index, keep: true)
    }

    /// A page has its picture and the point it is cut about.
    private func pageReady(_ id: String) {
        readyPage = id
        showWindow()
    }

    /// The pages seen over the tile that grows: once the page aimed at has
    /// its picture and the pages lie at it (far down the works they take
    /// a moment to get there, and were seen on their way: the fifth film
    /// of 2026-11-24).
    private func showWindow() {
        guard let id = returning, !windowShown, readyPage == id, lies(at: id) else { return }
        withAnimation(.easeOut(duration: 0.1)) { windowShown = true }
    }

    /// The pages are scrolled to this work's own.
    private func lies(at id: String?) -> Bool {
        guard let id, area.height > 0, let index = works.firstIndex(where: { $0.id == id }) else { return false }
        return abs(flow.y - CGFloat(index) * area.height) < 1
    }

    // MARK: The grid's stock

    /// Plenty of works ahead for the grid, their thumbnails fetched.
    private func stockUp(from at: Int) async {
        for _ in 0 ..< 8 where works.count - at < Self.gridReady {
            if loading { try? await Task.sleep(for: .milliseconds(200)) }
            await more(count: Self.gridBatch)
        }
        stockFor(at)
    }

    /// The thumbnails about the work shown kept, those ahead fetched.
    private func stockFor(_ at: Int) {
        guard !works.isEmpty else { return }
        let at = min(at, works.count - 1)
        let kept = works[max(at - Self.seen - 3, 0) ..< min(at + Self.gridReady + 60, works.count)]
        stock.keep(Set(kept.map(\.id)))
        prefetch(works.dropFirst(at).prefix(Self.gridReady))
        prefetch(works[max(at - Self.seen, 0) ..< at].reversed())
    }

    /// Thumbnails fetched before they are shown, at the grid's size, six at
    /// a time, and held in the grid's stock.
    private func prefetch(_ some: some Sequence<RemoteItem>) {
        let kept = stock
        let jobs = some.filter { kept.images[$0.id] == nil }
            .compactMap { work in Self.thumb(of: work.item, model.backend).map { (work.id, $0) } }
        guard !jobs.isEmpty else { return }
        // A thumbnail asked for before its work was cut is not kept.
        let made = Dictionary(jobs.map { ($0.0, kept.made[$0.0] ?? 0) }) { first, _ in first }
        let pixel = Self.gridPixel
        Task(priority: .utility) {
            await withTaskGroup(of: (String, UIImage?, Aim).self) { group in
                var next = jobs.makeIterator()
                for _ in 0 ..< 6 {
                    if case let (id, request)? = next.next() { group.addTask { await Self.fetch(id, request, pixel) } }
                }
                while case let (done, image, focus)? = await group.next() {
                    if let image, kept.made[done] ?? 0 == made[done] {
                        kept.images[done] = image
                        // Its page's, where that found one first.
                        if kept.focus[done] == nil { kept.focus[done] = focus }
                    }
                    if case let (id, request)? = next.next() { group.addTask { await Self.fetch(id, request, pixel) } }
                }
            }
        }
    }

    /// A thumbnail for the grid, and the point its page will cut it about
    /// (found on it once, kept under its address for the page too).
    nonisolated private static func fetch(
        _ id: String, _ request: URLRequest, _ pixel: CGFloat
    ) async -> (String, UIImage?, Aim) {
        guard let image = try? await ImageLoader.shared.image(for: request, maxPixel: pixel, priority: .ahead) else {
            return (id, nil, .center)
        }
        // After the pictures on the screen, and waited for: the stock keeps
        // the point the page will cut it about, never a guess.
        let focus = await SubjectFocus.shared.aim(
            in: image, key: ImageLoader.pictureKey(request), patience: 30, ahead: false
        )
        return (id, image, focus)
    }

    // MARK: The whole work, and its card

    /// How far up the finger is drawn from the hold for the card.
    static let cardPull: CGFloat = 70

    /// Held: the whole work is shown on its own colours while the finger
    /// lies (Mateusz 2026-11-24 18:51: "Podoba mi się koncept z całym
    /// dziełem po przytrzymaniu. Można dodać do tego haptyke - stukanie").
    /// The phone's taps on the way to it and the hard one with it are the
    /// gesture's own (`HoldPull`).
    private func hold() {
        guard hand == .idle, !grid, path.isEmpty, peek == nil, let shown else { return }
        used(.hold)
        if framed {
            // Whole works: the work is whole already, and a hold goes
            // straight into its card (Mateusz 2026-12-11: "Przytrzymanie
            // na dziele w tym trybie wchodzi w kartę dzieła").
            pulling = true
            engaged = true
            pull.up = 0
            pull.signless = true
            withTransaction(Self.quiet) { peek = shown.id }
            GalleryLog.note("held a whole work: its card")
            if meter.held(shown.id) { putAlike(shown.id) }
            open(shown)
            return
        }
        pulling = true
        engaged = false
        pull.up = 0
        pull.signless = false
        // Turned, the work has the room over it and no more.
        pull.most = GalleryPage.turned(area.size) ? max(Self.insets.top, 20) + 8 : .infinity
        withAnimation(GalleryPage.toWhole) { peek = shown.id }
        GalleryLog.note("held")
        if meter.held(shown.id) { putAlike(shown.id) }
    }

    /// A hold can begin: the phone taps towards it only then (`HoldPull`).
    private var canHold: Bool { hand == .idle && !grid && path.isEmpty && peek == nil && shown != nil && !joke.shown }

    /// The finger drawn up from the hold: the work follows a little, and
    /// far enough the phone taps again and the work's card comes out from
    /// under it (18:51: "po przytrzymaniu … pociągnięcie w górę otwiera
    /// płynnie kartę dzieła").
    private func held(_ up: CGFloat) {
        // Turned too: the card comes in two columns, the work at the left.
        guard let id = peek, !engaged else { return }
        pull.up = max(up, 0)
        guard up > Self.cardPull, let work = works.first(where: { $0.id == id }) else { return }
        engaged = true
        ticks += 1
        GalleryLog.note("pulled up \(Int(up)): the card")
        open(work)
    }

    /// The finger lifted: cut to the screen again, unless the card came.
    private func letGo() {
        guard peek != nil, !engaged else { return }
        pulling = false
        withAnimation(GalleryPage.fromWhole) {
            peek = nil
            pull.up = 0
        }
        GalleryLog.note("let go")
    }

    /// The card without the push's slide: it takes the work from where it
    /// lies here (Mateusz 2026-11-24 07:36: "dzieło podsuwa się do góry na
    /// miejsce w karcie dzieła i pojawia się reszta treści"), as wide
    /// there as here, and the rest of the card rides up from under it.
    private func open(_ work: RemoteItem) {
        if meter.carded(work.id) { putAlike(work.id) }
        ItemPeeks.remember(work.summary, thumb: .thumb(work.id))
        let from = GalleryPage.spots[work.id]?.offsetBy(dx: 0, dy: -pull.lifted)
        // The way back: the card melts into the work cut to the screen,
        // which is there under it already (Mateusz 2026-11-25: "Powrót z
        // karty dzieła do pełnego ekranu źle wygląda - jest jakiś skok":
        // the work went back to where it was held, the card's head under
        // it for a moment, and all of that gave way to the cut work).
        CardArrival.pending[work.id] = CardArrival.Pending(
            from: from, rest: GalleryPage.spots[work.id],
            ground: GalleryPage.ground(of: work, light: scheme == .light),
            back: { whole in
                if whole {
                    // The card drawn down (`CardLeave`) is the whole work
                    // as it rests here by now, on the same ground and
                    // glow: the card is gone from over it with nothing
                    // moving but the bars, and the work grows to the
                    // screen as when a finger lets it go. That in a
                    // change of its own, a moment later: made with the
                    // card's going, which has no animation at all, what
                    // has a timing of its own here (the glow's wait, the
                    // head, the caption) went at once, and the work grew
                    // on a bare ground (the probe's film).
                    GalleryLog.note("back from the card, drawn down: the whole work, and closer from there")
                    landing = true
                    Self.melt(seconds: 0.26, bars: true)
                    withTransaction(Self.quiet) {
                        engaged = false
                        pull.signless = true
                        pull.up = 0
                        if !path.isEmpty { path.removeLast() }
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(34))
                        landing = false
                        pulling = false
                        guard peek != nil, path.isEmpty else { return }
                        withAnimation(GalleryPage.fromWhole) { peek = nil }
                        GalleryLog.note("let go, the card gone")
                    }
                    return
                }
                GalleryLog.note("back from the card: it melts into the work")
                Self.melt()
                withTransaction(Self.quiet) {
                    engaged = false
                    pulling = false
                    peek = nil
                    pull.up = 0
                    if !path.isEmpty { path.removeLast() }
                }
            }
        )
        withTransaction(Self.quiet) { path.append(work.id) }
    }

    /// Out to Odkrywaj as a page is turned: the screen as it is goes off
    /// to the left under the finger's swipe, and Odkrywaj comes in from
    /// the right after it. The tabs change at once, with nothing of their
    /// own to show for it: Galeria's picture is laid over the window and
    /// drawn off, the window's own view (Odkrywaj by then) drawn in.
    private func leaveForDiscover() {
        guard !grid, peek == nil, path.isEmpty else { return }
        used(.away)
        GalleryLog.note("swiped left: out to Odkrywaj")
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard !UIAccessibility.isReduceMotionEnabled,
              let window = scenes.first?.keyWindow ?? scenes.first?.windows.first,
              let root = window.rootViewController?.view,
              let was = window.snapshotView(afterScreenUpdates: false)
        else {
            Self.melt()
            toDiscover()
            return
        }
        was.isUserInteractionEnabled = false
        window.addSubview(was)
        toDiscover()
        // Once Odkrywaj is drawn under Galeria's picture, not before: the
        // slide is the render server's and went on while the app was
        // still making Odkrywaj, so what came in from the right was
        // Galeria again, and Odkrywaj after it in one frame (the probe's
        // film, where Odkrywaj is made for the first time then).
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(34))
            let wide = window.bounds.width
            root.transform = CGAffineTransform(translationX: wide, y: 0)
            UIView.animate(
                withDuration: 0.38, delay: 0, usingSpringWithDamping: 1, initialSpringVelocity: 0.4, options: []
            ) {
                was.transform = CGAffineTransform(translationX: -wide, y: 0)
                root.transform = .identity
            } completion: { _ in
                was.removeFromSuperview()
                root.transform = .identity
            }
        }
    }

    /// What is on the screen now fades off what comes under it with the
    /// next change: the screen as it is, laid over the window and let go.
    /// `bars`: only its top and its foot, where the card's bars are (what
    /// lies between them is the same under it, and is to be seen moving at
    /// once).
    private static func melt(seconds: Double = 0.32, bars: Bool = false) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first?.keyWindow ?? scenes.first?.windows.first else { return }
        var pieces: [UIView] = []
        if bars {
            let all = window.bounds, insets = window.safeAreaInsets
            let top = CGRect(x: 0, y: 0, width: all.width, height: insets.top + 56)
            let foot = CGRect(x: 0, y: all.height - insets.bottom - 70, width: all.width, height: insets.bottom + 70)
            for part in [top, foot] {
                guard let was = window.resizableSnapshotView(from: part, afterScreenUpdates: false, withCapInsets: .zero)
                else { continue }
                was.frame = part
                pieces.append(was)
            }
        } else if let was = window.snapshotView(afterScreenUpdates: false) {
            pieces.append(was)
        }
        for was in pieces {
            was.isUserInteractionEnabled = false
            window.addSubview(was)
        }
        UIView.animate(withDuration: seconds, delay: 0.03, options: [.curveEaseInOut]) {
            for was in pieces { was.alpha = 0 }
        } completion: { _ in
            for was in pieces { was.removeFromSuperview() }
        }
    }

    // MARK: Staged

    /// CI screenshots and the simulator's probe: `-screen gallery-grid`
    /// opens the grid, `-screen gallery-whole` holds the work, and
    /// `-gallerySweep YES` swipes through the works by itself, quickly.
    private func staged() async {
        let sweeps = UserDefaults.standard.bool(forKey: "gallerySweep")
        guard sweeps || ["gallery-grid", "gallery-whole"].contains(LaunchRoute.screen) else { return }
        try? await Task.sleep(for: .seconds(4))
        guard works.count > 12 else { return }
        if sweeps {
            for index in 1 ... 10 where !grid {
                withAnimation(.easeOut(duration: 0.26)) { position = works[index].id }
                try? await Task.sleep(for: .milliseconds(360))
            }
            return
        }
        withTransaction(Self.quiet) { position = works[5].id }
        try? await Task.sleep(for: .seconds(2))
        if LaunchRoute.screen == "gallery-whole" {
            hold()
        } else {
            drawBack(.swipe)
            dropped(100, 0)
        }
    }

    // MARK: The works

    private static let rememberedKey = "gallery.next"
    private static let rememberedSeenKey = "gallery.next.seen"
    private static let rememberedMost = 24
    /// Works above the one Galeria starts with: the last looked at before
    /// (the first of a batch, the first time), so the grid has a full row
    /// above from the start (`history`).
    private static let above = 2

    /// The works left to see, after the last ones looked at (`remember`),
    /// kept for the next launch (CI screenshots start from the demo's own
    /// order).
    private static func remembered() -> [RemoteItem] {
        guard LaunchRoute.screen.isEmpty,
              let data = UserDefaults.standard.data(forKey: rememberedKey),
              let works = try? JSONDecoder().decode([RemoteItem].self, from: data)
        else { return [] }
        // Each once: the same work twice was two pages and two tiles of
        // one id (`more`).
        var have = Set<String>()
        return works.filter { have.insert($0.id).inserted }
    }

    /// The work Galeria starts with, of those kept (`begin`).
    private static func startIndex(of works: [RemoteItem]) -> Int {
        let kept = UserDefaults.standard.object(forKey: rememberedSeenKey) as? Int
        let seen = LaunchRoute.screen.isEmpty ? kept ?? above : above
        return min(max(seen, 0), above, works.count - 1)
    }

    /// The first work's picture and the point it is cut about, in memory
    /// before Galeria is first chosen (`RootView`): its page has them from
    /// its first frame, and the card it comes in on rises at once
    /// (`GalleryEntry`; Mateusz 2026-11-30).
    static func warm(_ backend: any FrameBackend) async {
        let works = remembered()
        guard works.count > 1 else { return }
        let at = startIndex(of: works)
        for work in works[at...].prefix(2) {
            guard let request = picture(of: work.item, backend),
                  let image = try? await ImageLoader.shared.image(
                      for: request, maxPixel: GalleryPage.fullPixel, priority: .ahead
                  )
            else { continue }
            _ = await SubjectFocus.shared.point(in: image, key: ImageLoader.pictureKey(request), subject: true)
        }
        GalleryLog.note("warmed \(works[at].id) before Galeria was chosen")
    }

    /// The works from the one before the one shown on: those two were
    /// looked at and lie above the first the next launch starts with.
    private func remember() {
        guard !works.isEmpty else { return }
        let at = works.firstIndex { $0.id == position } ?? 0
        let from = max(at - (Self.above - 1), 0)
        let kept = Array(works[from...].prefix(Self.rememberedMost + Self.above))
        guard let data = try? JSONEncoder().encode(kept) else { return }
        UserDefaults.standard.set(data, forKey: Self.rememberedKey)
        UserDefaults.standard.set(at - from + 1, forKey: Self.rememberedSeenKey)
    }

    /// Galeria starts with the first work not looked at yet, the last ones
    /// looked at above it; of a first batch, two are put above. A list
    /// kept by an app from before this (no count with it) is all works to
    /// see: two of them go above as well.
    ///
    /// The pages are laid out first, and the work is seen to lie on the
    /// screen before Galeria shows: a scroll asked for while the pages
    /// were still coming was lost (the probe of 2026-11-25 began on the
    /// first work, with no caption and another's heart: the pages lay at
    /// the first, Galeria held the third).
    private func begin() async {
        guard !begun else { return }
        defer { begun = true }
        guard works.count > 1 else { return }
        let at = Self.startIndex(of: works)
        let id = works[at].id
        run.reset(at: at)
        guard at > 0 else {
            withTransaction(Self.quiet) { position = id }
            GalleryLog.note("begins at 0 of \(works.count)")
            return
        }
        for _ in 0 ..< 60 where !(area.height > 0 && flow.tall >= CGFloat(at + 1) * area.height - 1) {
            try? await Task.sleep(for: .milliseconds(25))
        }
        withTransaction(Self.quiet) { position = id }
        var asked = 1
        for _ in 0 ..< 20 {
            try? await Task.sleep(for: .milliseconds(30))
            guard position == id, !lies(at: id) else { break }
            // Asked again, by way of the work before: the same id set
            // twice is no change, and no scroll.
            withTransaction(Self.quiet) { position = works[at - 1].id }
            try? await Task.sleep(for: .milliseconds(16))
            withTransaction(Self.quiet) { position = id }
            asked += 1
        }
        GalleryLog.note(
            "begins at \(at) of \(works.count), asked \(asked == 1 ? "once" : "\(asked) times")"
                + (lies(at: id) ? "" : ", not there")
        )
    }

    /// The work looked at now: the one on the whole screen while nothing
    /// is over it and Galeria is up.
    private var watched: String? {
        // Nor while he is asked how he would see them (`GalleryChoice`).
        guard begun, onScreen, !choosing, scenePhase == .active, !grid, path.isEmpty, !joke.shown else { return nil }
        return shown?.id
    }

    private func sendLooks(all: Bool = false) {
        let looks = meter.take(all: all)
        guard !looks.isEmpty else { return }
        let backend = model.backend
        Task {
            do { try await backend.sendGalleryLooks(looks) } catch {
                GalleryLog.note("looks not sent: \(error.localizedDescription)")
            }
        }
    }

    /// Where the works like one held whole or opened come, counted from it
    /// (or from the one shown, if further): card B of Mateusz 2026-12-01,
    /// "Po »całym dziele« albo karcie … 2 podobne … 5 i 9 dzieł dalej".
    static let alikeAt = [5, 9]

    private func putAlike(_ id: String) {
        let backend = model.backend
        Task {
            let found: [RemoteItem]
            do { found = try await backend.galleryAlike(id: id, count: Self.alikeAt.count) } catch {
                GalleryLog.note("alike of \(id) not had: \(error.localizedDescription)")
                return
            }
            var have = Set(works.map(\.id))
            let fresh = found.filter { have.insert($0.id).inserted }
            guard !fresh.isEmpty else { return }
            // In the grid its tiles stand by their places: at the end then.
            if grid {
                works += fresh
            } else {
                let from = max(works.firstIndex { $0.id == id } ?? 0, shownIndex ?? 0)
                for (work, step) in zip(fresh, Self.alikeAt) {
                    works.insert(work, at: min(from + step, works.count))
                }
            }
            prefetch(fresh)
            GalleryLog.note("alike of \(id): \(fresh.map(\.id)) put \(grid ? "at the end" : "ahead")")
        }
    }

    private func more(count: Int = GalleryView.batch) async {
        guard !loading else { return }
        // What was looked at goes first: the next works are drawn by it.
        sendLooks()
        loading = true
        defer { loading = false }
        do {
            let next = try await model.backend.gallery(count: count)
            failed = false
            // Each once, also within what came: a batch that crossed from
            // one round of the works into the next brought a work twice,
            // and its second tile in the grid was black and dead to a
            // tap (run 31).
            var have = Set(works.map(\.id))
            let fresh = next.filter { have.insert($0.id).inserted }
            works += fresh
            // Ready for the grid well before it is needed.
            prefetch(fresh)
            // Waiting at the end: the first new one takes its place at once,
            // the glow fading off it.
            if position == Self.endID, let first = fresh.first {
                surfacing = true
                withTransaction(Self.quiet) { position = first.id }
                Task {
                    try? await Task.sleep(for: .seconds(0.35))
                    withAnimation(.easeOut(duration: 0.8)) { surfacing = false }
                }
            }
            if position == nil { position = works.first?.id }
            if begun { remember() }
            cutAhead()
        } catch {
            failed = works.isEmpty
        }
    }

    /// The works coming next cut down to the work in the background, as the
    /// card does when it opens (Mateusz 2026-11-23 21:41: "Dzieła idące na
    /// Galerię kadruj w tle (usuwaj zbędne tło)"): the server looks first,
    /// then, on the owner's phone, its own model. Not the one shown: what
    /// is looked at does not change (`GalleryPage`).
    ///
    /// Only the next `cutSpan` and only while Galeria is up: it went through
    /// every work fetched, a few hundred, also under other tabs, each a full
    /// photograph and its cut made again on the server, seconds apiece
    /// (Mateusz 2026-11-28: "Sprawdź kadry … Każdy kolejny doczytuje się
    /// powoli"). Each move of the shown work goes on with it.
    private func cutAhead() {
        guard cutting == nil, onScreen else { return }
        cutting = Task {
            defer { cutting = nil }
            while !Task.isCancelled, onScreen {
                let at = works.firstIndex { $0.id == position } ?? 0
                guard let next = works.dropFirst(at + 1).prefix(Self.cutSpan)
                    .first(where: { !Self.looked.contains($0.id) })
                else { return }
                Self.looked.insert(next.id)
                guard let cut = await cutDown(next.item) else { continue }
                cutHere.insert(cut.id)
                // The lists' and the card's pictures of it, from before.
                model.cardShows(cut, changed: true)
                taken(cut)
            }
        }
    }

    /// A work as it is now, its picture another than Galeria had (cut down
    /// to the work, mostly): the thumbnail and the glow made of the old
    /// one go, and its page and its tile have theirs anew, by the
    /// picture's own address (`thumb(of:)`). Before, the thumbnail fetched
    /// ahead was of the museum's whole photograph and the full picture
    /// that came over it of the work cut down, laid out as one (Mateusz
    /// 2026-11-25: "przy podmianie z miniatury na pełne dzieło … przeskok,
    /// jakby dzieło zmieniało proporcje i zoom").
    private func taken(_ item: Item) {
        guard let index = works.firstIndex(where: { $0.id == item.id }),
              works[index].item.pictureVersion != item.pictureVersion
        else { return }
        works[index].item = item
        stock.drop(item.id)
        columnsKeep.forget(item.id)
        Glow.forget(item.id)
        prefetch([works[index]])
        if begun { remember() }
        GalleryLog.note("work \(item.id): another picture, had anew")
    }

    /// A work's picture changed, not by Galeria: asked how it is now.
    private func repictured(_ id: String) {
        if cutHere.remove(id) != nil { return }
        guard works.contains(where: { $0.id == id }) else { return }
        Task {
            guard let fresh = try? await model.backend.item(id: id) else { return }
            taken(fresh)
        }
    }

    /// A work's thumbnail and its picture, by what they are of: the copy
    /// and the cut are in the address (`Item.pictureVersion`), so one kept
    /// from before the work was cut down is never taken for the one after.
    static func thumb(of item: Item, _ backend: any FrameBackend) -> URLRequest? {
        guard var request = backend.request(for: .thumb(item.id)) else { return nil }
        let version = item.pictureVersion
        guard !version.isEmpty, let url = request.url, url.path.hasSuffix("/thumb"),
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return request }
        parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "v", value: version)]
        request.url = parts.url ?? url
        return request
    }

    static func picture(of item: Item, _ backend: any FrameBackend) -> URLRequest? {
        backend.request(for: item.originalRef)
    }

    /// The work as it is once cut, nil when nothing was cut.
    ///
    /// The model looks at the picture the work's page shows (its address,
    /// so the one fetched for the page is the one read here), as the card
    /// does since 2026-11-25. Asked of the server as a photograph of its
    /// own, made smaller there for each work, it was 8 601 answers of over
    /// 2 s in eight days of the NAS's log, 4.2 s as a rule (the audit of
    /// 2026-11-30), beside everything else the server did. After the
    /// pictures on the screen: nobody looks at these works yet.
    private func cutDown(_ item: Item) async -> Item? {
        guard item.kind == .artwork, ItemDetailView.cutsByItself(item) else { return nil }
        guard model.isOwner, !item.isOwnWork,
              let found = try? await MuseumCrop.look(
                  itemID: item.id, backend: model.backend, picture: item.originalRef, priority: .ahead
              ),
              found.cut
        else { return nil }
        return found.item
    }
}

/// One work on the whole screen, cut to fill it around what draws the eye.
/// The thumbnail comes first; the full picture fades in over it, cut around
/// the same point so nothing moves (Mateusz 2026-11-23: "mignięcie/
/// przesunięcie"; a focus pull "wygląda źle, zróbmy jednak delikatne
/// przejście"). It starts a little closer and draws back, drifting a
/// little sideways. Held, the whole of it on its own colours.
struct GalleryPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let work: RemoteItem
    /// On screen now: it draws back and drifts a little.
    var current = false
    /// Held: the whole of it, the head of its card under it (Mateusz
    /// 2026-11-24 18:51, 19:12).
    var whole = false
    /// A finger lies on it, the phone tapping towards the hold: it sinks
    /// in a little, as a thing that can be pressed (Mateusz 2026-11-25
    /// 07:09: "delikatne, stopniowe pomniejszenie dzieła, sugestie że da
    /// się je wcisnąć").
    var pressed = false
    /// The grid is up: cut as its tile is, no closer and no further, so
    /// the two are one picture on the way between them.
    var still = false
    /// No caption: the grid is up (`GalleryView.bare`, going with an
    /// animation of its own, not at once with `still`).
    var bare = false
    /// Cut as a card above the next work's edge (`StackedPage`).
    var card = true
    /// Galeria shows whole works (Konfiguracja → Wyświetlanie, Mateusz
    /// 2026-12-11): the work at rest is the whole of it, as large as the
    /// room above its caption allows, the caption where it is on the cut
    /// work. Its ground and glow are not its own then but Galeria's, lying
    /// still under the pages (`FramedGroundLayer`): his question of 21:40
    /// UTC, "gradient tła pomiędzy dziełami, przy przewijaniu przenika,
    /// przelewa się płynnie?".
    var framed = false
    /// Where the whole works' glows are told to Galeria's ground.
    var grounds: FramedGround?
    /// For a whole work's caption, which goes and comes by it (`CameraFade`).
    var camera: GalleryCamera?
    /// The screen's own edges (`GalleryView.insets`).
    var insets = EdgeInsets()
    /// How far the finger that holds it has been drawn up.
    let pull: GalleryPull
    /// The grid's thumbnails and the points they are cut about: a page
    /// starts as its tile, with the tile's picture and about its point,
    /// and what it finds first is its tile's (the film of 2026-11-24: a
    /// page that had waited for its own was empty for a moment after its
    /// tile had grown, and then cut about another point).
    let stock: GridStock
    /// The works before and after it, whose grounds its own flows into at
    /// its top and foot (Mateusz 2026-11-24: "na łączeniu tła przy
    /// przewijaniu widać ostrą krawędź. Zróbmy tam płynne przejście").
    var above: RemoteItem?
    var below: RemoteItem?
    /// It is shown and has its picture and the point it is cut about.
    var ready: () -> Void = {}

    @State private var thumb: UIImage?
    @State private var full: UIImage?
    @State private var polish: PolishText?
    /// The card's head under the whole work, as tall as it is.
    @State private var headHeight = Whole.headGuess
    @State private var focus: Aim?
    /// The full picture over the thumbnail, 1 once it is in.
    @State private var fullShown: Double = 1
    /// A picture of another shape than the one that came after it (the
    /// museum's whole photograph, the work cut down since), with the point
    /// it was cut about: it fades under the new one, each laid out as
    /// itself, never drawn to the other's shape (`arrived`).
    @State private var stale: (picture: UIImage, focus: Aim)?
    /// Which picture of the work this page has (`Item.pictureVersion`),
    /// and the times it has had another since.
    @State private var had: String?
    @State private var anew = 0
    /// The sign under the whole work, up for a moment (`CardSign`).
    @State private var nudged = false
    /// Back from the whole works to the cut ones: laid as a whole work
    /// still till the work has grown to the screen.
    @State private var leaving = false
    /// The colours of the work's edges stretched far out and blurred, for
    /// behind the whole of it (`Glow`); made while it is shown.
    @State private var glow: UIImage?
    /// The picture's colour, all of it as one: a whole work's caption takes its
    /// ink by how light it is (`FramedInk`), and its paper its tone.
    @State private var tone: UIColor?
    /// How far the work has drifted from where it was cut (points).
    @State private var pan: CGFloat = 0
    /// Each work comes a little closer and slowly draws back while it is
    /// shown (Mateusz 2026-11-23 14:55 UTC: "zawsze zaczynaj od przybliżenia
    /// i oddalaj"), drifting a little to one side or the other as it does
    /// (17:01: "Jednak bez ruchu pod wpływem żyroskopu. Tylko oddalenie po
    /// startowym zoomie i bardzo delikatny ruch w bok (kierunek zmienny)").
    @State private var zoom: CGFloat = GalleryPage.closer
    static let closer = GalleryView.closer
    /// How far in from the screen's edges the page pressed is seen, the
    /// same all round (points), its corners going round with the screen's
    /// own (Mateusz 2026-11-25 21:54: "promień naroży też chyba jest za
    /// mały i niezgodny z promieniem naroży ekranu. Na pewno margines
    /// góra-dół jest większy niż prawo-lewo": the page was pressed in by a
    /// share of each side, 9 points at the sides and 20 above and below,
    /// its corners 44 on a screen of 62).
    static let pressedInset: CGFloat = StackedPage.pressedInset
    /// The card's foot over the next work's edge (`StackedPage.peek`): what
    /// is pressed in is the card seen, not the page under it (Mateusz
    /// 2026-11-27 16:36: "Wciśnięcie powinno dotyczyć tego co widać").
    nonisolated static let pressedFoot: CGFloat = StackedPage.peek
    /// How small the work pressed is of itself: what brings the card's top
    /// and its foot to the window's.
    /// Pressed in, the picture still fills its window both ways: upright the
    /// height says how small, turned the width (by the height alone, on its
    /// side the picture went in some 26 points a side against the window's
    /// 12, black bars at its sides; Mateusz 2026-12-03 00:10: "po bokach
    /// przy przytrzymaniu palcem powstają czarne paski").
    static func pressedIn(_ box: CGSize) -> CGFloat { pressedIn(width: box.width, height: box.height) }
    nonisolated static func pressedIn(width: CGFloat, height: CGFloat) -> CGFloat {
        1 - 2 * StackedPage.pressedInset / max(width, height - pressedFoot, 1)
    }
    static func pressedCorner(_ box: CGSize) -> CGFloat { max(ScreenCorner.radius(of: box) - pressedInset, 20) }
    /// The whole work's corners (points).
    static let wholeCorner: CGFloat = 8
    /// Seconds from the work held to the whole of it, and from the whole
    /// work let go to the work cut to the screen again (Mateusz 2026-11-25
    /// 12:21: "Powrót po puszczeniu podglądu całego dzieła - wolniej,
    /// płynniej - teraz jest zbyt agresywnie"; it took a fifth of a second
    /// and sprang).
    static let out: Double = 0.42
    static let back: Double = 0.5
    /// Seconds to draw back from `closer` to the whole picture.
    static let drawBack: Double = 20

    static let thumbPixel: CGFloat = 900
    /// The size the work's card asks its first picture at (`ItemDetailView`).
    static let cardPixel: CGFloat = 700
    static let fullPixel: CGFloat = 2800

    /// The phone turned (Galeria on its side): the work cut to the wide
    /// screen, held the whole of it with only the sign under it; a pull up
    /// brings its card in two columns, the work at the left.
    static func turned(_ box: CGSize) -> Bool { box.width > box.height }

    /// Where the whole work lies on the screen, for its card to take it
    /// from there (`CardArrival`).
    @MainActor static var spots: [String: CGRect] = [:]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let shown = full ?? thumb, let focus {
                    let layout = Fill(picture: shown.size, box: geo.size, focus: focus.on(geo.size))
                    let place = quiet
                        ? Whole(framed: shown.size, box: geo.size, insets: insets)
                        : Whole(picture: shown.size, box: geo.size, insets: insets, head: headHeight)
                    // One picture, drawn back from the screen it is cut
                    // to till the whole of it is seen, and closer again
                    // (Mateusz 2026-11-25 14:21: "płynnie - przejście od
                    // zoomu do pełnego i na odwrót (bez skoku
                    // i przenikania)"; `Lens`, `Window`). Its glow lies
                    // under it from the first tap and is only uncovered.
                    // Before, two pictures and one melting into the other
                    // (2026-11-23 20:14, "Rozpływ w łunę").
                    //
                    // All that is seen pressed and on the way is drawn
                    // from `press` and `way` (`CardScene`), under the one
                    // animation of each, set once for the whole page
                    // below: the black behind the card, the glow over it,
                    // the work in its window, the card's line, the
                    // caption, the head.
                    if !quiet { glowLayer(place, geo) }
                    shade(layout, place, geo)
                    cut(layout, place, geo)
                    if card, !StackedPage.left(64) {
                        CardEdge(press: press, way: way, size: geo.size)
                            .transition(.opacity.animation(.easeOut(duration: 0.2)))
                    }
                    headLayer(place, geo)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .task(id: Drift(current: current, still: still, sized: geo.size.width > 0, wide: geo.size.width > geo.size.height)) { await drawBack(geo.size) }
        }
        .background {
            GeometryReader { geo in
                ZStack {
                    if !quiet {
                    // The page is its card and nothing round it: the next
                    // work's edge under its foot is the next page itself.
                    placeholder
                        .clipShape(CardCut(foot: card ? Self.pressedFoot : 0, corner: StackedPage.corner(geo.size)))
                    // Black over what lies behind the card, a screen above
                    // and below the page too: a finger that pressed and
                    // then pulls the card up takes no band of it up over
                    // the work under (Mateusz 2026-11-28 09:13).
                    // (Drawn that tall, laid out as tall as the page: three
                    // pages tall in the layout, it made the placeholder as
                    // tall, and the page above lay with it over this one,
                    // run 26.)
                    Color.black
                        .frame(height: geo.size.height * 3)
                        .modifier(Scened(press: press, way: way) { press, way in CardScene.black(press, way) })
                        .frame(height: geo.size.height)
                    ground
                        .modifier(Scened(press: press, way: way) { [turned = Self.turned(geo.size)] _, way in
                            CardScene.glow(way, turned: turned)
                        })
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()
        }
        // The two animations of the scene, for all of it at once. Let go
        // before the hold, the page springs back out; to the whole work
        // and back from it, all of it goes as one (the inner one wins).
        .transaction(value: whole) { $0.animation = whole ? Self.outWay : Self.backWay }
        .animation(sunk ? .easeInOut(duration: HoldPull.press) : .spring(duration: 0.32, bounce: 0.3), value: sunk)
        .task(id: Had(id: work.id, anew: anew)) { await load() }
        .task(id: current) {
            // Swept onto the screen while its full picture was still fetched
            // ahead: it is wanted now, not after the grid's stock.
            guard current, full == nil,
                  let request = GalleryView.picture(of: work.item, model.backend)
            else { return }
            _ = try? await ImageLoader.shared.image(for: request, maxPixel: Self.fullPixel, priority: .high)
        }
        .onChange(of: Recut(version: work.item.pictureVersion, current: current), initial: true) { _, now in
            // The work has another picture (cut down since this page came):
            // had anew, but never under his eyes (Mateusz 2026-11-25: the
            // cut "odbywa się w trakcie i daje efekt na ekranie, a nie
            // przed wejściem dzieła na podgląd"). The one looked at stays
            // as it is till it is left.
            guard let before = had else { had = now.version; return }
            guard now.version != before, !now.current else { return }
            had = now.version
            anew += 1
        }
        .task(id: current) {
            if current { await loadPolish() } else if polish == nil { polish = ItemPeeks.polish[work.id] }
        }
        .task(id: whole && current && !quiet) { await nudge() }
        .onChange(of: framed) { _, now in
            guard !now else { leaving = false; return }
            leaving = true
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(Self.framedWay + 0.1))
                if !framed { leaving = false }
            }
        }
        .task(id: current ? thumb.map { ObjectIdentifier($0) } : nil) {
            // Its card opens with this thumbnail, asked for at the plain
            // address: there in memory, whatever address it came from here.
            guard current, let thumb, let request = model.backend.request(for: .thumb(work.id)) else { return }
            await ImageLoader.shared.remember(thumb, for: request, maxPixel: Self.cardPixel)
        }
        // Made while the work is shown, before any hold: ready for it.
        .task(id: GlowOf(on: current || whole || framed, picture: (thumb ?? full).map { ObjectIdentifier($0) }, made: glow != nil)) {
            // Whole works: every page laid has it, for the ground to flow
            // into the next one's as it comes.
            guard current || whole || framed, let picture = thumb ?? full else { return }
            if framed, tone == nil {
                tone = await Task.detached(priority: .utility) { picture.cgImage.flatMap { JokeTurn.tone(of: $0) } }.value
            }
            guard glow == nil else { return }
            if let made = Glow.wide[work.id] { glow = made; return }
            let made = await Task.detached(priority: .utility) {
                (
                    Glow.edges(of: picture, reach: Glow.far, hold: Glow.farHold, fade: Glow.farFade, from: Glow.farSmall),
                    Glow.edges(of: picture)
                )
            }.value
            glow = made.0
            Glow.keep(wide: made.0, near: made.1, for: work.id)
        }
        .onChange(of: Shown(current: current, loaded: (full ?? thumb) != nil && focus != nil), initial: true) { _, now in
            if now.current, now.loaded { ready() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(work.item.displayTitle)
    }

    private struct Drift: Equatable {
        let current: Bool
        let still: Bool
        let sized: Bool
        /// The phone turned: the drift starts again within the new cut.
        let wide: Bool
    }

    /// The glow is made of the picture the page has, again of another.
    private struct GlowOf: Hashable {
        let on: Bool
        let picture: ObjectIdentifier?
        /// Asked again whenever the page has none: a page back from under
        /// the work's card is given its pictures anew (the same ones), and
        /// with the glow dropped for them and nothing to ask for it again,
        /// the work held after a card lay on its bare ground (the probe's
        /// film, 2026-11-25).
        let made: Bool
    }

    private struct Had: Equatable {
        let id: String
        let anew: Int
    }

    private struct Recut: Equatable {
        let version: String
        let current: Bool
    }

    private struct Shown: Equatable {
        let current: Bool
        let loaded: Bool
    }

    /// Pressed in: under a finger on its way to the hold, and held.
    /// Of whole works only while a finger presses: held, the card opens
    /// from the work as it lies, not pressed in.
    private var sunk: Bool { (pressed || (whole && !framed)) && !reduceMotion }

    /// The scene's two numbers (`CardScene`): pressed in, and on the way
    /// to the whole work.
    private var press: CGFloat { sunk ? 1 : 0 }
    private var way: CGFloat { whole || framed ? 1 : 0 }

    /// Laid as a whole work at rest, on Galeria's ground (`framed`), and
    /// on the way back from that.
    private var quiet: Bool { framed || leaving }

    /// Seconds between the cut works and the whole ones, either way.
    static let framedWay: Double = 0.45

    /// The way out to the whole work and the way back: no spring in
    /// either, nothing fading.
    private static let outWay = Animation.smooth(duration: out)
    private static let backWay = Animation.smooth(duration: back)

    /// The work cut to the screen, its title and artist low on it; held,
    /// the same picture drawn back to the whole of it.
    private func cut(_ layout: Fill, _ place: Whole, _ geo: GeometryProxy) -> some View {
        let sink = sunk ? Self.pressedIn(geo.size) : 1
        return ZStack {
            if let stale {
                let own = Fill(picture: stale.picture.size, box: geo.size, focus: stale.focus.on(geo.size))
                picture(stale.picture, size: own.size, offset: own.offset)
                    .scaleEffect(zoom, anchor: own.anchor)
                    .offset(x: pan)
                    .scaleEffect(sink)
                    .opacity(whole ? 0 : 1)
            }
            ZStack {
                if let thumb { picture(thumb, size: layout.size, offset: layout.offset) }
                if let full { picture(full, size: layout.size, offset: layout.offset).opacity(fullShown) }
            }
            // Two effects, never one: what a finger does (`Lens`) has
            // numbers of its own to animate, and the slow draw-back under
            // it goes on as it went (`Nearer`).
            .modifier(
                Nearer(zoom: zoom, pan: pan, fade: way, anchor: layout.anchor, traced: pressed && !whole)
                    .ignoredByLayout()
            )
            .modifier(Lens(sink: sink, way: way, layout: layout, place: place).ignoredByLayout())
            // Only on the one shown, coming in gently a moment after it
            // is (Mateusz 2026-11-27 22:50: the title "teraz jest
            // mignięcie"; 2026-11-28 00:37: with its
            // gradient on the card under, that card was "praktycznie
            // czarna … gradient z tekstem … musi się pojawiać (przenikając)
            // dopiero po chwili").
            // Gone before the work has drawn back from under it (its
            // shade lay on the glow for two frames of the probe's film),
            // there again once the work is back.
            if current, !quiet { shownCaption(geo, sink: sink, beside: nil) }
        }
        .frame(width: geo.size.width, height: geo.size.height)
        // Seen through a window: the screen, pressed in and its corners
        // rounded while the finger lies and the phone taps; on the way to
        // the whole work the window closes in on the picture drawing back,
        // its corners going from the screen's to the whole work's own
        // (Mateusz 2026-11-23 22:08: "Narożniki dzieła odrobinę
        // zaokrąglone"). One shape all the way: the picture had corners
        // of its own, and where its edge came into the window the round
        // corners were square ones from one frame to the next (Mateusz
        // 2026-11-25 21:54: "Zaokrąglenie narożników przy zmianie z pełnego
        // ekranu na całe dzieło jest skokowe").
        // A card above the next work's edge (`StackedPage`), from the
        // first frame back from the grid or the whole work (Mateusz
        // 2026-11-27 18:47: the foot "dopiero pojawia się po chwili").
        .clipShape(Window(
            inset: sunk ? Self.pressedInset : 0, way: way, foot: card ? Self.pressedFoot : 0,
            screen: ScreenCorner.radius(of: geo.size), pressed: Self.pressedCorner(geo.size), full: Self.pressedInset,
            layout: layout, place: place, pan: pan, last: Self.wholeCorner
        ))
        .animation(.smooth(duration: 0.3), value: card)
        // Under a whole work it lies below the window, which is the work.
        .overlay {
            if current, quiet { shownCaption(geo, sink: 1, beside: place.beside) }
        }
        // A whole work at rest is pressed in as itself: the way's numbers
        // leave a press nothing to do there (`Lens.lies` at the way's end).
        .scaleEffect(framed && sunk ? Self.pressedIn(geo.size) : 1)
        .modifier(PulledUp(pull: pull, on: whole && !quiet))
    }

    /// The whole work's faint shadow (2026-11-23 21:41: "cień za dziełem
    /// znacznie słabszy"): under the picture and going with it, there as
    /// the work draws back and gone as soon as it is let go. (It goes
    /// without the draw-back and the drift, a point or two off on the
    /// way: every frame of those would be a frame of this.)
    private func shownCaption(_ geo: GeometryProxy, sink: CGFloat, beside: CGFloat?) -> some View {
        caption(geo, beside: beside)
            .modifier(Scened(press: press, way: way) { [quiet] _, way in quiet ? 1 : CardScene.caption(way) })
            // A whole work's by the camera alone: by `bare` too, it dimmed
            // again for a moment once the camera had let go of it.
            .modifier(CameraFade(camera: quiet ? camera : nil, rest: bare && !quiet ? 0 : 1))
            .animation(bare ? .easeOut(duration: 0.25) : .easeOut(duration: 0.3), value: bare)
            .scaleEffect(sink)
            // Laid only on the shown page (on every page, a swipe lost
            // frames, run 19), coming in gently.
            .transition(.asymmetric(
                insertion: .opacity.animation(.easeOut(duration: 0.4).delay(0.1)),
                removal: .opacity.animation(.easeOut(duration: 0.15))
            ))
    }

    private func shade(_ layout: Fill, _ place: Whole, _ geo: GeometryProxy) -> some View {
        let smaller = Lens.smaller(layout, place)
        return RoundedRectangle(cornerRadius: Self.wholeCorner / smaller, style: .continuous)
            .fill(.black.opacity(0.14))
            .frame(width: layout.size.width, height: layout.size.height)
            .blur(radius: 8 / smaller)
            .offset(x: layout.offset.width, y: layout.offset.height + 3 / smaller)
            .modifier(
                Lens(
                    // A whole work's at rest too, under it and not the screen.
                    sink: sunk ? Self.pressedIn(geo.size) : 1, way: whole || framed ? 1 : 0,
                    layout: layout, place: place, traced: false
                ).ignoredByLayout()
            )
            .frame(width: geo.size.width, height: geo.size.height)
            .scaleEffect(framed && sunk ? Self.pressedIn(geo.size) : 1)
            .modifier(Scened(press: press, way: way) { _, way in CardScene.shadow(way) })
            .modifier(PulledUp(pull: pull, on: whole && !quiet))
            .allowsHitTesting(false)
    }

    /// The colours of the whole work's edges, the screen full of them
    /// (Mateusz 2026-11-24 19:12: "łuna zdecydowanie szersza, pełniej
    /// wypełniająca ekran").
    private func glowLayer(_ place: Whole, _ geo: GeometryProxy) -> some View {
        ZStack {
            if let glow {
                Glow(edges: glow, size: place.size, offset: place.offset, spread: Glow.far)
                    // On paper, paler (2026-11-23 21:43: "Podkład jasny w
                    // trybie jasnym i ciemny w trybie ciemnym").
                    .opacity(scheme == .light ? 0.62 : 1)
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
        .modifier(PulledUp(pull: pull, on: whole))
        .modifier(Scened(press: press, way: way) { [turned = Self.turned(geo.size)] _, way in
            CardScene.glow(way, turned: turned)
        })
    }

    /// Under the whole work, the sign that a pull up brings its card and
    /// the card's head where the card has it: they come once the work is
    /// nearly there, and go before it leaves.
    private func headLayer(_ place: Whole, _ geo: GeometryProxy) -> some View {
        let lies = spot(place, geo)
        return ZStack {
            if current, !quiet {
                sign(place, geo)
                // Turned, the card's head is at the work's side on the
                // card, not under it: the sign alone.
                if !Self.turned(geo.size) { head(place, geo) }
            }
        }
        .frame(width: geo.size.width, height: geo.size.height)
        .modifier(PulledUp(pull: pull, on: whole))
        .modifier(Scened(press: press, way: way, look: { _, way in CardScene.head(way) }, drop: 10))
        .allowsHitTesting(false)
        .onChange(of: current ? lies : CGRect.null, initial: true) { _, rect in
            guard !rect.isNull else { return }
            if Self.spots.count > 200 { Self.spots.removeAll() }
            Self.spots[work.id] = rect
        }
        // Galeria's ground under the whole works: this one's glow, where
        // this one lies.
        .onChange(of: framed ? Lie.Key(glow: glow.map { ObjectIdentifier($0) }, size: place.size, offset: place.offset, toned: tone != nil) : nil, initial: true) { _, key in
            guard let key, let glow, let grounds else { return }
            grounds.keep(Lie(edges: glow, size: key.size, offset: key.offset, tone: tone), for: work.id)
        }
    }

    private func spot(_ place: Whole, _ geo: GeometryProxy) -> CGRect {
        let frame = geo.frame(in: .global)
        return CGRect(
            x: frame.midX + place.offset.width - place.size.width / 2,
            y: frame.midY + place.offset.height - place.size.height / 2,
            width: place.size.width, height: place.size.height
        )
    }

    /// The title and the artist, low on the cut work, on a shade (Mateusz
    /// 2026-11-23 18:20: "Na pełnym ekranie pokazuj także tytuł i autora").
    private func caption(_ geo: GeometryProxy, beside: CGFloat?) -> some View {
        // Turned, clear of the Dynamic Island at its side; its shade still
        // from edge to edge. A whole work's beside it: as far as the work.
        let trailing = beside.map { max(geo.size.width - $0 - Theme.gutter - 2, 0) } ?? insets.trailing
        let ink = quiet ? tone.map { FramedInk.scheme(lightness: FramedInk.lightness(of: $0), light: scheme == .light) } : nil
        return GalleryCaption(
            work: work, polish: polish, sides: (insets.leading, trailing), plain: quiet, lines: beside == nil ? 2 : 4,
            ink: ink
        )
        .padding(.bottom, max(insets.bottom, Self.turned(geo.size) ? 20 : 34))
        .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
    }

    /// The head of the work's card under the whole work (Mateusz
    /// 2026-11-24 19:12: no "KARTA DZIEŁA"; the card's own beginning says
    /// what a pull up brings). It follows the sign a little when that
    /// goes up.
    private func head(_ place: Whole, _ geo: GeometryProxy) -> some View {
        let top = geo.size.height / 2 + place.offset.height + place.size.height / 2 + Whole.head
        return GalleryHead(work: work, polish: polish)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                if abs(height - headHeight) > 0.5 { headHeight = height }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.top, top)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
            .offset(y: nudged ? -CardSign.follow : 0)
    }

    /// The sign that a pull up brings the card: a short bar between the
    /// work and the card's head, which goes up a little now and then and
    /// comes back (Mateusz 2026-11-25: "potrzebny jest jednak jakiś sygnał
    /// / znacznik o możliwości wejścia w kartę dzieła … może belka, która
    /// delikatnie podciąga się do góry i daje znać?").
    ///
    /// And over the work a plain chevron pointing up, saying the same
    /// (Mateusz 2026-11-25 21:54: "chciałbym dodać jakiś symbol strzałki,
    /// bardzo prostego „daszka” który podobnie jak pasek pod spodem
    /// zasugeruje możliwość podsunięcia ekranu"), where he marked it: a
    /// good way above the work, half way to the status bar at most, and
    /// none over a work that leaves no room for it.
    private func sign(_ place: Whole, _ geo: GeometryProxy) -> some View {
        let head = geo.size.height / 2 + place.offset.height - place.size.height / 2
        let top = head + place.size.height + CardSign.below
        let room = head - insets.top
        let above = min(CardChevron.above, room / 2)
        return ZStack(alignment: .top) {
            CardSign(pull: pull, up: nudged, light: scheme == .light)
                .padding(.top, top)
            if room >= CardChevron.least {
                CardChevron(pull: pull, up: nudged, light: scheme == .light)
                    .padding(.top, head - above - CardChevron.height / 2)
            }
        }
        .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
    }

    /// The sign's small way up and back while the work is held: after a
    /// moment, then every few seconds.
    private func nudge() async {
        guard whole, current, !reduceMotion else {
            nudged = false
            return
        }
        try? await Task.sleep(for: .milliseconds(650))
        while !Task.isCancelled {
            withAnimation(.easeOut(duration: 0.45)) { nudged = true }
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { break }
            withAnimation(.easeInOut(duration: 0.8)) { nudged = false }
            try? await Task.sleep(for: .milliseconds(2000))
        }
        nudged = false
    }

    /// Behind the whole work: its own main colour, quiet and dark
    /// (Mateusz 2026-11-23 17:42: "Tło za dziełem nie czarne, tylko
    /// wypełnione stonowaną barwą dzieła").
    /// In light mode a paper in the work's colour, light and nearly grey
    /// (Mateusz 2026-11-23 21:43: "Podkład jasny w trybie jasnym i ciemny w
    /// trybie ciemnym").
    private var behind: Color { Self.ground(of: work, light: scheme == .light) }

    static func ground(of work: RemoteItem, light: Bool) -> Color {
        let hex = work.item.colors.first?.hex ?? ""
        return toned(UIColor(Color(hexString: hex) ?? .black), light: light)
    }

    /// Its own ground, meeting each neighbour's halfway at the seam: both
    /// pages are the same colour there, so scrolling shows no edge.
    private var ground: LinearGradient {
        let own = behind
        let light = scheme == .light
        let top = above.map { own.mix(with: Self.ground(of: $0, light: light), by: 0.5) } ?? own
        let foot = below.map { own.mix(with: Self.ground(of: $0, light: light), by: 0.5) } ?? own
        return LinearGradient(
            stops: [
                .init(color: top, location: 0),
                .init(color: own, location: Self.seam),
                .init(color: own, location: 1 - Self.seam),
                .init(color: foot, location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
    }

    /// How much of the page's height, top and foot, its ground takes to
    /// turn into the halfway colour.
    static let seam: CGFloat = 0.3

    static func toned(_ color: UIColor, light: Bool = false) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        if light { return Color(hue: hue, saturation: min(saturation * 0.25, 0.1), brightness: 0.93) }
        return Color(hue: hue, saturation: min(saturation * 0.7, 0.4), brightness: 0.2)
    }

    /// The work's own main colour, dimmed, while its picture comes.
    private var placeholder: Color {
        let hex = work.item.colors.first?.hex ?? ""
        return (Color(hexString: hex) ?? .black).opacity(0.35)
    }

    private func picture(_ image: UIImage, size: CGSize, offset: CGSize) -> some View {
        Image(uiImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: size.width, height: size.height)
            .offset(offset)
    }

    /// The caption's Polish texts: asked for once the work has stayed a
    /// moment, not for each one swiped past; one for both its captions.
    private func loadPolish() async {
        polish = ItemPeeks.polish[work.id]
        guard polish == nil, work.item.kind == .artwork else { return }
        try? await Task.sleep(for: .seconds(1.5))
        guard !Task.isCancelled,
              let view = try? await model.backend.polish(itemID: work.id, wait: 0, early: true),
              let text = view.text
        else { return }
        ItemPeeks.keep(text, for: work.id)
        withAnimation(.easeInOut(duration: 0.4)) { polish = text }
    }

    private func load() async {
        guard let thumbRequest = GalleryView.thumb(of: work.item, model.backend),
              let fullRequest = GalleryView.picture(of: work.item, model.backend)
        else { return }
        // Had anew (`anew`): what it has stays till the new one is here.
        let again = thumb != nil || full != nil
        if !again {
            if focus == nil, let point = stock.focus[work.id] { focus = point }
            // Born under the grid: its tile's own picture till a larger comes.
            if still, focus != nil, let image = stock.images[work.id] { thumb = image }
        }
        // In memory already (seen a moment ago): from the first frame.
        if let image = ImageLoader.inMemory(for: fullRequest, maxPixel: Self.fullPixel) {
            let point = await cutPoint(of: image, key: ImageLoader.pictureKey(fullRequest), anew: again)
            guard !Task.isCancelled else { return }
            put(full: image, about: point)
            return
        }
        var small = ImageLoader.inMemory(for: thumbRequest, maxPixel: Self.thumbPixel)
        let waited = small == nil
        if small == nil {
            small = try? await ImageLoader.shared.image(
                for: thumbRequest, maxPixel: Self.thumbPixel, priority: current ? .high : .normal
            )
        }
        guard !Task.isCancelled else { return }
        if let image = small, UserDefaults.standard.bool(forKey: "galleryStale") { small = Self.narrowed(image) }
        if let image = small {
            let point = await cutPoint(of: image, key: ImageLoader.pictureKey(thumbRequest), anew: again)
            guard !Task.isCancelled else { return }
            if again {
                put(thumb: image, about: point)
            } else {
                // In the grid it is to be there at once, under its tile; over
                // its tile's own picture, too.
                withAnimation(still || thumb != nil || !waited || GalleryEntry.covering ? nil : .easeOut(duration: 0.3)) { thumb = image }
            }
        }
        guard !Task.isCancelled,
              // The next pages' full pictures: fetched ahead, after the
              // tiles and covers on the screen.
              let image = try? await ImageLoader.shared.image(
                  for: fullRequest, maxPixel: Self.fullPixel, priority: current ? .high : .ahead
              ),
              !Task.isCancelled
        else { return }
        guard let under = thumb else {
            _ = await cutPoint(of: image, key: ImageLoader.pictureKey(fullRequest), anew: false)
            guard !Task.isCancelled else { return }
            withAnimation(GalleryEntry.covering ? nil : .easeOut(duration: 0.3)) { full = image }
            return
        }
        guard Self.same(under.size, image.size) else {
            await arrived(image, over: under, key: ImageLoader.pictureKey(fullRequest))
            return
        }
        // Over the thumbnail, gently.
        fullShown = 0
        full = image
        withAnimation(.easeInOut(duration: 0.7)) { fullShown = 1 }
    }

    /// The probe's (`-galleryStale YES`): a thumbnail of another shape than
    /// the full picture, as one kept from before its work was cut down.
    private static func narrowed(_ image: UIImage) -> UIImage {
        guard let whole = image.cgImage else { return image }
        let part = CGRect(
            x: CGFloat(whole.width) * 0.15, y: 0, width: CGFloat(whole.width) * 0.7, height: CGFloat(whole.height)
        ).integral
        guard let cut = whole.cropping(to: part) else { return image }
        return UIImage(cgImage: cut, scale: image.scale, orientation: image.imageOrientation)
    }

    /// Two pictures of one shape: one cut of the work, to be laid out as
    /// one. A thumbnail's sides are whole pixels, no more than that apart.
    static func same(_ one: CGSize, _ other: CGSize) -> Bool {
        guard one.height > 0, other.height > 0 else { return false }
        let ratio = (one.width / one.height) / (other.width / other.height)
        return abs(ratio - 1) < 0.02
    }

    /// The full picture came in another shape than the thumbnail under it:
    /// the thumbnail was of the work before it was cut down (kept from
    /// then, or the cut made between the two). Drawn to the full one's
    /// shape, the work seemed to change its proportions and jump (Mateusz
    /// 2026-11-25). Off the screen the thumbnail simply goes; looked at,
    /// it fades under the new one, each as itself.
    private func arrived(_ image: UIImage, over under: UIImage, key: String) async {
        let point = await SubjectFocus.shared.aim(in: image, key: key)
        guard !Task.isCancelled else { return }
        GalleryLog.note("page \(work.id): its full picture is of another shape than its thumbnail")
        stock.drop(work.id)
        Glow.forget(work.id)
        // The thumbnails kept of it are of the old picture, here and in
        // the lists; Galeria asks how the work is now (`repictured`).
        model.pictureSeen(work.id, copy: work.item.pictureVersion, changed: true)
        guard current, let was = focus else {
            put(full: image, about: point)
            return
        }
        var quiet = Transaction(animation: nil)
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            stale = (under, was)
            thumb = nil
            focus = point
            fullShown = 0
            full = image
            glow = nil
        }
        stock.focus[work.id] = point
        withAnimation(.easeInOut(duration: 0.7)) { fullShown = 1 }
        try? await Task.sleep(for: .milliseconds(750))
        stale = nil
    }

    /// The page's pictures given way to others at once: the work's
    /// picture as it is now.
    private func put(thumb small: UIImage? = nil, full large: UIImage? = nil, about point: Aim) {
        var quiet = Transaction(animation: nil)
        quiet.disablesAnimations = true
        // The same picture given again (the page back from under a card):
        // its glow stays.
        let given = small ?? large
        let same = given != nil && (given === thumb || given === full)
        withTransaction(quiet) {
            stale = nil
            thumb = small
            full = large
            fullShown = 1
            focus = point
            if !same { glow = nil }
        }
        if stock.focus[work.id] == nil { stock.focus[work.id] = point }
    }

    /// The point a picture is cut around: found once, on whichever picture
    /// comes first, and kept for the other; its tile's, where that was
    /// found meanwhile. `anew`: of the work's new picture, whatever the
    /// page had.
    private func cutPoint(of image: UIImage, key: String, anew: Bool) async -> Aim {
        if !anew, let focus { return focus }
        let found = await SubjectFocus.shared.aim(in: image, key: key)
        if !anew, let focus { return focus }
        let point = stock.focus[work.id] ?? found
        stock.focus[work.id] = point
        if !anew { focus = point }
        return point
    }

    private func drawBack(_ box: CGSize) async {
        if still {
            // As its tile is cut: the one shown gets there on its way into
            // the tile, the others are there before they are seen.
            if current {
                withAnimation(.easeOut(duration: 0.3)) {
                    zoom = Self.closer
                    pan = 0
                }
            } else {
                rest()
            }
            return
        }
        guard current else {
            // Off the screen by then: closer again for the next time.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            rest()
            return
        }
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: Self.drawBack)) { zoom = 1 }
        // The picture comes a moment after the page: the drift once it can
        // be cut, as far as its edges allow.
        while !Task.isCancelled, full ?? thumb == nil || focus == nil {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard !Task.isCancelled, let shown = full ?? thumb, let focus else { return }
        let layout = Fill(picture: shown.size, box: box, focus: focus.on(box))
        let low = -layout.room.width - layout.offset.width, high = layout.room.width - layout.offset.width
        // Turned, a drift past the new cut's edges is brought in at once.
        if pan < low || pan > high {
            var quiet = Transaction(animation: nil)
            quiet.disablesAnimations = true
            withTransaction(quiet) { pan = min(max(pan, low), high) }
        }
        let way: CGFloat = Bool.random() ? 1 : -1
        let to = min(max(way * Self.drift, low), high)
        withAnimation(.easeInOut(duration: Self.drawBack)) { pan = to }
    }

    /// Closer and undrifted, at once.
    private func rest() {
        var quiet = Transaction(animation: nil)
        quiet.disablesAnimations = true
        withTransaction(quiet) {
            zoom = Self.closer
            pan = 0
        }
    }

    /// To the whole work and back, for what has no timing of its own; all
    /// of it quick (Mateusz 2026-11-24: "Przejście … szybsze").
    static let toWhole = Animation.easeInOut(duration: 0.25)
    /// Back from it, for the same: as calm as the page's own way (`back`).
    static let fromWhole = Animation.easeInOut(duration: back * 0.8)

    /// How far a work drifts sideways while it draws back (points), at most.
    static let drift: CGFloat = 22
}

/// The work's one picture on its way between the two ways it is seen:
/// cut to the screen (pressed in about the screen's middle) and the whole
/// of it where it lies when held. The draw-back and the drift it is shown
/// with are under this one (`Nearer`), and are left behind by the way's end.
///
/// It grows smaller by the same share with every step of the way, about
/// the screen's middle, and what is left of the way (to the side, when it
/// is cut off its middle; up to its place) is gone evenly beside that.
/// Laid out as a share of the way from the one frame to the other, a work
/// cut far to one side was set straight in the first tenth of a second and
/// only then seen to draw back (Mateusz 2026-11-25 16:10: "„naprostowanie”
/// przy wejściu w całe dzieło odbywa się na początku animacji i nie
/// wygląda to dobrze").
private struct Lens: GeometryEffect {
    /// How small the page pressed is of itself.
    var sink: CGFloat
    /// From the work cut to the screen (0) to the whole of it (1).
    var way: CGFloat
    let layout: Fill
    let place: Whole
    /// The probe's trace of the way is this one's.
    var traced = true

    /// How small the whole work is of the work cut to the screen.
    static func smaller(_ layout: Fill, _ place: Whole) -> CGFloat {
        max(place.size.width / max(layout.size.width, 1), 0.01)
    }

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(sink, way) }
        set {
            sink = newValue.first
            way = newValue.second
        }
    }

    /// How small the picture's frame is drawn and where its corner goes,
    /// `way` of the way and pressed in by `sink`; the window it is seen
    /// through goes by the same (`Window`). `size`: the picture's own
    /// frame, centred on the page, the picture drawn `layout.offset` off it.
    static func lies(
        sink: CGFloat, way: CGFloat, layout: Fill, place: Whole, size: CGSize
    ) -> (scale: CGFloat, x: CGFloat, y: CGFloat) {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let cutScale = max(sink, 0.01)
        let cutX = middle.x * (1 - sink)
        // About the card's middle, above the page's by half its foot.
        let cutY = (middle.y - GalleryPage.pressedFoot / 2) * (1 - sink)
        let wholeScale = smaller(layout, place)
        let wholeX = middle.x + place.offset.width - place.size.width / 2 - wholeScale * layout.offset.width
        let wholeY = middle.y + place.offset.height - place.size.height / 2 - wholeScale * layout.offset.height
        // Smaller about the screen's middle, by `share` so far of `all`.
        let all = wholeScale / cutScale
        let share = pow(all, way)
        let x = middle.x * (1 - share) + cutX * share + way * (wholeX - middle.x * (1 - all) - cutX * all)
        let y = middle.y * (1 - share) + cutY * share + way * (wholeY - middle.y * (1 - all) - cutY * all)
        return (cutScale * share, x, y)
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2)
        let (scale, x, y) = Self.lies(sink: sink, way: way, layout: layout, place: place, size: size)
        if traced, way > 0.002, way < 0.998, Thread.isMainThread {
            // The probe's: every frame of the way, to be read beside its film.
            let gone = Int((way * 100).rounded()), across = Int((scale * layout.size.width).rounded())
            let lies = Int((x + scale * (layout.offset.width + size.width / 2) - middle.x).rounded())
            MainActor.assumeIsolated {
                GalleryLog.trace("whole work: \(gone)% of the way, \(across) pt across, \(lies) pt off the middle")
            }
        }
        return ProjectionTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y))
    }
}

/// The work shown a little closer, about the point it is cut around, and
/// drifted to one side: its slow draw-back, under `Lens`, and none of it
/// left once the whole work is seen (`fade`).
///
/// An effect of its own, with numbers of its own. As part of `Lens`, the
/// twenty seconds of it were finished in the third of a second a finger
/// takes to press the page in: the press animated all of that effect's
/// numbers to where they were going, these among them, and the work went
/// some twenty points to the side and a twentieth smaller before it set
/// off for the whole of it (Mateusz 2026-11-25 18:08: "Praktycznie przy
/// każdym dziele przy przytrzymaniu palca najpierw szuka środka a potem
/// zmniejsza"; measured on his film, frame by frame). A press changes
/// nothing here, and the draw-back goes on under it as it went.
private struct Nearer: GeometryEffect {
    var zoom: CGFloat
    var pan: CGFloat
    /// 0 all of it … 1 none (the whole work).
    var fade: CGFloat
    let anchor: UnitPoint
    /// The probe's: under a finger, every frame of it.
    var traced = false

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(zoom, pan), fade) }
        set {
            zoom = newValue.first.first
            pan = newValue.first.second
            fade = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let left = 1 - min(max(fade, 0), 1)
        let scale = max(1 + (zoom - 1) * left, 0.01)
        let across = pan * left
        if traced, Thread.isMainThread {
            let closer = String(format: "%.4f", scale), aside = String(format: "%.1f", across)
            MainActor.assumeIsolated {
                GalleryLog.trace("under the finger: \(closer) closer, \(aside) pt aside")
            }
        }
        return ProjectionTransform(CGAffineTransform(
            a: scale, b: 0, c: 0, d: scale,
            tx: anchor.x * size.width * (1 - scale) + across, ty: anchor.y * size.height * (1 - scale)
        ))
    }
}

/// What of the page the work is seen through. Cut to the screen: all of
/// the page, pressed in a little while a finger lies on it. On the way to
/// the whole work (`way`): what of that window the picture drawing back
/// still fills, so that the last of the way is the whole work with its
/// corners a little round. The picture's place is `Lens`'s, without the
/// draw-back and the drift it is shown with (`Nearer`: numbers with
/// another timing, never among these); the window is never wider than the
/// picture drifted as far as it is going (`pan`).
///
/// Its corners go round with the screen's own in every frame, by how far
/// in from the screen's edges it is: the screen's radius less that
/// (Mateusz 2026-11-26 00:16, of his film: "Promień przy wciskaniu nadal
/// się nie zgadza. Tylko w ok. 00:00:27 jest w porządku. Wcześniej jest za
/// mały, a pod koniec przytrzymania gdy dzieło jest na pełnym ekranie
/// z marginesem jest za duży": they grew from none as the page was pressed
/// in, right only once it was, and on the way to the whole work they went
/// down by the share of the way gone, round as the screen's while the
/// window was already well inside it). Pressed in, 62 less the inset from
/// the first frame; on the way, less the mean of how far in its sides and
/// its top or foot are, and never rounder than the way's share allows, so
/// the whole work's own corners are there at its end.
private struct Window: Shape {
    /// How far in from the page's edges, all round (points).
    var inset: CGFloat
    var way: CGFloat
    /// The card's foot over the next work's edge (none under the grid).
    var foot: CGFloat
    /// The screen's own corners, and the window's when it is pressed in
    /// all the way (`full` points).
    let screen: CGFloat
    let pressed: CGFloat
    let full: CGFloat
    let layout: Fill
    let place: Whole
    let pan: CGFloat
    /// The whole work's corners.
    let last: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(inset, way), foot) }
        set {
            inset = newValue.first.first
            way = newValue.first.second
            foot = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let gone = min(max(way, 0), 1)
        let into = min(max(inset / max(full, 0.01), 0), 1)
        // The card, pressed in or not, never the next work's edge under
        // it; that is the card's foot no more on the way to the whole work.
        let foot = self.foot * (1 - gone)
        let window = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: max(rect.height - foot, 1))
            .insetBy(dx: inset, dy: inset)
        // The corners of the window `inset` in: the screen's less that
        // (where the screen has none, growing to the pressed window's);
        // at the foot, the card's less that.
        let cut = max(screen + (pressed - screen) * into, 0)
        guard gone > 0, rect.height > 0 else {
            // All of the page: the phone's own corners are its corners.
            if inset < 0.05, foot < 0.05 { return Path(rect) }
            return Self.rounded(window, top: cut, foot: max(cut - foot, min(cut, 8)))
        }
        let sink = 1 - 2 * inset / max(rect.width, rect.height - GalleryPage.pressedFoot, 1)
        let lies = Lens.lies(sink: sink, way: way, layout: layout, place: place, size: layout.size)
        let picture = CGRect(
            x: rect.midX - layout.size.width / 2 + lies.x + lies.scale * layout.offset.width,
            y: rect.midY - layout.size.height / 2 + lies.y + lies.scale * layout.offset.height,
            width: lies.scale * layout.size.width, height: lies.scale * layout.size.height
        )
        let aside = pan * (1 - gone) * lies.scale
        let seen = window.intersection(picture).intersection(picture.offsetBy(dx: aside, dy: 0))
        guard !seen.isNull, seen.width > 1, seen.height > 1 else {
            return Self.rounded(window, top: cut, foot: max(cut - foot, min(cut, 8)))
        }
        let sides = min(seen.minX - rect.minX, rect.maxX - seen.maxX)
        let ends = min(seen.minY - rect.minY, rect.maxY - seen.maxY)
        let withScreen = cut + inset - (sides + ends) / 2
        // Never less round than the whole work (than the screen, where
        // that is squarer still).
        let least = min(last, max(cut, last * gone))
        let round = max(min(withScreen, cut + (last - cut) * gone), least)
        let most = min(seen.width, seen.height) / 2
        return Self.rounded(
            seen, top: min(max(round, 0), most), foot: min(max(round - foot, min(round, least)), most)
        )
    }

    private static func rounded(_ rect: CGRect, top: CGFloat, foot: CGFloat) -> Path {
        UnevenRoundedRectangle(
            topLeadingRadius: top, bottomLeadingRadius: foot, bottomTrailingRadius: foot, topTrailingRadius: top,
            style: .continuous
        )
        .path(in: rect)
    }
}

/// The radius of the screen's own corners (points). The system does not
/// say it: the phones' own, by the size of their screens, and for a size
/// not known (a zoomed display, a phone to come) what the newest have,
/// by its width; none where the screen has a home button under it.
enum ScreenCorner {
    static func radius(of screen: CGSize) -> CGFloat {
        let short = min(screen.width, screen.height), long = max(screen.width, screen.height)
        switch (Int(short.rounded()), Int(long.rounded())) {
        case (402, 874), (440, 956), (420, 912): return 62
        case (393, 852), (430, 932): return 55
        case (428, 926): return 53.33
        case (390, 844): return 47.33
        case (375, 812): return 41.5
        case (414, 896): return 40
        default: return long > short * 2 ? short * 62 / 402 : 0
        }
    }
}

/// How far the finger that holds a work has been drawn up: the whole work
/// follows a little, and far enough its card comes (`GalleryView.held`).
@MainActor @Observable final class GalleryPull {
    var up: CGFloat = 0
    /// No sign under the whole work: it is seen for a moment only, the
    /// card drawn down just gone from over it (`GalleryView.open`).
    var signless = false

    /// How far the work goes up for a finger drawn `up`.
    nonisolated static func lift(_ up: CGFloat) -> CGFloat { min(max(up, 0), 160) * 0.55 }

    /// Turned, as far as the work can go before its top leaves the screen
    /// (the probe's run 5: drawn on, a quarter of it went off the top).
    var most: CGFloat = .infinity

    /// How far the work goes up now.
    var lifted: CGFloat { min(Self.lift(up), most) }
}

/// The sign under the whole work that a pull up brings its card: a short
/// bar, which goes up a little now and then (`GalleryPage.nudge`) and is
/// gone by the time the finger has drawn the card out.
private struct CardSign: View {
    let pull: GalleryPull
    let up: Bool
    let light: Bool

    /// From the work's foot down to the bar.
    static let below: CGFloat = 28
    /// How far it goes up, and the card's head after it.
    static let rise: CGFloat = 9
    static let follow: CGFloat = 5

    var body: some View {
        Capsule()
            .fill((light ? Color.black : Color.white).opacity(up ? (light ? 0.5 : 0.75) : (light ? 0.32 : 0.5)))
            .frame(width: 40, height: 5)
            .offset(y: up ? -Self.rise : 0)
            .opacity(pull.signless ? 0 : 1 - min(max(pull.up / GalleryView.cardPull, 0), 1))
            .accessibilityHidden(true)
    }
}

/// The chevron over the whole work: the bar's fellow (`CardSign`), going
/// up with it and gone with it. The same drawn pointing down stands over
/// the work on its card, which a pull down takes back (`ItemDetailView`).
struct CardChevron: View {
    var pull: GalleryPull?
    var up = false
    let light: Bool
    var down = false

    /// From the work's top up to its middle, where there is the room.
    static let above: CGFloat = 56
    /// With less room than this over the work, none.
    static let least: CGFloat = 40
    static let height: CGFloat = 14
    /// On the card, from the work's top up to its middle.
    static let overCard: CGFloat = 15

    var body: some View {
        Image(systemName: down ? "chevron.compact.down" : "chevron.compact.up")
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle((light ? Color.black : Color.white).opacity(up ? (light ? 0.5 : 0.75) : (light ? 0.32 : 0.5)))
            .frame(height: Self.height)
            .offset(y: up ? -CardSign.rise : 0)
            .opacity(shown)
            .accessibilityHidden(true)
    }

    private var shown: Double {
        guard let pull else { return 1 }
        return pull.signless ? 0 : 1 - min(max(pull.up / GalleryView.cardPull, 0), 1)
    }
}

private struct PulledUp: ViewModifier {
    let pull: GalleryPull
    let on: Bool

    func body(content: Content) -> some View {
        content.offset(y: on ? -pull.lifted : 0)
    }
}

/// The whole work while it is held (Mateusz 2026-11-24 18:51): as wide
/// and at most as tall as on its card, so on the way to the card it only
/// rides up to its place there, with room under it for the card's head.
private struct Whole {
    let size: CGSize
    let offset: CGSize
    /// A whole work's caption beside it (`FramedPlace.beside`).
    var beside: CGFloat?

    static let side = Theme.gutter
    static let gap: CGFloat = 12
    /// From the work down to the card's head: as on the card, where the
    /// switch between the work and the frame lies between them.
    static let head: CGFloat = 68
    /// The head's height before it is measured: the museum, one line of
    /// title, the artist.
    static let headGuess: CGFloat = 96
    /// The card's picture is no taller (`PictureBox`).
    static let tallest: CGFloat = 460
    static let foot: CGFloat = 20
    /// Turned: room under the work for the sign that a pull up brings
    /// the card (`CardSign.below` and the bar).
    static let signRoom: CGFloat = 16
    /// Where the work and its head stand in the room they leave: this
    /// share of it above them, the rest below.
    static let lower: CGFloat = 0.45

    /// Whole works in Galeria (`GalleryPage.framed`): as large as the
    /// screen leaves above the caption, which stays where it is on the cut
    /// work, and in the middle of that room.
    init(framed picture: CGSize, box: CGSize, insets: EdgeInsets) {
        let lies = FramedPlace(picture: picture, box: box, insets: insets)
        size = lies.size
        offset = lies.offset
        beside = lies.beside
    }

    init(picture: CGSize, box: CGSize, insets: EdgeInsets, head: CGFloat) {
        // Turned, the work and the sign under it: the card's head is at
        // the work's side on the card (two columns).
        let turned = box.width > box.height
        let top = max(insets.top, 20) + Self.gap
        let bottom = max(insets.bottom, 20) + Self.foot + (turned ? Self.signRoom : head + Self.head)
        let free = max(box.height - top - bottom, 1)
        let side = max(Self.side, insets.leading, insets.trailing)
        let room = CGSize(width: max(box.width - side * 2, 1), height: min(free, Self.tallest))
        let scale = min(room.width / max(picture.width, 1), room.height / max(picture.height, 1))
        size = CGSize(width: picture.width * scale, height: picture.height * scale)
        let y = top + (free - size.height) * Self.lower
        offset = CGSize(width: 0, height: y + size.height / 2 - box.height / 2)
    }
}

/// Behind the whole work, the colours of its edges flowing out and
/// fading into its own quiet colour (Mateusz 2026-11-23 17:53: "rozmyte
/// ale od krawędzi. Takie łuny koloru"): only what is on each edge, the
/// edge's own pixels drawn outwards (17:55: "na krawędzi nie ma włosów.
/// Musimy brać kolor który faktycznie jest na krawędzi").
struct Glow: View {
    let edges: UIImage
    /// Where the work lies: its size and its offset from the middle.
    let size: CGSize
    let offset: CGSize
    /// How far out `edges` was made (`reach`, or `far`).
    var spread: CGFloat = Glow.reach

    /// How far the edges are drawn out on each side, as a share of the
    /// work's longer side; and their blur, as a share of it too. Behind
    /// the work on its card it goes a long way down the card and fades
    /// all the way (Mateusz 2026-11-25 21:54: "Na karcie dzieła, łuna niech
    /// płynnie schodzi niżej, zanikając łagodniej niż teraz"; drawn out
    /// 0.6, it was whole for a sixth of the work's width and gone in the
    /// next third): half gone `reach * hold` out, a third of the work's
    /// longer side, and fading over some four times `reach * fade`.
    nonisolated static let reach: CGFloat = 1.2
    nonisolated static let hold: CGFloat = 0.3
    nonisolated static let fade: CGFloat = 0.21
    nonisolated static let softness: CGFloat = 0.12
    /// Behind the work held in Galeria: far out, the screen full of it,
    /// and fading only far from the work (Mateusz 2026-11-24 19:12: "łuna
    /// zdecydowanie szersza, pełniej wypełniająca ekran").
    nonisolated static let far: CGFloat = 1.4
    nonisolated static let farHold: CGFloat = 0.75
    nonisolated static let farFade: CGFloat = 1.0 / 6
    /// The longer side of the small picture a glow is made from (pixels):
    /// the card's, drawn out twice as far as it was, from a smaller one,
    /// to be no more to keep (`kept`).
    nonisolated static let small: CGFloat = 120
    nonisolated static let farSmall: CGFloat = 200
    nonisolated(unsafe) private static let context = CIContext(options: [.cacheIntermediates: false])
    /// Made in Galeria, kept for the work's card, which shows the same
    /// glow behind it (Mateusz 2026-11-24 07:36); and the far one, which
    /// the card coming from Galeria lets fade.
    @MainActor static var kept: [String: UIImage] = [:]
    @MainActor static var wide: [String: UIImage] = [:]

    /// The work has another picture: the glows of the old one go.
    @MainActor static func forget(_ id: String) {
        wide[id] = nil
        kept[id] = nil
    }

    @MainActor static func keep(wide far: UIImage?, near: UIImage?, for id: String) {
        if wide.count > 40 { wide.removeAll() }
        if kept.count > 200 { kept.removeAll() }
        if let far { wide[id] = far }
        if let near, kept[id] == nil { kept[id] = near }
    }

    /// The picture with its edges drawn out by `reach` and blurred; the
    /// work itself sits in its middle. It is half gone `hold` of the way
    /// out, fading as softly as `fade` of the way is wide.
    nonisolated static func edges(
        of picture: UIImage, reach: CGFloat = Glow.reach, hold: CGFloat = Glow.hold, fade soft: CGFloat = Glow.fade,
        from side: CGFloat = Glow.small
    ) -> UIImage? {
        guard let cg = picture.cgImage else { return nil }
        // Small is enough for a blur this wide.
        let long = CGFloat(max(cg.width, cg.height))
        let scale = min(1, side / long)
        // On whole pixels: where the small picture ended within a pixel,
        // its last row was clear, and drawn out it left that whole side
        // (the top of a wide work, the right of a tall one) without glow.
        let extent = CGRect(
            x: 0, y: 0,
            width: max((CGFloat(cg.width) * scale).rounded(.down), 1),
            height: max((CGFloat(cg.height) * scale).rounded(.down), 1)
        )
        let small = CIImage(cgImage: cg)
            .transformed(by: CGAffineTransform(
                scaleX: (extent.width + 0.01) / CGFloat(cg.width), y: (extent.height + 0.01) / CGFloat(cg.height)
            ))
            .cropped(to: extent)
        let pad = max(extent.width, extent.height) * reach
        let outer = extent.insetBy(dx: -pad, dy: -pad)
        let glow = small.clampedToExtent()
            .applyingGaussianBlur(sigma: Double(max(extent.width, extent.height) * softness))
            .cropped(to: outer)
        // Its fading out made with it, the same on every side and gone
        // well before its own edge: a fade laid over it in SwiftUI still
        // left an edge (Mateusz 2026-11-23 19:01 and 20:14, "Nadal widać
        // krawędź").
        let fade = CIImage(color: .white)
            .cropped(to: extent.insetBy(dx: -pad * hold, dy: -pad * hold))
            .applyingGaussianBlur(sigma: Double(pad * soft))
            .cropped(to: outer)
        let out = glow.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: outer),
            kCIInputMaskImageKey: fade,
        ])
        guard let made = context.createCGImage(out, from: outer) else { return nil }
        return UIImage(cgImage: made)
    }

    var body: some View {
        // The work's share of the made picture: 1 / (1 + 2 * reach * long / side).
        let long = max(size.width, size.height)
        let pad = long * spread
        let whole = CGSize(width: size.width + pad * 2, height: size.height + pad * 2)
        Image(uiImage: edges)
            .resizable()
            .frame(width: whole.width, height: whole.height)
            .opacity(0.9)
            .offset(offset)
            .allowsHitTesting(false)
    }
}

/// The corner's glass heart, as on the tiles (`HeartMark`). Given, red
/// fills it from its middle outwards, quickly, and a brighter red lights
/// up for a moment along its edge, inside it; nothing around it (Mateusz
/// 2026-11-23 17:42: "bez tego wielkiego rozbłysku na zewnątrz"; 19:01:
/// "wypełnianie od środka a nie od dołu. Szybsze. Z lekkim, chwilowym
/// rozbłyskiem żywszą czerwienią wewnątrz serca, przy jego krawędzi").
private struct GalleryHeart: View {
    let on: Bool
    let flashes: Int
    @State private var level: CGFloat = 0
    /// Hearts given here, for the bright red at the edge for a moment.
    @State private var given = 0

    private static let size: CGFloat = 26
    private static let red = Color(red: 0xD2 / 255, green: 0x46 / 255, blue: 0x3A / 255)
    private static let bright = Color(red: 1, green: 0x3B / 255, blue: 0x30 / 255)

    var body: some View {
        HeartMark(on: false, size: Self.size)
            .overlay {
                ZStack {
                    // Red growing out from the middle of the glass.
                    HeartShape()
                        .fill(
                            RadialGradient(
                                colors: [Self.red.opacity(0.95), Self.red.opacity(0.8)],
                                center: .center, startRadius: 0, endRadius: Self.size * 0.6
                            )
                        )
                        .scaleEffect(level, anchor: UnitPoint(x: 0.5, y: 0.45))
                        .opacity(level > 0 ? 1 : 0)
                    // The flash: a livelier red along the inside of the
                    // edge, glowing into the middle (20:14: "Błysk serca
                    // mocniejszy").
                    ZStack {
                        HeartShape().fill(Self.bright.opacity(0.45))
                        HeartShape()
                            .stroke(Self.bright, lineWidth: 7)
                            .blur(radius: 2.5)
                        HeartShape()
                            .stroke(Color(red: 1, green: 0.55, blue: 0.5), lineWidth: 2)
                            .blur(radius: 0.8)
                    }
                    .mask(HeartShape())
                    .keyframeAnimator(initialValue: 0.0, trigger: given) { edge, shown in
                        edge.opacity(shown)
                    } keyframes: { _ in
                        LinearKeyframe(0, duration: 0.08)
                        CubicKeyframe(1, duration: 0.08)
                        LinearKeyframe(1, duration: 0.12)
                        CubicKeyframe(0, duration: 0.55)
                    }
                }
                .padding(1)
            }
            .keyframeAnimator(initialValue: CGFloat(1), trigger: flashes) { heart, scale in
                heart.scaleEffect(scale)
            } keyframes: { _ in
                SpringKeyframe(1.12, duration: 0.12, spring: .snappy)
                SpringKeyframe(1, duration: 0.3, spring: .bouncy)
            }
            .onAppear { level = on ? 1 : 0 }
            .onChange(of: on) { _, now in
                if now {
                    level = 0
                    withAnimation(.spring(duration: 0.28, bounce: 0.3)) { level = 1 }
                    given += 1
                } else {
                    withAnimation(.easeIn(duration: 0.2)) { level = 0 }
                }
            }
    }
}

/// A picture cut to fill a box around `focus`: its size and where it lies.
struct Fill {
    let size: CGSize
    let offset: CGSize
    /// How far it can move either way and still fill the box.
    let room: CGSize
    let focus: UnitPoint

    init(picture: CGSize, box: CGSize, focus: UnitPoint) {
        let scale = max(box.width / max(picture.width, 1), box.height / max(picture.height, 1))
        size = CGSize(width: picture.width * scale, height: picture.height * scale)
        room = CGSize(width: max(size.width - box.width, 0) / 2, height: max(size.height - box.height, 0) / 2)
        offset = CGSize(
            width: min(max((0.5 - focus.x) * size.width, -room.width), room.width),
            height: min(max((0.5 - focus.y) * size.height, -room.height), room.height)
        )
        self.focus = focus
    }

    /// Where `focus` is seen, as a point of the picture's own frame
    /// (`size`, centred on the box): the draw-back keeps it in place.
    var anchor: UnitPoint {
        let x = (focus.x - 0.5) * size.width + offset.width
        let y = (focus.y - 0.5) * size.height + offset.height
        return UnitPoint(
            x: min(max(0.5 + x / max(size.width, 1), 0), 1),
            y: min(max(0.5 + y / max(size.height, 1), 0), 1)
        )
    }

    /// Much wider than the box: a good part of it is cut off.
    var wide: Bool { room.width * 2 > size.width * 0.3 }
}

/// The work's caption on the cut work: its title and its artist, low on
/// it, on a shade (Mateusz 2026-11-23, variant 2: no card, the text on a
/// shade; 22:08: "bez nazwy muzeum, daty, narodowości i okresu życia").
/// The Polish texts are asked for once the work has stayed a moment.
private struct GalleryCaption: View {
    let work: RemoteItem
    /// Its Polish texts, once the page has them.
    let polish: PolishText?
    var sides: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    var plain = false
    var lines = 2
    var ink: ColorScheme?

    private var item: Item { work.item }

    var body: some View {
        GalleryCaptionText(title: title, artist: item.artist, sides: sides, plain: plain, lines: lines, ink: ink)
    }

    private var title: String {
        nonEmpty(polish?.title) ?? nonEmpty(work.titlePl)
            ?? (item.displayTitle.isEmpty ? "Bez tytułu" : item.displayTitle)
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

/// The head of the work's card, as the card itself shows it while it
/// loads (`ItemDetailView.peekTitle`): the museum, the title with its
/// year, the artist. Under the whole work while it is held: what a pull
/// up brings (Mateusz 2026-11-24 19:12, variant A).
private struct GalleryHead: View {
    let work: RemoteItem
    let polish: PolishText?

    var body: some View {
        let summary = work.summary
        // The museum the work is in; a source that only gathers pictures
        // (Commons) is no museum.
        let held = summary.isOwnWork ? Names.ownCollection(summary.own?.hangs)
            : summary.kind == .artwork ? summary.heldBy ?? Names.source(summary.source)
            : Names.source(summary.source)
        let title = nonEmpty(polish?.title) ?? (summary.shownTitle.isEmpty ? "Bez tytułu" : summary.shownTitle)
        VStack(alignment: .leading, spacing: 6) {
            if !held.isEmpty {
                Eyebrow(held, color: Theme.vermilion)
            }
            TitleWithYear(
                title: title,
                date: summary.kind == .photo ? "" : nonEmpty(polish?.date) ?? summary.dateText,
                font: .serif(30, weight: .semibold),
                lowSide: summary.lowSide,
                restored: summary.restored == true,
                cropped: summary.isCropped,
                cleaned: summary.isCleaned
            )
            .fixedSize(horizontal: false, vertical: true)
            if !summary.artist.isEmpty {
                NameText(text: Names.artist(summary.artist))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

/// The glow alone, its colours drifting slowly into one another: the page
/// after the last work while more are on their way.
private struct GalleryWaiting: View {
    let colours: [Color]
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            Canvas { canvas, size in
                canvas.fill(Path(CGRect(origin: .zero, size: size)), with: .color(ground))
                canvas.addFilter(.blur(radius: size.width * 0.22))
                let spots = colours.isEmpty ? [Color.gray] : colours
                for (index, colour) in spots.enumerated() {
                    let i = Double(index)
                    // Each its own slow ways, none of them in step.
                    let a = time * (0.11 + 0.023 * i) + i * 1.7
                    let x = size.width * (0.5 + 0.28 * cos(a) + 0.08 * sin(a * 1.31 + i))
                    let y = size.height * (0.42 + 0.17 * sin(a * 0.83 + i * 2))
                    let r = size.width * (0.3 + 0.06 * sin(a * 1.7 + i))
                    let rect = CGRect(x: x - r, y: y - r * 1.2, width: r * 2, height: r * 2.4)
                    canvas.fill(Path(ellipseIn: rect), with: .color(colour.opacity(scheme == .light ? 0.45 : 0.7)))
                }
            }
        }
        .background(ground)
        .accessibilityHidden(true)
    }

    private var ground: Color {
        GalleryPage.toned(UIColor(colours.last ?? .black), light: scheme == .light)
    }
}

/// The caption's own look: a title and an artist on a shade (the joke's
/// film has one too, `JokeFilm`).
struct GalleryCaptionText: View {
    let title: String
    let artist: String
    /// The screen's sides it keeps clear of (the phone turned).
    var sides: (leading: CGFloat, trailing: CGFloat) = (0, 0)
    /// Under a whole work, on its own ground: no shade over the work, the
    /// ink of the ground's own light, two lines of title at most (the room
    /// `FramedPlace` keeps).
    var plain = false
    /// The title's lines when plain: more beside a work than under it.
    var lines = 2
    /// When plain, the mode whose ink is read on the work's ground
    /// (`FramedInk`); nil, the phone's own.
    var ink: ColorScheme?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(bound: title)
                .font(.serif(26, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(plain ? lines : 3)
            if !artist.isEmpty {
                Text(bound: Names.artist(artist))
                    .font(.serif(19))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.gutter + 2)
        .padding(.leading, sides.leading)
        .padding(.trailing, sides.trailing)
        .padding(.top, plain ? 16 : 70)
        .padding(.bottom, 12)
        .background(alignment: .bottom) {
            if !plain { shade }
        }
        // Light text on the shade in both modes.
        .environment(\.colorScheme, plain ? ink ?? scheme : .dark)
        .animation(.easeOut(duration: 0.3), value: ink)
    }

    @Environment(\.colorScheme) private var scheme

    private var shade: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0), location: 0),
                .init(color: .black.opacity(0.55), location: 0.45),
                .init(color: .black.opacity(0.8), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .padding(.bottom, -140)  // to the screen's foot
        .allowsHitTesting(false)
    }
}
