import SwiftUI

/// Ideas for playlists and works the server picked (Propozycje); the
/// search has its own tab.
struct DiscoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var vertical
    @State private var path = NavigationPath()
    @State private var dailyShown = 0
    @State private var themeShown = 0
    /// How far the page is scrolled, for the glow of the study of the day
    /// and its picture's parallax.
    @State private var scrolled: CGFloat = 0
    /// A guest's "Mój dostęp": they have no "Ramka" tab to find it on.
    @State private var showingAccess = false

    private var onSide: Bool { vertical == .compact }

    /// On its side, with no button in the bar (a guest's "Mój dostęp", the
    /// server's link lost): no bar, no title (Mateusz 2026-12-03 21:33,
    /// "bez nagłówka"), the page from the screen's top (`upWithoutTheBar`).
    private var barless: Bool {
        onSide && !model.isGuest && model.serverLink == .online
    }

    /// From the screen's top on its side.
    private static let sideTop: CGFloat = 20

    var body: some View {
        NavigationStack(path: $path) {
            ScrollViewReader { proxy in
                ScrollView {
                    SuggestionsView(path: $path)
                        .environment(\.parallaxLift, scrolled)
                        .pageWidth()
                        .padding(.horizontal, Theme.gutter)
                        .padding(.top, barless ? Self.sideTop : 8)
                        .padding(.bottom, 32)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
                            GalleryLog.trace("odkrywaj top \(top)")
                        }
                }
                .upWithoutTheBar(barless)
                .glowLift($scrolled)
                .onChange(of: model.studyList?.count) {
                    // CI screenshots: "studies", "zoom" ("Pod lupą").
                    guard LaunchRoute.screen == "discover", let target = LaunchRoute.scroll,
                          ["studies", "zoom"].contains(target) else { return }
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        proxy.scrollTo(target, anchor: .top)
                    }
                }
            }
            .refreshable { await model.refreshDiscover(force: true) }
            // The colours of the study of the day glow behind its card, as in "Teraz".
            .paperPage(glow: model.daily?.item.item.colors ?? [], lift: scrolled)
            .titleUpright("Odkrywaj", root: true)
            .serverLinkBadge()
            .toolbar {
                if model.isGuest {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showingAccess = true } label: { Image(systemName: "person.crop.circle") }
                            .accessibilityLabel("Mój dostęp")
                    }
                }
            }
            .sheet(isPresented: $showingAccess) { MyAccessView() }
            // `-screen access -demoRole guest`: a guest's "Mój dostęp".
            .onChange(of: model.isGuest, initial: true) { _, guest in
                if guest, LaunchRoute.screen == "access" { showingAccess = true }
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
        }
        // The first page opened over this one with no bar shows its own
        // once it is in (`SteadyUnderTheBar`). On the stack, not on its
        // first page: from there it never reached the pages opened over it
        // (run 48 on the Mac: "bar waits false" all along the way in).
        .environment(\.overBarless, barless ? path.count : 0)
        .opensStudies(on: $path)
        .onChange(of: model.suggestionsOpened) { path = NavigationPath() }
        .backToRoot { path = NavigationPath() }
        // The artist of the week from a notification: its theme, loaded if need be.
        .onChange(of: model.themeOpenings, initial: true) { _, count in
            guard count > themeShown, let key = model.themeOpened else { return }
            themeShown = count
            Task {
                if model.themes?.contains(where: { $0.key == key }) != true {
                    await model.refreshDiscover(force: true)
                }
                guard let theme = model.themes?.first(where: { $0.key == key }) else { return }
                path = NavigationPath()
                path.append(theme)
            }
        }
        // A notification of the work of the day tapped (also before this tab was first opened).
        .onChange(of: model.dailyOpened, initial: true) { _, count in
            guard count > dailyShown else { return }
            dailyShown = count
            path = NavigationPath()
            path.append(DailyRoute(day: nil))
        }
    }
}
