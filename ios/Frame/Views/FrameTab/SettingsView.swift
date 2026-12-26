import SwiftUI

/// The pages of Konfiguracja, in the order of the list behind the gear
/// (Mateusz 2026-11-07: one long page of eleven cards was chaos). What the
/// Ramka tab already shows (the frame's state, Wi-Fi, the server's version
/// and its update, the app's restart) is not repeated here.
enum SettingsPage: String, Hashable, CaseIterable {
    case display, notifications, household
    case sources, tasks, ai, gemini, library
    case frame, frames, server, keys
    case diagnostics

    /// The list's blocks, from the everyday to what is set once.
    enum Block: CaseIterable {
        case daily, art, setup, tools

        var title: String? {
            switch self {
            case .daily: "Na co dzień"
            case .art: "Dzieła i biblioteka"
            case .setup: "Ramka i serwer"
            case .tools: nil
            }
        }

        var pages: [SettingsPage] {
            switch self {
            case .daily: [.display, .notifications, .household]
            // "Zadania" holds the server's own night work too (Mateusz
            // 2026-11-17: one menu of tasks instead of "Claude" and
            // "Zadania nocne"); its page opens from there.
            case .art: [.sources, .tasks, .ai, .gemini, .library]
            case .setup: [.frames, .frame, .server, .keys]
            case .tools: [.diagnostics]
            }
        }

        /// The icon's square, from the app icon's colours.
        var tint: Color {
            switch self {
            case .daily: Color(hex: 0xA84B37)
            case .art: Color(hex: 0xC48A2C)
            case .setup: Color(hex: 0x2559CC)
            case .tools: Color(hex: 0x8A8378)
            }
        }
    }

    var title: String {
        switch self {
        case .display: "Wyświetlanie"
        case .notifications: "Powiadomienia"
        case .household: "Domownicy"
        case .sources: "Źródła dzieł"
        case .tasks: "Zadania"
        case .ai: "Claude"
        case .gemini: "Gemini"
        case .library: "Miejsce na serwerze"
        case .frame: "Ekran i aplikacja"
        case .frames: "Ramki"
        case .server: "Serwer"
        case .keys: "Klucze i certyfikaty"
        case .diagnostics: "Diagnostyka"
        }
    }

    var icon: String {
        switch self {
        case .display: "sun.max.fill"
        case .notifications: "bell.fill"
        case .household: "person.2.fill"
        case .sources: "building.columns.fill"
        case .tasks: "list.bullet.rectangle.fill"
        case .ai: "text.book.closed.fill"
        case .gemini: "paintbrush.pointed.fill"
        case .library: "internaldrive.fill"
        case .frame: "photo.artframe"
        case .frames: "photo.on.rectangle"
        case .server: "server.rack"
        case .keys: "key.fill"
        case .diagnostics: "wrench.and.screwdriver.fill"
        }
    }

    var block: Block { Block.allCases.first { $0.pages.contains(self) } ?? .tools }

    /// CI screenshots: `-screen connection -settingsPage keys` opens that page.
    static var launch: SettingsPage? {
        UserDefaults.standard.string(forKey: "settingsPage").flatMap(SettingsPage.init(rawValue:))
    }

    /// The stack screenshots open: the page, and `-task pl_text` that
    /// task's page in Zadania (`-stage picture`: that step's).
    static var launchPath: NavigationPath {
        var path = NavigationPath()
        guard let page = launch else { return path }
        path.append(page)
        if page == .tasks, let key = UserDefaults.standard.string(forKey: "task") {
            path.append(TaskLink(key: key))
        }
        if page == .tasks, let key = UserDefaults.standard.string(forKey: "stage") {
            path.append(StageLink(key: key))
        }
        return path
    }
}

/// Behind the gear in "Ramka" (the owner's): one short row per page, each
/// with what matters most on it.
struct ConnectionSettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var path = SettingsPage.launchPath
    /// „Do sprawdzenia" opened from the top of the list (Mateusz 2026-11-16:
    /// „wejście w »do sprawdzenia« daj także od razu z ekranu konfiguracji").
    @State private var reviewing = false
    /// "Sprawdź kadry" and "Ucz kadrowania", right under it (Mateusz
    /// 2026-11-25: were in Diagnostyka, beside "Kadruj partię", gone).
    @State private var checkingCrops = LaunchRoute.cropCheck
    @State private var teachingCrops = false
    /// Pushed on "Ramka" from its own button (Mateusz 2026-11-23: "nie jako
    /// wyskakująca karta, tylko zwykły ekran"): no stack of its own, no
    /// "Gotowe".
    let embedded: Bool

    init(embedded: Bool = false) {
        self.embedded = embedded
    }

    var body: some View {
        if embedded {
            list.task { await load() }.task { await model.syncTailnet() }
        } else {
            // Embedded, "Ramka" names the frames' pages itself.
            NavigationStack(path: $path) {
                list
                    .navigationDestination(for: ExtraFrameRoute.self) { ExtraFramePage(id: $0.id) }
                    .navigationDestination(for: FrameSettingsRoute.self) { _ in FrameTabView(embedded: true) }
            }
                // On the stack, not the list: the list's tasks stop when a page
                // opens over it (and never start when one opens right away).
                .task { await load() }
                .task { await model.syncTailnet() }
        }
    }

    private var list: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(spacing: 10) {
                        if let count = model.aiSummary?.reviewCount, count > 0 {
                            TopShortcut(
                                symbol: "checklist", title: "Do sprawdzenia",
                                subtitle: "Strażnik i nocny przegląd", count: count,
                                hint: "Otwiera listę do sprawdzenia"
                            ) { reviewing = true }
                        }
                        TopShortcut(
                            symbol: "checkmark.rectangle.stack", title: "Sprawdź kadry",
                            subtitle: "Kadry modelu: zatwierdź, popraw albo pomiń",
                            count: model.cropReview.map { $0.cut.count + $0.unsure.count } ?? 0,
                            hint: "Otwiera kadry modelu jeden po drugim"
                        ) { checkingCrops = true }
                        TopShortcut(
                            symbol: "graduationcap", title: "Ucz kadrowania",
                            subtitle: "Twoje oceny, z których model uczy się od nowa",
                            hint: "Otwiera zdjęcia z katalogu do oceny"
                        ) { teachingCrops = true }
                    }
                    ForEach(SettingsPage.Block.allCases, id: \.self) { block in
                        SettingsBlockView(block: block)
                    }
                }
                .pageWidth()
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .paperPage()
            .navigationTitle("Konfiguracja")
            .navigationBarTitleDisplayMode(.inline)
            .fullScreenCover(isPresented: $checkingCrops) { CropCheckView().standsUpright() }
            .fullScreenCover(isPresented: $teachingCrops) { TeachCropView().standsUpright() }
            .onChange(of: checkingCrops || teachingCrops) { _, open in
                if !open { Task { await model.refreshCropReview() } }
            }
            .toolbar {
                if !embedded {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Gotowe") { dismiss() }
                    }
                }
            }
            .navigationDestination(for: SettingsPage.self) { page in
                SettingsPageView(page: page)
            }
            // A task's and a step's page of Zadania: named here, at the
            // stack's root, not on the list that leads to them. That list
            // is there only once the AI's settings came, and a page opened
            // before (`launchPath`, the screenshots) was a warning sign on
            // an empty page since Konfiguracja opens without them.
            .navigationDestination(for: TaskLink.self) { link in TaskPage(key: link.key) }
            .navigationDestination(for: StageLink.self) { link in StagePage(key: link.key) }
            .navigationDestination(isPresented: $reviewing) { AiReviewView() }
    }

    private func load() async {
            // The disk's size comes at once now, the last measurement kept
            // (the server measures again beside it): it no longer waits
            // behind the rest, which kept "Miejsce na serwerze" spinning
            // (Mateusz 2026-11-25).
            async let storage: Void = model.loadLibraryStorage()
            async let counts: Void = model.loadCatalogueCounts()
            async let night: Void = model.loadNightTasks()
            async let panel: Void = model.loadPanelApp()
            async let update: Void = model.loadServerUpdate()
            // Only what the rows say: the whole view goes through the
            // catalogue (11–17 s on the NAS), and its pages ask for it.
            async let ai: Void = model.loadAiSummary()
            async let keys: Void = model.loadSourceKeys()
            async let notifications: Void = model.loadNotifications()
            async let crops: Void = model.refreshCropReview()
            _ = await (storage, counts, night, panel, update, ai, keys, notifications, crops)
    }
}

/// A row at the top of Konfiguracja, over the blocks: „Do sprawdzenia" while
/// anything waits there, as on Konfiguracja → Claude, with how many; then
/// "Sprawdź kadry" and "Ucz kadrowania" (Mateusz 2026-11-25).
private struct TopShortcut: View {
    let symbol: String
    let title: String
    let subtitle: String
    var count = 0
    let hint: String
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.paper)
                    .frame(width: 30, height: 30)
                    .background(Theme.vermilion, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(bound: title)
                        .foregroundStyle(Theme.ink)
                    Text(bound: subtitle)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if count > 0 {
                    Text("\(count)")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.inkSoft)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.inkSoft.opacity(0.6))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Theme.hairline.opacity(0.7))
        )
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(bound: hint))
    }
}

/// One block of the list: its small-caps title and a card of rows.
private struct SettingsBlockView: View {
    let block: SettingsPage.Block

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = block.title {
                Eyebrow(title)
                    .padding(.leading, 14)
            }
            VStack(spacing: 0) {
                ForEach(Array(block.pages.enumerated()), id: \.element) { index, page in
                    if index > 0 {
                        Divider().padding(.leading, 58)
                    }
                    SettingsRow(page: page)
                }
            }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                    .strokeBorder(Theme.hairline.opacity(0.7))
            )
        }
    }
}

/// A row of the list: the page's icon and name, and its summary.
private struct SettingsRow: View {
    @Environment(AppModel.self) private var model
    @AppStorage(ArtGlow.key) private var glow = true
    @AppStorage(ArtGlow.gainKey) private var gain = ArtGlow.defaultGain
    let page: SettingsPage

    var body: some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                Image(systemName: page.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(page.block == .art ? Theme.ink : Color.white)
                    .frame(width: 30, height: 30)
                    .background(page.block.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(bound: page.title)
                    .foregroundStyle(Theme.ink)
                Spacer(minLength: 8)
                if let summary {
                    Text(bound: summary.text)
                        .font(.subheadline)
                        .foregroundStyle(summary.warn ? Theme.warn : Theme.inkSoft)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.inkSoft.opacity(0.6))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// What matters most on the page, in a few words; `warn` when it needs a look.
    private var summary: (text: String, warn: Bool)? {
        switch page {
        case .display:
            return (glow ? ArtGlow.label(gain) : "Bez rozjaśnienia", false)
        case .notifications:
            if PushCenter.shared.authorization == .denied { return ("Wyłączone", true) }
            guard let settings = model.notificationSettings, let device = settings.device else { return nil }
            let on = settings.kinds.filter { device.kinds.contains($0.key) }.count
            return ("\(on) z \(settings.kinds.count)", false)
        case .household, .diagnostics:
            return nil
        case .sources:
            guard let settings = model.settings else { return nil }
            return (settings.privateUse == true ? "Użytek prywatny" : "Domena publiczna", false)
        case .tasks:
            if let running = model.aiSummary?.running {
                return ("Teraz: \(running)", false)
            }
            if let night = model.nightTasks, let running = night.running {
                return (night.label(running.current) ?? "Trwa", false)
            }
            if model.nightTasks?.tasks.contains(where: { $0.last?.failed == true }) == true {
                return ("Był błąd", true)
            }
            return nil
        case .ai:
            guard let ai = model.aiSummary else { return nil }
            return ai.keySet ? (Money.usd(ai.spentUsd), false) : ("Brak klucza", true)
        case .gemini:
            guard let ai = model.aiSummary, let keySet = ai.geminiKeySet else { return nil }
            return keySet ? (Money.usd(ai.geminiSpentUsd ?? 0), false) : ("Brak klucza", true)
        case .library:
            if let counts = model.catalogueCounts { return (Names.worksGrouped(counts.works), false) }
            guard let storage = model.libraryStorage else { return nil }
            return (ByteSize.bytes(storage.usage.totalBytes), false)
        case .frame:
            guard let app = model.panelApp else { return nil }
            if app.package == nil { return ("Brak aplikacji", true) }
            if let package = app.package, PanelAppSection.waitsForButton(package: package.version, onFrame: app.state.build) {
                return ("Nowa wersja czeka", true)
            }
            return app.state.build.map { ("Aplikacja \($0)", false) }
        case .frames:
            return ("\(model.extraFrames.count + 1)", false)
        case .server:
            if model.demoMode { return ("Bez serwera", true) }
            switch model.connection {
            case .connected: return (model.serverPath == .remote ? "Spoza domu" : "W domu", false)
            case .failed: return ("Brak połączenia", true)
            case .unknown: return nil
            }
        case .keys:
            if model.panelApp?.certificatesExpireAt != nil { return ("Certyfikaty wygasają", true) }
            let keys = KeyCount(model: model)
            guard keys.total > 0 else { return nil }
            return ("\(keys.set) z \(keys.total)", false)
        }
    }
}

/// How many of the keys and certificates the server knows of are in place.
private struct KeyCount {
    var set = 0
    var total = 0

    @MainActor
    init(model: AppModel) {
        if let ai = model.aiSummary { add(ai.keySet) }
        if let gemini = model.aiSummary?.geminiKeySet { add(gemini) }
        if let push = model.notificationSettings { add(push.key != nil) }
        if let tailnet = model.tailnetKey { add(tailnet.keySet) }
        for source in model.sourceKeys { add(source.keySet) }
        if let app = model.panelApp { add(app.certificates?.isEmpty == false) }
    }

    private mutating func add(_ present: Bool) {
        total += 1
        if present { set += 1 }
    }
}

/// One page of Konfiguracja.
struct SettingsPageView: View {
    @Environment(AppModel.self) private var model
    let page: SettingsPage

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    content
                }
                .pageWidth()
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .task(id: page) {
                // The pages of Claude's settings ask for the whole view
                // themselves: Konfiguracja's list asks only for its summary.
                if [.tasks, .ai, .gemini, .keys, .diagnostics].contains(page) {
                    await model.loadAiSettings()
                }
                // Opened before Konfiguracja's rows came, or again later:
                // its own numbers, fresh.
                guard page == .library, !model.demoMode else { return }
                async let storage: Void = model.loadLibraryStorage()
                async let counts: Void = model.loadCatalogueCounts()
                _ = await (storage, counts)
            }
            .task {
                // CI screenshots: `-scroll restorer` on the Gemini page,
                // `-scroll leftover` (the period and the reserve) on
                // Claude's; `study`, `night`, `rest`, `off` or `server` in
                // Zadania.
                let target = LaunchRoute.scroll
                let onTasks = ["study", "night", "rest", "off", "server", "way", "beside", "hours"]
                guard (page == .gemini && target == "restorer") || (page == .ai && target == "leftover")
                    || (page == .tasks && onTasks.contains(target ?? "")),
                    let target
                else { return }
                try? await Task.sleep(for: .seconds(4))
                withAnimation { proxy.scrollTo(target, anchor: target == "restorer" ? .center : .top) }
            }
        }
        .paperPage()
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(page.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case .display:
            ViewerSection()
            GalleryLookSection()
            if model.isOwner { GalleryPaceSection() }
            TurningSection()
            FunSection()
            if model.isOwner { GalleryHintsSection() }
            if model.isOwner { GalleryJokeSection() }
            if let settings = model.settings {
                SamplePhotosSection(settings: settings)
            }
        case .notifications:
            NotificationsSection(parts: [.phone])
        case .household:
            HouseholdSection()
        case .sources:
            if let settings = model.settings {
                SourcesSection(settings: settings)
            } else {
                waiting
            }
        case .tasks:
            if let ai = model.aiSettings {
                TasksSection(settings: ai)
            } else {
                waiting
            }
        case .ai:
            if let ai = model.aiSettings {
                AiSection(settings: ai)
            } else {
                waiting
            }
        case .gemini:
            if let ai = model.aiSettings {
                AiSection(settings: ai, part: .gemini)
            } else {
                waiting
            }
            RestorerSection().id("restorer")
        case .library:
            if let counts = model.catalogueCounts {
                CatalogueCountSection(counts: counts)
            }
            if let storage = model.libraryStorage {
                LibrarySizeSection(storage: storage)
            } else {
                waiting
            }
        case .frame:
            if let app = model.panelApp {
                PanelAppSection(app: app)
            }
            if let panel = model.panelConfig {
                PanelSection(config: panel)
            } else if model.panelApp == nil {
                waiting
            }
        case .frames:
            ExtraFramesSection()
        case .server:
            ServerSection()
            if !model.demoMode {
                TailnetSection(parts: [.connection])
            }
        case .keys:
            if let ai = model.aiSettings {
                AiSection(settings: ai, part: .key)
            }
            NotificationsSection(parts: [.key])
            TailnetSection(parts: [.key])
            SourceKeysSection()
            if let app = model.panelApp {
                PanelCertificatesSection(app: app)
            }
        case .diagnostics:
            SourceRequestsSection()
            TailnetSection(parts: [.log])
            NotificationsSection(parts: [.test])
            LooksSection()
        }
    }

    @ViewBuilder
    private var waiting: some View {
        if model.demoMode {
            Text(bound: "Dostępne po połączeniu z serwerem.")
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.top, 40)
        }
    }
}
