import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Playlists: what the frame presents now and all collections, smart and manual.
struct PlaylistsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var vertical
    @State private var editing: Playlist?
    @State private var path = NavigationPath()
    /// The playlist whose deletion waits for a yes.
    @State private var deleting: PlaylistSummary?
    /// How far the page is scrolled, for the glow of the card on top.
    @State private var scrolled: CGFloat = 0
    /// The same for the cards of the grid (`CardsGrid`).
    @State private var lift = ScrollLift()
    /// "Dodaj własne dzieło" on the whole screen.
    @State private var addingOwn = ["own-start", "own-scan", "own-scan2", "own-guide", "own-cut", "own-balance", "own-bright", "own-describe", "own-card"].contains(LaunchRoute.screen)

    private var active: PlaylistSummary? {
        guard let id = model.settings?.playlistId else { return nil }
        // Another person's private playlist on the frame: as the player has it.
        return model.playlists.first { $0.id == id } ?? model.player?.playlist.flatMap { $0.id == id ? $0 : nil }
    }

    /// The collections in the order I put the cards (the server keeps it for
    /// each person; my "Ulubione" first, next to "Propozycje", until then).
    private var ordered: [PlaylistSummary] { model.playlists }

    /// Under "Propozycje dnia": how many works today, else where they come from.
    private var suggestionsLine: String {
        guard let count = model.dayPicks?.items.count, count > 0 else { return "z „Dziś dla Ciebie”" }
        return "\(Names.works(count)) na dziś"
    }

    /// The frame plays Propozycje: no playlist.
    private var suggestionsActive: Bool { model.settings != nil && model.settings?.playlistId == nil }

    /// The cover of "Teraz prezentowane" glows behind it, as the picture
    /// does in Teraz: the main colour of each of its (up to) four works.
    private var glow: [ColorSwatch] {
        if let active { return active.coverColors ?? [] }
        guard suggestionsActive else { return [] }
        return model.suggestionCover.prefix(4).compactMap { work in
            work.item.colors.max { $0.weight < $1.weight }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: SuggestionsView.headingGap) {
                    // On its side the first row as low as Odkrywaj's first cards,
                    // under their heading (Mateusz 2026-12-04 20:54: "w
                    // playlistach 1 wiersz kafelków zacznij na wysokości jak
                    // kafelki w odkrywaj (niżej)"): the room of a heading as
                    // Odkrywaj's, with none shown (2026-12-03 21:33: "bez
                    // nagłówka").
                    if barless {
                        SeeAllHeader(title: "Playlisty")
                            .hidden()
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 26) {
                        // On its side it is the grid's first card (`GridCard.playing`).
                        if !nowInGrid { nowPlaying }
                        // Every card is as tall as the others (`CardCaption`): rows of
                        // different heights made the lazy grid jump while scrolling.
                        CardsGrid(
                            items: gridItems, cells: gridCells, revision: gridRevision, previews: gridPreviews,
                            menus: gridMenus, open: openCard,
                            arranged: { cards in Task { await model.arrangeCards(withPlaying(cards)) } },
                            deleting: $deleting, delete: { playlist in Task { await delete(playlist) } },
                            playing: nowInGrid ? playingCard : nil
                        )
                    }
                }
                .environment(\.parallaxLift, scrolled)
                .pageWidth()
                .padding(.horizontal, Theme.gutter)
                // On its side "Teraz prezentowane" from the screen's top, as
                // the study of the day in Odkrywaj (Mateusz 2026-12-03 21:55:
                // "zaczyna się za nisko, podnieśmy go do góry").
                .padding(.top, barless ? Self.sideTop : 0)
                .padding(.bottom, 40)
            }
            .upWithoutTheBar(barless)
            // With no bar, its "+" where the bar had it.
            .overlay {
                if barless {
                    addMenu
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(.top, Self.sidePlusTop)
                        .padding(.trailing, Self.sidePlusTrailing)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .ignoresSafeArea(.container, edges: [.top, .trailing])
                }
            }
            .glowLift($scrolled)
            .onChange(of: scrolled) { _, value in lift.value = value }
            .paperPage(glow: glow, lift: scrolled, colours: 4)
            // On its side the "+" alone in the bar (Mateusz 2026-12-03
            // 21:33: "bez nagłówka").
            .titleUpright("Playlisty", root: true)
            .serverLinkBadge()
            .toolbar {
                toolbar
            }
            .navigationDestination(for: Int.self) { id in
                PlaylistDetailView(playlistID: id)
            }
            .navigationDestination(for: SuggestionsRoute.self) { _ in
                SuggestionsPage(path: $path)
            }
            .navigationDestination(for: HiddenRoute.self) { _ in
                HiddenWorksView()
            }
            .navigationDestination(for: OwnWorksRoute.self) { _ in
                OwnWorksView(add: { addingOwn = true })
            }
            .fullScreenCover(isPresented: $addingOwn) {
                OwnWorkFlow(mode: .add) { item in path.append(item.id) }
                    .standsUpright()
            }
            .navigationDestination(for: String.self) { id in
                ItemDetailView(itemID: id)
            }
            .navigationDestination(for: ArtTheme.self) { theme in
                ThemeView(theme: theme)
            }
            .navigationDestination(for: ThemeGroupRoute.self) { route in
                ThemeGroupView(name: route.name)
            }
            .navigationDestination(for: SuggestionRowRoute.self) { route in
                SuggestionRowGridView(key: route.key)
            }
            .navigationDestination(for: DailyRoute.self) { route in
                DailyView(route: route)
            }
            .navigationDestination(for: StudiesRoute.self) { _ in
                StudiesGridView()
            }
            .sheet(item: $editing) { playlist in
                PlaylistEditorView(playlist: playlist)
            }
            .refreshable { await model.refreshPlaylists() }
            .task { if model.playlists.isEmpty { await model.refreshPlaylists() } }
            // Made once a day on the server: today's, also on a page kept open overnight.
            .task { await model.refreshDayPicks() }
            .onChange(of: model.playlists.first?.id) { _, first in
                launchRoute(first)
            }
        }
        // The first page opened over this one with no bar shows its own
        // once it is in (`SteadyUnderTheBar`). On the stack, not on its
        // first page: from there it never reached the pages opened over it
        // (run 48 on the Mac: "bar waits false" all along the way in).
        .environment(\.overBarless, barless ? path.count : 0)
        .opensStudies(on: $path)
        .backToRoot { path = NavigationPath() }
        // A notification's work (`AppModel.cardToOpen`), on top of what is open.
        .onChange(of: model.cardToOpen, initial: true) { _, id in
            guard let id else { return }
            model.cardToOpen = nil
            path.append(id)
        }
    }

    /// "Teraz prezentowane" above the grid: the playlist on the frame (or
    /// Propozycje) opens its page; its cover's works one at a time
    /// (`CoverSlideshow`).
    @ViewBuilder
    private var nowPlaying: some View {
        if let active, model.playlists.contains(where: { $0.id == active.id }) {
            NavigationLink(value: active.id) {
                playing(active)
            }
            .buttonStyle(.plain)
        } else if let active, active.ownWorks == true {
            // "Kolekcja prywatna" on the frame: opens the collection.
            NavigationLink(value: OwnWorksRoute()) {
                playing(active)
            }
            .buttonStyle(.plain)
        } else if let active {
            // Someone else's, not shared: nothing to open, so no arrow.
            playing(active, opens: false)
        } else if suggestionsActive {
            NavigationLink(value: SuggestionsRoute()) {
                NowPlayingCard(title: "Propozycje dnia", subtitle: "z „Dziś dla Ciebie”") {
                    CoverSlideshow(slides: model.suggestionCover.prefix(4).map(CoverSlideshow.Slide.init))
                }
            }
            .buttonStyle(.plain)
        }
    }

    /// The same as the grid's first card on its side: the grid opens it and
    /// holds its menu, and its cover is the works two by two, as the card it
    /// stands for had them (the sketch "A bez podpisu").
    @ViewBuilder
    private var playingCell: some View {
        if let active {
            playing(active, opens: playingCard != nil, inGrid: true)
        } else if suggestionsActive {
            NowPlayingCard(title: "Propozycje dnia", subtitle: "z „Dziś dla Ciebie”", inGrid: true) {
                SuggestionsCover(works: Array(model.suggestionCover.prefix(4)))
            }
        }
    }

    private func playing(_ playlist: PlaylistSummary, opens: Bool = true, inGrid: Bool = false) -> some View {
        NowPlayingCard(title: playlist.name, subtitle: playlist.countText, opens: opens, inGrid: inGrid) {
            if inGrid {
                Collage(itemIDs: playlist.coverItemIds, title: playlist.name)
            } else {
                CoverSlideshow(slides: playlist.coverItemIds.map(CoverSlideshow.Slide.init), title: playlist.name)
            }
        }
    }

    /// On its side "Teraz prezentowane" is in the grid, in the place of the
    /// first two cards (Mateusz 2026-12-04 18:03 and 18:04).
    private var nowInGrid: Bool { onSide && (active != nil || suggestionsActive) }

    /// The grid's card that "Teraz prezentowane" stands for: on its side it
    /// is not shown again among the others; `.playing` has its menu.
    private var playingCard: GridCard? {
        if suggestionsActive { return .suggestions }
        guard let active else { return nil }
        if model.playlists.contains(where: { $0.id == active.id }) { return .card(active.id) }
        return active.ownWorks == true ? .card(AppModel.ownWorksCard) : nil
    }

    /// The cards as moved in the grid, with the one on the frame (not in it
    /// on its side) back after the card it followed.
    private func withPlaying(_ cards: [Int]) -> [Int] {
        guard let id = playingCard?.movable, !cards.contains(id) else { return cards }
        let before = model.cards
        var all = cards
        if let at = before.firstIndex(of: id), let previous = before[..<at].last(where: { all.contains($0) }),
           let place = all.firstIndex(of: previous) {
            all.insert(id, at: place + 1)
        } else {
            all.insert(id, at: 0)
        }
        return all
    }

    /// Propozycje first, then the playlists and "Kolekcja prywatna" in the
    /// order I put them (Mateusz 2026-11-22: his own works' card could not
    /// be moved), "Ukryte" last (each person's own, Mateusz 2026-11-20).
    /// New playlists come from the "+" at the top only (Mateusz 2026-11-09:
    /// no "Nowa playlista" tile).
    private var gridItems: [GridCard] {
        let all: [GridCard] = [.suggestions] + model.cards.map(GridCard.card) + [.hidden]
        guard nowInGrid else { return all }
        return [.playing] + all.filter { $0 != playingCard }
    }

    private var gridCells: [GridCard: AnyView] {
        var cells: [GridCard: AnyView] = [:]
        for card in gridItems {
            let view: AnyView
            switch card {
            case .playing:
                view = AnyView(playingCell)
            case .suggestions:
                view = AnyView(SuggestionsCard(works: model.suggestionCover, subtitle: suggestionsLine, isActive: suggestionsActive))
            case .hidden:
                view = AnyView(HiddenCard(items: model.hidden))
            case let .card(id) where id == AppModel.ownWorksCard:
                view = AnyView(OwnWorksCard(items: model.ownWorks, isActive: ownWorksActive))
            case let .card(id):
                guard let playlist = ordered.first(where: { $0.id == id }) else { continue }
                view = AnyView(PlaylistCard(playlist: playlist, isActive: playlist.id == active?.id))
            }
            cells[card] = AnyView(CardCellLift(lift: lift, content: view.environment(model)))
        }
        return cells
    }

    /// What the cards show: they are drawn anew only when it changes.
    private var gridRevision: Int {
        var hasher = Hasher()
        hasher.combine(model.playlists)
        hasher.combine(model.ownWorks.map(\.id))
        hasher.combine(model.hidden.map(\.id))
        hasher.combine(model.suggestionCover.map(\.item.id))
        hasher.combine(suggestionsLine)
        hasher.combine(suggestionsActive)
        hasher.combine(active)
        return hasher.finalize()
    }

    /// A card held: a card of its own, cover left and name right, so the
    /// options sit right under it, not under the caption of the tall grid
    /// card. "Ukryte" has no menu.
    private var gridPreviews: [GridCard: AnyView] {
        var previews: [GridCard: AnyView] = [:]
        for card in gridItems {
            previews[card] = preview(standing(for: card))
        }
        return previews
    }

    private func preview(_ card: GridCard?) -> AnyView? {
        guard let card else { return nil }
        switch card {
        case .playing, .hidden:
            return nil
        case .suggestions:
            return AnyView(CardMenuPreview(title: "Propozycje dnia", subtitle: suggestionsLine) {
                SuggestionsCover(works: model.suggestionCover)
            }.environment(model))
        case let .card(id) where id == AppModel.ownWorksCard:
            return AnyView(OwnWorksMenuPreview(items: model.ownWorks).environment(model))
        case let .card(id):
            return ordered.first(where: { $0.id == id }).map { AnyView(PlaylistMenuPreview(playlist: $0).environment(model)) }
        }
    }

    private var gridMenus: [GridCard: UIMenu] {
        var menus: [GridCard: UIMenu] = [:]
        for card in gridItems {
            menus[card] = cardMenu(standing(for: card))
        }
        return menus
    }

    private func cardMenu(_ card: GridCard?) -> UIMenu? {
        guard let card else { return nil }
        switch card {
        case .playing, .hidden:
            return nil
        case .suggestions:
            return suggestionsMenu
        case let .card(id) where id == AppModel.ownWorksCard:
            return ownWorksMenu
        case let .card(id):
            return ordered.first(where: { $0.id == id }).map(menu)
        }
    }

    /// The card itself, or for "Teraz prezentowane" the one it stands for.
    private func standing(for card: GridCard) -> GridCard? {
        card == .playing ? playingCard : card
    }

    private func openCard(_ card: GridCard) {
        switch card {
        case .playing: if let playing = playingCard { openCard(playing) }
        case .suggestions: path.append(SuggestionsRoute())
        case .hidden: path.append(HiddenRoute())
        case let .card(id) where id == AppModel.ownWorksCard: path.append(OwnWorksRoute())
        case let .card(id): path.append(id)
        }
    }

    /// The frame plays "Kolekcja prywatna".
    private var ownWorksActive: Bool { active?.ownWorks == true }

    /// The phone on its side (`Turning.everywhere`).
    private var onSide: Bool { vertical == .compact }

    /// On its side, with the server's link (its badge would be in the
    /// bar): no bar, the "+" over the page's corner (`addMenu`).
    private var barless: Bool { onSide && model.serverLink == .online }

    /// From the screen's top on its side, as Odkrywaj.
    private static let sideTop: CGFloat = 20
    /// The "+" with no bar: where the bar had it (run 41, 18 Pro Max),
    /// a little further into the corner: at 38 it touched "Teraz
    /// prezentowane"'s corner, the card running to the page's edge 82
    /// points in (the reviewer's note on run 50). At 26 a 13 point gap,
    /// the button well inside the screen's rounded corner.
    private static let sidePlusTop: CGFloat = 24
    private static let sidePlusTrailing: CGFloat = 26

    /// New playlists come from the "+" at the top only (Mateusz
    /// 2026-11-09: no "Nowa playlista" tile).
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if !barless {
            ToolbarItem(placement: .topBarTrailing) { addMenu }
        }
    }

    /// A playlist, or a work of his own into the catalogue (Mateusz
    /// 2026-11-15, variant A).
    private var addMenu: some View {
        Menu {
            Button {
                editing = Playlist(name: "")
            } label: {
                Label {
                    Text(bound: "Nowa playlista")
                    Text(bound: "Inteligentna, ręczna albo z albumu")
                } icon: {
                    Image(systemName: "rectangle.stack.badge.plus")
                }
            }
            Button {
                addingOwn = true
            } label: {
                Label {
                    Text(bound: "Dodaj własne dzieło")
                    Text(bound: "Zdjęcie obrazu, który masz w domu")
                } icon: {
                    Image(systemName: "camera")
                }
            }
        } label: {
            Image(systemName: "plus")
                // With no bar, as big as the bar's round button.
                .frame(width: barless ? 44 : nil, height: barless ? 44 : nil)
                .contentShape(Circle())
        }
        .accessibilityLabel("Dodaj")
    }

    private func launchRoute(_ first: Int?) {
        if ["playlist", "playlist-search"].contains(LaunchRoute.screen), path.isEmpty, let first {
            path.append(LaunchRoute.playlist ?? first)
        }
        if LaunchRoute.screen == "suggestions", path.isEmpty { path.append(SuggestionsRoute()) }
        if LaunchRoute.screen == "own-works", path.isEmpty { path.append(OwnWorksRoute()) }
        if LaunchRoute.screen == "editor", editing == nil {
            editing = Playlist(name: "Błękitne krajobrazy", rules: PlaylistRules(colors: ["blue"]))
        }
        if LaunchRoute.screen == "editor-new", editing == nil {
            editing = Playlist(name: "", rules: PlaylistRules())
        }
        if LaunchRoute.screen == "editor-manual", editing == nil {
            editing = Playlist(name: "Na ścianę", kind: .manual)
        }
        if LaunchRoute.confirm == "delete-playlist", deleting == nil {
            Task {
                try? await Task.sleep(for: .seconds(3))
                deleting = ordered.first { !$0.isFavorites && !$0.isRestorer && $0.isMine }
            }
        }
    }
}

extension PlaylistsView {
    /// Held on a cover: present it on the frame, or delete it ("Ulubione"
    /// and "Restaurator" stay).
    private func menu(_ playlist: PlaylistSummary) -> UIMenu {
        var items = presentItems(active: playlist.id == active?.id, enabled: playlist.itemCount > 0) {
            Task { await model.play(playlist) }
        }
        items += moveItems(playlist.id)
        if !playlist.isFavorites, !playlist.isRestorer, playlist.isMine {
            items.append(UIAction(title: "Usuń playlistę", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                deleting = playlist
            })
        }
        return UIMenu(children: items)
    }

    /// Held on "Kolekcja prywatna": as a playlist's menu, without deleting
    /// (Mateusz 2026-11-23).
    private var ownWorksMenu: UIMenu {
        let items = presentItems(active: ownWorksActive, enabled: !model.ownWorks.isEmpty && model.isOwner) {
            Task { await model.playOwnWorks() }
        }
        return UIMenu(children: items + moveItems(AppModel.ownWorksCard))
    }

    /// "Prezentuj na ramce", or, said and not left out, "Teraz
    /// prezentowane" ("Ulubione" on the frame and first had no option at
    /// all, so holding it showed no menu, Mateusz 2026-11-09 14:07). A
    /// guest sends nothing to the frame.
    private func presentItems(active: Bool, enabled: Bool, play: @escaping () -> Void) -> [UIMenuElement] {
        if model.isGuest { return [] }
        if active {
            return [UIAction(title: "Teraz prezentowane", image: UIImage(systemName: "checkmark"), attributes: .disabled) { _ in }]
        }
        return [UIAction(
            title: "Prezentuj na ramce", image: UIImage(systemName: "photo.fill"), attributes: enabled ? [] : .disabled
        ) { _ in play() }]
    }

    /// "Przesuń na początek" and "na koniec" of a card held (a playlist's
    /// or "Kolekcja prywatna"): the others make room as when it is moved
    /// with a finger.
    private func moveItems(_ card: Int) -> [UIMenuElement] {
        let cards = model.cards
        guard let index = cards.firstIndex(of: card) else { return [] }
        var items: [UIMenuElement] = []
        if index > 0 {
            items.append(UIAction(title: "Przesuń na początek", image: UIImage(systemName: "arrow.up.to.line")) { _ in
                var list = cards
                list.insert(list.remove(at: index), at: 0)
                Task { await model.arrangeCards(list) }
            })
        }
        if index < cards.count - 1 {
            items.append(UIAction(title: "Przesuń na koniec", image: UIImage(systemName: "arrow.down.to.line")) { _ in
                var list = cards
                list.append(list.remove(at: index))
                Task { await model.arrangeCards(list) }
            })
        }
        return items
    }

    /// Held on "Propozycje": present them, or open them in Discover.
    private var suggestionsMenu: UIMenu {
        var items: [UIMenuElement] = []
        if !suggestionsActive, !model.isGuest {
            items.append(UIAction(title: "Prezentuj na ramce", image: UIImage(systemName: "photo.fill")) { _ in
                Task { await model.playSuggestions() }
            })
        }
        items.append(UIAction(title: "Otwórz w Odkrywaj", image: UIImage(systemName: "square.grid.2x2")) { _ in
            model.suggestionsOpened += 1
        })
        return UIMenu(children: items)
    }

    private func delete(_ playlist: PlaylistSummary) async {
        do {
            try await model.backend.deletePlaylist(id: playlist.id)
            model.notices.done("Usunięto „\(playlist.name)”")
        } catch {
            model.show(error)
        }
        await model.refreshPlaylists()
    }
}

extension Playlist: Identifiable {}

/// Opens Propozycje within Playlisty, pushed like a playlist.
struct SuggestionsRoute: Hashable {}

/// Opens "Ukryte" within Playlisty.
struct HiddenRoute: Hashable {}

/// Propozycje dnia opened from their tile (Mateusz 2026-11-09): a header
/// like a playlist's naming the cards of "Dziś dla Ciebie" they come from,
/// with "Prezentuj na ramce", over the works four by four, in the order the
/// frame shows them, each whole in its own proportions.
struct SuggestionsPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var vertical
    @Binding var path: NavigationPath
    @State private var starting = false

    /// On its side: no cover of four works at the top, as in a playlist's
    /// inside (Mateusz 2026-12-03 19:27: "na playliście „propozycje dnia”
    /// został kafelek/kolaż u góry w trybie poziomym"), and each four in
    /// one row.
    private var onSide: Bool { vertical == .compact }

    private var isActive: Bool { model.settings != nil && model.settings?.playlistId == nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if let picks = model.dayPicks, !picks.items.isEmpty {
                    fours(picks)
                } else if model.dayPicks == nil {
                    GridSkeleton(count: 6)
                } else {
                    EmptyStateView(
                        title: "Propozycje dnia są w drodze",
                        message: "Składają się z kart „Dziś dla Ciebie”, gdy tylko w katalogu są ich dzieła."
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .pageWidth()
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .paperPage()
        .navigationBarTitleDisplayMode(.inline)
        .steadyUnderTheBar()
        .refreshable { await model.refreshDayPicks() }
        .task { await model.refreshDayPicks() }
    }

    /// The cards' names, in the order of "Dziś dla Ciebie".
    private var cardNames: String {
        (model.dayPicks?.cards ?? []).map { Names.theme($0) }.joined(separator: " · ")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !onSide {
                SuggestionsCover(works: model.suggestionCover)
                    .aspectRatio(1.6, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: .black.opacity(0.15), radius: 18, y: 10)
            }
            // On its side "Prezentuj na ramce" beside the name, as on a
            // playlist's page (Mateusz 2026-12-03 19:35).
            if onSide {
                HStack(alignment: .center, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        Eyebrow("Dziś dla Ciebie", color: Theme.vermilion)
                        Text("Propozycje dnia")
                            .font(.serif(32, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                        if !cardNames.isEmpty {
                            Text(bound: cardNames)
                                .font(.serif(17))
                                .foregroundStyle(Theme.inkSoft)
                        }
                    }
                    Spacer(minLength: 0)
                    presents
                        .frame(width: PlaylistDetailView.sideColumn)
                }
            } else {
                Eyebrow("Dziś dla Ciebie", color: Theme.vermilion)
                Text("Propozycje dnia")
                    .font(.serif(32, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                if !cardNames.isEmpty {
                    Text(bound: cardNames)
                        .font(.serif(17))
                        .foregroundStyle(Theme.inkSoft)
                }
                presents
            }
        }
    }

    /// "Prezentuj na ramce", or the state when the picks are on the frame.
    @ViewBuilder
    private var presents: some View {
        if model.isGuest {
            // A guest sends nothing to the frame.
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
                    await model.playSuggestions()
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
            .disabled(starting)
            .sensoryFeedback(.impact(weight: .medium), trigger: starting) { _, now in now }
        }
    }

    /// Each four a little apart from the next: four of one card, then four
    /// of the next, as the frame shows them. Within a four the works stand
    /// whole, in their own proportions, two columns like a playlist's
    /// (Mateusz 2026-11-13: squares cut every picture).
    private func fours(_ picks: DayPicks) -> some View {
        LazyVStack(spacing: 34) {
            ForEach(Array(picks.fours.enumerated()), id: \.offset) { _, four in
                MasonryGrid(items: four.map(\.summary), columns: onSide ? 4 : 2) { summary in
                    NavigationLink(value: summary.id) { ArtCard(item: summary, showsFavorite: false) }
                        .buttonStyle(.plain)
                        .contextMenu { WorkMenu(item: summary) }
                        .overlay(alignment: .topTrailing) { LikeHeart(item: summary) }
                }
            }
        }
    }
}

extension PlaylistSummary {
    /// "12 dzieł", or "12 zdjęć" for an album.
    var countText: String { kind == .album ? Names.photos(itemCount) : Names.works(itemCount) }
}

extension PlaylistKind {
    /// Small symbol next to a playlist's name; none for manual ones.
    var icon: String? {
        switch self {
        case .smart: "sparkles"
        case .album: "icloud"
        case .manual: nil
        }
    }
}

/// Card for the playlist the frame presents (or Propozycje), J1 from the
/// sketches (Mateusz 2026-11-05, `teraz-prezentowane-kafelek/szkic-7.png`):
/// the cover's works one at a time (`CoverSlideshow`, 2026-11-07; a 2×2
/// collage before) in a square flush with the card's left edge,
/// a third of the card wide and as tall as the card; beside it on white
/// "Teraz prezentowane", the name and, at the bottom, the count next to the
/// arrow. The card is always a third as tall as it is wide, so a long name
/// shrinks a little and then ends in an ellipsis instead of growing it.
/// On its side it is in the grid (`inGrid`; before 1.145.531 a lower card
/// above it, its cover two thirds of it wide).
struct NowPlayingCard<Cover: View>: View {
    let title: String
    let subtitle: String
    /// Whether the card opens a page; only then it carries the arrow.
    var opens = true
    /// In the grid on its side, in the place of its first two cards
    /// (Mateusz 2026-12-04 18:03, "A bez podpisu"): as big as the page makes
    /// it, as tall as a card's picture; the cover square as a card's is, and
    /// the corners theirs.
    var inGrid = false
    @ViewBuilder let cover: Cover

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: inGrid ? CardsGrid.radius : 14, style: .continuous)
    }

    var body: some View {
        area
            .overlay {
                GeometryReader { geo in
                    let height = geo.size.height
                    HStack(spacing: 0) {
                        cover
                            .frame(width: height, height: height)
                            .clipped()
                        text
                            .padding(.leading, 16)
                            .padding(.trailing, inGrid ? 14 : 12)
                            .padding(.vertical, inGrid ? 15 : 11)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
            .background(Theme.card)
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.hairline))
            .shadow(color: .black.opacity(0.06), radius: 16, y: 8)
            .padding(.top, inGrid ? 0 : 6)
            .accessibilityElement(children: .combine)
    }

    /// A third as tall as it is wide; in the grid as big as it is given.
    @ViewBuilder
    private var area: some View {
        if inGrid {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Color.clear.aspectRatio(3, contentMode: .fit)
        }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 4) {
            Eyebrow("Teraz prezentowane", color: Theme.vermilion)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(bound: title)
                .font(.serif(21, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack(alignment: .center, spacing: 8) {
                Text(bound: subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSoft)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                if opens {
                    CardArrow()
                }
            }
        }
    }
}

/// The square of "Teraz prezentowane": the cover's works one at a time,
/// each for a few seconds, the next slowly coming through the one before
/// (variant A, "Ciche przenikanie", of
/// `teraz-prezentowane-animacja/szkic.png`, Mateusz 2026-11-07). The
/// pictures sit a little deeper than the card, with the study of the day's
/// parallax. All of them are laid out at once, so the next one is loaded
/// before its turn. Stands still off screen and with the app away.
struct CoverSlideshow: View {
    struct Slide: Identifiable, Equatable {
        let id: String
        var ref: ImageRef
        var fallback: ImageRef?
        var placeholder: Color = Theme.mat

        init(_ id: String) {
            self.id = id
            ref = .tile(id)  // the work without its paper or mount
            fallback = .thumb(id)
        }

        init(_ work: RemoteItem) {
            id = work.id
            ref = work.tile
            fallback = work.thumb
            placeholder = work.item.summary.placeholderColor
        }
    }

    let slides: [Slide]
    var title = ""

    /// How long each work stands, and how long the next takes to come.
    static let hold: Duration = .seconds(6)
    static let fade: Double = 2

    @Environment(\.scenePhase) private var phase
    /// The work on top, and the one it is coming over while it does.
    @State private var shown = 0
    @State private var under: Int?
    @State private var onScreen = false

    private var running: Bool { onScreen && phase == .active && slides.count > 1 }

    var body: some View {
        ZStack {
            Theme.mat
            if slides.isEmpty {
                Collage(itemIDs: [], title: title)
            } else {
                GeometryReader { geo in
                    ZStack {
                        ForEach(Array(slides.enumerated()), id: \.element.id) { index, slide in
                            ArtImage(
                                ref: slide.ref,
                                fallback: slide.fallback,
                                placeholder: slide.placeholder,
                                maxPixel: 600,
                                subjectFocus: true
                            )
                            .frame(width: geo.size.width, height: geo.size.height)
                            .scaleEffect(CoverZoom.scale)
                            .clipped()
                            .opacity(index == shown || index == under ? 1 : 0)
                            .zIndex(index == shown ? 2 : index == under ? 1 : 0)
                        }
                    }
                }
                // A touch bigger than the square, so it can drift in it.
                .padding(.horizontal, -Parallax.side)
                .padding(.vertical, -Parallax.top)
                .parallax()
            }
        }
        .clipped()
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .onScrollVisibilityChange(threshold: 0.05) { onScreen = $0 }
        .onChange(of: slides.map(\.id)) {
            shown = 0
            under = nil
        }
        .task(id: running) {
            guard running else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.hold)
                guard !Task.isCancelled, slides.count > 1 else { return }
                under = shown
                withAnimation(.easeInOut(duration: Self.fade)) {
                    shown = (shown + 1) % slides.count
                }
                try? await Task.sleep(for: .seconds(Self.fade))
                under = nil
            }
        }
        .accessibilityHidden(true)
    }
}

struct PlaylistCard: View {
    let playlist: PlaylistSummary
    var isActive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Collage(itemIDs: playlist.coverItemIds, title: playlist.name)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    // "Historia przesłanych": a clock turning back in the
                    // same glass as the eye on "Ukryte" (Mateusz 2026-11-25).
                    if playlist.isSentHistory {
                        GlassBadge(systemImage: Self.sentHistoryIcon)
                            .padding(9)
                    } else if playlist.isRestorer {
                        // "Restaurator": the restorer's sparkles in the same
                        // glass (Mateusz 2026-11-26), in gold with a glint
                        // passing over them (2026-11-29: „złote, mieniące”).
                        GlassBadge(systemImage: LowRes.restoredSymbol, gold: true)
                            .padding(9)
                    }
                }
                .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
            CardCaption {
                Text(bound: playlist.name)
                    .font(.serif(16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                HStack(spacing: 4) {
                    // Playing now: said in the caption, not on the picture.
                    if isActive {
                        OnFrameCount(count: playlist.countText)
                    } else {
                        if let icon = playlist.kind.icon {
                            Image(systemName: icon).font(.caption2)
                        }
                        Text(bound: playlist.countText).layoutPriority(1)
                    }
                    Spacer(minLength: 6)
                    if let owner = sharedBy {
                        Label(owner, systemImage: "person.2")
                            .font(.caption2)
                            .lineLimit(1)
                    } else if playlist.isMine, playlist.shared == true {
                        Image(systemName: "person.2")
                            .font(.caption2)
                            .accessibilityLabel("Wspólna")
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
            }
        }
    }

    /// The badge of "Historia przesłanych", Time Machine's clock.
    static let sentHistoryIcon = "clock.arrow.trianglehead.counterclockwise.rotate.90"

    /// Right of the count: whose it is when someone else shares it with the
    /// household; my own shared ones get the two-people icon alone (no
    /// "Wspólna" text), my private ones nothing.
    private var sharedBy: String? {
        if !playlist.isMine, let owner = playlist.ownerName, !owner.isEmpty { return owner }
        return nil
    }
}

/// The count under the card of the collection on the frame: "Na ramce"
/// before it, in vermilion, with a play mark (Mateusz 2026-11-10: no mark on
/// the cover).
struct OnFrameCount: View {
    let count: String

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "play.fill").font(.caption2)
            Text("Na ramce · \(count)").layoutPriority(1)
        }
        .foregroundStyle(Theme.vermilion)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Na ramce, \(count)")
    }
}

/// The name and count under a card in the playlists grid, always as tall as
/// a two-line name plus the count: every card in the grid has one height, so
/// the lazy grid does not jump when rows load while scrolling.
struct CardCaption<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 3) {
                Text("A\nA").font(.serif(16, weight: .semibold))
                Text("A").font(.caption)
            }
            .hidden()
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// "Propozycje" first among the collections: the rotation the server picks
/// in Discover, marked with sparkles; it can't be edited or deleted.
struct SuggestionsCard: View {
    let works: [RemoteItem]
    var subtitle = "z „Dziś dla Ciebie”"
    var isActive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SuggestionsCover(works: works)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
            CardCaption {
                Text("Propozycje dnia")
                    .font(.serif(16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                // The sparkles before the count, as a smart playlist's icon.
                HStack(spacing: 4) {
                    if isActive {
                        OnFrameCount(count: subtitle)
                    } else {
                        Image(systemName: "sparkles").font(.caption2)
                        Text(bound: subtitle)
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Otwiera Propozycje dnia; przytrzymaj, by pokazać je na ramce")
    }
}

/// Four of the works next in Propozycje, two by two; plain paper where
/// there are fewer. Other works (today's come after the last launch's, or
/// a new day) fade in over the ones shown once their pictures are here,
/// instead of taking their place at once (Mateusz 2026-11-10).
struct SuggestionsCover: View {
    let works: [RemoteItem]

    @Environment(AppModel.self) private var model
    /// The works drawn, and those they are coming over while they do.
    @State private var shown: [RemoteItem]?
    @State private var under: [RemoteItem]?
    @State private var reveal = 1.0

    static let fade = 0.9
    /// How long the new pictures may take before they come anyway.
    static let wait: Duration = .seconds(4)
    static let maxPixel: CGFloat = 400

    var body: some View {
        ZStack {
            if let under { grid(under) }
            grid(shown ?? works).opacity(reveal)
        }
        .task(id: works.map(\.id)) { await follow() }
    }

    private func grid(_ works: [RemoteItem]) -> some View {
        GeometryReader { geo in
            let side = (geo.size.width - 2) / 2
            let height = (geo.size.height - 2) / 2
            VStack(spacing: 2) {
                ForEach(0 ..< 2, id: \.self) { row in
                    HStack(spacing: 2) {
                        ForEach(0 ..< 2, id: \.self) { column in
                            tile(works, row * 2 + column)
                                .frame(width: side, height: height)
                                .scaleEffect(CoverZoom.scale)
                                .clipped()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func tile(_ works: [RemoteItem], _ index: Int) -> some View {
        if index < works.count {
            ArtImage(
                ref: works[index].tile,
                fallback: works[index].thumb,
                placeholder: works[index].item.summary.placeholderColor,
                maxPixel: Self.maxPixel
            )
            // A view of its own for each work: the picture of the work
            // before is not kept until the new one loads.
            .id(works[index].id)
        } else {
            Theme.mat
        }
    }

    /// The works given now: at once the first time (and for the same works
    /// again), else faded in over the ones shown.
    private func follow() async {
        let next = works
        guard let before = shown, before.map(\.id) != next.map(\.id) else {
            shown = next
            return
        }
        await warm(next)
        // Other works asked for meanwhile: their own turn shows them.
        guard !Task.isCancelled else { return }
        under = before
        shown = next
        reveal = 0
        // One frame with the new works hidden, then they come.
        try? await Task.sleep(for: .milliseconds(30))
        withAnimation(.easeInOut(duration: Self.fade)) {
            reveal = 1
        } completion: {
            if shown?.map(\.id) == next.map(\.id) { under = nil }
        }
    }

    /// The new works' thumbnails in memory, so they fade in as pictures,
    /// not as their placeholder colours; not waited for past `wait`.
    private func warm(_ works: [RemoteItem]) async {
        let requests = works.prefix(4).map { work in
            [work.tile, work.thumb].compactMap { model.backend.request(for: $0) }
        }
        let maxPixel = Self.maxPixel
        let wait = Self.wait
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                await withTaskGroup(of: Void.self) { loads in
                    for candidates in requests {
                        loads.addTask {
                            for request in candidates {
                                if (try? await ImageLoader.shared.image(for: request, maxPixel: maxPixel)) != nil {
                                    return
                                }
                            }
                        }
                    }
                }
            }
            group.addTask { try? await Task.sleep(for: wait) }
            await group.next()
            group.cancelAll()
        }
    }
}

/// "Ukryte", the last card in Playlisty: the works hidden with "Ukryj
/// dzieło" behind frosted glass: their colours show through, the details
/// don't. A sticker with a crossed-out eye in the corner.
struct HiddenCard: View {
    let items: [ItemSummary]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            FrostedCover(itemIDs: items.prefix(4).map(\.id))
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    // A drop of the same glass, not a paper sticker: the
                    // badge every thumbnail's mark now wears.
                    GlassBadge(systemImage: "eye.slash")
                        .padding(9)
                }
                .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
            CardCaption {
                Text("Ukryte")
                    .font(.serif(16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(bound: items.isEmpty ? "brak" : Names.works(items.count))
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Otwiera ukryte dzieła, które można przywrócić")
    }
}

/// A collage behind misted glass that breathes: blurred as one picture,
/// it drifts gently behind the pane (aside, nearer, a little turned) while a
/// soft patch of light wanders over it, under the system's own haze
/// (`ultraThinMaterial`, as iOS mists what lies behind it); no cream sheet
/// or grain any more (Mateusz 2026-11-07: "bez tego mrożenia"). Turned in the hand, the collage also slides under the pane, as the
/// study of the day's picture does (`parallax()`), and a streak of gloss
/// crosses the glass. No glass layer over the whole card: its rim lit the
/// top and bottom edges as white bands (Mateusz 2026-11-07). Off screen or
/// with Reduce Motion it stands still. With no works, the bare haze on the mat.
struct FrostedCover: View {
    let itemIDs: [String]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var onScreen = false

    var body: some View {
        // Flattened first: a blur on the collage itself falls on each
        // picture alone and leaves the seams sharp. Built once, outside the
        // timeline, so only its place changes frame by frame.
        let collage = Collage(itemIDs: itemIDs)
            .drawingGroup()
            .blur(radius: 6, opaque: true)
        let still = itemIDs.isEmpty || reduceMotion || !onScreen
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { context in
            let drift = CoverDrift(at: still ? 0 : context.date.timeIntervalSinceReferenceDate)
            ZStack {
                Theme.mat
                if !itemIDs.isEmpty {
                    GeometryReader { geo in
                        collage
                            // Big enough that, moved and turned, it still
                            // covers the pane to its corners.
                            .scaleEffect(1.3 * drift.scale)
                            .rotationEffect(.degrees(drift.turn))
                            .offset(x: geo.size.width * drift.x, y: geo.size.height * drift.y)
                            .parallax()
                    }
                    RadialGradient(
                        colors: [.white.opacity(0.3), .white.opacity(0)],
                        center: drift.light,
                        startRadius: 0,
                        endRadius: 90
                    )
                    .blendMode(.softLight)
                }
                // The collage is only pre-softened; the haze blurs it the
                // rest of the way, and lightens or darkens with the scheme.
                Rectangle().fill(.ultraThinMaterial)
                if !itemIDs.isEmpty { GlassSheen() }
            }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .accessibilityHidden(true)
    }
}

/// Where the collage behind the glass is at a moment: a few slow, small sines
/// with periods that never line up, so the drift does not visibly repeat;
/// one sweep takes half a minute (Mateusz 2026-11-07: gentler than the sketch).
struct CoverDrift {
    var x: CGFloat
    var y: CGFloat
    var scale: CGFloat
    var turn: Double
    var light: UnitPoint

    init(at time: TimeInterval) {
        func wave(_ period: Double, _ shift: Double = 0) -> CGFloat {
            CGFloat(sin(2 * .pi * time / period + shift))
        }
        x = 0.022 * wave(35)
        y = 0.02 * wave(43, 1)
        scale = 1 + 0.018 * (1 + wave(29, 2))
        turn = 0.8 * Double(wave(47, 0.5))
        light = UnitPoint(x: 0.45 + 0.2 * wave(26), y: 0.4 + 0.2 * wave(32, 1.3))
    }
}

/// A streak of gloss across the glass that runs with the phone's turn
/// (`Tilt`, started by the collage's `parallax()`) and fades out once the
/// phone is held still, so a card at rest has none.
struct GlassSheen: View {
    /// How strong the streak is at a full turn ("Pod lupą" cards: more,
    /// Mateusz 2026-11-11).
    var peak = 0.4

    var body: some View {
        let tilt = Tilt.shared
        let middle = 0.5 + 0.3 * tilt.x - 0.1 * tilt.y
        let strength = peak * min(1, 1.4 * max(abs(tilt.x), abs(tilt.y)))
        LinearGradient(
            stops: [
                .init(color: .white.opacity(0), location: middle - 0.16),
                .init(color: .white.opacity(0.4), location: middle - 0.02),
                .init(color: .white.opacity(0.12), location: middle + 0.04),
                .init(color: .white.opacity(0), location: middle + 0.15),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .blendMode(.softLight)
        .opacity(strength)
        .allowsHitTesting(false)
    }
}

/// A held card, laid on its side: the cover on the left, the name and count
/// on the right, so the menu comes straight under it (Mateusz 2026-11-09:
/// the grid card's menu hung under its caption, far from the cover).
struct CardMenuPreview<Cover: View, Details: View>: View {
    let title: String
    @ViewBuilder let cover: Cover
    @ViewBuilder let details: Details

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            cover
                .frame(width: 112, height: 112)
                .clipShape(RoundedRectangle(cornerRadius: Self.coverRadius, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(bound: title)
                    .font(.serif(19, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                details
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(Self.inset)
        .frame(width: 320)
        .background(Theme.paper, in: .rect)  // a card, not a page
    }

    /// The cover's corners as on the grid card, and the card around it
    /// as far from them as the system's rounded preview (about 28 pt on
    /// iOS 26) is from its edge, so the two curves run side by side
    /// (Mateusz 2026-11-09: they did not, cover 10 pt inside 12 pt).
    static var coverRadius: CGFloat { 12 }
    static var inset: CGFloat { 16 }
}

extension CardMenuPreview where Details == Text {
    init(title: String, subtitle: String, @ViewBuilder cover: () -> Cover) {
        self.title = title
        self.cover = cover()
        details = Text(bound: subtitle)
    }
}

/// A playlist's card while held: `CardMenuPreview` with its collage, count
/// and whose it is.
struct PlaylistMenuPreview: View {
    let playlist: PlaylistSummary

    var body: some View {
        CardMenuPreview(title: playlist.name) {
            Collage(itemIDs: playlist.coverItemIds, title: playlist.name)
        } details: {
            HStack(spacing: 4) {
                if let icon = playlist.kind.icon {
                    Image(systemName: icon).font(.caption2)
                }
                Text(bound: playlist.countText)
                if playlist.isMine, playlist.shared == true {
                    // As on the card: my shared ones get the icon alone.
                    Image(systemName: "person.2")
                        .font(.caption2)
                        .padding(.leading, 4)
                        .accessibilityLabel("Wspólna")
                }
            }
            if !playlist.isMine, let owner = playlist.ownerName, !owner.isEmpty {
                Label(owner, systemImage: "person.2").font(.caption2)
            }
        }
    }
}

/// "Kolekcja prywatna" held: its card like a playlist's.
struct OwnWorksMenuPreview: View {
    let items: [ItemSummary]

    var body: some View {
        CardMenuPreview(title: OwnWorksCard.title, subtitle: Names.works(items.count)) {
            Collage(itemIDs: items.prefix(4).map(\.id), title: OwnWorksCard.title)
        }
    }
}

/// Human description of smart rules as chips: every rule the playlist
/// has (Mateusz 2026-11-14: "komplet parametrów listy inteligentnej").
struct RulesSummary: View {
    @Environment(AppModel.self) private var model
    let rules: PlaylistRules
    /// The playlist's name: a chip saying only that ("Giorgio de Chirico"
    /// under "Giorgio de Chirico") is left out.
    var name: String?

    /// One rule as a chip.
    struct Chip: Hashable {
        let text: String
        /// What it says without its marks ("#morze" is "morze"), to compare
        /// with the name.
        var plain: String? = nil
        var icon: String? = nil
        var colorTag: String? = nil
    }

    var body: some View {
        FlowLayout(spacing: 6) {
            let chips = Self.chips(rules, name: name, names: model.termNames, place: model.placeName)
            ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                TagLabel(text: chip.text, colorTag: chip.colorTag, systemImage: chip.icon)
            }
        }
        .task {
            if !rules.terms.isEmpty { await model.loadVocabulary() }
            if !rules.places.isEmpty || !rules.excludePlaces.isEmpty { await model.loadPlaceNames() }
        }
    }

    /// Every rule as a chip, those only repeating the name left out.
    /// `names` gives the Polish names of terms (and look-alikes' titles),
    /// `place` a museum's name.
    static func chips(
        _ rules: PlaylistRules, name: String?, names: [String: String] = [:],
        place: (String) -> String = { Names.source($0) }
    ) -> [Chip] {
        var chips: [Chip] = rules.artists.map { Chip(text: Names.artist($0), plain: $0) }
        for key in rules.terms {
            if let mine = MineTerm.named(key) {
                chips.append(Chip(text: mine.name, icon: mine.icon))
            } else {
                chips.append(Chip(text: names[key] ?? PlaylistRules.yearsName(key) ?? Self.termFallback(key)))
            }
        }
        chips += rules.styles.map { Chip(text: $0) }
        chips += rules.subjects.map { Chip(text: "#\($0)", plain: $0) }
        if !rules.title.isEmpty {
            chips.append(Chip(text: rules.title, icon: SearchToken.title(rules.title).icon))
        }
        chips += SearchPhrases.tokens(rules.query).map { Chip(text: "„\($0)”", plain: $0) }
        if !rules.look.isEmpty {
            chips.append(Chip(text: rules.look, icon: SearchToken.look(rules.look).icon))
        }
        if !rules.like.isEmpty {
            let like = SearchToken.like(rules.like, title: names[SearchToken.likeName(rules.like)] ?? "")
            chips.append(Chip(text: like.name, icon: like.icon))
        }
        chips += rules.colors.map { Chip(text: ColorTag.name($0), colorTag: $0) }
        if let from = rules.yearFrom { chips.append(Chip(text: "od \(String(from))")) }
        if let to = rules.yearTo { chips.append(Chip(text: "do \(String(to))")) }
        if !rules.kinds.isEmpty, Set(rules.kinds) != Set(ItemKind.allCases) {
            chips += rules.kinds.map { Chip(text: Self.kindName($0)) }
        }
        if rules.favoritesOnly { chips.append(Chip(text: "♥ ulubione", plain: "ulubione")) }
        chips += rules.sources.map { Chip(text: Names.source($0)) }
        chips += rules.excludeSources.map { Chip(text: "bez \(Names.source($0))") }
        chips += rules.places.map { Chip(text: place($0)) }
        chips += rules.excludePlaces.map { Chip(text: "bez \(place($0))") }
        guard let name else { return chips }
        return chips.filter { chip in
            !same(chip.text, name) && !(chip.plain.map { same($0, name) } ?? false)
        }
    }

    /// A term the vocabulary has not named yet: "subject:sea" as "sea".
    static func termFallback(_ key: String) -> String {
        guard let colon = key.firstIndex(of: ":") else { return key }
        return String(key[key.index(after: colon)...]).replacingOccurrences(of: "-", with: " ")
    }

    /// The works of a kind, as a playlist asks for them.
    static func kindName(_ kind: ItemKind) -> String {
        switch kind {
        case .artwork: "dzieła sztuki"
        case .own: "własne prace"
        case .photo: "zdjęcia"
        }
    }

    static func same(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: .whitespaces)
            .compare(b.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive])
            == .orderedSame
    }

    /// Whether there is any chip left to show under that name.
    static func hasChips(_ rules: PlaylistRules, name: String?, names: [String: String] = [:]) -> Bool {
        !chips(rules, name: name, names: names).isEmpty
    }
}
