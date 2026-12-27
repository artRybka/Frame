import SwiftUI
import UIKit

/// "Następne" on Teraz: the pictures waiting for the frame in a row of
/// UIKit's own, so they are moved with a finger as the cards in Playlisty
/// are (`CardsGrid`; Mateusz 2026-12-17: "Dodaj też opcję przeciągania
/// miniatur kolejki w celu zamiany kolejności. Mechanizm jak w
/// porządkowaniu w zakładce Playlisty"): held, a picture lifts from its menu
/// into the finger, the others make room, and it is put down in the gap.
/// Each tile is SwiftUI (`UIHostingConfiguration`). The row reaches the
/// screen's edges (`Theme.gutter` either side), as the strip of SwiftUI
/// before it did with its clipping off.
struct QueueStrip: UIViewRepresentable {
    let ids: [String]
    /// A picture's size: the frame's shape (`StripTile.size`).
    let tile: CGSize
    let cells: [String: AnyView]
    /// Changes when what the tiles show does: only then they are drawn anew.
    let revision: Int
    let menus: [String: UIMenu]
    /// Off for a server that cannot put this frame's line in order.
    var movable = true
    let open: (String) -> Void
    /// The pictures in their new order, once one was let go.
    let arranged: ([String]) -> Void

    static let spacing: CGFloat = 14

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.minimumLineSpacing = Self.spacing
        layout.sectionInset = UIEdgeInsets(top: 4, left: Theme.gutter, bottom: 4, right: Theme.gutter)
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = .clear
        view.showsHorizontalScrollIndicator = false
        view.alwaysBounceVertical = false
        view.dragInteractionEnabled = true
        view.reorderingCadence = .fast
        view.delegate = context.coordinator
        view.dragDelegate = context.coordinator
        view.dropDelegate = context.coordinator
        context.coordinator.attach(view)
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        context.coordinator.strip = self
        context.coordinator.show(ids, revision: revision)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UICollectionView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        return CGSize(width: width, height: context.coordinator.tileHeight(cells, revision: revision) + 8)
    }

    @MainActor
    final class Coordinator: NSObject, UICollectionViewDelegateFlowLayout, UICollectionViewDragDelegate,
        UICollectionViewDropDelegate
    {
        var strip: QueueStrip?
        private weak var view: UICollectionView?
        private var source: UICollectionViewDiffableDataSource<Int, String>?
        private var drawn: Int?
        private var measured: (revision: Int, height: CGFloat)?
        /// A picture being put down: the row is not drawn anew until it
        /// lies in its place, then as Teraz has it by then.
        private var settling = false
        private var waiting: (ids: [String], revision: Int)?

        func attach(_ view: UICollectionView) {
            self.view = view
            let registration = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
                cell.backgroundConfiguration = .clear()
                cell.configurationUpdateHandler = { cell, _ in cell.backgroundConfiguration = .clear() }
                guard let content = self?.strip?.cells[id] else { return }
                // From the cell's top: a title on one line was put in the
                // middle of a cell as tall as the tallest tile, its picture
                // lower than the others' (Mateusz 2026-12-18: "Wyrównaj to
                // górnej linii").
                cell.contentConfiguration = UIHostingConfiguration {
                    content.frame(maxHeight: .infinity, alignment: .top)
                }
                    .margins(.all, 0)
                    .background { Color.clear }
            }
            source = UICollectionViewDiffableDataSource(collectionView: view) { view, index, id in
                view.dequeueConfiguredReusableCell(using: registration, for: index, item: id)
            }
            // The data source moves the picture itself where it was put
            // down: moved again by hand once UIKit had made room for it, the
            // neighbours went a place too far and came back (a third of a
            // second, either way).
            source?.reorderingHandlers.canReorderItem = { [weak self] id in
                self?.strip?.movable == true && self?.strip?.menus[id] != nil
            }
            source?.reorderingHandlers.didReorder = { [weak self] transaction in
                let ids = transaction.finalSnapshot.itemIdentifiers
                DispatchQueue.main.async { self?.strip?.arranged(ids) }
            }
        }

        /// The tallest tile (a title on two lines, the line under it).
        func tileHeight(_ cells: [String: AnyView], revision: Int) -> CGFloat {
            if let measured, measured.revision == revision { return measured.height }
            let tile = strip?.tile ?? StripTile.size(nil)
            let fit = CGSize(width: tile.width, height: CGFloat.greatestFiniteMagnitude)
            let height = cells.values.map { UIHostingController(rootView: $0).sizeThatFits(in: fit).height }.max()
                ?? tile.height
            let found = max(height, tile.height).rounded(.up)
            let changed = measured?.height != found
            measured = (revision, found)
            // Only a new height lays the row out again: done for every new
            // order, it moved the tiles while one was still being put down
            // (the neighbour jumped a place too far and back).
            if changed { view?.collectionViewLayout.invalidateLayout() }
            return found
        }

        /// The tiles as Teraz has them: moved ones go softly to their
        /// places, every one drawn anew when what it shows changed. Not
        /// while one is in the finger.
        func show(_ ids: [String], revision: Int) {
            guard let source, let view else { return }
            guard !view.hasActiveDrag, !view.hasActiveDrop, !settling else {
                waiting = (ids, revision)
                return
            }
            waiting = nil
            let shown = source.snapshot().itemIdentifiers
            guard shown != ids || drawn != revision else { return }
            var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
            snapshot.appendSections([0])
            snapshot.appendItems(ids)
            if drawn != revision { snapshot.reconfigureItems(ids.filter(shown.contains)) }
            drawn = revision
            let animate = !shown.isEmpty && shown != ids && view.window != nil
            source.apply(snapshot, animatingDifferences: animate)
        }

        func collectionView(
            _ view: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt index: IndexPath
        ) -> CGSize {
            let tile = strip?.tile ?? StripTile.size(nil)
            return CGSize(width: tile.width, height: measured?.height ?? tile.height)
        }

        // MARK: Tap and hold

        func collectionView(_ view: UICollectionView, didSelectItemAt index: IndexPath) {
            view.deselectItem(at: index, animated: false)
            guard let id = source?.itemIdentifier(for: index) else { return }
            strip?.open(id)
        }

        func collectionView(
            _ view: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint
        ) -> UIContextMenuConfiguration? {
            guard let index = indexPaths.first, let id = source?.itemIdentifier(for: index),
                  let menu = strip?.menus[id]
            else { return nil }
            return UIContextMenuConfiguration(identifier: id as NSString, previewProvider: nil) { _ in menu }
        }

        func collectionView(
            _ view: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
            highlightPreviewForItemAt index: IndexPath
        ) -> UITargetedPreview? {
            targeted(view, index)
        }

        func collectionView(
            _ view: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
            dismissalPreviewForItemAt index: IndexPath
        ) -> UITargetedPreview? {
            targeted(view, index)
        }

        /// The picture held, with its rounded corners (the title under it
        /// stays in the row).
        private func targeted(_ view: UICollectionView, _ index: IndexPath) -> UITargetedPreview? {
            guard let cell = view.cellForItem(at: index) else { return nil }
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = picture
            return UITargetedPreview(view: cell, parameters: parameters)
        }

        private var picture: UIBezierPath {
            UIBezierPath(
                roundedRect: CGRect(origin: .zero, size: strip?.tile ?? StripTile.size(nil)), cornerRadius: StripTile.radius
            )
        }

        // MARK: Moving a picture

        /// The picture put down lies in its place: the row as Teraz has it now.
        private func settled() {
            guard settling else { return }
            settling = false
            if let waiting { show(waiting.ids, revision: waiting.revision) }
        }

        func collectionView(
            _ view: UICollectionView, itemsForBeginning session: UIDragSession, at index: IndexPath
        ) -> [UIDragItem] {
            guard strip?.movable == true, let id = source?.itemIdentifier(for: index), strip?.menus[id] != nil
            else { return [] }
            let item = UIDragItem(itemProvider: NSItemProvider(object: id as NSString))
            item.localObject = id
            return [item]
        }

        func collectionView(
            _ view: UICollectionView, dragPreviewParametersForItemAt index: IndexPath
        ) -> UIDragPreviewParameters? {
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = picture
            return parameters
        }

        func collectionView(_ view: UICollectionView, dragSessionIsRestrictedToDraggingApplication session: UIDragSession) -> Bool {
            true
        }

        func collectionView(_ view: UICollectionView, canHandle session: UIDropSession) -> Bool {
            session.localDragSession != nil
        }

        func collectionView(
            _ view: UICollectionView, dropSessionDidUpdate session: UIDropSession,
            withDestinationIndexPath destination: IndexPath?
        ) -> UICollectionViewDropProposal {
            guard session.localDragSession != nil, destination != nil else {
                return UICollectionViewDropProposal(operation: .move, intent: .unspecified)
            }
            return UICollectionViewDropProposal(operation: .move, intent: .insertAtDestinationIndexPath)
        }

        func collectionView(
            _ view: UICollectionView, dropPreviewParametersForItemAt index: IndexPath
        ) -> UIDragPreviewParameters? {
            let parameters = UIDragPreviewParameters()
            parameters.backgroundColor = .clear
            parameters.visiblePath = picture
            return parameters
        }

        func collectionView(_ view: UICollectionView, performDropWith coordinator: UICollectionViewDropCoordinator) {
            // Where the picture is now: the data source may have moved it.
            guard let source, let dropped = coordinator.items.first,
                  let moving = dropped.dragItem.localObject as? String,
                  let from = source.indexPath(for: moving)
            else { return }
            let count = source.snapshot().numberOfItems
            let to = IndexPath(item: min(coordinator.destinationIndexPath?.item ?? from.item, max(count - 1, 0)), section: 0)
            var snapshot = source.snapshot()
            var moved = false
            // Already where it was put down when the data source moved it
            // (`reorderingHandlers`, `didReorder` tells Teraz): only put down.
            if to != from, let target = source.itemIdentifier(for: to), target != moving {
                if to.item > from.item {
                    snapshot.moveItem(moving, afterItem: target)
                } else {
                    snapshot.moveItem(moving, beforeItem: target)
                }
                source.apply(snapshot, animatingDifferences: false)
                moved = true
            }
            settling = true
            coordinator.drop(dropped.dragItem, toItemAt: to).addCompletion { [weak self] _ in
                MainActor.assumeIsolated { self?.settled() }
            }
            // Should the put-down's end never be told.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.settled() }
            guard moved else { return }
            let ids = snapshot.itemIdentifiers
            DispatchQueue.main.async { [weak self] in self?.strip?.arranged(ids) }
        }
    }
}

/// "Następne" of a frame, the main one or a further one alike (Mateusz
/// 2026-12-26: "kolejka następne jak przy ramce Samsung (menu kontekstowe i
/// przeciąganie w kolejce)"): its heading and the row of pictures waiting for
/// the frame, moved with a finger (`QueueStrip`). Held, a picture offers what
/// concerns the queue, the work's own options in "Dzieło" below them
/// (Mateusz 2026-12-17, variant A of the sketch: the menu "powinno nie tyle
/// dotyczyć dzieła, co kolejki na ramkę").
struct QueueRow: View {
    @Environment(AppModel.self) private var model
    let target: FrameTarget
    let items: [ItemSummary]
    var queued: Set<String> = []
    let open: (String) -> Void
    /// "Kadruj dla tej ramki" on the main frame; a further one's opens its
    /// own crop screen from the root (`AppModel.extraCrop`).
    var crop: ((ItemSummary) -> Void)?
    /// On a frame's card, on its darker ground (`frameShelf`).
    var onShelf = false

    /// The further frame whose line this is; nil: the main one's.
    private var extra: ExtraFrameView? {
        if case let .extra(id) = target { return model.extraFrame(id) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Następne", color: onShelf ? Theme.shelfInk : Theme.inkSoft)
            QueueStrip(
                ids: items.map(\.id), tile: tile, cells: cells, revision: revision, menus: menus,
                movable: !model.isGuest && extra?.arranges != false, open: open,
                arranged: { ids in Task { await arrange(ids) } }
            )
            // To the edges of the page, or of the frame's card (`frameShelf`).
            .padding(.horizontal, -Theme.gutter)
        }
    }

    private func arrange(_ ids: [String]) async {
        if let extra { await model.arrangeQueue(ids, on: extra) } else { await model.arrangeQueue(ids) }
    }

    private var cells: [String: AnyView] {
        let extra = extra
        var cells: [String: AnyView] = [:]
        for item in items {
            cells[item.id] = AnyView(
                // No "Następny w kolejce": "W kolejce" alike (Mateusz
                // 2026-12-18 22:15 UTC: "Bez dopisku »następny w kolejce«").
                StripTile(
                    item: item, tile: tile, queued: queued,
                    ref: extra.map { $0.tileRef(item.id) ?? .thumb(item.id) }, onShelf: onShelf
                )
                    // The card opened from here starts with this tile's
                    // (Polish) title.
                    .onAppear { ItemPeeks.remember(item, thumb: .thumb(item.id)) }
                    .environment(model)
            )
        }
        return cells
    }

    private var tile: CGSize { extra.map(StripTile.size) ?? StripTile.size(model.settings) }

    private var revision: Int {
        var hasher = Hasher()
        hasher.combine(items.map(\.id))
        // A preview drawn anew: its way on the frame, the frame's settings.
        hasher.combine(items.map(\.fit))
        if let extra {
            hasher.combine(extra.tiles)
            hasher.combine(extra.fits)
            hasher.combine(extra.frame)
        } else {
            hasher.combine(model.settings)
        }
        // The menus name the other frames.
        hasher.combine(model.frameTargets.map(model.frameName))
        hasher.combine(items.map(\.shownTitle))
        hasher.combine(queued)
        return hasher.finalize()
    }

    private var menus: [String: UIMenu] {
        var menus: [String: UIMenu] = [:]
        for (index, item) in items.enumerated() {
            menus[item.id] = menu(item, first: index == 0)
        }
        return menus
    }

    /// "Pokaż teraz na ramce", "Następny na ramce" (not on the first), the
    /// other frames, "Kadruj dla tej ramki", "Tryb wyświetlania", "Usuń z
    /// kolejki" (a playlist's picture too: it comes again with the
    /// playlist's next round), then "Dzieło": the heart, "Dodaj do
    /// playlisty" and "Szukaj podobnych" as in every grid (`WorkMenu`).
    /// A guest sends nothing to the frame: "Dzieło"'s options alone.
    private func menu(_ item: ItemSummary, first: Bool) -> UIMenu {
        var queue: [UIMenuElement] = []
        if !model.isGuest {
            let target = target, extra = extra
            let now = UIAction(title: "Pokaż teraz na ramce", image: UIImage(systemName: "play.rectangle")) { _ in
                Task { await model.show(itemID: item.id, on: target) }
            }
            // Such a frame cannot be woken from here.
            if let extra, !extra.isPushed { now.subtitle = "\(model.frameName(extra)) śpi, pokaże po obudzeniu".bound }
            queue.append(now)
            if !first {
                queue.append(UIAction(title: "Następny na ramce", image: UIImage(systemName: QueueButton.symbol)) { _ in
                    Task { await model.queueNext(itemID: item.id, on: target) }
                })
            }
            queue += FramesMenu.elements(itemID: item.id, except: target, model: model)
            if let extra {
                queue.append(UIAction(title: "Kadruj dla tej ramki", image: UIImage(systemName: "crop")) { _ in
                    CropScreen.present { model.extraCrop = ExtraCropAsk(frame: extra, item: item) }
                })
            } else if let crop {
                queue.append(UIAction(title: "Kadruj dla tej ramki", image: UIImage(systemName: "crop")) { _ in crop(item) })
            }
            if extra?.arranges != false { queue.append(fitMenu(item)) }
            let removal = UIAction(
                title: "Usuń z kolejki", image: UIImage(systemName: "minus.circle"), attributes: .destructive
            ) { _ in
                Task {
                    if let extra { await model.unqueue(itemID: item.id, on: extra) } else { await model.dequeue(itemID: item.id) }
                }
            }
            if !queued.contains(item.id) { removal.subtitle = "Z playlisty wróci w następnej rundzie".bound }
            // (An older server took only what was added from the app.)
            if extra?.arranges != false || queued.contains(item.id) { queue.append(removal) }
        }
        let work = workItems(item)
        if queue.isEmpty { return UIMenu(children: work) }
        let dzielo = UIMenu(title: "Dzieło", image: UIImage(systemName: "photo"), children: work)
        dzielo.subtitle = "Ulubione, playlista, podobne".bound
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: queue),
            UIMenu(options: .displayInline, children: [dzielo]),
        ])
    }

    /// "Tryb wyświetlania": the work's own way on the frame, or as the
    /// settings say (Mateusz 2026-12-18), the way chosen now ticked.
    private func fitMenu(_ item: ItemSummary) -> UIMenu {
        let extra = extra
        let settingsFit = extra?.settingsFit(item)
            ?? (item.kind == .photo ? model.settings?.photo.fit : model.settings?.art.fit) ?? "fit"
        let own = extra.map { $0.fits?[item.id] } ?? item.fit
        func choice(_ title: String, _ fit: String?) -> UIAction {
            UIAction(title: title, state: own == fit ? .on : .off) { _ in
                Task {
                    if let extra { await model.setFit(item, fit, on: extra) } else { await model.setFit(item, fit) }
                }
            }
        }
        let options = extra?.fitOptions(item) ?? FrameFit.options(for: item)
        let choices = [choice("Jak w ustawieniach (\(FrameFit.name(settingsFit)))", nil)]
            + options.map { choice(FrameFit.name($0), $0) }
        let menu = UIMenu(title: "Tryb wyświetlania", image: UIImage(systemName: "rectangle.3.group"), children: choices)
        menu.subtitle = FrameFit.name(own ?? settingsFit)
        return menu
    }

    private func workItems(_ item: ItemSummary) -> [UIMenuElement] {
        let on = model.liked(item)
        var items: [UIMenuElement] = [
            UIAction(
                title: on ? "Usuń z ulubionych" : "Dodaj do ulubionych",
                image: UIImage(systemName: on ? "heart.slash" : "heart")
            ) { _ in Task { await model.like(item, !on) } },
            UIAction(title: "Dodaj do playlisty", image: UIImage(systemName: "text.badge.plus")) { _ in
                model.playlistAsk = item.id
            },
        ]
        // Looks are made of museums' works and his own (`LooksLikeSection`).
        if item.kind == .artwork || item.isOwnWork {
            items.append(UIAction(title: "Szukaj podobnych", image: UIImage(systemName: "eye")) { _ in
                model.searchLike(item.id, title: item.shownTitle)
            })
        }
        return items
    }
}
