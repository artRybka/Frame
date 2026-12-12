import SwiftUI

/// What the words typed in the system search field could mean: styles,
/// subjects, periods, techniques and artists with how many works the
/// catalogue has, and when the catalogue has little, what the museums have.
///
/// Every letter shows something at once, from what the app already knows:
/// what was found for the letters before and still fits (artists, terms and
/// the works' keywords such as „wielka fala”), the vocabulary's
/// terms that start like the words, and the words themselves. The server's
/// answer (with the counts) replaces it a moment later; the museums, slow,
/// come last.
@MainActor
@Observable
final class TermLookup {
    var text = ""
    private(set) var hits: [TermHit] = []
    /// Hits of the guess whose count the server has not told yet.
    private(set) var uncounted: Set<String> = []
    private(set) var hint: MuseumHint?
    private(set) var askingMuseums = false
    /// The server's answers by the words typed, with when they came: a
    /// letter taken back shows its answer again at once, and one older than
    /// `answerLasts` is asked again behind it (Mateusz 2026-11-22: „van gog”
    /// still said 205 van Goghs from earlier while the catalogue had 798).
    @ObservationIgnored private var answers: [String: (at: Date, hits: [TermHit])] = [:]
    /// Seconds a kept answer is shown without asking the server again.
    private static let answerLasts: TimeInterval = 20

    var trimmed: String { text.trimmingCharacters(in: .whitespaces) }
    var typing: Bool { !trimmed.isEmpty }

    /// The owner is searching: "Nowe w katalogu" is his (Mateusz 2026-12-02).
    var owner = false
    /// How many works came in today, as the server last said of "Nowe w
    /// katalogu": its suggestion shows at once with it while the server's
    /// answer is on its way.
    @ObservationIgnored private var newToday = 0

    /// Szukaj's own field keeps its last searches (`RecentSearches`); a
    /// playlist's field and its editor's keep none.
    var remembers = false
    /// Whose last searches are shown (`Me.id`): each person's own (Mateusz
    /// 2026-12-06: "Indywidualnie dla każdego użytkownika").
    private(set) var searcher: String?
    /// The last searches, newest first: what each pick put in the field.
    private(set) var recent: [[SearchToken]] = []

    /// Shows `person`'s last searches (kept on this phone, by person; read
    /// again each time, three small entries).
    func remember(as person: String, from defaults: UserDefaults = .standard) {
        guard remembers else { return }
        searcher = person
        recent = RecentSearches.read(person, from: defaults)
    }

    /// The last searches for the bottom of the suggestions: none already in
    /// the field, nor one the suggestions above have (the row Return picks,
    /// "Water Lilies · Dzieło" among the works).
    func recentShown(besides tokens: [SearchToken]) -> [[SearchToken]] {
        let shown = Set(hits.map(\.token.id) + (hint?.artists ?? []).map(\.token.id) + [chosen?.id].compactMap { $0 })
        return recent.filter { entry in
            guard let first = entry.first else { return false }
            return !tokens.contains(first) && !shown.contains(first.id)
        }
    }

    /// The playlist the field searches in (the magnifier on its page):
    /// the suggestions counted in its works, no museums. nil: Szukaj.
    var playlist: Int?

    /// The open group the field's words narrow (Muzeum, Styl, Temat): no
    /// suggestions then, and Return adds no word. nil: the field searches.
    private(set) var narrowing: TermFacet?
    /// The words that were in the field when a group took it: back in it
    /// when the group closes.
    @ObservationIgnored private var held = ""

    /// A group with a list to narrow opened (`facet`) or closed (nil): the
    /// field is the group's, empty, or the search's again, with its words.
    func narrow(_ facet: TermFacet?) {
        guard facet != narrowing else { return }
        if narrowing == nil { held = text }
        narrowing = facet
        text = facet == nil ? held : ""
        if facet == nil { held = "" }
    }

    /// The field emptied, with the words a group's words stood in for.
    func clear() {
        text = ""
        held = ""
    }

    /// What the field says it looks for.
    func prompt(_ searching: String) -> String { narrowing?.fieldPrompt ?? searching }

    /// Below this many works in the catalogue the museums are asked too.
    private static let few = 6
    /// How many suggestions the guess shows (the server's answer has up to 11).
    private static let guessed = 10

    func lookUp(_ backend: any FrameBackend, vocabulary: [TermInfo] = []) async {
        // The words are a group's, not the search's.
        guard narrowing == nil else { return }
        let words = trimmed
        hint = nil
        guard !words.isEmpty else {
            hits = []
            uncounted = []
            return
        }
        let key = "\(playlist ?? -1)|\(words)"
        if let known = answers[key], -known.at.timeIntervalSinceNow < Self.answerLasts {
            hits = known.hits
            uncounted = []
        } else {
            if let known = answers[key] {
                // Shown meanwhile; the counts may have changed since.
                hits = known.hits
                uncounted = []
            } else {
                guess(words, vocabulary: vocabulary)
            }
            // Debounce typing. One or two letters wait longer: their count
            // goes through nearly the whole catalogue, and the next letter
            // of a word mostly follows at once (the guess shows meanwhile).
            try? await Task.sleep(for: .milliseconds(words.count < 3 ? 250 : 120))
            guard !Task.isCancelled else { return }
            do {
                let found = try await backend.terms(words, playlist: playlist)
                if answers.count > 200 { answers.removeAll() }
                answers[key] = (Date(), found)
                if let new = found.first(where: { $0.key == MineTerm.new.key }) { newToday = new.count }
                hits = found
                uncounted = []
            } catch {
                // Cut short by the next letter, or no answer: the guess stays.
                return
            }
        }
        // Museums only when the catalogue knows little: they answer slowly.
        // Never in a playlist: its works are all here.
        guard playlist == nil else { return }
        let best = hits.filter { $0.kind != "word" }.map(\.count).max() ?? 0
        guard words.count >= 3, best < Self.few else { return }
        // A pause in typing first: each hint may have the server translate
        // the words (Haiku), and a phrase typed fast asked for some ten
        // (the NAS 2026-11-25).
        try? await Task.sleep(for: .milliseconds(700))
        guard !Task.isCancelled else { return }
        askingMuseums = true
        defer { askingMuseums = false }
        hint = try? await backend.museumHint(words)
    }

    /// Shows at once what the app knows for `words`.
    private func guess(_ words: String, vocabulary: [TermInfo]) {
        let wanted = Self.fold(words)
        // Counts of artists and terms do not depend on the words typed.
        // (The last hit is the words typed before: never carried.)
        let before = hits.last?.kind == "word" ? hits.dropLast() : hits[...]
        var guess = before.filter { hit in
            Self.fold(hit.name).contains(wanted) || Self.fold(hit.detail).contains(wanted)
        }
        var fresh = uncounted.intersection(guess.map(\.id))
        // In a playlist a group shows only with its count, from the server.
        for info in vocabulary where playlist == nil && guess.count < Self.guessed && Self.startsLike(info, wanted) {
            guard !guess.contains(where: { $0.kind == info.kind && $0.key == info.key }) else { continue }
            let hit = TermHit(
                kind: info.kind, key: info.key, name: info.name,
                detail: info.words.prefix(3).map { $0.replacingOccurrences(of: "*", with: "") }
                    .joined(separator: ", ")
            )
            guess.append(hit)
            fresh.insert(hit.id)
        }
        let word = TermHit(kind: "word", key: words, name: words)
        guess.append(word)
        fresh.insert(word.id)
        // "katalog", "nowe": "Nowe w katalogu" at once, not after the
        // server's count of the words (Mateusz 2026-12-03: "mija długa
        // chwila zanim pojawi się podpowiedź").
        guess.removeAll { $0.key == MineTerm.new.key }
        if owner, playlist == nil, Self.asksNew(words) {
            guess.insert(Self.newHit(today: newToday), at: 0)
        }
        hits = guess
        uncounted = fresh
    }

    /// The term's name, a word of it or one of its museum words starts like
    /// `wanted` (as the server suggests them).
    private static func startsLike(_ info: TermInfo, _ wanted: String) -> Bool {
        let name = fold(info.name)
        let names = [name] + name.split(separator: " ").map(String.init)
        let words = info.words.map { fold($0.replacingOccurrences(of: "*", with: "")) }
        return (names + words).contains { $0.hasPrefix(wanted) }
    }

    /// Words that ask for "Nowe w katalogu" (folded), the server's
    /// `discover_api.NEW_WORDS` (`tests/test_new_in_catalogue.py` holds the two).
    static let newWords = [
        "katalog", "katalogu", "nowe", "nowosci", "najnowsze", "nowo", "dodane", "dodano",
        "ostatnio", "ostatnie", "swieze", "w", "do", "new", "recent", "added",
    ]

    /// Whether the words typed mean "Nowe w katalogu", as the server's
    /// `asks_new`: three letters at least, not only little words, each word
    /// the start of one of `newWords`.
    static func asksNew(_ words: String) -> Bool {
        let typed = fold(words).split(whereSeparator: \.isWhitespace).map(String.init)
        guard typed.joined().count >= 3, typed.contains(where: { $0.count >= 3 }) else { return false }
        return typed.allSatisfy { word in newWords.contains { $0.hasPrefix(word) } }
    }

    /// "Nowe w katalogu" as the server suggests it.
    static func newHit(today: Int) -> TermHit {
        TermHit(kind: "mine", key: MineTerm.new.key, name: MineTerm.new.name, detail: "od najnowszych", count: today)
    }

    static func fold(_ text: String) -> String {
        text.replacingOccurrences(of: "ł", with: "l").replacingOccurrences(of: "Ł", with: "L")
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// The server can search by how works look (Szukaj says so). The words
    /// ("Słowa") find what the works show then too, on the server's side;
    /// no row of its own any more (Mateusz 2026-11-19).
    var looks = false

    /// What Return picks, the row marked first in the suggestions (Mateusz
    /// 2026-11-13: "domyślna opcja (pod lupą na klawiaturze) gdy wpisano
    /// więcej niż 1 słowo. Wyjątek stanowi nazwisko artysty"): an artist
    /// whose name or surname was typed, else the words ("Słowa": what the
    /// works are described with and what they show, Mateusz 2026-11-19).
    /// A work whose title the words are is a row under them, never Return's
    /// (Mateusz 2026-12-06: "Na 1 pozycji (domyślnej wyboru) szukanie słowem
    /// albo autor. Propozycje nazw dzieł, kierunków, etc. Pod spodem").
    var chosen: SearchToken? {
        let words = trimmed
        guard !words.isEmpty else { return nil }
        if let artist = namedArtist { return artist }
        // "katalog", "nowe": "Nowe w katalogu", which the server suggests
        // only for such words, and to the owner (Mateusz 2026-12-02).
        if let new = hits.first(where: { $0.key == MineTerm.new.key }) { return new.token }
        return SearchToken(kind: "word", key: words, name: words)
    }

    /// The suggested artist (the catalogue's, or the museums') whose name
    /// the words are: "claude monet", "monet", "van gogh".
    private var namedArtist: SearchToken? {
        let typed = Self.fold(trimmed)
        guard typed.count >= 3 else { return nil }
        let artists = hits.filter { $0.kind == "artist" } + (hint?.artists ?? [])
        return artists.first { hit in
            [hit.name, Names.artist(hit.name)].contains { Self.isName($0, typed: typed) }
        }?.token
    }

    /// A title's artist (the server's name for them, as their own row
    /// has it), as a chip; none for any other chip or an unknown maker.
    static func artist(of token: SearchToken, in hits: [TermHit]) -> [SearchToken] {
        guard token.kind == SearchToken.titleKind,
              let hit = hits.first(where: { $0.id == token.id }), !hit.detail.isEmpty else { return [] }
        return [SearchToken(kind: "artist", key: hit.detail, name: hit.detail)]
    }

    /// `typed` (folded) is the whole of `name` or its surname, also in the
    /// museums' "Gogh, Vincent van".
    static func isName(_ name: String, typed: String) -> Bool {
        let full = fold(name).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return full == typed || full.hasSuffix(" " + typed) || full.hasPrefix(typed + ",")
    }

    /// Puts a chip in and empties the field. A work's title comes with its
    /// artist's chip: "Słoneczniki · Dzieło · Vincent van Gogh" finds his
    /// sunflowers, not every work with sunflowers in its title (Mateusz
    /// 2026-11-13 22:45: „Po kliknięciu dostaje jednak listę jak przy słowie
    /// kluczowym?”).
    func pick(_ token: SearchToken, into tokens: Binding<[SearchToken]>) {
        put([token] + Self.artist(of: token, in: hits), into: tokens)
    }

    /// One of the last searches put in again, as it was.
    func pickRecent(_ entry: [SearchToken], into tokens: Binding<[SearchToken]>) {
        put(entry, into: tokens)
    }

    private func put(_ chips: [SearchToken], into tokens: Binding<[SearchToken]>) {
        for chip in chips where !tokens.wrappedValue.contains(chip) {
            tokens.wrappedValue.append(chip)
        }
        if let searcher, !chips.isEmpty {
            recent = RecentSearches.adding(chips, to: recent)
            RecentSearches.write(recent, for: searcher)
        }
        text = ""
        hits = []
        uncounted = []
        hint = nil
    }

    /// Return: the typed words as they are, and whether only the museums
    /// know them.
    func typed() -> (token: SearchToken, fromMuseums: Bool)? {
        let words = trimmed
        guard !words.isEmpty else { return nil }
        let word = hits.first { $0.kind == "word" && !uncounted.contains($0.id) }
        let fromMuseums = word.map { $0.count == 0 } ?? false
        return (SearchToken(kind: "word", key: words, name: words), fromMuseums)
    }
}

extension View {
    /// The system search field (at the bottom on iOS 26) over these chips:
    /// artists and words in the field as its tokens, the groups' chips on the
    /// bar above it (`TermFacetBar`).
    func termSearch(
        _ lookup: TermLookup,
        tokens: Binding<[SearchToken]>,
        focused: FocusState<Bool>.Binding,
        prompt: String = "Artysta albo słowo",
        keepsNavigationBar: Bool = false,
        opensAtOnce: Bool = false,
        onClose: @escaping () -> Void = {},
        pickedFromMuseums: @escaping () -> Void = {}
    ) -> some View {
        modifier(TermSearch(
            lookup: lookup, tokens: tokens, focused: focused, prompt: prompt,
            keepsNavigationBar: keepsNavigationBar, opensAtOnce: opensAtOnce, onClose: onClose,
            pickedFromMuseums: pickedFromMuseums
        ))
    }
}

private struct TermSearch: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var vertical
    @Bindable var lookup: TermLookup
    @Binding var tokens: [SearchToken]
    var focused: FocusState<Bool>.Binding
    let prompt: String
    /// A sheet with Anuluj and Zapisz up top: the open search leaves its
    /// navigation bar where it is (the system hides it by default).
    let keepsNavigationBar: Bool
    /// Put on the page by a tap (the magnifier on a playlist's page): open,
    /// with the keyboard, as it comes; its X takes it off again (`onClose`).
    var opensAtOnce = false
    var onClose: () -> Void = {}
    let pickedFromMuseums: () -> Void
    @State private var bar = NavigationBarKeeper()
    /// The search is open: the system's round X stands next to the field.
    @State private var presented = false
    /// A group's panel is open over the field (`TermFacetBar` says so).
    @State private var panelOpen = false
    /// The search was opened for the X, not by a tap on the field: opening
    /// it focuses the field (also again a moment later), and that keyboard
    /// goes straight back down.
    @State private var quiet = false
    /// `opensAtOnce` has opened it: the page coming back into view (on its
    /// side the system re-hosts it as its search closes) opens it no more.
    @State private var opened = false
    /// For the probe's log (`GalleryLog`): which search a line is about.
    @State private var instance = String(UUID().uuidString.prefix(4))
    /// When the field lost its focus by itself, on its side: the system's
    /// X there (the field at the bar's right end) does not close the
    /// search (Mateusz 2026-12-03 19:12: "Szukania wewnątrz playlisty nie
    /// da się zamknąć. Po kliknięciu w X klawiatura nie znika"; Szukaj the
    /// same), it only takes the field's focus for 90–250 ms (runs 31–34 on
    /// the Mac). Focus back that soon is that X: the search closes, as
    /// upright.
    @State private var lostAt: Date?

    /// A search put on the page by a tap (a playlist's) lies under the bar
    /// on its side, over the whole bar while it is open: its X there closes
    /// it at the first tap (run 34; at the bar's right end the first tap
    /// did nothing, not even take the focus). Upright as the system puts it.
    private var placement: SearchFieldPlacement {
        guard vertical == .compact, opensAtOnce else { return .automatic }
        return .navigationBarDrawer(displayMode: .always)
    }

    /// Something is picked in the groups (not only in the field).
    private var grouped: Bool { tokens.contains { !TermFacet.inField($0) } }

    /// The chips the field shows; the groups' ones are on the bar.
    private var fieldTokens: Binding<[SearchToken]> {
        Binding(
            get: { tokens.filter(TermFacet.inField) },
            set: { field in tokens = tokens.filter { !TermFacet.inField($0) } + field }
        )
    }

    func body(content: Content) -> some View {
        content
            .background {
                if keepsNavigationBar { NavigationBarProbe(keeper: bar) }
            }
            .searchable(
                text: $lookup.text, tokens: fieldTokens, isPresented: $presented, placement: placement,
                prompt: Text(lookup.prompt(prompt))
            ) { token in
                Label {
                    Text(bound: token.shownName)
                } icon: {
                    token.image
                }
            }
            // The X: off with the words and every group's choices too.
            .onChange(of: presented) { _, presented in
                GalleryLog.note("search \(instance): presented \(presented), focused \(focused.wrappedValue)")
                if presented, quiet { putKeyboardAway() }
                guard !presented else { return }
                lookup.clear()
                if !tokens.isEmpty { withAnimation(.snappy) { tokens = [] } }
                if opensAtOnce { onClose() }
            }
            .onAppear {
                GalleryLog.note("search \(instance): appears, presented \(presented), opened \(opened)")
            }
            .onDisappear { GalleryLog.note("search \(instance): disappears") }
            .task {
                guard opensAtOnce, !presented, !opened else { return }
                GalleryLog.note("search \(instance): opens at once")
                opened = true
                presented = true
                // The system focuses the field it presents a moment later.
                try? await Task.sleep(for: .milliseconds(120))
                focused.wrappedValue = true
            }
            // A group's choice alone opens the search too, so that its X is
            // there (once its panel has closed: the keyboard the opening
            // brings would close the panel); with nothing left anywhere it
            // closes again.
            .onChange(of: grouped, initial: true) { _, grouped in
                if grouped {
                    openForX()
                } else if presented, !focused.wrappedValue, lookup.text.isEmpty, tokens.isEmpty {
                    presented = false
                }
            }
            .onPreferenceChange(GroupPanelOpen.self) { open in panelOpen = open }
            .onChange(of: panelOpen) { _, open in
                if !open { openForX() }
            }
            .onChange(of: focused.wrappedValue) { _, focused in
                GalleryLog.note("search \(instance): focused \(focused), presented \(presented)")
                if vertical == .compact, presented, !quiet {
                    if !focused {
                        lostAt = SearchKeyboard.putAwayLately ? nil : .now
                    } else if let lost = lostAt, Date.now.timeIntervalSince(lost) < Self.xBounce {
                        lostAt = nil
                        GalleryLog.note("search \(instance): its X on its side, closing")
                        putKeyboardAway()
                        presented = false
                        return
                    }
                }
                guard focused, quiet else { return }
                putKeyboardAway()
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .searchFocused(focused)
            .onSubmit(of: .search) {
                // A group's words: Return only puts the keyboard away, the
                // narrowed list stays.
                if lookup.narrowing != nil {
                    SearchKeyboard.putAway()
                    focused.wrappedValue = false
                    return
                }
                // The row marked in the suggestions: an artist, the words
                // by how works look, or the words as they are.
                guard let chosen = lookup.chosen else { return }
                let fromMuseums = chosen.kind == "word" && (lookup.typed()?.fromMuseums ?? false)
                // A chip in the field: its focus may come and go with it.
                SearchKeyboard.putAway()
                lookup.pick(chosen, into: $tokens)
                if fromMuseums { pickedFromMuseums() }
            }
            .task(id: lookup.trimmed) {
                lookup.owner = model.isOwner
                lookup.remember(as: model.me?.id ?? RecentSearches.thisPhone)
                await lookup.lookUp(model.backend, vocabulary: model.vocabulary)
            }
    }

    /// Opens the search for a group's choice, without the keyboard.
    private func openForX() {
        guard grouped, !presented, !panelOpen else { return }
        if keepsNavigationBar { bar.keep() }
        quiet = true
        // The field gets an empty keyboard while it opens: with the real
        // one coming up and going down twice the field flew up and back.
        SearchFieldKeyboard.empty(true)
        presented = true
        // Only the focus the opening brings (the system focuses the field
        // again a moment later): a later tap keeps its keyboard.
        Task {
            for _ in 0 ..< 6 {
                try? await Task.sleep(for: .milliseconds(150))
                if focused.wrappedValue { putKeyboardAway() }
            }
            SearchFieldKeyboard.empty(false)
            quiet = false
        }
    }

    /// How soon the focus comes back after the X on its side (`lostAt`).
    private static let xBounce: TimeInterval = 0.4


    /// The field's focus off, also where SwiftUI's focus alone doesn't
    /// take it (the system keeps the field it focused when opening).
    private func putKeyboardAway() {
        SearchKeyboard.putAway()
        focused.wrappedValue = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// The search field's keyboard put away on purpose (a suggestion picked,
/// Return in a group's words): not the system's X on its side
/// (`TermSearch.lostAt`).
@MainActor
enum SearchKeyboard {
    private static var at: Date?

    static func putAway() { at = .now }

    static var putAwayLately: Bool { at.map { Date.now.timeIntervalSince($0) < 0.5 } ?? false }
}

/// UIKit's search controller hides the navigation bar while the search is
/// open. In the playlist editor that took Anuluj and Zapisz with it: a
/// group's choice opens the search for its X (`openForX`), so a sheet
/// opened from Szukaj with Malarstwo picked lost Zapisz a moment after it
/// came up. The probe sits in the page and tells the search controllers of
/// the navigation around it to keep the bar.
@MainActor
final class NavigationBarKeeper {
    fileprivate weak var probe: NavigationBarProbe.Probe?

    func keep() { probe?.keep() }
}

private struct NavigationBarProbe: UIViewRepresentable {
    let keeper: NavigationBarKeeper

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        keeper.probe = probe
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        keeper.probe = probe
        probe.keep()
    }

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            keep()
            // SwiftUI may hand the navigation item its search controller
            // a moment after the page is in the window.
            DispatchQueue.main.async { [weak self] in self?.keep() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            keep()
        }

        func keep() {
            var responder: UIResponder? = self
            while let next = responder?.next {
                if let controller = next as? UIViewController {
                    Self.keep(controller)
                    if let navigation = controller as? UINavigationController {
                        navigation.viewControllers.forEach(Self.keep)
                    }
                }
                responder = next
            }
        }

        private static func keep(_ controller: UIViewController) {
            guard let search = controller.navigationItem.searchController,
                  search.hidesNavigationBarDuringPresentation
            else { return }
            search.hidesNavigationBarDuringPresentation = false
        }
    }
}

/// The system search fields' keyboard: none (an empty input view) while the
/// search opens for the X, the usual one again after.
@MainActor
private enum SearchFieldKeyboard {
    static func empty(_ on: Bool) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows { visit(window, on: on) }
        }
    }

    private static func visit(_ view: UIView, on: Bool) {
        if let field = view as? UISearchTextField {
            field.inputView = on ? UIView(frame: .zero) : nil
            if field.isFirstResponder { field.reloadInputViews() }
        }
        for subview in view.subviews { visit(subview, on: on) }
    }
}

/// Whether a group's panel is open over the field: `TermFacetBar` tells the
/// search under it.
struct GroupPanelOpen: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension View {
    /// While words are typed in the field: what they could mean, in a panel
    /// right over the field (where the groups are), the page as it is and
    /// standing still under it. (Put over the page's top, the suggestions
    /// pushed the scrolled results down and were off the screen themselves.)
    /// A tap on the page puts the keyboard away with the panel; the words
    /// stay in the field and come back with it.
    func termSuggestions(
        _ lookup: TermLookup,
        tokens: Binding<[SearchToken]>,
        focused: FocusState<Bool>.Binding,
        overKeyboard: CGFloat = TermFacetBar.overField,
        overGroups: CGFloat = 0,
        pickedFromMuseums: @escaping () -> Void = {}
    ) -> some View {
        modifier(SuggestionsPanel(
            lookup: lookup, tokens: tokens, focused: focused, overKeyboard: overKeyboard,
            overGroups: overGroups, pickedFromMuseums: pickedFromMuseums
        ))
    }
}

extension TermLookup {
    /// The suggestions' panel is over the field (the groups make way for it).
    func suggesting(_ focused: Bool) -> Bool { typing && focused && narrowing == nil }

    /// Nothing typed yet in Szukaj's field: the last searches show at once
    /// (Mateusz 2026-12-06: "Podpowiedzi historii powinny być widoczne zanim
    /// zacznę wpisywać hasło szukania"), the groups staying under them.
    func recalling(_ focused: Bool, besides tokens: [SearchToken]) -> Bool {
        remembers && !typing && focused && narrowing == nil && !recentShown(besides: tokens).isEmpty
    }
}

private struct SuggestionsPanel: ViewModifier {
    let lookup: TermLookup
    @Binding var tokens: [SearchToken]
    var focused: FocusState<Bool>.Binding
    /// How high over the keyboard it stands: over the groups' bar in Szukaj;
    /// right on it where there is no bar (a playlist's page, Mateusz
    /// 2026-11-20: "Teraz jest na środku, kompletnie bez ładu i składu").
    let overKeyboard: CGFloat
    /// How much higher it stands while nothing is typed: over the groups,
    /// which stay then (`TermLookup.recalling`).
    let overGroups: CGFloat
    let pickedFromMuseums: () -> Void
    /// The suggestions' own height: the panel is as tall, up to the room
    /// over the field, and scrolls beyond it.
    @State private var listHeight: CGFloat = 44

    private var suggesting: Bool { lookup.suggesting(focused.wrappedValue) }
    private var recalling: Bool { lookup.recalling(focused.wrappedValue, besides: tokens) }
    private var shown: Bool { suggesting || recalling }

    /// As an open group's panel (PanelGlass, grown).
    private static let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)

    func body(content: Content) -> some View {
        content.overlay {
            ZStack(alignment: .bottom) {
                if suggesting {
                    // The page stays as it is under the glass; a tap on it
                    // still puts the panel away. (Not over the last
                    // searches alone: the groups under them stay to be tapped.)
                    Color.clear
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture(perform: putKeyboardAway)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
                if shown {
                    VStack(spacing: 0) {
                        Spacer(minLength: 12)
                        ScrollView {
                            TermSuggestions(lookup: lookup, tokens: $tokens, pickedFromMuseums: pickedFromMuseums)
                                // Off the glass's rounder corners.
                                .padding(.horizontal, 6)
                                .padding(.vertical, 6)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(maxHeight: listHeight)
                        .clipShape(Self.shape)
                        // The same glass as an open group's panel.
                        .glassEffect(Glass.regular.tint(Theme.paper.opacity(0.55)), in: Self.shape)
                        // Before the spacer: all the room it needs.
                        .layoutPriority(1)
                    }
                    .padding(.horizontal, Theme.gutter)
                    // Where the groups' bar ends over the keyboard.
                    .padding(.bottom, overKeyboard + (suggesting ? 0 : overGroups))
                    .transition(.opacity.combined(with: .offset(y: 12)))
                }
            }
            .animation(.easeOut(duration: 0.18), value: shown)
        }
    }

    /// As in `TermSearch`: SwiftUI's focus alone doesn't always take the
    /// system field's keyboard.
    private func putKeyboardAway() {
        SearchKeyboard.putAway()
        focused.wrappedValue = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// While typing: what the words could mean, a tap puts it in as a chip.
/// The row Return picks (`TermLookup.chosen`) comes first, marked, the words
/// typed ("Słowa") right after it, then artists, works, the works' keywords
/// and the groups (Mateusz 2026-11-19, order A); the museums' artists the
/// catalogue doesn't have come last. Shown in the panel
/// over the field (`termSuggestions`).
struct TermSuggestions: View {
    let lookup: TermLookup
    @Binding var tokens: [SearchToken]
    /// Called when a chip comes from the museums (the catalogue has nothing
    /// for it yet).
    var pickedFromMuseums: () -> Void = {}

    /// The museums' artists the catalogue's suggestions don't have, nor
    /// under another spelling ("Van gogh" by "Vincent van Gogh").
    private var museumArtists: [TermHit] {
        Self.museumArtists(lookup.hint?.artists ?? [], besides: lookup.hits)
    }

    static func museumArtists(_ museums: [TermHit], besides hits: [TermHit]) -> [TermHit] {
        let known = Set(hits.map(\.id))
        // First name first ("Gogh, Vincent van"), folded.
        func plain(_ name: String) -> String {
            TermLookup.fold(Names.person(name)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        let artists = hits.filter { $0.kind == "artist" }.map { plain($0.name) }
        return museums.filter { hit in
            guard !known.contains(hit.id) else { return false }
            let name = plain(hit.name)
            // The same person, or the surname with what goes before it of one.
            return !artists.contains { $0 == name || $0.hasSuffix(" " + name) || name.hasSuffix(" " + $0) }
        }
    }

    var body: some View {
        let chosen = lookup.chosen
        VStack(alignment: .leading, spacing: 0) {
            if let chosen { chosenRow(chosen) }
            if lookup.typing, lookup.hits.isEmpty, lookup.hint == nil, !lookup.askingMuseums {
                // Asking the catalogue (the words are still being typed).
                SearchWaiting(height: 72)
            }
            ForEach(Self.ordered(lookup.hits, typed: lookup.trimmed).filter { $0.id != chosen?.id }) { hit in
                hitRow(hit, fromMuseums: false, chosen: false)
            }
            ForEach(museumArtists.filter { $0.id != chosen?.id }) { hit in
                hitRow(hit, fromMuseums: true, chosen: false)
            }
            if lookup.askingMuseums {
                SearchWaiting(height: 44)
            } else if let hint = lookup.hint, hint.total == 0, lookup.hits.allSatisfy({ $0.count == 0 }) {
                Text("Nic nie znaleziono.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSoft)
                    .padding(12)
            }
            // The last three searches, at the bottom (Mateusz 2026-12-06:
            // "Dodajmy proszę jeszcze na dole podpowiedzi historię 3
            // ostatnich wyszukań").
            let recent = lookup.recentShown(besides: tokens)
            if !recent.isEmpty {
                // Under the suggestions; alone before anything is typed.
                if lookup.typing {
                    Divider()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                }
                ForEach(recent, id: \.self) { entry in
                    recentRow(entry)
                }
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The row Return picks.
    @ViewBuilder
    private func chosenRow(_ token: SearchToken) -> some View {
        if let hit = lookup.hits.first(where: { $0.id == token.id }) {
            hitRow(hit, fromMuseums: false, chosen: true)
        } else if let hit = museumArtists.first(where: { $0.id == token.id }) {
            hitRow(hit, fromMuseums: true, chosen: true)
        } else {
            row(mark: token.kind, icon: token.icon, title: token.shownName, kind: token.kindName, detail: "",
                count: nil, chosen: true) { pick(token, fromMuseums: false) }
        }
    }

    /// A last search: its chip's name, "Ostatnio szukane" and its kind (a title
    /// with its artist).
    private func recentRow(_ entry: [SearchToken]) -> some View {
        let first = entry[0]
        let artist = entry.dropFirst().first { $0.kind == "artist" }
        let kind = first.kind == SearchToken.titleKind ? "Dzieło" : first.kindName
        return row(
            mark: RecentSearches.mark, icon: RecentSearches.icon, title: first.shownName,
            kind: "Ostatnio szukane · \(kind)",
            detail: artist.map { Names.artist($0.name) } ?? "", count: nil
        ) { lookup.pickRecent(entry, into: $tokens) }
    }

    private func hitRow(_ hit: TermHit, fromMuseums: Bool, chosen: Bool) -> some View {
        // A title: its work's thumbnail and artist, no count (mostly one).
        let titled = hit.kind == SearchToken.titleKind
        return row(
            // An artist the museums have looks like any other (Mateusz
            // 2026-11-19: where a work is is not his to know); no count.
            mark: hit.token.kind,
            icon: hit.token.icon,
            title: hit.token.kind == "artist" ? Names.artist(hit.name) : hit.name,
            kind: titled ? "Dzieło" : hit.token.kindName,
            detail: fromMuseums ? "" : titled ? Names.artist(hit.detail) : hit.detail,
            count: fromMuseums || titled || lookup.uncounted.contains(hit.id) ? nil : hit.count,
            // "Nowe w katalogu": how many came in today, not how many it has.
            countText: hit.key == MineTerm.new.key ? (hit.count > 0 ? "+\(hit.count) dziś" : "") : nil,
            // "Słowa" find what the works show too: more than the words
            // count (Mateusz 2026-11-19: "9+ zamiast samego 9").
            countMore: hit.kind == "word" && lookup.looks,
            thumb: titled ? hit.item : nil,
            flag: hit.kind == "country" ? hit.key : nil,
            chosen: chosen
        ) { pick(hit.token, fromMuseums: fromMuseums) }
    }

    private func row(
        mark tokenKind: String, icon: String, title: String, kind: String, detail: String, count: Int?,
        countText: String? = nil, countMore: Bool = false, thumb: String? = nil, flag: String? = nil,
        chosen: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let flag {
                    // A country: its flag, round in a ring like a work's
                    // miniature (Mateusz 2026-12-12 chose variant A).
                    CountryFlag(key: flag, side: 18)
                        .padding(3)
                        .overlay { Circle().strokeBorder(Theme.ink, lineWidth: 1.7) }
                        .frame(width: 22)
                } else if let thumb {
                    // A work's title: its picture in a circle in the mark's
                    // place, near enough that a print's margin stays outside
                    // (Mateusz 2026-11-19).
                    // In a thin ring, as Artysta's bust is (Mateusz
                    // 2026-11-19: "z obwódką").
                    // In the marks' column, a point over on each side.
                    ArtImage(ref: .thumb(thumb), placeholder: Theme.mat, maxPixel: 120)
                        .frame(width: 18, height: 18)
                        .scaleEffect(Self.workZoom)
                        .frame(width: 18, height: 18)
                        .clipShape(Circle())
                        .padding(3)
                        .overlay { Circle().strokeBorder(Theme.ink, lineWidth: 1.7) }
                        .frame(width: 22)
                        .accessibilityHidden(true)
                } else {
                    GroupMark(kind: tokenKind, symbol: icon, side: tokenKind == SearchToken.likeWorkMark ? 20 : 17)
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink)
                        .frame(width: 22)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(bound: title).font(.body).foregroundStyle(Theme.ink).lineLimit(1)
                    Text(bound: detail.isEmpty ? kind : "\(kind) · \(detail)")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                }
                Spacer()
                if let countText {
                    if !countText.isEmpty {
                        Text(countText)
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(Theme.inkSoft)
                    }
                } else if let count, count > 0 || !countMore {
                    Text(count == 0 ? (lookup.playlist == nil ? "brak w bazie" : "brak tutaj") : countMore ? "\(count)+" : "\(count)")
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(Theme.inkSoft)
                }
                if chosen {
                    // What the keyboard's search key picks.
                    Image(systemName: "return")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background {
                if chosen {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Theme.ink.opacity(0.07))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(chosen ? "Wybierane klawiszem Szukaj" : "")
    }

    /// The catalogue's suggestions in order A (Mateusz 2026-11-19): the
    /// words typed, countries (2026-12-12), artists, works, keywords,
    /// groups; each kind as the server sent it.
    static func ordered(_ hits: [TermHit], typed: String) -> [TermHit] {
        func rank(_ hit: TermHit) -> Int {
            switch hit.kind {
            case "mine": -1  // "Nowe w katalogu": asked for by its words
            case "word": hit.key == typed ? 0 : 4
            // Right under the words typed (Mateusz 2026-12-12).
            case "country": 1
            case "artist": 2
            case SearchToken.titleKind: 3
            default: 5
            }
        }
        return hits.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// How near a work's miniature is in its circle.
    static let workZoom: CGFloat = 1.45

    private func pick(_ token: SearchToken, fromMuseums: Bool) {
        lookup.pick(token, into: $tokens)
        if fromMuseums { pickedFromMuseums() }
    }
}

/// Above the results: what is searched for, in small capsules, so it shows
/// also while the groups are hidden.
struct TokenSummary: View {
    let tokens: [SearchToken]

    var body: some View {
        if !tokens.isEmpty {
            FlowLayout(spacing: 4) {
                ForEach(shown, id: \.token.id) { item in
                    HStack(spacing: 4) {
                        if item.token.kind == "color" {
                            ColorTagDot(tag: item.token.key, size: 8, stroke: nil)
                        } else if item.token.kind == "country" {
                            CountryFlag(key: item.token.key, side: 11)
                        }
                        Text(bound: item.name).lineLimit(1)
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(Theme.inkSoft)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Theme.ink.opacity(0.06), in: Capsule())
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Szukasz: " + shown.map(\.name).joined(separator: ", "))
        }
    }

    /// The tokens as capsules: sides of one Tonacja group in one, "Ciemne
    /// albo średnie" (szkic 15, W2).
    private var shown: [(token: SearchToken, name: String)] {
        var done: Set<String> = []
        return tokens.compactMap { token in
            guard token.kind == "color", token.key.hasPrefix(ColorTag.tonePrefix),
                  let group = ColorTag.toneGroups.first(where: { $0.contains(ColorTag.family(token.key)) })
            else { return (token, token.shownName) }
            let title = group[0]
            guard !done.contains(title) else { return nil }
            done.insert(title)
            let sides = group.filter { side in tokens.contains { $0.kind == "color" && $0.key == ColorTag.tone(side) } }
            let names = sides.enumerated().map { index, side in
                index == 0 ? ColorTag.name(side) : ColorTag.name(side).lowercased()
            }
            return (token, names.joined(separator: " albo "))
        }
    }
}

extension View {
    /// The groups over the search field: they hide while the finger drags
    /// the results either way and come back after it lets go: in a quarter
    /// of a second when the finger just lets the list rest, up to a second
    /// when it flings the list on, smoothly in between (Mateusz: "płynną
    /// zależność czasu od puszczenia palca połączoną z prędkością lecącej
    /// listy"). Tapping the field or asking nothing any more brings them
    /// back too, as `groups` says.
    func hidesOnScroll(_ groups: GroupsShown) -> some View {
        modifier(HidesOnScroll(groups: groups))
    }

    /// The groups faded and lowered while `groups` says they are away.
    /// Read here only, so hiding them redraws the groups alone.
    func shownAsGroups(_ groups: GroupsShown, suggesting: Bool = false) -> some View {
        modifier(GroupsFade(groups: groups, suggesting: suggesting))
    }
}

/// Whether the glass groups over the search field show. A box the page
/// itself never reads: hiding the groups as the finger starts a scroll
/// once redrew the whole page with every work on it, and the scroll stood
/// still a few frames and then jumped (Mateusz 2026-12-03: "przy
/// przewijaniu w szukaj coś wyraźnie skacze"). Only the groups' own
/// modifiers read it.
@Observable
@MainActor
final class GroupsShown {
    var shown = true

    /// Back, eased, unless already there.
    func comeBack() {
        if !shown { withAnimation(.snappy) { shown = true } }
    }
}

private struct GroupsFade: ViewModifier {
    let groups: GroupsShown
    /// While typing the suggestions take their place (keeping the room).
    let suggesting: Bool

    func body(content: Content) -> some View {
        content
            .opacity(groups.shown && !suggesting ? 1 : 0)
            .offset(y: groups.shown ? 0 : 48)
            .allowsHitTesting(groups.shown)
            .accessibilityHidden(!groups.shown)
    }
}

private struct HidesOnScroll: ViewModifier {
    let groups: GroupsShown
    /// The finger is on the page and moves it.
    @State private var dragging = false
    /// How fast the page moves, kept out of SwiftUI's sight: it changes
    /// every frame and must not redraw anything.
    @State private var speed = ScrollSpeed()
    @State private var comeBack: Task<Void, Never>?

    /// Near the top of the results they never hide.
    private static let top: CGFloat = 24

    /// How long the groups stay away after the finger lets go the page
    /// moving at `speed` points a second: 0.25 s up to a slow 300 pt/s,
    /// 1 s from a fling of 3000 pt/s, eased between the two.
    static func pause(after speed: Double) -> Duration {
        let slow = 300.0, fast = 3000.0
        let t = min(max((speed - slow) / (fast - slow), 0), 1)
        let eased = t * t * (3 - 2 * t)
        return .milliseconds(Int((0.25 + 0.75 * eased) * 1000))
    }

    func body(content: Content) -> some View {
        content
            .onScrollPhaseChange { old, phase in
                dragging = phase == .interacting
                if phase == .interacting || phase == .tracking {
                    comeBack?.cancel()
                } else if old == .interacting || old == .tracking {
                    returnLater(after: Self.pause(after: speed.now))
                }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { old, new in
                speed.measure(new)
                guard dragging, groups.shown, new > Self.top, abs(new - old) > 1 else { return }
                withAnimation(.snappy) { groups.shown = false }
            }
    }

    /// Brings the groups back after `pause`; a new touch cancels it.
    private func returnLater(after pause: Duration) {
        comeBack?.cancel()
        comeBack = Task {
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled, !dragging else { return }
            groups.comeBack()
        }
    }
}

/// A smoothed speed in points a second, from the offsets the page reports
/// frame by frame; a page that stopped reporting has stopped moving.
@MainActor
private final class ScrollSpeed {
    private var speed: Double = 0
    private var offset: CGFloat = 0
    private var time: TimeInterval = 0

    var now: Double {
        ProcessInfo.processInfo.systemUptime - time < 0.1 ? speed : 0
    }

    func measure(_ new: CGFloat) {
        let at = ProcessInfo.processInfo.systemUptime
        let interval = at - time
        if interval > 0, interval < 0.1 {
            speed = speed * 0.5 + Double(abs(new - offset)) / interval * 0.5
        } else {
            speed = 0
        }
        offset = new
        time = at
    }
}

/// The last searches in Szukaj, each person's own, kept on this phone
/// (Mateusz 2026-12-06): what each pick put in the field (a title with its
/// artist), newest first, `kept` of them.
enum RecentSearches {
    static let kept = 3
    /// Whose they are when the server doesn't say who this is.
    static let thisPhone = "this-phone"
    /// The rows' mark: a kind `GroupMark` doesn't draw, so the symbol.
    static let mark = "recent"
    static let icon = "clock.arrow.circlepath"

    static func key(_ person: String) -> String { "search.recent." + person }

    static func adding(_ entry: [SearchToken], to recent: [[SearchToken]]) -> [[SearchToken]] {
        Array(([entry] + recent.filter { $0.first != entry.first }).prefix(kept))
    }

    static func read(_ person: String, from defaults: UserDefaults = .standard) -> [[SearchToken]] {
        guard let data = defaults.data(forKey: key(person)),
              let recent = try? JSONDecoder().decode([[SearchToken]].self, from: data) else { return [] }
        return Array(recent.filter { !$0.isEmpty }.prefix(kept))
    }

    static func write(_ recent: [[SearchToken]], for person: String, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(recent) else { return }
        defaults.set(data, forKey: key(person))
    }
}
