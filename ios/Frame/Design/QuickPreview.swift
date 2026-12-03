import SwiftUI

/// A work's quick preview on its side (Mateusz 2026-12-03 11:15: "ok, ale
/// bez guzików"; 11:44: "Podpis wybranego podglądu z prawej a nie lewej
/// strony dzieła"): in a playlist's or a theme's inside, lying four columns
/// wide, a tap on a work folds the grid to two narrower columns at the left
/// and shows the work at the right, as large as the room allows, its words
/// beside it (under a wide one). A tap on the work there opens its card, a
/// tap on another tile previews that one; back, or the tile tapped again,
/// closes it. The work stays in its place in the grid, marked as the one
/// shown (`ArtCard.chosen`): of the two ways tried live, its place kept
/// was the better (Mateusz 2026-12-03 15:00: "lepiej zachowuje się puste
/// miejsce - może zostawmy tam miniaturę, tylko z jakimś efektem
/// 'wybrania'/zaznaczenia?"; the column closing up under it is gone).
@MainActor @Observable final class QuickPreview {
    /// The grid's columns beside a preview (the sketch he took): narrower
    /// than upright, so the work at the right is larger; 120 rather than
    /// 140, so a standing work fills the screen's height (15:00: "dzieło w
    /// podglądzie, prawie na całą wysokość").
    static let column: CGFloat = 120
    /// The grid beside a preview: two columns, `MasonryGrid`'s 16 pt apart.
    static let gridWidth: CGFloat = 2 * column + 16
    /// Between the grid and the preview.
    static let gap: CGFloat = 16
    /// About how long the tab bar takes to go or come back (seconds).
    static let barWay = 0.4

    /// The work previewed.
    private(set) var item: ItemSummary?
    /// What the preview shows at once (the tile's thumbnail), and the
    /// larger picture over it (none for a work the catalogue lacks).
    private(set) var thumb: ImageRef?
    private(set) var picture: ImageRef?
    /// The grid laid anew and not yet scrolled back to the work: hidden for
    /// that moment, then faded in (`QuickPreviewing`).
    fileprivate(set) var settling = false
    /// The scroll view's frame on the screen, and its room without the
    /// bars' insets (`ScrollGeometry.containerSize` is without them) with
    /// its bottom inset: `scrollTo`'s anchors are points of that room.
    fileprivate var viewport: CGRect = .zero
    fileprivate var seen = Seen()

    struct Seen: Equatable {
        var height: CGFloat = 0
        var bottom: CGFloat = 0
    }

    /// The room `scrollTo`'s anchors are of, on the screen. The frame may
    /// hold the bars or not: what it holds beyond the room and the bottom
    /// inset is the top inset (run 20 on the Mac: taken for the whole
    /// frame, a tile came 38 points off and the page closed 60 off).
    private var room: (top: CGFloat, height: CGFloat) {
        let height = seen.height > 0 ? seen.height : viewport.height
        return (viewport.minY + max(viewport.height - height - seen.bottom, 0), height)
    }
    /// The work the scroll view is to bring in sight, and where.
    fileprivate var keep: Keep?
    private var serial = 0
    /// The work the preview opened with, and where its tile lay: closing
    /// lays it there again, so the page is where it was (run 18 on the
    /// Mac: brought to the middle, the page's head went under the bar).
    private var back: Keep?

    /// Where a tile's top is to lie (from the room's top) and how tall it
    /// is then: made an anchor only as the scroll view is moved, of the room
    /// it has by then (the tab bar steps away as a preview opens and comes
    /// back as it closes, and the room's height with it).
    struct Keep: Equatable {
        let id: String
        let top: CGFloat
        let height: CGFloat
        let serial: Int
    }

    /// Four columns on its side, two beside a preview and upright.
    func columns(onSide: Bool) -> Int { onSide && item == nil ? 4 : 2 }

    /// The tile whose picture is in the preview: marked as the one shown.
    func chosen(_ tile: ItemSummary) -> Bool { item?.id == tile.id }

    /// The other tiles step back while a work is previewed.
    func dimmed(_ tile: ItemSummary) -> Bool { item != nil && item?.id != tile.id }

    /// A tile tapped, lying at `frame` on the screen (nil: VoiceOver).
    func tap(_ tile: ItemSummary, thumb: ImageRef, picture: ImageRef?, frame: CGRect?) {
        if item?.id == tile.id {
            close()
            return
        }
        let opening = item == nil
        // Not animated: the grid is hidden while it is laid anew, and the
        // preview fades on its own (`QuickPreviewing`).
        item = tile
        self.thumb = thumb
        self.picture = picture
        // The grid is laid anew only as the preview opens: four columns become two.
        guard opening else { return }
        // The tile's top stays where it was, in its narrower column.
        let top = frame.map { $0.minY - room.top } ?? room.height / 2
        let height = frame?.height ?? 0
        let after = Self.narrower(height, from: frame?.width ?? Self.column)
        back = Keep(id: tile.id, top: top, height: height, serial: 0)
        GalleryLog.note("preview: \(tile.id) top \(top) height \(height) to \(after), room \(room.top) \(room.height)")
        settle(on: tile.id, top: top, height: after)
    }

    /// Back to the four columns, the page where it was when the preview opened.
    func close() {
        guard let id = item?.id else { return }
        item = nil
        let back = back ?? Keep(id: id, top: room.height / 2, height: 0, serial: 0)
        self.back = nil
        settle(on: back.id, top: back.top, height: back.height)
    }

    /// `ScrollViewProxy.scrollTo` lays the anchor's point of the view on
    /// the same point of the scroll view: the top of a view `height` tall
    /// lands at `top` (from the scroll view's top).
    /// Not kept within 0…1: a tile running below the screen's foot needs a
    /// point under it (run 21: held to the bottom edge, a tall tile rose
    /// 42 points and the page closed 62 off).
    fileprivate func anchor(of keep: Keep) -> UnitPoint {
        var free = room.height - keep.height
        if abs(free) < 1 { free = free < 0 ? -1 : 1 }
        let anchor = UnitPoint(x: 0.5, y: min(max(keep.top / free, -8), 8))
        GalleryLog.note("preview: \(keep.id) to \(keep.top) in room \(room.top) \(room.height), anchor \(anchor.y)")
        return anchor
    }

    /// A tile's height in a column of `column` points, from its height in
    /// one `width` wide: the picture to scale, its words about as they were.
    static func narrower(_ height: CGFloat, from width: CGFloat) -> CGFloat {
        let words: CGFloat = 48
        return max(height - words, 0) * column / max(width, 1) + words
    }

    /// Gone at once: the phone stood up.
    fileprivate func drop() {
        item = nil
        settling = false
        keep = nil
        back = nil
    }

    private func settle(on id: String, top: CGFloat, height: CGFloat) {
        settling = true
        serial += 1
        keep = Keep(id: id, top: top, height: height, serial: serial)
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
                .onScrollGeometryChange(for: QuickPreview.Seen.self) { geometry in
                    QuickPreview.Seen(height: geometry.containerSize.height, bottom: geometry.contentInsets.bottom)
                } action: { _, seen in
                    preview.seen = seen
                }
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
                    // Once the grid is laid out anew, and again once the tab
                    // bar has gone or come back (its room changes the
                    // room's height: run 26 on the Mac, the tile came 88
                    // points low with the one scroll). Hidden till then.
                    DispatchQueue.main.async {
                        guard preview.keep == keep else { return }
                        proxy.scrollTo(keep.id, anchor: preview.anchor(of: keep))
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + QuickPreview.barWay) {
                        guard preview.keep == keep else { return }
                        proxy.scrollTo(keep.id, anchor: preview.anchor(of: keep))
                        withAnimation(.easeOut(duration: 0.25)) { preview.settling = false }
                    }
                }
                .onChange(of: onSide) { _, onSide in
                    if !onSide { preview.drop() }
                }
                .navigationBarBackButtonHidden(preview.item != nil)
                // The work nearly the screen's height, nothing over its foot
                // (run 25 on the Mac: the tab bar lay in the middle of the
                // foot, over the picture); back closes the preview.
                .toolbarVisibility(onSide && preview.item != nil ? .hidden : .automatic, for: .tabBar)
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
        // Where the tile lies is read as it is tapped (the grid keeps it
        // there as it is laid anew), not followed while scrolling.
        overlay {
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        preview.tap(tile, thumb: thumb, picture: picture, frame: geo.frame(in: .global))
                    }
            }
        }
        .opacity(preview.dimmed(tile) ? 0.7 : 1)
        .accessibilityAddTraits(preview.chosen(tile) ? [.isButton, .isSelected] : .isButton)
        .accessibilityHint(Text(bound: "Pokazuje dzieło obok siatki"))
        .accessibilityAction { preview.tap(tile, thumb: thumb, picture: picture, frame: nil) }
    }
}

/// The work previewed, at the right of the grid: whole and as large as the
/// room allows, a standing one nearly the screen's height (Mateusz
/// 2026-12-03 15:00: "dzieło w podglądzie, prawie na całą wysokość"), in
/// the middle of it when it is lower. Its words beside it, under the
/// buttons' line and at least `wordsMin` wide, or under a wide one,
/// whichever leaves the picture larger. No buttons: a tap opens the card.
/// Laid out on the screen's whole height: the tab bar steps away while a
/// work is previewed on its side (`QuickPreviewing`).
struct QuickPreviewPane: View {
    let item: ItemSummary
    let thumb: ImageRef
    let picture: ImageRef?
    /// The words' height as last laid out, for the picture over them.
    @State private var wordsHeight: CGFloat = 110

    /// The words beside the picture are at least this wide (a name on one line).
    static let wordsMin: CGFloat = 150
    /// From the screen's top and foot to the picture: about the bars' own edges.
    static let margin: CGFloat = 16
    /// The words start under the buttons at the top right (their line ends
    /// about 68 points down on its side).
    static let wordsTop: CGFloat = 80
    /// The buttons at the top right reach this far in from the screen's
    /// right edge: a picture under its words keeps left of them.
    static let buttons: CGFloat = 150

    private struct Place {
        var picture: CGRect
        var words: CGRect
    }

    var body: some View {
        GeometryReader { geo in
            let place = layout(in: geo.frame(in: .global), insets: geo.safeAreaInsets)
            // Placed from the reader's own corner: within the safe area the
            // stack began 62 points in, and the picture lay that much right
            // of its place (run 26 on the Mac).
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
            .ignoresSafeArea()
        }
        // The screen's whole height; across, the safe area's insets as they
        // are (with all of them ignored the proxy reads none, and the picture
        // lay 62 points left, over the grid's room: run 25 on the Mac).
        .ignoresSafeArea(edges: .vertical)
    }

    /// The sketch's rule: beside if that leaves the picture larger, else
    /// under. In points of `frame` (the whole screen, or nearly), the
    /// grid's room at the left by the safe area's inset.
    private func layout(in frame: CGRect, insets: EdgeInsets) -> Place {
        let x0 = insets.leading + Theme.gutter + QuickPreview.gridWidth + QuickPreview.gap
        let x1 = frame.width - insets.trailing - Theme.gutter
        let width = max(x1 - x0, 60)
        let aspect = CGFloat(min(max(item.aspectRatio, 0.2), 5))
        // From the screen's top (if the frame does not reach it) to its
        // foot (the frame's, with the safe area ignored).
        let top = Self.margin - frame.minY
        let bottom = frame.height - Self.margin
        let tall = max(bottom - top, 120)
        let wordsTop = Self.wordsTop - frame.minY
        // Beside: in the middle of the height when lower than it.
        let besideWidth = max(min(width - 16 - Self.wordsMin, aspect * tall), 0)
        let besideHeight = besideWidth / aspect
        // Under: left of the buttons at the top right, the words below.
        let underRoom = min(x1, frame.width - insets.trailing - Self.buttons) - x0
        let underHeight = max(min(max(underRoom, 60) / aspect, tall - 14 - wordsHeight), 0)
        let underWidth = underHeight * aspect
        if besideWidth * besideHeight >= underWidth * underHeight {
            let y = top + (tall - besideHeight) / 2
            let wordsX = x0 + besideWidth + 16
            return Place(
                picture: CGRect(x: x0, y: y, width: besideWidth, height: besideHeight),
                words: CGRect(x: wordsX, y: max(y, wordsTop) + 2, width: max(x1 - wordsX, 60), height: 0)
            )
        }
        return Place(
            picture: CGRect(x: x0, y: top, width: underWidth, height: underHeight),
            words: CGRect(x: x0, y: top + underHeight + 14, width: width, height: 0)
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
