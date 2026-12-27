import SwiftUI
import UIKit

/// On its side the work's card and its study have no tab bar: the bar
/// is folded into one glass circle at the lower left, under the back
/// button, with the icon of the tab the page is on; a tap unfolds the
/// whole bar from it, Szukaj's circle beside it, and a tab chosen or a
/// tap beside it folds it again (Mateusz 2026-12-04 14:57: "Czy menu
/// możemy 'zwinąć' do jednej ikonki z lewej i rozwijać po kliknięciu?",
/// variant D chosen 15:08 for the card, 15:09 for the study: "menu
/// zwińmy także w studium dzieła"). The work has the screen's whole
/// height there (`CardSides.lift`). The system's bar folds only while a
/// page scrolls, and folded it lay on the work (the reviewer's note).
struct TabFold {
    /// The tab this page is on.
    let current: RootView.Screen
    /// The tabs in the bar's order, Szukaj not among them (its own circle).
    let tabs: [RootView.Screen]
    /// "Ramki", not "Ramka".
    let severalFrames: Bool
    /// A tab chosen: as from the system's bar (the way into Galeria, Ramka
    /// tapped again).
    let choose: @MainActor (RootView.Screen) -> Void

    /// A button's side: as the back button above it.
    static let side: CGFloat = 44

    /// How far the circle lies from the screen's edge: under the back
    /// button, as far from the edge as it is (37 of the 18 Pro Max's 62
    /// points of safe area on its side; 34 on a phone with its screen
    /// enlarged, whose safe area is smaller by as much).
    static func leading(safe: CGFloat) -> CGFloat {
        max((safe * 0.6).rounded(), 16)
    }

    /// The window's safe area on its side (none upright).
    @MainActor static var safeSide: (side: CGFloat, bottom: CGFloat)? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first?.keyWindow ?? scenes.first?.windows.first,
              window.bounds.width > window.bounds.height else { return nil }
        let safe = window.safeAreaInsets
        return (max(safe.left, safe.right), safe.bottom)
    }
}

extension EnvironmentValues {
    /// The tab a page is on, for the bar folded on its side (`FoldsTabs`);
    /// set by `RootView` on each tab, none in a sheet.
    @Entry var tabFold: TabFold? = nil
}

extension View {
    /// On its side: no tab bar, the folded one at the lower left (`TabFold`).
    /// `on`: false where the page is in a sheet.
    func foldsTabs(_ on: Bool = true) -> some View {
        modifier(FoldsTabs(on: on))
    }

    /// A tab's pages back to its first when the tab is chosen again in the
    /// folded bar, as the system's bar does (`AppModel.tabChosenAgain`; the
    /// reviewer's note). On the tab's stack, outside its NavigationStack.
    func backToRoot(_ back: @escaping @MainActor () -> Void) -> some View {
        modifier(BackToRoot(back: back))
    }
}

private struct BackToRoot: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.tabFold) private var fold
    let back: @MainActor () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: fold.map { model.tabChosenAgain[$0.current, default: 0] }) { _, _ in back() }
    }
}

private struct FoldsTabs: ViewModifier {
    @Environment(\.verticalSizeClass) private var vertical
    @Environment(\.tabFold) private var fold
    let on: Bool

    func body(content: Content) -> some View {
        let folded = on && vertical == .compact && fold != nil
        content
            .toolbarVisibility(folded ? .hidden : .automatic, for: .tabBar)
            .overlay {
                if folded, let fold {
                    FoldedTabs(fold: fold)
                        .ignoresSafeArea()
                        .transition(.opacity)
                }
            }
    }
}

/// The folded bar and, unfolded, the whole one.
private struct FoldedTabs: View {
    let fold: TabFold
    @State private var open = false
    @Namespace private var glass
    /// VoiceOver on the page's own tab as the bar unfolds.
    @AccessibilityFocusState private var focused: RootView.Screen?

    private static let side = TabFold.side
    /// A tab's room in the unfolded bar.
    private static let slot: CGFloat = 56

    var body: some View {
        let place = Self.place
        ZStack(alignment: .bottomLeading) {
            // A tap beside the bar folds it (over the page, under the bar).
            if open {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { folding(to: nil) }
                    .accessibilityHidden(true)
            }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    if open {
                        bar
                        tab(.search)
                            .frame(width: Self.side, height: Self.side)
                            .glassEffect(.regular.interactive(), in: Circle())
                            .glassEffectID("search", in: glass)
                            .accessibilityAction(.escape) { folding(to: nil) }
                    } else {
                        Button { unfold() } label: {
                            icon(fold.current.icon)
                                .frame(width: Self.side, height: Self.side)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: Circle())
                        .glassEffectID("bar", in: glass)
                        .accessibilityIdentifier("folded-tabs")
                        .accessibilityLabel(Text("Karty"))
                        .accessibilityValue(Text(fold.current.name(severalFrames: fold.severalFrames)))
                        .accessibilityHint(Text("Rozwija pasek kart"))
                    }
                }
            }
            .padding(.leading, place.leading)
            .padding(.bottom, place.bottom)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .sensoryFeedback(.selection, trigger: open)
    }

    /// The tabs on one glass, the page's own lit.
    private var bar: some View {
        HStack(spacing: 0) {
            ForEach(fold.tabs, id: \.self) { screen in
                tab(screen)
                    .frame(width: Self.slot, height: Self.side - 8)
                    .background {
                        if screen == fold.current {
                            Capsule().fill(Theme.ink.opacity(0.09))
                        }
                    }
            }
        }
        .padding(4)
        .glassEffect(.regular.interactive(), in: Capsule())
        .glassEffectID("bar", in: glass)
        // VoiceOver's scrub (two fingers, a Z) folds it again.
        .accessibilityAction(.escape) { folding(to: nil) }
        // VoiceOver goes to the page's own tab once the bar is out.
        .task {
            try? await Task.sleep(for: .seconds(0.4))
            guard !Task.isCancelled else { return }
            focused = fold.tabs.contains(fold.current) ? fold.current : fold.tabs.first
        }
    }

    private func tab(_ screen: RootView.Screen) -> some View {
        Button { folding(to: screen) } label: {
            icon(screen.icon)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(screen.name(severalFrames: fold.severalFrames)))
        .accessibilityAddTraits(screen == fold.current ? .isSelected : [])
        .accessibilityFocused($focused, equals: screen)
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(Theme.ink)
    }

    private func unfold() {
        withAnimation(.bouncy(duration: 0.35)) { open = true }
    }

    /// Folded again; with a tab chosen, to it.
    private func folding(to screen: RootView.Screen?) {
        withAnimation(.bouncy(duration: 0.3)) { open = false }
        if let screen { fold.choose(screen) }
    }

    /// Where the circle lies: under the back button (`TabFold.leading`),
    /// its foot where the tab bar's was.
    @MainActor private static var place: (leading: CGFloat, bottom: CGFloat) {
        guard let safe = TabFold.safeSide else { return (37, 21) }
        return (TabFold.leading(safe: safe.side), max(safe.bottom, 12))
    }
}
