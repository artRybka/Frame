import SwiftUI

/// The grid of whole works (Mateusz 2026-12-11 20:49 UTC, sketch "Siatka
/// B"): three columns as wide as the grid's tiles (five on a phone on its
/// side, where three would be wider than most works are tall on it and an
/// upright work taller than the screen), each work whole in its own
/// shape, laid in whichever column is shortest so far. A work's place
/// never changes while the grid is laid: its shape is the one its summary
/// gives (`ItemSummary.aspectRatio`), not its picture's once it comes.
struct ColumnsLayout: Equatable {
    /// Where each cell's picture lies (its own shape), and the slot it has
    /// in its column (what a finger finds it by).
    let cells: [CGRect]
    let slots: [CGRect]
    /// The longest column's foot.
    let height: CGFloat
    /// From one column's side to the next one's.
    let column: CGFloat
    let count: Int

    /// Columns on a screen of this shape.
    static func columns(for area: CGSize) -> Int { area.width > area.height ? 5 : GridMetrics.columns }

    /// The tallest and the widest a slot is, to the column's width: a
    /// scroll or a frieze is drawn smaller in its slot, whole still.
    static let tallest: CGFloat = 2.2
    static let flattest: CGFloat = 0.5
    /// A place waiting for a work to come.
    static let waiting: CGFloat = 1.25
    /// Each tile's corners: the whole work's own on its page (`round`,
    /// `GalleryPage.wholeCorner`), as small as the tile is to the work on
    /// its page, so the two are one on the way between them.
    let corners: [CGFloat]

    init(
        aspects: [CGFloat], lead: Int, waiting: Int, metrics: GridMetrics, insets: EdgeInsets = EdgeInsets(),
        round: CGFloat = 8
    ) {
        let gap = GridMetrics.gap
        count = Self.columns(for: metrics.area)
        let width = max((metrics.area.width - 2 * GridMetrics.margin - gap * CGFloat(count - 1)) / CGFloat(count), 0)
        column = width + gap
        var feet = Array(repeating: CGFloat(0), count: count)
        var cells: [CGRect] = [], slots: [CGRect] = [], corners: [CGFloat] = []
        let all = lead + aspects.count + waiting
        cells.reserveCapacity(all)
        slots.reserveCapacity(all)
        for n in 0 ..< all {
            let at = n - lead
            let aspect = at >= 0 && at < aspects.count ? max(aspects[at], 0.05) : 1 / Self.waiting
            let tall = min(max(width / aspect, width * Self.flattest), width * Self.tallest)
            // The shortest column, the leftmost of equals.
            var c = 0
            for i in 1 ..< feet.count where feet[i] < feet[c] - 0.5 { c = i }
            let slot = CGRect(x: GridMetrics.margin + CGFloat(c) * column, y: feet[c], width: width, height: tall)
            feet[c] += tall + gap
            let fits = min(slot.width / aspect, slot.height) == slot.height
                ? CGSize(width: slot.height * aspect, height: slot.height)
                : CGSize(width: slot.width, height: slot.width / aspect)
            slots.append(slot)
            cells.append(CGRect(
                x: slot.midX - fits.width / 2, y: slot.midY - fits.height / 2, width: fits.width, height: fits.height
            ))
            let page = FramedPlace(picture: fits, box: metrics.area, insets: insets).size.width
            corners.append(page > 0 ? round * fits.width / page : round / 3)
        }
        self.cells = cells
        self.corners = corners
        self.slots = slots
        height = max((feet.max() ?? 0) - gap, 0)
    }

    func cell(_ n: Int) -> CGRect {
        guard !cells.isEmpty else { return .zero }
        return cells[min(max(n, 0), cells.count - 1)]
    }

    func corner(_ n: Int) -> CGFloat {
        guard !corners.isEmpty else { return 0 }
        return corners[min(max(n, 0), corners.count - 1)]
    }

    func index(at point: CGPoint) -> Int? {
        slots.firstIndex { $0.contains(point) }
    }

    /// The cells with any of their slot between `top` and `foot`.
    func shown(from top: CGFloat, to foot: CGFloat) -> [Int] {
        slots.indices.filter { slots[$0].maxY >= top && slots[$0].minY <= foot }
    }

    /// How many cells begin above `y`.
    func reached(_ y: CGFloat) -> Int {
        slots.reduce(0) { $0 + ($1.minY <= y ? 1 : 0) }
    }

    /// The cell whose slot is nearest `point`. The slots begin lower and
    /// lower as they are laid (each in the shortest column), so only the
    /// ones about the point are asked.
    func nearest(to point: CGPoint) -> Int? {
        guard !slots.isEmpty else { return nil }
        var low = 0, high = slots.count
        while low < high {
            let mid = (low + high) / 2
            if slots[mid].minY <= point.y { low = mid + 1 } else { high = mid }
        }
        var best: Int?, least = CGFloat.infinity
        for n in max(low - 6 * count, 0) ..< min(low + count, slots.count) {
            let slot = slots[n]
            let dx = max(slot.minX - point.x, 0, point.x - slot.maxX)
            let dy = max(slot.minY - point.y, 0, point.y - slot.maxY)
            let far = hypot(dx, dy)
            if far < least {
                least = far
                best = n
            }
        }
        return best
    }
}

/// Where the grid has each cell: the tiles of the screen's shape, or the
/// whole works' columns.
struct GridPlaces: Equatable {
    let metrics: GridMetrics
    let columns: ColumnsLayout?

    func cell(_ n: Int) -> CGRect { columns?.cell(n) ?? metrics.cell(n) }

    func index(at point: CGPoint) -> Int? {
        guard let columns else { return metrics.index(at: point) }
        return columns.index(at: point)
    }

    /// How tall the grid is with `cells` cells: of whole works, to the
    /// foot of the lowest of them (not of the places waiting after them).
    func height(of cells: Int) -> CGFloat {
        if let columns { return columns.slots.prefix(max(cells, 0)).reduce(0) { max($0, $1.maxY) } }
        return CGFloat((cells + GridMetrics.columns - 1) / GridMetrics.columns) * metrics.pitch
    }

    /// How many cells begin above `y`.
    func reached(_ y: CGFloat) -> Int {
        if let columns { return columns.reached(y) }
        return Int((y / max(metrics.pitch, 1)).rounded(.up)) * GridMetrics.columns
    }

    /// How many cells apart two are, as the eye goes.
    func apart(_ n: Int, _ m: Int) -> CGFloat {
        let columns = GridMetrics.columns
        guard self.columns != nil else {
            return hypot(CGFloat(n / columns - m / columns), CGFloat(n % columns - m % columns))
        }
        let a = cell(n), b = cell(m), step = max(self.columns?.column ?? metrics.pitch, 1)
        return hypot(a.midX - b.midX, a.midY - b.midY) / step
    }

    func corner(_ n: Int) -> CGFloat { columns?.corner(n) ?? metrics.corner }
}

/// Remembers the whole works' columns while what they are laid of stays.
@MainActor final class ColumnsKeep {
    private var key: [String] = []
    private var kept: ColumnsLayout?
    private var shapes: [String: CGFloat] = [:]

    /// A work cut anew: its shape is had again when the columns are next
    /// laid.
    func forget(_ id: String) {
        shapes[id] = nil
        key = []
    }

    /// The shape of each work: its thumbnail's where the grid's stock has
    /// it (the picture its page shows, cut as its page is), else what its
    /// summary says.
    func layout(
        _ works: ArraySlice<RemoteItem>, lead: Int, waiting: Int, metrics: GridMetrics, insets: EdgeInsets,
        stock: GridStock
    ) -> ColumnsLayout {
        let key = [
            "\(lead)", "\(waiting)", "\(works.count)", "\(metrics.area.width)", "\(metrics.area.height)",
            works.first?.id ?? "", works.last?.id ?? "",
        ]
        if let kept, key == self.key { return kept }
        // Once given, a work's shape stays: more works coming lay the
        // columns anew, and those already in them keep their places.
        let aspects = works.map { work -> CGFloat in
            if let kept = shapes[work.id] { return kept }
            var shape = CGFloat(work.summary.aspectRatio)
            if let size = stock.images[work.id]?.size, size.width > 0, size.height > 0 { shape = size.width / size.height }
            shapes[work.id] = shape
            return shape
        }
        if shapes.count > 2000 { shapes = [:] }
        let made = ColumnsLayout(
            aspects: aspects, lead: lead, waiting: waiting, metrics: metrics, insets: insets,
            round: GalleryPage.wholeCorner
        )
        self.key = key
        kept = made
        return made
    }
}

/// The ground under the whole works over the grid: all there while the
/// pages are up, going to black as the work draws back into its place in
/// the columns and rising from under it on the way out (sketches 7 and 8
/// of 2026-12-11).
struct FramedGroundShown: View {
    let ground: FramedGround
    let works: [RemoteItem]
    let camera: GalleryCamera
    let framed: Bool
    let grid: Bool
    let joke: JokeTurn
    let box: CGSize
    let insets: EdgeInsets

    var body: some View {
        FramedGroundLayer(ground: ground, works: works, joke: joke, box: box, insets: insets)
            .opacity(framed ? light : 0)
            .animation(.smooth(duration: GalleryPage.framedWay), value: framed)
    }

    private var light: CGFloat {
        guard grid else { return 1 }
        guard camera.on else { return 0 }
        let z = GalleryCamera.way(hero: camera.hero, screen: camera.screen, tile: camera.tile)
        return 1 - z
    }
}

/// Of whole works, the tiles about the work come out of the ground as it
/// draws back into its place and go into it on the way out: the page
/// round a whole work is its ground, not a screen that hides them, and
/// they lay beside the work, large, till the grid went (the probe's film
/// of 2026-12-11).
struct FramedNeighbour: ViewModifier {
    let camera: GalleryCamera
    let n: Int
    let on: Bool

    func body(content: Content) -> some View {
        content.opacity(seen)
    }

    private var seen: CGFloat {
        guard on, camera.on, let at = camera.cell, at != n else { return 1 }
        let z = GalleryCamera.way(hero: camera.hero, screen: camera.screen, tile: camera.tile)
        // Gone while the work is still well short of its page: at a third
        // of the way its tiles are nine tenths as large as the page.
        return min(max((z - 0.3) / 0.45, 0), 1)
    }
}

/// A whole work's caption on the way between its page and the grid: the
/// first to go as the work draws back, the last to come as it grows out
/// of its tile (sketch 7 of 2026-12-11), by how far the camera is and by
/// no clock, so a finger that stops half way leaves no caption riding on
/// the tiles.
struct CameraFade: ViewModifier {
    let camera: GalleryCamera?
    /// Without the camera: as the page says.
    let rest: CGFloat

    func body(content: Content) -> some View {
        content.opacity(seen)
    }

    private var seen: CGFloat {
        guard let camera, camera.on else { return rest }
        let z = GalleryCamera.way(hero: camera.hero, screen: camera.screen, tile: camera.tile)
        return min(max(1 - z / 0.25, 0), 1)
    }
}
