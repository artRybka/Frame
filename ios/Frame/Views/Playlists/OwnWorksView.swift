import SwiftUI

struct OwnWorksRoute: Hashable {}

/// "Kolekcja prywatna" in Playlisty (called "Moje dzieła" until Mateusz
/// 2026-11-22), moved among the playlists: the works he added from his own
/// photographs (Mateusz 2026-11-15), shown once there is one.
struct OwnWorksCard: View {
    static let title = "Kolekcja prywatna"
    let items: [ItemSummary]
    /// The frame plays it: said in the caption, as on a playlist's card.
    var isActive = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Collage(itemIDs: items.prefix(4).map(\.id), title: Self.title)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    GlassBadge(systemImage: "house")
                        .padding(9)
                }
                .shadow(color: .black.opacity(0.12), radius: 10, y: 6)
            CardCaption {
                Text(bound: Self.title)
                    .font(.serif(16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Group {
                    if isActive {
                        OnFrameCount(count: Names.works(items.count))
                    } else {
                        Text(bound: Names.works(items.count))
                    }
                }
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Otwiera dzieła dodane z Twoich zdjęć")
    }
}

/// His own works in the order chosen for them ("Sortuj" in "…"), and
/// "Dodaj własne dzieło". "Zaznacz" picks several to delete at once
/// (Mateusz 2026-12-08: "edycję - możliwość masowego usuwania").
struct OwnWorksView: View {
    @Environment(AppModel.self) private var model
    let add: () -> Void
    @State private var loading = false
    @State private var selecting = LaunchRoute.screen == "own-works-edit"
    @State private var chosen: Set<String> = []
    @State private var confirmDelete = false
    @State private var deleting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if !model.ownWorks.isEmpty {
                    MasonryGrid(items: model.ownWorks) { item in tile(item) }
                } else if loading {
                    GridSkeleton(count: 4)
                } else {
                    EmptyStateView(
                        title: "Jeszcze nic",
                        message: "Sfotografuj obraz, który masz w domu: „+” w Playlistach → „Dodaj własne dzieło”.",
                        systemImage: "house"
                    )
                }
            }
            .pageWidth()
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .paperPage()
        .navigationBarTitleDisplayMode(.inline)
        // On its side the page does not drop as it arrives (Mateusz
        // 2026-12-04 00:11, 1.145.524: a playlist's page fell 24 points).
        .steadyUnderTheBar()
        .toolbar {
            if selecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Gotowe") { stopSelecting() }
                        .fontWeight(.semibold)
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: add) { Image(systemName: "camera") }
                        .accessibilityLabel("Dodaj własne dzieło")
                }
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting { choiceBar }
        }
        .refreshable { await model.refreshOwnWorks() }
        .task(id: model.libraryRevision) {
            loading = model.ownWorks.isEmpty
            await model.refreshOwnWorks()
            loading = false
            // Screenshots: two works chosen.
            if LaunchRoute.screen == "own-works-edit", chosen.isEmpty {
                chosen = Set(model.ownWorks.prefix(2).map(\.id))
            }
        }
        .onChange(of: model.ownWorks.map(\.id)) { _, ids in
            chosen.formIntersection(ids)  // gone ones are not chosen
            if ids.isEmpty { selecting = false }
        }
    }

    @ViewBuilder
    private func tile(_ item: ItemSummary) -> some View {
        if selecting {
            let on = chosen.contains(item.id)
            Button {
                if on { chosen.remove(item.id) } else { chosen.insert(item.id) }
            } label: {
                ArtCard(item: item, showsFavorite: false)
                    .opacity(on ? 1 : 0.82)
                    .overlay(alignment: .topTrailing) {
                        ChosenMark(on: on)
                            .offset(x: CornerMark.overhang, y: -CornerMark.overhang)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.title)
            .accessibilityAddTraits(on ? [.isSelected] : [])
        } else {
            NavigationLink(value: item.id) { ArtCard(item: item) }
                .buttonStyle(.plain)
        }
    }

    /// "…": choosing several, and the order (as a playlist's "…").
    private var menu: some View {
        Menu {
            Button("Zaznacz", systemImage: "checkmark.circle") {
                withAnimation(.snappy) { selecting = true }
            }
            .disabled(model.ownWorks.isEmpty)
            if let sort = model.ownWorksSort {
                Menu {
                    sortOptions(sort)
                } label: {
                    Label("Sortuj", systemImage: "arrow.up.arrow.down")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Więcej")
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

    private func setSort(_ sort: PlaylistSort) {
        Task {
            await model.sortOwnWorks(sort)
        }
    }

    private func stopSelecting() {
        withAnimation(.snappy) {
            selecting = false
            chosen = []
        }
    }

    /// Under the grid while choosing: how many, all or none, and delete.
    private var choiceBar: some View {
        let count = chosen.count
        let all = count == model.ownWorks.count && count > 0
        return VStack(spacing: 10) {
            HStack {
                Text(bound: count == 0 ? "Zaznacz dzieła do usunięcia" : "Zaznaczone: \(count)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Spacer()
                if deleting { ProgressView().controlSize(.small) }
            }
            HStack(spacing: 8) {
                Button(all ? "Odznacz wszystkie" : "Zaznacz wszystkie") {
                    chosen = all ? [] : Set(model.ownWorks.map(\.id))
                }
                .buttonStyle(.bordered)
                .tint(Theme.ink)
                Spacer()
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label(count == 0 ? "Usuń" : "Usuń (\(count))", systemImage: "trash")
                        .onFilled()
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .disabled(count == 0)
                .confirmationDialog(
                    "Usunąć \(Names.works(count)) z katalogu?", isPresented: $confirmDelete, titleVisibility: .visible
                ) {
                    Button("Usuń \(Names.works(count))", role: .destructive) { deleteChosen() }
                    Button("Anuluj", role: .cancel) {}
                } message: {
                    Text(bound: "Znikną z kolekcji, playlist i ramki razem ze zdjęciami. Tego nie da się cofnąć.")
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        // Opaque: the works go under it as the grid scrolls.
        .background { Theme.paper.ignoresSafeArea(edges: .bottom) }
        .overlay(alignment: .top) { Divider() }
        .disabled(deleting)
    }

    private func deleteChosen() {
        // In the grid's order, as he sees them.
        let ids = model.ownWorks.map(\.id).filter(chosen.contains)
        Task {
            deleting = true
            defer { deleting = false }
            let gone = await model.deleteOwnWorks(ids)
            guard gone > 0 else { return }
            model.notices.info(gone == 1 ? "Usunięto 1 dzieło" : "Usunięto \(Names.works(gone))")
            if model.ownWorks.isEmpty || gone == ids.count { stopSelecting() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            Eyebrow("Własne dzieła", color: Theme.vermilion)
            Text(bound: OwnWorksCard.title)
                .font(.serif(32, weight: .semibold))
                .foregroundStyle(Theme.ink)
            Text(bound: "Dzieła z Twoich zdjęć: na ramce, w playlistach, w Szukaj i w studiach jak każde inne.")
                .font(.serif(17))
                .foregroundStyle(Theme.inkSoft)
            if !model.ownWorks.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(bound: Names.works(model.ownWorks.count))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Theme.inkSoft)
                    if let caption = model.ownWorksSort?.caption {
                        Text(bound: caption)
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
            }
        }
    }
}

/// A tile's tick while choosing: an empty ring, or the tick filled.
private struct ChosenMark: View {
    let on: Bool

    var body: some View {
        if on {
            CornerMark(systemImage: "checkmark")
        } else {
            Circle()
                .fill(.black.opacity(0.18))
                .overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
                .frame(width: 22, height: 22)
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1.5)
        }
    }
}
