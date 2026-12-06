import SwiftUI
import UIKit

/// The Szukaj tab's search: words, artists, styles, subjects, periods,
/// techniques, colours and museums as chips, over the catalogue (at once)
/// and the museums (each as it answers), in one grid that doesn't say which
/// is which (the user knows no "katalog"). Artists and words are the system
/// field's tokens; museums, colours, styles, subjects, periods and techniques
/// come from the glass groups over the field, which hide as the results
/// scroll and come back when the field is tapped or the scrolling stops. With nothing asked yet
/// the icon's squares play. The museums are asked for more on their own as
/// the results scroll towards their end, the squares playing at the bottom,
/// over the groups, while they answer. Coming back from a work finds the results
/// as they were. The heart on a tile puts the work in Ulubione (a museum's
/// work joins the library with it).
struct MuseumSearchView: View {
    @Environment(AppModel.self) private var model
    /// On its side (the phone turned, `Turning.everywhere`): the results in
    /// four columns across the whole width (Mateusz 2026-12-03 17:39:
    /// "Grupy w 1 wierszu nad paskiem szukaj, wyniki w 4 kolumnach"), the
    /// field at the top, where the system puts it, and the six groups in
    /// one row right under it, staying there; an open group hangs down from
    /// the row, the whole row wide (19:12: "jeżeli pasek szukaj jest na
    /// górze, to grupy też tam musimy dać", "Karty pokazywane przez grupy
    /// … muszą być szersze"). Where the system puts the field down in the
    /// tab bar instead (his iPhone), the row at the very top of the screen
    /// (21:55, `SearchFieldPlace`).
    @Environment(\.verticalSizeClass) private var vertical
    /// The page's width: "Utwórz playlistę" is two of the four columns wide
    /// on its side.
    @State private var width: CGFloat = 400
    /// What is asked for, as playlist rules (a playlist can be made from it).
    /// Kept by `SearchView`, as the search and the words: its stack is
    /// built anew when the phone is turned upright.
    @Binding var rules: PlaylistRules
    /// Keys of the museums to ask; none means all of them.
    @Binding var sources: [String]
    /// The catalogue's and the museums' works for what is asked: the same
    /// search as the playlist editor's.
    let search: WorkSearch
    /// Works whose heart the server is still taking.
    @State private var liking: Set<String> = []
    @State private var editing: Playlist?
    /// Nothing found: each choice with how many works the library has
    /// without it (only those with some), to give one up with a tap.
    @State private var without: [(token: SearchToken, count: Int)] = []
    /// Nothing found has stayed so for a moment: only then is it said, not
    /// at the start of every search (Mateusz).
    @State private var emptyShown = false
    /// The last search's works falling while the changed one is asked.
    @State private var leaving: LeavingWorks?
    /// When the changed search's works came, to appear in their places.
    @State private var arriving: Date?
    let lookup: TermLookup
    @FocusState private var fieldFocused: Bool
    /// The groups over the field: hidden while scrolling the results (out
    /// of this page's sight, `GroupsShown`).
    @State private var groups = GroupsShown()
    /// The screen's height, for how tall an open group may be.
    @State private var height: CGFloat = 760
    /// On its side the system put the field in the tab bar, at the bottom
    /// (`SearchFieldPlace`; `-searchOnSide below` for the simulator).
    @State private var fieldBelow = LaunchRoute.searchOnSide == "below"
    /// A group open: on its side it hangs over the page, which steps back
    /// under it (`GroupPanelOpen`).
    @State private var groupOpen = false
    /// On its side, where the row of groups ends on the screen (`RowFade`).
    @State private var rowEnd: CGFloat = 0
    /// The closed groups' height over the field: the last searches stand
    /// over them while nothing is typed (the groups stay to be tapped).
    @State private var groupsHeight: CGFloat = 0
    /// Where the squares start, from the top of the scrolled content.
    @State private var squaresTop: CGFloat = 0
    /// Where the results are scrolled to: back to the top for a new search.
    @State private var position = ScrollPosition(edge: .top)
    /// The server can search by how works look (Gemini's key, the switch,
    /// works with their numbers): "Szukaj wyglądem" and "Szukaj zdjęciem".
    @State private var looksReady = false
    /// A photograph taken or picked for "Szukaj zdjęciem", while the server
    /// turns it into its key: its works then come in these results as the
    /// chip "Podobne do zdjęcia", the groups narrowing them (Mateusz
    /// 2026-11-15: "tak jak przy „szukaj podobnych” z karty dzieła").
    @State private var photoAsking: Data?
    /// "Utwórz playlistę z tego wyszukiwania" scrolled away: a round one
    /// in the bar instead (Mateusz 2026-11-18).
    @State private var playlistAway = PlaylistAway()
    /// How many of the squares at the end of "Podobne do" the pull past the
    /// end has lit (`PullForMore`); all of them, let go, ask the next step.
    @State private var pullLit = 0
    /// All of them were lit while the finger pulled: letting go asks for
    /// more, however far the list has already sprung back by then.
    @State private var pullArmed = false
    @State private var dragging = false
    /// Which way the glows behind float off while the list moves
    /// (`SearchGlow`): a box, never read in this page's body.
    @State private var glowDrift = GlowDrift()
    /// Asked for by a pull: the waiting squares stand where the pulled ones
    /// were, the end held up by the pull's length, till works come
    /// (Mateusz 2026-11-19: "kwadraciki animowane w miejscu gdzie były te do
    /// przeciągnięcia").
    @State private var pullHeld = false
    /// Where the list stops (`ListEnd`), out of SwiftUI's sight: it
    /// changes every frame and must not redraw anything.
    @State private var listEnd = ListEndSeen()
    /// The search's stack: the works opened from the results.
    @Binding var path: NavigationPath

    /// The rules' chips, then the colours' and the museums'.
    private var tokens: Binding<[SearchToken]> {
        Binding(
            get: {
                var tokens = rules.tokens(names: model.termNames)
                tokens += rules.colors.map { SearchToken(kind: "color", key: $0, name: ColorTag.name($0)) }
                tokens += rules.museumTokens(name: model.placeName, sources: sources)
                return tokens
            },
            set: { tokens in (rules, sources) = rulesAsked(by: tokens) }
        )
    }

    /// The rules and museums the chips ask for.
    private func rulesAsked(by tokens: [SearchToken]) -> (PlaylistRules, [String]) {
        var rules = rules
        rules.setTokens(tokens)
        rules.colors = tokens.filter { $0.kind == "color" }.map(\.key)
        let sources = rules.setMuseums(tokens)
        return (rules, sources)
    }

    private var asked: Bool { !rules.isEmpty || !sources.isEmpty || photoAsking != nil }

    /// The photograph searched (or being asked), shown over its works.
    private var photo: Data? {
        if let photoAsking { return photoAsking }
        guard SearchToken.isPhoto(rules.like) else { return nil }
        return model.lookPhotos[rules.like]
    }

    private var searchKey: WorkSearch.Key { WorkSearch.Key(rules: rules, sources: sources) }

    var body: some View {
        ScrollView {
            // The suggestions are over the field (`termSuggestions`), not
            // here: the results stay put while words are typed.
            VStack(alignment: .leading, spacing: 16) {
                if asked {
                    resultsView
                } else {
                    idle
                }
            }
            // Full width also while only the suggestions' spinner is there:
            // the scrolled content alone made the page a narrow strip.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, SearchView.bottomPadding)
            .coordinateSpace(.named(SearchView.content))
            // On its side under an open group (over the page): a line half
            // under the panel's edge read as cut (run 49 on the Mac, "Brak
            // dzieł spełniających kryteria" under Kolor).
            .opacity(onSide && groupOpen ? 0.15 : 1)
            .animation(.easeOut(duration: 0.2), value: groupOpen)
        }
        .scrollPosition($position)
        .scrollDismissesKeyboard(.immediately)
        .hidesOnScroll(groups)
        // Before the end shows, so the next works are mostly there already.
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentSize.height - geometry.visibleRect.maxY < geometry.containerSize.height
        } action: { _, near in
            search.scrolled(nearEnd: near)
        }
        // How far the end is pulled up past where the list stops.
        .onScrollGeometryChange(for: ListEnd.self, of: { ListEnd($0) }) { _, end in
            listEnd.last = end
            PullProbe.note("geometry", end: end, past: end.past, lit: pullLit, waits: search.waitsForPull)
            guard search.waitsForPull else {
                if pullLit != 0 { pullLit = 0 }
                return
            }
            let past = end.past
            var lit = min(PullForMore.count, max(0, Int(past / PullForMore.pullPerSquare)))
            if dragging, lit == PullForMore.count { pullArmed = true }
            if pullArmed { lit = PullForMore.count }
            if lit != pullLit { pullLit = lit }
        }
        .onScrollPhaseChange { old, new, context in
            dragging = new == .interacting
            // The glows float off the way the works go, and back at rest.
            // Only a finger's scroll and its fling: the page laid out or
            // moved by itself (as right after a launch) never says it
            // stopped, and the glows stayed away till a swipe (Mateusz
            // 2026-12-03 18:14).
            if new != .interacting && new != .decelerating {
                glowDrift.way = 0
            } else if let dy = context.velocity?.dy, dy != 0 {
                glowDrift.way = dy > 0 ? -1 : 1
            } else if glowDrift.way == 0 {
                glowDrift.way = -1
            }
            PullProbe.note("phase \(old) -> \(new)", end: listEnd.last, past: listEnd.last.past, lit: pullLit, waits: search.waitsForPull)
            guard new != .interacting else { return }
            // Let go with all the squares lit (a fling that springs past
            // the end never arms it: only a finger does).
            let armed = pullArmed && old == .interacting
            pullArmed = false
            if armed {
                pullLit = 0
                pullHeld = true
                PullProbe.note("asked further", end: listEnd.last, past: 0, lit: 0, waits: search.waitsForPull)
                search.askFurther()
            }
        }
        .sensoryFeedback(trigger: pullLit) { old, new in
            guard new > old else { return nil }
            return new == PullForMore.count ? .impact(weight: .medium) : .selection
        }
        // On its side what is scrolled up behind the row of groups fades out
        // there, and nothing shows over the row (run 49 on the Mac: "3
        // dzieła" sharp at the screen's top); the glows behind stay.
        .modifier(RowFade(on: onSide, end: rowEnd))
        // Behind the works, under the scrolled page, in their colours once they are here.
        .background { SearchGlow(amongWorks: worksShown, found: foundColours, drift: glowDrift).ignoresSafeArea() }
        .paperPage()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Hidden, the groups keep their room: the results' end (and the
            // squares there) stays above them when they come back. (Taken
            // out, they gave it up, and coming back covered the end.)
            if !onSide {
                groupsBar
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { bar in
                        if !groupOpen { groupsHeight = bar }
                    }
                    // While typing the suggestions take their place (keeping the room).
                    .shownAsGroups(groups, suggesting: lookup.suggesting(fieldFocused))
            }
        }
        // On its side under the field at the top, never going with a scroll
        // (gone, they would leave a band there or move the page); while
        // typing the suggestions are over the keyboard instead. With the
        // field down in the tab bar, at the very top of the screen.
        // An inset of the page's own, not a bar of the scroll view's
        // (`safeAreaBar`): that one took no taps below its row, and an open
        // group hangs there (Mateusz 2026-12-04 07:04: "nie da się klikać
        // (nic wybrać) wewnątrz grup").
        .safeAreaInset(edge: .top, spacing: 0) {
            if onSide {
                groupsBar
                    .padding(.top, groupsUp ? Self.topUp : 6)
                    .opacity(lookup.suggesting(fieldFocused) ? 0 : 1)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { rowEnd = $0 }
            }
        }
        .onPreferenceChange(GroupPanelOpen.self) { open in groupOpen = open }
        .upWithoutTheBar(groupsUp)
        .background {
            SearchFieldPlace(typing: fieldFocused) { below in
                guard LaunchRoute.searchOnSide != "below", below != fieldBelow else { return }
                fieldBelow = below
            }
        }
        // Measured outside the groups' inset: an open group grows it.
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            height = size.height
            width = size.width
        }
        // "Szukaj wyglądem" a chip in the field, its works in these
        // results, the groups narrowing them (Mateusz 2026-11-13).
        .termSuggestions(
            lookup, tokens: tokens, focused: $fieldFocused,
            // On its side the field is at the top, not over the keyboard,
            // unless it lies in the tab bar: then it rides over the keyboard
            // as upright, and the suggestions stand over it (Mateusz
            // 2026-12-04 00:11, 1.145.524: "podpowiedzi nachodzą na pasek
            // szukaj").
            overKeyboard: onSide && !fieldBelow ? TermFacetBar.underNothing : TermFacetBar.overField,
            // Upright the groups stay over the field while nothing is typed:
            // the last searches over them.
            overGroups: onSide ? 0 : groupsHeight + 8
        )
        .task {
            guard let status = try? await model.backend.looksStatus() else { return }
            looksReady = status.enabled && status.ready
            lookup.looks = looksReady
        }
        // The bar stays while a search is open (the system hides it by
        // default), so the round "Utwórz playlistę" in its corner is there
        // once the list is scrolled (Mateusz 2026-11-19: "Nie widzę
        // okrągłego przycisku playlisty").
        .termSearch(lookup, tokens: tokens, focused: $fieldFocused, keepsNavigationBar: true)
        // The camera at the field's end, while nothing is typed or picked.
        .looksCamera(shown: looksReady && !asked && lookup.text.isEmpty && path.isEmpty) { picture in
            searchPhoto(picture)
        }
        // Tapping the field brings the groups back, as does asking nothing.
        .onChange(of: fieldFocused) { _, focused in
            if focused { groups.comeBack() }
        }
        .onChange(of: asked) { _, asked in
            if !asked { groups.comeBack() }
            // A scroll cut off by the page changing never says it stopped.
            glowDrift.way = 0
        }
        .onChange(of: searchKey) { glowDrift.way = 0 }
        .task {
            await model.loadVocabulary()
            await model.loadPlaceNames()
            if LaunchRoute.screen == "museums", rules.isEmpty {
                rules.artists = ["Utagawa Hiroshige"]
            }
            // CI screenshots: the suggestions for words typed (their order
            // and marks, Mateusz 2026-11-19).
            if LaunchRoute.screen == "search-typed", lookup.text.isEmpty {
                // And three last searches under them (Mateusz 2026-12-06).
                RecentSearches.write([
                    [SearchToken(kind: "word", key: "huśtawka", name: "huśtawka")],
                    [SearchToken.title("Water Lilies"), SearchToken(kind: "artist", key: "Claude Monet", name: "Claude Monet")],
                    [SearchToken(kind: "artist", key: "Katsushika Hokusai", name: "Katsushika Hokusai")],
                ], for: model.me?.id ?? RecentSearches.thisPhone)
                lookup.text = LaunchRoute.typed ?? "van gogh"
                try? await Task.sleep(for: .milliseconds(600))
                fieldFocused = true
            }
            // CI screenshots: a group's choice alone, the X next to the field.
            if LaunchRoute.screen == "search-chosen", rules.colors.isEmpty {
                rules.colors = ["blue@much"]
            }
            // CI screenshots: the Kolor sheet's two cards.
            if LaunchRoute.screen == "search-colors", rules.colors.isEmpty {
                rules.colors = ["brown@much", "cream@clear", "white@accent"]
            }
            if LaunchRoute.screen == "search-tones", rules.colors.isEmpty {
                rules.colors = ["tone:neutral", "tone:dark", "tone:medium"]
            }
            // CI screenshots: nothing found, and what to give up.
            if LaunchRoute.screen == "search-empty", rules.colors.isEmpty {
                rules.colors = ["orange@clear", "yellow@clear", "tone:muted"]
            }
            // CI screenshots: the Epoka sheet with two centuries between the beads.
            if LaunchRoute.screen == "search-picker", rules.terms.isEmpty {
                rules.terms = ["period:17c", "period:18c"]
            }
            // Film of the falling works: a period, then another and back, the
            // demo answering late (`DemoBackend.items`).
            if LaunchRoute.screen == "search-fall", rules.terms.isEmpty {
                rules.terms = ["period:17c"]
                Task {
                    for terms in [["period:18c"], ["period:17c"], ["period:18c"]] {
                        try? await Task.sleep(for: .seconds(5))
                        rules.terms = terms
                    }
                }
            }
            // CI screenshots: the Technika sheet with two picked.
            if LaunchRoute.screen == "search-techniques", rules.terms.isEmpty {
                rules.terms = ["technique:painting", "technique:drawing"]
            }
            // Screenshots: "Szukaj zdjęciem" with the demo's photograph of a
            // painting on a wall (no real photo in the repo).
            if LaunchRoute.screen == "search-photo", model.demoMode, rules.isEmpty, photoAsking == nil,
               let wall = DemoOwn.photo()?.jpegData(compressionQuality: 0.9),
               let small = LookPhoto.small(from: wall) {
                searchPhoto(small)
            }
            // CI screenshots: "Szukaj podobnych" from a work's card, by
            // subject and style or one of them (`-likeBy`).
            if LaunchRoute.screen == "search-like", rules.like.isEmpty, let work = await likedForScreenshot() {
                model.likeTitles[SearchToken.likeName(work.id)] = work.title
                var asked = PlaylistRules()
                asked.like = work.id
                asked.likeBy = LaunchRoute.likeBy ?? ""
                asked.likeColours = LaunchRoute.likeColours
                rules = asked
                // CI screenshots: scrolled past "Utwórz playlistę z tego
                // wyszukiwania", the round one in the bar.
                if LaunchRoute.scroll == "down" {
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation { position.scrollTo(y: 700) }
                }
            }
            // CI screenshots: every museum but the Met, with a colour.
            if LaunchRoute.screen == "search-museums", rules.excludePlaces.isEmpty {
                rules.colors = ["blue@much"]
                model.placeNames["Q160236"] = "Metropolitan Museum of Art"
                rules.excludePlaces = ["Q160236"]
            }
        }
        .task(id: searchKey) {
            let key = searchKey
            guard key != search.searched else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            without = []
            // Something else asked: its results from their top, not from
            // where the last ones were scrolled to.
            withAnimation(.snappy) { position.scrollTo(edge: .top) }
            search.start(key, model: model)
        }
        // Nothing found: what giving up each choice would find.
        .task(id: search.settled) {
            guard let key = search.settled, key == searchKey, search.found == 0, !search.more else { return }
            let found = await withoutEach(tokens.wrappedValue)
            if !Task.isCancelled, key == search.searched { without = found }
        }
        // A choice changed: the works shown fall off the screen; its
        // answer's works appear in their places (Mateusz 2026-12-01).
        .onChange(of: outdated) { _, outdated in
            if outdated {
                arriving = nil
                if leaving == nil {
                    let known = Array(search.shownCatalogue.prefix(SearchFall.leavingAtMost))
                    let remotes = Array(search.shownFromMuseums.prefix(SearchFall.leavingAtMost - known.count))
                    if !known.isEmpty || !remotes.isEmpty {
                        leaving = LeavingWorks(known: known, remotes: remotes)
                    }
                }
            } else if leaving != nil {
                arriving = .now
            }
        }
        .task(id: leaving) {
            guard leaving != nil else { return }
            try? await Task.sleep(for: .seconds(SearchFall.leaveSpan + 0.1))
            guard !Task.isCancelled else { return }
            leaving = nil
        }
        .task(id: arriving) {
            guard arriving != nil else { return }
            try? await Task.sleep(for: .seconds(SearchFall.comeSpan + 0.1))
            guard !Task.isCancelled else { return }
            arriving = nil
        }
        // Said only once nothing found has lasted a moment.
        .task(id: nothingFound) {
            guard nothingFound else {
                emptyShown = false
                return
            }
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, nothingFound else { return }
            withAnimation(.easeOut(duration: 0.3)) { emptyShown = true }
        }
        .onChange(of: model.artistSearch, initial: true) { _, artist in
            guard let artist else { return }
            var asked = PlaylistRules()
            asked.artists = [artist]
            rules = asked
            sources = []
            // Later, so the tab and the search's stack see the request first.
            Task { model.artistSearch = nil }
        }
        .onChange(of: model.placeSearch, initial: true) { _, place in
            guard let place else { return }
            var asked = PlaylistRules()
            asked.places = [place.key]
            rules = asked
            sources = []
            Task { model.placeSearch = nil }
        }
        // "Szukaj podobnych" on a work's card: Szukaj with its chip alone.
        .onChange(of: model.likeSearch, initial: true) { _, like in
            guard let like else { return }
            var asked = PlaylistRules()
            asked.like = like
            rules = asked
            sources = []
            Task { model.likeSearch = nil }
        }
        .onChange(of: model.hearts) { _, hearts in
            // Liked or unliked on the work's card meanwhile.
            for (id, favorite) in hearts where !liking.contains(id) {
                search.mark(id, favorite: favorite)
            }
        }
        // The list scrolled past "Utwórz playlistę z tego wyszukiwania":
        // the same, round, in the bar's corner (Mateusz 2026-11-18: "w
        // zaznaczonym miejscu daj guzik tworzenia playlisty - okrągły").
        // Read only there: its coming once redrew the whole page mid-scroll.
        .modifier(PlaylistCorner(
            away: playlistAway, offered: asked && !nothingFound && path.isEmpty, barless: groupsUp,
            make: makePlaylist
        ))
        .sheet(item: $editing) { playlist in
            PlaylistEditorView(playlist: playlist)
        }
    }

    // MARK: The groups

    /// The phone on its side (`Turning.everywhere`).
    private var onSide: Bool { vertical == .compact }

    /// On its side, above the groups' row and over the tab bar.
    private static let sideMargins: CGFloat = 22

    /// On its side with the field down in the tab bar: the groups' row at
    /// the very top, under the (empty) navigation bar.
    private var groupsUp: Bool { onSide && fieldBelow }

    /// The groups' row from the screen's top, there.
    private static let topUp: CGFloat = 10

    /// The results' columns: four on its side.
    private var columns: Int { onSide ? 4 : 2 }

    /// Two of the four columns on its side ("Utwórz playlistę"): a bar
    /// across the whole screen was too long a button.
    private var twoColumns: CGFloat {
        onSide ? max((width - 2 * Theme.gutter - 16) / 2, 0) : .infinity
    }

    /// Technika, Epoka, Styl / Kolor, Temat, Muzeum across the foot of the
    /// screen, going while the results scroll (`groups`); on its side all six
    /// in one row under the field.
    private var groupsBar: some View {
        TermFacetBar(
            tokens: tokens, lookup: lookup, colors: ColorTag.families + ColorTag.moods,
            focus: $fieldFocused,
            // On its side an open group hangs from the row (over it) down
            // to the tab bar: the page's height less the margins.
            panelHeight: (onSide ? max(height - Self.sideMargins, 160) : height) * TermFacetBar.panelShare,
            oneRow: onSide, fieldUnder: !onSide
        )
        .padding(.horizontal, Theme.gutter)
    }

    // MARK: Nothing asked yet

    private var idle: some View {
        VStack(spacing: 4) {
            // Down to the tab bar, so the squares have room below their row
            // (in the middle of the screen) to fall to the bottom.
            SquaresAnimation()
                .frame(maxWidth: .infinity)
                .containerRelativeFrame(.vertical) { height, _ in
                    max(200, height - squaresTop - SearchView.bottomPadding)
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.frame(in: .named(SearchView.content)).minY
                } action: { squaresTop = $0 }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Results

    private var resultsView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                // The photograph is in "Podobne do" once it is asked.
                if let photo, rules.like.isEmpty { photoThumb(photo) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(bound: summary)
                            .font(.serif(17, weight: .medium))
                            .foregroundStyle(Theme.ink)
                        if outdated {
                            // A low box (the header keeps its height) whose
                            // bottom stands on the text's line; the hops
                            // reach above it.
                            SearchWaitingInline()
                                .frame(height: 16, alignment: .bottom)
                                .offset(y: SquareGame.side)
                                .transition(.opacity)
                        }
                    }
                    // "Podobne do" has its own header below.
                    TokenSummary(tokens: tokens.wrappedValue.filter { $0.kind != SearchToken.likeKind })
                }
                Spacer(minLength: 0)
            }
            if !rules.like.isEmpty {
                // The work (or photograph) and "Treść" / "Forma"
                // (Mateusz 2026-11-17: "rozdział już z poziomu szukania";
                // 2026-11-18: the header, two switches instead of three
                // segments).
                VStack(alignment: .leading, spacing: 14) {
                    LikeHeader(like: rules.like, photo: photo) {
                        withAnimation(.snappy) {
                            rules.like = ""
                            rules.likeBy = ""
                            rules.likeColours = false
                        }
                    }
                    LikeBySwitches(selection: $rules.likeBy, colours: $rules.likeColours)
                }
                .padding(.top, 2)
            }
            if photoAsking != nil {
                SearchWaiting()
            } else {
                found
            }
        }
    }

    /// The photograph searched, small, as the search's mark (Mateusz
    /// 2026-11-15: it stays over the works found like it).
    @ViewBuilder
    private func photoThumb(_ data: Data) -> some View {
        if let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityLabel("Szukane zdjęcie")
        }
    }

    /// "Szukaj zdjęciem": the photograph to the server, its key the
    /// search's only chip, "Podobne do zdjęcia".
    /// CI screenshots: the work "Szukaj podobnych" starts from.
    private func likedForScreenshot() async -> ItemSummary? {
        let query = LibraryQuery(rules: PlaylistRules(kinds: [.artwork]), limit: 12)
        let page = try? await model.backend.items(query)
        return page?.items.dropFirst(3).first
    }

    private func searchPhoto(_ picture: Data) {
        photoAsking = picture
        Task {
            do {
                let key = try await model.backend.lookPhoto(picture).key
                guard photoAsking == picture else { return }
                model.lookPhotos[key] = picture
                var asked = PlaylistRules()
                asked.like = key
                // A photograph: "Treść" and "Barwy" on, "Forma" off
                // (Mateusz 2026-11-22: "domyślnie włączona treść i barwa.
                // Bez formy").
                asked.likeBy = LikeBy.subject.rawValue
                asked.likeColours = true
                if LaunchRoute.screen == "search-photo", let by = LaunchRoute.likeBy {
                    asked.likeBy = by
                    asked.likeColours = LaunchRoute.likeColours
                }
                rules = asked
                sources = []
            } catch {
                if !error.isCancellation { model.notices.warn(LookPhoto.why(error)) }
            }
            if photoAsking == picture { photoAsking = nil }
        }
    }

    /// A smart playlist of this search, the museums included (the playlist
    /// asks them for what it misses up to its limit), into its editor.
    private func makePlaylist() {
        var playlistRules = rules
        playlistRules.sources = sources
        let name = rules.suggestedName(names: model.termNames)
        editing = Playlist(
            name: name.isEmpty ? (rules.places + sources).map(model.placeName).joined(separator: " · ") : name,
            kind: .smart, rules: playlistRules
        )
    }

    /// The works found, the playlist made of them, and what giving up a
    /// choice would find when nothing is.
    @ViewBuilder
    private var found: some View {
        VStack(alignment: .leading, spacing: 14) {
            if asked, !nothingFound {
                Button(action: makePlaylist) {
                    Label("Utwórz playlistę z tego wyszukiwania", systemImage: "text.badge.plus")
                }
                .buttonStyle(PrimaryButtonStyle())
                .frame(maxWidth: twoColumns, alignment: .leading)
                .onScrollVisibilityChange(threshold: 0.3) { shown in
                    if playlistAway.away == shown { withAnimation(.snappy) { playlistAway.away = !shown } }
                }
                .onDisappear { playlistAway.away = false }
            }
            // One grid: the server's works first, the museums' coming in
            // under them. Where a work comes from isn't shown.
            // The last search's works are gone at once from the grid
            // while the changed one is asked: they fall over it.
            // One stack, not an overlay: the grid is empty meanwhile, and an
            // overlay was laid out at its size (no width), the leaving tiles
            // squeezed into its corner.
            ZStack(alignment: .top) {
                if byDay {
                    addedDays(outdated ? [] : search.shownCatalogue, moving: arriving)
                } else {
                    worksGrid(
                        outdated ? [] : search.shownCatalogue, outdated ? [] : search.shownFromMuseums,
                        moving: arriving
                    )
                }
                if let leaving {
                    worksGrid(leaving.known, leaving.remotes, moving: leaving.since, leaving: true)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .top)
            // Only once nothing more can come.
            if emptyShown {
                NothingFound(
                    without: without,
                    phrase: tokens.wrappedValue.first { $0.kind == "word" && $0.key.contains(" ") },
                    splitUp: splitUp
                ) { token in
                    withAnimation(.snappy) { tokens.wrappedValue.removeAll { $0 == token } }
                }
            }
            if search.waitsForPull {
                // "Podobne do" less near, or the museums after the server's
                // own works, only when asked for: the end pulled and let go
                // (Mateusz 2026-11-19).
                PullForMore(lit: pullLit, museums: search.pullsMuseums) {
                    pullHeld = true
                    search.askFurther()
                }
            } else if (search.busy || search.more) && !outdated {
                // The squares say "waiting" (Mateusz): while the search is
                // asked, and after as long as a museum may still have more,
                // also one that hasn't answered and waits to be asked again.
                SearchWaiting()
                    .padding(.bottom, pullHeld ? PullForMore.held : 0)
                    .onChange(of: search.shownCatalogue.count + search.shownFromMuseums.count) { pullHeld = false }
                    .onDisappear { pullHeld = false }
            }
        }
    }

    /// A phrase's words as chips of their own, where the phrase was.
    private func splitUp(_ phrase: SearchToken) {
        var chips = tokens.wrappedValue
        guard let at = chips.firstIndex(of: phrase) else { return }
        let words = SearchPhrases.words(phrase.key).map { SearchToken(kind: "word", key: $0, name: $0) }
        chips.replaceSubrange(at ... at, with: words.filter { !chips.contains($0) })
        withAnimation(.snappy) { tokens.wrappedValue = chips }
    }

    /// The works found, a museum's with its picture from the museum.
    private func worksGrid(
        _ known: [ItemSummary], _ remotes: [RemoteItem], moving since: Date? = nil, leaving: Bool = false
    ) -> some View {
        let thumbs = Dictionary(remotes.map { ($0.id, $0.thumb) }, uniquingKeysWith: { first, _ in first })
        return MasonryGrid(items: known + remotes.map(\.summary), columns: columns) { summary in
            NavigationLink(value: summary.id) {
                ArtCard(item: summary, ref: thumbs[summary.id], showsFavorite: false)
            }
            .buttonStyle(.plain)
            .contextMenu {
                WorkMenu(item: summary)
                // Hidden for this person only (Mateusz 2026-11-20).
                Button("Ukryj dzieło", systemImage: "eye.slash") {
                    Task { await search.hide(summary.id) }
                }
            }
            .overlay(alignment: .topTrailing) { heart(summary) }
            .modifier(FallTile(id: summary.id, since: since, leaving: leaving))
        }
    }

    /// "Nowe w katalogu": its works in their days (no museum is asked).
    private var byDay: Bool { rules.terms.contains(MineTerm.new.key) }

    /// The works in groups of the day each came in on, a header over each:
    /// "Dziś, 2 grudnia", and how many once the day is all in.
    private func addedDays(_ known: [ItemSummary], moving since: Date?) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            ForEach(AddedDay.groups(known, more: search.more)) { group in
                VStack(alignment: .leading, spacing: 12) {
                    if let title = group.title() {
                        AddedDayHeader(title: title, count: group.complete ? group.items.count : nil)
                    }
                    worksGrid(group.items, [], moving: since)
                }
            }
        }
    }

    /// The search is over and found nothing.
    private var nothingFound: Bool {
        asked && search.searched == searchKey && search.nothingFound
    }

    private var summary: String { photoAsking != nil || outdated ? "Szukam…" : search.summary }

    /// Works found are on the screen (the glows turn to their colours).
    private var worksShown: Bool {
        asked && !(search.shownCatalogue.isEmpty && search.shownFromMuseums.isEmpty)
    }

    /// The first works' main colours, for the glows going under them.
    private var foundColours: [String] {
        var hexes: [String] = []
        let lists: [[ColorSwatch]] = search.shownCatalogue.prefix(8).map(\.colors)
            + search.shownFromMuseums.prefix(8).map(\.item.colors)
        for colours in lists where hexes.count < 8 {
            if let main = colours.max(by: { $0.weight < $1.weight }) { hexes.append(main.hex) }
        }
        return hexes
    }

    /// What is shown is the last search's: a choice changed (and is about
    /// to be asked, a moment after the last tap) or is asked and hasn't
    /// answered yet.
    private var outdated: Bool {
        guard asked, search.catalogue != nil else { return false }
        return search.outdated || search.searched != searchKey
    }

    private func heart(_ item: ItemSummary) -> some View {
        TileHeart(favorite: item.favorite) {
            guard !liking.contains(item.id) else { return }
            Task { await setFavorite(item.id, !item.favorite) }
        }
    }

    // MARK: Loading

    /// How many works the library has without each chip in turn, those
    /// with some (a single chip given up is no search at all).
    @MainActor
    private func withoutEach(_ all: [SearchToken]) async -> [(token: SearchToken, count: Int)] {
        guard all.count > 1 else { return [] }
        let asks = all.prefix(6).map { token in
            let (rules, sources) = rulesAsked(by: all.filter { $0 != token })
            var query = LibraryQuery(rules: rules)
            query.sources = sources
            query.limit = 1
            return (token, query)
        }
        let backend = model.backend
        var counts: [Int: Int] = [:]
        await withTaskGroup(of: (Int, Int).self) { group in
            for (index, ask) in asks.enumerated() {
                group.addTask { (index, (try? await backend.items(ask.1).total) ?? 0) }
            }
            for await (index, count) in group { counts[index] = count }
        }
        return asks.enumerated().compactMap { index, ask in
            let count = counts[index] ?? 0
            return count > 0 ? (ask.0, count) : nil
        }
    }

    /// Into Ulubione or out, the heart turned at once; a museum's work joins
    /// the library with it (the server keeps a work once it is liked).
    @MainActor
    private func setFavorite(_ id: String, _ favorite: Bool) async {
        liking.insert(id)
        defer { liking.remove(id) }
        search.mark(id, favorite: favorite)
        guard let item = await model.setFavorite(id, favorite) else {
            search.mark(id, favorite: !favorite)
            return
        }
        search.mark(id, favorite: item.favorite)
    }
}

/// Wrapping row of chips; `centred` puts each row in the middle (the Temat
/// sheet).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var centred = false

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// A view's size: as it likes it, but never wider than a row (a chip
    /// with a long title, "Podobne do: …", ends in "…" instead of running
    /// off the screen cut short).
    private func fitted(_ view: LayoutSubview, width: CGFloat) -> CGSize {
        let ideal = view.sizeThatFits(.unspecified)
        guard width.isFinite, ideal.width > width else { return ideal }
        return view.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }

    private func rows(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for (index, view) in subviews.enumerated() {
            let size = fitted(view, width: width)
            if !row.indices.isEmpty && row.width + spacing + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let lines = rows(subviews, width: width)
        let height = lines.map(\.height).reduce(0, +) + spacing * CGFloat(max(lines.count - 1, 0))
        return CGSize(width: width.isFinite ? width : lines.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            var x = bounds.minX + (centred ? max((bounds.width - row.width) / 2, 0) : 0)
            for index in row.indices {
                let size = fitted(subviews[index], width: bounds.width)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }
}

/// The list's geometry as last seen, for the phase changes.
@MainActor
final class ListEndSeen {
    var last = ListEnd()
}

/// Where a scrolled list is, and where it stops. `containerSize` is the
/// room inside the insets (measured on the simulator, `PullProbeTests`: a
/// container of 571 pt on an 874 pt screen with insets of 116 and 187), so
/// the list stops at `contentSize − containerSize − top`. Taken for the
/// whole screen, the end lay first top + bottom (303 pt) and then the top
/// inset too far (Mateusz 2026-11-19: "muszę przeciągnąć ekran znacząco
/// ponad połowę ekranu", then a screenshot with the end at mid-screen).
struct ListEnd: Equatable {
    struct Frame: Equatable {
        var container: CGFloat = 0
        var top: CGFloat = 0
        var bottom: CGFloat = 0
    }

    var offset: CGFloat = 0
    var height: CGFloat = 0
    var frame = Frame()
    /// The offset at which the list stops.
    var reckoned: CGFloat = 0

    init() {}

    init(_ geometry: ScrollGeometry) {
        offset = geometry.contentOffset.y
        height = geometry.contentSize.height
        frame = Frame(
            container: geometry.containerSize.height,
            top: geometry.contentInsets.top, bottom: geometry.contentInsets.bottom
        )
        reckoned = max(height - frame.container - frame.top, -frame.top)
    }

    /// How far past its end the list is pulled.
    var past: CGFloat { offset - reckoned }
}

/// CI's probe of the pull at the end (`-pullLog <path>`, the
/// `pull-probe` run of ios-screenshots.yml): every scroll geometry and phase
/// written to a file on the host, as the simulator sees it. Debug builds only.
enum PullProbe {
    #if DEBUG
    private static let path = UserDefaults.standard.string(forKey: "pullLog")
    #endif

    @MainActor
    static func note(_ what: String, end: ListEnd, past: CGFloat, lit: Int, waits: Bool) {
        #if DEBUG
        guard let path else { return }
        let line = String(
            format: "%.3f %@ offset=%.1f height=%.1f container=%.1f top=%.1f bottom=%.1f reckoned=%.1f past=%.1f lit=%d waits=%@\n",
            Date.now.timeIntervalSinceReferenceDate, what, end.offset, end.height, end.frame.container,
            end.frame.top, end.frame.bottom, end.reckoned, past, lit, waits ? "yes" : "no"
        )
        guard let data = line.data(using: .utf8) else { return }
        if let file = FileHandle(forWritingAtPath: path) {
            file.seekToEndOfFile()
            file.write(data)
            try? file.close()
        } else {
            FileManager.default.createFile(atPath: path, contents: data)
        }
        #endif
    }
}

/// Over a day's works in "Nowe w katalogu": the day in small capitals and,
/// once all its works are in, how many came.
private struct AddedDayHeader: View {
    let title: String
    let count: Int?

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(bound: title.uppercased(with: Locale(identifier: "pl_PL")))
                    .font(.caption.weight(.semibold))
                    .tracking(1.6)
                    .foregroundStyle(Theme.inkSoft)
                Spacer(minLength: 8)
                if let count {
                    Text(bound: Names.works(count))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            Rectangle()
                .fill(Theme.ink.opacity(0.1))
                .frame(height: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// "Utwórz playlistę z tego wyszukiwania" scrolled away, out of the page's
/// sight: only `PlaylistCorner` reads it, so the round button coming and
/// going redraws the bar, not every work (Mateusz 2026-12-03).
@Observable
@MainActor
final class PlaylistAway {
    var away = false
}

/// The round "Utwórz playlistę" in the bar's corner while the big one is
/// scrolled away (Mateusz 2026-11-18).
private struct PlaylistCorner: ViewModifier {
    let away: PlaylistAway
    let offered: Bool
    /// On its side with no bar (`groupsUp`): over the page's top corner,
    /// right of the groups' row, where the bar had it.
    let barless: Bool
    let make: () -> Void

    func body(content: Content) -> some View {
        content
            .toolbar {
                if away.away, offered, !barless {
                    ToolbarItem(placement: .topBarTrailing) { button(nil) }
                }
            }
            .overlay {
                if away.away, offered, barless {
                    button(44)
                        .glassEffect(.regular.interactive(), in: .circle)
                        .padding(.top, 10)
                        .padding(.trailing, 38)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .ignoresSafeArea(.container, edges: [.top, .trailing])
                }
            }
    }

    private func button(_ size: CGFloat?) -> some View {
        Button(action: make) {
            Image(systemName: "text.badge.plus")
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .accessibilityLabel("Utwórz playlistę z tego wyszukiwania")
    }
}

/// The results on its side, fading out as they go up behind Szukaj's row of
/// groups at the top: gone above its middle, whole below it (only the
/// results: the glows behind them stay).
private struct RowFade: ViewModifier {
    let on: Bool
    /// Where the row ends, in the screen's points.
    let end: CGFloat

    /// Always there, only empty upright: put on only on its side, the turn
    /// left the whole page under a veil (run 55 on the Mac: the results
    /// some 25 levels lighter, "Utwórz playlistę" grey).
    func body(content: Content) -> some View {
        content.mask { mask }
    }

    private var mask: some View {
        GeometryReader { geometry in
            let row = on ? max(end - geometry.frame(in: .global).minY, 0) : 0
            VStack(spacing: 0) {
                Color.clear.frame(height: row * 0.45)
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: row * 0.55)
                Color.black
            }
        }
        .ignoresSafeArea()
    }
}
