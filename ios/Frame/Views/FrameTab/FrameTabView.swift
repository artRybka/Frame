import SwiftUI

/// The frame itself: battery, charging, connection; schedule, presentation
/// and screen settings. How to reach the panel and the server, and where the
/// art comes from, sit behind the gear beside this page's button in "Ramka".
struct FrameTabView: View {
    @Environment(AppModel.self) private var model
    @State private var draft: FrameSettings?
    /// The settings `draft` was taken from: what changes elsewhere meanwhile
    /// (a playlist presented, the frame renamed) comes into it.
    @State private var base: FrameSettings?
    @State private var refreshing = false
    @State private var lastLook: Date?
    @State private var renaming = false
    @State private var newName = ""
    @State private var showingConnection = LaunchRoute.screen == "connection"
    @State private var confirmingOff = false
    @State private var confirmingUpdate = false
    @State private var checkingUpdate = false
    /// The Sieć tile was tapped: it says "Sprawdzam…" until the look is done
    /// (opening the tab only turns its badge).
    @State private var checking = false
    @State private var showingBattery = LaunchRoute.screen == "battery"

    private var device: DeviceStatus? { model.status?.device }

    /// In "Ramka" (the tab once called "Teraz", Mateusz 2026-11-23): pushed
    /// on its stack, no stack of its own.
    let embedded: Bool

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    var body: some View {
        if embedded {
            page
        } else {
            NavigationStack { page }
        }
    }

    private var page: some View {
        Group {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 28) {
                        deviceHero
                        statusGrid
                        appNotice
                        if draft != nil {
                            ScheduleSection(settings: binding).id("schedule")
                            PresentationSection(settings: binding).id("presentation")
                            // Only where the server keeps it.
                            if model.settings?.moulding != nil {
                                MouldingSection(
                                    moulding: Binding(get: { moulding }, set: { draft?.moulding = $0.id }),
                                    ref: model.player?.current.map { ImageRef.path($0.previewUrl) },
                                    aspect: model.isPortrait ? 9.0 / 16.0 : 16.0 / 9.0
                                ).id("moulding")
                            }
                        }
                    }
                    .pageWidth()
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 40)
                }
                .onChange(of: draft != nil, initial: true) { _, ready in
                    // CI screenshots
                    guard ready else { return }
                    let screen = LaunchRoute.screen
                    if screen == "moulding" { proxy.scrollTo("moulding", anchor: .center) }
                    if screen.hasPrefix("schedule") { proxy.scrollTo("schedule", anchor: .top) }
                    if screen.hasPrefix("presentation") || screen == "orientation" {
                        proxy.scrollTo("presentation", anchor: .top)
                    }
                }
            }
            .paperPage()
            // Pushed from "Ramka": no title over it (Mateusz 2026-11-25).
            .navigationTitle(embedded ? "" : "Ramka")
            .serverLinkBadge()
            .toolbar {
                // No gear (or a member's person) here: Konfiguracja and
                // "Mój dostęp" sit beside this page's button in "Ramka"
                // (Mateusz 2026-11-24).
                if let draft, draft != model.settings {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Zapisz") {
                            Task {
                                await model.saveSettings(edited(draft))
                                // As the server keeps it (e.g. times sorted).
                                self.draft = model.settings
                                base = model.settings
                            }
                        }
                        .fontWeight(.semibold)
                    }
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cofnij") {
                            self.draft = model.settings
                            base = model.settings
                        }
                    }
                }
            }
            .sheet(isPresented: $showingBattery) {
                if let device, let battery = device.battery {
                    BatteryView(
                        estimate: battery,
                        onBattery: device.powerSource == "battery" && device.charging != true,
                        economy: model.settings?.isEconomy == true,
                        charging: device.charging == true
                    )
                }
            }
            // In a task of its own: SwiftUI cancels the refresh's task when the
            // view changes under it ("Sprawdzam…"), and the requests with it.
            // Opened only by the "connection" launch route (CI screenshots).
            .sheet(isPresented: $showingConnection) {
                // A household member has no Konfiguracja (server: users.py).
                if model.isOwner { ConnectionSettingsView() } else { MyAccessView() }
            }
            .refreshable { await Task { await refresh() }.value }
            .onAppear {
                follow(model.settings)
                look()
                Task { await model.loadServerUpdate() }
            }
            .onChange(of: model.settings) { _, new in follow(new) }
            .task { await followFrame() }
            .alert("Nazwa ramki", isPresented: $renaming) {
                TextField("np. Salon", text: $newName)
                    .textInputAutocapitalization(.sentences)
                Button("Zapisz") { Task { await model.renameFrame(newName) } }
                if model.settings?.name != nil {
                    Button("Usuń nazwę") { Task { await model.renameFrame("") } }
                }
                Button("Anuluj", role: .cancel) {}
            } message: {
                Text(bound: "Tak ramka będzie się nazywać w aplikacji, najlepiej od miejsca, w którym wisi.")
            }
        }
    }

    private func startRenaming() {
        newName = FrameNames.place(model.settings?.name)
        renaming = true
    }

    private var frameName: String { model.frameName(.main) }

    /// The draft on the settings as they are now. Changes not saved yet
    /// stay; the rest follows (e.g. the playlist presented from Playlists).
    private func follow(_ settings: FrameSettings?) {
        guard let settings, settings != base else { return }
        if let draft, let base {
            self.draft = draft.rebased(from: base, onto: settings)
        } else {
            draft = Self.screenshotDraft(settings)
        }
        base = settings
    }

    /// CI screenshots: the schedule with a few times and the quiet hours on, or photos three to a board.
    private static func screenshotDraft(_ settings: FrameSettings) -> FrameSettings {
        var settings = settings
        switch LaunchRoute.screen {
        case "schedule":
            settings.changeTimes = ["07:00", "13:00", "19:30"]
            settings.quietStart = "22:00"
        case "schedule-economy":
            settings.powerMode = "economy"
            settings.changeTimes = ["07:00", "19:00"]
            settings.checkEveryHours = 4
            settings.checkQuietStart = "22:00"
            settings.checkQuietEnd = "07:00"
        case "presentation-photo":
            settings.photo.fit = "multi"
            settings.photo.multiCount = 3
            settings.photo.margin = Panel.margin(mm: 30)
        default:
            break
        }
        return settings
    }

    /// `draft`'s own changes, made on the settings as the app has them now.
    private func edited(_ draft: FrameSettings) -> FrameSettings {
        guard let base, let current = model.settings else { return draft }
        return draft.rebased(from: base, onto: current)
    }

    private var binding: Binding<FrameSettings> {
        Binding(
            get: { draft ?? .defaults },
            set: { draft = $0 }
        )
    }

    /// `checking`: a tap on the Sieć tile, which also wakes a frame asleep
    /// in the network; pulling to refresh only looks.
    private func refresh(checking: Bool = false) async {
        refreshing = true
        self.checking = checking
        lastLook = .now
        defer {
            refreshing = false
            self.checking = false
        }
        if checking {
            await model.checkStatus()
        } else {
            await model.followStatus()  // a sleep the server knows of shows at once
            await model.refreshStatus(live: true)
        }
        self.checking = false  // the tile shows what it found; the rest loads behind
        await model.refreshAll()
        await model.loadServerUpdate()
    }

    /// Opening the tab looks at the frame without waking it: the server asks
    /// it over MDC and, if it sleeps, whether it is still on the Wi-Fi. Not
    /// again within half a minute. What the server already knows shows
    /// first: a frame it knows asleep is "Czuwanie" at once, not after MDC
    /// gave up on it (2026-11-02). Such a frame is not asked at all: MDC
    /// and the Wi-Fi look took up to half a minute and told nothing new,
    /// and `followFrame` sees it wake (2026-11-02).
    private func look() {
        guard !refreshing, device?.configured == true else { return }
        if let lastLook, Date.now.timeIntervalSince(lastLook) < 30 { return }
        lastLook = .now
        Task {
            refreshing = true
            defer { refreshing = false }
            await model.followStatus()
            let known = model.status?.device.powerState
            guard known != "standby", known != "deep_sleep" else { return }
            await model.refreshStatus(live: true)
        }
    }

    /// While the tab is open, what the server knows every few seconds (the
    /// frame not asked): the frame going to sleep ("Uśpij ramkę", after
    /// "Sprawdź stan", by its plan) shows on the Sieć tile as it reports it.
    private func followFrame() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Self.followEvery))
            guard !Task.isCancelled else { return }
            if !refreshing, device?.configured == true { await model.followStatus() }
        }
    }

    private static let followEvery: Double = 10

    // MARK: Device

    /// The frame's look as it is being chosen below, before it is saved.
    private var moulding: FrameMoulding { FrameMoulding.named(draft?.moulding) ?? model.moulding }

    private var deviceHero: some View {
        HStack(spacing: 18) {
            // The screen's own proportions (2560 × 1440), as in "Teraz".
            FramedArtwork(
                ref: model.player?.current.map { ImageRef.path($0.previewUrl) },
                aspectRatio: model.isPortrait ? 9.0 / 16.0 : 16.0 / 9.0,
                moulding: moulding,
                placeholder: Theme.matWhite
            )
            .frame(width: moulding.standing(model.isPortrait ? 108 : 150, most: model.isPortrait ? 136 : 164))
            VStack(alignment: .leading, spacing: 4) {
                // Held (as a title is, `PressHold`): rename the frame. The
                // name is the owner's, so for others it is plain text.
                Text(bound: frameName)
                    .font(.serif(26, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .pressHold(enabled: model.isOwner, action: startRenaming)
                    .accessibilityAction(named: "Zmień nazwę") {
                        if model.isOwner { startRenaming() }
                    }
                Text(bound: connectionText)
                    .font(.subheadline)
                    .foregroundStyle(connectionColor)
                if model.isOwner, FrameNames.place(model.settings?.name).isEmpty { NameFrameButton(action: startRenaming) }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    /// The one sentence on what the frame does and how it wakes; the tiles
    /// under it only name the state (Sieć) and the power source (Zasilanie).
    private var connectionText: String {
        guard let device else { return "Brak danych" }
        if !device.configured { return "Podaj adres i PIN ekranu pod trybikiem, w ustawieniach ramki" }
        if let silent = appSilence { return "Ekran odpowiada · aplikacja milczy \(silent)" }
        switch device.powerState {
        case "online": return "Połączona · \(When.ago(device.lastSeen) ?? "teraz")"
        case "standby":
            return device.onNetwork == true ? "Śpi w sieci · wysyłka ją obudzi" : "Śpi · czeka na sygnał budzenia"
        case "deep_sleep":
            if device.switchedOff == true { return "Wyłączona · włączysz ją przyciskiem na ramce" }
            if let alarm = When.at(device.wakeAt) { return "Śpi bez Wi-Fi · pobudka \(alarm), wcześniej przycisk" }
            return "Śpi bez Wi-Fi · obudzi ją przycisk na ramce"
        case "offline":
            return device.onNetwork == false ? "Nie ma jej w sieci Wi-Fi" : "Nie odpowiada — śpi lub poza siecią"
        default: break  // a server before 0.12
        }
        switch device.reachable {
        case .some(true): return "Połączona · \(When.ago(device.lastSeen) ?? "teraz")"
        case .some(false): return "Nie odpowiada — śpi lub poza siecią"
        case .none: return "Nie sprawdzono"
        }
    }

    /// The frame answers the server over MDC, but its app has not asked for
    /// a picture for a while ("od 51 min"): nothing gets through then, so
    /// "Połączona" would mislead.
    private var appSilence: String? {
        guard device?.configured == true else { return nil }
        return When.since(device?.appSilentSince)
    }

    private var connectionColor: Color {
        if appSilence != nil { return Theme.warn }
        switch device?.powerState {
        case "online": return Theme.good
        case "standby", "deep_sleep": return Theme.inkSoft
        case "offline": return Theme.bad
        default: break
        }
        switch device?.reachable {
        case .some(true): return Theme.good
        case .some(false): return Theme.bad
        case .none: return Theme.inkSoft
        }
    }

    /// The Frame app on the panel is how pictures reach it: say so when it
    /// does not run yet, or when its certificates are about to expire.
    @ViewBuilder private var appNotice: some View {
        if let device, device.configured {
            if let pending = modePendingText(device) {
                NoticeRow(icon: "clock.arrow.circlepath", color: Theme.inkSoft, text: pending)
            }
            if let expires = device.certificatesExpireAt {
                NoticeRow(
                    icon: "exclamationmark.shield",
                    color: Theme.warn,
                    text: certificatesText(expires)
                )
            }
            if let silent = appSilence {
                NoticeRow(
                    icon: "exclamationmark.triangle",
                    color: Theme.warn,
                    text: "Dopóki aplikacja Frame na ramce milczy, nowy obraz nie dotrze. Serwer próbuje ją uruchomić; możesz też stuknąć kafelek Zasilanie → Uruchom aplikację ponownie."
                )
            } else if device.panelApp == false {
                NoticeRow(
                    icon: "app.badge",
                    color: Theme.inkSoft,
                    text: "Ramka nie uruchomiła jeszcze aplikacji Frame. Serwer sam ją uruchomi, gdy ramka się obudzi; możesz też zrobić to w menu kafelka Zasilanie."
                )
            }
        }
    }

    private var statusGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            Button {
                // Not disabled without an estimate (an older server): that would dim it.
                showingBattery = device?.battery != nil
            } label: {
                StatusTile(title: "Bateria", badge: device?.battery == nil ? nil : TileBadge(systemImage: "info")) {
                    BatteryRing(
                        level: device?.battery?.readLevel ?? device?.batteryLevel,
                        estimated: device?.battery?.level,
                        charging: device?.charging == true,
                        note: batteryNote
                    )
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Pokazuje, ile kosztuje czuwanie, sen, pobudka i zmiana obrazu")
            powerTile
            serverTile
            networkTile
        }
    }

    /// The Zasilanie tile: the power source; a tap opens the power menu.
    private var powerTile: some View {
        Menu {
            Button("Obudź ramkę", systemImage: "sun.max") { Task { await model.wake() } }
            // The rest is the owner's (Mateusz 2026-11-19: "Domownik bez
            // menu zasilania"; waking it harms nothing).
            if model.isOwner {
                Button("Uśpij ramkę", systemImage: "moon.zzz") { Task { await model.sleepFrame() } }
                Menu {
                    ForEach(Self.restChoices, id: \.hours) { choice in
                        Button(choice.label) { Task { await model.restFrame(hours: choice.hours) } }
                    }
                } label: {
                    Label("Głęboki sen", systemImage: "moon.stars")
                }
                Button("Uruchom aplikację ponownie", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await model.installPanelApp() }
                }
                Button("Uruchom ramkę ponownie", systemImage: "arrow.clockwise.circle") {
                    Task { await model.restartFrame() }
                }
                // The app reboots the panel: a silent one would not.
                .disabled(appSilence != nil)
                Divider()
                Button("Wyłącz ramkę", systemImage: "power", role: .destructive) { confirmingOff = true }
            }
        } label: {
            StatusTile(title: "Zasilanie", badge: TileBadge(systemImage: "power")) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: powerIcon)
                        .font(.title2)
                        .foregroundStyle(device?.charging == true ? Theme.warn : Theme.inkSoft)
                        .symbolEffect(.pulse, options: .repeating, isActive: device?.charging == true)
                    Text(bound: powerText).font(.headline).foregroundStyle(Theme.ink)
                    Text(bound: powerNote)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityHint("Otwiera menu zasilania ramki")
        .alert("Wyłączyć ramkę?", isPresented: $confirmingOff) {
            Button("Wyłącz", role: .destructive) { Task { await model.restFrame(hours: nil) } }
            Button("Anuluj", role: .cancel) {}
        } message: {
            Text(bound: "Ramka zaśnie bez Wi-Fi i sama się nie obudzi: obraz zostanie, ale nie zmieni się, a z aplikacji nie da się jej obudzić. Włączysz ją dopiero przyciskiem na ramce.")
        }
    }

    /// The Sieć tile: the state and the network; a tap checks the frame,
    /// waking it when it sleeps in the network.
    private var networkTile: some View {
        let state = network
        let busy = checking || model.wakingForStatus
        return Button {
            // Not disabled while the tab looks by itself: that would dim it.
            guard !refreshing else { return }
            Task { await refresh(checking: true) }
        } label: {
            StatusTile(title: "Sieć", badge: TileBadge(systemImage: networkAction.badge, working: refreshing)) {
                VStack(alignment: .leading, spacing: 6) {
                    if busy {
                        ProgressView()
                            .frame(height: 24)
                    } else if let arcs = state.arcs {
                        WifiStrengthIcon(arcs: arcs, color: state.color)
                            .accessibilityLabel(device?.wifi?.strength ?? "Wi-Fi")
                    } else {
                        Image(systemName: state.icon)
                            .font(.title2)
                            .foregroundStyle(state.color)
                    }
                    Text(bound: busy ? checkLabel : state.title)
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                    if !state.note.isEmpty {
                        Text(bound: state.note)
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                            .lineLimit(2)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(networkAction.hint)
    }

    /// What a tap on the Sieć tile will do, as `AppModel.checkStatus` does
    /// it: ↻ checks the frame, the rising sun wakes a frame the server knows
    /// asleep in the network (a wake costs battery), "i" only tells when a
    /// frame the signal cannot reach will wake (2026-11-02).
    private var networkAction: (badge: String, hint: String) {
        guard let device, device.configured else { return ("arrow.clockwise", "Sprawdza stan ramki") }
        if device.powerState == "deep_sleep" { return ("info", "Mówi, kiedy ramka obudzi się sama") }
        if device.onNetwork == false { return ("info", "Ramki nie ma w sieci Wi-Fi, sygnał budzenia nie dotrze") }
        if device.powerState == "standby" {
            return ("sunrise", "Budzi ramkę, by sprawdzić jej stan; potem znowu zaśnie")
        }
        return ("arrow.clockwise", "Sprawdza stan ramki i budzi ją, gdy nie odpowiada")
    }

    /// The Sieć tile: what the frame is doing, as far as the server can tell
    /// (the title: Online, Czuwanie, Głęboki sen...), with the network when
    /// the Frame app reads the Wi-Fi. Online, the Wi-Fi icon's arcs show how
    /// strong the signal is, yellow when weak.
    private var network: (icon: String, color: Color, title: String, note: String, arcs: Int?) {
        let (icon, color, title, note) = networkState
        let wifi = device?.wifi
        if wifi?.wrongNetwork == true {
            let note = wifi?.ssid.map { "połączona z \($0)" } ?? "inny adres niż zwykle"
            return ("wifi.exclamationmark", Theme.bad, "Obca sieć", note, nil)
        }
        guard device?.powerState == "online", let wifi, let arcs = wifi.arcs else {
            return (icon, color, title, note, nil)
        }
        return (icon, arcs <= 1 ? Theme.warn : color, title, wifi.ssid ?? note, arcs)
    }

    /// The Sieć tile's state; the note is only the network's name, the
    /// header says what the state means.
    private var networkState: (icon: String, color: Color, title: String, note: String) {
        guard let device, device.configured else {
            return ("wifi", Theme.inkSoft, "—", "ekran nie jest ustawiony")
        }
        let ssid = device.wifi?.ssid ?? ""
        switch device.powerState {
        case "online":
            return ("wifi", Theme.good, "Online", ssid)
        case "standby":
            return ("moon.zzz", Theme.inkSoft, "Czuwanie", ssid)
        case "deep_sleep":
            return ("wifi.slash", Theme.inkSoft, "Bez Wi-Fi", ssid)
        case "offline":
            if device.onNetwork == false {
                return ("wifi.exclamationmark", Theme.bad, "Poza siecią", ssid)
            }
            return ("wifi.exclamationmark", Theme.bad, "Brak odpowiedzi", ssid)
        default:
            return ("wifi", Theme.inkSoft, "Nie sprawdzono", "")
        }
    }

    /// The Serwer tile: the server's version and whether a newer one is out.
    /// A tap updates (after asking) or looks for one; where the app cannot
    /// update the server (Home Assistant, no helper) it opens the settings.
    private var serverTile: some View {
        let state = server
        return Button {
            guard model.isOwner, let update = model.serverUpdate, update.updater, !update.addon else {
                showingConnection = true
                return
            }
            if update.offersUpdate {
                confirmingUpdate = true
            } else if !update.busy, !model.updatingServer {
                Task {
                    checkingUpdate = true
                    await model.checkServerUpdate()
                    checkingUpdate = false
                }
            }
        } label: {
            StatusTile(title: "Serwer", badge: serverBadge) {
                VStack(alignment: .leading, spacing: 6) {
                    // The update's arrow and the spinner are the badge's.
                    Image(systemName: state.working || state.icon == "arrow.down.circle.fill" ? "server.rack" : state.icon)
                        .font(.title2)
                        .foregroundStyle(state.color)
                    Text(bound: state.title)
                        .font(.headline)
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(bound: state.note)
                            .foregroundStyle(state.color == Theme.ink ? Theme.ink : Theme.inkSoft)
                        if let detail = state.detail {
                            Text(bound: detail).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .font(.caption)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                }
            }
        }
        .buttonStyle(.plain)
        .confirmationDialog(
            "Aktualizować serwer do wersji \(model.serverUpdate?.latestVersion ?? "najnowszej")?",
            isPresented: $confirmingUpdate,
            titleVisibility: .visible
        ) {
            Button("Aktualizuj serwer") { Task { await model.updateServer() } }
        } message: {
            Text("Serwer zniknie na około minutę. Gdyby nowa wersja nie wystartowała, wróci obecna.")
        }
        .task {
            // CI screenshots: where the dialog points.
            guard LaunchRoute.confirm == "update" else { return }
            try? await Task.sleep(for: .seconds(3))
            confirmingUpdate = true
        }
    }

    /// What a tap on the Serwer tile does: update (the blue arrow), look
    /// for an update, or open the settings where the app cannot update it.
    private var serverBadge: TileBadge {
        guard model.isOwner, let update = model.serverUpdate, update.updater, !update.addon else {
            return TileBadge(systemImage: "chevron.right")
        }
        if model.updatingServer || checkingUpdate || update.busy {
            return TileBadge(systemImage: "arrow.clockwise", working: true)
        }
        if update.offersUpdate { return TileBadge(systemImage: "arrow.down", prominent: true) }
        return TileBadge(systemImage: "arrow.clockwise")
    }

    /// The Serwer tile's state; `detail` goes on a line of its own under `note`.
    private var server: (icon: String, color: Color, title: String, note: String, detail: String?, working: Bool) {
        let version = model.serverUpdate?.version ?? model.status?.server.version ?? "—"
        guard let update = model.serverUpdate else {
            return ("server.rack", Theme.inkSoft, version, "wersja serwera", nil, false)
        }
        if update.addon {
            return ("server.rack", Theme.inkSoft, version, "aktualizuje Home Assistant", nil, false)
        }
        if !update.updater {
            return ("server.rack", Theme.inkSoft, version, "aktualizacja na NAS-ie", nil, false)
        }
        let latest = update.latestVersion ?? "nowsza"
        if model.updatingServer || update.state == "updating" {
            // The new server answers while the helper still waits to see it
            // stay up: by then `version` is the new one.
            let from = update.updatingFrom ?? model.updatingServerFrom ?? version
            let detail = version == update.latestVersion ? "sprawdzam, czy działa" : "wróci za minutę"
            return ("arrow.triangle.2.circlepath", Theme.ink, "\(from) → \(latest)", "aktualizuję", detail, true)
        }
        if checkingUpdate || update.state == "checking" || update.pending == "check" {
            return ("arrow.triangle.2.circlepath", Theme.inkSoft, version, "sprawdzam…", nil, true)
        }
        let checked = When.ago(update.checkedAt).map { "sprawdzono \($0)" }
        if update.offersUpdate {
            // "do" and the version stay together, so in the narrow tile it
            // wraps as "Dostępna aktualizacja / do 1.111.2".
            let note = update.latestVersion.map { "Dostępna aktualizacja do\u{00A0}\($0)" } ?? "Dostępna aktualizacja"
            return ("arrow.down.circle.fill", Theme.ink, version, note, nil, false)
        }
        if update.state == "failed" {
            return ("exclamationmark.triangle", Theme.warn, version, "nie udało się", checked, false)
        }
        return ("server.rack", Theme.inkSoft, version, "aktualny", checked, false)
    }

    /// Under the battery level: how long it lasts at the schedule set, as a
    /// range while the costs are still mostly assumed; on the charger
    /// whether it charges (Zasilanie says "Zasilacz").
    private var batteryNote: String {
        if device?.charging == true { return "ładuje się" }
        switch device?.powerSource {
        case "ac": return (device?.batteryLevel ?? 0) >= 95 ? "naładowana" : ""
        case "battery":
            if let battery = device?.battery, let days = battery.days {
                // Kept on one line: "7–" and "12 dni" apart read as a mistake.
                return "ok. " + BatteryText.unbroken(BatteryText.span(days, low: battery.daysLow, high: battery.daysHigh))
            }
            guard let days = device?.batteryDays else { return "mierzę zużycie" }
            return "ok. " + BatteryText.span(days, low: nil, high: nil)
        default: return ""
        }
    }

    private var powerIcon: String {
        if device?.charging == true { return "bolt.fill" }
        guard device?.powerSource == "battery" else { return "powerplug.portrait" }
        return switch device?.battery?.level ?? device?.batteryLevel ?? 100 {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }

    private var powerText: String {
        switch device?.powerSource {
        case "ac": "Zasilacz"
        case "battery": "Na baterii"
        default: "Nieznane"
        }
    }

    /// On the charger the frame never sleeps; on battery how it sleeps is
    /// the mode's (the header says what it does now).
    private var powerNote: String {
        switch device?.powerSource {
        case "ac": return "nie śpi, zmiany od razu"
        case "battery": return model.settings?.isEconomy == true ? "tryb Oszczędny" : "tryb Online"
        default: return "zmiany według harmonogramu"
        }
    }

    private var checkLabel: String {
        model.wakingForStatus ? "Budzę ramkę…" : "Sprawdzam…"
    }

    /// "Głęboki sen" lengths: up to three days.
    private static let restChoices: [(hours: Int, label: String)] = [
        (6, "6 godzin"), (12, "12 godzin"), (24, "1 dzień"), (48, "2 dni"), (72, "3 dni"),
    ]
}

struct StatusTile<Content: View>: View {
    let title: String
    /// In the corner of a tile that does something when tapped.
    var badge: TileBadge?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow(title)
            content
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .overlay(alignment: .topTrailing) {
            if let badge { badge.padding(10) }
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline.opacity(0.7)))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// The round mark in a tile's corner saying what a tap does: ⏻ the power
/// menu, ↻ a check, a blue arrow an update; a spinner while it works.
struct TileBadge: View {
    let systemImage: String
    var prominent = false
    var working = false
    var fill: Color = Theme.mat

    var body: some View {
        ZStack {
            Circle().fill(prominent ? Theme.ink : fill)
            if working {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(prominent ? Theme.card : Theme.ink)
            }
        }
        .frame(width: 30, height: 30)
        .accessibilityHidden(true)
    }
}

struct BatteryRing: View {
    /// The last level read from the frame.
    let level: Int?
    /// Asleep the frame reads nothing: its level now, estimated by the server
    /// from what it has done since `level` was read. The ring then ends at the
    /// estimate, cut square with a thin gap, the part used since the reading
    /// in a lighter shade after it, and the number is grey instead of black.
    var estimated: Int? = nil
    let charging: Bool
    /// Under the level: how long it lasts, "na zasilaczu"...
    let note: String

    private var shown: Int? { estimated.map { min($0, level ?? $0) } ?? level }
    private var fraction: Double { Double(shown ?? 0) / 100 }
    private var readFraction: Double { estimated == nil ? fraction : Double(level ?? 0) / 100 }
    /// Whether the estimate lies below the reading, so part of the ring is
    /// the lighter "used since the reading".
    private var showsUsed: Bool { fraction > 0 && readFraction > fraction }
    private var color: Color {
        guard let shown else { return Theme.inkSoft }
        if charging { return Theme.warn }
        return shown <= 15 ? Theme.bad : shown <= 35 ? Theme.warn : Theme.good
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Theme.mat, lineWidth: 9)
                // Used since the last reading, by the estimate: under the
                // solid arc, which ends where the battery likely is now.
                Circle()
                    .trim(from: 0, to: readFraction)
                    .stroke(color.opacity(0.32), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.8), value: readFraction)
                if showsUsed {
                    // Round at the top, cut square at the estimate, so the
                    // lighter part starts right there and is not hidden
                    // under a round end when only a few percent were used.
                    Circle()
                        .fill(color)
                        .frame(width: 9, height: 9)
                        .offset(y: -32)
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.8), value: fraction)
                    // A thin gap in the card's colour where the two meet.
                    Rectangle()
                        .fill(Theme.card)
                        .frame(width: 2, height: 11)
                        .offset(y: -32)
                        .rotationEffect(.degrees(360 * fraction))
                        .animation(.easeOut(duration: 0.8), value: fraction)
                } else {
                    Circle()
                        .trim(from: 0, to: fraction)
                        .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.8), value: fraction)
                }
                if charging {
                    Image(systemName: "bolt.fill").font(.callout).foregroundStyle(color)
                }
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 2) {
                Text(shown.map { "\($0)%" } ?? "—")
                    .font(.serif(28, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(estimated == nil ? Theme.ink : Theme.inkSoft)
                    .contentTransition(.numericText())
                    .accessibilityLabel(accessibilityLevel)
                Text(bound: note).font(.caption).foregroundStyle(Theme.inkSoft)
            }
        }
    }

    private var accessibilityLevel: String {
        guard let shown else { return "brak odczytu" }
        guard estimated != nil, let level else { return "\(shown)%" }
        return "około \(shown)%, szacunek od ostatniego odczytu \(level)%"
    }
}

/// The Wi-Fi icon with as many arcs lit as the signal is strong (0–3) and
/// the rest faint, as on the iPhone; the size of a `.title2` symbol.
struct WifiStrengthIcon: View {
    let arcs: Int
    let color: Color
    /// Its size over the Sieć tile's, drawn at that size.
    var scale: CGFloat = 1
    /// The arcs the signal does not reach.
    var unlit: Color = Theme.hairline

    private static let radii: [CGFloat] = [7, 12.5, 18]

    var body: some View {
        ZStack {
            Circle()
                .fill(color)
                .frame(width: 5.4 * scale, height: 5.4 * scale)
                .position(x: 15 * scale, y: 21 * scale)
            ForEach(Self.radii.indices, id: \.self) { index in
                // From up-left to up-right: a Circle's trim starts at three
                // o'clock and runs clockwise.
                Circle()
                    .trim(from: 0.625, to: 0.875)
                    .stroke(index < arcs ? color : unlit, style: StrokeStyle(lineWidth: 3.4 * scale, lineCap: .round))
                    .frame(width: Self.radii[index] * 2 * scale, height: Self.radii[index] * 2 * scale)
                    .position(x: 15 * scale, y: 21 * scale)
            }
        }
        .frame(width: 30 * scale, height: 24 * scale)
    }
}

// MARK: - Settings sections

struct ScheduleSection: View {
    @Environment(AppModel.self) private var model
    @Binding var settings: FrameSettings

    private let everyDays: [(Int, String)] = [(1, "codziennie"), (2, "co 2 dni"), (3, "co 3 dni")]
    private let maxTimes = 12

    private var albums: [PlaylistSummary] { model.playlists.filter { $0.kind == .album } }
    private var playingAlbum: PlaylistSummary? { albums.first { $0.id == settings.playlistId } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Harmonogram")

            Card {
                powerModePicker
                Divider()
                row("Zmiana") {
                    Picker("Zmiana", selection: $settings.changeEveryDays) {
                        ForEach(everyDays, id: \.0) { days, label in Text(label).tag(days) }
                    }
                    .labelsHidden()
                }
                Divider()
                changeTimesEditor
                Divider()
                if settings.isEconomy {
                    checksPicker
                    Divider()
                }
                pills
                if settings.isEconomy {
                    checkQuietHours
                    wakeStrip
                } else {
                    quietHours
                }
            }
            .tint(Theme.ink)
        }
    }

    /// Shuffle and quiet hours side by side; the quiet hours' times are in a
    /// row under them.
    private var pills: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if let album = playingAlbum?.album {
                    TogglePill(title: album.order.title, systemImage: "photo.stack", isOn: .constant(false))
                        .disabled(true)
                } else {
                    TogglePill(title: "Losowo", systemImage: "shuffle", isOn: $settings.shuffle)
                }
                if settings.isEconomy {
                    // Economy has its own quiet hours, for the checks only.
                    TogglePill(title: "Cisza nocna", systemImage: "moon.stars", isOn: checkQuietEnabled)
                        .disabled(!hasChecks || settings.checkQuietEnd == nil)
                } else {
                    TogglePill(title: "Cisza nocna", systemImage: "moon.stars", isOn: quietEnabled)
                }
            }
            if playingAlbum?.album != nil {
                Text(bound: "Album ma własną kolejność zdjęć; zmienisz ją w jego playliście.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
    }

    @ViewBuilder private var quietHours: some View {
        if settings.quietStart != nil {
            HStack(spacing: 8) {
                Text("Cisza nocna od").foregroundStyle(Theme.inkSoft)
                ChangeTimeChip(
                    label: settings.quietStart ?? "22:00",
                    time: time(\.quietStart, fallback: "22:00"),
                    accessibilityName: "Cisza nocna od"
                )
                Text("do \(settings.quietEnd ?? "—")").foregroundStyle(Theme.inkSoft)
                Spacer(minLength: 0)
            }
            .font(.subheadline)
            Text(bound: "Trwa do najbliższej zmiany. Na baterii ramka śpi wtedy bez Wi-Fi, a zdjęcia wysłane w nocy pokaże rano.")
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
        }
    }

    /// Online: the frame listens on the Wi-Fi while asleep. Economy: on
    /// battery it sleeps with the Wi-Fi off and wakes itself by its clock
    /// (on the charger it works as online).
    private var powerModePicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tryb pracy").foregroundStyle(Theme.ink)
            Picker("Tryb pracy", selection: powerMode) {
                Text("Online").tag("online")
                Text("Oszczędny").tag("economy")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            // After "Zapisz": the sleeping frame switches only when it wakes.
            if let device = model.status?.device, device.modePending == settings.powerMode,
               let pending = modePendingText(device) {
                NoticeRow(icon: "clock.arrow.circlepath", color: Theme.inkSoft, text: pending)
            }
        }
    }

    private var powerMode: Binding<String> {
        Binding(
            get: { settings.powerMode ?? "online" },
            set: { mode in
                settings.powerMode = mode
                if settings.checkEveryHours == nil { settings.checkEveryHours = 0 }
            }
        )
    }

    private let checkOptions: [(Int, String)] = [
        (0, "wyłączone"), (1, "co godzinę"), (2, "co 2 godziny"), (3, "co 3 godziny"), (4, "co 4 godziny"),
        (6, "co 6 godzin"),
    ]

    private var hasChecks: Bool { (settings.checkEveryHours ?? 0) > 0 }

    /// Economy: short wakes between the changes, only for what was sent from the app.
    private var checksPicker: some View {
        row("Sprawdzenia") {
            Picker("Sprawdzenia", selection: checkEvery) {
                ForEach(checkOptions, id: \.0) { hours, label in Text(label).tag(hours) }
            }
            .labelsHidden()
        }
    }

    private var wakeStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            WakeStrip(
                changes: settings.changeMinutes,
                checks: settings.checkMinutes,
                quiet: hasChecks ? settings.checkQuiet : nil
            )
            Text(bound: wakeNote)
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
        }
    }

    /// Economy: the night without checks, from–to; the changes still wake the frame.
    @ViewBuilder private var checkQuietHours: some View {
        if hasChecks, settings.checkQuietEnd != nil, settings.checkQuietStart != nil {
            // Two times in a row: "Od" alone when 12-hour times leave no room.
            ViewThatFits(in: .horizontal) {
                checkQuietRow("Cisza nocna od")
                checkQuietRow("Od")
            }
            .font(.subheadline)
        }
    }

    private func checkQuietRow(_ label: String) -> some View {
        HStack(spacing: 8) {
            Text(bound: label).foregroundStyle(Theme.inkSoft).fixedSize()
            ChangeTimeChip(
                label: settings.checkQuietStart ?? "22:00",
                time: time(\.checkQuietStart, fallback: "22:00"),
                accessibilityName: "Cisza nocna od"
            )
            Text("do").foregroundStyle(Theme.inkSoft).fixedSize()
            ChangeTimeChip(
                label: settings.checkQuietEnd ?? "07:00",
                time: time(\.checkQuietEnd, fallback: "07:00"),
                accessibilityName: "Cisza nocna do"
            )
            Spacer(minLength: 0)
        }
    }

    private var checkQuietEnabled: Binding<Bool> {
        Binding(
            get: { hasChecks && settings.checkQuietStart != nil },
            set: { on in settings.checkQuietStart = on ? "22:00" : nil }
        )
    }

    private var checkEvery: Binding<Int> {
        Binding(get: { settings.checkEveryHours ?? 0 }, set: { settings.checkEveryHours = $0 })
    }

    private var wakeNote: String {
        let changes = settings.changeMinutes.count
        let checks = settings.checkMinutes.count
        let count = changes + checks
        // Measured 2026-11-05 (ping): ~3.5 min of Wi-Fi for a change
        // (boot, the app, the picture, back to sleep); a check with nothing
        // to show boots and sleeps by itself after 5 idle minutes (app.js
        // AUTO_SLEEP: the panel refuses 2 and 3), ~5.5 min.
        let minutes = max(1, Int((Double(changes) * 3.5 + Double(checks) * 5.5).rounded()))
        let summary = "\(count) \(Names.wakes(count)) dziennie, Wi-Fi łącznie ok. \(minutes) min na dobę."
        guard let every = settings.checkEveryHours, every > 0 else { return summary }
        guard checks > 0 else {
            return "Przy tej ciszy nocnej nie wypada żadne sprawdzenie. "
                + "Wybierz krótszy odstęp albo skróć ciszę nocną. \(summary)"
        }
        let often = every == 1 ? "co godzinę" : "co \(every) \(Names.hours(every))"
        let quiet = settings.checkQuiet != nil ? ", poza ciszą nocną" : ""
        return "Sprawdza \(often) o pełnych godzinach doby\(quiet). "
            + "Obraz zmienia się tylko, gdy wysłałeś coś z aplikacji. \(summary)"
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(bound: title).foregroundStyle(Theme.ink)
            Spacer()
            content()
        }
    }

    /// The times of day the picture changes at, side by side: tapping one
    /// opens a wheel to change it, with "Usuń godzinę" under it.
    private var changeTimesEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(bound: changeTimesTitle).foregroundStyle(Theme.ink)
                Spacer()
                if settings.changeTimes.count < maxTimes {
                    Button {
                        settings.changeTimes = Self.sorted(
                            settings.changeTimes + [Self.nextFreeTime(after: settings.changeTimes)]
                        )
                    } label: {
                        Image(systemName: "plus")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Theme.paper)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Theme.ink))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Dodaj godzinę")
                }
            }
            FlowLayout(spacing: 8) {
                ForEach(settings.changeTimes.indices, id: \.self) { index in
                    ChangeTimeChip(
                        label: settings.changeTimes[index],
                        time: changeTime(at: index),
                        remove: settings.changeTimes.count > 1 ? { removeTime(at: index) } : nil
                    )
                }
            }
        }
    }

    private func removeTime(at index: Int) {
        guard settings.changeTimes.count > 1, settings.changeTimes.indices.contains(index) else { return }
        settings.changeTimes.remove(at: index)
    }

    private var changeTimesTitle: String {
        settings.changeTimes.count > 1 ? "Godziny zmiany obrazu" : "Godzina zmiany obrazu"
    }

    private func changeTime(at index: Int) -> Binding<Date> {
        Binding(
            get: { Self.date(settings.changeTimes.indices.contains(index) ? settings.changeTimes[index] : "07:00") },
            set: { date in
                // Sorted (and duplicates dropped) by the server on save, so
                // the row being edited does not jump away under the finger.
                guard settings.changeTimes.indices.contains(index) else { return }
                settings.changeTimes[index] = Self.hhmm(date)
            }
        )
    }

    static func sorted(_ times: [String]) -> [String] {
        Array(Set(times)).sorted()
    }

    /// A sensible new time: three hours after the last one, wrapping at midnight.
    static func nextFreeTime(after times: [String]) -> String {
        let minutes = times.compactMap { t -> Int? in
            let parts = t.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
        }
        var candidate = ((minutes.max() ?? 7 * 60) + 180) % (24 * 60)
        while minutes.contains(candidate) { candidate = (candidate + 60) % (24 * 60) }
        return String(format: "%02d:%02d", candidate / 60, candidate % 60)
    }

    private static func date(_ hhmm: String) -> Date {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        return Calendar.current.date(
            bySettingHour: parts.first ?? 0, minute: parts.dropFirst().first ?? 0, second: 0, of: .now
        ) ?? .now
    }

    private static func hhmm(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    private var quietEnabled: Binding<Bool> {
        Binding(
            get: { settings.quietStart != nil },
            set: { on in settings.quietStart = on ? "22:00" : nil }
        )
    }

    private func time(_ key: WritableKeyPath<FrameSettings, String?>, fallback: String) -> Binding<Date> {
        Binding(
            get: {
                let parts = (settings[keyPath: key] ?? fallback).split(separator: ":").compactMap { Int($0) }
                return Calendar.current.date(
                    bySettingHour: parts.first ?? 0, minute: parts.dropFirst().first ?? 0, second: 0, of: .now
                ) ?? .now
            },
            set: { date in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                settings[keyPath: key] = String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
            }
        )
    }
}

/// An on/off switch as a capsule with an icon: accent when on.
struct TogglePill: View {
    let title: String
    let systemImage: String
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { isOn.toggle() } label: {
            // Like the label buttons: outlined when off, filled with ink when on.
            HStack(spacing: 6) {
                Image(systemName: systemImage).font(.footnote.weight(.semibold))
                Text(bound: title)
                    .labelButtonType()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 8)
            .padding(.vertical, 13)
            .foregroundStyle(LabelButton.foreground(isOn))
            .background(LabelButton.background(isOn))
            .contentShape(LabelButton.shape)
            .opacity(isEnabled ? 1 : 0.42)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityValue(isOn ? "włączona" : "wyłączona")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// One time of day (a change, or where the quiet hours start or end);
/// tapping it opens a wheel, and "Usuń godzinę" when there is more than one.
struct ChangeTimeChip: View {
    let label: String
    @Binding var time: Date
    var remove: (() -> Void)?
    var accessibilityName = "Godzina"
    @State private var editing = false

    var body: some View {
        Button { editing = true } label: {
            // Outlined like a label button, filled while its wheel is open.
            Text(bound: label)
                .font(.body.weight(.medium))
                .monospacedDigit()
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .foregroundStyle(LabelButton.foreground(editing))
                .background(LabelButton.background(editing))
                .contentShape(LabelButton.shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(accessibilityName) \(label)")
        .popover(isPresented: $editing) {
            VStack(spacing: 0) {
                DatePicker("Godzina", selection: $time, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(width: 260)
                if let remove {
                    Divider()
                    Button(role: .destructive) {
                        editing = false
                        remove()
                    } label: {
                        Label("Usuń godzinę", systemImage: "trash")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.vermilion)
                }
            }
            .presentationCompactAdaptation(.popover)
        }
    }
}

struct PresentationSection: View {
    @Environment(AppModel.self) private var model
    @Binding var settings: FrameSettings
    @State private var target = LaunchRoute.screen == "presentation-photo" ? Target.photo : .art
    /// `settings` after a short pause, so a slider drag renders once.
    @State private var previewed: FrameSettings?
    /// What the preview shows for a kind the frame is not showing now: the
    /// last of that kind on the frame, else one drawn from the library.
    @State private var standIns: [Target: String] = [:]
    /// Kinds the library has nothing of.
    @State private var emptyKinds: Set<Target> = []
    /// Multi: the board of the photo previewed, drawn at once from the
    /// thumbnails (the server's preview of each grid took seconds).
    @State private var board: (key: BoardKey, board: PhotoBoard)?

    /// What a Multi board's photos and crops depend on: not the grid, nor
    /// the orientation (the board holds them all).
    struct BoardKey: Hashable {
        let id: String
        let margin: Double
        let mat: String
        let count: Int
        let random: Bool
        let chosen: [String]

        /// The same photos: a margin or mat just changed draws the old
        /// board until the new one comes.
        func samePhotos(_ other: BoardKey) -> Bool {
            id == other.id && count == other.count && random == other.random && chosen == other.chosen
        }
    }

    enum Target: String, CaseIterable {
        case art = "Sztuka"
        case photo = "Zdjęcia"
    }

    private var presentation: Binding<Presentation> {
        target == .art ? $settings.art : $settings.photo
    }

    private var isMulti: Bool { target == .photo && presentation.fit.wrappedValue == "multi" }

    private var isDescription: Bool { target == .art && presentation.fit.wrappedValue == "description" }

    /// The passe-partout's colour matters only where there is one: art in
    /// Passe-partout or Opis, photos in Passe-partout or Multi; its width
    /// is not Opis's to change.
    private var hasMat: Bool { presentation.fit.wrappedValue != "fill" }

    /// The caption is art's only: under the picture on a passe-partout, on
    /// a small white card on the picture when it fills the frame, and none
    /// in Opis, whose text says it all.
    private var labelTitle: String? {
        guard target == .art else { return nil }
        switch presentation.fit.wrappedValue {
        case "fit": return "Podpis pod dziełem"
        case "fill": return "Podpis na dziele"
        default: return nil
        }
    }

    /// The narrowest passe-partout the frame draws: Multi keeps a little
    /// board between the photos.
    private var minMillimetres: Double { isMulti ? Panel.photoMillimetres : 0 }

    /// The passe-partout's width in millimetres on the panel, in 5 mm steps.
    private var marginMillimetres: Binding<Double> {
        Binding(
            get: { max((Panel.millimetres(presentation.margin.wrappedValue) / 5).rounded() * 5, minMillimetres) },
            set: { presentation.margin.wrappedValue = Panel.margin(mm: $0) }
        )
    }

    private var matSwatches: some View {
        ForEach(MatSwatch.names, id: \.self) { name in
            MatSwatch(name: name, selected: presentation.mat.wrappedValue == name) {
                presentation.mat.wrappedValue = name
            }
        }
    }

    /// The picture on the frame, when the selected presentation applies to it.
    private var currentID: String? {
        guard let item = model.player?.current?.item else { return nil }
        return (item.kind == .photo) == (target == .photo) ? item.id : nil
    }

    private var previewID: String? { chosenPhotos.first ?? currentID ?? standIns[target] }

    /// Photos: the owner's sample photos (Konfiguracja → Przykładowe
    /// zdjęcia); Passe-partout and Wypełnij preview the first, Multi lays
    /// its board from them (Mateusz 2026-11-09: "te same zdjęcia zastosuj
    /// jako przykładowe w wizualizacji passe-partout i Wypełnij").
    private var chosenPhotos: [String] {
        guard target == .photo else { return [] }
        return settings.multiPhotos ?? []
    }

    /// A picture of `target`'s kind to preview: the last one on the frame,
    /// else a random one of the library, the owner's works first.
    private func drawStandIn() async {
        let target = target
        let photo = target == .photo
        if let last = model.player?.history.first(where: { ($0.kind == .photo) == photo }) {
            standIns[target] = last.id
            return
        }
        var query = LibraryQuery()
        query.kinds = photo ? [.photo] : [.artwork, .own]
        query.keptOnly = !photo
        query.sort = photo ? "recent" : "suitability"
        var pool: [String] = []
        do {
            pool = try await model.backend.items(query).items.map(\.id)
            if pool.isEmpty, query.keptOnly {
                query.keptOnly = false
                pool = try await model.backend.items(query).items.map(\.id)
            }
            // Photos sent once are not in the library's lists, only in theirs.
            if photo, let sent = model.playlists.first(where: { $0.name == PlaylistSummary.sentName && $0.isMine }) {
                pool += (try? await model.backend.playlist(id: sent.id).itemIds) ?? []
            }
        } catch {
            return  // no server now: the next visit tries again
        }
        if pool.isEmpty {
            emptyKinds.insert(target)
        } else {
            emptyKinds.remove(target)
            standIns[target] = pool.randomElement()
        }
    }

    private var presentationPath: WritableKeyPath<FrameSettings, Presentation> {
        target == .art ? \.art : \.photo
    }

    private func ref(_ settings: FrameSettings) -> ImageRef? {
        previewID.map { ImageRef.framePreview($0, settings: settings, ownLook: false) }
    }

    /// What the owner may try next, rendered ahead: the frame turned. Not
    /// on a Multi board: the phone draws its every grid and both
    /// orientations itself, and the renders ahead (one per grid) kept the
    /// server busy while the one asked for waited (2026-11-08).
    private var warmRefs: [ImageRef] {
        let shown = previewed ?? settings
        if isMulti { return [] }
        var turned = shown
        turned.orientation = shown.orientation == "portrait" ? "landscape" : "portrait"
        if turned.orientation == "portrait" { turned.rotation = 90 }  // as OrientationPicker sets it
        return [turned].compactMap(ref)
    }

    private func boardKey(_ settings: FrameSettings) -> BoardKey? {
        let photo = settings.photo
        guard target == .photo, photo.fit == "multi", let previewID else { return nil }
        return BoardKey(
            id: previewID, margin: photo.margin, mat: photo.mat, count: photo.multiCount, random: photo.multiRandom,
            chosen: settings.multiPhotos ?? []
        )
    }

    /// The board drawn for these settings: of the same photos.
    private var shownBoard: PhotoBoard? {
        guard let board, let key = boardKey(settings), board.key.samePhotos(key) else { return nil }
        return board.board
    }

    private func loadBoard() async {
        let shown = previewed ?? settings
        guard let key = boardKey(shown), let previewID else { return }
        if board?.key == key { return }
        guard let found = try? await model.backend.board(itemID: previewID, settings: shown, ownLook: false),
              !Task.isCancelled
        else { return }
        board = (key, found)
    }

    /// The frame with the picture on it, or, for the other kind, with one of
    /// that kind to try the settings on.
    private var preview: some View {
        let empty = previewID == nil && emptyKinds.contains(target)
        return PresentationPreview(
            ref: ref(previewed ?? settings),
            layout: PreviewLayout(portrait: settings.orientation == "portrait", presentation: presentation.wrappedValue),
            moulding: FrameMoulding.named(settings.moulding) ?? .white,
            warm: warmRefs,
            board: shownBoard
        ) {
            if empty {
                Text(bound: target == .photo ? "Brak zdjęć w bibliotece" : "Brak dzieł w bibliotece")
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.inkSoft)
                    .padding(8)
            }
        }
        .padding(.top, 2)
        .padding(.bottom, 10)  // room for its shadow
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Prezentacja")
            OrientationPicker(settings: $settings)
            preview
                .task(id: settings) {
                    // Only a slider waits: a tap renders at once.
                    let sliding = previewed.map {
                        $0.art.margin != settings.art.margin || $0.photo.margin != settings.photo.margin
                    } ?? true
                    if sliding { try? await Task.sleep(for: .milliseconds(450)) }
                    if !Task.isCancelled { previewed = settings }
                }
                .task(id: boardKey(previewed ?? settings)) { await loadBoard() }
                .task(id: "\(target.rawValue) \(model.player != nil)") {  // the history comes with the player
                    if model.player != nil, currentID == nil, standIns[target] == nil { await drawStandIn() }
                }
            Picker("Dla", selection: $target) {
                ForEach(Target.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            Card {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                    ForEach(target == .photo ? FitOption.photoModes : FitOption.modes, id: \.fit) { mode in
                        FitOption(
                            title: mode.title, fit: mode.fit, mat: MatSwatch.color(presentation.mat.wrappedValue),
                            darkMat: MatSwatch.isDark(presentation.mat.wrappedValue),
                            selected: presentation.fit.wrappedValue == mode.fit
                        ) {
                            presentation.fit.wrappedValue = mode.fit
                            if mode.fit == "fit", presentation.margin.wrappedValue == 0 {
                                presentation.margin.wrappedValue = target == .photo ? Panel.photoMargin : Panel.margin(mm: 20)
                            }
                            if mode.fit == "multi", presentation.margin.wrappedValue < Panel.photoMargin {
                                presentation.margin.wrappedValue = Panel.photoMargin
                            }
                        }
                    }
                }
                if isMulti {
                    Divider()
                    MultiSettings(presentation: presentation, portrait: settings.orientation == "portrait")
                }
                if hasMat {
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        Text(bound: isDescription ? "Kolor passe-partout" : "Kolor").foregroundStyle(Theme.ink)
                        HStack(spacing: 0) { matSwatches }
                    }
                    // Opis has one margin of its own, round its text and
                    // close-ups only (Mateusz 2026-12-17: "bez opcji modyfikacji").
                    if !isDescription {
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(bound: "Szerokość")
                                Spacer()
                                Text("\(Int(max(Panel.millimetres(presentation.margin.wrappedValue), minMillimetres).rounded())) mm")
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.inkSoft)
                            }
                            Slider(value: marginMillimetres, in: minMillimetres ... 80, step: 5)
                        }
                    }
                }
                if let title = labelTitle {
                    Divider()
                    Toggle(title, isOn: presentation.label)
                }
            }
            .tint(Theme.ink)
        }
    }
}

/// Miniature showing how a fit mode places a portrait picture on the frame.
struct FitOption: View {
    let title: String
    let fit: String
    var mat: Color = Theme.matWhite
    /// A black or deep board: the picture in the miniature is drawn light.
    var darkMat = false
    /// "Opis" with close-ups beside the work; a further frame has none.
    var closeUps = true
    let selected: Bool
    let action: () -> Void

    static let modes: [(fit: String, title: String)] = [
        ("fit", "Passe-partout"), ("fill", "Wypełnij"), ("description", "Opis"),
    ]

    /// Photos have their own framings (server: schedule.PHOTO_FITS).
    static let photoModes: [(fit: String, title: String)] = [
        ("fit", "Passe-partout"), ("fill", "Wypełnij"), ("multi", "Multi"),
    ]

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                ZStack {
                    Rectangle().fill(mat)
                    miniature
                }
                .aspectRatio(1, contentMode: .fit)  // square: the same for portrait and landscape frames
                .frame(height: 52)
                .whiteFrame(3, corner: 1)
                .miniatureChoice(selected)
                Text(bound: title)
                    .font(.caption2.weight(selected ? .bold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(Theme.ink)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var miniature: some View {
        let art = darkMat ? MatSwatch.lightArt : Theme.inkSoft.opacity(0.6)
        let lines = darkMat ? MatSwatch.lightArt : Theme.ink.opacity(0.55)
        switch fit {
        case "fill":
            Rectangle().fill(art)
        case "description":
            HStack(spacing: 4) {
                Rectangle().fill(art).frame(width: closeUps ? 14 : 24)
                VStack(alignment: .leading, spacing: 2) {
                    if closeUps { Rectangle().fill(art.opacity(0.7)) }
                    Spacer(minLength: 2)
                    ForEach([1.0, 0.9, 0.95, 0.6], id: \.self) { share in
                        GeometryReader { geo in
                            Rectangle().fill(lines).frame(width: geo.size.width * share, height: 1.5)
                        }
                        .frame(height: 1.5)
                    }
                }
                .padding(.vertical, 5)
                .padding(.trailing, 5)
            }
        case "multi":
            HStack(spacing: 4) {
                Rectangle().fill(art)
                VStack(spacing: 4) {
                    Rectangle().fill(art.opacity(0.8))
                    Rectangle().fill(art.opacity(0.8))
                }
                .frame(width: 12)
            }
            .padding(8)
        default:
            Rectangle().fill(art).padding(10)
        }
    }
}

extension View {
    /// A miniature of the frame hangs on the wall with a soft shadow; the
    /// chosen one casts a little more and wears a round check badge on its
    /// bottom right corner (sketch: zaznaczenie-miniatur, variant C).
    func miniatureChoice(_ selected: Bool) -> some View {
        shadow(color: .black.opacity(selected ? 0.30 : 0.20), radius: selected ? 6 : 3.5, y: selected ? 3.5 : 2)
            .overlay(alignment: .bottomTrailing) {
                if selected {
                    ZStack {
                        Circle().fill(Theme.card)
                        Circle().fill(Theme.ink).padding(2)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.card)
                    }
                    .frame(width: 20, height: 20)
                    .offset(x: 8, y: 8)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
                    .accessibilityHidden(true)
                }
            }
            .animation(.spring(duration: 0.25), value: selected)
    }
}

/// One passe-partout colour to choose.
struct MatSwatch: View {
    let name: String
    let selected: Bool
    let action: () -> Void

    static let names = ["white", "cream", "grey", "black", "picture", "picture_dark"]

    /// Boards a dark miniature picture would vanish on.
    static func isDark(_ name: String) -> Bool { name == "black" || name == "picture_dark" }

    /// The picture in a miniature on a dark board: a light warm grey.
    static let lightArt = Color(hex: 0x9C968D)

    static func color(_ name: String) -> Color {
        switch name {
        case "cream": Color(hex: 0xFBF3D3)  // the white swatch as mat._cream tints it
        case "grey": Color(hex: 0xAEADAA)
        case "black": Color(hex: 0x1F1E1C)
        case "picture": Color(hex: 0xE9DCCB)  // stands in for "a tint of the picture"
        case "picture_dark": Color(hex: 0x3A302C)  // the same, on a deep board
        default: Color(hex: 0xFBFAF7)
        }
    }

    static func title(_ name: String) -> String {
        switch name {
        case "cream": "Kremowe"
        case "grey": "Szare"
        case "black": "Czarne"
        case "picture": "Jasne"
        case "picture_dark": "Ciemne"
        default: "Białe"
        }
    }

    /// "Jasne" and "Ciemne" take their colour from each picture: a stand-in
    /// tint with the three Spectra inks on it, like the Kolor dots in Szukaj.
    private var fromPicture: Bool { name == "picture" || name == "picture_dark" }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                // A round sample of the board, like a framer's colour chip.
                Circle()
                    .fill(Self.color(name))
                    .overlay(Circle().strokeBorder(Theme.inkSoft.opacity(0.45), lineWidth: 0.75))
                    .overlay {
                        if fromPicture {
                            HStack(spacing: 2.5) {
                                ForEach([0, 1, 2], id: \.self) { ink in
                                    Circle().fill(Theme.iconSquares[ink]).frame(width: 5.5, height: 5.5)
                                }
                            }
                        }
                    }
                    .frame(width: 32, height: 32)
                    .overlay(
                        Circle()
                            .strokeBorder(selected ? Theme.ink : .clear, lineWidth: 2)
                            .padding(-4)
                    )
                    .padding(.top, 4)  // room for the ring
                Text(bound: Self.title(name))
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(Theme.ink)
            }
            .frame(maxWidth: .infinity)  // six in one row
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Passe-partout \(Self.title(name).lowercased())")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// How the frame hangs, above its preview: a switch like "Tryb pracy". A
/// portrait frame is the panel turned 90° to the right; the preview turns
/// with the same spring.
struct OrientationPicker: View {
    @Binding var settings: FrameSettings

    private var orientation: Binding<String> {
        Binding(
            get: { settings.orientation == "portrait" ? "portrait" : "landscape" },
            set: { value in
                withAnimation(.frameTurn) {
                    settings.orientation = value
                    if value == "portrait" { settings.rotation = 90 }
                }
            }
        )
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Just the switch: the frame icons say what it sets.
        Picker("Orientacja", selection: orientation) {
            segment("Pozioma", portrait: false).tag("landscape")
            segment("Pionowa", portrait: true).tag("portrait")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .sensoryFeedback(.selection, trigger: settings.orientation)
    }

    /// A segment of a system segmented control shows an image or a title,
    /// never both, so the frame icon and the word are drawn into one
    /// template image (the control tints it like its own titles).
    private func segment(_ title: String, portrait: Bool) -> some View {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let font = UIFont.preferredFont(forTextStyle: .footnote, compatibleWith: traits).withWeight(.medium)
        let text = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: UIColor.black])
        let textSize = text.size()
        let frame = portrait ? CGSize(width: 8.5, height: 13) : CGSize(width: 14, height: 9)
        let gap: CGFloat = 6
        let size = CGSize(width: ceil(frame.width + gap + textSize.width), height: ceil(max(frame.height, textSize.height)))
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            let box = CGRect(x: 0.75, y: (size.height - frame.height) / 2 + 0.75,
                             width: frame.width - 1.5, height: frame.height - 1.5)
            let path = UIBezierPath(roundedRect: box, cornerRadius: 1.5)
            path.lineWidth = 1.5
            UIColor.black.setStroke()
            path.stroke()
            text.draw(at: CGPoint(x: frame.width + gap, y: (size.height - textSize.height) / 2))
        }
        return Image(uiImage: image.withRenderingMode(.alwaysTemplate))
            .accessibilityLabel(title)
    }
}

private extension UIFont {
    func withWeight(_ weight: UIFont.Weight) -> UIFont {
        UIFont(descriptor: fontDescriptor.addingAttributes([.traits: [UIFontDescriptor.TraitKey.weight: weight]]),
               size: pointSize)
    }
}

/// Konfiguracja → Wyświetlanie dzieł, kept on this phone: the artwork on
/// the work's card and in the study a little brighter than the page
/// (`ArtGlow`), the full-screen viewer at full screen brightness.
struct ViewerSection: View {
    @AppStorage(ArtGlow.key) private var glow = true
    @AppStorage(ArtGlow.gainKey) private var gain = ArtGlow.defaultGain

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Wyświetlanie dzieł", subtitle: "Tylko w aplikacji na tym telefonie")
            Card {
                Toggle(isOn: $glow) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Jaśniejsze dzieła")
                        Text(bound: "Na karcie dzieła i w studium obraz świeci trochę jaśniej niż strona (na ekranach z HDR), a w pełnym ekranie telefon rozjaśnia ekran do końca.")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                .tint(Theme.ink)
                if glow {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Siła rozjaśnienia")
                            Spacer()
                            Text(bound: ArtGlow.label(gain))
                                .monospacedDigit()
                                .foregroundStyle(Theme.inkSoft)
                        }
                        Slider(value: $gain, in: ArtGlow.gains, step: 0.1) {
                            Text("Siła rozjaśnienia")
                        } minimumValueLabel: {
                            Text("Słabiej").font(.caption)
                        } maximumValueLabel: {
                            Text("Mocniej").font(.caption)
                        }
                        .tint(Theme.ink)
                        .accessibilityValue(ArtGlow.label(gain))
                        Text(bound: "Domyślnie 2,0×.")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
            }
        }
    }
}

/// Konfiguracja → Wyświetlanie: the whole app on its side, a trial until
/// he has seen it live (Mateusz 2026-12-03 12:00: "chyba muszę to zobaczyć
/// na żywo i zdecydować czy jest ok"). Kept on this phone. The quick
/// preview's two ways were chosen here until he chose the one (15:00).
struct TurningSection: View {
    @AppStorage(Turning.everywhereKey) private var everywhere = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Poziomo", subtitle: "Tylko w aplikacji na tym telefonie")
            Card {
                Toggle(isOn: $everywhere) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bound: "Cała aplikacja w poziomie (próba)")
                        Text(bound: "Odkrywaj, Playlisty, Ramka i Szukaj obracają się z telefonem, jak Galeria i karta dzieła.")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                .tint(Theme.ink)
                .onChange(of: everywhere) { Turning.everywhereSwitched() }
                // A page that kept laying itself out, stopped (`Settle`):
                // which, to say when something stood still on its side.
                if everywhere, let loops = LayoutLoops.summary {
                    Divider()
                    Text(bound: "Zatrzymane pętle układu: \(loops)")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
        }
    }
}

/// Switches for fun, kept on this phone (artists' first names in Polish,
/// `NameStyle`): in Konfiguracja and in a household member's "Mój dostęp".
struct FunSection: View {
    var body: some View {
        @Bindable var style = NameStyle.shared
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Dla zabawy", subtitle: "Tylko w aplikacji na tym telefonie")
            Card {
                Toggle(isOn: $style.polishFirstNames) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Polskie imiona artystów")
                        Text("Np. Paweł Cézanne, Wincenty van Gogh.")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                .tint(Theme.ink)
            }
        }
    }
}

/// Konfiguracja → Wyświetlanie: Galeria's gesture hints, the owner's switch
/// for everyone (`GalleryTips`; Mateusz 2026-12-07 22:27 UTC: "włączenie
/// przez ustawienia właściciela"). Saved as soon as switched; not shown
/// while the server has none to tell of (an older one).
struct GalleryHintsSection: View {
    @Environment(AppModel.self) private var model
    @State private var hints: GalleryHints?
    @State private var failed = false
    /// `GalleryTip.testing`.
    @AppStorage("galleryTipsTest") private var testing = false

    private func save(_ on: Bool) {
        guard let before = hints, before.on != on else { return }
        hints = GalleryHints(on: on)
        Task {
            do {
                hints = try await model.backend.saveGalleryHints(GalleryHints(on: on))
                failed = false
            } catch {
                hints = before
                failed = true
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let hints {
                SectionHeader(title: "Podpowiedzi w Galerii", subtitle: "U wszystkich domowników i gości, u Ciebie też")
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        Toggle(isOn: Binding(get: { hints.on }, set: { save($0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bound: "Podpowiedzi gestów")
                                Text(bound: "Mały dymek nad podpisem dzieła pokazuje gest, którego ktoś jeszcze nie użył, a dzieło lekko wykonuje jego ruch. Najwyżej jeden na wejście do Galerii. Pojedyncze stuknięcie dzieła podpowiada przytrzymanie.")
                                    .font(.caption)
                                    .foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .tint(Theme.ink)
                        Divider()
                        // The owner's look at every hint (Mateusz 2026-12-08:
                        // "opcje testu żeby Instrukcje pojawiały się na
                        // potrzeby ich obejrzenia i weryfikacji").
                        Toggle(isOn: $testing) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bound: "Test podpowiedzi")
                                Text(bound: "Tylko na tym telefonie: przy każdym wejściu do Galerii pokazuje po kolei wszystkie podpowiedzi, także już użyte, nawet gdy są wyłączone dla domowników.")
                                    .font(.caption)
                                    .foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .tint(Theme.ink)
                        if failed {
                            Text(bound: "Nie udało się zapisać. Spróbuj jeszcze raz.")
                                .font(.caption)
                                .foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
            }
        }
        .task { hints = try? await model.backend.galleryHints() }
    }
}

/// Konfiguracja → Wyświetlanie: the owner's joke in Galeria, for everyone and the
/// owner too (`GalleryJoke`). Saved as soon as changed; not shown while the
/// server has none to tell of (an older one).
struct GalleryJokeSection: View {
    @Environment(AppModel.self) private var model
    @State private var joke: GalleryJoke?
    @State private var failed = false

    private func save(_ change: (inout GalleryJoke) -> Void) {
        guard var new = joke else { return }
        change(&new)
        guard new != joke else { return }
        let before = joke
        joke = new
        Task {
            do {
                joke = try await model.backend.saveGalleryJoke(new)
                failed = false
            } catch {
                joke = before
                failed = true
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let joke {
                SectionHeader(title: "Żart w Galerii", subtitle: "U wszystkich domowników i gości, u Ciebie też")
                Card {
                    VStack(alignment: .leading, spacing: 14) {
                        Toggle(isOn: Binding(get: { joke.on }, set: { on in save { $0.on = on } })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Ożywiony autoportret")
                                Text(bound: "Po obejrzeniu ustawionej liczby dzieł jako kolejne dzieło przychodzi film. Dopóki gra, nie da się go przewinąć ani zamknąć.")
                                    .font(.caption)
                                    .foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .tint(Theme.ink)
                        if joke.on {
                            Divider()
                            Stepper {
                                HStack {
                                    Text("Po ilu dziełach")
                                    Spacer()
                                    Text("\(joke.after)").monospacedDigit().foregroundStyle(Theme.inkSoft)
                                }
                            } onIncrement: {
                                save { $0.after = $0.stepped(up: true) }
                            } onDecrement: {
                                save { $0.after = $0.stepped(up: false) }
                            }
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
        .task { joke = try? await model.backend.galleryJoke() }
    }
}

/// Konfiguracja → Źródła dzieł: where the server takes art from. Saved as
/// soon as switched. The museums' keys are in Klucze i certyfikaty
/// (`SourceKeysSection`); here only which of them still lack one.
struct SourcesSection: View {
    @Environment(AppModel.self) private var model
    let settings: FrameSettings

    private var privateUse: Binding<Bool> {
        Binding(get: { settings.privateUse ?? false }, set: { on in save { $0.privateUse = on } })
    }

    private func save(_ change: (inout FrameSettings) -> Void) {
        var new = settings
        change(&new)
        Task { await model.saveSettings(new) }
    }

    /// The collections of everyone's pictures, which Szukaj's "Muzeum" no
    /// longer lists (Mateusz 2026-11-08: "agregatory do konfiguracji").
    private static let gatherers: [(key: String, name: String, about: String)] = [
        ("wmc", "Wikimedia Commons", "Zdjęcia dzieł z wielu muzeów, od użytkowników Wikipedii."),
        ("europeana", "Europeana", "Zbiory europejskich muzeów, bibliotek i archiwów."),
        ("openverse", "Openverse", "Wolne zdjęcia z Flickra, Wikimedia i innych serwisów."),
        ("wikiart", "WikiArt", "Encyklopedia malarstwa, także dzieła chronione. Tylko z Użytkiem prywatnym."),
    ]

    private func gatherer(_ key: String) -> Binding<Bool> {
        Binding(
            get: { !(settings.sourcesOff ?? []).contains(key) },
            set: { on in
                save { settings in
                    var off = settings.sourcesOff ?? []
                    off.removeAll { $0 == key }
                    if !on { off.append(key) }
                    settings.sourcesOff = off
                }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Źródła dzieł", subtitle: "Muzea, Wikimedia Commons, Europeana i Openverse")
            Card {
                Toggle(isOn: privateUse) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Użytek prywatny")
                        Text(bound: 
                            privateUse.wrappedValue
                                ? "Także licencje Creative Commons, prace chronione, które muzea udostępniają, i WikiArt. Tylko do oglądania w domu."
                                : "Tylko domena publiczna (CC0)."
                        )
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                    }
                }
                .tint(Theme.ink)
                if !missingKeys.isEmpty {
                    Divider()
                    Label("Bez klucza: \(missingKeys). Dodasz go w Kluczach i certyfikatach.", systemImage: "key")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            // A server before 1.124 doesn't know them.
            if settings.sourcesOff != nil {
                Card {
                    ForEach(Array(Self.gatherers.enumerated()), id: \.element.key) { index, source in
                        if index > 0 { Divider() }
                        Toggle(isOn: gatherer(source.key)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bound: source.name)
                                Text(bound: source.about).font(.caption).foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .tint(Theme.ink)
                    }
                }
                Text(bound: "Wyłączone nie dokładają dzieł do Szukaj ani do playlist. Muzeum wybrane w Szukaj i tak znajdzie przez nie swoje dzieła.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var missingKeys: String {
        model.sourceKeys.filter { !$0.keySet }.map(\.name).joined(separator: ", ")
    }
}

/// Konfiguracja → Klucze i certyfikaty: the art sources' keys, each checked
/// by the server with its source before it is saved.
struct SourceKeysSection: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.sourceKeys.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeader(title: "Muzea", subtitle: "Klucze źródeł dzieł")
                Card {
                    ForEach(Array(model.sourceKeys.enumerated()), id: \.element.id) { index, source in
                        if index > 0 { Divider() }
                        SourceKeyRow(source: source)
                    }
                }
            }
        }
    }
}

/// A source's key or token: what it brings, the saved key's last characters,
/// a field for a new one (checked by the server with the source), where to get one.
struct SourceKeyRow: View {
    @Environment(AppModel.self) private var model
    let source: SourceKey
    @State private var key = ""
    @State private var saving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(bound: source.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer()
                if source.keySet, let tail = source.keyTail {
                    Label("…\(tail)", systemImage: "checkmark.circle.fill")
                        .font(.subheadline.monospaced())
                        .foregroundStyle(Theme.good)
                }
            }
            Text(bound: source.about)
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            SecureField(source.keySet ? "zapisany · wpisz nowy, by zmienić" : "klucz API", text: $key)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            HStack {
                Button {
                    Task {
                        saving = true
                        if await model.saveSourceKey(source, key: key) { key = "" }
                        saving = false
                    }
                } label: {
                    HStack {
                        Text(bound: "Zapisz i sprawdź")
                        if saving { ProgressView() }
                    }
                }
                .fontWeight(.semibold)
                .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving)
                Spacer()
                if let url = URL(string: source.signup) {
                    Link("Załóż klucz", destination: url)
                        .font(.subheadline)
                }
            }
            if source.keyFromApp {
                Button("Usuń klucz", role: .destructive) {
                    Task { await model.deleteSourceKey(source) }
                }
                .font(.subheadline)
            }
        }
    }
}

/// How the server reaches the panel: its address and the MDC PIN, saved on
/// the server (over frame.env / add-on options). The MAC for Wake-on-LAN is
/// not asked for: the frame's app reports its Wi-Fi one.
struct PanelSection: View {
    @Environment(AppModel.self) private var model
    let config: PanelConfig
    @State private var host = ""
    @State private var pin = ""
    @State private var saving = false

    private var hostValue: String? { PanelAddress.host(host) }
    private var changed: Bool { hostValue != (config.host ?? "") || !pin.isEmpty }
    private var valid: Bool { !(hostValue ?? "").isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "W sieci", subtitle: "Gdzie serwer szuka ramki")
            Card {
                field("Adres IP ekranu", error: hostValue == nil ? "To nie wygląda na adres IP" : nil) {
                    TextField("np. 203.0.113.152", text: $host)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Divider()
                field("Kod PIN", hint: "PIN sterowania (MDC) z aplikacji Samsung E-Paper.") {
                    SecureField(config.pinSet ? "ustawiony · puste zostawia bez zmian" : "np. 000000", text: $pin)
                        .keyboardType(.numberPad)
                }
                Divider()
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Text(bound: "Zapisz i sprawdź")
                        if saving { ProgressView() }
                    }
                }
                .fontWeight(.semibold)
                .disabled(!changed || !valid || saving)
                if let device = model.status?.device, let firmware = device.firmware {
                    Text("Ekran \(device.model ?? "EM32DX") · firmware \(firmware)")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
        }
        .onAppear { load(config) }
        .onChange(of: config) { _, new in load(new) }
    }

    private func field<Content: View>(
        _ title: String, hint: String? = nil, error: String? = nil, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(bound: title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
            content()
            if let error {
                Text(bound: error).font(.caption).foregroundStyle(Theme.bad)
            } else if let hint {
                Text(bound: hint).font(.caption).foregroundStyle(Theme.inkSoft)
            }
        }
    }

    private func load(_ config: PanelConfig) {
        host = config.host ?? ""
        pin = ""
    }

    private func save() async {
        saving = true
        defer { saving = false }
        let update = PanelConfigUpdate(
            host: hostValue,
            pin: pin.isEmpty ? nil : pin,
            port: config.port
        )
        await model.savePanelConfig(update)
    }
}

/// "Certyfikaty aplikacji ramki wygasają 27 października 2027…".
/// A power mode changed while the frame sleeps: it takes it on only when it
/// wakes (in deep sleep nothing reaches it), so the app says when.
func modePendingText(_ device: DeviceStatus) -> String? {
    guard let mode = device.modePending else { return nil }
    let name = mode == "economy" ? "Oszczędny" : "Online"
    let when = When.at(device.wakeAt).map { " (\($0))" } ?? ""
    let asleep = device.powerState == "deep_sleep" ? " Teraz śpi bez Wi-Fi i zmiana do niej nie dotrze." : ""
    return "Ramka przejdzie w tryb \(name) przy najbliższej pobudce\(when) albo po naciśnięciu przycisku na ramce.\(asleep)"
}

func certificatesText(_ expires: String) -> String {
    let date = When.date(expires)
    let day = date?.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "pl_PL"))) ?? expires
    if let date, date < .now {
        return "Certyfikaty aplikacji ramki wygasły \(day). Odnów je w Certificate Managerze Tizen Studio i wgraj w Konfiguracji → Klucze i certyfikaty, inaczej ramka nie przyjmie nowej wersji aplikacji."
    }
    return "Certyfikaty aplikacji ramki wygasają \(day). Odnów je w Certificate Managerze Tizen Studio i wgraj w Konfiguracji → Klucze i certyfikaty."
}

/// A one-line note under the status tiles.
struct NoticeRow: View {
    let icon: String
    let color: Color
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
            Text(bound: text).font(.caption).foregroundStyle(Theme.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The Frame app on the panel, the only way pictures reach the frame: the
/// package the server built and signed, what the frame runs, and a look at
/// its screen. Whether it runs, its restart and the certificates' expiry are
/// on the Ramka tab already (tiles, notices, Zasilanie); the certificates
/// themselves in Konfiguracja → Klucze i certyfikaty.
struct PanelAppSection: View {
    let app: PanelAppView
    @State private var showingScreen = false

    /// The server built a package the frame does not run yet.
    static func waitsForButton(package: String, onFrame: String?) -> Bool {
        guard let onFrame, !onFrame.isEmpty else { return false }
        return onFrame != package
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Aplikacja ramki")
            Card {
                if let package = app.package {
                    HStack {
                        Text("Wersja")
                        Spacer()
                        Text(bound: app.state.build.map { "\(package.version) · na ramce \($0)" } ?? package.version)
                            .monospacedDigit()
                            .foregroundStyle(Theme.inkSoft)
                    }
                    .font(.subheadline)
                    if Self.waitsForButton(package: package.version, onFrame: app.state.build) {
                        // A restart from the server does not install it: only
                        // a cold start by the button does (E19b, 2026-11-05).
                        Text(bound: "Nowa wersja czeka: przytrzymaj przycisk na ramce ok. 6 s, a potem ok. 3 s, aż mrugnie zielona dioda.")
                            .font(.caption)
                            .foregroundStyle(Theme.warn)
                    }
                } else {
                    Text(bound: "Bez certyfikatów Samsunga serwer nie zbuduje aplikacji. Wgraj je w Kluczach i certyfikatach.")
                        .font(.caption)
                        .foregroundStyle(Theme.warn)
                }
                Divider()
                Button {
                    showingScreen = true
                } label: {
                    Label("Pokaż ekran ramki", systemImage: "camera.viewfinder")
                }
                .disabled(!app.active)
            }
        }
        .sheet(isPresented: $showingScreen) {
            PanelScreenshotSheet()
        }
    }
}

/// Konfiguracja → Klucze i certyfikaty: the Samsung certificates the server
/// signs the frame's app with, how long they last, and a button to upload
/// renewed ones.
struct PanelCertificatesSection: View {
    let app: PanelAppView
    @State private var uploading = false

    private var certificatesUntil: String? {
        let dates = (app.certificates ?? []).compactMap { When.date($0.expiresAt) }
        return dates.min()?.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "pl_PL")))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Certyfikaty Samsunga", subtitle: "Do podpisu aplikacji ramki")
            Card {
                if let expires = app.certificatesExpireAt {
                    Text(bound: certificatesText(expires))
                        .font(.caption)
                        .foregroundStyle(Theme.warn)
                } else if let until = certificatesUntil {
                    Label("Ważne do \(until)", systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.good)
                } else {
                    Text("Serwer nie ma jeszcze certyfikatów, więc nie zbuduje aplikacji ramki.")
                        .font(.caption)
                        .foregroundStyle(Theme.warn)
                }
                Divider()
                Button {
                    uploading = true
                } label: {
                    Label(app.certificates?.isEmpty == false ? "Wgraj nowe certyfikaty" : "Wgraj certyfikaty", systemImage: "key")
                }
                .fontWeight(app.certificatesExpireAt != nil || app.package == nil ? .semibold : .regular)
            }
        }
        .sheet(isPresented: $uploading) {
            PanelCertificatesSheet()
        }
    }
}

struct ServerSection: View {
    @Environment(AppModel.self) private var model
    @State private var testing = false

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Serwer ramki", subtitle: "Domowy adres ma pierwszeństwo przed Tailscale")
            Card {
                connectionLine
                Divider()
                // The address away from home is found by the app and shown
                // with Tailscale below (`TailnetSection`).
                AddressField(title: "W domu", prompt: "http://homeassistant.local:8099", text: $model.serverURL)
                Divider()
                TokenField(text: $model.apiToken)
                Divider()
                Button {
                    Task {
                        testing = true
                        await model.applyConnection()
                        testing = false
                    }
                } label: {
                    HStack {
                        Text("Połącz")
                        if testing { ProgressView() }
                    }
                }
                .fontWeight(.semibold)
            }
            // The Serwer tile on the Ramka tab updates a server with the
            // helper; only the other ways need words here.
            if let update = model.serverUpdate, update.addon || !update.updater {
                Card {
                    ServerUpdateRow(update: update)
                }
            }
        }
    }

    @ViewBuilder
    private var connectionLine: some View {
        if model.connecting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(bound: "Łączę z serwerem…")
            }
            .font(.subheadline)
            .foregroundStyle(Theme.inkSoft)
        } else {
            connectionResult
        }
    }

    @ViewBuilder
    private var connectionResult: some View {
        switch model.connection {
        case .connected:
            Label(connectedText, systemImage: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(Theme.good)
        case let .failed(message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(Theme.bad)
        case .unknown:
            Text(bound: model.demoMode ? "Przykładowe dzieła bez serwera. Wpisz adres niżej i stuknij „Połącz”." : "Nie połączono")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
        }
    }

    private var connectedText: String {
        if model.demoMode { return "Przykładowe dzieła bez serwera" }
        switch model.serverPath {
        case .remote: return "Połączono spoza domu"
        case .home where !model.remoteURL.isEmpty: return "Połączono w domu"
        default: return "Połączono"
        }
    }
}

/// "Aktualizuj serwer": the newest server image, put in place by the
/// `frame-updater` helper next to the server on Synology.
private struct ServerUpdateRow: View {
    @Environment(AppModel.self) private var model
    let update: ServerUpdate
    @State private var checking = false
    @State private var confirming = false

    private var working: Bool { checking || model.updatingServer || update.busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Wersja serwera").font(.subheadline).foregroundStyle(Theme.ink)
                Spacer()
                Text(bound: update.version)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.inkSoft)
            }
            if update.addon {
                caption("Add-on aktualizuje Home Assistant: Ustawienia → Dodatki → Frame.")
            } else if !update.updater {
                caption("Aby aktualizować serwer stąd, raz dodaj pomocnika na NAS-ie: Container Manager → Projekt → frame → Zatrzymaj, potem Konfiguracja YAML → Edytuj, wklej aktualny docker-compose.yml i Kompiluj. Do tego czasu aktualizuje Projekt → frame → Kompiluj.")
            } else {
                status
                Button {
                    if update.offersUpdate {
                        confirming = true
                    } else {
                        Task {
                            checking = true
                            await model.checkServerUpdate()
                            checking = false
                        }
                    }
                } label: {
                    HStack {
                        Text(bound: update.offersUpdate ? "Aktualizuj serwer" : "Sprawdź aktualizacje")
                        if working { ProgressView() }
                    }
                }
                .fontWeight(.semibold)
                .disabled(working)
                .confirmationDialog(
                    "Aktualizować serwer do wersji \(update.latestVersion ?? "najnowszej")?",
                    isPresented: $confirming,
                    titleVisibility: .visible
                ) {
                    Button("Aktualizuj serwer") { Task { await model.updateServer() } }
                } message: {
                    Text("Serwer zniknie na około minutę. Gdyby nowa wersja nie wystartowała, wróci obecna.")
                }
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        if model.updatingServer || update.state == "updating" {
            let from = update.updatingFrom ?? model.updatingServerFrom ?? update.version
            if update.version == update.latestVersion {
                caption("Aktualizuję z \(from) do \(update.version). Nowa wersja już wstała, sprawdzam, czy działa.")
            } else {
                caption("Aktualizuję z \(from) do \(update.latestVersion ?? "nowszej"). Serwer wróci za około minutę.")
            }
        } else if update.state == "checking" || update.pending == "check" {
            caption("Sprawdzam, czy jest nowsza wersja…")
        } else if update.offersUpdate {
            Text("Dostępna wersja \(update.latestVersion ?? "nowsza")")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.ink)
        } else if let checked = When.ago(update.checkedAt) {
            caption("Aktualna, sprawdzono \(checked)")
        }
        if update.state == "failed", let error = update.error {
            Text(bound: error).font(.caption).foregroundStyle(Theme.warn)
        } else if let last = update.lastUpdate, last.ok, let at = When.ago(last.at) {
            caption("Zaktualizowano \(at)\(last.toVersion.map { " do \($0)" } ?? "").")
        }
    }

    private func caption(_ text: String) -> some View {
        Text(bound: text)
            .font(.caption)
            .foregroundStyle(Theme.inkSoft)
    }
}

/// How much disk the library takes on the server, and its two limits:
/// beyond them the server trims what it can fetch again.
struct LibrarySizeSection: View {
    @Environment(AppModel.self) private var model
    let storage: LibraryStorage

    private var usage: LibraryStorage.Usage { storage.usage }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Biblioteka na serwerze", subtitle: "Ile miejsca zajmują dzieła i zdjęcia")
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text(ByteSize.bytes(usage.totalBytes))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    row("Obrazy przygotowane dla ekranu", usage.panelBytes)
                    row("Baza danych", usage.databaseBytes)
                    if let free = usage.freeBytes {
                        row("Wolne na dysku", free)
                    }
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    LimitRow(
                        title: "Katalog (miniatury)",
                        used: usage.catalogueBytes,
                        limitMb: storage.catalogueMb,
                        defaultMb: storage.catalogueDefaultMb,
                        options: [500, 1000, 1500, 2000, 3000, 5000, 10000, 20000, 50000, 100000]
                    ) { mb in await model.setLibraryLimit(catalogueMb: mb) }
                    if storage.isCatalogueFull {
                        Label {
                            Text(bound: "Katalog jest pełny. Serwer nie dobiera już nowych dzieł z muzeów, przyjmuje tylko te pokazane w Szukaj. W nocy usuwa najdawniej dobrane, żeby zmieścić się w limicie. Żeby katalog dalej rósł, zwiększ limit.")
                                .font(.caption)
                                .foregroundStyle(Theme.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "tray.full")
                                .font(.caption)
                                .foregroundStyle(Theme.warn)
                        }
                    }
                    caption("Do limitu serwer sam dobiera dzieła z muzeów. Po zmniejszeniu limitu znikają te, które dobrał sam, od najdawniej dodanych; Ulubione, playlisty, kolejka i pokazane dzieła zostają. Większy katalog to więcej w Odkrywaj.")
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    LimitRow(
                        title: "Oryginały dzieł",
                        used: usage.originalsBytes,
                        limitMb: storage.originalsMb,
                        defaultMb: storage.originalsDefaultMb,
                        options: [500, 1000, 2000, 3000, 5000, 10000, 20000, 50000, 100000, 500000, 1000000, 1500000, 2000000]
                    ) { mb in await model.setLibraryLimit(originalsMb: mb) }
                    caption("Pełne obrazy dzieł z Ulubionych, playlist i tych, które oglądasz, około 1,5 MB na dzieło. Ponad limit znikają najdawniej oglądane; usunięte serwer pobierze ponownie z muzeum.")
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    row("Przesłane zdjęcia i prace", usage.ownBytes)
                    caption("Zostają zawsze i nie wliczają się do limitów.")
                }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(bound: text)
            .font(.caption)
            .foregroundStyle(Theme.inkSoft)
    }

    private func row(_ title: String, _ bytes: Int64) -> some View {
        HStack {
            Text(bound: title).font(.subheadline).foregroundStyle(Theme.ink)
            Spacer()
            Text(ByteSize.bytes(bytes))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Theme.inkSoft)
        }
    }
}

/// One limit of the library: what it holds now, a bar, and a picker.
private struct LimitRow: View {
    let title: String
    let used: Int64
    let limitMb: Int
    let defaultMb: Int
    /// Limits to pick from, in MB; the default and the current one join them.
    let options: [Int]
    let save: @MainActor (Int) async -> Void

    private var fill: Double {
        let limit = Double(limitMb) * 1_048_576
        return limit > 0 ? Double(used) / limit : 1
    }

    var body: some View {
        let limit = Binding(
            get: { limitMb },
            set: { mb in Task { await save(mb) } }
        )
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(bound: title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Text(ByteSize.bytes(used))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.inkSoft)
            }
            ProgressView(value: min(fill, 1))
                .tint(fill > 1.02 ? Theme.bad : Theme.ink)
                .accessibilityLabel("\(title): zajęte \(Int((fill * 100).rounded())) procent limitu")
            HStack {
                Text("Maksymalnie").font(.subheadline).foregroundStyle(Theme.ink)
                Spacer()
                Picker("\(title): maksymalnie", selection: limit) {
                    ForEach(Set(options + [defaultMb, limitMb]).sorted(), id: \.self) { mb in
                        Text(bound: mb == defaultMb ? "\(ByteSize.mb(mb)) · domyślnie" : ByteSize.mb(mb))
                            .tag(mb)
                    }
                }
                .labelsHidden()
                .tint(Theme.ink)
            }
        }
    }
}

/// A server address with its label above.
private struct AddressField: View {
    let title: String
    let prompt: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(bound: title).font(.caption).foregroundStyle(Theme.inkSoft)
            TextField(prompt, text: $text)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

/// The token the app sends to the server's `/api/*` (Bearer). The owner's
/// comes from the server's settings (`FRAME_API_TOKEN`), a household
/// member's from the invitation. Captioned like the addresses: filled in,
/// a bare secure field shows only dots.
private struct TokenField: View {
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Token API").font(.caption).foregroundStyle(Theme.inkSoft)
            SecureField("wklej token", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }
}

/// A day from midnight to midnight with the economy mode's wakes on it: the
/// changes, the checks between them and the quiet hours without checks; the
/// rest is deep sleep.
struct WakeStrip: View {
    let changes: [Int]  // minutes after midnight
    let checks: [Int]
    var quiet: (start: Int, end: Int)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.ink.opacity(0.14)).frame(height: 8)
                    ForEach(quietSpans, id: \.0) { start, end in
                        Stripes()
                            .frame(width: x(end - start, geo.size.width), height: 8)
                            .clipShape(Capsule())
                            .offset(x: x(start, geo.size.width))
                    }
                    ForEach(checks, id: \.self) { minutes in
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(Theme.vermilion)
                            .frame(width: 3, height: 20)
                            .offset(x: x(minutes, geo.size.width) - 1.5)
                    }
                    ForEach(changes, id: \.self) { minutes in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Theme.ink)
                            .frame(width: 9, height: 14)
                            .offset(x: x(minutes, geo.size.width) - 4.5)
                    }
                }
                .frame(height: 20)
            }
            .frame(height: 20)
            GeometryReader { geo in
                ForEach(labels(geo.size.width), id: \.minutes) { label in
                    Text(bound: Self.label(label.minutes))
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize()
                        .position(x: label.x, y: 6)
                }
            }
            .frame(height: 12)
            // One line when it fits, else the wakes and the sleep in two.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    wakeLegend
                    sleepLegend
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 12) { wakeLegend }
                    HStack(spacing: 12) { sleepLegend }
                }
            }
            .font(.caption2)
            .foregroundStyle(Theme.inkSoft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Pobudki: " + (changes + checks).sorted().map(Self.label).joined(separator: ", "))
    }

    /// The hours under the strip, centred under their marks and kept inside
    /// it: the changes first, then the checks, then 0 and 24; a label that
    /// would touch one already placed is left out.
    private func labels(_ width: CGFloat) -> [(minutes: Int, x: CGFloat)] {
        var placed: [(minutes: Int, x: CGFloat, half: CGFloat)] = []
        for minutes in changes + checks + [0, 24 * 60] where !placed.contains(where: { $0.minutes == minutes }) {
            // caption2 with monospaced digits: about 6.2 pt a character
            let half = (CGFloat(Self.label(minutes).count) * 6.2 + 2) / 2
            let x = min(max(x(minutes, width), half), width - half)
            guard !placed.contains(where: { abs($0.x - x) < $0.half + half + 4 }) else { continue }
            placed.append((minutes, x, half))
        }
        return placed.map { ($0.minutes, $0.x) }
    }

    @ViewBuilder private var wakeLegend: some View {
        legend(Theme.ink, checks.isEmpty ? "pobudka i zmiana" : "zmiana")
        if !checks.isEmpty { legend(Theme.vermilion, "sprawdzenie") }
    }

    @ViewBuilder private var sleepLegend: some View {
        if quiet != nil {
            HStack(spacing: 4) {
                Stripes().frame(width: 9, height: 9).clipShape(RoundedRectangle(cornerRadius: 2))
                Text("cisza nocna")
            }
        }
        legend(Theme.ink.opacity(0.14), "głęboki sen")
    }

    /// The quiet hours as spans within the day (two when they cross midnight).
    private var quietSpans: [(Int, Int)] {
        guard let quiet else { return [] }
        return quiet.start < quiet.end ? [(quiet.start, quiet.end)] : [(quiet.start, 24 * 60), (0, quiet.end)]
    }

    private func x(_ minutes: Int, _ width: CGFloat) -> CGFloat {
        width * CGFloat(minutes) / CGFloat(24 * 60)
    }

    private static func label(_ minutes: Int) -> String {
        minutes % 60 == 0 ? "\(minutes / 60)" : String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(bound: text)
        }
    }
}

/// Thin diagonal lines: the quiet hours on the wake strip.
struct Stripes: View {
    var body: some View {
        Canvas { context, size in
            var lines = Path()
            for x in stride(from: -size.height, to: size.width, by: 4) {
                lines.move(to: CGPoint(x: x, y: size.height))
                lines.addLine(to: CGPoint(x: x + size.height, y: 0))
            }
            context.stroke(lines, with: .color(Theme.ink.opacity(0.35)), lineWidth: 1.2)
        }
    }
}

/// Under a frame's number, where it has no name: "Nadaj nazwę".
struct NameFrameButton: View {
    let action: () -> Void

    var body: some View {
        Button("Nadaj nazwę", systemImage: "pencil", action: action)
            .font(.subheadline)
            .foregroundStyle(Theme.vermilion)
            .buttonStyle(.plain)
            .padding(.top, 4)
    }
}
