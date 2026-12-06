import SwiftUI

/// The Szukaj tab, the system search tab: one search over the catalogue and
/// the museums, its glass field at the bottom.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var vertical
    @State private var path = NavigationPath()
    /// What is asked, found and typed, kept here: the stack below is built
    /// anew when the phone is turned upright (`built`).
    @State private var rules = PlaylistRules()
    @State private var sources: [String] = []
    @State private var search = WorkSearch()
    /// Szukaj's field keeps each person's last searches (`RecentSearches`).
    @State private var lookup: TermLookup = {
        let lookup = TermLookup()
        lookup.remembers = true
        return lookup
    }()
    /// Turned upright again, the system left the search tab's field at the
    /// top of the page (under the bar), not down in the tab bar, and once
    /// away and back it had no field at all (Mateusz 2026-12-03 21:55: "Po
    /// przejściu z poziomu do pionu pasek szukaj nie ładuje tam gdzie
    /// trzeba, tylko zostaje u góry"; runs 39–40 on the Mac, also with the
    /// tab's role kept): the stack built anew there, its field is set up
    /// for the phone upright.
    @State private var built = 0

    /// The scrolled content's coordinate space, and the room under it.
    static let content = "search.content"
    static let bottomPadding: CGFloat = 32

    var body: some View {
        NavigationStack(path: $path) {
            MuseumSearchView(rules: $rules, sources: $sources, search: search, lookup: lookup, path: $path)
                // No "Szukaj" over it, neither big at the top nor in the
                // bar when scrolled (Mateusz 2026-11-19: "konsekwentnie nie
                // dajemy go zatem nigdzie", "Także go usuwamy"): the tab
                // says where one is.
                .navigationBarTitleDisplayMode(.inline)
                .serverLinkBadge()
                .navigationDestination(for: String.self) { id in
                    ItemDetailView(itemID: id)
                }
                .navigationDestination(for: DailyRoute.self) { route in
                    DailyView(route: route)
                }
        }
        .id(built)
        // On the search itself only: a card open over it stays as it is.
        .onChange(of: vertical) { old, new in
            guard old == .compact, new != .compact, path.isEmpty else { return }
            GalleryLog.note("search: upright again, its stack built anew")
            built += 1
        }
        .opensStudies(on: $path)
        .backToRoot { path = NavigationPath() }
        // Polish and English on the phone, asked once: Szukaj's words are
        // translated here (`PhoneWords`).
        .asksForPhoneWords()
        // A held artist's name: back to the top, on the search.
        .onChange(of: model.artistSearch, initial: true) { _, artist in
            if artist != nil { path = NavigationPath() }
        }
        .onChange(of: model.placeSearch, initial: true) { _, place in
            if place != nil { path = NavigationPath() }
        }
        .onChange(of: model.likeSearch, initial: true) { _, like in
            if like != nil { path = NavigationPath() }
        }
    }
}
