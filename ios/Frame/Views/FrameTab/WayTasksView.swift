import SwiftUI

/// Konfiguracja → Zadania as a work's way (Mateusz 2026-11-30: "ciąg
/// logiczny prac, mechanizm ich automatycznej pracy… czytelny i prosty
/// podgląd automatyzacji, możliwość jej wykonywania na żądanie"): how the
/// last night went, the seven steps every work goes through in their order
/// (each with what waits for it and a button to run it now) and the
/// month's money. What is no step of a work's way stands on the page of the
/// step it goes with (Mateusz 2026-11-30: „czy sekcje „obok ciągu” da się
/// może wpleść w nasze 7 kroków?”); only what a server lists with no step
/// is left "Obok ciągu". The steps and their tasks are the server's
/// (`night.STAGES`); a step opens its page (`StagePage`).
struct WayTasks: View {
    @Environment(AppModel.self) private var model
    let settings: AiSettings
    let night: NightTasks
    let stages: [NightTasks.Stage]

    private var uses: [LeftoverUse] { settings.leftoverState?.uses ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let running = night.running {
                RunningCard(night: night, running: running)
            }
            ForEach(uses.filter { $0.run?.running == true }) { use in
                Card {
                    Label("Teraz: \(use.label)", systemImage: "bolt.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    OnDemandRow(use: use, free: settings.leftoverState?.nowFreeUsd)
                }
            }
            LastNightCard(night: night)
            Card {
                Text(bound: "Godziny nocy")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                NightHoursRow(night: night)
            }
            .id("hours")
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Ciąg dzieła", subtitle: Self.waySubtitle(night))
                Card(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(stages.enumerated()), id: \.element.key) { index, stage in
                            if index > 0 { Divider().padding(.leading, 56) }
                            StageRow(night: night, stage: stage, number: index + 1)
                        }
                    }
                }
            }
            .id("way")
            let beside = Self.besideUses(uses, stages: stages)
            let work = Self.besideRows(night, uses: uses)
            if !beside.isEmpty || !work.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Obok ciągu", subtitle: "Nie dotyczy pojedynczego dzieła")
                    Card {
                        ForEach(Array(beside.enumerated()), id: \.element.key) { index, use in
                            if index > 0 { Divider() }
                            TaskRow(use: use, settings: settings)
                        }
                        ForEach(Array(work.enumerated()), id: \.element.label) { index, row in
                            if index > 0 || !beside.isEmpty { Divider() }
                            ServerTaskRow(row: row, running: night.running)
                        }
                    }
                }
                .id("beside")
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Budżet")
                BudgetCard(settings: settings)
                Card {
                    Toggle(isOn: Binding(
                        get: { settings.leftover ?? false },
                        set: { on in Task { await model.saveAiSettings(AiSettingsUpdate(leftover: on)) } }
                    )) {
                        Text(bound: "Wykorzystaj resztkę okresu")
                    }
                    .tint(Theme.ink)
                    Text(bound: Self.restNote(settings))
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .id("rest")
        }
    }

    /// "Każde dzieło przechodzi te kroki po kolei. Co noc od 01:30 do
    /// 06:00, a Twoje dzieła od razu.", and what goes on by day when the
    /// server says it does.
    static func waySubtitle(_ night: NightTasks) -> String {
        var text = "Każde dzieło przechodzi te kroki po kolei. Co noc od \(night.nightStart) do \(night.nightEnd), a Twoje dzieła od razu."
        if night.background?.isEmpty == false {
            text += " W dzień, gdy nikt nie korzysta z aplikacji, serwer nadrabia w tle bezpłatne kroki."
        }
        return text
    }

    /// What the switch of the month's rest does, and what it would go on
    /// as the tasks are set now.
    static func restNote(_ settings: AiSettings) -> String {
        let days = settings.leftoverDays ?? 3
        let reserve = TasksSection.amount(settings.leftoverReserveUsd ?? 0)
        let theirs = (settings.leftoverState?.uses ?? []).filter { $0.when == .rest && $0.able }.map(\.label)
        let about = "W ostatnich \(days) dniach okresu niewydana część limitu Claude, ponad zapas \(reserve), idzie na zadania ustawione na „Koniec okresu”."
        guard !theirs.isEmpty else {
            return about + " Teraz żadne zadanie nie ma tej pory, więc przełącznik niczego nie zmienia."
        }
        return about + " Teraz: " + theirs.joined(separator: ", ") + "."
    }

    /// The AI's tasks of each step, by the step's key (the catalogue's
    /// checks, the texts' two, the studies from the spare money and the
    /// older studies' facts).
    static let stageUses: [String: [String]] = [
        "selection": ["tidy"],
        "texts": ["keywords", "pl_text"],
        "discover": ["studies", "refresh"],
    ]

    /// The AI's tasks of `stage` as its page lists them: the older
    /// studies' facts ("Uzupełnienie studiów") only while some wait (done
    /// once, the row would stand empty for good).
    static func uses(of stage: String, _ uses: [LeftoverUse]) -> [LeftoverUse] {
        (stageUses[stage] ?? []).compactMap { key in uses.first { $0.key == key } }.filter { use in
            use.key != "refresh" || (use.waiting ?? 0) > 0 || use.run?.running == true
        }
    }

    /// The AI's tasks no step has (none, with the steps a server names
    /// now; one it does not name stays here).
    static func besideUses(_ uses: [LeftoverUse], stages: [NightTasks.Stage]) -> [LeftoverUse] {
        let named = Set(stages.map(\.key))
        let stepped = Set(stageUses.filter { named.contains($0.key) }.values.flatMap { $0 })
        return uses.filter { !stepped.contains($0.key) }
    }

    /// The server's work listed with no step: the museums' indexes as one
    /// row, the rest each its own (all of it, from a server that names no
    /// step for it). What a task of the AI's starts is that task's.
    static func besideRows(_ night: NightTasks, uses: [LeftoverUse]) -> [ServerRow] {
        let placed = Set((night.stages ?? []).flatMap { $0.beside ?? [] })
        let loose = night.tasks.filter { $0.stage == nil && !placed.contains($0.name) }
        return rows(loose, uses: uses)
    }

    /// What stands on `stage`'s page beside its own tasks.
    static func besideRows(of stage: NightTasks.Stage, _ night: NightTasks, uses: [LeftoverUse]) -> [ServerRow] {
        rows(night.beside(of: stage), uses: uses)
    }

    private static func rows(_ entries: [NightTasks.Entry], uses: [LeftoverUse]) -> [ServerRow] {
        var theirs = Set(uses.flatMap { $0.nightTasks ?? [] })
        // The studies from the spare money are ordered by their own task.
        if uses.contains(where: { $0.key == "studies" }) { theirs.insert("leftover") }
        let loose = entries.filter { !theirs.contains($0.name) }
        let indexes = loose.filter { $0.group == "indexes" }
        var rows = loose.filter { $0.group != "indexes" }.map { ServerRow(label: $0.label, entries: [$0]) }
        if !indexes.isEmpty { rows.insert(ServerRow(label: "Spisy muzeów", entries: indexes), at: 0) }
        return rows
    }

    /// A step's switches: what of it can be turned off.
    static func switches(_ stage: String, _ s: AiSettings) -> [SwitchTask] {
        switch stage {
        case "copies":
            return [s.twinsJudge.map {
                SwitchTask(title: "Sędzia powtórek", value: $0, cost: "twins_judge") { AiSettingsUpdate(twinsJudge: $0) }
            }].compactMap { $0 }
        case "discover":
            return TasksSection.discover(s)
        default:
            return []
        }
    }

    /// "czeka 2 140", "nic nie czeka"; nil while the server counts.
    static func waitingText(_ waiting: Int?) -> String? {
        guard let waiting else { return nil }
        return waiting == 0 ? "nic nie czeka" : "czeka \(waiting.grouped)"
    }
}

/// A step's page on the stack of Konfiguracja.
struct StageLink: Hashable {
    let key: String
}

/// How the last night went: when, how long, and what it did not get to;
/// under it the whole way started now.
struct LastNightCard: View {
    @Environment(AppModel.self) private var model
    /// `-wayRun YES`: the choice of a length is open (CI screenshots).
    @State private var confirm = UserDefaults.standard.bool(forKey: "wayRun")
    let night: NightTasks

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Text(bound: "Ostatnia noc")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                Text(bound: Self.line(night))
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
                if let left = Self.leftLine(night) {
                    Text(bound: left.text)
                        .font(.subheadline)
                        .foregroundStyle(left.warn ? Theme.warn : Theme.inkSoft)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button {
                confirm = true
            } label: {
                Label("Uruchom cały ciąg teraz", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .onFilled()
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.ink)
            .controlSize(.large)
            .disabled(night.running != nil)
            .confirmationDialog(Self.asks(night), isPresented: $confirm, titleVisibility: .visible) {
                if let lengths = night.lengths, !lengths.isEmpty {
                    ForEach(lengths) { length in
                        Button(Self.choice(length)) {
                            Task { await model.startNightTasks(seconds: length.seconds) }
                        }
                    }
                } else {
                    Button("Uruchom wszystko (\(night.tasks.count))") {
                        Task { await model.startNightTasks() }
                    }
                }
                Button("Anuluj", role: .cancel) {}
            } message: {
                Text(bound: Self.asksMore(night))
            }
        }
    }

    private static func timed(_ night: NightTasks) -> Bool { night.lengths?.isEmpty == false }

    static func asks(_ night: NightTasks) -> String {
        timed(night) ? "Na jak długo uruchomić cały ciąg?" : "Uruchomić cały ciąg?"
    }

    /// "1 godzina · około 240 nowych dzieł": the time is kept to, the works
    /// are what the server expects to take in and through their way at the
    /// pace it last measured.
    static func choice(_ length: NightTasks.Length) -> String {
        "\(NightDuration.words(length.seconds)) · około \(length.works.grouped) nowych dzieł"
    }

    static func asksMore(_ night: NightTasks) -> String {
        timed(night)
            ? "Serwer trzyma się tego czasu. Nowe dzieła przechodzą kopie, obraz i fakty grupami po 10, a strażnik i sędzia powtórek są o nie pytani na bieżąco. Na koniec idą pozostałe płatne kroki i Odkrywaj. Kroki z iskierką pytają AI: koszt z Twojego klucza."
            : "Kroki pójdą po kolei, tak jak w nocy, najwyżej przez 2 godziny. Te z iskierką pytają AI: koszt z Twojego klucza."
    }

    /// The night's own runs (not what was started from the app).
    private static func runs(_ night: NightTasks) -> [NightTasks.LastRun] {
        night.tasks.compactMap(\.last).filter { !$0.asked }
    }

    /// "dziś, 03:10 · praca 1 h 38 min", "Jeszcze nie było".
    static func line(_ night: NightTasks) -> String {
        let own = runs(night)
        guard let latest = own.max(by: { $0.at < $1.at }) else { return "Jeszcze nie było" }
        // What ran that night: on the day of its last task.
        let took = own.filter { $0.at.prefix(10) == latest.at.prefix(10) }.reduce(0) { $0 + $1.took }
        return [When.past(latest.at) ?? "", "praca \(NightDuration.text(took))"]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// "wszystko zrobione", "Nie zdążyła: Karty Odkrywaj, Propozycje dnia i 3 inne", "był błąd: …".
    static func leftLine(_ night: NightTasks) -> (text: String, warn: Bool)? {
        let failed = night.tasks.filter { $0.last?.failed == true }.map(\.label)
        if !failed.isEmpty { return ("Błąd: " + failed.prefix(3).joined(separator: ", "), true) }
        guard let left = night.left else { return nil }
        guard !left.isEmpty else { return runs(night).isEmpty ? nil : ("wszystko zrobione", false) }
        let names = left.compactMap { night.label($0) }
        var text = "Nie zdążyła: " + names.prefix(2).joined(separator: ", ")
        if names.count > 2 { text += " i \(names.count - 2) więcej" }
        return (text, true)
    }
}

/// One step of the way: its number, name, what it does, how it last went
/// and what waits; it opens its page, the button runs it now.
struct StageRow: View {
    let night: NightTasks
    let stage: NightTasks.Stage
    let number: Int

    private var entries: [NightTasks.Entry] { night.entries(of: stage) }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            NavigationLink(value: StageLink(key: stage.key)) {
                HStack(alignment: .top, spacing: 12) {
                    Text("\(number)")
                        .font(.footnote.weight(.bold).monospacedDigit())
                        .foregroundStyle(Theme.paper)
                        .frame(width: 26, height: 26)
                        .background(Theme.ink, in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(bound: stage.label)
                                .font(.headline)
                                .foregroundStyle(Theme.ink)
                            if entries.contains(where: \.paid) { TaskAiMark() }
                        }
                        Text(bound: stage.about)
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                        // How it last went, and under it what waits: one
                        // line together broke in the middle of either.
                        if let last = ServerTaskRow.lastText(entries) {
                            Text(bound: last.text)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(last.warn ? Theme.warn : Theme.ink.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        }
                        if let waiting = WayTasks.waitingText(stage.waiting) {
                            Text(bound: waiting)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(stage.waiting == 0 ? Theme.inkSoft : Theme.ink)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            StageRunButton(night: night, stage: stage, size: 36)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// "dziś, 02:41 · czeka 2 140".
    static func line(_ stage: NightTasks.Stage, _ entries: [NightTasks.Entry]) -> (text: String, warn: Bool) {
        let last = ServerTaskRow.lastText(entries)
        var parts = [last?.text ?? ""]
        if let waiting = WayTasks.waitingText(stage.waiting) { parts.append(waiting) }
        return (parts.filter { !$0.isEmpty }.joined(separator: " · "), last?.warn == true)
    }
}

/// A step started now: all its tasks, in the night's order. "Nowe dzieła"
/// asks how many works to take in (Mateusz 2026-11-30: "poszerzyć katalog
/// w dzień gdy będę tak chciał").
struct StageRunButton: View {
    @Environment(AppModel.self) private var model
    @State private var confirm = false
    let night: NightTasks
    let stage: NightTasks.Stage
    /// The round button's side; nil for the wide "Uruchom teraz".
    var size: CGFloat? = nil

    /// About how many new works a run by day takes in: the server takes
    /// them ten at a time, each ten through its copies, picture and facts
    /// before the next (some eleven seconds a work).
    static let works = [50, 100, 300, 600]

    private var isCurrent: Bool { night.running?.current.map { stage.tasks.contains($0) } == true }
    private var isWaiting: Bool {
        guard let running = night.running else { return false }
        return stage.tasks.contains { running.tasks.contains($0) && !running.done.contains($0) } && !isCurrent
    }

    private var paid: Bool { night.entries(of: stage).contains(where: \.paid) }

    var body: some View {
        if let size, isCurrent {
            ProgressView().frame(width: size, height: size)
        } else if let size, isWaiting {
            Image(systemName: "clock")
                .foregroundStyle(Theme.inkSoft)
                .frame(width: size, height: size)
                .accessibilityLabel("czeka w kolejce")
        } else {
            button
                .disabled(night.running != nil)
                .accessibilityLabel("Uruchom teraz: \(stage.label)")
                .confirmationDialog(stage.label, isPresented: $confirm, titleVisibility: .visible) {
                    if stage.key == "intake" {
                        ForEach(Self.works, id: \.self) { count in
                            Button("Około \(count.grouped) dzieł") {
                                Task { await model.startNightStage(stage, works: count) }
                            }
                        }
                    } else {
                        Button("Uruchom teraz") {
                            Task { await model.startNightStage(stage) }
                        }
                    }
                    Button("Anuluj", role: .cancel) {}
                } message: {
                    Text(bound: message)
                }
        }
    }

    @ViewBuilder private var button: some View {
        if let size {
            Button {
                confirm = true
            } label: {
                Image(systemName: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: size, height: size)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .tint(Theme.ink)
        } else {
            Button {
                confirm = true
            } label: {
                Label(isCurrent || isWaiting ? "Trwa" : "Uruchom teraz", systemImage: isCurrent || isWaiting ? "hourglass" : "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .onFilled()
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.ink)
            .controlSize(.large)
        }
    }

    private var message: String {
        if stage.key == "intake" {
            return "Ile nowych dzieł ma dojść teraz? Serwer bierze je po 10 i każdą dziesiątkę od razu przeprowadza przez kopie, obraz i fakty: 100 dzieł to około 20 minut, 300 około godziny. Płatne kroki przejdą nocą albo po uruchomieniu całego ciągu."
        }
        return paid
            ? "Zadania kroku pójdą po kolei, tak jak w nocy. Część pyta AI: koszt z Twojego klucza, w granicach limitów."
            : "Zadania kroku pójdą po kolei, tak jak w nocy. Bez kosztów."
    }
}

/// One step of the way: what it does, what waits for each part of it, its
/// tasks (each to run alone) and switches, and the whole step run now.
struct StagePage: View {
    @Environment(AppModel.self) private var model
    let key: String

    private var night: NightTasks? { model.nightTasks }
    private var stage: NightTasks.Stage? { night?.stages?.first { $0.key == key } }
    private var number: Int? { night?.stages?.firstIndex { $0.key == key }.map { $0 + 1 } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let night, let stage {
                    content(night, stage)
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .pageWidth()
            .padding(.horizontal, Theme.gutter)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .paperPage()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if model.nightTasks == nil { await model.loadNightTasks() }
            if model.aiSettings == nil { await model.loadAiSettings() }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(model.nightTasks?.running != nil ? 4 : 20))
                guard !Task.isCancelled else { return }
                await model.loadNightTasks()
            }
        }
    }

    private var title: String {
        guard let stage else { return "Krok" }
        return number.map { "\($0) · \(stage.label)" } ?? stage.label
    }

    @ViewBuilder
    private func content(_ night: NightTasks, _ stage: NightTasks.Stage) -> some View {
        let entries = night.entries(of: stage)
        Card {
            Text(bound: Self.about[stage.key] ?? stage.about)
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            if let waiting = stage.waiting {
                Divider()
                waitingRow("Czeka na ten krok", waiting, strong: true)
                ForEach(stage.parts ?? []) { part in
                    waitingRow(part.label, part.waiting, strong: false)
                }
            } else if stage.key != "intake", stage.key != "discover" {
                Text(bound: "Liczę, ile dzieł czeka…")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        if let settings = model.aiSettings {
            let uses = WayTasks.uses(of: stage.key, settings.leftoverState?.uses ?? [])
            let switches = WayTasks.switches(stage.key, settings)
            if !uses.isEmpty || !switches.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Ustawienia", subtitle: uses.isEmpty ? nil : "Kiedy, ile i za ile")
                    Card {
                        ForEach(Array(switches.enumerated()), id: \.element.title) { index, row in
                            if index > 0 { Divider() }
                            TaskSwitchRow(row: row, settings: settings)
                        }
                        ForEach(Array(uses.enumerated()), id: \.element.key) { index, use in
                            if index > 0 || !switches.isEmpty { Divider() }
                            TaskRow(use: use, settings: settings)
                        }
                    }
                }
                .id("settings")
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Zadania kroku", subtitle: "W tej kolejności, każde można uruchomić osobno")
            Card {
                ForEach(Array(entries.enumerated()), id: \.element.name) { index, entry in
                    if index > 0 { Divider() }
                    ServerTaskRow(row: ServerRow(label: entry.label, entries: [entry]), running: night.running)
                }
            }
        }
        .id("tasks")
        let beside = WayTasks.besideRows(of: stage, night, uses: model.aiSettings?.leftoverState?.uses ?? [])
        if !beside.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Przy tym kroku", subtitle: "Nie dotyczy pojedynczego dzieła. Idzie nocą; uruchomisz też osobno")
                Card {
                    ForEach(Array(beside.enumerated()), id: \.element.label) { index, row in
                        if index > 0 { Divider() }
                        ServerTaskRow(row: row, running: night.running)
                    }
                }
            }
            .id("beside")
        }
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Na żądanie", subtitle: "Cały krok teraz, tak jak w nocy")
            Card { StageRunButton(night: night, stage: stage) }
        }
        .id("ondemand")
    }

    private func waitingRow(_ title: String, _ count: Int, strong: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(bound: title)
                .font(strong ? .subheadline.weight(.semibold) : .subheadline)
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 12)
            Text(bound: count == 0 ? "nic" : count.grouped)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(strong ? Theme.ink : Theme.inkSoft)
        }
    }

    /// What a step is for and why it stands where it does, in a sentence
    /// or two.
    static let about: [String: String] = [
        "intake": "Skąd przychodzą dzieła: klasyka malarstwa, losowania z muzeów, to, co pokazał Szukaj i co dobrały playlisty. Losowania idą tylko nocą, najwyżej 2 godziny 40 minut; w dzień uruchomisz je tutaj. Wylosowane dzieła od razu przechodzą kopie, obraz i fakty, po 10.",
        "copies": "Najpierw serwer sprawdza, czy nowe dzieło nie jest kopią albo fragmentem tego, co już jest. Kopie i detale nie idą dalej, więc nic się za nie nie płaci.",
        "selection": "Strażnik katalogu odkłada na bok znaczki, strony tekstu i zdjęcia sal. Dzieła, które masz w Ulubionych albo na playliście, nie odkłada nigdy.",
        "picture": "Dzieło, które przeszło kopie i selekcję, dostaje najlepsze zdjęcie. Kroki idą zawsze w tej kolejności, więc kadr i barwy liczone są raz, z ostatecznego obrazu. Kadr robi telefon, gdy pokazuje dzieło; serwer kadruje tylko nowe dzieła w ich dziesiątce.",
        "facts": "Technika, muzeum i miasto, kim jest artysta: z Wikidaty i stron muzeów, bez kosztów.",
        "texts": "Słowa kluczowe i polskie opisy pisze Claude. To jedyny płatny krok, dlatego stoi po wszystkich sitach: opis dostają tylko dzieła, które zostają w katalogu.",
        "discover": "To, co powstaje z całego katalogu: kopie razem, liczniki playlist, karty Odkrywaj, Propozycje dnia, kolejka ramki i Studium dnia. Ma zawsze zostawione ostatnie pół godziny nocy.",
    ]
}
