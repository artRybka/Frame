import SwiftUI

/// Launch arguments used by CI screenshots, e.g. `-demo YES -screen discover`,
/// plus `-fit description -mat black` to start the demo with that presentation.
enum LaunchRoute {
    static let screen = UserDefaults.standard.string(forKey: "screen") ?? ""
    /// `-screen playlist -playlist <id>`: that playlist, not the first.
    static let playlist: Int? = UserDefaults.standard.object(forKey: "playlist") == nil
        ? nil : UserDefaults.standard.integer(forKey: "playlist")
    static let fit = UserDefaults.standard.string(forKey: "fit")
    static let mat = UserDefaults.standard.string(forKey: "mat")
    /// "end", "author", "composition", "colour", "details", "size", "legacy",
    /// "sametime", "journey": a long page opens scrolled
    /// there ("journey-end": at that section's lower part); "studies":
    /// Discover at "Studia dzieł".
    static let scroll = UserDefaults.standard.string(forKey: "scroll")
    /// The composition's sheet opens with the picture itself under the
    /// marks, as after a tap; the image model's sheet stays the sketch
    /// alone, the marks never coming by themselves (CI screenshots of
    /// that state).
    static let compositionBare = UserDefaults.standard.bool(forKey: "compositionBare")
    /// `-chalkDemo lit|none` (CI screenshots a picture of the brighter chalk
    /// is put together from): "lit" draws the sheet's marks as on a screen
    /// with headroom (no shadow with the phone held still), "none" leaves
    /// them out.
    static let chalkDemo = UserDefaults.standard.string(forKey: "chalkDemo")
    /// `-chalkChosen 2`: the composition's sheet opens with that label
    /// tapped, its mark lit and the others stepped back (CI screenshots).
    static let chalkChosen: Int? = UserDefaults.standard.object(forKey: "chalkChosen") == nil
        ? nil : UserDefaults.standard.integer(forKey: "chalkChosen")
    /// `-sheetDrawn 0.5`: the composition's sheet stops that far into being
    /// drawn (0…1 of `SheetPlan.whole`; CI screenshots of it half made).
    static let sheetDrawn = UserDefaults.standard.object(forKey: "sheetDrawn") == nil
        ? nil : UserDefaults.standard.double(forKey: "sheetDrawn")
    /// `-demoStudy bedroom|shower|moulin`: the demo's study page shows that
    /// work's analysis of the composition on its sheet (`DemoStudies`).
    /// The composition's take shown first (CI screenshots of the later takes).
    static let take = UserDefaults.standard.integer(forKey: "take")
    /// Words in the search field over an open group (CI screenshots of a
    /// group narrowed by the field).
    static let typed = UserDefaults.standard.string(forKey: "typed")
    /// How far the demo frame's drawing stops (`-screen swap`, 0…1).
    static let drawn = UserDefaults.standard.object(forKey: "drawn") == nil
        ? nil : UserDefaults.standard.double(forKey: "drawn")
    /// A confirmation dialog opened by itself (CI screenshots of where it
    /// points): "update" on the Serwer tile,
    /// "delete-playlist" on a card in Playlisty.
    static let confirm = UserDefaults.standard.string(forKey: "confirm")
    /// A sheet opened by itself on the work's card: "playlists" (Do
    /// playlisty, the work put on the first manual playlist first) or
    /// "playlists-new" (with "Nowa playlista…" being named); "recovery":
    /// the comparison with the picture before its colours' correction, on
    /// the card of a work shown cleaned (`-demoCleaned all`).
    static let sheet = UserDefaults.standard.string(forKey: "sheet")
    /// "Podobne do" by "subject" or "style" (`-screen search-like`; none:
    /// both together).
    static let likeBy = UserDefaults.standard.string(forKey: "likeBy")
    /// `-cropCheck YES`: Konfiguracja opens "Sprawdź kadry" by itself.
    static let cropCheck = UserDefaults.standard.bool(forKey: "cropCheck")
    /// "Barwy" on beside them (`-likeColours YES`).
    static let likeColours = UserDefaults.standard.bool(forKey: "likeColours")
    /// `-searchOnSide below`: Szukaj on its side as if its field were in
    /// the tab bar, as the phone has it (`SearchFieldPlace`); the
    /// simulator puts it at the top.
    static let searchOnSide = UserDefaults.standard.string(forKey: "searchOnSide") ?? ""
    /// `-pushTheme <seconds>`: Odkrywaj opens its first theme by itself
    /// that long after it shows (the probe times the way in).
    static let pushTheme = UserDefaults.standard.double(forKey: "pushTheme")
    /// `-pushDaily <seconds>`: Odkrywaj opens the study of the day by itself
    /// (the probe: the way into it on its side, timed).
    static let pushDaily = UserDefaults.standard.double(forKey: "pushDaily")
    /// `-cardSidesByShape YES`: the card in two columns by its scroll's
    /// shape, as before 1.145.528 (the probe, to compare).
    static let cardSidesByShape = UserDefaults.standard.bool(forKey: "cardSidesByShape")
    /// `-detailAt <n>`: "detail" opens the n-th work of Odkrywaj's first
    /// row, not the first (the probe: works of other shapes on their side).
    static let detailAt = UserDefaults.standard.integer(forKey: "detailAt")
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var vertical
    @State private var tab = Screen.initial

    enum Screen: Hashable {
        case gallery, now, discover, search, playlists

        /// Its name in the tab bar.
        var name: String {
            switch self {
            case .gallery: "Galeria"
            case .discover: "Odkrywaj"
            case .playlists: "Playlisty"
            case .now: "Ramka"
            case .search: "Szukaj"
            }
        }

        /// The frames' tab by how many there are (Mateusz 2026-12-27:
        /// "zmień na „Ramki” gdy jest więcej niż jedna").
        func name(severalFrames: Bool) -> String {
            self == .now && severalFrames ? "Ramki" : name
        }

        /// Its icon in the tab bar (and in the bar folded on its side).
        var icon: String {
            switch self {
            case .gallery: "rectangle.portrait.on.rectangle.portrait.angled"
            case .discover: "square.grid.2x2"
            case .playlists: "rectangle.stack"
            case .now: "photo.fill"
            case .search: "magnifyingglass"
            }
        }

        /// The frame's own pages (once the tab "Ramka"), pushed on "Ramka".
        static let frameScreens: Set<String> = [
            "frame", "notices", "connection", "battery", "schedule", "schedule-economy",
            "presentation", "presentation-photo", "orientation", "moulding",
        ]

        static var initial: Screen {
            if frameScreens.contains(LaunchRoute.screen) { return .now }
            return switch LaunchRoute.screen {
            // The app starts on Odkrywaj (Mateusz 2026-11-23 17:42).
            case "": .discover
            case "gallery", "gallery-caption", "gallery-grid", "gallery-whole": .gallery
            case "discover", "discover-group", "discover-theme", "daily", "detail", "original": .discover
            case "museums", "search", "search-picker", "search-colors", "search-tones", "search-empty", "search-styles", "search-subjects", "search-techniques", "search-chosen", "search-museums", "search-photo", "search-like", "search-typed", "search-fall": .search
            case "playlists", "playlist", "playlist-search", "suggestions", "editor", "editor-new", "editor-manual",
                 "own-works", "own-works-edit", "own-works-sort", "playlists-own", "own-start", "own-cut", "own-balance", "own-bright", "own-describe", "own-card", "own-scan", "own-scan2": .playlists
            default: .now
            }
        }
    }

    /// The tab bar's selection; Teraz tapped again while open goes back to
    /// the picture on the frame.
    private var tabSelection: Binding<Screen> {
        Binding(
            get: { tab },
            set: { selected in
                if selected == .now, tab == .now { model.nowTabTapped += 1 }
                // Into Galeria from another tab: the work rises as a card
                // over the page left (Mateusz 2026-11-30, variant B).
                if selected == .gallery, tab != .gallery {
                    GalleryEntry.play { tab = selected }
                    return
                }
                tab = selected
            }
        )
    }

    /// A tab's name while the phone stands upright, none on its side, so
    /// the bar has its icons alone. The name itself changes, in a label of
    /// the same make: given an icon without a name, the bar kept the one it
    /// had (TestFlight 1.145.515, Mateusz 2026-12-03 15:00: "czy menu może
    /// być bez tekstów w poziomie? (same ikony)").
    private func tabName(_ name: String) -> String {
        vertical == .compact ? "" : name
    }

    /// The tabs as the bar folded on its side shows them (`TabFold`): the
    /// card and the study there have no tab bar.
    private func fold(_ screen: Screen) -> TabFold {
        let tabs: [Screen] = model.isGuest ? [.gallery, .discover, .playlists] : [.gallery, .discover, .playlists, .now]
        let selection = tabSelection
        let model = model
        return TabFold(current: screen, tabs: tabs, severalFrames: model.severalFrames) { chosen in
            // The page's own tab again: back to its first page, as the
            // system's bar does (the reviewer's note).
            if chosen == screen { model.tabChosenAgain[chosen, default: 0] += 1 }
            selection.wrappedValue = chosen
        }
    }

    var body: some View {
        // Szukaj is the system search tab: on its own at the bottom, the
        // other tabs fold into one as its glass field opens. On its side
        // too: an ordinary tab there (1.145.523) kept its field at the top
        // when the phone was turned upright again (Mateusz 2026-12-03
        // 21:55: "Po przejściu z poziomu do pionu pasek szukaj nie ładuje
        // tam gdzie trzeba, tylko zostaje u góry"); where the system puts
        // the field there, the groups make way (`SearchFieldPlace`).
        TabView(selection: tabSelection) {
            // Galeria first for everyone (Mateusz 2026-11-23); "Ramka" is the
            // tab once called "Teraz", the frame's settings pushed on it. A
            // guest never touches the frame: no "Ramka" (2026-11-19).
            // The order Mateusz chose 2026-11-23 15:15.
            // On its side the bar has its icons alone (Mateusz 2026-12-03
            // 08:34: "zostawmy je także w innych sytuacjach, ale bez tekstów
            // (same ikony)").
            Tab(tabName(Screen.gallery.name), systemImage: Screen.gallery.icon, value: Screen.gallery) {
                // A swipe to the left on a work there: Odkrywaj.
                GalleryView { tab = .discover }
                    .environment(\.tabFold, fold(.gallery))
            }
            Tab(tabName(Screen.discover.name), systemImage: Screen.discover.icon, value: Screen.discover) {
                DiscoverView().environment(\.tabFold, fold(.discover))
            }
            Tab(tabName(Screen.playlists.name), systemImage: Screen.playlists.icon, value: Screen.playlists) {
                PlaylistsView().environment(\.tabFold, fold(.playlists))
            }
            if !model.isGuest {
                Tab(tabName(Screen.now.name(severalFrames: model.severalFrames)), systemImage: Screen.now.icon, value: Screen.now) {
                    NowView().environment(\.tabFold, fold(.now))
                }
            }
            Tab(tabName(Screen.search.name), systemImage: Screen.search.icon, value: Screen.search, role: .search) {
                SearchView().environment(\.tabFold, fold(.search))
            }
        }
        // Cards and the send bar, in a window above the app (over sheets too).
        .background { NoticeWindowInstaller(model: model) }
        // "Teraz" shows the full send bar under the picture.
        .onChange(of: tab, initial: true) { _, tab in model.notices.nowTabOpen = tab == .now }
        // A guest lands on Galeria (their phone may have opened on "Ramka").
        .onChange(of: model.isGuest, initial: true) { _, guest in
            if guest, tab == .now { tab = .discover }
        }
        // A held artist's or museum's name: their works on Szukaj.
        .onChange(of: model.artistSearch != nil || model.placeSearch != nil || model.likeSearch != nil) { _, held in
            if held { tab = .search }
        }
        .onChange(of: model.suggestionsOpened) { tab = .discover }
        // A notification tapped: where it points.
        .onChange(of: PushCenter.shared.taps, initial: true) {
            guard let route = PushCenter.shared.takeRoute() else { return }
            let parts = route.split(separator: "/", maxSplits: 1).map(String.init)
            let argument = parts.count > 1 ? parts[1] : ""
            switch parts[0] {
            case "daily":
                tab = .discover
                model.dailyOpened += 1
            case "study" where !argument.isEmpty:
                model.openStudy(itemID: argument)
            case "theme" where !argument.isEmpty:
                tab = .discover
                model.themeOpened = argument
                model.themeOpenings += 1
            case "artist" where !argument.isEmpty:
                model.artistSearch = argument  // Szukaj opens on the artist
            case "playlists": tab = .playlists
            // "Restauracja gotowa": the work's own card.
            case "work" where !argument.isEmpty:
                tab = .playlists
                model.cardToOpen = argument
            case "now" where !model.isGuest: tab = .now
            case "frame", "server":
                if !model.isGuest {
                    tab = .now
                    model.frameSettingsOpened += 1
                }
            default: break
            }
        }
        // How Galeria shows its works, asked once (`GalleryChoice`): put
        // up by Galeria itself once it shows a work and nothing is over
        // it (`GalleryView.asking`), the cover is here.
        .fullScreenCover(isPresented: Binding(
            get: { GalleryAsk.shared.up },
            set: { GalleryAsk.shared.up = $0 }
        )) {
            GalleryChoice { GalleryAsk.shared.up = false }
        }
        // An invitation to the frame opened from its QR code or link.
        .sheet(item: Binding(
            get: { model.invitation },
            set: { model.invitation = $0 }
        )) { invitation in
            JoinView(invitation: invitation)
        }
        // "Dodaj do playlisty" from a held tile (`WorkMenu`).
        .sheet(isPresented: Binding(
            get: { model.playlistAsk != nil },
            set: { if !$0 { model.playlistAsk = nil } }
        )) {
            if let id = model.playlistAsk { HeldWorkPlaylists(itemID: id) }
        }
        // "Kadruj dla tej ramki": a work cropped for a further frame's shape.
        .modifier(ExtraCropCover())
        // A study ready, opened from its card at the bottom.
        .sheet(isPresented: Binding(
            get: { model.studySheet != nil },
            set: { if !$0 { model.studySheet = nil } }
        )) {
            if let id = model.studySheet { StudySheet(itemID: id) }
        }
        .task {
            model.tidyLiveActivities()
            await model.refreshAll()
            await model.settleLiveActivity()  // one left from before the app was closed
            await model.settleStudyActivities()
            await model.offerServerUpdate()  // the app was updated, the server not yet
        }
        .task {
            // Galeria's first work ready before its tab is first chosen:
            // the card that brings it rises with it, not over black.
            guard tab != .gallery else { return }
            try? await Task.sleep(for: .seconds(2))
            await GalleryView.warm(model.backend)
        }
        .task {
            // The crop models ready before a card asks them (the owner's cards cut).
            guard model.isOwner else { return }
            try? await Task.sleep(for: .seconds(3))
            await MuseumCrop.warm()
        }
        .task {
            // CI screenshots: the cards at the bottom, one of each kind.
            guard LaunchRoute.screen == "notices" else { return }
            try? await Task.sleep(for: .seconds(2))
            let fill = model.notices.begin("„Japonia”: pobieram dzieła z muzeów", background: true)
            model.notices.update(fill, fraction: 0.4, count: "16 z 40")
            let study = model.notices.begin("Analizuję kompozycję dzieła", "„Uliczka” · jeszcze ok. 1½ min")
            model.notices.update(study, count: "3 z 4", span: .now.addingTimeInterval(-120)...(.now.addingTimeInterval(90)))
            let ready = model.notices.begin("Wycinam detale z oryginału", "„Mleczarka”")
            model.notices.end(ready, .done, "Studium dzieła gotowe", "„Mleczarka”", action: Notice.Action(label: "Otwórz") {})
            let wake = model.notices.begin("Budzę ramkę", "Na baterii trwa to do 3 minut")
            model.notices.warn(
                "Ramka śpi głęboko, sama obudzi się jutro o 7:00",
                "Po odpięciu zasilacza sygnał budzenia jej nie budzi. Wcześniej obudzi ją naciśnięcie przycisku na ramce."
            )
            try? await Task.sleep(for: .seconds(4))
            model.notices.end(wake, .done, "Ramka się obudziła")
        }
        .task(id: model.player?.delivery?.isWaiting == true) { await model.followWaiting() }
        .task(id: "\(model.player?.nextChangeAt ?? "") \(model.player?.hold?.until ?? "")") {
            await model.followSchedule()
        }
        .onChange(of: scenePhase) { old, phase in
            // Away from the screen the app lies as it lies (`Turning.scene`).
            Turning.scene(active: phase == .active)
            // The queue and history as they are now, for the next launch.
            if phase == .background { model.rememberNow() }
            // Back from the background, maybe on another network.
            if old == .background, phase != .background {
                Task { await model.cameBack() }
            }
        }
    }
}

#Preview {
    RootView().environment(AppModel())
}

/// "Do playlisty" for a work held in a grid: the card's sheet, once the
/// work is loaded (a tile knows only its summary).
private struct HeldWorkPlaylists: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let itemID: String
    @State private var item: Item?

    var body: some View {
        Group {
            if let item {
                AddToPlaylistSheet(item: item)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .presentationDetents([.medium, .large])
            }
        }
        .task(id: itemID) {
            do {
                item = try await model.backend.item(id: itemID)
            } catch {
                model.show(error)
                dismiss()
            }
        }
    }
}
