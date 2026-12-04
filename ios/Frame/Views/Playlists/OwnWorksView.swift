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

/// His own works, the last added first, and "Dodaj własne dzieło".
struct OwnWorksView: View {
    @Environment(AppModel.self) private var model
    let add: () -> Void
    @State private var loading = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                if !model.ownWorks.isEmpty {
                    MasonryGrid(items: model.ownWorks) { item in
                        NavigationLink(value: item.id) { ArtCard(item: item) }
                            .buttonStyle(.plain)
                    }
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
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: add) { Image(systemName: "camera") }
                    .accessibilityLabel("Dodaj własne dzieło")
            }
        }
        .refreshable { await model.refreshOwnWorks() }
        .task(id: model.libraryRevision) {
            loading = model.ownWorks.isEmpty
            await model.refreshOwnWorks()
            loading = false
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
                Text(bound: Names.works(model.ownWorks.count))
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.inkSoft)
            }
        }
    }
}
