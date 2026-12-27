import Foundation
import Network
import Observation
import os
import UIKit

/// App-wide state: connection, what the frame shows, its status and settings.
@MainActor
@Observable
final class AppModel {
    private enum Keys {
        static let serverURL = "serverURL"
        static let remoteURL = "remoteServerURL"
        static let apiToken = "apiToken"
        static let demoMode = "demoMode"
        /// The address that answered last (`ServerRoute.Kind`): the next
        /// launch asks it first.
        static let serverPath = "serverPath"
        /// The household's Tailscale key, as the server last gave it.
        static let tailnetKey = "tailnetKey"
        /// Which copy each work was last seen showing (`Item.sharper`).
        static let pictureVersions = "pictureVersions"
    }

    enum Connection: Equatable {
        case unknown, connected, failed(String)
    }

    /// The badge at the top of each tab: a spinner while the app reaches the
    /// server, "Bez połączenia" once it surely did not, nothing otherwise.
    enum ServerLink: Equatable {
        case online, connecting, offline
    }

    var serverURL: String
    /// The server's address in the tailnet, used away from home. Nobody
    /// types it any more: it comes from the server, or this phone finds it
    /// through its Tailscale node (`placeServer`).
    var remoteURL: String
    /// Looking for the server among the tailnet's machines.
    private(set) var findingServer = false
    var apiToken: String
    var demoMode: Bool
    private(set) var backend: any FrameBackend
    /// Which of the server's addresses the app talks to; nil in the demo or
    /// before the server answered.
    private(set) var serverPath: ServerRoute.Kind?
    /// Goes up when the app moves to the server's other address: pictures
    /// still loading from the one before ask the new one instead.
    private(set) var serverSwitches = 0

    /// Who this phone is on the server; nil before it answered (and from
    /// older servers): taken as the owner (`isOwner`).
    var me: Me?
    /// An invitation opened from its link or QR code, waiting for "Dołącz".
    var invitation: Invitation?
    /// This phone's own token stopped working ("Odbierz dostęp").
    var accessLost = false

    var player: PlayerView?
    /// "Teraz" as the last launch left it (`NowCache`): shown at once, until
    /// the server answers; nil on a first launch, a new server or the demo.
    private(set) var remembered: NowCache.Remembered?
    /// The preview whose picture is saved with it.
    @ObservationIgnored private var rememberedImageURL: String?
    var status: StatusView?
    var settings: FrameSettings?
    /// The further frames (`ExtraFrames.swift`): none on a server that
    /// knows none.
    var extraFrames: [ExtraFrameView] = []
    /// Their works are being looked at (`aimExtraFrames`).
    @ObservationIgnored var aimingExtraFrames = false
    /// His account at InkJoy and the frames on it (Konfiguracja → Kolejne
    /// ramki); nil on a server before it.
    var inkjoyAccount: InkjoyAccount?
    var inkjoyDevices: [InkjoyDevice] = []
    /// A work to be cropped for a further frame's shape ("Kadruj dla tej
    /// ramki", `ExtraCropButton`): the root shows the crop screen, then
    /// clears it.
    var extraCrop: ExtraCropAsk? {
        didSet { if extraCrop == nil { extraCropAway = nil } }
    }
    /// The frame whose preview flew out onto that screen (its id): hidden
    /// where it was until it is back.
    var extraCropAway: String?
    /// How the server reaches the panel; nil before it is loaded or on an older server.
    var panelConfig: PanelConfig?
    /// The Frame app on the panel; loaded when Konfiguracja opens, nil on
    /// an older server.
    var panelApp: PanelAppView?
    /// The library's size on the server; loaded when Konfiguracja opens
    /// (measuring is slow on a NAS), nil on an older server.
    var libraryStorage: LibraryStorage?
    /// Requests to each art source lately (Konfiguracja → Diagnostyka); nil
    /// until loaded or on an older server.
    var sourceRequests: SourceRequests?
    /// How many works the server has gathered; nil until loaded or on an
    /// older server.
    var catalogueCounts: CatalogueCounts?
    /// The server's night tasks (Konfiguracja → Zadania nocne); nil until
    /// loaded or on an older server.
    var nightTasks: NightTasks?
    var serverUpdate: ServerUpdate?
    /// "Aktualizuj serwer": waiting for the server to come back as the new version.
    var updatingServer = false
    /// The version `updateServer()` started from, for "old → new" once the
    /// new server already answers.
    var updatingServerFrom: String?
    /// Claude's settings, spending and progress; loaded when Konfiguracja
    /// opens, nil on an older server.
    var aiSettings: AiSettings? {
        didSet { if let aiSettings { aiSummary = AiSummary(aiSettings) } }
    }
    /// What Konfiguracja's list says of Claude and Gemini: asked on its
    /// own, at once, and kept up by every whole view the pages load.
    var aiSummary: AiSummary?
    /// Keys of art sources; loaded when Konfiguracja opens, empty on an older server.
    var sourceKeys: [SourceKey] = []
    /// Tailscale built into the app (`Tailnet`): the key as the server has
    /// it, and how the phone's own node is doing.
    var tailnetKey: TailnetKey?
    var tailnet: Tailnet.State = Tailnet.shared.current
    /// Notifications on this phone as the server has them; loaded when
    /// Konfiguracja opens, nil on an older server.
    var notificationSettings: NotificationSettings?
    /// Bumped to open Discover on the work of the day (a notification tapped).
    var dailyOpened = 0
    /// Bumped when the Teraz tab is tapped while already open: back to the
    /// picture on the frame, like the "Teraz" button.
    var nowTabTapped = 0
    /// Bumped for a tab chosen again in the bar folded on its side
    /// (`TabFold`): its pages back to its first, as the system's bar does
    /// (`backToRoot`).
    var tabChosenAgain: [RootView.Screen: Int] = [:]
    /// Bumped to open the frame's settings on "Ramka" (they were a tab of
    /// their own until Galeria, Mateusz 2026-11-23): a notification about
    /// the frame or the server.
    var frameSettingsOpened = 0
    /// A theme to open in Discover (the artist of the week, from a notification).
    var themeOpened: String?
    var themeOpenings = 0
    var playlists: [PlaylistSummary] = []
    /// The hidden works, for "Ukryte" at the end of Playlisty.
    var hidden: [ItemSummary] = []
    /// "Sprawdź kadry": what the phone's model cut and what it left to him
    /// (the owner's; nil until asked).
    var cropReview: CropReview?
    /// The owner's own works ("Kolekcja prywatna" in Playlisty), in the
    /// order chosen for them (`ownWorksSort`): the card shows only once
    /// there is one.
    var ownWorks: [ItemSummary] = []
    /// "Sortuj" in the "…" of "Kolekcja prywatna" (Mateusz 2026-12-08); nil
    /// from a server that does not sort it (its works the last added first).
    var ownWorksSort: PlaylistSort?
    /// Where "Kolekcja prywatna" stands among the playlists' cards: how many
    /// come before it; nil, after them all (until it is moved, Mateusz
    /// 2026-11-22: it could not be).
    /// Kept for the next launch, so the card does not jump once the server answers.
    private(set) var ownWorksAt: Int? = UserDefaults.standard.object(forKey: "ownWorksAt") as? Int
    /// Each playlist's works as last opened: shown at once when it opens
    /// again while fresh ones load.
    var playlistDetails: [Int: PlaylistDetail] = [:]
    /// Each Odkrywaj set as last left (`ThemeView`): shown at once when it
    /// opens again soon after, while the next works load.
    @ObservationIgnored var themeVisits: [String: ThemeVisit] = [:]
    /// Goes up when a work is liked, unliked, left out or brought back:
    /// views listing a playlist's works load them again.
    private(set) var libraryRevision = 0
    /// The heart each work was last given here, for tiles loaded before
    /// (Szukaj's, after the work's card liked it).
    private(set) var hearts: [String: Bool] = [:]
    /// Works the server found no picture of anywhere (it answered 410):
    /// grids leave them out until the app starts again.
    private(set) var missingPictures: Set<String> = []
    /// Works whose museum turned the server away for now (it answered 503),
    /// and until when grids leave them out instead of an empty tile.
    private(set) var pausedPictures: [String: Date] = [:]
    /// Goes up when the owner taps a picture that did not load: every
    /// picture on screen that failed tries again.
    private(set) var pictureRetries = 0
    /// Works of his own whose new photograph the server is still cutting
    /// and keeping (`retakeOwnWork`).
    private(set) var ownRetaking: Set<String> = []
    /// Those works as the server kept them, for a card that is open.
    private(set) var ownRetaken: [String: Item] = [:]
    /// Works whose picture changed since launch (another copy took its
    /// place), and how many times: their thumbnails and previews on screen
    /// are had anew.
    private(set) var pictureChanges: [String: Int] = [:]
    /// The pictures of works whose colours were switched on the full
    /// screen, made there on the phone (Mateusz 2026-11-20: "I miniatury też
    /// już tak działają?… Tak. Działajmy."): every thumbnail and card of the
    /// work shows them at once, not waiting for the server to make its own
    /// again. Kept while the work shows that picture (`pictureSeen`).
    @ObservationIgnored private(set) var phonePictures: [String: PhonePicture] = [:]
    /// Works drawn again on the phone (`restoreOnPhone`) as the server
    /// keeps them now: an open card takes it.
    private(set) var phoneRestored: [String: Item] = [:]
    /// The drawing the phone just made of a work, whole: the full screen
    /// open on it takes it at once (Mateusz 2026-11-27: „w trybie pełnego
    /// podglądu tam też pokaż od razu ulepszoną grafikę”). Only the last,
    /// and only while the work shows the picture it is of (`version`, its
    /// `pictureVersion`): another copy chosen since is not shown as the
    /// drawing of the one before (Mateusz 2026-11-28, Mona Lisa: the full
    /// screen showed the drawing of WikiArt's picture after a Commons copy
    /// was chosen).
    private(set) var phoneDrawn: (id: String, image: UIImage, version: String)?
    /// Works being drawn on the phone now: each once at a time.
    @ObservationIgnored private var drawingOnPhone: Set<String> = []
    /// What the cards opened since launch show of their works' pictures
    /// (`PictureMarks`): the lists loaded before follow (`asOnCard`).
    private(set) var cardMarks: [String: PictureMarks] = [:]
    /// Which copy each work showing one was last seen with (its id; works
    /// showing their own are left out), kept across launches: a change made
    /// on another phone is noticed here too.
    @ObservationIgnored private var pictureVersions: [String: String] =
        UserDefaults.standard.dictionary(forKey: Keys.pictureVersions) as? [String: String] ?? [:]
    /// Styles, subjects, periods and techniques to search by, with Polish names.
    var vocabulary: [TermInfo] = []
    var connection = Connection.unknown
    /// `refreshAll()`s under way that started without a connection: until
    /// they are through, the app is still connecting.
    private var firstLoads = 0
    /// A try to reach the server did not get through, the next is on its way.
    private var retrying = false
    /// The app is reaching the server: its address, its health and, the
    /// first time, what the frame shows.
    var connecting: Bool { firstLoads > 0 || retrying }
    /// The cards at the bottom of the screen (`NoticeStack`).
    let notices = Notices()
    /// The send bar on the Lock Screen and in the Dynamic Island.
    let liveActivity = SendLiveActivity()
    /// Studies being written, there too (`Studies.swift`).
    let studyActivity = StudyLiveActivity()
    var working = false
    /// A tap on the Sieć tile (the check) found the frame asleep and is
    /// waking it.
    var wakingForStatus = false
    /// The bar under the picture: set while a picture is on its way to the
    /// frame, and for a moment after it arrives.
    var displayProgress: DisplayProgress?
    /// An artist whose works Discover's search should show: set by holding
    /// the name on a work, taken (and cleared) by the search.
    var artistSearch: String?
    /// A museum whose works Szukaj should show: set by holding its name on
    /// a work (the line over the title), taken (and cleared) by the search.
    var placeSearch: PlaceHit?
    /// A work whose look-alikes Szukaj should show ("Szukaj podobnych" on
    /// its card), taken (and cleared) by the search.
    var likeSearch: String?
    /// The titles of the works asked for their look-alikes, by
    /// `SearchToken.likeName`: the "Podobne do" chips' names.
    var likeTitles: [String: String] = [:]
    /// A work held in a grid, "Dodaj do playlisty" (`WorkMenu`): the root
    /// shows its "Do playlisty" sheet, then clears it.
    var playlistAsk: String?
    /// The photographs searched in Szukaj ("Szukaj zdjęciem"), small, by
    /// their key (`SearchToken.isPhoto`): shown over the works found like
    /// them. Only on the phone, and only while the app runs.
    var lookPhotos: [String: Data] = [:]
    /// Museums' names by their keys, as Szukaj's "Muzeum" last listed them
    /// (and as works named them): the chips' names.
    var placeNames: [String: String] = [:]
    @ObservationIgnored private var placeNamesLoaded = false
    /// Szukaj's "Muzeum" list as last loaded (nothing typed): shown at once
    /// when the group opens again, then brought up to date (Mateusz
    /// 2026-11-08: "Lista dosyć długo się wczytuje").
    var placeList: [PlaceHit] = []

    /// Remembers the list of museums (nothing typed) and their names.
    func placesLoaded(_ found: [PlaceHit]) {
        placeList = found
        for place in found { placeNames[place.key] = place.name }
    }

    /// The name of a museum's chip: a place's as listed, a source's own.
    func placeName(_ key: String) -> String {
        placeNames[key] ?? (SearchToken.isPlace(key) ? key : Names.source(key))
    }

    /// The museums' names, once: chips and playlists name museums by them.
    func loadPlaceNames() async {
        guard !placeNamesLoaded else { return }
        placeNamesLoaded = true
        guard let found = try? await backend.places(query: "") else {
            placeNamesLoaded = false
            return
        }
        if placeList.isEmpty { placeList = found }
        for place in found where placeNames[place.key] == nil { placeNames[place.key] = place.name }
    }

    /// Szukaj with the works that look like the work `id`, titled `title`
    /// (Mateusz 2026-11-13: "przejście do wyszukiwania").
    func searchLike(_ id: String, title: String) {
        guard !id.isEmpty else { return }
        likeTitles[SearchToken.likeName(id)] = title
        likeSearch = id
    }

    /// Search the works of the museum `key` ("Q190804"), named `name`.
    func searchPlace(_ key: String, name: String) {
        guard !key.isEmpty else { return }
        placeNames[key] = name
        placeSearch = PlaceHit(key: key, name: name)
    }
    /// Bumped to open Discover on Propozycje (from the menu of their tile
    /// in Playlisty).
    var suggestionsOpened = 0
    /// Discover's rows and themes as last loaded (also by the previous
    /// launch): shown at once while fresh ones load.
    var suggestionRows: [SuggestionRow]?
    /// Propozycje dnia as the server made them today (from the last launch
    /// when that was today); nil until loaded.
    var dayPicks: DayPicks?
    /// The cover of the last Propozycje dnia loaded, also of a day before:
    /// shown at launch until today's come, not the rotation of "Dziś dla
    /// Ciebie" that the tile then swapped for them (Mateusz 2026-11-10).
    private var keptPicksCover: [RemoteItem] = []
    var themes: [ArtTheme]?
    /// The work of the day at the top of Propozycje; nil while there is none.
    var daily: DailyWork?
    /// Studies of works asked for on their cards, as last heard (`Studies.swift`).
    var studies: [String: StudyView] = [:]
    /// Every work with a study or a work of the day's page, for Discover's row
    /// "Studia dzieł"; nil from older servers.
    var studyList: [StudyBrief]?
    /// The work whose card is on top: "Studium gotowe" opens its study there.
    var topCard: String?
    /// A study to open: pushed on its card when that is on top, else in a sheet.
    var studyOnCard: String?
    var studySheet: String?
    /// A work's card to open, from a tapped notification ("Restauracja
    /// gotowa"): pushed on Playlisty.
    var cardToOpen: String?
    /// The cards following studies on their way, and those saying one is ready.
    @ObservationIgnored var studyCards: [String: Notice.ID] = [:]
    @ObservationIgnored var studyReadyCards: [String: Notice.ID] = [:]
    private var discoverLoad: Task<Void, Never>?
    private var discoverLoadedAt: Date?
    private var progressTask: Task<Void, Never>?
    private var route: ServerRoute?
    private let network = NWPathMonitor()
    private var networkSeen: String?
    private var networkSettle: Task<Void, Never>?
    /// The pause before the next try to reach the server: cut short when
    /// the network changes (the VPN came up).
    private var reachPause: Task<Void, Never>?
    /// A try to reach the server under way: later callers wait for it.
    private var reaching: Task<Bool, Never>?

    init() {
        let defaults = UserDefaults.standard
        let url = defaults.string(forKey: Keys.serverURL) ?? ""
        let remote = defaults.string(forKey: Keys.remoteURL) ?? ""
        let token = KeychainStore.read(Keys.apiToken) ?? ""
        let forcedDemo = defaults.bool(forKey: "demo")  // launch argument -demo YES
        // No switch for the demo any more: a phone that had it on with an
        // address saved goes back to its server.
        let demo = forcedDemo || Self.serverAddress(url) == nil
        serverURL = url
        remoteURL = remote
        apiToken = token
        demoMode = demo
        backend = DemoBackend()
        Tailnet.shared.onChange = { [weak self] state in
            Task { @MainActor in self?.tailnet = state }
        }
        connect(demo: demo, url: url, remote: remote, token: token)
        restoreNow()
        restoreDiscover()
        watchNetwork()
        PushCenter.shared.onToken = { [weak self] token in
            Task { await self?.registerPush(token) }
        }
        studyActivity.onToken = { [weak self] itemID, token in
            await self?.followStudyOnLockScreen(itemID: itemID, token: token)
        }
        liveActivity.picture = { [weak self] itemID in await self?.activityPicture(itemID) }
        liveActivity.onToken = { [weak self] title, token in
            await self?.followSendOnLockScreen(title: title, token: token)
        }
        studyActivity.picture = { [weak self] itemID in await self?.activityPicture(itemID) }
    }

    private func connect(demo: Bool, url: String, remote: String, token: String) {
        serverPath = nil
        guard !demo, let home = Self.serverAddress(url) else {
            route = nil
            ImageLoader.sameServer(nil)
            Tailnet.shared.configure(key: nil, remote: nil, name: Tailnet.nodeName(for: nil))
            backend = DemoBackend()
            return
        }
        let away = Self.serverAddress(remote)
        Tailnet.shared.configure(
            key: KeychainStore.read(Keys.tailnetKey), remote: away, name: Tailnet.nodeName(for: me?.name)
        )
        let last = UserDefaults.standard.string(forKey: Keys.serverPath).flatMap(ServerRoute.Kind.init(rawValue:))
        let route = ServerRoute(home: home, remote: away, active: last ?? .home)
        route.onSwitch = { [weak self] kind in
            UserDefaults.standard.set(kind.rawValue, forKey: Keys.serverPath)
            Task { @MainActor in
                self?.serverPath = kind
                self?.serverSwitches += 1
            }
        }
        ImageLoader.sameServer(route)
        self.route = route
        backend = LiveBackend(route: route, token: token.isEmpty ? nil : token)
    }

    private static func serverAddress(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: text), url.scheme != nil else { return nil }
        return url
    }

    /// Persist connection settings and switch backend. Without a server
    /// address the app shows the demo's sample works (there is no switch
    /// for it any more; CI screenshots force it with `-demo YES`).
    func applyConnection() async {
        demoMode = Self.serverAddress(serverURL) == nil
        UserDefaults.standard.set(serverURL, forKey: Keys.serverURL)
        UserDefaults.standard.set(remoteURL, forKey: Keys.remoteURL)
        UserDefaults.standard.set(demoMode, forKey: Keys.demoMode)
        KeychainStore.write(Keys.apiToken, value: apiToken)
        connect(demo: demoMode, url: serverURL, remote: remoteURL, token: apiToken)
        connection = .unknown
        player = nil
        status = nil
        displayProgress = nil
        settings = nil
        extraFrames = []
        inkjoyAccount = nil
        inkjoyDevices = []
        panelConfig = nil
        panelApp = nil
        libraryStorage = nil
        sourceRequests = nil
        catalogueCounts = nil
        nightTasks = nil
        serverUpdate = nil
        aiSettings = nil
        aiSummary = nil
        sourceKeys = []
        tailnetKey = nil
        notificationSettings = nil
        me = nil
        playlists = []
        playlistDetails = [:]
        themeVisits = [:]
        vocabulary = []
        restoreNow()
        restoreDiscover()
        await refreshAll()
    }

    /// As last seen, until the settings are in: the frame on "Teraz" keeps its shape.
    var isPortrait: Bool { (settings?.orientation ?? remembered?.orientation) == "portrait" }

    // MARK: Loading

    var serverLink: ServerLink {
        if connecting { return .connecting }
        switch connection {
        case .connected: return .online
        case .unknown: return .connecting  // before the first try
        case .failed: return accessLost ? .online : .offline  // the server answered, it said no
        }
    }

    func refreshAll() async {
        // Already connected (pull to refresh, back from the background): no
        // spinner unless the server does not answer.
        // "Łączę z serwerem" lasts until the server answered and "Teraz" is
        // in; the rest (playlists, the frame's state...) comes in after it
        // without the spinner. Right after an update the server builds its
        // search index for minutes, and its playlists waited for it: the
        // spinner turned on for 3½ minutes (2026-11-14, 1.145.120).
        var first = connection != .connected
        if first { firstLoads += 1 }
        defer { if first { firstLoads -= 1 } }
        guard await reachServer() else { return }
        let backend = self.backend
        let player = Task { try? await backend.player() }
        let status = Task { try? await backend.status(refresh: false) }
        let settings = Task { try? await backend.settings() }
        let playlists = Task { try? await backend.playlists() }
        let hidden = Task { try? await backend.hiddenItems() }
        let panelConfig = Task { try? await backend.panelConfig() }
        let me = Task { () -> Result<Me, Error> in
            do { return .success(try await backend.me()) } catch { return .failure(error) }
        }
        switch await me.value {
        case let .success(found):
            self.me = found
            accessLost = false
        case let .failure(error):
            if case let BackendError.http(status, _) = error, status == 401 {
                connection = .failed("Serwer nie przyjmuje tego telefonu. Poproś o nowe zaproszenie albo wpisz token serwera w Konfiguracji.")
                self.me = nil
                accessLost = true
                return
            }
            self.me = nil  // an older server: no people, the owner
        }
        self.player = await player.value
        if self.player?.progress?.active == true { trackProgress() }
        if first {
            first = false
            firstLoads -= 1
        }
        self.status = await status.value
        self.settings = await settings.value
        if let found = await playlists.value { setPlaylists(found) }  // else the last ones stay
        // "Ukryte" is a card in Playlisty too: loaded with them, not only
        // when it is opened.
        if let found = await hidden.value { setHidden(found.items) }
        Task { await refreshOwnWorks() }
        self.panelConfig = await panelConfig.value
        Task { await loadExtraFrames() }
        rememberNow()
        // The APNs token goes to the server on every start (registerPush).
        if !demoMode { Task { await PushCenter.shared.registerIfAllowed() } }
        // Ready before Discover is opened.
        Task { await refreshDiscover() }
        Task { await syncTailnet() }
    }

    // MARK: Reaching the server

    /// How long the app keeps trying before it says "Bez połączenia": away
    /// from home the VPN (Tailscale) often comes up only after the app has
    /// started, and its first packets take seconds.
    static let reachPatience: Duration = .seconds(20)

    private enum Reach {
        case reached, cancelled
        /// The server answered, with an error: trying again will not help.
        case refused(String)
        /// Nothing answered (yet).
        case unreachable(String)
    }

    /// Finds the server's address and asks its health, again and again for
    /// `reachPatience` when nothing answers; true once it did. Calls made
    /// meanwhile share the same try.
    private func reachServer() async -> Bool {
        if let running = reaching { return await running.value }
        let task = Task { await reachServerNow() }
        reaching = task
        let reached = await task.value
        if reaching == task { reaching = nil }
        return reached
    }

    private func reachServerNow() async -> Bool {
        defer {
            retrying = false
            reachPause = nil
        }
        let start = ContinuousClock.now
        var tries = 0
        while true {
            switch await reachOnce() {
            case .reached:
                connection = .connected
                serverPath = route?.active
                return true
            case .cancelled:
                return false
            case let .refused(message):
                connection = .failed(message)
                return false
            case let .unreachable(message):
                tries += 1
                guard start.duration(to: .now) < Self.reachPatience else {
                    connection = .failed(message)
                    return false
                }
                retrying = true
                // 1 s, 2 s, then every 3 s; sooner when the network changes.
                let pause = Task { _ = try? await Task.sleep(for: .seconds(min(tries, 3))) }
                reachPause = pause
                await pause.value
                reachPause = nil
                if Task.isCancelled { return false }
            }
        }
    }

    private func reachOnce() async -> Reach {
        if let route, route.hasRemote, await route.resolve() == nil {
            if Task.isCancelled { return .cancelled }
            return .unreachable(Self.nowhere(Tailnet.shared.current))
        }
        do {
            _ = try await backend.health()
            return .reached
        } catch {
            if Task.isCancelled { return .cancelled }
            // A 4xx is the server's answer; a 5xx may be a proxy in front of
            // a server still starting.
            if case let BackendError.http(status, _) = error, status < 500 { return .refused(error.localizedDescription) }
            return .unreachable(error.localizedDescription)
        }
    }

    /// "Not at any address", with what the app's own Tailscale says.
    private static func nowhere(_ tailnet: Tailnet.State) -> String {
        let base = "Serwer nie odpowiada pod żadnym adresem."
        switch tailnet {
        case let .failed(message): return "\(base) \(message)"
        case .off, .paused: return "\(base) Poza domem włącz Tailscale albo zapisz klucz Tailscale w Konfiguracji."
        case .idle, .starting, .running: return base
        }
    }

    // MARK: "Teraz" from the last launch

    /// The last "Teraz" of this server, with its picture ready for the hero.
    /// What was on its way then is not known now: the picture, its queue and
    /// history only.
    private func restoreNow() {
        guard !demoMode, var saved = NowCache.load(server: serverURL) else {
            remembered = nil
            rememberedImageURL = nil
            return
        }
        saved.snapshot.player.delivery = nil
        saved.snapshot.player.progress = nil
        saved.snapshot.player.busy = false
        saved.snapshot.player.lastError = nil
        remembered = saved
        rememberedImageURL = saved.image == nil ? nil : saved.snapshot.imageURL
        if let image = saved.image, let url = saved.snapshot.imageURL,
           let request = backend.request(for: .path(url)) {
            Task { await ImageLoader.shared.remember(image, for: request, maxPixel: NowCache.maxPixel) }
        }
    }

    /// Keeps "Teraz" for the next launch; `image` is the picture on the
    /// frame, once "Teraz" has loaded it.
    func rememberNow(image: UIImage? = nil) {
        guard !demoMode, let player else { return }
        var image = image
        if image != nil {
            // Saved already: only the queue and history are new.
            if rememberedImageURL == player.current?.previewUrl { image = nil }
            rememberedImageURL = player.current?.previewUrl
        }
        let snapshot = NowCache.Snapshot(
            player: player,
            orientation: settings?.orientation ?? remembered?.orientation ?? "landscape",
            imageURL: rememberedImageURL
        )
        NowCache.save(snapshot, image: image, server: serverURL)
    }

    // MARK: Server address

    /// Back in the app or on another network: checks which of the server's
    /// addresses answers now, and reloads when that changed or the server
    /// was out of reach (then with the spinner, as at launch). True when it
    /// reloaded.
    @discardableResult
    func recheckServer() async -> Bool {
        // Out of reach before: maybe not any more.
        if case .failed = connection, !accessLost, !connecting {
            await refreshAll()
            return true
        }
        guard let route, route.hasRemote, connection != .unknown else { return false }
        let before = route.active
        guard let found = await route.resolve() else { return false }
        guard found != before || connection != .connected else { return false }
        await refreshAll()
        return true
    }

    /// Back from the background. The frame may have changed pictures
    /// meanwhile (the schedule, a check in Oszczędny, another phone), so
    /// "Teraz" asks the server at once instead of showing the picture the
    /// app was left with until the schedule's own follow-up, a minute and a
    /// half later.
    func cameBack() async {
        tidyLiveActivities()
        let reloaded = await recheckServer()
        if !reloaded, !demoMode, connection == .connected {
            await refreshPlayer()
            if player?.progress?.active == true { trackProgress() }
            await followStatus()
        }
        await settleLiveActivity()
        await settleStudyActivities()
    }

    private func watchNetwork() {
        network.pathUpdateHandler = { [weak self] path in
            let seen = "\(path.status) \(path.availableInterfaces.map(\.name).sorted())"
            Task { @MainActor in self?.networkChanged(seen) }
        }
        network.start(queue: .main)
    }

    private func networkChanged(_ seen: String) {
        defer { networkSeen = seen }
        guard let before = networkSeen, before != seen else { return }
        Tailnet.shared.networkChanged()
        // A new network (or the VPN coming up) takes a moment to settle.
        networkSettle?.cancel()
        networkSettle = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            // Waiting to try the server again: the next try goes now.
            if let reachPause {
                reachPause.cancel()
                return
            }
            await recheckServer()
        }
    }

    // MARK: Discover

    /// Loads Discover's rows and themes, each shown as soon as it comes, and
    /// keeps them for the next launch. A load a minute ago is enough, unless
    /// `force` (pull to refresh).
    func refreshDiscover(force: Bool = false) async {
        if let running = discoverLoad { return await running.value }
        if !force, let at = discoverLoadedAt, Date().timeIntervalSince(at) < 60 { return }
        let load = Task { await loadDiscover() }
        discoverLoad = load
        await load.value
        discoverLoad = nil
    }

    private func loadDiscover() async {
        let backend = self.backend
        // The study of the day and "Studia dzieł" first: the server has
        // them at once, but asked together with the rows (seconds of work
        // for one Python on the NAS) they would wait for those.
        async let daily: Void = loadDaily(backend)
        async let studyRow: Void = loadStudyList(backend)
        _ = await (daily, studyRow)
        async let rows = loadSuggestionRows(backend)
        async let themes = loadThemes(backend)
        let (gotRows, gotThemes) = await (rows, themes)
        guard gotRows, gotThemes else { return }
        discoverLoadedAt = Date()
        saveDiscover()
    }

    /// Keeps Discover as it is now for the next launch.
    private func saveDiscover() {
        guard !demoMode, let suggestionRows, let themes else { return }
        DiscoverCache.save(
            .init(rows: suggestionRows, themes: themes, daily: daily, studies: studyList),
            server: serverURL
        )
    }

    private func loadSuggestionRows(_ backend: any FrameBackend) async -> Bool {
        do {
            suggestionRows = try await backend.suggestions()
            return true
        } catch {
            if suggestionRows == nil { show(error) }  // else the last ones stay
            return false
        }
    }

    /// The works with a study or a day's page; an older server without the
    /// list shows no row.
    func loadStudyList(_ backend: any FrameBackend) async {
        do {
            studyList = try await backend.studies()
        } catch {
            if case BackendError.notFound = error {
                studyList = nil
            } else if case let BackendError.http(status, _) = error, status == 404 {
                studyList = nil
            }
        }
    }

    /// The work of the day; an older server without one, or a catalogue
    /// without a work fit for it, shows no tile.
    private func loadDaily(_ backend: any FrameBackend) async {
        do {
            // The tile needs the text alone: the lists under it would take
            // the server seconds (its page asks for the whole one).
            var fresh = try await backend.daily(day: nil, wait: 0, lists: false)
            if fresh.partial == true, let shown = daily, shown.partial != true,
               shown.day == fresh.day, shown.item.id == fresh.item.id {
                fresh.similar = shown.similar
                fresh.legacy = shown.legacy
                fresh.byArtist = shown.byArtist
                fresh.partial = nil
            }
            daily = fresh
        } catch {
            // Offline for a moment: the last one stays.
            if case BackendError.notFound = error {
                daily = nil
            } else if case let BackendError.http(status, _) = error, status == 404 {
                daily = nil
            }
        }
    }

    private func loadThemes(_ backend: any FrameBackend) async -> Bool {
        do {
            themes = try await backend.themes()
            return true
        } catch {
            if themes == nil { show(error) }
            return false
        }
    }

    /// The last Discover of this server, from the previous launch.
    private func restoreDiscover() {
        let saved = demoMode ? nil : DiscoverCache.load(server: serverURL)
        suggestionRows = saved?.rows
        themes = saved?.themes
        // Yesterday's study of the day is not shown for today's.
        daily = saved?.daily.flatMap { $0.day == DailyWork.today ? $0 : nil }
        studyList = saved?.studies
        discoverLoadedAt = nil
        playlists = (demoMode ? nil : PlaylistsCache.load(server: serverURL)) ?? []
        hidden = (demoMode ? nil : HiddenCache.load(server: serverURL)) ?? []
        let picks = demoMode ? nil : DayPicksCache.load(server: serverURL)
        dayPicks = picks.flatMap { $0.day == DailyWork.today ? $0 : nil }
        keptPicksCover = picks?.cover ?? []
    }

    func refreshPlayer() async {
        guard let value = try? await backend.player() else { return }
        player = value
        // The playlist may have changed without the app's settings (a theme
        // presented from Discover): a draft saved later must not undo it.
        if let settings, settings.playlistId != value.playlist?.id {
            self.settings?.playlistId = value.playlist?.id
        }
    }

    func refreshStatus(live: Bool) async {
        do {
            status = try await backend.status(refresh: live)
        } catch {
            show(error)
        }
    }

    /// What the server knows of the frame right now, the frame not asked:
    /// at once, unlike a look (MDC gives up on a sleeping frame after 10 s).
    /// Quiet when the server does not answer: the Ramka tab follows the
    /// frame with it while open.
    func followStatus() async {
        guard let value = try? await backend.status(refresh: false) else { return }
        status = value
    }

    /// A tap on the Ramka tab's Sieć tile. A frame the server knows to be
    /// asleep in the network is woken at once, only to be looked at (it goes
    /// back to sleep); when the server is not sure (it last saw the frame
    /// awake, or never), it asks the frame first and wakes it if it does not
    /// answer. Deep sleep has the Wi-Fi off: only the frame's alarm or its
    /// button ends it, so no signal is sent then, the app says when it wakes
    /// instead.
    func checkStatus() async {
        await refreshStatus(live: false)  // what the server knows, the frame not asked
        let known = status?.device.powerState
        if known != "standby", known != "deep_sleep" {
            await refreshStatus(live: true)
        }
        guard let device = status?.device, device.configured, device.powerState != "online" else { return }
        if device.powerState == "deep_sleep" {
            warnDeepSleep(device.wakeAt, off: device.switchedOff == true, lost: device.wifiLost == true)
            return
        }
        if device.powerState == nil, device.reachable != false { return }  // a server before 0.12
        if device.onNetwork == false {
            notices.warn("Ramki nie ma w sieci Wi-Fi", "Sygnał budzenia do niej nie dotrze.")
            return
        }
        wakingForStatus = true
        defer { wakingForStatus = false }
        await wake(sleepAfter: true)
    }

    /// `until`: the alarm (ISO); `lost`: asleep deeply by itself (unplugged).
    private func warnDeepSleep(_ until: String?, off: Bool = false, lost: Bool = false, in card: Notice.ID? = nil) {
        let (title, detail) = Self.deepSleepNote(until, off: off, lost: lost)
        if let card { notices.end(card, .warning, title, detail) } else { notices.warn(title, detail) }
    }

    private static func deepSleepNote(_ until: String?, off: Bool, lost: Bool) -> (String, String) {
        if off { return ("Ramka jest wyłączona", "Włączysz ją przyciskiem na ramce.") }
        let alarm = When.at(until)
        if lost {
            return (
                alarm.map { "Ramka śpi głęboko, sama obudzi się \($0)" } ?? "Ramka śpi głęboko",
                "Po odpięciu zasilacza sygnał budzenia jej nie budzi. "
                    + (alarm == nil ? "Obudzi" : "Wcześniej obudzi") + " ją naciśnięcie przycisku na ramce."
            )
        }
        return (
            "Ramka w głębokim śnie",
            "Wi-Fi jest wyłączone. "
                + (alarm.map { "Pobudka \($0), wcześniej obudzi ją przycisk na ramce." } ?? "Obudzi ją tylko przycisk na ramce.")
        )
    }

    /// The server cannot build the frame's app.
    private static let noCertificates = (
        "Brak certyfikatów Samsunga na serwerze",
        "Wgraj author.p12 i distributor.p12 w Konfiguracji → Aplikacja ramki."
    )

    func refreshPlaylists() async {
        if let value = try? await backend.playlists() {
            setPlaylists(value)
            if let order = try? await backend.playlistOrder() { placeOwnWorks(order) }
        }
        if let value = try? await backend.hiddenItems() { setHidden(value.items) }
        await refreshCropReview()
        await refreshOwnWorks()
        await refreshDayPicks()
    }

    /// "Sprawdź kadry" (the owner's): what the phone's model cut, and what it
    /// left to him (`MuseumCrop`).
    func refreshCropReview() async {
        guard isOwner, !isGuest else { return }
        if let value = try? await backend.cropReview(), value != cropReview { cropReview = value }
    }

    /// "Kolekcja prywatna": the works the owner added from his photographs,
    /// in the order chosen for them, the frame's too.
    func refreshOwnWorks() async {
        guard isOwner, !isGuest else { return await refreshOwnWorksUnsorted() }
        var found: [ItemSummary] = []
        while true {
            let page: ItemPage
            do {
                page = try await backend.ownWorksPage(offset: found.count, limit: 400)
            } catch BackendError.http(status: 404, _) {
                return await refreshOwnWorksUnsorted()  // a server from before 1.145.5xx
            } catch {
                return
            }
            found += page.items
            if page.items.isEmpty || found.count >= page.total { break }
        }
        found = found.filter(\.isOwnWork)
        if found != ownWorks { ownWorks = found }
        if let sort = try? await backend.ownWorksSort(), sort != ownWorksSort { ownWorksSort = sort }
    }

    /// "Sortuj" → a key or a way round: the works in that order at once.
    func sortOwnWorks(_ sort: PlaylistSort) async {
        let before = ownWorksSort
        ownWorksSort = sort
        do {
            ownWorksSort = try await backend.sortOwnWorks(sort)
        } catch {
            ownWorksSort = before
            show(error)
            return
        }
        await refreshOwnWorks()
    }

    /// The last added first, as before the server sorted them.
    private func refreshOwnWorksUnsorted() async {
        // Pages of 200, the most the server gives at once: a limit of 500
        // was refused (422), and the list stayed empty (2026-11-16).
        var query = LibraryQuery()
        query.kinds = [.own]
        query.sources = ["upload"]
        query.sort = "recent"
        query.limit = 200
        var found: [ItemSummary] = []
        while true {
            query.offset = found.count
            guard let page = try? await backend.items(query) else { return }
            found += page.items
            if page.items.count < query.limit || found.count >= page.total { break }
        }
        found = found.filter(\.isOwnWork)
        if found != ownWorks { ownWorks = found }
    }

    /// A work of his own added or changed: its card in "Kolekcja prywatna" at once.
    func ownWorkChanged(_ item: Item) {
        ItemPeeks.keep(item)
        let summary = item.summary
        if let at = ownWorks.firstIndex(where: { $0.id == item.id }) {
            ownWorks[at] = summary
        } else {
            ownWorks.insert(summary, at: 0)
        }
        cardShows(item, changed: true)
        libraryChanged()
    }

    /// "Zrób zdjęcie ponownie", the last step: the server cuts the new
    /// photograph and keeps it in the old one's place, some six seconds
    /// of a 48 MP one on the NAS. The way there closes at once (Mateusz
    /// 2026-11-16 21:48 UTC: "gdy wybieram „Dalej” to bardzo długo ekran
    /// stoi z kręcącym się kółeczkiem obok „Dalej”") and this goes on
    /// behind the work's card, which says so (`ownRetaking`) and takes
    /// the work as kept (`ownRetaken`). `single`: the photograph from the
    /// front as it was taken, not the scan ("Na wprost").
    func retakeOwnWork(itemID: String, _ photo: OwnPhotoCut, single: Bool = false) {
        ownRetaking.insert(itemID)
        Task {
            defer { ownRetaking.remove(itemID) }
            do {
                if single { try await backend.keepOwnFirstPhoto(token: photo.token) }
                let updated = try await backend.retakeOwnWork(itemID: itemID, photo)
                ownWorkChanged(updated)
                ownRetaken[itemID] = updated
            } catch {
                show(error)
            }
        }
    }

    /// A work of his own deleted ("Usuń z katalogu").
    func deleteOwnWork(_ id: String) async -> Bool {
        do {
            try await backend.deleteItem(id: id)
        } catch {
            show(error)
            return false
        }
        ownWorks.removeAll { $0.id == id }
        libraryChanged()
        return true
    }

    /// Several works of his own deleted at once ("Zaznacz" in "Kolekcja
    /// prywatna", Mateusz 2026-12-08: "możliwość masowego usuwania"), one
    /// after another; those the server refused stay. Returns how many went.
    func deleteOwnWorks(_ ids: [String]) async -> Int {
        var gone: Set<String> = []
        var failed: Error?
        for id in ids {
            do {
                try await backend.deleteItem(id: id)
                gone.insert(id)
            } catch {
                failed = error
            }
        }
        if let failed { show(failed) }
        guard !gone.isEmpty else { return 0 }
        ownWorks.removeAll { gone.contains($0.id) }
        libraryChanged()
        return gone.count
    }

    /// Propozycje dnia as the server has them (made once a day; the first
    /// ask of a day may take a few seconds on the NAS).
    func refreshDayPicks() async {
        guard let value = try? await backend.daySuggestions(), value != dayPicks else { return }
        dayPicks = value
        guard !value.items.isEmpty else { return }
        keptPicksCover = value.cover
        if !demoMode { DayPicksCache.save(value, server: serverURL) }
    }

    /// "Kolekcja prywatna" among the cards' ids: it is not a playlist, but
    /// is moved among them and the server keeps its place in the order.
    static let ownWorksCard = -1

    /// The cards of Playlisty in order: the playlists, with "Kolekcja
    /// prywatna" where it was put once there is a work of his own, and
    /// without "Historia przesłanych" while it is empty (Mateusz 2026-11-25).
    var cards: [Int] {
        var ids = playlists.map(\.id)
        if !ownWorks.isEmpty { ids.insert(Self.ownWorksCard, at: min(ownWorksAt ?? ids.count, ids.count)) }
        let hidden = Set(playlists.filter(\.isHiddenCard).map(\.id))
        return hidden.isEmpty ? ids : ids.filter { !hidden.contains($0) }
    }

    /// `ids` as moved among the cards shown, with the cards not shown back
    /// where they were (after the card they followed), so arranging the
    /// shown ones never drops their place.
    private func withUnshownCards(_ ids: [Int]) -> [Int] {
        let unshown = playlists.filter(\.isHiddenCard).map(\.id)
        guard !unshown.isEmpty else { return ids }
        var full = ids
        let before = playlists.map(\.id)
        for id in unshown where !full.contains(id) {
            guard let at = before.firstIndex(of: id) else { continue }
            if let prev = before[..<at].last(where: { full.contains($0) }), let i = full.firstIndex(of: prev) {
                full.insert(id, at: i + 1)
            } else {
                full.insert(id, at: 0)
            }
        }
        return full
    }

    /// The cards shown in this order at once (while one is moved).
    func showCards(_ ids: [Int]) {
        let byID = Dictionary(playlists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let list = ids.compactMap { byID[$0] }
        if list.map(\.id) != playlists.map(\.id) { playlists = list }
        if let at = ids.firstIndex(of: Self.ownWorksCard) {
            let place = ids[..<at].filter { byID[$0] != nil }.count
            setOwnWorksAt(place)
        }
    }

    private func setOwnWorksAt(_ place: Int?) {
        guard place != ownWorksAt else { return }
        ownWorksAt = place
        if !demoMode { UserDefaults.standard.set(place, forKey: "ownWorksAt") }
    }

    /// The cards in Playlisty in this order: at once here, then kept by the
    /// server (each person's own); back as the server has them if it fails.
    func arrangeCards(_ shown: [Int]) async {
        let ids = withUnshownCards(shown)
        showCards(ids)
        do {
            setPlaylists(try await backend.arrangePlaylists(ids: ids))
        } catch {
            show(error)
            await refreshPlaylists()
        }
    }

    /// Where the server's order puts "Kolekcja prywatna": after the
    /// playlists before it there (new ones come after the arranged ones).
    private func placeOwnWorks(_ order: [Int]) {
        guard let at = order.firstIndex(of: Self.ownWorksCard) else {
            setOwnWorksAt(nil)
            return
        }
        let before = Set(order[..<at])
        setOwnWorksAt(playlists.filter { before.contains($0.id) }.count)
    }

    /// A playlist as its page just loaded it: its card in Playlisty shows
    /// the same count (a smart playlist's is worked out afresh when opened;
    /// the card showed 9 works of a page's 19, Mateusz 2026-11-13).
    func noteOpened(_ summary: PlaylistSummary) {
        guard let at = playlists.firstIndex(where: { $0.id == summary.id }), playlists[at] != summary else { return }
        var updated = playlists
        updated[at] = summary
        setPlaylists(updated)
    }

    /// The playlists as the server sent them, kept for the next launch.
    private func setPlaylists(_ value: [PlaylistSummary]) {
        playlists = value
        if !demoMode { PlaylistsCache.save(value, server: serverURL) }
    }

    /// The hidden works as the server sent them, kept for the next launch:
    /// the "Ukryte" card shows its cover at once, not "brak".
    private func setHidden(_ value: [ItemSummary]) {
        hidden = value
        if !demoMode { HiddenCache.save(value, server: serverURL) }
    }

    /// The server's words to search by, asked once; `fresh` asks again (a
    /// group opening: the server may have been updated while the app ran).
    func loadVocabulary(fresh: Bool = false) async {
        guard fresh || vocabulary.isEmpty else { return }
        if let value = try? await backend.vocabulary(), value != vocabulary { vocabulary = value }
    }

    /// Polish names of the vocabulary's terms by key.
    var termNames: [String: String] {
        Dictionary(vocabulary.map { ($0.key, $0.name) }, uniquingKeysWith: { first, _ in first })
            .merging(likeTitles) { term, _ in term }
    }

    /// While a picture waits for the frame ("Czeka na ramkę"), look now and
    /// then whether it woke (the button, its alarm): the server sends the
    /// picture as soon as the frame's app asks, and the bar follows it.
    func followWaiting() async {
        while !Task.isCancelled, player?.delivery?.isWaiting == true {
            try? await Task.sleep(for: .seconds(8))
            if Task.isCancelled { return }
            await refreshPlayer()
            if let value = try? await backend.status(refresh: false) { status = value }
            if player?.progress?.active == true { trackProgress() }
        }
    }

    /// A change of the schedule while the app is open: its bar and swap
    /// come up as for a picture sent from the app. Waits for the change
    /// (or the end of a timed hold), then for the server's scheduler, which
    /// looks every 30 s.
    func followSchedule() async {
        guard let player, player.hold?.forever != true,
              let due = When.date(player.hold?.until ?? player.nextChangeAt)
        else { return }
        let wait = due.timeIntervalSinceNow
        guard wait > -60 else { return }
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        for _ in 0 ..< 30 {
            if Task.isCancelled || progressTask != nil { return }
            if let value = try? await backend.progress(), value.active {
                trackProgress()
                return
            }
            try? await Task.sleep(for: .seconds(3))
        }
        if !Task.isCancelled { await refreshPlayer() }
    }

    /// After an action the server renders and pushes in the background;
    /// follow it until the panel has the picture. The bar goes on through
    /// the panel's redraw on its own.
    func followPlayer() async {
        working = true
        defer { working = false }
        trackProgress(expectingStart: true)
        for attempt in 0 ..< 90 {
            try? await Task.sleep(for: .seconds(attempt == 0 ? 0.4 : 1.5))
            await refreshPlayer()
            if player?.busy != true { break }
        }
        if let error = player?.lastError, !error.isEmpty { notices.fail("Nie udało się wysłać obrazu", error) }
    }

    /// Poll the server's progress while a picture is on its way. With
    /// `expectingStart` the run may not have begun yet (the request was just
    /// sent), so an idle or finished state is not the end at first.
    func trackProgress(expectingStart: Bool = false) {
        if expectingStart { progressTask?.cancel() } else if progressTask != nil { return }
        progressTask = Task { [weak self] in
            await self?.pollProgress(expectingStart: expectingStart)
        }
    }

    private func pollProgress(expectingStart: Bool) async {
        let awake = BackgroundTime()
        defer { awake.end() }
        let started = Date.now
        var seenActive = false
        var first: DisplayProgress?  // with `expectingStart`, maybe the run before
        let clock = ContinuousClock()
        var beat = clock.now  // a steady second, whatever a request takes: the bar glides
        while !Task.isCancelled, Date.now.timeIntervalSince(started) < 300 {
            guard let value = try? await backend.progress() else { break }  // older server
            if Task.isCancelled { return }
            if let first, value.startedAt != first.startedAt {
                seenActive = true  // a new run, even if it ended between two polls
            }
            first = first ?? value
            if value.active {
                seenActive = true
                displayProgress = value
                await liveActivity.show(value)
            } else if seenActive || !expectingStart || Date.now.timeIntervalSince(started) > 20 {
                if seenActive { await finishProgress(value) }
                break
            }
            beat = max(beat + .seconds(1), clock.now)
            try? await Task.sleep(until: beat, clock: clock)
        }
        if !Task.isCancelled {
            displayProgress = nil
            progressTask = nil
            await settleLiveActivity()
        }
    }

    private func finishProgress(_ value: DisplayProgress) async {
        displayProgress = value
        if value.isWaiting {
            await refreshPlayer()
            await liveActivity.wait(value, until: player?.delivery?.asleepUntilAt)
        } else {
            liveActivity.finish(value)
        }
        if value.isDone {
            await refreshPlayer()
            try? await Task.sleep(for: .seconds(2.5))
        } else {
            try? await Task.sleep(for: .seconds(5))  // long enough to read why
        }
    }

    /// The work's thumbnail made small enough for a Live Activity; nil
    /// without one in a few seconds (the card then goes without it).
    func activityPicture(_ itemID: String) async -> Data? {
        guard let request = backend.request(for: .thumb(itemID)) else { return nil }
        let image = await withTaskGroup(of: UIImage?.self) { group in
            group.addTask { try? await ImageLoader.shared.image(for: request, maxPixel: 264, priority: .high) }
            group.addTask {
                try? await Task.sleep(for: .seconds(3))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        return image.flatMap(ActivityPicture.data(from:))
    }

    /// The send bar's push token, on the server (`SendLiveActivity.onToken`).
    func followSendOnLockScreen(title: String, token: String) async {
        try? await backend.followSend(title: title, activityToken: token, sandbox: PushCenter.sandbox)
    }

    /// The app is open (again): Lock Screen cards whose work is over go,
    /// also any that iOS left up past their time or an earlier run of the
    /// app left behind. Cards still under way stay and are settled after.
    func tidyLiveActivities() {
        liveActivity.tidy()
        studyActivity.tidy()
    }

    /// The Lock Screen card after a run, or when the app is back: on while
    /// a picture is under way or waits for the frame, its result otherwise.
    func settleLiveActivity() async {
        guard liveActivity.isRunning, progressTask == nil else { return }
        liveActivity.watchToken()
        guard let value = try? await backend.progress() else {
            liveActivity.finish(.idle)
            return
        }
        if value.active {
            trackProgress()
            return
        }
        await refreshPlayer()
        if player?.delivery?.isWaiting == true {
            var waiting = value
            waiting.stage = "waiting"
            if waiting.title.isEmpty {
                waiting.title = player?.current?.title ?? ""
                waiting.itemId = player?.current?.item?.id
            }
            await liveActivity.wait(waiting, until: player?.delivery?.asleepUntilAt)
        } else {
            liveActivity.finish(value)
        }
    }

    // MARK: Actions

    /// "Pokaż na ramce" on "Teraz": the picture browsed to, `offset` places
    /// from the one on the frame (back in the history, ahead in the queue),
    /// with its crop changed first. The neighbours go as "previous" and
    /// "next" would, so the playlist keeps its order. False if it failed.
    func present(itemID: String, offset: Int, framing change: FramingChange?) async -> Bool {
        do {
            if let change { _ = try await applyFraming(itemID: itemID, change) }
            switch offset {
            case 0: break  // a new crop: the server redraws the picture on its own
            case 1: try await backend.next()
            case -1: try await backend.previous()
            default: try await backend.show(itemID: itemID, hold: .untilNextChange)
            }
        } catch {
            show(error)
            return false
        }
        return true  // the bar follows it
    }

    /// Saves a crop edited in the app (or forgets it); the framing as the
    /// server has it now.
    /// The work's previews kept from before are dropped: the one without
    /// the crop in its address showed the old crop wherever it came up
    /// again (the study's "Na Twojej ramce", the card, "Teraz").
    func applyFraming(itemID: String, _ change: FramingChange) async throws -> FramingView {
        let saved: FramingView
        switch change {
        case let .save(orientation, crops):
            saved = try await backend.saveFraming(itemID: itemID, orientation: orientation, crops: crops)
        case let .reset(orientation):
            saved = try await backend.resetFraming(itemID: itemID, orientation: orientation)
        }
        let previews: [ImageRef] = [
            .framePreview(itemID, settings: settings),
            .framePreview(itemID, settings: settings, ownLook: false),
            .framePreview(itemID),
        ]
        ImageLoader.reframed(itemID, requests: previews.compactMap { backend.request(for: $0) })
        return saved
    }

    func releaseHold() async {
        do {
            player = try await backend.releaseHold()
            notices.done("Odpięto")
        } catch { show(error) }
    }

    /// Sends the work to the frame and follows it there; false if that
    /// failed (the error is on a card).
    @discardableResult
    func show(itemID: String, hold: HoldSpec) async -> Bool {
        do {
            try await backend.show(itemID: itemID, hold: hold)
        } catch {
            show(error)
            return false
        }
        await followPlayer()
        return player?.lastError?.isEmpty ?? true
    }

    /// "Pojawi się o 10:00" on the buttons of a work sent while the frame
    /// sleeps, until the frame shows it (or another one is sent); nil
    /// otherwise. Without a known wake: "Czeka na ramkę".
    func waitingLabel(for itemID: String) -> String? {
        guard let player, player.current?.item?.id == itemID,
              let delivery = player.delivery, delivery.isWaiting
        else { return nil }
        return When.clock(delivery.asleepUntilAt).map { "Pojawi się o \($0)" } ?? "Czeka na ramkę"
    }

    /// The line under "Teraz prezentowane" while the frame sleeps.
    private var firstShowsLine: String? {
        guard let delivery = player?.delivery, delivery.isWaiting, let at = When.at(delivery.asleepUntilAt)
        else { return nil }
        return "Pierwszy obraz pojawi się \(at)."
    }

    /// Whether the work was added with "Dodaj do kolejki" and waits its turn.
    func isQueued(_ itemID: String) -> Bool {
        player?.queued?.contains(itemID) ?? false
    }

    /// "Dodaj do kolejki": the work is the next one on the frame.
    func queueNext(itemID: String) async {
        do {
            try await backend.queueNext(itemID: itemID)
        } catch {
            show(error)
            return
        }
        await refreshPlayer()
        notices.done("W kolejce jako następne", player?.hold?.forever == true ? "Pojawi się po odpięciu obrazu." : nil)
    }

    func dequeue(itemID: String) async {
        do {
            player = try await backend.dequeue(itemID: itemID)
            notices.done("Usunięto z kolejki")
        } catch { show(error) }
    }

    /// "Następne" moved with a finger: the new order at once, the server's
    /// after it (a picture of the playlist put before a pick becomes one).
    func arrangeQueue(_ itemIDs: [String]) async {
        do {
            player = try await backend.arrangeQueue(itemIDs)
        } catch {
            show(error)
            await refreshPlayer()
        }
    }

    /// The work's own way on the frame, chosen on its tile in Teraz (nil:
    /// as the settings say). Its previews kept from before are dropped, as
    /// after a crop (`applyFraming`), and Teraz asked anew.
    func setFit(_ item: ItemSummary, _ fit: String?) async {
        do {
            try await backend.setFit(itemID: item.id, fit: fit)
        } catch {
            show(error)
            return
        }
        let previews: [ImageRef] = [.framePreview(item.id, settings: settings), .framePreview(item.id)]
        ImageLoader.reframed(item.id, requests: previews.compactMap { backend.request(for: $0) })
        await refreshPlayer()
        let how = fit.map(FrameFit.name) ?? "jak w ustawieniach"
        notices.done("„\(item.shownTitle)”: \(how)")
    }

    /// "Pomiń" on a picture waiting in the queue; false if it failed.
    func skip(_ summary: ItemSummary) async -> Bool {
        do {
            player = try await backend.skip(itemID: summary.id)
            notices.done("Pominięto „\(summary.shownTitle)”")
            return true
        } catch {
            show(error)
            return false
        }
    }

    func play(_ playlist: PlaylistSummary) async {
        do {
            try await backend.play(playlistID: playlist.id)
        } catch {
            show(error)
            return
        }
        settings?.playlistId = playlist.id
        notices.done("Teraz prezentowane: \(playlist.name)")
        await followPlayer()
        if let firstShowsLine { notices.done("Teraz prezentowane: \(playlist.name)", firstShowsLine) }
    }

    /// "Prezentuj na ramce" on "Kolekcja prywatna": his own works, as a
    /// playlist the server keeps for the frame (never among the cards).
    func playOwnWorks() async {
        do {
            try await backend.playOwnWorks()
        } catch {
            show(error)
            return
        }
        notices.done("Teraz prezentowane: \(OwnWorksCard.title)")
        await followPlayer()
        if let firstShowsLine { notices.done("Teraz prezentowane: \(OwnWorksCard.title)", firstShowsLine) }
    }

    /// "Propozycje" in Playlisty: back to the rotation from Discover.
    func playSuggestions() async {
        do {
            try await backend.playSuggestions()
        } catch {
            show(error)
            return
        }
        settings?.playlistId = nil
        notices.done("Teraz prezentowane: Propozycje dnia")
        await followPlayer()
        if let firstShowsLine { notices.done("Teraz prezentowane: Propozycje dnia", firstShowsLine) }
    }

    /// Propozycje dnia's cover in Playlisty: a work of each of the first four
    /// fours (before they load, the last ones seen; from an older server,
    /// the works next in the rotation of before).
    var suggestionCover: [RemoteItem] {
        if let dayPicks, !dayPicks.items.isEmpty { return dayPicks.cover }
        if !keptPicksCover.isEmpty { return keptPicksCover }
        let rows = suggestionRows ?? []
        return Array((rows.first { $0.key == "for-you" } ?? rows.first)?.items.prefix(4) ?? [])
    }

    /// Whether a work is in Ulubione: its last heart here, else as loaded.
    func liked(_ item: ItemSummary) -> Bool { hearts[item.id] ?? item.favorite }

    /// A tile's heart turned at once; back if the server says no. A museum's
    /// work joins the library with it (the server keeps a work once liked).
    func like(_ item: ItemSummary, _ favorite: Bool) async {
        guard !liking.contains(item.id) else { return }
        liking.insert(item.id)
        defer { liking.remove(item.id) }
        let before = hearts[item.id]
        hearts[item.id] = favorite
        if await setFavorite(item.id, favorite) == nil { hearts[item.id] = before }
    }

    @ObservationIgnored private var liking: Set<String> = []

    func setFavorite(_ id: String, _ favorite: Bool) async -> Item? {
        do {
            let item = try await backend.setFavorite(id: id, favorite)
            hearts[id] = item.favorite
            if player?.current?.item?.id == id { player?.current?.item = item }
            libraryChanged(afterHearts: true)
            return item
        } catch {
            show(error)
            return nil
        }
    }

    /// "Ukryj dzieło" and back ("Przywróć dzieło", also from "Ukryte").
    func setExcluded(_ id: String, _ excluded: Bool) async -> Item? {
        do {
            let item = try await backend.setExcluded(id: id, excluded)
            if excluded {
                notices.done("Ukryto dzieło", "Znajdziesz je w Playlistach, w Ukrytych.")
            } else {
                notices.done("Przywrócono dzieło")
            }
            libraryChanged()
            return item
        } catch {
            show(error)
            return nil
        }
    }

    /// A work joined or left playlists (Ulubione and smart ones): their
    /// tiles and counts, and the queue in "Teraz", which the server updates.
    /// `afterHearts`: a heart. A run of them is one refresh, a second after
    /// the last (each was three requests and two files written, while the
    /// next heart waited for a connection; the audit of 2026-11-14). The
    /// page looked at follows every one at once (`libraryRevision`).
    func libraryChanged(afterHearts: Bool = false) {
        libraryRevision += 1
        libraryRefresh?.cancel()
        libraryRefresh = Task {
            if afterHearts {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
            }
            await refreshPlaylists()
            await refreshPlayer()
        }
    }

    @ObservationIgnored private var libraryRefresh: Task<Void, Never>?

    func saveSettings(_ new: FrameSettings) async {
        let turned = settings?.screenKey != new.screenKey
        let restyled = settings?.presentationKey != new.presentationKey
        let remoded = settings?.powerMode != new.powerMode
        do {
            settings = try await backend.saveSettings(new)
            // A sleeping frame takes a new power mode on only when it wakes:
            // the status says so (DeviceStatus.modePending).
            if remoded { await refreshStatus(live: false) }
            if !turned, restyled {
                notices.done("Zapisano", "Nowy wygląd dostanie następny obraz.")
            } else {
                notices.done("Zapisano ustawienia")
            }
            if turned {
                // The server redraws the current picture for the turned screen.
                await followPlayer()
            } else {
                await refreshPlayer()
            }
        } catch { show(error) }
    }

    /// The frame's name in the app; empty goes back to the panel's own.
    func renameFrame(_ name: String) async {
        guard var new = settings else { return }
        let trimmed = String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(40))
        new.name = trimmed.isEmpty ? nil : trimmed
        do {
            settings = try await backend.saveSettings(new)
            notices.done(new.name.map { "Ramka nazywa się teraz „\($0)”" } ?? "Usunięto nazwę ramki")
        } catch { show(error) }
    }

    /// Saves the panel's address, PIN and MAC on the server, then checks
    /// whether the panel answers there.
    func savePanelConfig(_ update: PanelConfigUpdate) async {
        do {
            panelConfig = try await backend.savePanelConfig(update)
        } catch {
            show(error)
            return
        }
        await checkPanel(saved: "Zapisano ustawienia ekranu")
    }

    func resetPanelConfig() async {
        do {
            panelConfig = try await backend.resetPanelConfig()
        } catch {
            show(error)
            return
        }
        await checkPanel(saved: "Przywrócono ustawienia z serwera")
    }

    func loadSourceRequests() async {
        sourceRequests = try? await backend.sourceRequests()
    }

    /// A failed or cancelled ask keeps what is shown: Konfiguracja's own
    /// load is cancelled as one of its pages opens over it, and its nil
    /// emptied "Miejsce na serwerze" just opened for as long as the page's
    /// own ask took (Mateusz 2026-11-26: "najpierw pojawia się plansza z
    /// danymi a po sekundzie pusty ekran z wczytywaniem").
    func loadLibraryStorage() async {
        if let storage = try? await backend.libraryStorage() { libraryStorage = storage }
    }

    func loadCatalogueCounts() async {
        if let counts = try? await backend.catalogueCounts() { catalogueCounts = counts }
    }

    /// A failed or cancelled ask keeps what is shown (as `loadLibraryStorage`).
    func loadNightTasks() async {
        if let value = try? await backend.nightTasks() { nightTasks = value }
    }

    /// The night's tasks started now: `names`, or all of them for nil;
    /// `title` names them in the notice (a package's name). `seconds`: how
    /// long the whole way may take (the server shares it among the steps).
    func startNightTasks(_ names: [String]? = nil, title: String? = nil, seconds: Int? = nil) async {
        do {
            nightTasks = try await backend.startNightTasks(NightStart(tasks: names, seconds: seconds))
        } catch {
            show(error)
            await loadNightTasks()
            return
        }
        if let title {
            notices.done("Uruchomiono: \(title)")
        } else if let names, names.count == 1 {
            notices.done("Uruchomiono: \(nightTasks?.label(names[0]) ?? names[0])")
        } else if let seconds {
            notices.done("Uruchomiono cały ciąg: \(NightDuration.words(seconds))")
        } else {
            notices.done("Uruchomiono zadania nocne")
        }
    }

    /// A step of a work's way started now, all its tasks; `works`: about
    /// how many new works "Nowe dzieła" is to take in.
    func startNightStage(_ stage: NightTasks.Stage, works: Int? = nil) async {
        do {
            nightTasks = try await backend.startNightTasks(NightStart(stage: stage.key, works: works))
        } catch {
            show(error)
            await loadNightTasks()
            return
        }
        notices.done("Uruchomiono: \(stage.label)")
    }

    /// The night's hours: the server shares the night among its tasks by
    /// how long it is.
    func setNightHours(start: String, end: String) async {
        do {
            nightTasks = try await backend.setNightHours(NightHours(start: start, end: end))
        } catch {
            show(error)
            await loadNightTasks()
        }
    }

    func stopNightTasks() async {
        do {
            nightTasks = try await backend.stopNightTasks()
        } catch {
            show(error)
        }
    }

    /// A new limit for the catalogue's thumbnails or the originals; the
    /// frame.env value resets to it. A lower one is trimmed on the server in
    /// the background, measured anew a little later.
    func setLibraryLimit(catalogueMb: Int? = nil, originalsMb: Int? = nil) async {
        guard let old = libraryStorage else { return }
        let catalogue = catalogueMb.flatMap { $0 == old.catalogueMb ? nil : $0 }
        let originals = originalsMb.flatMap { $0 == old.originalsMb ? nil : $0 }
        guard catalogue != nil || originals != nil else { return }
        do {
            libraryStorage = try await backend.saveLibraryLimits(
                LibraryStorageUpdate(catalogueMb: catalogue, originalsMb: originals)
            )
        } catch {
            show(error)
            return
        }
        if let originals {
            notices.done("Oryginały mogą zająć do \(ByteSize.mb(originals))")
        } else if let catalogue {
            notices.done("Katalog może zająć do \(ByteSize.mb(catalogue))")
        }
        let lower = (catalogue ?? .max) < old.catalogueMb || (originals ?? .max) < old.originalsMb
        guard lower else { return }
        try? await Task.sleep(for: .seconds(8))
        await loadLibraryStorage()
    }

    func loadServerUpdate() async {
        if let value = try? await backend.serverUpdate() { serverUpdate = value }
    }

    /// The server asks the image registry and answers at once (newer servers);
    /// older servers, or one that cannot reach the registry, leave it to the
    /// helper, which pulls the newest image (a minute or more).
    func checkServerUpdate() async {
        let card = notices.begin("Szukam nowszej wersji serwera")
        do {
            serverUpdate = try await backend.checkServerUpdate()
        } catch {
            notices.fail(error, in: card)
            return
        }
        for _ in 0..<60 where serverUpdate?.busy ?? false {
            try? await Task.sleep(for: .seconds(3))
            guard let view = try? await backend.serverUpdate() else { continue }
            serverUpdate = view
            if !view.busy { break }
        }
        guard let view = serverUpdate, !view.busy else {
            notices.drop(card)
            return
        }
        if view.state == "failed" {
            notices.end(card, .error, "Nie udało się sprawdzić wersji serwera", view.error)
        } else if view.offersUpdate {
            notices.end(card, .info, "Jest nowsza wersja serwera", view.latestVersion.map { "Wersja \($0)." })
        } else {
            notices.end(card, .done, "Serwer jest aktualny")
        }
    }

    /// The helper replaces the server's container with the newest image; the
    /// server is away for about a minute and comes back as the new version
    /// (or as the old one, when the new one did not start).
    func updateServer() async {
        guard let before = serverUpdate else { return }
        let card = notices.begin("Aktualizuję serwer", "Na około minutę zniknie z sieci.")
        do {
            serverUpdate = try await backend.updateServer()
        } catch {
            notices.fail(error, in: card)
            return
        }
        updatingServer = true
        updatingServerFrom = before.version
        // From here on the server goes away for a while: other requests that
        // fail meanwhile are part of the update, not errors on screen.
        notices.serverRestarting(true)
        defer {
            updatingServer = false
            updatingServerFrom = nil
            notices.serverRestarting(false)
        }
        var wentAway = false
        let deadline = Date.now.addingTimeInterval(300)
        while Date.now < deadline {
            try? await Task.sleep(for: .seconds(3))
            guard let view = try? await backend.serverUpdate() else {
                if !wentAway {
                    notices.update(card, detail: "Serwer uruchamia się ponownie, to potrwa chwilę.")
                }
                wentAway = true
                continue
            }
            serverUpdate = view
            if view.busy {
                if wentAway { notices.update(card, detail: "Serwer wrócił, sprawdzam, czy działa.") }
                continue
            }
            if view.state == "failed" {
                notices.end(card, .error, "Aktualizacja serwera się nie udała", view.error)
                return
            }
            if wentAway || view.version != before.version {
                notices.end(card, .done, "Serwer zaktualizowany do wersji \(view.version)")
                await refreshAll()
                return
            }
            if !view.offersUpdate {
                notices.end(card, .done, "Serwer jest aktualny")
                return
            }
        }
        notices.end(card, .error, "Serwer nie wrócił po aktualizacji", "Sprawdź Container Manager na NAS-ie.")
    }

    func loadPanelApp() async {
        if let value = try? await backend.panelApp() { panelApp = value }
    }

    /// Points the panel's launcher at the Frame app and starts it (installs
    /// it when the frame has another version); a sleeping frame is woken first.
    func installPanelApp() async {
        let card = notices.begin("Uruchamiam aplikację Frame na ramce", "Śpiącą ramkę najpierw budzę.")
        do {
            panelApp = try await backend.installPanelApp()
            notices.end(card, .done, "Aplikacja Frame uruchomiona", "Za chwilę ramka sama poprosi o obraz.")
        } catch {
            notices.fail(error, in: card)
        }
        await refreshStatus(live: false)
    }

    /// Sends renewed Samsung certificates; the server signs the frame's app
    /// with them at once. Nil when they went in, else why not
    /// (`.authorChanged` when the author key differs from the stored one).
    func uploadPanelCertificates(_ upload: PanelCertificatesUpload) async -> CertificatesUploadError? {
        do {
            panelApp = try await backend.uploadPanelCertificates(upload)
            notices.done("Certyfikaty zapisane na serwerze", "Serwer podpisał nimi aplikację ramki.")
            await refreshStatus(live: false)
            return nil
        } catch let BackendError.http(status, body) where status == 409 {
            let said = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["detail"]
            return .authorChanged(said ?? "To inny certyfikat autora niż dotąd.")
        } catch {
            let (title, detail) = Notices.words(for: error)
            return .failed([title, detail].compactMap { $0 }.joined(separator: ". "))
        }
    }

    /// One request at a time: Konfiguracja's sections each ask every 20 s
    /// while open, and after each change; whoever asks while one is on its
    /// way gets that one's answer.
    func loadAiSettings() async {
        if let asked = aiSettingsLoad {
            await asked.value
            return
        }
        let load = Task {
            // A failed or cancelled ask keeps what is shown.
            if let value = try? await backend.aiSettings() { aiSettings = value }
        }
        aiSettingsLoad = load
        await load.value
        aiSettingsLoad = nil
    }

    @ObservationIgnored private var aiSettingsLoad: Task<Void, Never>?

    func loadAiSummary() async {
        if let value = try? await backend.aiSummary() { aiSummary = value }
    }

    func saveAiSettings(_ update: AiSettingsUpdate) async {
        do {
            aiSettings = try await backend.saveAiSettings(update)
        } catch {
            show(error)
        }
    }

    /// "Uruchom teraz" (Mateusz 2026-11-17): a use of the month's rest run
    /// now for `usd`, at the full price. True when it started.
    func startOnDemand(key: String, usd: Double) async -> Bool {
        do {
            aiSettings = try await backend.startOnDemand(key: key, usd: usd)
        } catch let BackendError.http(409, body) {
            let said = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["detail"]
            notices.fail("Nie uruchomiono", said)
            return false
        } catch {
            show(error)
            return false
        }
        notices.done("Uruchomione za \(Money.usd(usd))")
        return true
    }

    /// The curator's notes in the old styles: a random 500 written anew
    /// through Claude's Batch (Mateusz 2026-11-26).
    func rewriteOldNotes() async {
        do {
            aiSettings = try await backend.rewriteOldNotes()
        } catch let BackendError.http(409, body) {
            let said = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["detail"]
            notices.fail("Nie zamówiono", said)
            return
        } catch {
            show(error)
            return
        }
        notices.done("Zamówione", "Nowe notki w ciągu kilku godzin.")
    }

    /// A task's change on its page in Zadania.
    func saveTask(key: String, _ update: TaskUpdate) async {
        do {
            aiSettings = try await backend.saveTask(key: key, update: update)
        } catch let BackendError.http(409, body) {
            let said = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["detail"]
            notices.fail("Nie zapisano", said)
        } catch {
            show(error)
        }
    }

    func stopOnDemand(key: String) async {
        do {
            aiSettings = try await backend.stopOnDemand(key: key)
        } catch BackendError.http(404, _) {
            await loadAiSettings()  // it ended meanwhile
        } catch {
            show(error)
        }
    }

    /// True when the server checked the key with Anthropic and kept it.
    func saveAiKey(_ key: String) async -> Bool {
        do {
            aiSettings = try await backend.saveAiKey(key)
        } catch BackendError.http(400, _) {
            notices.fail("Anthropic nie przyjął klucza", "Sprawdź, czy skopiowano go w całości.")
            return false
        } catch BackendError.http(502, _) {
            notices.fail("Anthropic teraz nie odpowiada", "Spróbuj za chwilę.")
            return false
        } catch {
            show(error)
            return false
        }
        notices.done("Klucz zapisany")
        return true
    }

    func deleteAiKey() async {
        do {
            aiSettings = try await backend.deleteAiKey()
        } catch {
            show(error)
            return
        }
        notices.done("Usunięto klucz")
    }

    /// True when the server checked the key with Google and kept it.
    func saveGeminiKey(_ key: String) async -> Bool {
        do {
            aiSettings = try await backend.saveGeminiKey(key)
        } catch BackendError.http(400, _) {
            notices.fail("Google nie przyjął klucza", "Sprawdź, czy skopiowano go w całości.")
            return false
        } catch BackendError.http(502, _) {
            notices.fail("Google teraz nie odpowiada", "Spróbuj za chwilę.")
            return false
        } catch {
            show(error)
            return false
        }
        notices.done("Klucz zapisany")
        return true
    }

    func deleteGeminiKey() async {
        do {
            aiSettings = try await backend.deleteGeminiKey()
        } catch {
            show(error)
            return
        }
        notices.done("Usunięto klucz")
    }

    func loadSourceKeys() async {
        if let value = try? await backend.sourceKeys() { sourceKeys = value }
    }

    /// True when the source accepted the key and the server kept it.
    func saveSourceKey(_ source: SourceKey, key: String) async -> Bool {
        do {
            sourceKeys = try await backend.saveSourceKey(source.source, key: key)
        } catch BackendError.http(400, _) {
            notices.fail("Klucz odrzucony", "\(source.name) go nie przyjmuje. Sprawdź, czy skopiowano go w całości.")
            return false
        } catch BackendError.http(502, _) {
            notices.fail("\(source.name) teraz nie odpowiada", "Klucz nie został zapisany. Spróbuj za chwilę.")
            return false
        } catch {
            show(error)
            return false
        }
        notices.done("Klucz zapisany", source.name)
        return true
    }

    func deleteSourceKey(_ source: SourceKey) async {
        do {
            sourceKeys = try await backend.deleteSourceKey(source.source)
        } catch {
            show(error)
            return
        }
        notices.done("Usunięto klucz", source.name)
    }

    // MARK: Tailscale in the app

    /// The household's Tailscale key from the server, kept on the phone for
    /// the times away from home; the phone's node follows it.
    func syncTailnet() async {
        guard !demoMode else { return }
        // Older servers have no key: the node stays as it was.
        guard let found = try? await backend.tailnet() else { return }
        tailnetKey = found
        useTailnetKey(found.key)
        await placeServer(known: found.address)
    }

    /// The server's address in the tailnet: the one the server keeps; else
    /// the one this owner's phone already has (typed in before 1.113.1),
    /// handed over to the server; else found through this phone's node.
    private func placeServer(known: String?) async {
        if let known, !known.isEmpty {
            if known != remoteURL { useRemote(known) }
            return
        }
        if isOwner, let away = Self.serverAddress(remoteURL), let host = away.host(percentEncoded: false), Tailnet.isTailscale(host) {
            if let saved = try? await backend.saveTailnetAddress(remoteURL) { tailnetKey = saved }
            return
        }
        guard tailnetKey?.keySet == true else { return }
        await findServerInTailnet(announce: false)
    }

    /// Looks for the server among the tailnet's machines (also Konfiguracja
    /// → Serwer → "Szukaj ponownie"); the owner's phone tells the server, so
    /// every phone gets the address. True when found.
    @discardableResult
    func findServerInTailnet(announce: Bool) async -> Bool {
        guard !demoMode, !findingServer, let home = route?.home else { return false }
        guard Tailnet.shared.isEnabled else {
            if announce { notices.info("Tailscale w aplikacji jest wyłączony", "Włącz go, by aplikacja sama znalazła serwer.") }
            return false
        }
        findingServer = true
        defer { findingServer = false }
        let port = home.port ?? (home.scheme == "https" ? 443 : 80)
        guard let found = await Tailnet.shared.findServer(port: port, scheme: home.scheme ?? "http") else {
            if announce {
                notices.fail("Nie znaleziono serwera w Tailscale", "Sprawdź, czy NAS jest w Tailscale i czy klucz ma dostęp do portu \(port).")
            }
            return false
        }
        let address = found.absoluteString
        if address != remoteURL { useRemote(address) }
        if isOwner, tailnetKey?.address != address, let saved = try? await backend.saveTailnetAddress(address) {
            tailnetKey = saved
        }
        if announce { notices.done("Znaleziono serwer", found.host(percentEncoded: false)) }
        return true
    }

    /// Switches to another address in the tailnet without starting over:
    /// the route and the backend follow, the screens keep what they show.
    private func useRemote(_ address: String) {
        remoteURL = address
        UserDefaults.standard.set(address, forKey: Keys.remoteURL)
        guard !demoMode else { return }
        connect(demo: false, url: serverURL, remote: address, token: apiToken)
        serverPath = route?.active
    }

    private func useTailnetKey(_ key: String?) {
        guard !demoMode else { return }
        if KeychainStore.read(Keys.tailnetKey) != key { KeychainStore.write(Keys.tailnetKey, value: key ?? "") }
        Tailnet.shared.configure(key: key, remote: route?.remote, name: Tailnet.nodeName(for: me?.name))
    }

    /// Konfiguracja → Dostęp spoza domu: keeps the key on the server and
    /// joins the tailnet with it at once. True when the server kept it.
    func saveTailnetKey(_ key: String) async -> Bool {
        do {
            let saved = try await backend.saveTailnetKey(key)
            tailnetKey = saved
            useTailnetKey(saved.key)
        } catch let BackendError.http(400, body) {
            let detail = (try? JSONDecoder().decode([String: String].self, from: Data(body.utf8)))?["detail"]
            notices.fail("Klucz odrzucony", detail ?? "To nie jest klucz Tailscale.")
            return false
        } catch {
            show(error)
            return false
        }
        guard !demoMode, Tailnet.shared.current != .off else {
            notices.done("Klucz Tailscale zapisany")
            return true
        }
        switch await Tailnet.shared.warm() {
        case let .running(address):
            notices.done("Połączono z Tailscale", address)
            Task { await placeServer(known: tailnetKey?.address) }
        case let .failed(message):
            notices.fail("Klucz zapisany, Tailscale się nie połączył", message)
        default:
            notices.done("Klucz Tailscale zapisany")
        }
        return true
    }

    func deleteTailnetKey() async {
        do {
            let saved = try await backend.deleteTailnetKey()
            tailnetKey = saved
            useTailnetKey(saved.key)
        } catch {
            show(error)
            return
        }
        notices.done("Usunięto klucz Tailscale", "Telefony łączą się spoza domu tylko przez aplikację Tailscale.")
    }

    /// This phone's switch for the built-in Tailscale.
    func setTailnetEnabled(_ on: Bool) {
        Tailnet.shared.setEnabled(on)
        Task { await recheckServer() }
    }

    /// Starts the phone's node again now (Konfiguracja → "Połącz ponownie").
    func retryTailnet() async {
        Tailnet.shared.networkChanged()
        if case let .failed(message) = await Tailnet.shared.warm() {
            notices.fail("Tailscale się nie połączył", message)
        }
        await recheckServer()
    }

    /// Konfiguracja → "Kreatywny restaurator": nil when the server has none
    /// (older than this app), quietly.
    func restorerState() async -> RestorerState? {
        try? await backend.restorer()
    }

    /// The playlist's "…" → "Restauracja dzieł": nil when the server
    /// has none (older than this app), quietly.
    func restorerState(playlistID: Int) async -> RestorerState? {
        try? await backend.restorer(playlistID: playlistID)
    }

    /// The playlist's small works drawn again by Google's model through its
    /// Batch (Mateusz 2026-11-13, again 2026-12-01); `asked`: how many its
    /// line counted.
    func restorePlaylist(id: Int, asked: Int) async -> RestorerState? {
        do {
            let state = try await backend.restorePlaylist(id: id)
            ordered(max(asked - state.items, 0))
            return state
        } catch {
            show(error)
            return nil
        }
    }

    private func ordered(_ count: Int) {
        if count == 0 {
            notices.info("Nie ma czego odnawiać")
        } else {
            notices.done(
                "Zamówiono Restaurację: \(Names.works(count))",
                "Gotowe w ciągu doby. Dam znać powiadomieniem."
            )
        }
    }

    // MARK: Drawn again (held tiles in Odkrywaj, owner only)

    /// A new study of the day or artist of the week is being drawn: the
    /// held tile's menu waits for it.
    private(set) var drawingDaily = false
    private(set) var drawingWeekArtist = false

    /// Another study of the day for today, drawn by the server now;
    /// Discover shows it at once.
    func drawDailyAgain() async {
        guard !drawingDaily else { return }
        drawingDaily = true
        defer { drawingDaily = false }
        let card = notices.begin("Losuję inne Studium dnia")
        do {
            let drawn = try await backend.dailyAgain()
            await refreshDiscover(force: true)
            notices.end(card, .done, "Nowe Studium dnia", drawn.title)
        } catch {
            notices.drop(card)
            showDrawn(error, nothingLeft: "Na dziś nie ma innego dzieła", "Wszystkie pasujące były już Studium dnia w ostatnim roku.")
        }
    }

    /// Another artist of the week, drawn by the server now; Discover shows
    /// them at once.
    func drawWeekArtistAgain() async {
        guard !drawingWeekArtist else { return }
        drawingWeekArtist = true
        defer { drawingWeekArtist = false }
        let card = notices.begin("Losuję innego Artystę tygodnia")
        do {
            let drawn = try await backend.weekArtistAgain()
            await refreshDiscover(force: true)
            notices.end(card, .done, "Nowy Artysta tygodnia", drawn.name)
        } catch {
            notices.drop(card)
            showDrawn(error, nothingLeft: "Nie ma innego artysty na ten tydzień", "Żaden inny nie ma w bibliotece co najmniej 12 dzieł albo był już niedawno.")
        }
    }

    private func showDrawn(_ error: Error, nothingLeft: String, _ detail: String) {
        switch error {
        case BackendError.http(status: 409, body: _):
            notices.info(nothingLeft, detail)
        case BackendError.http(status: 404, body: _), BackendError.notFound:
            notices.warn("Serwer tego jeszcze nie umie", "Zaktualizuj serwer w Konfiguracji.")
        default:
            show(error)
        }
    }

    private func checkPanel(saved: String) async {
        guard panelConfig?.host != nil, panelConfig?.pinSet == true else {
            await refreshStatus(live: false)
            notices.done(saved)
            return
        }
        let card = notices.begin(saved, "Sprawdzam, czy ekran odpowiada")
        await refreshStatus(live: true)
        switch status?.device.reachable {
        case .some(true): notices.end(card, .done, saved, "Ekran odpowiada.")
        case .some(false) where status?.device.error?.contains("authentication") == true:
            notices.end(card, .error, "Ekran odrzucił PIN", "\(saved). Sprawdź PIN w menu ekranu.")
        case .some(false): notices.end(card, .warning, "Ekran nie odpowiada, może śpi", "\(saved).")
        case .none: notices.end(card, .done, saved)
        }
    }

    /// `sleepAfter`: woken only to check on it (see `checkStatus`).
    func wake(sleepAfter: Bool = false) async {
        let card = notices.begin("Budzę ramkę", "Na baterii trwa to do 3 minut")
        do {
            let result = try await backend.wake(sleepAfter: sleepAfter)
            if result.woke == true {
                notices.end(
                    card, .done, "Ramka się obudziła",
                    result.started == true ? "Aplikacja na niej wystartowała od nowa." : nil
                )
            } else if result.problem == "no_certificates" {
                notices.end(card, .error, Self.noCertificates.0, Self.noCertificates.1)
            } else if result.asleepUntil != nil || result.deepSleep == true {
                warnDeepSleep(
                    result.asleepUntilAt ?? status?.device.wakeAt,
                    off: status?.device.switchedOff == true,
                    lost: result.wifiLost == true,
                    in: card
                )
            } else if !result.sent, result.problem == nil, status?.device.switchedOff == true {
                warnDeepSleep(nil, off: true, in: card)
            } else if !result.sent {
                notices.end(card, .warning, "Brak adresu MAC ramki", "Ustaw go w Połączeniu z ekranem.")
            } else {
                notices.end(
                    card, .warning, "Ramka nie reaguje na budzenie",
                    "Na baterii bywa zawodny. Naciśnij przycisk na ramce."
                )
            }
            await refreshStatus(live: false)
        } catch {
            notices.fail(error, in: card)
        }
    }

    /// "Wyślij ponownie" on "Teraz": the picture that did not reach the frame.
    func pushAgain() async {
        working = true
        defer { working = false }
        trackProgress(expectingStart: true)
        do {
            let result = try await backend.pushAgain()
            if result.fetched == true {
                notices.done("Ramka pobrała obraz")
            } else if !result.pushed {
                notices.warn("Ramka nie odpowiada", "Obraz trafi na nią, gdy się obudzi.")
            } else {
                notices.fail("Ramka znowu nie pobrała obrazu")
            }
        } catch {
            show(error)
        }
        await refreshPlayer()
    }

    /// "Zapisz w Zdjęciach" on a work's screen: `framed`, in its frame.
    func saveToPhotos(_ item: Item, framed: Bool = false) async {
        let card = notices.begin(framed ? "Pobieram dzieło w ramie do Zdjęć" : "Pobieram obraz do Zdjęć")
        do {
            try await PhotoSaver.save(item, framed: framed, backend: backend)
            notices.end(card, .done, "Zapisano w Zdjęciach")
        } catch {
            notices.fail(error, in: card)
        }
    }

    /// "Uśpij ramkę": the app on the frame sleeps at its next question
    /// (within seconds when awake); on the charger only until its next wake.
    func sleepFrame() async {
        do {
            try await backend.sleep()
        } catch {
            show(error)
            return
        }
        notices.done(
            "Ramka zaśnie za kilka sekund",
            status?.device.powerSource == "ac"
                ? "Na zasilaczu obudzi się na najbliższą zmianę i znów nie będzie spać." : nil
        )
        await refreshStatus(live: false)
    }

    /// "Uruchom ponownie": the frame reboots and shows its picture again.
    func restartFrame() async {
        let card = notices.begin("Uruchamiam ramkę ponownie", "Śpiącą ramkę najpierw budzę.")
        do {
            let result = try await backend.restart()
            if result.woke == true {
                notices.end(card, .done, "Ramka uruchamia się ponownie", "Za 2–3 minuty znów pokaże obraz.")
            } else if result.problem == "no_certificates" {
                notices.end(card, .error, Self.noCertificates.0, Self.noCertificates.1)
            } else if result.asleepUntil != nil || result.deepSleep == true {
                warnDeepSleep(
                    result.asleepUntilAt ?? status?.device.wakeAt,
                    off: status?.device.switchedOff == true,
                    lost: result.wifiLost == true,
                    in: card
                )
            } else if !result.sent, status?.device.switchedOff == true {
                warnDeepSleep(nil, off: true, in: card)
            } else {
                notices.end(
                    card, .warning, "Ramka nie odpowiada",
                    "Naciśnij przycisk na ramce i spróbuj jeszcze raz."
                )
            }
            await refreshStatus(live: false)
        } catch {
            notices.fail(error, in: card)
        }
    }

    /// "Głęboki sen" for `hours`, or "Wyłącz ramkę" (`hours` nil).
    func restFrame(hours: Int?) async {
        let result: RestResult
        do {
            result = try await backend.rest(hours: hours)
        } catch {
            show(error)
            return
        }
        let later = result.applies == "at_wake"
        switch (When.at(result.until), later) {
        case let (at?, true):
            notices.done("Ramka śpi teraz bez Wi-Fi", "Przy najbliższej pobudce zaśnie głęboko do \(at).")
        case let (at?, false):
            notices.done("Ramka zaśnie bez Wi-Fi do \(at)", "Wcześniej obudzi ją tylko przycisk.")
        case (nil, true):
            notices.done("Ramka śpi teraz bez Wi-Fi", "Wyłączy się przy najbliższej pobudce.")
        case (nil, false):
            notices.done("Ramka wyłączy się za chwilę", "Włączysz ją przyciskiem na ramce.")
        }
        await refreshStatus(live: false)
    }

    /// An error on a card; a request cut short is no news.
    func show(_ error: Error) {
        notices.fail(error)
    }

    // MARK: Pictures that did not load

    /// The server has no picture of the work anywhere: grids leave it out.
    func pictureMissing(_ itemID: String) {
        guard !missingPictures.contains(itemID) else { return }
        missingPictures.insert(itemID)
    }

    /// The work's museum turns the server away for a while (503): grids
    /// leave it out for `seconds` (the server's Retry-After, or a few
    /// minutes), then show it again and ask once more.
    func picturePaused(_ itemID: String, for seconds: TimeInterval = 300) {
        let until = Date().addingTimeInterval(min(max(seconds, 60), 1800))
        pausedPictures = pausedPictures.filter { $0.value > Date() }
        pausedPictures[itemID] = until
    }

    /// Whether grids leave the work out: no picture of it anywhere, or not
    /// for now.
    func hidesPicture(_ itemID: String) -> Bool {
        if missingPictures.contains(itemID) { return true }
        guard let until = pausedPictures[itemID] else { return false }
        return until > Date()
    }

    /// Every picture on screen that failed tries again (a tap on one of them).
    func retryPictures() {
        pictureRetries += 1
    }

    /// The owner picks another copy for the work's picture, or its own back
    /// (`copyID` its own id): its thumbnail and previews follow at once.
    func chooseCopy(itemID: String, copyID: String) async throws -> Item {
        let updated = try await backend.chooseCopy(itemID: itemID, copyID: copyID)
        cardShows(updated, changed: true)
        return updated
    }

    /// Our restorer on the phone, when a card of a small picture opens
    /// (Mateusz 2026-11-27: „Wszystko.”, „telefon wykonuje poprawę. Od
    /// razu ja pokazuje a w tle wysyła na serwer”): drawn here
    /// (`PhoneRestorer`), shown at once on the card and every thumbnail,
    /// and sent to the server behind, which keeps it in place of the
    /// picture (and puts it in "Restaurator"). Goes on when the card is
    /// left. Nothing is said when it cannot be done: "…" still has PRO.
    func restoreOnPhone(_ item: Item) {
        guard drawingOnPhone.insert(item.id).inserted else { return }
        let id = item.id
        Task {
            defer { drawingOnPhone.remove(id) }
            do {
                async let plan = backend.restorePlan(itemID: id)
                async let source = backend.restoreSource(itemID: id)
                let (told, file) = try await (plan, source)
                let made = try await Task.detached(priority: .userInitiated) {
                    try PhoneRestorer.restore(file, look: told.look, kind: told.kind)
                }.value
                let shown = UIImage(cgImage: made.image)
                // A work shown with its colours corrected is drawn from its
                // picture as it came and corrected on the server after: it
                // is shown once the server has it.
                let plain = !PhonePicture.on(in: item.pictureVersion)
                if plain {
                    phoneDrawn = (id, shown, item.pictureVersion)
                    await phoneShows(item, on: false, picture: shown)
                }
                do {
                    let updated = try await backend.restoreDrawn(
                        itemID: id, jpeg: made.jpeg, columns: made.columns, rows: made.rows
                    )
                    // The drawing is now the work's picture: its version
                    // before the card hears of it, which drops any other.
                    if plain, phoneDrawn?.id == id { phoneDrawn = (id, shown, updated.pictureVersion) }
                    cardShows(updated, changed: true)
                    if plain, !PhonePicture.on(in: updated.pictureVersion) {
                        await phoneShows(updated, on: false, picture: shown, pending: false)
                    }
                    phoneRestored[id] = updated
                } catch {
                    if plain {
                        phoneForget(id)
                        if phoneDrawn?.id == id { phoneDrawn = nil }
                    }
                    throw error
                }
            } catch {
                if !error.isCancellation { Logger(subsystem: "Frame", category: "PhoneRestorer").info("\(id) not drawn: \(error)") }
            }
        }
    }

    /// "Restaurator Pro": the work sent to Google's model (within a day);
    /// what is left of this person's day follows.
    func restorePro(itemID: String) async throws -> ProOrder {
        let order = try await backend.restorePro(itemID: itemID)
        if me != nil, me?.proLeft != nil || order.left != nil { me?.proLeft = order.left }
        return order
    }

    /// The work as its card has it now (`changed`: the card just changed
    /// its copy, cut or cleaning): the tiles of lists loaded before show
    /// its marks so (`asOnCard`), and its pictures kept from before go
    /// (`pictureSeen`).
    func cardShows(_ item: Item, changed: Bool = false) {
        let marks = PictureMarks(item)
        if cardMarks[item.id] != marks { cardMarks[item.id] = marks }
        pictureSeen(item.id, copy: item.pictureVersion, changed: changed)
    }

    /// A list's tile with the picture's marks its card has had since.
    func asOnCard(_ tile: ItemSummary) -> ItemSummary { cardMarks[tile.id]?.on(tile) ?? tile }

    /// The work was seen showing `copy` ("" its own picture). When that is
    /// not the one it was seen with before (or `changed`), its thumbnail
    /// and previews kept from before are dropped: they showed the old
    /// picture, in other tones or with a frame round it (Mateusz
    /// 2026-11-04). A work first seen with a copy is had anew once too:
    /// its thumbnail may be from before the copy.
    func pictureSeen(_ itemID: String, copy: String, changed: Bool = false) {
        if let drawn = phoneDrawn, drawn.id == itemID, drawn.version != copy {
            phoneDrawn = nil  // another picture now: not to be shown as its drawing
        }
        if let made = phonePictures[itemID], !made.pending,
           made.base != PhonePicture.base(of: copy) || made.on != PhonePicture.on(in: copy) {
            phonePictures[itemID] = nil  // another picture, or switched elsewhere
        }
        let known = pictureVersions[itemID]
        guard changed || known != (copy.isEmpty ? nil : copy) else { return }
        pictureVersions[itemID] = copy.isEmpty ? nil : copy
        UserDefaults.standard.set(pictureVersions, forKey: Keys.pictureVersions)
        let refs: [ImageRef] = [
            .thumb(itemID),
            .image(itemID),  // the own picture in a larger file (2026-11-05)
            .framePreview(itemID, settings: settings),
            .framePreview(itemID, settings: settings, ownLook: false),
            .framePreview(itemID),
        ]
        ImageLoader.repictured(itemID, requests: refs.compactMap { backend.request(for: $0) })
        pictureChanges[itemID, default: 0] += 1
    }
}

/// A work's picture as the full screen made it (`AppModel.phonePictures`).
struct PhonePicture {
    /// `Item.pictureVersion` but for its cleaning: the picture it is of.
    let base: String
    /// With the colours corrected.
    let on: Bool
    let large: UIImage
    let small: UIImage
    /// The server has not said yes yet: a list from before does not take it away.
    var pending = true

    static let largeSide: CGFloat = 1800
    static let smallSide: CGFloat = 480

    static func base(of version: String) -> String {
        version.split(separator: "~", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? version
    }

    static func on(in version: String) -> Bool { version.contains("~") }
}

extension AppModel {
    /// The full screen shows `picture` for the work now (its colours
    /// switched): every thumbnail of it takes it at once.
    func phoneShows(_ item: Item, on: Bool, picture: UIImage, pending: Bool = true) async {
        let large = await Self.scaled(picture, to: PhonePicture.largeSide)
        let small = await Self.scaled(large, to: PhonePicture.smallSide)
        let base = PhonePicture.base(of: item.pictureVersion)
        phonePictures[item.id] = PhonePicture(base: base, on: on, large: large, small: small, pending: pending)
        if phonePictures.count > 12, let first = phonePictures.keys.first(where: { $0 != item.id }) {
            phonePictures[first] = nil
        }
        pictureChanges[item.id, default: 0] += 1
    }

    /// The server took the switch: lists from now on say so too.
    func phoneConfirmed(_ itemID: String) {
        phonePictures[itemID]?.pending = false
    }

    /// The server refused the switch: the work's own pictures again.
    func phoneForget(_ itemID: String) {
        guard phonePictures.removeValue(forKey: itemID) != nil else { return }
        pictureChanges[itemID, default: 0] += 1
    }

    /// The picture made on the phone for `ref`, if any: a thumbnail, the
    /// card's original (not a tile, which is cut otherwise).
    func phonePicture(for ref: ImageRef, maxPixel: CGFloat) -> UIImage? {
        switch ref {
        case let .thumb(id), let .image(id), let .original(id, _):
            guard let made = phonePictures[id] else { return nil }
            return maxPixel <= PhonePicture.smallSide ? made.small : made.large
        default:
            return nil
        }
    }

    private static func scaled(_ picture: UIImage, to side: CGFloat) async -> UIImage {
        let size = picture.size
        let long = max(size.width, size.height) * picture.scale
        guard long > side else { return picture }
        let ratio = side / long
        let target = CGSize(width: (size.width * picture.scale * ratio).rounded(),
                            height: (size.height * picture.scale * ratio).rounded())
        return await picture.byPreparingThumbnail(ofSize: target) ?? picture
    }
}

extension Error {
    /// URLSession says "anulowane" for a cancelled task: nothing went wrong.
    var isCancellation: Bool {
        if self is CancellationError { return true }
        return (self as? URLError)?.code == .cancelled
    }
}
