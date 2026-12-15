import PhotosUI
import SwiftUI

struct PlaylistDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// On its side (`Turning.everywhere`): the works four columns wide, each
    /// as wide as upright (Mateusz 2026-12-03 10:29, the playlist's inside).
    @Environment(\.verticalSizeClass) private var vertical
    let playlistID: Int
    @State private var editing: Playlist?
    @State private var confirmDelete = false
    /// Tapping a work takes it out of the playlist instead of opening it.
    @State private var removingItems = false
    @State private var syncing = false
    /// A new order asked, until the works come back in it.
    @State private var sorting = false
    /// "Prezentuj na ramce" asked, until the playlist plays.
    @State private var starting = false
    /// The first load failed: a retry instead of the skeleton.
    @State private var failed = false
    /// How far the page is scrolled, for the glow at the top.
    @State private var scrolled: CGFloat = 0
    /// "Kreatywny restaurator" for the owner: the works under 1600 px the
    /// batch would draw; nil for others, an album, or an older server.
    @State private var restorer: RestorerState?
    @State private var askingRestore = false
    @State private var restoring = false
    /// "Dodaj zdjęcia z rolki" in the "…" menu of a manual playlist
    /// (Mateusz 2026-12-15): the camera roll's photos straight in, without
    /// "Edytuj"; the same picker and upload as the editor's.
    @State private var pickingRoll = false
    @State private var rollPicked: [PhotosPickerItem] = []
    /// The magnifier beside "…" (Mateusz 2026-11-19: "Zdecydowanie lupa
    /// obok"): Szukaj's field and suggestions over the page, for this
    /// playlist's works alone, all of them; the grid narrows as words are
    /// typed.
    @State private var searching = false
    @State private var lookup = TermLookup()
    @State private var tokens: [SearchToken] = []
    @FocusState private var fieldFocused: Bool
    /// What the search found, and for what.
    @State private var found: ItemPage?
    @State private var foundFor: LibraryQuery?
    /// The search the server did not answer.
    @State private var failedFor: LibraryQuery?
    /// The search asked a moment ago and still unanswered.
    @State private var waitedFor: LibraryQuery?
    /// The grid's end is near: a large playlist's next works are asked for
    /// (its detail lists its first 400), or the search's next ones (no
    /// limit to a playlist, Mateusz 2026-11-29).
    @State private var nearEnd = false
    @State private var paging = false
    /// How many works were shown when a page brought nothing new: not
    /// asked again until that changes.
    @State private var pagedOut: Int?

    /// The next page is asked for this far before the grid's end.
    private static let pageAhead: CGFloat = 2400
    /// Works asked for at a time, past the detail's first ones.
    private static let pageSize = 400

    /// The works as last loaded; nil until the first load.
    private var detail: PlaylistDetail? { model.playlistDetails[playlistID] }
    /// The header shows at once from the list's tile while the works load.
    private var summary: PlaylistSummary? { detail?.playlist ?? model.playlists.first { $0.id == playlistID } }
    private var isActive: Bool { model.settings?.playlistId == playlistID }
    private var isAlbum: Bool { summary?.kind == .album }

    /// What the field asks: its chips, and the words being typed (the grid
    /// narrows while typing to what their suggestions find, as they count
    /// it); nil with nothing asked.
    private var searchQuery: LibraryQuery? {
        guard searching, !tokens.isEmpty || lookup.typing else { return nil }
        var rules = PlaylistRules()
        rules.setTokens(tokens)
        var query = LibraryQuery(rules: rules, limit: 200)
        query.playlist = playlistID
        query.typed = lookup.trimmed
        return query
    }

    /// The works the search found (the last answer while the next is asked).
    private var foundShown: ItemPage? { searchQuery == nil ? nil : found }

    /// The field asks what the server has not answered yet: the squares
    /// say so, the works before them pale (Mateusz 2026-11-20: "przez
    /// wiele sekund widać wszystkie dzieła i nic nie wskazuje na to że za
    /// chwilę lista się zawęzi").
    private var seeking: Bool {
        guard let query = searchQuery, foundFor != query, failedFor != query else { return false }
        // The whole playlist at once; what was found, after a moment (a
        // quick answer to the next letter does not flicker).
        return found == nil || waitedFor == query
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if let summary {
                    if !searching { header(summary) }
                    if summary.itemCount > 0 {
                        gridHeader(summary)
                            .padding(.top, 4)
                            .padding(.bottom, -8)
                    }
                } else {
                    HeaderSkeleton(collage: !onSide)
                }
                if let detail {
                    works(detail)
                        .transition(.opacity)
                } else if failed {
                    Button("Spróbuj ponownie", systemImage: "arrow.clockwise") {
                        Task { await load() }
                    }
                    .buttonStyle(ActionButtonStyle(wide: false))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 20)
                } else if (summary?.itemCount ?? 1) > 0 {
                    GridSkeleton(count: min(summary?.itemCount ?? 6, 6))
                        .transition(.opacity)
                }
            }
            // Full width from the first frame, also with nothing loaded yet.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
            .animation(.easeOut(duration: 0.3), value: detail == nil)
        }
        .glowLift($scrolled)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.containerSize.height > geometry.contentSize.height - Self.pageAhead
        } action: { _, near in
            nearEnd = near
            if near { Task { await more() } }
        }
        // Its cover's four works glow at the top, as its card does in Playlisty.
        .paperPage(glow: summary?.coverColors ?? [], lift: scrolled, colours: 4)
        .modifier(PlaylistSearchField(
            active: searching, lookup: lookup, tokens: $tokens, focused: $fieldFocused
        ) {
            withAnimation(.snappy) {
                searching = false
                found = nil
                foundFor = nil
            }
        })
        .onChange(of: searching) { _, now in GalleryLog.note("playlist: searching \(now)") }
        .task(id: searchQuery) { await find() }
        .task(id: searchQuery) {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { waitedFor = searchQuery }
        }
        .task { await searchForScreenshot() }
        .navigationBarTitleDisplayMode(.inline)
        // On its side the page does not drop as it arrives (Mateusz
        // 2026-12-04 00:11, 1.145.524: a playlist's page fell 24 points).
        .steadyUnderTheBar()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                // Every playlist's works can be searched, also someone
                // else's and an album's.
                if !removingItems, !searching {
                    Button("Szukaj w playliście", systemImage: "magnifyingglass") { startSearch() }
                        .disabled((summary?.itemCount ?? 0) == 0)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if removingItems {
                    Button("Gotowe") { withAnimation { removingItems = false } }
                        .fontWeight(.semibold)
                } else if summary?.isMine == false {
                    // Someone else's shared playlist: played, not changed.
                    if let name = summary?.ownerName, !name.isEmpty {
                        Text("Playlista: \(name)")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                } else {
                    Menu {
                        Button("Edytuj", systemImage: "slider.horizontal.3") { editing = playlistBody() }
                            .disabled(detail == nil)
                        if takesRollPhotos {
                            Button("Dodaj zdjęcia z rolki", systemImage: "photo.on.rectangle.angled") {
                                pickingRoll = true
                            }
                        }
                        if isAlbum {
                            Button("Synchronizuj z albumem", systemImage: "arrow.triangle.2.circlepath") { sync() }
                                .disabled(syncing)
                        }
                        if !isAlbum, let sort = summary?.sort {
                            sortMenu(sort)
                        }
                        // Not in "Restaurator" itself: its works are restored.
                        if let restorer, summary?.isRestorer != true { restorerButton(restorer) }
                        Button(isAlbum ? "Usuń zdjęcia z playlisty" : "Usuń dzieła z playlisty", systemImage: "minus.circle") {
                            withAnimation { removingItems = true }
                        }
                        .disabled(detail?.items.isEmpty ?? true)
                        if let removed = detail?.playlist.rules.excludeIds.count, removed > 0,
                           detail?.playlist.kind != .manual
                        {
                            Button("Przywróć usunięte (\(removed))", systemImage: "arrow.uturn.backward") {
                                restoreRemoved()
                            }
                        }
                        if summary?.isFavorites != true, summary?.isRestorer != true {
                            // "Ulubione" is always there, even with no hearts;
                            // "Restaurator" too (Mateusz 2026-11-29).
                            Button("Usuń playlistę", systemImage: "trash", role: .destructive) { confirmDelete = true }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .confirmationDialog(
                        restorer.map { "Odnowić \(Names.works($0.items))?" } ?? "",
                        isPresented: $askingRestore,
                        titleVisibility: .visible,
                        presenting: restorer
                    ) { asked in
                        Button("Odnów") { Task { await restore(asked) } }
                        Button("Anuluj", role: .cancel) {}
                    } message: { asked in
                        Text(bound: restoreMessage(asked))
                    }
                    .confirmationDialog("Usunąć playlistę?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Usuń", role: .destructive) {
                            Task {
                                try? await model.backend.deletePlaylist(id: playlistID)
                                model.playlistDetails[playlistID] = nil
                                await model.refreshPlaylists()
                                dismiss()
                            }
                        }
                    }
                }
            }
        }
        .task(id: [playlistID, model.libraryRevision]) { await load() }
        .sheet(item: $editing, onDismiss: { Task { await load() } }) { playlist in
            PlaylistEditorView(playlist: playlist)
        }
        .photosPicker(
            isPresented: $pickingRoll, selection: $rollPicked, maxSelectionCount: 100,
            selectionBehavior: .ordered, matching: .images
        )
        .onChange(of: rollPicked) { _, items in
            guard !items.isEmpty else { return }
            rollPicked = []
            let name = summary?.name ?? "Playlista"
            Task { [model, playlistID] in
                await Self.addRollPhotos(items, to: playlistID, name: name, model: model)
            }
        }
    }

    /// The phone on its side (`Turning.everywhere`).
    private var onSide: Bool { vertical == .compact }

    /// Two columns upright, four on its side; a tap opens the work's card
    /// either way (the quick preview beside the grid is gone, Mateusz
    /// 2026-12-03 19:12: "Rezygnujemy z podglądu na połowie ekranu w
    /// liście").
    private var gridColumns: Int { onSide ? 4 : 2 }

    @ViewBuilder
    private func works(_ detail: PlaylistDetail) -> some View {
        if seeking {
            VStack(spacing: 22) {
                SearchWaiting()
                // What was found for the words before, until the answer.
                if let found = foundShown, !found.items.isEmpty {
                    MasonryGrid(items: found.items, columns: gridColumns) { item in card(item) }
                        .opacity(0.35)
                        .allowsHitTesting(false)
                }
            }
            .transition(.opacity)
        } else if let query = searchQuery, failedFor == query {
            EmptyStateView(
                title: "Szukanie nie odpowiada",
                message: "Serwer nie odpowiedział. Zmień słowa albo spróbuj za chwilę."
            )
        } else if let found = foundShown, found.items.isEmpty {
            EmptyStateView(
                title: "Nic nie znaleziono",
                message: "Żadne dzieło tej playlisty nie pasuje do tego szukania."
            )
        } else if let found = foundShown {
            VStack(spacing: 22) {
                MasonryGrid(items: found.items, columns: gridColumns) { item in card(item) }
                    .framePositionProbe("grid")
                // More found than came: the next ones as the end nears.
                if found.items.count < found.total, pagedOut != found.items.count {
                    SearchWaiting()
                }
            }
        } else if !detail.items.isEmpty {
            VStack(spacing: 22) {
                MasonryGrid(items: detail.items, columns: gridColumns) { item in card(item) }
                    .framePositionProbe("grid")
                // A large playlist's next works, as the end nears.
                if detail.items.count < detail.playlist.itemCount, pagedOut != detail.items.count {
                    SearchWaiting()
                }
            }
        } else {
            EmptyStateView(
                title: "Pusta playlista",
                message: Self.emptyMessage(detail.playlist)
            )
        }
    }

    /// Hearts only where they tell something: in Ulubione (or any list of
    /// favourites alone) every tile would wear one.
    private var hearts: Bool {
        !(detail?.items.allSatisfy(\.favorite) ?? false)
    }

    @ViewBuilder
    private func card(_ item: ItemSummary) -> some View {
        if removingItems {
            Button { remove(item) } label: {
                // The minus takes the heart's corner: what is yours.
                ArtCard(item: item, showsFavorite: false)
                    .overlay(alignment: .topTrailing) {
                        CornerMark(systemImage: "minus")
                            .offset(x: CornerMark.overhang, y: -CornerMark.overhang)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Usuń z playlisty: \(item.title)")
        } else {
            NavigationLink(value: item.id) { ArtCard(item: item, showsFavorite: false) }
                .buttonStyle(.plain)
                .contextMenu {
                    WorkMenu(item: item)
                    Button("Usuń z playlisty", systemImage: "minus.circle", role: .destructive) { remove(item) }
                }
                .overlay(alignment: .topTrailing) {
                    if hearts { LikeHeart(item: item) }
                }
        }
    }

    private func header(_ playlist: PlaylistSummary) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // Not on its side: the works straight under the name (Mateusz
            // 2026-12-03 15:00: "W trybie poziomym bez kafla nagłówka
            // (kompozycji 4 dzieł)").
            if !onSide {
                Collage(itemIDs: playlist.coverItemIds, title: playlist.name, spacing: 3, opensWorks: true)
                    .aspectRatio(1.6, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 18, y: 10)
                    .framePositionProbe("collage")
            }
            // On its side "Prezentuj na ramce" beside the name, not under
            // it across the page, and an album's card with it (Mateusz
            // 2026-12-03 19:35: "W poziomie Przesuńmy guziki obok nazwy
            // playlisty", "W przypadku iCloud razem z białym blokiem").
            if onSide {
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Eyebrow(Self.eyebrow(playlist.kind), color: Theme.vermilion)
                        Text(bound: playlist.name)
                            .font(.serif(32, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        if !playlist.description.isEmpty {
                            Text(bound: playlist.description)
                                .font(.serif(17))
                                .foregroundStyle(Theme.inkSoft)
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: 14) {
                        if let album = playlist.album {
                            AlbumCard(album: album, sync: playlist.albumSync, syncing: syncing) { sync() }
                        }
                        if !removingItems {
                            presents(playlist)
                        }
                    }
                    .frame(width: Self.sideColumn)
                }
            } else {
                Eyebrow(Self.eyebrow(playlist.kind), color: Theme.vermilion)
                Text(bound: playlist.name)
                    .font(.serif(32, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                if !playlist.description.isEmpty {
                    Text(bound: playlist.description)
                        .font(.serif(17))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            // Only rules that say more than the name; the count and the
            // order head the grid below (Mateusz 2026-11-13, variant B).
            if playlist.kind == .smart && RulesSummary.hasChips(playlist.rules, name: playlist.name, names: model.termNames) {
                RulesSummary(rules: playlist.rules, name: playlist.name)
            }
            if let album = playlist.album, !onSide {
                AlbumCard(album: album, sync: playlist.albumSync, syncing: syncing) { sync() }
            }
            if removingItems {
                Label(
                    Self.removeHint(playlist.kind),
                    systemImage: "hand.tap"
                )
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Theme.vermilion.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
            } else if !onSide {
                presents(playlist)
            }
        }
    }

    /// On its side: the width of "Prezentuj na ramce" (and an album's card
    /// over it) beside the name.
    static let sideColumn: CGFloat = 380

    /// "Prezentuj na ramce", or the state when it is on the frame already.
    @ViewBuilder
    private func presents(_ playlist: PlaylistSummary) -> some View {
        if model.isGuest {
            // A guest sends nothing to the frame.
            EmptyView()
        } else if isActive {
            // A state, not a button: outlined in vermilion, like a label button.
            Label("Teraz prezentowane na ramce", systemImage: "photo.fill")
                .labelStyle(ActionLabelStyle())
                .foregroundStyle(Theme.vermilion)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(LabelButton.shape.strokeBorder(Theme.vermilion, lineWidth: 1))
        } else {
            Button {
                Task {
                    starting = true
                    defer { starting = false }
                    await model.play(playlist)
                }
            } label: {
                Label {
                    Text("Prezentuj na ramce")
                } icon: {
                    if starting {
                        ProgressView().tint(Theme.paper)
                    } else {
                        Image(systemName: "photo.fill")
                    }
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(playlist.itemCount == 0 || starting)
            .sensoryFeedback(.impact(weight: .medium), trigger: starting) { _, now in now }
        }
    }

    private static func eyebrow(_ kind: PlaylistKind) -> String {
        switch kind {
        case .smart: "Playlista inteligentna"
        case .album: "Album iCloud"
        case .manual: "Playlista"
        }
    }

    private static func emptyMessage(_ playlist: PlaylistSummary) -> String {
        if playlist.isFavorites { return "Stuknij serduszko przy dziele, a trafi tutaj." }
        return switch playlist.kind {
        case .manual: "Dodawaj dzieła w edycji playlisty albo przyciskiem z listą i plusem na karcie dzieła."
        case .album: "Album jest pusty albo jeszcze się synchronizuje."
        case .smart: "Żadne dzieło nie spełnia reguł. Zmień je albo dodaj nowe obrazy z muzeów."
        }
    }

    private static func removeHint(_ kind: PlaylistKind) -> String {
        switch kind {
        case .smart:
            "Stuknij dzieło, aby usunąć je z playlisty. Nie wróci, choć pasuje do reguł; "
                + "przywrócisz je w menu „…”."
        case .album:
            "Stuknij zdjęcie, aby nie pokazywać go na ramce. W albumie zostaje; "
                + "przywrócisz je w menu „…”."
        case .manual: "Stuknij dzieło, aby usunąć je z playlisty."
        }
    }

    /// Over the works: how many, and in what order. The order opens the
    /// same choice as "Sortuj" in the "…" menu; on someone else's playlist,
    /// and on an album, it only tells.
    private func gridHeader(_ playlist: PlaylistSummary) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(bound: seeking ? "Szukam…" : foundShown.map { Self.foundText($0.total, of: playlist.itemCount) } ?? playlist.countText)
                .font(.serif(19, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .contentTransition(.numericText())
            Spacer(minLength: 0)
            if playlist.kind != .album, let sort = playlist.sort, let label = sort.shortCaption {
                if playlist.isMine {
                    Menu {
                        sortOptions(sort)
                    } label: {
                        SortChip(text: label, busy: sorting, menu: true)
                    }
                    .disabled(detail == nil || sorting)
                    .accessibilityLabel("Sortuj: \(sort.caption ?? label)")
                } else {
                    SortChip(text: label, busy: false, menu: false)
                        .accessibilityLabel(sort.caption ?? label)
                }
            }
        }
    }

    /// "1 z 6 dzieł": how many of the playlist's works the search found.
    static func foundText(_ found: Int, of all: Int) -> String {
        "\(found) z \(all) \(all == 1 ? "dzieła" : "dzieł")"
    }

    /// The magnifier: the field over the page, with the keyboard.
    private func startSearch() {
        lookup.playlist = playlistID
        lookup.clear()
        tokens = []
        withAnimation(.snappy) { searching = true }
        Task {
            // "Słowa" find what the works show too: their counts with a plus.
            if let status = try? await model.backend.looksStatus() {
                lookup.looks = status.enabled && status.ready
            }
        }
    }

    /// `-screen playlist-search -typed <words>`: the magnifier tapped and
    /// the words typed; `-scroll found` presses Return after them.
    private func searchForScreenshot() async {
        guard LaunchRoute.screen == "playlist-search", !searching else { return }
        try? await Task.sleep(for: .milliseconds(900))
        startSearch()
        try? await Task.sleep(for: .milliseconds(700))
        lookup.text = LaunchRoute.typed ?? ""
        guard LaunchRoute.scroll == "found" else { return }
        try? await Task.sleep(for: .milliseconds(2500))
        if let chosen = lookup.chosen { lookup.pick(chosen, into: $tokens) }
        SearchKeyboard.putAway()
        fieldFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// Asks the server for the playlist's works that fit the field, a
    /// moment after the last letter; "Słowa" whose works that look so come
    /// later are asked again then (as in Szukaj).
    private func find() async {
        guard let query = searchQuery else {
            found = nil
            foundFor = nil
            return
        }
        try? await Task.sleep(for: .milliseconds(foundFor == nil ? 120 : 260))
        guard !Task.isCancelled else { return }
        for round in 0 ..< 3 {
            let page: ItemPage
            do {
                page = try await model.backend.items(query)
            } catch {
                guard !Task.isCancelled, round == 0 else { return }
                withAnimation(.snappy) { failedFor = query }
                return
            }
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) {
                found = page
                foundFor = query
                pagedOut = nil
            }
            guard page.later == true, round < 2 else { return }
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
        }
    }

    /// "Sortuj" in the "…" menu: the key, then which way round
    /// (Mateusz 2026-11-12: "ustawienie sortowania dajmy w menu „…”").
    private func sortMenu(_ sort: PlaylistSort) -> some View {
        Menu {
            sortOptions(sort)
        } label: {
            Label("Sortuj", systemImage: "arrow.up.arrow.down")
        }
        .disabled(detail == nil || sorting)
    }

    @ViewBuilder
    private func sortOptions(_ sort: PlaylistSort) -> some View {
        Picker("Sortuj według", selection: Binding(
            get: { sort.known },
            set: { key in if let key, key != sort.known { setSort(PlaylistSort(key)) } }
        )) {
            ForEach(PlaylistSort.Key.allCases) { key in
                Label(key.title, systemImage: key.systemImage).tag(Optional(key))
            }
        }
        .pickerStyle(.inline)
        if let key = sort.known {
            Picker("Kolejność", selection: Binding(
                get: { sort.reverse },
                set: { reverse in if reverse != sort.reverse { setSort(PlaylistSort(key, reverse: reverse)) } }
            )) {
                Text(key.direction(reverse: false)).tag(false)
                Text(key.direction(reverse: true)).tag(true)
            }
            .pickerStyle(.inline)
        }
    }

    /// Asks the server for the new order: the grid, and the frame's next
    /// pictures when it does not shuffle, follow it.
    private func setSort(_ sort: PlaylistSort) {
        Task {
            sorting = true
            defer { sorting = false }
            do {
                let updated = try await model.backend.sortPlaylist(id: playlistID, sort: sort)
                withAnimation(.snappy) { model.playlistDetails[playlistID] = updated }
                await model.refreshPlaylists()
            } catch {
                model.show(error)
            }
        }
    }

    private func playlistBody() -> Playlist? {
        guard let summary = detail?.playlist else { return nil }
        return Playlist(
            id: summary.id, name: summary.name, description: summary.description, kind: summary.kind,
            rules: summary.rules, itemIds: detail?.itemIds ?? [], album: summary.album,
            theme: summary.theme, shared: summary.shared, grows: summary.grows
        )
    }

    /// Photos can be added only to the owner's own manual playlists (the
    /// server adds works to manual ones alone), not to "Restaurator".
    private var takesRollPhotos: Bool {
        summary?.kind == .manual && summary?.isRestorer != true
    }

    /// Reads the chosen photos as the editor does (upright JPEG, date and
    /// place), uploads them and adds them to the playlist, in the
    /// background, followed on a card.
    @MainActor
    private static func addRollPhotos(
        _ items: [PhotosPickerItem], to playlistID: Int, name: String, model: AppModel
    ) async {
        let notices = model.notices
        let card = notices.begin("„\(name)”: wczytuję zdjęcia", background: true)
        var added: [String] = []
        do {
            for (index, picked) in items.enumerated() {
                notices.update(
                    card, title: "„\(name)”: wysyłam zdjęcia",
                    fraction: Double(index) / Double(items.count), count: "\(index) z \(items.count)"
                )
                guard let data = try? await picked.loadTransferable(type: Data.self) else { continue }
                let photo = await Task.detached(priority: .userInitiated) { PickedPhoto(original: data) }.value
                guard let photo else { continue }
                let item = try await model.backend.uploadPhoto(photo.upload)
                added.append(item.id)
            }
            guard !added.isEmpty else {
                notices.end(card, .warning, "Nie udało się wczytać zdjęć")
                return
            }
            let updated = try await model.backend.addToPlaylist(id: playlistID, itemIDs: added)
            model.playlistDetails[playlistID] = updated
            model.libraryChanged()
            await model.refreshPlaylists()
            notices.end(card, .done, "„\(name)”: dodano \(Names.photos(added.count))")
        } catch {
            notices.fail(error, in: card)
        }
    }

    /// Syncs the album now and shows the result when it is done.
    private func sync() {
        Task {
            syncing = true
            defer { syncing = false }
            do {
                let jobID = try await model.backend.syncAlbum(playlistID: playlistID)
                let job = try await watchJob(jobID, backend: model.backend) { _ in }
                await load()
                await model.refreshPlaylists()
                if !job.error.isEmpty {
                    model.notices.fail("Nie udało się zsynchronizować albumu", job.error)
                } else {
                    model.notices.done(job.itemIds.isEmpty ? "Album bez zmian" : "Nowe zdjęcia: \(job.itemIds.count)")
                }
            } catch {
                model.show(error)
            }
        }
    }

    private func remove(_ item: ItemSummary) {
        Task {
            do {
                let updated = try await model.backend.removeFromPlaylist(id: playlistID, itemID: item.id)
                withAnimation(.snappy) {
                    model.playlistDetails[playlistID] = updated
                    if updated.items.isEmpty { removingItems = false }
                    // Out of what the search found too.
                    if let page = found, page.items.contains(where: { $0.id == item.id }) {
                        found = ItemPage(
                            total: max(page.total - 1, 0), items: page.items.filter { $0.id != item.id },
                            later: page.later
                        )
                    }
                }
                await model.refreshPlaylists()
            } catch {
                model.show(error)
            }
        }
    }

    /// Brings back the works taken out of a smart or album playlist.
    private func restoreRemoved() {
        guard var playlist = playlistBody() else { return }
        playlist.rules.excludeIds = []
        Task {
            do {
                let updated = try await model.backend.savePlaylist(playlist)
                withAnimation(.snappy) { model.playlistDetails[playlistID] = updated }
                await model.refreshPlaylists()
            } catch {
                model.show(error)
            }
        }
    }

    /// Pages of works while the grid's end is near: the search's, else the
    /// playlist's past the first its detail lists. Stops at a page that
    /// brings nothing new or fails (asked again on the next scroll).
    private func more() async {
        guard !paging else { return }
        paging = true
        defer { paging = false }
        while nearEnd, !Task.isCancelled, await nextPage() {}
    }

    /// One more page; false when there is none to ask or it brought nothing.
    private func nextPage() async -> Bool {
        if let query = searchQuery {
            guard foundFor == query, let page = found, page.items.count < page.total,
                  pagedOut != page.items.count
            else { return false }
            var next = query
            next.offset = page.items.count
            guard let got = try? await model.backend.items(next) else { return false }
            // The words changed meanwhile: that page is someone else's.
            guard searchQuery == query, foundFor == query, let now = found,
                  now.items.count == page.items.count
            else { return false }
            let have = Set(now.items.map(\.id))
            let fresh = got.items.filter { !have.contains($0.id) }
            guard !fresh.isEmpty else {
                pagedOut = now.items.count
                return false
            }
            found = ItemPage(total: got.total, items: now.items + fresh, later: now.later)
            return true
        }
        guard let detail, detail.items.count < detail.playlist.itemCount, pagedOut != detail.items.count else {
            return false
        }
        let got: ItemPage
        do {
            got = try await model.backend.playlistItems(id: playlistID, offset: detail.items.count, limit: Self.pageSize)
        } catch {
            pagedOut = detail.items.count  // the squares go; asked again once it is loaded anew
            return false
        }
        // Loaded again meanwhile (sorted, a work taken out): its first page.
        guard let now = model.playlistDetails[playlistID], now.items.count == detail.items.count else { return false }
        let have = Set(now.items.map(\.id))
        let fresh = got.items.filter { !have.contains($0.id) }
        guard !fresh.isEmpty else {
            pagedOut = now.items.count
            return false
        }
        model.playlistDetails[playlistID] = PlaylistDetail(
            playlist: now.playlist, itemIds: now.itemIds, items: now.items + fresh
        )
        return true
    }

    private func load() async {
        failed = false
        do {
            let loaded = try await model.backend.playlist(id: playlistID)
            model.playlistDetails[playlistID] = loaded
            pagedOut = nil
            model.noteOpened(loaded.playlist)
        } catch {
            if Task.isCancelled { return }
            failed = detail == nil
            model.show(error)
        }
        if model.isOwner, !isAlbum, summary?.isMine != false {
            restorer = await model.restorerState(playlistID: playlistID)
        }
    }

    /// "Restauracja dzieł" in the "…" menu, for the owner (Mateusz
    /// 2026-11-13): the playlist's small works drawn again by Google's
    /// model through its Batch, the same "Restauracja" as on a work's card
    /// (Mateusz 2026-12-01: „W tym miejscu powinna być restauracja od
    /// Google”), not our own model.
    private func restorerButton(_ state: RestorerState) -> some View {
        Button {
            askingRestore = true
        } label: {
            Label {
                Text(bound: "Restauracja dzieł")
                Text(bound: restorerLine(state))
            } icon: {
                LowRes.proMenuImage
            }
        }
        .disabled(state.pro != true || state.items == 0 || restoring)
    }

    private func restorerLine(_ state: RestorerState) -> String {
        if state.pro != true { return "Potrzebny klucz Gemini w Konfiguracji" }
        if restoring { return "Zamawiam…" }
        if state.items > 0 { return "\(Names.works(state.items)) w niskiej rozdzielczości" }
        if state.waiting > 0 { return "Zamówione, gotowe w ciągu doby" }
        return "Nie ma czego odnawiać"
    }

    private func restoreMessage(_ state: RestorerState) -> String {
        let cost = state.usd > 0 ? ", za ok. \(AiSection.usd(state.usd))" : ""
        return "Model Google przerysuje dzieła tej playlisty w niskiej rozdzielczości, w ciągu doby\(cost). Odnowione dostaną złote iskierki i trafią do playlisty Restaurator. Zmianę cofa „Przywróć zdjęcie muzeum” w „Szukaj lepszej kopii” na karcie."
    }

    private func restore(_ asked: RestorerState) async {
        restoring = true
        defer { restoring = false }
        if let fresh = await model.restorePlaylist(id: playlistID, asked: asked.items) {
            restorer = fresh
        }
    }
}

/// Szukaj's field on a playlist's page while its magnifier is on: the
/// field and its suggestions, counted in the playlist (`TermLookup.playlist`).
/// Off, the page has no search field at all.
private struct PlaylistSearchField: ViewModifier {
    let active: Bool
    let lookup: TermLookup
    @Binding var tokens: [SearchToken]
    var focused: FocusState<Bool>.Binding
    let onClose: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if active {
            content
                .termSearch(
                    lookup, tokens: $tokens, focused: focused, prompt: "Szukaj w tej playliście",
                    opensAtOnce: true, onClose: onClose
                )
                // No groups' bar here: right over the keyboard.
                .termSuggestions(lookup, tokens: $tokens, focused: focused, overKeyboard: 10)
        } else {
            content
        }
    }
}

/// The playlist's order over its grid: a quiet capsule, like a rule chip,
/// with a chevron when it opens the choice.
private struct SortChip: View {
    let text: String
    let busy: Bool
    let menu: Bool

    var body: some View {
        HStack(spacing: 6) {
            if busy {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "arrow.up.arrow.down")
                    .imageScale(.small)
            }
            Text(bound: text)
                .lineLimit(1)
                .contentTransition(.opacity)
            if menu {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Theme.inkSoft)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(Theme.mat.opacity(0.7), in: Capsule())
        .contentShape(Capsule())
    }
}

/// Stand-in for a playlist's header when it opens before the list loaded.
private struct HeaderSkeleton: View {
    /// Upright only (`header`).
    var collage = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if collage {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Theme.mat)
                    .aspectRatio(1.6, contentMode: .fit)
            }
            Capsule().fill(Theme.mat).frame(width: 120, height: 10)
            Capsule().fill(Theme.mat).frame(width: 220, height: 26)
        }
        .breathing()
        .accessibilityHidden(true)
    }
}

/// Where a playlist's works will be: quiet cards in two columns, breathing
/// slowly, that give way to the works as they load.
struct GridSkeleton: View {
    var count = 6
    /// Proportions that read as a mix of portraits and landscapes.
    private static let aspects: [CGFloat] = [0.78, 1.3, 1.0, 0.72, 1.45, 0.9]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(0 ..< 2, id: \.self) { column in
                VStack(spacing: 16) {
                    ForEach(Array(stride(from: column, to: count, by: 2)), id: \.self) { index in
                        card(Self.aspects[index % Self.aspects.count])
                    }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
        }
        .breathing()
        .accessibilityElement()
        .accessibilityLabel("Wczytuję dzieła")
    }

    private func card(_ aspect: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Theme.mat)
                .aspectRatio(aspect, contentMode: .fit)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(Theme.mat).frame(height: 11).padding(.trailing, 24)
                Capsule().fill(Theme.mat).frame(width: 70, height: 8)
            }
        }
    }
}

private struct Breathing: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var dim = false

    func body(content: Content) -> some View {
        content
            // Fades in only when the load takes a moment, so a quick one
            // goes straight from the header to the works without a flash.
            .opacity(shown ? 1 : 0)
            .opacity(dim ? 0.55 : 1)
            .onAppear {
                withAnimation(.easeIn(duration: 0.3).delay(0.2)) { shown = true }
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true).delay(0.5)) { dim = true }
            }
    }
}

extension View {
    /// A placeholder's slow pulse while something loads.
    func breathing() -> some View { modifier(Breathing()) }
}

/// An album playlist's source: the order it shows photos in and the last sync.
struct AlbumCard: View {
    let album: AlbumSource
    let sync: AlbumSync?
    let syncing: Bool
    let onSync: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "icloud")
                    .font(.title3)
                    .foregroundStyle(Theme.inkSoft)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bound: sync.flatMap { $0.name.isEmpty ? nil : $0.name } ?? "Album udostępniony")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    Text(bound: status)
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer()
                Button(action: onSync) {
                    if syncing {
                        ProgressView()
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
                .disabled(syncing)
                .accessibilityLabel("Synchronizuj z albumem")
            }
            if let error = sync?.error, !error.isEmpty {
                Label("Ostatnia synchronizacja nie powiodła się: \(error)", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Theme.bad)
            }
            Divider()
            HStack {
                Text("Kolejność").foregroundStyle(Theme.ink)
                Spacer()
                Text(bound: album.order.title).foregroundStyle(Theme.inkSoft)
            }
            .font(.subheadline)
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline))
    }

    private var status: String {
        guard let sync else { return "Jeszcze nie synchronizowano" }
        return "Synchronizacja \(When.ago(sync.at) ?? "niedawno") · co 30 minut"
    }
}
