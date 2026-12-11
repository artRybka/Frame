import SwiftUI

/// The grid of whole works (Mateusz 2026-12-11 20:49 UTC, sketch "Siatka
/// B"): three columns as wide as the grid's tiles, each work whole in its
/// own shape, laid in whichever column is shortest so far. A work's place
/// never changes while the grid is laid: its shape is the one its summary
/// gives (`ItemSummary.aspectRatio`), not its picture's once it comes.
struct ColumnsLayout: Equatable {
    /// Where each cell's picture lies (its own shape), and the slot it has
    /// in its column (what a finger finds it by).
    let cells: [CGRect]
    let slots: [CGRect]
    /// The longest column's foot.
    let height: CGFloat
    let column: CGFloat

    /// The tallest and the widest a slot is, to the column's width: a
    /// scroll or a frieze is drawn smaller in its slot, whole still.
    static let tallest: CGFloat = 2.2
    static let flattest: CGFloat = 0.5
    /// A place waiting for a work to come.
    static let waiting: CGFloat = 1.25
    /// The tiles' corners: the whole work's own on its page
    /// (`GalleryPage.wholeCorner`), as small as the tile is.
    static let corner: CGFloat = 4

    init(aspects: [CGFloat], lead: Int, waiting: Int, metrics: GridMetrics) {
        let width = metrics.tile.width, gap = GridMetrics.gap
        column = width + gap
        var feet = Array(repeating: CGFloat(0), count: GridMetrics.columns)
        var cells: [CGRect] = [], slots: [CGRect] = []
        let count = lead + aspects.count + waiting
        cells.reserveCapacity(count)
        slots.reserveCapacity(count)
        for n in 0 ..< count {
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
        }
        self.cells = cells
        self.slots = slots
        height = max((feet.max() ?? 0) - gap, 0)
    }

    func cell(_ n: Int) -> CGRect {
        guard !cells.isEmpty else { return .zero }
        return cells[min(max(n, 0), cells.count - 1)]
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

    /// How tall the grid is with `cells` cells.
    func height(of cells: Int) -> CGFloat {
        if let columns { return columns.height }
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
        let a = cell(n), b = cell(m), step = max(metrics.tile.width + GridMetrics.gap, 1)
        return hypot(a.midX - b.midX, a.midY - b.midY) / step
    }

    var corner: CGFloat { columns == nil ? metrics.corner : ColumnsLayout.corner }
}

/// Remembers the whole works' columns while what they are laid of stays.
@MainActor final class ColumnsKeep {
    private var key: [String] = []
    private var kept: ColumnsLayout?

    func layout(_ works: ArraySlice<RemoteItem>, lead: Int, waiting: Int, metrics: GridMetrics) -> ColumnsLayout {
        let key = [
            "\(lead)", "\(waiting)", "\(works.count)", "\(metrics.tile.width)", works.first?.id ?? "", works.last?.id ?? "",
        ]
        if let kept, key == self.key { return kept }
        let made = ColumnsLayout(
            aspects: works.map { CGFloat($0.summary.aspectRatio) }, lead: lead, waiting: waiting, metrics: metrics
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

    var body: some View {
        FramedGroundLayer(ground: ground, works: works)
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
