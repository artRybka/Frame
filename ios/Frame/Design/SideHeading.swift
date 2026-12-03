import SwiftUI

/// On its side (`Turning.everywhere`) a page has no title in its bar: the
/// tabs' pages none at all, a page opened from Odkrywaj its name at the top
/// of the page as a playlist's is, with what it does in a column at the
/// right (Mateusz 2026-12-03 21:33: "We wszystkich kartach (odkrywaj,
/// playlisty, wewnątrz propozycji z odkrywaj) bez nagłówka. Wewnątrz
/// propozycji dajemy go jak tytuł playlisty").
struct SideHeading<Trailing: View>: View {
    var eyebrow: String?
    let title: String
    var description: String?
    let trailing: Trailing

    init(eyebrow: String? = nil, title: String, description: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.eyebrow = eyebrow
        self.title = title
        self.description = description
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 14) {
                if let eyebrow, !eyebrow.isEmpty {
                    Eyebrow(eyebrow, color: Theme.vermilion)
                }
                Text(bound: title)
                    .font(.serif(32, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                if let description, !description.isEmpty {
                    Text(bound: description)
                        .font(.serif(17))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            Spacer(minLength: 0)
            if Trailing.self != EmptyView.self {
                trailing.frame(width: PlaylistDetailView.sideColumn)
            }
        }
        // The probe's film of the way in (`-galleryTrace YES`).
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { top in
            GalleryLog.trace("side heading top \(top)")
        }
    }
}

extension SideHeading where Trailing == EmptyView {
    init(eyebrow: String? = nil, title: String, description: String? = nil) {
        self.init(eyebrow: eyebrow, title: title, description: description) { EmptyView() }
    }
}

extension View {
    /// The page's title in its bar upright, none on its side (its name is
    /// on the page there, `SideHeading`).
    func titleUpright(_ title: String) -> some View {
        modifier(TitleUpright(title: title))
    }
}

private struct TitleUpright: ViewModifier {
    @Environment(\.verticalSizeClass) private var vertical
    let title: String

    func body(content: Content) -> some View {
        content.navigationTitle(vertical == .compact ? "" : title)
    }
}
