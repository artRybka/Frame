import SwiftUI

/// A work's quick preview on its side (Mateusz 2026-12-03 11:15: "ok, ale
/// bez guzików"; 11:44: "Podpis wybranego podglądu z prawej a nie lewej
/// strony dzieła"): in a playlist's or a theme's inside, lying four columns
/// wide, a tap on a work folds the grid to two narrower columns at the left
/// and shows the work at the right, as large as the room allows, its words
/// beside it (under a wide one). A tap on the work there opens its card, a
/// tap on another tile previews that one; back, or the tile tapped again,
/// closes it. What the work leaves in the grid he chooses in Konfiguracja
/// (`Leaves`) until he has seen both live (11:58: "może po wybraniu mogłoby
/// znikać z siatki? (siatka się dosuwa i zapełnia brak?)"; 12:00: "muszę to
/// zobaczyć na żywo").
@MainActor @Observable final class QuickPreview {
    enum Leaves: String, CaseIterable, Identifiable {
        /// Its place, empty: a hairline where its picture was, its words under it.
        case slot
        /// Nothing: its column closes up under it.
        case closes

        var id: String { rawValue }

        var title: String {
            switch self {
            case .slot: "Puste miejsce"
            case .closes: "Kolumna się dosuwa"
            }
        }

        static let key = "previewLeaves"
        static var chosen: Leaves { Leaves(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .slot }
    }

    /// The grid's columns beside a preview (the sketch he took): narrower
    /// than upright, so the work at the right is larger.
    static let column: CGFloat = 140
    /// The grid beside a preview: two columns, `MasonryGrid`'s 16 pt apart.
    static let gridWidth: CGFloat = 2 * column + 16
    /// Between the grid and the preview.
    static let gap: CGFloat = 16

    /// The work previewed.
    private(set) var item: ItemSummary?
    /// What the preview shows at once (the tile's thumbnail), and the
    /// larger picture over it (none for a work the catalogue lacks).
    private(set) var thumb: ImageRef?
    private(set) var picture: ImageRef?
    /// What the work leaves in the grid, as chosen when the preview opened.
    private(set) var leaves = Leaves.chosen
    /// The grid laid anew and not yet scrolled back to the work: hidden for
    /// that moment, then faded in (`QuickPreviewing`).
    fileprivate(set) var settling = false
    /// The scroll view's frame on the screen: where in its height a tap was.
    fileprivate var viewport: CGRect = .zero
    /// The work the scroll view is to bring in sight, and where.
    fileprivate var keep: Keep?
    private var serial = 0
    /// Where in the scroll view's height the last tile was tapped: closing
    /// brings its work back there, so the page is about where it was.
    private var share: CGFloat = 0.5

    struct Keep: Equatable {
        let id: String
        let anchor: UnitPoint
        let serial: Int
    }

    /// Four columns on its side, two beside a preview and upright.
    func columns(onSide: Bool) -> Int { onSide && item == nil ? 4 : 2 }

    /// The work whose column closes up under it (`MasonryGrid.closed`).
    var closed: String? { leaves == .closes ? item?.id : nil }

    /// The tile whose picture is in the preview: its place empty.
    func empty(_ tile: ItemSummary) -> Bool { leaves == .slot && item?.id == tile.id }

    /// The other tiles step back while a work is previewed.
    func dimmed(_ tile: ItemSummary) -> Bool { item != nil && item?.id != tile.id }

    /// A tile tapped at `point` (on the screen).
    func tap(_ tile: ItemSummary, thumb: ImageRef, picture: ImageRef?, at point: CGPoint?) {
        if item?.id == tile.id {
            close()
            return
        }
        if item == nil { leaves = Leaves.chosen }
        // The grid is laid anew: four columns become two, or a column
        // closes up under another work.
        let regrid = item == nil || leaves == .closes
        // Not animated: the grid is hidden while it is laid anew, and the
        // preview fades on its own (`QuickPreviewing`).
        item = tile
        self.thumb = thumb
        self.picture = picture
        guard regrid else { return }
        // The work stays about where the finger was.
        let tapped = point.map { ($0.y - viewport.minY) / max(viewport.height, 1) } ?? 0.5
        share = min(max(tapped, 0.15), 0.85)
        settle(on: tile.id, at: UnitPoint(x: 0.5, y: share))
    }

    /// Back to the four columns, the work where it was tapped (run 18 on
    /// the Mac: brought to the middle, the page's head went under the bar).
    func close() {
        guard let id = item?.id else { return }
        item = nil
        settle(on: id, at: UnitPoint(x: 0.5, y: share))
    }

    /// Gone at once: the phone stood up.
    fileprivate func drop() {
        item = nil
        settling = false
        keep = nil
    }

    private func settle(on id: String, at anchor: UnitPoint) {
        settling = true
        serial += 1
        keep = Keep(id: id, anchor: anchor, serial: serial)
    }
}

/// On the page's scroll view: the preview at the right, the grid kept in
/// sight as it is laid anew, back closing the preview first.
struct QuickPreviewing: ViewModifier {
    let preview: QuickPreview
    let onSide: Bool

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { preview.viewport = $0 }
                .overlay {
                    ZStack {
                        if onSide, let item = preview.item {
                            QuickPreviewPane(item: item, thumb: preview.thumb ?? .thumb(item.id), picture: preview.picture)
                                .id(item.id)
                                .transition(.opacity)
                        }
                    }
                    .animation(.easeOut(duration: 0.22), value: preview.item?.id)
                }
                .onChange(of: preview.keep) { _, keep in
                    guard let keep else { return }
                    // Once the grid is laid out anew.
                    DispatchQueue.main.async {
                        guard preview.keep == keep else { return }
                        proxy.scrollTo(keep.id, anchor: keep.anchor)
                        withAnimation(.easeOut(duration: 0.25)) { preview.settling = false }
                    }
                }
                .onChange(of: onSide) { _, onSide in
                    if !onSide { preview.drop() }
                }
                .navigationBarBackButtonHidden(preview.item != nil)
                .toolbar {
                    if preview.item != nil {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("Zamknij podgląd", systemImage: "chevron.backward") { preview.close() }
                        }
                    }
                }
        }
    }
}

extension View {
    /// The page's content beside a preview: the grid's two columns wide,
    /// hidden for the moment it is laid anew.
    func besidePreview(_ preview: QuickPreview) -> some View {
        frame(width: preview.item == nil ? nil : QuickPreview.gridWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(preview.settling ? 0 : 1)
    }

    /// A tile on its side: a tap previews the work instead of opening its card.
    func previews(
        _ tile: ItemSummary, in preview: QuickPreview, thumb: ImageRef, picture: ImageRef?
    ) -> some View {
        contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .global) { point in
                preview.tap(tile, thumb: thumb, picture: picture, at: point)
            }
            .opacity(preview.dimmed(tile) ? 0.7 : 1)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(Text(bound: "Pokazuje dzieło obok siatki"))
            .accessibilityAction { preview.tap(tile, thumb: thumb, picture: picture, at: nil) }
    }
}

/// The work previewed, at the right of the grid: whole and as large as the
/// room allows; a tall one may rise to the buttons' line, never under the
/// tab bar. Its words beside it, at least `wordsMin` wide, or under a wide
/// one, whichever leaves the picture larger. No buttons: a tap opens the card.
struct QuickPreviewPane: View {
    let item: ItemSummary
    let thumb: ImageRef
    let picture: ImageRef?
    /// The words' height as last laid out, for the picture over them.
    @State private var wordsHeight: CGFloat = 110

    /// The words beside the picture are at least this wide (a name on one line).
    static let wordsMin: CGFloat = 166
    /// A tall work may rise this far above the page, to the buttons' line.
    static let rise: CGFloat = 44
    /// Where the picture and the words start under the bar.
    static let start: CGFloat = 6

    private struct Place {
        var picture: CGRect
        var words: CGRect
    }

    var body: some View {
        GeometryReader { geo in
            let place = layout(in: geo.size, top: geo.frame(in: .global).minY)
            ZStack(alignment: .topLeading) {
                NavigationLink(value: item.id) {
                    shown
                        .frame(width: place.picture.width, height: place.picture.height)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(bound: "Otwórz kartę: \(title)"))
                .offset(x: place.picture.minX, y: place.picture.minY)
                NavigationLink(value: item.id) { words }
                    .buttonStyle(.plain)
                    .frame(width: place.words.width, alignment: .leading)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { wordsHeight = $0 }
                    .offset(x: place.words.minX, y: place.words.minY)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    /// The sketch's rule: beside if that leaves the picture larger, else under.
    private func layout(in size: CGSize, top: CGFloat) -> Place {
        let x0 = Theme.gutter + QuickPreview.gridWidth + QuickPreview.gap
        let x1 = size.width - Theme.gutter
        let width = max(x1 - x0, 60)
        let aspect = CGFloat(min(max(item.aspectRatio, 0.2), 5))
        // Up to the buttons' line, never off the screen; down to the tab bar.
        let high = -min(Self.rise, max(top - 12, 0))
        let low = size.height - 8
        let start = Self.start
        let besideWidth = max(min(width - 16 - Self.wordsMin, aspect * (low - high)), 0)
        let besideHeight = besideWidth / aspect
        let underHeight = max(min(width / aspect, low - start - 14 - wordsHeight), 0)
        let underWidth = underHeight * aspect
        if besideWidth * besideHeight >= underWidth * underHeight {
            // From the page's top, risen only as far as it must.
            let y = max(high, min(start, low - besideHeight))
            let wordsX = x0 + besideWidth + 16
            return Place(
                picture: CGRect(x: x0, y: y, width: besideWidth, height: besideHeight),
                words: CGRect(x: wordsX, y: max(y, start) + 2, width: max(x1 - wordsX, 60), height: 0)
            )
        }
        return Place(
            picture: CGRect(x: x0, y: start, width: underWidth, height: underHeight),
            words: CGRect(x: x0, y: start + underHeight + 14, width: width, height: 0)
        )
    }

    private var shown: some View {
        ArtImage(ref: thumb, placeholder: item.placeholderColor, maxPixel: 700)
            .overlay {
                if let picture {
                    ArtImage(ref: picture, placeholder: .clear, maxPixel: 1600, priority: .high)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .shadow(color: .black.opacity(0.16), radius: 10, x: 0, y: 6)
            // Its colours glow on the page round it.
            .background {
                ArtImage(ref: thumb, placeholder: .clear, maxPixel: 120)
                    .padding(-24)
                    .blur(radius: 32)
                    .opacity(0.45)
                    .allowsHitTesting(false)
            }
    }

    private var title: String { item.shownTitle.isEmpty ? "Bez tytułu" : item.shownTitle }

    /// The museum the work is in, as its card says it.
    private var held: String {
        if item.isOwnWork { return Names.ownCollection(item.own?.hangs) }
        return item.kind == .artwork ? item.heldBy ?? Names.source(item.source) : Names.source(item.source)
    }

    private var artist: String {
        item.kind == .photo || item.artist.isEmpty ? "" : Names.artist(item.artist)
    }

    private var date: String {
        item.kind == .photo ? item.subtitle ?? item.dateText : item.dateText
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !held.isEmpty {
                Eyebrow(held, color: Theme.vermilion)
                    .lineLimit(2)
            }
            Text(bound: title)
                .font(.serif(19, weight: .medium))
                .foregroundStyle(Theme.ink)
                .lineLimit(5)
            VStack(alignment: .leading, spacing: 2) {
                if !artist.isEmpty {
                    Text(bound: artist)
                        .font(.serif(15))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                }
                if !date.isEmpty {
                    Text(bound: date)
                        .font(.footnote)
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}
