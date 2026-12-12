import SwiftUI
import UIKit

/// Galeria's other view (Mateusz 2026-11-24 18:31: "przejście w siatkę z
/// pełnego ekranu niech będzie siatką miniatur"): the works as small
/// screens with the screen's corners, three to a row from edge to edge, the works seen above the
/// one shown and the works coming below it. A tap goes into that work.
///
/// Every tile lies where `GridMetrics` says, to the pixel, and only the
/// rows about the screen are there at all: the way between a page and its
/// tile is reckoned, not measured (10:48: "siatka nie może skakać i
/// przeskakiwać - musi być ułożona"). It is laid out for some rows above
/// the screen's top too (`GridMetrics.rowsAbove`).
struct GalleryGrid: View, Equatable {
    /// Empty cells before the first work: the work shown lies in the
    /// middle column.
    let lead: Int
    let works: [RemoteItem]
    let metrics: GridMetrics
    /// Whole works in columns (`ColumnsLayout`), or nil: the screen's tiles.
    let columns: ColumnsLayout?
    /// How far it is scrolled when it comes.
    let start: CGFloat
    /// The thumbnails fetched ahead, held here and not only in the loader's
    /// memory, where the full pictures pushed them out (14:06: "Zapas
    /// miniatur nie działa na siatce pełnego ekranu").
    let stock: GridStock
    let track: GridTrack
    /// The tiles about the work run in to it on the way (`Converge`).
    let camera: GalleryCamera
    /// Fingers spread on a tile: no scrolling meanwhile.
    let locked: Bool
    let pick: (RemoteItem) -> Void
    /// Asked for when the grid comes near its end: well ahead (10:48:
    /// "Musi to robić ze zdecydowanie większym zapasem").
    let more: () -> Void

    @State private var scroll = ScrollPosition(edge: .top)
    /// The row at the screen's top.
    @State private var row: Int
    /// Scrolled to `start`: shown from then on.
    @State private var set = false
    /// The row at the screen's middle (with the share of it gone by) and
    /// the pitch it was reckoned by: the phone turned, the same works stay
    /// on the screen, only laid the other way (Mateusz 2026-12-03 00:10:
    /// "przy obróceniu w siatce, siatka się przesuwa? Powinno być tak, że
    /// zostają te same dzieła, tylko obrócone"; kept in points, the grid
    /// on its side was some twice as far down its rows).
    @State private var middle: (row: CGFloat, pitch: CGFloat)?
    /// Of whole works, the work at the screen's middle and the share of
    /// its place gone by: the columns are laid anew when the phone turns
    /// (five on its side), and no row of the old ones says where a work
    /// lies in the new.
    @State private var held: (cell: Int, share: CGFloat)?

    /// Places past the last work come, while the next are on their way.
    static let waiting = 24
    /// How near the end more works are asked for.
    static let ahead = 80
    /// Room under the last row, for the tab bar.
    static let foot: CGFloat = 140

    init(
        lead: Int, works: [RemoteItem], metrics: GridMetrics, columns: ColumnsLayout? = nil, start: CGFloat,
        stock: GridStock, track: GridTrack,
        camera: GalleryCamera, locked: Bool, pick: @escaping (RemoteItem) -> Void, more: @escaping () -> Void
    ) {
        self.lead = lead
        self.works = works
        self.metrics = metrics
        self.columns = columns
        self.start = start
        self.stock = stock
        self.track = track
        self.camera = camera
        self.locked = locked
        self.pick = pick
        self.more = more
        _row = State(initialValue: Int(max(start, 0) / max(metrics.pitch, 1)))
    }

    /// The same grid: the same works with the same pictures, laid the
    /// same. What it calls back is the view's own, whichever copy.
    nonisolated static func == (a: GalleryGrid, b: GalleryGrid) -> Bool {
        guard a.lead == b.lead, a.metrics == b.metrics, a.columns == b.columns, a.start == b.start,
              a.locked == b.locked,
              a.stock === b.stock, a.track === b.track, a.camera === b.camera, a.works.count == b.works.count
        else { return false }
        return zip(a.works, b.works).allSatisfy { $0.id == $1.id && $0.item.pictureVersion == $1.item.pictureVersion }
    }

    private struct Cell: Identifiable {
        let id: String
        let n: Int
        let work: RemoteItem?
    }

    private var cells: Int { lead + works.count + Self.waiting }

    private var places: GridPlaces { GridPlaces(metrics: metrics, columns: columns) }

    /// The cells of the rows about the screen.
    /// The phone just turned, the grid not scrolled for it yet: where it
    /// is to be scrolled, so that the row at the middle stays there.
    private var turning: CGFloat? {
        guard let middle, middle.pitch != metrics.pitch, metrics.pitch > 0 else { return nil }
        return place(middle.row, pitch: metrics.pitch)
    }

    /// Where the grid is scrolled to have `row` at the middle, never past
    /// its foot (the last rows turned stay at the bottom, not lifted).
    private func place(_ row: CGFloat, pitch: CGFloat) -> CGFloat {
        let most = max(places.height(of: cells) + Self.foot - metrics.area.height, 0)
        if let columns, let held, columns.slots.indices.contains(held.cell) {
            let slot = columns.slots[held.cell]
            return min(max(slot.minY + held.share * slot.height - metrics.area.height / 2, 0), most)
        }
        return min(max(row * pitch - metrics.area.height / 2, 0), most)
    }

    private var shown: [Cell] {
        let columns = GridMetrics.columns
        // Turning: the rows about the place it goes to, laid at once.
        let row = turning.map { Int($0 / metrics.pitch) } ?? row
        let below = Int((metrics.area.height / max(metrics.pitch, 1)).rounded(.up)) + 1
        if let laid = self.columns {
            let pitch = metrics.pitch
            return laid.shown(
                from: CGFloat(row - GridMetrics.rowsAbove - 1) * pitch, to: CGFloat(row + below + 1) * pitch
            ).map(cell)
        }
        let first = max(row - GridMetrics.rowsAbove - 1, 0) * columns
        let last = min((row + below + 1) * columns, cells)
        guard first < last else { return [] }
        return (first ..< last).map(cell)
    }

    private func cell(_ n: Int) -> Cell {
        let at = n - lead
        if at >= 0, at < works.count { return Cell(id: works[at].id, n: n, work: works[at]) }
        return Cell(id: at < 0 ? "lead.\(n)" : "waiting.\(at - works.count)", n: n, work: nil)
    }

    var body: some View {
        let above = metrics.above
        let tall = places.height(of: cells)
        ScrollView {
            ZStack(alignment: .topLeading) {
                ForEach(shown) { cell in tile(cell) }
            }
            .frame(
                width: metrics.area.width, height: above + tall + Self.foot,
                alignment: .topLeading
            )
            // The phone turned: in the same layout as the new tiles, they
            // lie where the grid scrolled for them shows them (the scroll
            // comes a moment later, `onChange(of: metrics.pitch)`, and
            // takes this away). Laid at the scroll as it was, the grid went
            // one way with the turn and jumped back (Mateusz 2026-12-03
            // 00:40: "Obrót ekranu gdy pokazana jest siatka skacze").
            .offset(y: turning.map { track.offset - $0 } ?? 0)
        }
        .scrollPosition($scroll)
        .scrollIndicators(.hidden)
        .scrollDisabled(locked)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
            track.offset = y
            // Not while the phone turns: the offset of the old rows,
            // or the old one cut short by the new grid's height.
            if middle == nil || middle?.pitch == metrics.pitch, metrics.pitch > 0 {
                middle = ((y + metrics.area.height / 2) / metrics.pitch, metrics.pitch)
                let at = CGPoint(x: metrics.area.width / 2, y: y + metrics.area.height / 2)
                if let columns, let n = columns.nearest(to: at) {
                    let slot = columns.slots[n]
                    held = (n, (at.y - slot.minY) / max(slot.height, 1))
                } else {
                    held = nil
                }
            }
            if !set, abs(y - start) < 1 {
                set = true
                track.ready = true
            }
        }
        .onScrollGeometryChange(for: Int.self) { Int(max($0.contentOffset.y, 0) / max(metrics.pitch, 1)) } action: { _, now in
            row = now
            if places.reached(CGFloat(now + 6) * metrics.pitch) >= lead + works.count - Self.ahead { more() }
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height - $0.containerSize.height } action: { _, most in
            track.most = max(most, 0)
        }
        // A finger on the grid: the flow from the swipe stops.
        .onScrollPhaseChange { _, phase in
            if phase == .interacting { track.touched?() }
        }
        .onAppear {
            track.scroll = { y in scroll.scrollTo(y: y) }
            var quiet = Transaction(animation: nil)
            quiet.disablesAnimations = true
            withTransaction(quiet) { scroll.scrollTo(y: start) }
            if start < 1 {
                set = true
                track.ready = true
            }
            if works.count < Self.ahead { more() }
        }
        .onDisappear { track.scroll = nil }
        .onChange(of: metrics.pitch) { _, pitch in
            guard let middle, middle.pitch != pitch, pitch > 0 else { return }
            let y = place(middle.row, pitch: pitch)
            var quiet = Transaction(animation: nil)
            quiet.disablesAnimations = true
            withTransaction(quiet) { scroll.scrollTo(y: y) }
            self.middle = (middle.row, pitch)
            let at = (columns == nil ? nil : held.map { $0.cell - lead }) ?? Int(middle.row) * GridMetrics.columns + 1 - lead
            let there = works.indices.contains(at) ? works[at].id : "-"
            GalleryLog.note(
                "grid turned: row \(String(format: "%.2f", middle.row)) at the middle (\(there)), scrolled to \(Int(y)), "
                    + "pitch \(Int(pitch)), lead \(lead), first \(works.first?.id ?? "-")"
            )
        }
        .task {
            // Shown whatever comes of the scroll to `start`.
            try? await Task.sleep(for: .milliseconds(300))
            guard !set else { return }
            GalleryLog.note("grid never reached \(Int(start)), at \(Int(track.offset))")
            set = true
            track.ready = true
        }
        .opacity(set ? 1 : 0)
        // Laid out for the rows above the screen's top as well.
        .padding(.top, -above)
    }

    /// A small screen, cut as the page cuts it; past the last work, a
    /// place in the last works' colours, not the black (14:32:
    /// "placeholdery w kolorze kolejnych miniatur").
    @ViewBuilder
    private func tile(_ cell: Cell) -> some View {
        let rect = places.cell(cell.n), corner = places.corner(cell.n)
        Group {
            if let work = cell.work {
                Button {
                    track.touched?()
                    pick(work)
                } label: {
                    GridPicture(work: work, stock: stock, whole: columns != nil)
                        .frame(width: rect.width, height: rect.height)
                        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(work.item.displayTitle)
            } else if cell.n >= lead {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(waitingColour(cell.n).gradient)
            } else {
                Color.clear
            }
        }
        .frame(width: rect.width, height: rect.height)
        .modifier(Converge(camera: camera, n: cell.n, places: places))
        .modifier(FramedNeighbour(camera: camera, n: cell.n, on: columns != nil))
        .offset(x: rect.minX, y: metrics.above + rect.minY)
    }

    private func waitingColour(_ index: Int) -> Color {
        let colours = works.suffix(12).flatMap { $0.item.colors.prefix(2) }.compactMap { Color(hexString: $0.hex) }
        guard !colours.isEmpty else { return Theme.mat.opacity(0.55) }
        return colours[(index * 7) % colours.count].opacity(0.55)
    }
}

/// A work's thumbnail in the grid: from the stock at once when it was
/// fetched ahead, else fetched now and kept there. Cut about the point its
/// page is cut about and a little closer, as the page starts (`Fill`,
/// `GalleryView.closer`): the tile is its page, small.
private struct GridPicture: View {
    @Environment(AppModel.self) private var model
    let work: RemoteItem
    let stock: GridStock
    /// The whole work in its own shape: never cut, nor drawn closer.
    let whole: Bool
    @State private var image: UIImage?
    @State private var focus: Aim

    init(work: RemoteItem, stock: GridStock, whole: Bool = false) {
        self.work = work
        self.stock = stock
        self.whole = whole
        _image = State(initialValue: stock.images[work.id])
        _focus = State(initialValue: stock.focus[work.id] ?? .center)
    }

    var body: some View {
        ZStack {
            // Whole, the picture lies on nothing: of another shape than its
            // place, never cut, the black about it.
            Rectangle().fill(work.summary.placeholderColor.gradient)
                .opacity(whole && image != nil ? 0 : 1)
            if let image, whole {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .transition(.opacity)
            } else if let image {
                GeometryReader { geo in
                    let layout = Fill(picture: image.size, box: geo.size, focus: focus.on(geo.size))
                    ZStack {
                        Image(uiImage: image)
                            .resizable()
                            .frame(width: layout.size.width, height: layout.size.height)
                            .offset(layout.offset)
                    }
                    .scaleEffect(GalleryView.closer, anchor: layout.anchor)
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .transition(.opacity)
            }
        }
        .task(id: "\(work.id)|\(work.item.pictureVersion)") {
            // The stock's, where it has one: fetched ahead, or again since
            // the work was cut down (its own address then, `thumb(of:)`).
            if let kept = stock.images[work.id] {
                if image !== kept {
                    focus = stock.focus[work.id] ?? focus
                    withAnimation(.easeOut(duration: 0.2)) { image = kept }
                }
                return
            }
            guard let request = GalleryView.thumb(of: work.item, model.backend) else { return }
            let made = stock.made[work.id] ?? 0
            // Asked again when it does not come: a tile left empty stayed
            // so for as long as it was on the screen.
            var loaded: UIImage?
            let asked = ContinuousClock.now
            for attempt in 0 ..< 3 where loaded == nil && !Task.isCancelled {
                if attempt > 0 { try? await Task.sleep(for: .seconds(Double(attempt) * 1.5)) }
                do {
                    // Before the stock fetched ahead: a tile on the screen
                    // waited in its line, seconds after a sweep.
                    loaded = try await ImageLoader.shared.image(
                        for: request, maxPixel: GalleryView.gridPixel, priority: .high
                    )
                } catch {
                    if !Task.isCancelled { GalleryLog.note("tile \(work.id): no picture, \(error)") }
                }
            }
            guard let got = loaded, !Task.isCancelled else { return }
            let waited = (ContinuousClock.now - asked) / .seconds(1)
            if waited > 2 { GalleryLog.note("tile \(work.id): its picture after \(Int(waited)) s") }
            let found = await SubjectFocus.shared.aim(in: got, key: ImageLoader.pictureKey(request))
            guard !Task.isCancelled, stock.made[work.id] ?? 0 == made else { return }
            // Its page's, where that found one first: the two are one picture.
            let point = stock.focus[work.id] ?? found
            stock.images[work.id] = got
            stock.focus[work.id] = point
            focus = point
            withAnimation(.easeOut(duration: 0.2)) { image = got }
        }
    }
}

/// The grid's thumbnails, fetched ahead.
@MainActor final class GridStock {
    var images: [String: UIImage] = [:]
    /// The point each is cut about, as its page cuts it.
    var focus: [String: Aim] = [:]
    /// The times each work's picture became another (`drop`): a thumbnail
    /// asked for before is not kept when it comes.
    var made: [String: Int] = [:]

    /// The work has another picture (cut down to the work): what was kept
    /// of the old one goes.
    func drop(_ id: String) {
        images[id] = nil
        focus[id] = nil
        made[id, default: 0] += 1
    }

    /// Only these kept: the works about the one shown.
    func keep(_ ids: Set<String>) {
        images = images.filter { ids.contains($0.key) }
        focus = focus.filter { ids.contains($0.key) }
    }
}

/// How far the grid is scrolled and can be, and the way to scroll it:
/// kept beside it without drawing anything again.
@MainActor final class GridTrack {
    var offset: CGFloat = 0
    var most: CGFloat = .infinity
    /// It lies where it was to come.
    var ready = false
    var scroll: ((CGFloat) -> Void)?
    /// A finger on it.
    var touched: (() -> Void)?
}
