import CoreLocation
import SwiftUI

/// Home: the picture on the frame, presented like an exhibit. A swipe of
/// the picture, left or right (Mateusz 2026-11-25: "przewijać prawo-lewo
/// palcem zamiast strzałek"), browses what will be and what was on the
/// frame without sending anything,
/// and "Teraz" jumps back to the one on it; a tap on the picture opens
/// it on the crop screen, and "Pokaż na ramce" sends the one browsed to.
/// A picture that did not reach the frame says so, with the one the frame
/// still shows and a way to send it again. While a picture goes to the
/// frame, "Teraz" shows only what the frame shows, and the e-paper's redraw
/// as the old picture going over to the new one.
struct NowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.verticalSizeClass) private var vertical
    @State private var showingSend = LaunchRoute.screen == "send"
    @State private var path = NavigationPath()
    /// The picture browsed to; nil is the one on the frame.
    @State private var browsed: Browsed?
    @State private var details: [String: Item] = [:]
    @State private var draft = FramingDraft()
    /// Crops saved here, by draft key: the preview of a picture browsed to
    /// asks for them by name, as the one cached from before shows the old crop.
    @State private var applied: [String: FramingCrops] = [:]
    @State private var cropping = false
    /// Cropping's frame has left the preview (`CropScreen.onOpen`): only
    /// then is the preview hidden under it.
    @State private var cropAway = false
    /// Where the frame's preview is on the screen, for cropping to fly from
    /// ("pop"). Kept aside, not in the page's state: it changed with every
    /// layout and laid the page (and its bar's buttons) out again each time.
    @State private var cropHome = CropHome()
    /// Held open, the preview had grown a touch: the frame starts that size.
    @State private var cropGrow: CGFloat = 1
    @State private var sending = false
    @State private var routed = false
    /// The hero picture last loaded: cropping waits for it, so a half-loaded
    /// preview never opens.
    @State private var loadedHero: ImageRef?
    /// What the panel shows, kept while a new picture is on its way.
    @State private var frameShows: NowShowing?
    /// The picture on its way, for the swap, by its preview's address.
    @State private var swapImage: (url: String, image: UIImage)?
    /// The bar's fraction when the panel began its redraw.
    @State private var redrawFrom: Double?
    /// A first launch, with nothing kept from before: the icon's squares in
    /// the empty frame, then the picture appearing as the e-paper draws it.
    @State private var intro: Intro?
    @State private var introChecked = false
    @State private var introPlan: SwapPlan?
    @State private var introProgress = 0.0
    /// How far the picture follows the finger, browsing sideways.
    @State private var swipe: CGFloat = 0
    /// The finger moved sideways first: the swipe is a browse, not a scroll.
    @State private var swipeAxis: Axis?
    /// Scrolled back to the top when Teraz is tapped again in the tab bar.
    @State private var scroll = ScrollPosition()
    /// The screen's width and whole height (safe area and all), for the
    /// frame's picture on its side: steady while the bars change.
    @State private var sideRoom = CGSize(width: 874, height: 402)
    /// The scroll view's top inset on its side: Ramka's bar, with no
    /// title, seems to give the page little or none there (runs 19–21 on
    /// the Mac: the cards began behind the buttons).
    @State private var sideTop: CGFloat = 0
    /// The two measures above, held when they keep changing (`Settle`).
    @State private var sideRoomSettle = Settle("Ramka: wymiary")
    @State private var sideTopSettle = Settle("Ramka: wcięcie")

    enum Intro {
        case waiting, revealing
    }

    struct Browsed: Equatable {
        let summary: ItemSummary
        let offset: Int  // where it was when browsed to: −n back, +n ahead
    }

    /// The server's, or until it answers, the last launch's.
    private var player: PlayerView? { model.player ?? model.remembered?.player }
    /// "Teraz" as the last launch left it, while the server is asked: shown,
    /// but nothing to browse, crop or send yet.
    private var stale: Bool { model.player == nil && model.remembered != nil }

    private var current: NowShowing? { player?.current }
    private var item: Item? { current?.item }
    private var history: [ItemSummary] { player?.history ?? [] }  // newest first
    private var upcoming: [ItemSummary] { player?.upcoming ?? [] }

    /// The picture on the frame, as the server has it, is not on the panel:
    /// sent and never downloaded, waiting for it to wake, or on its way.
    private var undelivered: Delivery? {
        guard offset == 0, let delivery = player?.delivery, !delivery.isShown else { return nil }
        return delivery
    }

    private func summary(at offset: Int) -> ItemSummary? {
        if offset < 0, -offset <= history.count { return history[-offset - 1] }
        if offset > 0, offset <= upcoming.count { return upcoming[offset - 1] }
        return nil
    }

    /// Places from the picture on the frame to the one browsed to. The lists
    /// move when the frame changes, so the picture is looked up again.
    private var offset: Int {
        guard let browsed else { return 0 }
        let id = browsed.summary.id
        if id == item?.id { return 0 }
        if summary(at: browsed.offset)?.id == id { return browsed.offset }
        if let index = upcoming.firstIndex(where: { $0.id == id }) { return index + 1 }
        if let index = history.firstIndex(where: { $0.id == id }) { return -(index + 1) }
        return browsed.offset  // on its way to the frame
    }

    private var selectedID: String? { offset == 0 ? item?.id : browsed?.summary.id }
    private var selectedItem: Item? {
        offset == 0 ? item : browsed.flatMap { details[$0.summary.id] }
    }

    // MARK: A picture on its way

    /// A picture is on its way to the frame (or the request just went):
    /// no arrows and no buttons, only what the frame shows.
    private var inFlight: Bool {
        if let progress = model.displayProgress { return progress.active }
        return sending
    }

    private var redrawing: Bool {
        model.displayProgress.map { $0.active && $0.stage == "refreshing" } ?? false
    }

    /// How far the panel's redraw is, 0…1, from when it began.
    private var redrawProgress: Double? {
        guard redrawing, let progress = model.displayProgress else { return nil }
        if let share = progress.phaseFraction { return min(max(share, 0), 1) }
        let fraction = progress.fraction
        let from = min(redrawFrom ?? fraction, 0.99)
        return min(max((fraction - from) / (1 - from), 0), 1)
    }

    /// The picture "Teraz" shows as on the frame: while one is on its way,
    /// the one the panel still has.
    private var heroShowing: NowShowing? {
        inFlight ? frameShows ?? current : current
    }

    /// What the panel shows, as far as the server knows; nil while a
    /// picture is on its way and the server no longer says.
    private var panelShows: NowShowing? {
        if let onFrame = player?.delivery?.onFrame { return onFrame }
        return inFlight ? nil : current
    }

    /// The picture whose texts and colours are shown below: the one on
    /// the frame, and once the panel draws the next one, that one.
    private var textShowing: NowShowing? {
        redrawing ? current : heroShowing
    }

    private var shownItem: Item? {
        offset == 0 ? textShowing?.item : selectedItem
    }

    private var draftKey: String {
        guard let selectedID else { return "" }
        return [selectedID, model.settings?.presentationKey ?? ""].joined(separator: "|")
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                // Stays put while the texts below scroll: it belongs to the hero.
                PaperGlowBackground(swatches: Array((shownItem?.colors ?? browsed?.summary.colors ?? []).prefix(3)))
                // On its side (the phone turned, `Turning.everywhere`): the
                // frame's picture stands still in the middle of the screen's
                // height at the left, the rest scrolls at the right (Mateusz
                // 2026-12-03 11:15: "podgląd ramki zawsze na środku ekranu
                // (góra-dół) teraz 'fruwa'"; 11:44 "ramka - ok"). The scroll
                // view is the whole screen's, as upright, and the picture lies
                // over it: a scroll view only as tall as the room between the
                // bars kept the bar and the page laying each other out again
                // (runs 17 and 19 on the Mac: never idle).
                scroller(withHero: !onSide)
                    // Nothing fades under the bar on its side: Ramka's picture
                    // stands at the left (Mateusz 2026-12-04 07:04: "Gradient
                    // zawsze musi być za tekstem").
                    .scrollEdgeEffectHidden(onSide, for: .top)
                    .overlay(alignment: .leading) {
                        if onSide {
                            hero
                                .frame(width: sideHeroWidth)
                                .padding(.leading, Theme.gutter)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                                    GalleryLog.note("ramka: picture on its side \(frame)")
                                }
                                // A frame standing up from under "Następna zmiana"
                                // nearly to the screen's foot, past the bars
                                // (`sideStandingTop`).
                                .padding(.top, model.isPortrait ? Self.sideStandingTop : 0)
                                .frame(maxHeight: .infinity, alignment: model.isPortrait ? .top : .center)
                                .ignoresSafeArea(.container, edges: model.isPortrait ? .vertical : [])
                        }
                    }
                // When the frame changes next, on the buttons' line at the
                // left (the sketch he took, 11:44). Not an item of the bar:
                // with one the bar and the page laid each other out again
                // and again, the app never idle (run 21 on the Mac: two ways
                // in the bar stalled, out of it none did).
                // A frame standing up has it under the work's card (`sideLines`).
                if onSide, !model.isPortrait, offset == 0, undelivered == nil {
                    TimelineView(.everyMinute) { _ in scheduleOnBar }
                        .padding(.leading, Theme.gutter)
                        .padding(.top, Self.sideLineTop)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .ignoresSafeArea(edges: .top)
                        .allowsHitTesting(player?.hold != nil)
                }
            }
            .onGeometryChange(for: CGSize.self) { proxy in
                CGSize(
                    width: proxy.size.width,
                    height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
                )
            } action: { room in
                guard abs(room.width - sideRoom.width) > 0.5 || abs(room.height - sideRoom.height) > 0.5,
                      sideRoomSettle.allows()
                else { return }
                sideRoom = room
            }
            .toolbar {
                // All three on the right, sending a single photo first
                // (Mateusz 2026-11-25: "Ustawienia i trybik - na prawą
                // stronę. Wysyłka pojedynczych - obok nich, jako pierwsze").
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        showingSend = true
                    } label: {
                        // The icon as it was (Mateusz 2026-11-25).
                        Image(systemName: "square.and.arrow.up")
                            .font(.headline)
                            .offset(y: -1)
                            .frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("Wyślij zdjęcie na ramkę")
                    // The frame's state and settings, once a tab of their own
                    // (Mateusz 2026-11-23: "przekierowanie do karty Ramka").
                    Button {
                        path.append(FrameSettingsRoute())
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.headline)
                            .frame(width: 34, height: 34)
                    }
                    .accessibilityLabel("Stan i ustawienia ramki")
                    // Konfiguracja (a household member's "Mój dostęp") right
                    // beside it, as a page (Mateusz 2026-11-23).
                    Button {
                        path.append(ConfigurationRoute())
                    } label: {
                        Image(systemName: model.isOwner ? "gearshape" : "person.crop.circle")
                            .font(.headline)
                            .frame(width: 34, height: 34)
                    }
                    .accessibilityLabel(model.isOwner ? "Konfiguracja" : "Mój dostęp")
                }
            }
            // The first launch's squares say it themselves.
            .serverLinkBadge(hidden: model.player == nil && model.remembered == nil, stale: stale)
            .toolbarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                ItemDetailView(itemID: id)
            }
            .navigationDestination(for: DailyRoute.self) { route in
                DailyView(route: route)
            }
            .navigationDestination(for: FrameSettingsRoute.self) { _ in
                FrameTabView(embedded: true)
            }
            .navigationDestination(for: ExtraFrameRoute.self) { route in
                ExtraFramePage(id: route.id)
            }
            .navigationDestination(for: ConfigurationRoute.self) { _ in
                if model.isOwner { ConnectionSettingsView(embedded: true) } else { MyAccessView(embedded: true) }
            }
            .onChange(of: model.frameSettingsOpened) {
                path = NavigationPath()
                path.append(FrameSettingsRoute())
            }
            .onAppear {
                // CI screenshots of the frame's pages.
                if RootView.Screen.frameScreens.contains(LaunchRoute.screen), path.isEmpty {
                    path.append(FrameSettingsRoute())
                }
            }
            // `-screen extra-frame -demoFrames YES`: a further frame's page
            // (`extra-inks`: its inks' measuring over it).
            .onChange(of: model.extraFrames.first?.id, initial: true) { _, id in
                if let id, ["extra-frame", "extra-inks"].contains(LaunchRoute.screen), path.isEmpty {
                    path.append(ExtraFrameRoute(id: id))
                }
            }
            // `-screen access -demoRole member`: "Mój dostęp" (who it is
            // comes a moment after the start).
            .onChange(of: model.isOwner, initial: true) { _, owner in
                if !owner, LaunchRoute.screen == "access", path.isEmpty { path.append(ConfigurationRoute()) }
            }
            .sheet(isPresented: $showingSend) {
                SendSheet()
            }
            .fullScreenCover(isPresented: $cropping) {
                if let id = selectedID {
                    CropScreen(
                        itemID: id, preview: heroRef,
                        aspectRatio: model.isPortrait ? 9.0 / 16.0 : 16.0 / 9.0,
                        placeholder: selectedItem?.placeholderColor ?? browsed?.summary.placeholderColor ?? Theme.mat,
                        onFrame: offset == 0,
                        draft: $draft, save: saveCrop, home: cropHome.frame, previewLoaded: loadedHero,
                        onOpen: { cropAway = true }, onClose: { cropping = false }, homeGrow: cropGrow
                    )
                    .standsUpright()
                }
            }
            .onChange(of: canCrop) { _, can in
                // CI screenshots: `-screen crop` opens the crop screen.
                guard LaunchRoute.screen == "crop", !routed, can else { return }
                routed = true
                cropping = true
            }
            .onChange(of: item?.id) { _, id in
                // The picture sent has arrived: back to "on the frame now".
                if browsed?.summary.id == id { browsed = nil }
            }
            .onChange(of: inFlight) { _, flying in
                // Only the picture on the frame while another is on its way.
                if flying { withAnimation(.easeInOut(duration: 0.25)) { browsed = nil } }
            }
            .onChange(of: panelShows?.previewUrl, initial: true) {
                if let panelShows { frameShows = panelShows }
            }
            .onChange(of: redrawing, initial: true) { _, now in
                redrawFrom = now ? model.displayProgress?.fraction : nil
            }
            .task(id: inFlight ? current?.previewUrl : nil) { await loadSwap() }
            .task {
                // CI screenshots: `-screen swap` sends the next picture, so
                // the bar and the frame are caught on the way.
                guard LaunchRoute.screen == "swap", !routed else { return }
                routed = true
                for _ in 0 ..< 40 where upcoming.isEmpty {
                    try? await Task.sleep(for: .milliseconds(250))
                }
                try? await Task.sleep(for: .seconds(2))
                guard let next = upcoming.first?.id,
                      await model.present(itemID: next, offset: 1, framing: nil)
                else { return }
                await model.followPlayer()
            }
            .onChange(of: history.first?.id, initial: true) { _, first in
                // CI screenshots: `-screen history-back` starts at the picture before.
                guard LaunchRoute.screen == "history-back", !routed, let first else { return }
                routed = true
                if let previous = history.first, previous.id == first {
                    browsed = Browsed(summary: previous, offset: -1)
                }
            }
            .onChange(of: upcoming.first?.id, initial: true) { _, first in
                // CI screenshots: `-screen browse` starts at the next picture.
                guard LaunchRoute.screen == "browse", !routed, let first else { return }
                routed = true
                if let next = upcoming.first, next.id == first { browsed = Browsed(summary: next, offset: 1) }
            }
            .task(id: browsed?.summary.id) { await loadDetails() }
            .task(id: stale ? "" : draftKey) { await loadFraming() }
            // Once the picture looked at is in, and again with a new presentation.
            .task(id: heroReady && !stale ? draftKey : "") { await prefetchNeighbours() }
            .onAppear {
                guard !introChecked else { return }
                introChecked = true
                // CI screenshots go straight to the screen they show.
                if model.player == nil, model.remembered == nil, LaunchRoute.screen.isEmpty { intro = .waiting }
            }
            .onChange(of: loadedHero) { _, ref in
                if let ref { Task { await heroLoaded(ref) } }
            }
            .onChange(of: model.player == nil) { _, missing in
                // Nothing on the frame yet: no picture to wait for.
                if !missing, intro == .waiting, model.player?.current == nil { finishIntro() }
            }
        }
        .opensStudies(on: $path)
        .backToRoot { path = NavigationPath() }
    }

    /// The page's scroll view: the frame's picture on top (upright), then
    /// what it shows, the notes, the work's card and the strips.
    private func scroller(withHero: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if withHero { hero }
                belowHero
            }
            .pageWidth()
            // On its side the frame's picture lies at the left (`body`).
            .padding(.leading, withHero ? Theme.gutter : Theme.gutter + sideHeroWidth + Self.sideGap)
            .padding(.trailing, withHero ? Theme.gutter : Self.sideTrailing)
            .padding(.top, 4)
            // On its side, under the buttons' line and above the tab bar
            // (`sideTop`).
            .padding(.top, withHero ? 0 : max(Self.sideContentTop - sideTop, 0))
            .padding(.bottom, withHero ? 40 : 100)
            .animation(.easeInOut, value: model.displayProgress == nil)
            .animation(.easeInOut(duration: 0.4), value: model.player == nil)
        }
        // On its side the cards reach past the safe area at the right, as
        // far as the island lets them (`sideTrailing`).
        .ignoresSafeArea(.container, edges: withHero ? [] : .trailing)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, top in
            guard abs(top - sideTop) > 0.5, sideTopSettle.allows() else { return }
            sideTop = top
            GalleryLog.note("ramka: top inset \(top), on its side \(onSide)")
        }
        .refreshable { await Task { await model.refreshAll() }.value }
        // CI screenshots: `-screen history` shows "Ostatnio na ramce",
        // `-screen frames -demoFrames YES` the further frames' blocks.
        .defaultScrollAnchor(["history", "frames"].contains(LaunchRoute.screen) ? .bottom : .top)
        .scrollPosition($scroll)
        // Teraz tapped again in the tab bar: back to the picture on
        // the frame, at the top, like the "Teraz" button.
        .onChange(of: model.nowTabTapped) {
            withAnimation(.easeInOut(duration: 0.25)) {
                browsed = nil
                scroll.scrollTo(edge: .top)
            }
        }
    }

    /// Everything under the frame's picture.
    @ViewBuilder
    private var belowHero: some View {
        if intro == .waiting, model.player == nil, !connectionFailed {
            Greeting()
                .transition(.opacity)
        }
        if let progress = model.displayProgress {
            DisplayProgressBar(progress: progress, picture: onTheWayPicture(progress),
                               title: onTheWayTitle(progress))
                .frame(maxWidth: model.isPortrait ? 420 : .infinity)
                .frame(maxWidth: .infinity)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
        if !inFlight {
            if !onSide {
                controls
            } else if buttonsShown {
                sideButtons
            }
        }
        if !onSide { aboutTheFrame }
        if let shownItem {
            ArtworkInfo(
                item: shownItem, polish: offset == 0 ? textShowing?.polish : nil,
                open: { path.append(shownItem.id) }
            )
                .id(shownItem.id)
        } else if offset == 0, let current = textShowing {
            Card {
                Text(bound: current.title.isEmpty ? "Bez tytułu" : current.title)
                    .font(.serif(26, weight: .semibold))
                if !current.description.isEmpty {
                    Text(bound: current.description).foregroundStyle(Theme.inkSoft)
                }
            }
        }
        if onSide {
            if !inFlight { sideLines }
            aboutTheFrame
        }
        if !upcoming.isEmpty {
            QueueRow(
                items: upcoming, queued: Set(player?.queued ?? []),
                open: { path.append($0) }
            )
        }
        // The further frames, each in a block of its own under the main
        // frame's line (Mateusz 2026-12-20).
        ForEach(model.extraFrames) { frame in
            ExtraFrameBlock(view: frame)
        }
        if !history.isEmpty {
            Strip(title: "Ostatnio na ramce", items: history, marks: player?.historyMarks ?? [:])
        }
    }

    /// What is still on the frame and why (a picture sent not there yet),
    /// the frame asleep, a mode on its way. On its side under the work's
    /// card (Mateusz 2026-12-03 21:36: "Informacje o trybie oszczędnym
    /// dajmy niżej"; 22:53: "zaznaczone informacje przesuń pod białą
    /// kartkę").
    @ViewBuilder
    private var aboutTheFrame: some View {
        if !inFlight, let onFrame = undelivered?.onFrame {
            OnFrameNote(showing: onFrame)
                .transition(.opacity)
        }
        frameNotes
    }

    /// The frame asleep (the economy mode's wait, "Głęboki sen", off) and
    /// a mode still on its way to it.
    @ViewBuilder
    private var frameNotes: some View {
        if offset == 0, undelivered == nil, let device = model.status?.device,
           device.powerState == "deep_sleep" {
            FrameAsleepNote(
                off: device.switchedOff == true,
                // Asleep for the economy mode, not "Głęboki sen" or unplugged.
                economy: model.settings?.isEconomy == true && device.restUntil == nil
                    && device.wifiLost != true
            )
                .transition(.opacity)
        }
        if offset == 0, let device = model.status?.device, let pending = modePendingText(device) {
            NoticeRow(icon: "clock.arrow.circlepath", color: Theme.inkSoft, text: pending)
        }
    }

    /// The phone on its side (`Turning.everywhere`).
    private var onSide: Bool { vertical == .compact }

    /// Between the frame's picture and the rest, on its side.
    private static let sideGap: CGFloat = 24
    /// On its side, the cards' right edge from the screen's: past the safe
    /// area, clear of the island when it is on that side (it reaches some
    /// 48 points in), so the work's card is wider (Mateusz 2026-12-03
    /// 21:36: "biały blok zwiększmy jego szerokość").
    private static let sideTrailing: CGFloat = 54
    /// How much of the width a frame lying down takes on its side: a half,
    /// the work's card the more (it was 0.55 until 1.145.522).
    private static let sideHeroShare: CGFloat = 0.5
    /// On its side, from the screen's top: "Następna zmiana" on the
    /// buttons' line (centred about 46 points down), the cards under it.
    private static let sideLineTop: CGFloat = 38
    private static let sideContentTop: CGFloat = 76
    /// What the bars take of the whole height on its side, and a margin:
    /// the picture is no taller than the room between them.
    private static let sideBars: CGFloat = 155
    /// A frame standing up, on its side: in the middle of the screen's
    /// whole height, 38 points from its top and its foot, at the left,
    /// where neither the bar's buttons (at the right) nor the tab bar (in
    /// the middle, from some 300 points on the 18 Pro Max) are (Mateusz
    /// 2026-12-03 22:53: "zwiększ wizualizacje ramki"; it was as tall as
    /// the room between the bars, 298 points, now 364). "Następna zmiana"
    /// goes under the work's card with the other words about the frame
    /// ("zaznaczone informacje przesuń pod białą kartkę"): over the picture
    /// it took its room, beside it the cards scrolled through it (runs
    /// 44–45).
    private static let sideStandingTop: CGFloat = 38
    private static let sideStandingMargins: CGFloat = 2 * sideStandingTop

    /// The frame's picture on its side: a frame lying down takes about half
    /// the width, one standing up as tall as the room; either is no taller
    /// than the room between the bars. Of the whole height, not the room the
    /// bars leave at the moment, so it never changes with them.
    private var sideHeroWidth: CGFloat {
        if model.isPortrait {
            let tall = max(sideRoom.height - Self.sideStandingMargins, 120)
            return min(tall * 9 / 16, sideRoom.width * 0.4)
        }
        let tall = max(sideRoom.height - Self.sideBars, 120)
        return min(sideRoom.width * Self.sideHeroShare, tall * 16 / 9)
    }

    // MARK: Hero

    private var heroRef: ImageRef? {
        if let id = selectedID, let trial = draft.trial, draft.key == draftKey {
            return .framePreview(id, settings: model.settings, framing: trial)  // the mat with the new window
        }
        // With the settings in the address, a new presentation redraws the
        // pictures still to come instead of showing the ones cached before.
        if offset != 0, let browsed {
            return .framePreview(browsed.summary.id, settings: model.settings, framing: applied[draftKey])
        }
        if let showing = heroShowing { return .path(showing.previewUrl) }
        return nil
    }

    /// The new picture painted over the old one in watercolour while the
    /// panel draws it, whole by the end. Until then the old one stays, as
    /// on the frame. Once done, whole until the hero itself has the new
    /// picture, so the old one never shows again for a moment.
    private var swapOverlay: FrameDevelop? {
        guard offset == 0, let current else { return nil }
        let image = swapImage?.url == current.previewUrl ? swapImage?.image : nil
        guard let image else { return nil }
        if let progress = redrawProgress, current.previewUrl != heroShowing?.previewUrl {
            return FrameDevelop(image: image, progress: progress, reduceMotion: reduceMotion)
        }
        if !inFlight, loadedHero != heroRef {
            return FrameDevelop(image: image, progress: 1, reduceMotion: reduceMotion)
        }
        return nil
    }

    /// The bar's thumbnail of the picture on its way: the work's own, or
    /// for a run the server names no work for, the frame's preview of it.
    private func onTheWayPicture(_ progress: DisplayProgress) -> ImageRef? {
        if let id = progress.itemId { return .thumb(id) }
        guard progress.active, let current else { return nil }
        return .path(current.previewUrl)
    }

    /// The bar's title, as the card below says it (Polish when written),
    /// when the picture on its way is the one "Teraz" knows.
    private func onTheWayTitle(_ progress: DisplayProgress) -> String? {
        guard let current, let item = current.item, progress.itemId == nil || progress.itemId == item.id
        else { return nil }
        if let polish = current.polish?.title.trimmingCharacters(in: .whitespaces), !polish.isEmpty {
            return polish
        }
        return item.displayTitle
    }

    /// The server is still making the preview, or it is on its way.
    private var heroLoading: Bool { heroRef != nil && loadedHero != heroRef }
    private var heroReady: Bool { heroRef != nil && loadedHero == heroRef }

    /// The crop of the picture shown is loaded, and so is its preview.
    private var canCrop: Bool {
        selectedID != nil && draft.key == draftKey && draft.view?.windows.isEmpty == false
            && heroRef != nil && loadedHero == heroRef && !inFlight
    }

    private var hero: some View {
        let aspect: CGFloat = model.isPortrait ? 9.0 / 16.0 : 16.0 / 9.0
        return FramedArtwork(
                ref: heroRef, aspectRatio: aspect,
                placeholder: shownItem?.placeholderColor ?? browsed?.summary.placeholderColor ?? Theme.mat,
                shadow: false,
                // The last launch's picture to the fresh one; a swap ends on
                // its own picture instead.
                crossfade: swapImage?.url != current?.previewUrl
            ) {
                if let swapOverlay {
                    // The bar is asked once a second: glide between answers.
                    swapOverlay.animation(.linear(duration: 1), value: swapOverlay.progress)
                }
                if let intro {
                    ZStack {
                        Theme.matWhite
                        if intro == .waiting {
                            IntroSquares(failed: connectionFailed) { await model.refreshAll() }
                                .transition(.opacity)
                        } else if let introPlan {
                            FrameSwap(plan: introPlan, progress: introProgress)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .environment(\.artImageLoaded) { ref in
                guard ref == heroRef else { return }
                withAnimation(.easeOut(duration: 0.3)) { loadedHero = ref }
            }
            .frameShadow()
            // Under the crop screen's frame while it is open: that one flies.
            .opacity(cropping && cropAway ? 0 : 1)
            // Tap or hold (the phone taps closer and closer), like the picture on the card.
            .picturePress(enabled: canCrop && !sending && !stale) { held in
                cropGrow = held ? PressHold.pictureGrow : 1
                CropScreen.present {
                    cropAway = false
                    cropping = true
                }
            }
            // Cropping's frame comes out of it and goes back onto it. Out here,
            // so the place is the preview's own, not grown by the press.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cropHome.frame = $0 }
            .accessibilityAddTraits(canCrop ? .isButton : [])
            .accessibilityHint(Text(canCrop ? "Otwiera kadrowanie na całym ekranie" : ""))
            .accessibilityValue(Text(bound: redrawing ? "Ramka zmienia obraz" : ""))
            // A fresh picture for each one browsed to; the one on the frame
            // keeps its view, so the swap ends without a blink.
            .id(offset == 0 ? "now" : selectedID ?? "")
            .overlay {
                if heroRef == nil, model.connection == .unknown, intro == nil {
                    ProgressView()
                }
            }
            .overlay {
                // Servers that report no progress: a spinner instead of the bar.
                if intro != nil {
                    EmptyView()
                } else if model.displayProgress == nil, offset == 0, model.working || player?.busy == true {
                    LoadingBadge(text: "Przygotowuję obraz…")
                } else if heroLoading {
                    LoadingBadge(text: "Wczytuję podgląd…")
                }
            }
            .frame(maxWidth: model.isPortrait ? 290 : .infinity)
            .offset(x: swipe)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .simultaneousGesture(browseSwipe, including: canBrowse ? .all : .subviews)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: browse(1)
                case .decrement: browse(-1)
                @unknown default: break
                }
            }
            .animation(.easeInOut, value: model.working)
    }

    // MARK: Browsing by swipe

    /// Nothing to browse while a picture is on its way, before the server
    /// answers, or in the first launch's squares.
    private var canBrowse: Bool { !inFlight && !stale && intro == nil && !cropping }

    /// There is a picture one place back (−1) or ahead (+1).
    private func canGo(_ direction: Int) -> Bool {
        let target = offset + direction
        return target == 0 || summary(at: target) != nil
    }

    /// Browse one picture back (−1) or ahead (+1); nothing is sent.
    private func browse(_ direction: Int) {
        guard canBrowse, canGo(direction) else { return }
        let target = offset + direction
        browsed = target == 0 ? nil : summary(at: target).map { Browsed(summary: $0, offset: target) }
    }

    /// The picture follows the finger sideways; let go far enough (or
    /// flicked), it goes off that side and the next one comes in from the
    /// other: to the left is ahead, to the right is back, as pages turn.
    /// Where there is nothing more, it only gives a little. A finger that
    /// moves up or down first scrolls the page as before.
    private var browseSwipe: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let dx = value.translation.width, dy = value.translation.height
                if swipeAxis == nil { swipeAxis = abs(dx) > abs(dy) ? .horizontal : .vertical }
                guard swipeAxis == .horizontal else { return }
                swipe = canGo(dx < 0 ? 1 : -1) ? dx : dx / 4
            }
            .onEnded { value in
                defer { swipeAxis = nil }
                guard swipeAxis == .horizontal else { return }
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

    // MARK: Controls

    /// Under the picture: on the frame, only when it changes next; browsed
    /// to, where it is in the queue (the next one also says when, on the
    /// same line), with "Teraz" back to it and "Pokaż na ramce". A picture that did
    /// not reach the frame says why and what can be done.
    private var controls: some View {
        VStack(spacing: 12) {
            controlLines
            controlButtons
            waitingSchedule
        }
        .frame(maxWidth: .infinity)
        .padding(.top, -12)  // the caption close under the frame
        .sensoryFeedback(.impact(weight: .medium), trigger: sending) { _, now in now }
    }

    /// On its side the buttons stay over the work's card, what is said
    /// about the frame goes under it (Mateusz 2026-12-03 22:53, the frame
    /// standing up: "zaznaczone informacje przesuń pod białą kartkę").
    private var sideButtons: some View {
        VStack(spacing: 12) { controlButtons }
            .frame(maxWidth: .infinity)
            .sensoryFeedback(.impact(weight: .medium), trigger: sending) { _, now in now }
    }

    private var sideLines: some View {
        VStack(spacing: 12) {
            controlLines
            waitingSchedule
        }
        .frame(maxWidth: .infinity)
    }

    /// Some button under the picture: browsing ("Pomiń", "Teraz"), or
    /// "Pokaż na ramce" and the like.
    private var buttonsShown: Bool {
        offset != 0 || undelivered != nil && !asleep || primaryEnabled || sending
    }

    /// Where the frame is, when it changes, why a picture did not get there.
    private var controlLines: some View {
        // Every minute: the countdown to the frame's next wake.
        TimelineView(.everyMinute) { _ in
            VStack(spacing: 3) {
                if let placeLine {
                    let place = Text(bound: placeLine).fontWeight(.semibold).foregroundStyle(Theme.vermilion)
                    let when = Text(bound: nextChange.map { " · \($0)" } ?? "").foregroundStyle(Theme.inkSoft)
                    let shown = browsedMark.map { Text(" · ").foregroundStyle(Theme.inkSoft) + $0 } ?? Text("")
                    Text("\(place)\(when)\(shown)")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                }
                if let undelivered {
                    Text(bound: undelivered.explanation)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                        .multilineTextAlignment(.center)
                } else if offset == 0, !onSide || model.isPortrait {
                    // On its side, the frame lying, on the buttons' line.
                    schedule
                } else if offset == 0, let wakeLine {
                    // The frame's alarm stays here, under the picture's caption.
                    Text(bound: wakeLine)
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSoft)
                        .multilineTextAlignment(.center)
                }
            }
            .contentTransition(.opacity)
        }
    }

    @ViewBuilder
    private var controlButtons: some View {
        if offset != 0 {
            // With "Pomiń" too: titles where the row has room, else
            // "Pomiń" and then "Teraz" lose theirs.
            ViewThatFits(in: .horizontal) {
                buttonRow(titles: 2)
                buttonRow(titles: 1)
                buttonRow(titles: 0)
            }
            .frame(maxWidth: model.isPortrait ? 420 : .infinity)
            .transition(.opacity)
        } else if undelivered != nil && !asleep || primaryEnabled || sending {
            Button {
                Task { await primaryAction() }
            } label: {
                HStack(spacing: 10) {
                    if sending { ProgressView().tint(Theme.paper) }
                    Text(bound: primaryTitle)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!primaryEnabled || sending)
            .opacity(primaryEnabled || sending ? 1 : 0.45)
            .frame(maxWidth: model.isPortrait ? 420 : .infinity)
            .transition(.opacity)
        }
    }

    /// A picture waiting for the frame is the next change itself: no
    /// "Następna zmiana" under it, only a pin that can be undone.
    @ViewBuilder
    private var waitingSchedule: some View {
        if let undelivered, !undelivered.isWaiting || player?.hold != nil {
            schedule
        }
    }

    /// `schedule` on the buttons' line, on its side: one line at its own
    /// width: squeezed by the bar, two lines broke inside a word ("Nastę /
    /// pna…").
    private var scheduleOnBar: some View {
        HStack(spacing: 8) {
            Text(bound: scheduleLine)
            if player?.hold != nil {
                Button("Odepnij") { Task { await model.releaseHold() } }
                    .fontWeight(.semibold)
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.inkSoft)
        .lineLimit(1)
        .fixedSize()
    }

    /// When the frame changes next, or how long the picture is pinned.
    private var schedule: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(bound: scheduleLine)
                if player?.hold != nil {
                    Button("Odepnij") { Task { await model.releaseHold() } }
                        .fontWeight(.semibold)
                }
            }
            if let wakeLine {
                Text(bound: wakeLine)
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.inkSoft)
    }

    /// "Teraz", "Pomiń" (for a picture in the queue) and "Pokaż na ramce";
    /// `titles` of the first two keep their title, the rest only the icon.
    private func buttonRow(titles: Int) -> some View {
        HStack(spacing: 12) {
            backToNow(iconOnly: titles < 1)
            if canSkip {
                skipButton(iconOnly: titles < 2)
            }
            Button {
                Task { await primaryAction() }
            } label: {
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
            .disabled(!primaryEnabled || sending)
            .opacity(primaryEnabled || sending ? 1 : 0.45)
        }
    }

    /// Back to the picture on the frame from wherever the arrows went.
    private func backToNow(iconOnly: Bool) -> some View {
        Button {
            withAnimation(.easeInOut(duration: 0.25)) { browsed = nil }
        } label: {
            Label("Teraz", systemImage: offset > 0 ? "arrow.uturn.left" : "arrow.uturn.right")
        }
        .buttonStyle(ActionButtonStyle(wide: false, iconOnly: iconOnly))
        .disabled(sending)
        .accessibilityLabel("Wróć do obrazu na ramce")
        .transition(.opacity)
    }

    /// A picture waiting in the queue can be skipped, unless it is the
    /// only one (it would come straight back).
    private var canSkip: Bool {
        guard offset > 0, let id = browsed?.summary.id else { return false }
        return model.isQueued(id) || upcoming.count > 1
    }

    /// "Pomiń": the picture browsed to leaves the queue for this round; the
    /// one after it takes its place here.
    private func skipButton(iconOnly: Bool) -> some View {
        Button {
            Task { await skip() }
        } label: {
            Label("Pomiń", systemImage: "forward.end")
        }
        .buttonStyle(ActionButtonStyle(wide: false, iconOnly: iconOnly))
        .disabled(sending)
        .accessibilityLabel("Pomiń ten obraz w kolejce")
        .transition(.opacity)
    }

    private func skip() async {
        guard let browsed else { return }
        let place = offset
        guard await model.skip(browsed.summary) else { return }
        withAnimation(.easeInOut(duration: 0.25)) {
            self.browsed = summary(at: place).map { Browsed(summary: $0, offset: place) }
        }
    }

    private var canSend: Bool {
        guard selectedID != nil, !model.working else { return false }
        return offset != 0 || draft.change != nil && draft.key == draftKey
    }

    /// Not on the panel and nothing else to send: send it again, or wake
    /// the frame it waits for (not in deep sleep: Wake-on-LAN cannot reach it).
    private var retry: Bool { !canSend && undelivered?.isFailed == true }
    private var wakeUp: Bool { !canSend && undelivered?.isWaiting == true && !asleep }
    /// Waiting for the frame's own alarm or its button (asleep without the
    /// Wi-Fi): no signal from the app can bring it sooner.
    private var asleep: Bool {
        undelivered?.isWaiting == true && (undelivered?.asleepUntil != nil || undelivered?.deepSleep == true)
    }

    private var primaryEnabled: Bool { (canSend || retry || wakeUp) && !model.working }

    private var primaryTitle: String {
        if canSend || sending { return "Pokaż na ramce" }
        if retry { return "Wyślij ponownie" }
        if wakeUp { return "Obudź ramkę" }
        if let undelivered { return undelivered.isWaiting ? "Czeka na ramkę" : "Wysyłam…" }
        return "Jest na ramce"
    }

    private func primaryAction() async {
        if canSend {
            await send()
        } else if retry {
            await model.pushAgain()
        } else if wakeUp {
            await model.wake()
            // Once awake, the waiting picture goes out on its own.
            model.trackProgress(expectingStart: true)
            await model.refreshPlayer()
        }
    }

    /// Where the picture browsed to is; nil for the one on the frame.
    private var placeLine: String? {
        switch offset {
        case 0: undelivered?.headline
        case -1: "Poprzednio na ramce"
        case ..<0: "Wcześniej na ramce"
        case 1: "Następny w kolejce" + addedLine
        default: "W kolejce, za \(offset) \(Names.changes(offset))" + addedLine
        }
    }

    /// When the next one in the queue goes on the frame; for a picture
    /// waiting for the frame's alarm, how long until it rings.
    private var nextChange: String? {
        if offset == 0, let undelivered, undelivered.missedWakeAt == nil {
            return When.countdown(undelivered.asleepUntilAt)
        }
        guard offset == 1, let player = player else { return nil }
        if let hold = player.hold {
            return hold.forever ? "po odpięciu" : When.schedule(hold.until)
        }
        return When.schedule(player.nextChangeAt)
    }

    /// For a picture back in the history: who put it on the frame, and when.
    private var browsedMark: Text? {
        guard offset < 0, let id = browsed?.summary.id, let mark = player?.historyMarks?[id],
              let when = When.past(mark.at)
        else { return nil }
        return ShownMarkLabel.text(mark: mark, when: when)
    }

    private var addedLine: String {
        guard let id = browsed?.summary.id, model.isQueued(id) else { return "" }
        return " · dodany przez Ciebie"
    }

    private var scheduleLine: String {
        guard let player = player else { return " " }
        if let hold = player.hold {
            if hold.forever { return "Przypięty na stałe" }
            if let until = When.schedule(hold.until) { return "Przypięty do: \(until)" }
        }
        if let next = When.schedule(player.nextChangeAt) {
            // Economy: the frame sleeps until then, so how long it is matters.
            let countdown = model.settings?.isEconomy == true && undelivered == nil
                ? When.countdown(player.nextChangeAt).map { " · \($0)" } ?? "" : ""
            return "Następna zmiana: \(next)\(countdown)"
        }
        return " "
    }

    /// The frame's alarm when it sleeps with the Wi-Fi off and wakes before
    /// the next change (a check between changes, "Sprawdzenia"): the
    /// "Ramka śpi" card below no longer says when.
    private var wakeLine: String? {
        guard offset == 0, undelivered?.isWaiting != true,  // its line above says when
              let device = model.status?.device, device.powerState == "deep_sleep",
              let wake = When.date(device.wakeAt), let at = When.schedule(device.wakeAt)
        else { return nil }
        if player?.hold == nil, let next = When.date(player?.nextChangeAt),
           wake.timeIntervalSince(next) > -60 {
            return nil  // it wakes for the change itself
        }
        let countdown = When.countdown(device.wakeAt).map { " · \($0)" } ?? ""
        return "Pobudka ramki: \(at)\(countdown)"
    }

    // MARK: Loading and sending

    /// The previews one back and one ahead, so the server makes them while
    /// this one is looked at and the arrows show them at once. Only after
    /// the one looked at: it goes first.
    private func prefetchNeighbours() async {
        guard heroReady else { return }
        for target in [offset + 1, offset - 1] where target != 0 {
            guard let id = summary(at: target)?.id,
                  let request = model.backend.request(for: .framePreview(id, settings: model.settings))
            else { continue }
            // As FramedArtwork loads it.
            _ = try? await ImageLoader.shared.image(for: request, maxPixel: 1600, priority: .high)
        }
    }

    /// The picture on its way, ahead of the redraw: as the hero loads it.
    private func loadSwap() async {
        guard inFlight, let url = current?.previewUrl, swapImage?.url != url,
              let request = model.backend.request(for: .path(url)),
              let image = try? await ImageLoader.shared.image(for: request, maxPixel: 1600, priority: .high),
              !Task.isCancelled
        else { return }
        swapImage = (url, image)
    }

    /// The first launch's picture appears as the e-paper draws it.
    static let swapStyle = SwapStyle.raster

    private var connectionFailed: Bool {
        if case .failed = model.connection { return true }
        return false
    }

    /// The picture on the frame is in: kept for the next launch, and on a
    /// first launch drawn in as the e-paper draws it.
    private func heroLoaded(_ ref: ImageRef) async {
        guard ref == heroRef, offset == 0, case let .path(url) = ref, let fresh = model.player,
              url == fresh.current?.previewUrl
        else { return }
        var image: UIImage?
        if let request = model.backend.request(for: ref) {
            image = await ImageLoader.shared.cached(for: request, maxPixel: NowCache.maxPixel)
        }
        if let image { model.rememberNow(image: image) }
        guard intro == .waiting else { return }
        guard let image, !reduceMotion,
              let plan = SwapPlan(image: image, portrait: model.isPortrait, style: Self.swapStyle)
        else { return finishIntro() }
        introPlan = plan
        introProgress = 0
        withAnimation(.easeOut(duration: 0.3)) { intro = .revealing }
        // In place at 0 first, so the raster has somewhere to move from.
        try? await Task.sleep(for: .milliseconds(60))
        withAnimation(.easeInOut(duration: 2.2)) { introProgress = 1 }
        try? await Task.sleep(for: .seconds(2.3))
        finishIntro()
    }

    /// The raster at its end is the picture itself, so it can fade away.
    private func finishIntro() {
        withAnimation(.easeOut(duration: 0.4)) { intro = nil }
    }

    private func loadDetails() async {
        guard let id = browsed?.summary.id, details[id] == nil else { return }
        if let loaded = try? await model.backend.item(id: id) { details[id] = loaded }
    }

    /// The crop of the picture browsed to, as the server has it.
    private func loadFraming() async {
        let key = draftKey
        draft = FramingDraft(key: "")
        guard !stale, let id = selectedID else { return }
        let orientation = model.settings?.orientation ?? "landscape"
        guard let loaded = await FramingDraft.load(model.backend, itemID: id, orientation: orientation, key: key),
              key == draftKey
        else { return }
        draft = loaded
    }

    /// "Zapisz kadr" on the crop screen: the picture on the frame now is
    /// redrawn with it there, one browsed to keeps it for when it is shown.
    private func saveCrop() async -> Bool {
        guard let id = selectedID, draft.key == draftKey, let change = draft.change else { return true }
        let key = draft.key
        let onFrame = offset == 0
        do {
            let saved = try await model.applyFraming(itemID: id, change)
            if key == draft.key {
                draft = FramingDraft(saved: saved, key: key)
                applied[key] = draft.savedCrops
            }
        } catch {
            model.show(error)
            return false
        }
        if onFrame {
            Task { await model.followPlayer() }  // the bar under the picture shows the redraw
        } else {
            model.notices.done("Zapisano kadr")
        }
        return true
    }

    private func send() async {
        guard let id = selectedID else { return }
        sending = true
        defer { sending = false }
        let change = draft.key == draftKey ? draft.change : nil
        guard await model.present(itemID: id, offset: offset, framing: change) else { return }
        await model.followPlayer()
        if browsed?.summary.id == player?.current?.item?.id { browsed = nil }
        if change != nil {
            draft = FramingDraft()
            await loadFraming()  // as saved now
        }
    }
}

/// What the frame still shows while the picture above did not reach it.
/// Where the frame's preview lies on the screen (`NowView.cropHome`).
@MainActor
final class CropHome {
    var frame: CGRect?
}

struct OnFrameNote: View {
    let showing: NowShowing

    var body: some View {
        Card(padding: 14) {
            HStack(spacing: 14) {
                ArtImage(
                    ref: .path(showing.previewUrl),
                    placeholder: showing.item?.placeholderColor ?? Theme.mat,
                    maxPixel: 300
                )
                .frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Eyebrow("Na ramce nadal")
                    Text(bound: showing.title.isEmpty ? "Bez tytułu" : showing.title)
                        .font(.serif(17, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                    if let artist = showing.item?.artist, !artist.isEmpty {
                        Text(bound: Names.artist(artist))
                            .font(.subheadline)
                            .foregroundStyle(Theme.inkSoft)
                            .lineLimit(1)
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The frame sleeps with its Wi-Fi off: nothing sent reaches it before its
/// alarm, unless its button wakes it. When the alarm rings is in the lines
/// above ("Następna zmiana", "Pobudka ramki").
struct FrameAsleepNote: View {
    /// Switched off from the app ("Wyłącz ramkę"): no alarm, only the button.
    var off = false
    /// Asleep between the economy mode's wakes.
    var economy = false

    var body: some View {
        Card(padding: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: off ? "power" : "moon.zzz")
                    .font(.title2)
                    .foregroundStyle(Theme.inkSoft)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow(off ? "Ramka wyłączona" : economy ? "Ramka w trybie oszczędnym" : "Ramka śpi")
                    Text(bound: off ? "Włączysz ją przyciskiem na ramce" : "Aby zmienić obraz wcześniej, naciśnij przycisk na ramce")
                        .font(.serif(17, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A spinner with a line of text, laid over the picture while it loads.
struct LoadingBadge: View {
    let text: String

    var body: some View {
        VStack(spacing: 10) {
            ProgressView().tint(.white)
            Text(bound: text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
        }
        .padding(18)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

/// A first launch: the app icon's squares at play in the empty frame while
/// the server is asked, or why nothing comes, with a way to try again.
struct IntroSquares: View {
    let failed: Bool
    let retry: () async -> Void
    @State private var retrying = false

    var body: some View {
        VStack(spacing: 8) {
            if failed && !retrying {
                Image(systemName: "wifi.exclamationmark")
                    .font(.title2)
                    .foregroundStyle(Theme.inkSoft)
                Text("Serwer nie odpowiada")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Button("Spróbuj ponownie") {
                    Task {
                        retrying = true
                        await retry()
                        retrying = false
                    }
                }
                .font(.footnote.weight(.semibold))
            } else {
                SquaresAnimation(inScreenMiddle: false, tapForNext: false)
                    .frame(width: 150, height: 86)
                Text(bound: "Łączę z ramką…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .multilineTextAlignment(.center)
        .padding(12)
    }
}

/// Under the empty frame on a first launch, by the time of day.
struct Greeting: View {
    var body: some View {
        let hour = Calendar.current.component(.hour, from: .now)
        VStack(spacing: 6) {
            Text(bound: (5 ..< 18).contains(hour) ? "Dzień dobry" : "Dobry wieczór")
                .font(.serif(22, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Text("Za chwilę zobaczysz, co wisi na ścianie.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
    }
}

/// Museum-label style description of the current picture, in Polish once
/// the work's Polish texts are written ("Polskie tytuły i opisy").
struct ArtworkInfo: View {
    @Environment(AppModel.self) private var model
    let item: Item
    /// As the player gave it for the picture on the frame; else asked for.
    var polish: PolishText?
    /// Opens the work's card: a tap on the title.
    var open: (() -> Void)?
    @State private var asked: PolishText?
    @State private var expanded = false
    @State private var favorite: Bool?
    /// The title held once: the museum's own shows until held again ("Tytuł w oryginale").
    @State private var peeking = false

    /// How much smaller than it is painted (`Paint.bar`) its bar of colours
    /// is here: 13 pt, under the 18 of the work's card (`Paint.shown`).
    static let slim: CGFloat = 0.5

    private var shown: PolishText? { asked ?? polish }
    private var title: String {
        nonEmpty(shown?.title) ?? (item.displayTitle.isEmpty ? "Bez tytułu" : item.displayTitle)
    }
    private var about: String { nonEmpty(shown?.full) ?? item.description }
    private var artistNote: String { nonEmpty(shown?.artistNote) ?? item.artistBio }
    private var date: String { nonEmpty(shown?.date) ?? item.dateText }

    var body: some View {
        Card(padding: 22) {
            // Museum, title and artist close together, as on the work's card.
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top) {
                    // The museum the work is in, as on the work's card
                    // (Mateusz 2026-11-04: not "Dzieło"); nothing while it
                    // is not known. A photo says what it is.
                    let eyebrow = item.kind == .artwork ? item.museumShown : Names.kind(item.kind)
                    if !eyebrow.isEmpty {
                        Eyebrow(eyebrow, color: Theme.vermilion)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                            .placePress(item.kind == .artwork ? item.heldAt : nil) {
                                model.searchPlace(item.heldAt ?? "", name: eyebrow)
                            }
                    }
                    Spacer(minLength: 12)
                    Button {
                        Task {
                            let new = !(favorite ?? item.favorite)
                            favorite = new
                            _ = await model.setFavorite(item.id, new)
                        }
                    } label: {
                        Image(systemName: (favorite ?? item.favorite) ? "heart.fill" : "heart")
                            .font(.title3)
                            .foregroundStyle((favorite ?? item.favorite) ? Theme.vermilion : Theme.inkSoft)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .accessibilityLabel("Ulubione")
                }
                // The title opens the work's card, like "Szczegóły" below; held,
                // it shows the museum's own until held again. The year on a
                // badge at its end; a photo's date is in its facts.
                let original = OriginalTitle.of(item.title, shown: title)
                TitleWithYear(
                    title: peeking ? original ?? title : title,
                    date: item.kind == .photo ? "" : date,
                    font: .serif(28, weight: .semibold)
                )
                    // A long title from the museum shows whole.
                    .lineLimit(peeking ? nil : 3)
                    .minimumScaleFactor(peeking ? 1 : 0.75)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: peeking)
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .titlePeek(enabled: original != nil, peeking: $peeking) { open?() }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(Text("Otwiera kartę dzieła"))
                if item.kind != .photo {
                    // Nationality and years right under the name (Mateusz 2026-11-04).
                    VStack(alignment: .leading, spacing: 0) {
                        if !item.artist.isEmpty {
                            // Their other works, on Discover's search.
                            // Not Text: it can cut a name short with "…" (NameText).
                            NameText(text: Names.artist(item.artist), size: 18)
                                .artistPress { model.artistSearch = item.artist }
                        }
                        if !artistNote.isEmpty {
                            Text(bound: artistNote).font(.subheadline).foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
            }
            // No medium here (Mateusz 2026-11-04): it is on the work's card.
            if item.kind == .photo {
                PhotoFacts(item: item)
            }
            // The work's colours, as on its card and in its technique,
            // only narrow (Mateusz 2026-11-12 13:46: „dodajmy jednak pasek
            // koloru w teraz - zróbmy wąski, może nie będzie źle…”; at 10:47
            // the thin flat strip went: „zupełnie z niego zrezygnujmy”).
            // A sculpture has none here either.
            if !item.colors.isEmpty, !PaintStyle.sculpted(item) {
                if let style = PaintStyle.of(item), !PaintedStrip.shares(item.colors).isEmpty {
                    PaintedStrip(swatches: item.colors, style: style, seed: Paint.seed(item.id), whole: true,
                                 relief: Paint.relief(item), slim: Self.slim, contour: ContourLine(item),
                                 gold: Gold.kind(medium: item.medium, style: style))
                        .padding(.vertical, 4)
                } else {
                    PaletteStrip(swatches: item.colors).padding(.vertical, 4)
                }
            }
            if !about.isEmpty {
                // The arrow sits right under the text: it opens and closes it.
                VStack(alignment: .leading, spacing: 2) {
                    // Not Text: it cut long notes short with "…" (ReadingText).
                    // Folded, it ends on the last full sentence that fits.
                    ReadingText(
                        text: about, size: 16, lineSpacing: 4, color: Theme.ink.opacity(0.88),
                        lines: expanded ? nil : 5
                    )
                    .id(expanded)
                    Button {
                        withAnimation(.easeInOut) { expanded.toggle() }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 32, height: 28, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(expanded ? "Zwiń" : "Czytaj więcej")
                }
            }
            // The museum is named above the title now: "Szczegóły" alone.
            HStack(alignment: .center, spacing: 12) {
                Spacer(minLength: 0)
                NavigationLink(value: item.id) {
                    HStack(spacing: 6) {
                        Text("Szczegóły").labelButtonType()
                        Image(systemName: "arrow.right").font(.caption.weight(.semibold))
                    }
                }
                .buttonStyle(ActionButtonStyle(prominent: true, wide: false, compact: true))
                .layoutPriority(1)
            }
        }
        .task(id: item.id) { await loadPolish() }
        // The card opened from here shows the work and its Polish texts at
        // once, as they are here, with no swap from the museum's.
        .onAppear { ItemPeeks.keep(item) }
        .onChange(of: shown, initial: true) { _, text in
            if let text { ItemPeeks.keep(text, for: item.id) }
        }
    }

    /// The work's Polish texts, when the player did not bring them: at once
    /// if written, else asked for ahead of the background and waited for a
    /// few times. Without a key or with the switch off: the museum's own.
    private func loadPolish() async {
        guard polish == nil, item.kind != .photo else { return }
        for attempt in 0 ..< 4 {
            guard let view = try? await model.backend.polish(itemID: item.id, wait: attempt == 0 ? 0 : 20),
                  !Task.isCancelled
            else { return }
            if let text = view.text {
                withAnimation(.easeInOut) { asked = text }
                return
            }
            if view.status != "waiting" { return }
        }
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }
}

/// Date, place and who added a family photo.
struct PhotoFacts: View {
    let item: Item
    @State private var place: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let taken = When.long(item.photo?.takenAt) ?? (item.dateText.isEmpty ? nil : item.dateText) {
                Label(taken, systemImage: "calendar")
            }
            if let place {
                Label(place, systemImage: "mappin.and.ellipse")
            }
            if let who = item.photo?.contributor ?? (item.artist.isEmpty ? nil : item.artist) {
                Label("Dodał(a): \(who)", systemImage: "person.crop.circle")
            }
            if let caption = item.photo?.caption, !caption.isEmpty, caption != item.displayTitle {
                Text("„\(caption)”").font(.serif(17)).italic()
            }
        }
        .font(.subheadline)
        .foregroundStyle(Theme.ink)
        .task(id: item.id) { await geocode() }
    }

    private func geocode() async {
        // The server's name for it first: the one the tiles and the frame show.
        if let named = item.photo?.place {
            place = named.isEmpty ? nil : named
            return
        }
        guard let lat = item.photo?.latitude, let lon = item.photo?.longitude else { return }
        let marks = try? await CLGeocoder().reverseGeocodeLocation(
            CLLocation(latitude: lat, longitude: lon), preferredLocale: Locale(identifier: "pl_PL")
        )
        if let mark = marks?.first {
            place = [mark.locality ?? mark.name, mark.country].compactMap { $0 }.joined(separator: ", ")
        }
    }
}

/// "Ostatnio na ramce": a row of the pictures as the frame showed them (its
/// shape, the way each is laid out on it; Mateusz 2026-12-18: "pokazuj
/// zarówno następne jak i poprzednie jako wizualizacje tego jak wyglądają
/// na ramce"). Held, a picture offers "Dodaj do kolejki", its own way on
/// the frame ("Tryb wyświetlania") and the work's options (`WorkMenu`).
struct Strip: View {
    @Environment(AppModel.self) private var model
    let title: String
    let items: [ItemSummary]
    /// Who put each picture on the frame, and when.
    var marks: [String: ShownMark] = [:]

    var body: some View {
        let tile = StripTile.size(model.settings)
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(items) { item in
                        NavigationLink(value: item.id) {
                            StripTile(item: item, tile: tile, marks: marks)
                        }
                        .buttonStyle(.plain)
                        // The card opened from here starts with this tile's
                        // (Polish) title.
                        .onAppear { ItemPeeks.remember(item, thumb: .thumb(item.id)) }
                        .contextMenu {
                            if !model.isGuest { FitMenu(item: item) }
                            WorkMenu(item: item)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollClipDisabled()
        }
    }
}

/// "Tryb wyświetlania" of a picture held on Teraz: its own way on the
/// frame, or as the settings say (`AppModel.setFit`).
struct FitMenu: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary

    var body: some View {
        Menu {
            choice("Jak w ustawieniach (\(FrameFit.name(settingsFit)))", nil)
            ForEach(FrameFit.options(for: item), id: \.self) { fit in
                choice(FrameFit.name(fit), fit)
            }
        } label: {
            Label("Tryb wyświetlania", systemImage: "rectangle.3.group")
            Text(bound: FrameFit.name(item.fit ?? settingsFit))
        }
    }

    /// The way chosen now with a tick, the others plain.
    private func choice(_ title: String, _ fit: String?) -> some View {
        Button {
            Task { await model.setFit(item, fit) }
        } label: {
            if item.fit == fit {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    private var settingsFit: String {
        (item.kind == .photo ? model.settings?.photo.fit : model.settings?.art.fit) ?? "fit"
    }
}

/// A picture of a row on Teraz as the frame shows it (`ImageRef.framePreview`:
/// the frame's shape, the work laid out its way, the mat, the description),
/// with its title, and whether it waits in the queue or who put it on the
/// frame.
struct StripTile: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    let tile: CGSize
    var queued: Set<String> = []
    var marks: [String: ShownMark] = [:]

    /// The frame's shape, upright or on its side: about as much room as the
    /// tiles before (120 × 92).
    static func size(_ settings: FrameSettings?) -> CGSize {
        settings?.orientation == "portrait" ? CGSize(width: 96, height: 170) : CGSize(width: 168, height: 94.5)
    }

    static let radius: CGFloat = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtImage(
                ref: .framePreview(item.id, settings: model.settings),
                placeholder: item.placeholderColor,
                maxPixel: 500
            )
                // Its own way on the frame changed (the hold's "Tryb
                // wyświetlania"): the same address, so the preview is had
                // anew only by a new view (Mateusz 2026-12-19: the old one
                // stayed).
                .id(item.fit ?? "")
                .frame(width: tile.width, height: tile.height)
                .clipShape(RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
                // The frame's edge, as round the frame on top of Teraz.
                .overlay {
                    RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
                        .strokeBorder(Theme.ink.opacity(0.12), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
            Text(bound: item.shownTitle)
                .font(.serif(13, weight: .medium))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .frame(width: tile.width, alignment: .leading)
            // In the queue: said under the title, as under the frame's
            // preview, not on the picture.
            if queued.contains(item.id) {
                Text(bound: "W kolejce")
                    .font(.caption2)
                    .foregroundStyle(Theme.vermilion)
                    .frame(width: tile.width, alignment: .leading)
            } else if let mark = marks[item.id], let when = When.past(mark.at) {
                ShownMarkLabel(mark: mark, when: when)
                    .font(.caption2)
                    .frame(width: tile.width, alignment: .leading)
            }
        }
    }
}

/// A clock for a picture the schedule put on the frame, a phone for one sent
/// from the app, and when.
struct ShownMarkLabel: View {
    let mark: ShownMark
    let when: String

    var body: some View {
        Self.text(mark: mark, when: when)
            .lineLimit(1)
            .accessibilityLabel("\(mark.fromSchedule ? "Z harmonogramu" : "Z aplikacji"), \(when)")
    }

    static func text(mark: ShownMark, when: String) -> Text {
        let icon = Text(Image(systemName: mark.fromSchedule ? "clock" : "iphone"))
            .foregroundStyle(mark.fromSchedule ? Theme.ink : Theme.vermilion)
        return Text("\(icon) \(Text(bound: when).foregroundStyle(Theme.inkSoft))")
    }
}

/// The frame's state and settings, pushed on "Ramka" (`FrameTabView`).
struct FrameSettingsRoute: Hashable {}
struct ConfigurationRoute: Hashable {}
