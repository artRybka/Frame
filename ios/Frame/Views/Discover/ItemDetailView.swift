import SwiftUI
import UniformTypeIdentifiers

/// One picture: original vs. how it will look on the e-paper, its story,
/// palette, and actions (show now, queue next, favourite, add to playlist,
/// save to Photos).
/// Tapping (or holding) the original opens it on the whole screen; tapping
/// (or holding) the preview on "Na ramce" grows it into cropping.
struct ItemDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openStudy) private var openStudy
    @Environment(\.displayScale) private var displayScale
    @Environment(\.dismiss) private var dismiss
    let itemID: String
    @State private var item: Item?
    /// The work fresh from the server: its photograph is looked at by the
    /// phone's model at once, not after the card's texts.
    @State private var fresh: String?
    /// The work as the phone cut it from the picture on the screen, shown
    /// at once (Mateusz 2026-11-25: „niejednokrotnie mija kilka czy
    /// kilkanaście sekund zanim dzieło się wykadruje”) and kept: the
    /// server's cut picture is the same picture, never downloaded for the
    /// card (06:30 UTC: „na chwilę wraca do poprzedniej postaci”).
    @State private var cutNow: (id: String, image: UIImage)?
    @State private var view = ViewMode.original
    /// "W ramie" (`FrameToggle`, Mateusz 2026-11-17): the framed
    /// photograph is laid over the work…
    @State private var inFrame = false
    /// …the picture's box has its shape…
    @State private var wide = false
    /// …and the camera has pulled back from the work to it (0…1, `WorkInFrame`).
    @State private var pull: CGFloat = 0
    @State private var showingPlaylists = false
    /// "Szukaj lepszej kopii": the sheet of the picture's copies elsewhere.
    @State private var findingCopies = false
    /// "Namaluj…": the sheet of works to paint the photo after.
    @State private var paintingPhoto = false
    /// The work the photo is being painted after now ("Namaluj": painted
    /// behind the card, shown in "Wersje" while it is).
    @State private var paintingAfter: ItemSummary?
    /// The picture shown now as its source gave it (width, height), once
    /// the server has told.
    @State private var pictureSize: (Int, Int)?
    /// The picture's long side when it is small for the frame (`LowRes`),
    /// 0 when it is not, as the server told it once the card opened or a
    /// copy was picked; nil, the tile's word for it until then.
    @State private var lowKnown: Int?
    /// The server's `restoreSide` (`sharpen`): offered under 1800 px.
    @State private var restoreKnown: Int?
    /// "Popraw kadr" on the whole screen (also a tap on "Pełny kadr").
    @State private var correctingCut = false
    /// The cut asked of the server (the print's edge: some seconds).
    @State private var orderingPro = false
    /// Ordered of "Restauracja PRO" from this card (the server's
    /// `restoringPro` comes only with the card's own fetch).
    @State private var proOrdered = false
    /// What "…" offers as it was opened, held while it is open: what the
    /// server tells meanwhile (the colours' correction, how small the
    /// picture is) no longer adds entries under his finger (Mateusz
    /// 2026-11-26: „po otwarciu menu pozycje przeskakują/dodają się”).
    @State private var menuHeld: MenuOffer?
    /// A work of his own: "Edytuj opis", "Zrób zdjęcie ponownie", "Usuń z katalogu".
    @State private var editingOwn = false
    @State private var retakingOwn = false
    @State private var deletingOwn = false
    @State private var draft = FramingDraft()
    /// Crops saved here: the preview asks for them by name, as the one
    /// cached from before shows the old crop.
    @State private var applied: FramingCrops?
    /// The preview last loaded: cropping waits for it, so a half-loaded
    /// preview never opens.
    @State private var loadedPreview: ImageRef?
    @State private var saving = false
    @State private var opened: Opened?
    /// Cropping's frame has left the preview (`CropScreen.onOpen`): only
    /// then is the preview hidden under it.
    @State private var cropAway = false
    /// Where the "Na ramce" preview is on the screen, for cropping to fly from.
    @State private var cropHome: CGRect?
    /// Held open, the preview had grown a touch: the frame starts that size.
    @State private var cropGrow: CGFloat = 1
    @State private var savingPhoto = false
    /// Polish title and texts, once the server has them ("Polskie tytuły i
    /// opisy" in the settings); the museum's own while they are written.
    /// Ones already seen (on "Teraz", on a visit before) are there from the
    /// first frame, so nothing is swapped.
    @State private var polish: PolishText?
    @State private var polishWaiting = false
    /// The work the server last answered for about its Polish texts, and
    /// whether that wait is over: until then "O dziele" of a work with no
    /// text of its own shows the curator writing, and "Przygotuj studium
    /// dzieła" waits for the note (Mateusz 2026-11-26: „guzik … musi pojawić
    /// się dopiero gdy opis jest już gotowy”).
    @State private var polishHeard: String?
    @State private var polishSettled: String?
    /// The note came while the card was typing (`CuratorWriting`): it is
    /// typed in before it is shown as text, and the study waits for it.
    @State private var typingNote: String?
    /// The Polish title, written ahead of the texts: on the card while
    /// "O dziele" is still being translated.
    @State private var earlyTitle: String?
    /// The tile it was opened from showed a Polish title: the card waits the
    /// moment the Polish texts take, rather than show the museum's first.
    @State private var holding = false
    @State private var showOriginal = false
    /// The title held once: the museum's own shows until held again ("Tytuł w oryginale").
    @State private var peeking = false
    /// The picture the whole-screen viewer grows out of.
    @Namespace private var zoomSpace
    /// What the model saw in the picture (keywords), once it has looked,
    /// with the museum's labels in Polish.
    @State private var seen: [String] = []
    @State private var labels: SeenView?
    /// The server has answered for good (or could not): the museum's own
    /// words may show as they are.
    @State private var seenDone = false
    /// The item the server was asked about, out of turn, as the card opened.
    @State private var described: String?
    /// "Pokaż na ramce" until the picture reached the frame (as on "Teraz").
    @State private var sending = false
    /// How the last sending ended, for a moment on the button.
    @State private var sent: Sent?
    @State private var taps = 0
    @State private var queueTaps = 0
    @State private var loadFailed = false
    /// The work's study as the card found it ("Przygotuj studium dzieła");
    /// the model's, while one is followed, wins.
    @State private var study: StudyView?
    @State private var studyTaps = 0
    /// How far the page is scrolled, for the glow at the top.
    @State private var scrolled: CGFloat = 0
    /// On its side (Galeria turned): two columns, the work at the left,
    /// staying where it is while the rest scrolls at the right (Mateusz
    /// 2026-12-03 00:10: "na pewno trzeba dorobić kartę w 2 kolumnach").
    @State private var laid = CardSides.now
    /// The title's column, for a long title on its side (`titleBlock`).
    @State private var titleWidth: CGFloat = 0
    /// On its side: the title wants more than three lines at its own size
    /// (`TitleFits`).
    @State private var titleOver = false
    /// A long title on its side, tapped: whole.
    @State private var titleWhole = false
    @Environment(\.verticalSizeClass) private var vertical
    /// Two columns on its side by the phone's turn (the size class), not by
    /// the scroll's own shape: the study, laid out so, stayed in two
    /// columns turned upright and the app never came back from the turn
    /// (Mateusz 2026-12-04 07:04, 0x8BADF00D; run 52 on the Mac).
    private var sides: CardSides {
        var sides = laid
        sides.on = LaunchRoute.cardSidesByShape ? laid.on : vertical == .compact
        if !sides.on { sides.down = 0 }
        return sides
    }
    /// The work's fragments, or its whole work's on a fragment's card
    /// (`FragmentStrip`); nil until asked, none for most works.
    @State private var fragments: FragmentsView?
    /// The work's details, or the whole work on a detail's card
    /// (`DetailStrip`); nil until asked, none for most works.
    @State private var details: DetailsView?
    /// Whether the work may be shown cleaned ("Korekta barw",
    /// `ColourRecovery`), once the server has read its picture; nil: not
    /// offered (or shown cleaned already).
    @State private var recovery: RecoveryView?
    /// The server makes the picture again, cleaned or as it came.
    @State private var cleaning = false
    /// The menu's other picture, made on the phone before the entry is
    /// touched (`prepareSwitch`), for `switchKey`.
    @State private var prepared: (key: String, picture: UIImage)?
    /// The menu's switch is shown already (made on the phone): no badge
    /// over it while the server makes its own.
    @State private var switchedOnPhone = false
    /// Asks again for the colours the server measures on a switched
    /// picture after it has answered (`followColours`).
    @State private var coloursFollow: Task<Void, Never>?

    enum Sent { case done, failed }

    /// What a tap on the picture opened on the whole screen.
    enum Opened: String, Identifiable {
        case original, crop
        var id: String { rawValue }
    }

    enum ViewMode: String, CaseIterable {
        case original = "Oryginał"
        case frame = "Na ramce"
    }

    /// Opened from Galeria: how the card takes the work from there
    /// (`CardArrival`); nil from anywhere else.
    @State private var arrival: CardArrival.Pending?
    @State private var arrived = true
    /// Where the work lies on the card, for its way there.
    @State private var arrivalHome: CGRect?
    @State private var arrivalStarted = false
    /// When the work set off for its place here.
    @State private var arrivedAt: ContinuousClock.Instant?
    /// Going back to Galeria (`leaveToGallery`).
    @State private var leavingCard = false
    /// Drawn down from its top, back to the whole work it came from
    /// (`CardLeave`); nil where it did not come from one.
    @State private var leave: CardLeave?
    /// The colours of the work's edges glowing out behind it, as behind the
    /// whole work in Galeria (Mateusz 2026-11-24 07:36: "zastosuj to samo
    /// tło „łuny” za dziełem").
    @State private var edgeGlow: UIImage?
    /// Coming from the work held in Galeria: the glow that filled the
    /// screen there, behind the work on its way, fading as it arrives.
    @State private var farGlow: UIImage?
    @Environment(\.colorScheme) private var scheme

    /// Not in a sheet, whose list under the card has no side of its own.
    @Environment(\.cardTurns) private var cardTurns

    init(itemID: String) {
        self.itemID = itemID
        let arrival = CardArrival.pending[itemID]
        _arrival = State(initialValue: arrival)
        _arrived = State(initialValue: arrival == nil)
        _leave = State(initialValue: arrival?.rest != nil && arrival?.back != nil ? CardLeave() : nil)
        _edgeGlow = State(initialValue: Glow.kept[itemID])
        _farGlow = State(initialValue: arrival?.from != nil ? Glow.wide[itemID] : nil)
        let known = ItemPeeks.polish[itemID]
        _item = State(initialValue: ItemPeeks.cards[itemID])
        _polish = State(initialValue: known)
        _holding = State(initialValue: known == nil && ItemPeeks.tiles[itemID]?.summary.titlePl != nil)
        _fragments = State(initialValue: Fragments.cached(itemID))
        _details = State(initialValue: Details.cached(itemID))
    }

    /// The work's card, rather than its placeholder.
    private var showsCard: Bool { item != nil && !holding }

    /// The colours glowing at the top: the tile's from the first frame (its
    /// thumbnail's when it knew none), so the glow does not come in only
    /// once the work is here (a blink at the top of the page).
    private var glow: [ColorSwatch] {
        if let colors = item?.colors, !colors.isEmpty { return colors }
        let tile = ItemPeeks.tiles[itemID]
        if let colors = tile?.summary.colors, !colors.isEmpty { return colors }
        return PageGlow.colours(of: tile?.thumb ?? .thumb(itemID), backend: model.backend)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                // One over the other while the work fades in over its placeholder.
                ZStack(alignment: .top) {
                    if let item, !holding {
                        loaded(item)
                            .transition(.opacity)
                    } else {
                        loading
                            .transition(.opacity)
                    }
                }
                // Full width from the first frame, also before the work is here:
                // a lone spinner made the page (and its paper) a narrow strip.
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.easeOut(duration: 0.3), value: showsCard)
            }
            .modifier(CardScroll(lift: $scrolled, sides: $laid, covered: correctingCut || retakingOwn, leave: leave) { letGoDrawnDown() })
            .task {
                // CI screenshots: "Podobne wyglądem" at the card's end, once
                // the card and the row are in (whatever the Polish texts do).
                guard LaunchRoute.screen == "detail", LaunchRoute.scroll == "looks" else { return }
                for _ in 0 ..< 8 {
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation(nil) { proxy.scrollTo("looks", anchor: .bottom) }
                }
            }
            .onChange(of: polish) {
                // CI screenshots
                guard LaunchRoute.screen == "detail", let scroll = LaunchRoute.scroll, ["about", "palette", "title", "picture", "looks", "way"].contains(scroll), polish != nil else { return }
                Task {
                    let anchor: UnitPoint = ["palette", "picture"].contains(scroll) ? .center : ["looks", "way"].contains(scroll) ? .bottom : .top
                    // ("looks": the row comes in after its own answer, at the
                    // card's end: scrolled again until it is there)
                    for _ in 0 ..< (["looks", "way"].contains(scroll) ? 6 : 1) {
                        try? await Task.sleep(for: .seconds(1))
                        withAnimation(nil) { proxy.scrollTo(scroll, anchor: anchor) }
                    }
                }
            }
        }
        .overlay(alignment: .top) {
            // "Zrób zdjęcie ponownie": the way there closed at once, the
            // server is still cutting the new photograph (AppModel.retakeOwnWork).
            if model.ownRetaking.contains(itemID) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Zapisuję nowe zdjęcie…")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.ink)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .glassEffect()
                .padding(.top, 8)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.easeOut(duration: 0.25), value: model.ownRetaking.contains(itemID))
        .onChange(of: model.ownRetaken[itemID]) { _, kept in
            guard let kept else { return }
            withAnimation(.easeInOut(duration: 0.4)) { item = kept }
        }
        .background {
            // Galeria's ground, giving way to the paper as the card comes.
            if let arrival {
                arrival.ground
                    .ignoresSafeArea()
                    .modifier(BroughtBack(leave: leave, shown: !arrived))
                    .allowsHitTesting(false)
            }
        }
        .paperPage(glow: edgeGlow == nil ? glow : [], lift: scrolled)
        // From Galeria the way back is the way in turned round: its own
        // back button, and the swipe from the left edge.
        .modifier(GalleryWayBack(on: arrival?.back != nil) { leaveToGallery() })
        .onAppear {
            if CardArrival.pending[itemID] != nil { GalleryLog.note("card: appeared") }
            CardArrival.pending[itemID] = nil
            if cardTurns { Turning.cardsUp += 1 }
        }
        .onDisappear { if cardTurns { Turning.cardsUp = max(Turning.cardsUp - 1, 0) } }
        .task(id: itemID) { await makeEdgeGlow() }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { cardToolbar }
        // On its side no tab bar: folded at the lower left, the work as
        // tall as the screen (variant D, Mateusz 2026-12-04 15:08).
        .foldsTabs(cardTurns)
        .task(id: itemID) { await load() }
        .task(id: item?.fragmentsID ?? itemID) { await loadFragments() }
        .task(id: itemID) { await loadDetails() }
        .task(id: described) { await loadSeen() }
        .task(id: described) { await sharpen() }
        .task(id: fresh) { await checkCut() }
        .task(id: item?.framed == nil ? "" : (item?.pictureVersion ?? "")) { await warmFramed() }
        .onChange(of: view) { _, mode in if mode == .frame { leaveFrame() } }
        .onChange(of: item?.framed) { _, look in if look == nil { leaveFrame() } }
        .fullScreenCover(isPresented: $correctingCut) {
            if let item {
                CutEditor(item: item) { update in await setCut(update) }
            }
        }
        .sheet(isPresented: $editingOwn) {
            if let item {
                OwnDescriptionSheet(item: item) { updated in
                    withAnimation(.easeOut(duration: 0.3)) { self.item = updated }
                }
            }
        }
        .fullScreenCover(isPresented: $retakingOwn) {
            if let item {
                OwnWorkFlow(mode: .retake(item)) { updated in cutChanged(updated) }
            }
        }
        .task(id: described) { await findHolder() }
        .task(id: described) { await findMedium() }
        .task(id: recoveryKey) { await findRecovery() }
        .task(id: switchKey) { await prepareSwitch() }
        .task(id: view == .frame ? draftKey : "") { await loadFraming() }
        .onChange(of: item) { _, item in
            if let item { ItemPeeks.keep(item) }
        }
        .onAppear { model.topCard = itemID }
        .onDisappear {
            if model.topCard == itemID { model.topCard = nil }
        }
        .onChange(of: model.studyOnCard) { _, id in
            // "Studium dzieła gotowe" tapped while this card is on top.
            guard id == itemID else { return }
            model.studyOnCard = nil
            showStudy()
        }
        .sheet(isPresented: $showingPlaylists) {
            if let item { AddToPlaylistSheet(item: item, beforeAdding: saveCrop) }
        }
        .task(id: item?.id) { await openSheetForScreenshot() }
        .sheet(isPresented: $findingCopies) {
            if let item { CopiesSheet(item: item) { copyPicked($0) } }
        }
        .sheet(isPresented: $paintingPhoto) {
            if let item { PaintSheet(item: item) { paint(after: $0) } }
        }
    }

    // MARK: Fragments

    /// Those of the picture shown: a Commons copy picked for the work
    /// brings its tile set.
    private func loadFragments() async {
        let id = item?.fragmentsID ?? itemID
        let found: FragmentsView?
        if let item {
            found = await Fragments.load(shownWith: item, backend: model.backend)
        } else {
            found = await Fragments.load(itemID, backend: model.backend)
        }
        guard (item?.fragmentsID ?? itemID) == id else { return }
        withAnimation(.easeOut(duration: 0.25)) { fragments = found }
    }

    /// Under the colours: for a scroll the way to see it sharp. On a
    /// fragment's card, the whole work first, then its fragments with this
    /// one outlined.
    private func fragmentsSection(_ item: Item, _ view: FragmentsView) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let whole = view.whole { WholeWorkLink(whole: whole) }
            HStack(alignment: .firstTextBaseline) {
                Eyebrow("Fragmenty")
                Spacer()
                Text(bound: item.isFragment ? "\(item.part ?? 0) z \(view.fragments.count)" : "\(view.fragments.count) · przesuń")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
            .padding(.top, view.whole == nil ? 0 : 6)
            FragmentStrip(fragments: view.fragments, current: item.isFragment ? item.id : nil)
        }
    }

    // MARK: Details

    private func loadDetails() async {
        let id = itemID
        let found = await Details.load(id, backend: model.backend)
        guard found != details else { return }
        withAnimation(.easeOut(duration: 0.25)) { details = found }
    }

    /// Details of the work, after its fragments: on a detail's card, the
    /// whole work first.
    private func detailsSection(_ view: DetailsView) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let whole = view.whole { WholeWorkLink(whole: whole) }
            if !view.details.isEmpty {
                HStack(alignment: .firstTextBaseline) {
                    Eyebrow(view.whole == nil ? "Detale" : "Inne detale")
                    Spacer()
                    if view.details.count > 1 {
                        Text("\(view.details.count) · przesuń")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                }
                .padding(.top, view.whole == nil ? 0 : 6)
                DetailStrip(details: view.details)
            }
        }
    }

    /// The card's "…" and its fellows (apart from the body, which the
    /// compiler can type-check only so long).
    @ToolbarContentBuilder private var cardToolbar: some ToolbarContent {
        if let item {
            let offer = menuHeld ?? menuOffer(item)
            ItemToolbar(
                model: model, item: item, changed: { self.item = $0 },
                addingToPlaylist: $showingPlaylists, savingPhoto: $savingPhoto,
                findingCopies: $findingCopies, pictureSide: offer.pictureSide,
                paint: Self.paintable(item) && paintingAfter == nil ? { paintingPhoto = true } : nil,
                // A pick lets go of what the open menu held: its own
                // change shows at the next opening (Mateusz 2026-11-26:
                // "Menu odświeża się dopiero gdy wyjdę i wrócę do karty";
                // `onDisappear` of an entry does not come on every close).
                restorePro: offer.pro ? { menuHeld = nil; proOrdered = true; Task { await orderPro() } } : nil,
                proWaiting: offer.proWaiting,
                proSpent: offer.proSpent,
                correctCut: Self.canCut(item) ? { correctingCut = true } : nil,
                undoCut: Self.canCut(item) && item.isCropped ? { Task { await undoCut() } } : nil,
                recover: offer.recover ? { menuHeld = nil; Task { await toggleCleaning() } } : nil,
                recoveryKind: offer.recoveryKind, cleaned: item.cleanedShown != nil,
                editOwn: ownActions(item) ? { editingOwn = true } : nil,
                retakeOwn: ownActions(item) ? { retakingOwn = true } : nil,
                deleteOwn: ownActions(item) ? { Task { await deleteOwn() } } : nil,
                deletingOwn: $deletingOwn,
                menuOpened: { open in menuHeld = open && offerSettled ? menuOffer(item) : nil }
            )
        }
    }

    /// Our restorer on the phone, by itself when the card of a small
    /// picture opens (`AppModel.restoreOnPhone`), and the card taking what
    /// the server kept of it. Apart from the body, which is long enough.
    private var phoneRestorer: some View {
        Color.clear
            .onChange(of: restoreSide, initial: true) {
                if let item, item.id == itemID, restoresOnPhone(item) { model.restoreOnPhone(item) }
            }
            .onChange(of: model.phoneRestored[itemID]?.pictureVersion) {
                // Drawn on the phone and kept by the server: the card has it
                // as a picked copy, without a word (the picture is shown already).
                guard let updated = model.phoneRestored[itemID], item?.sharper?.isRestored != true else { return }
                item = updated
                pictureSize = updated.sharper.map { ($0.width, $0.height) }
                // Our model's drawing: the mark of the picture it was drawn from stays.
                if updated.sharper?.isPlain != true {
                    lowKnown = updated.sharper.map { LowRes.side(max($0.width, $0.height)) }
                }
                restoreKnown = nil
            }
            .allowsHitTesting(false)
    }

    // MARK: Namaluj

    /// "Namaluj…" in "…" (Mateusz 2026-12-15): a photo from the roll or an
    /// iCloud album.
    static func paintable(_ item: Item) -> Bool {
        item.kind == .photo && (item.source == "upload" || item.source == "icloud")
    }

    /// The photo painted after `work`, behind the card: the sheet is gone at
    /// the tap, "Wersje" shows the painting on its way, and the card turns
    /// to it when it comes (Mateusz 2026-12-18: "Ekran »maluje« po wybraniu
    /// też wisi długo bez sensu"). One at a time.
    private func paint(after work: ItemSummary) {
        guard paintingAfter == nil else { return }
        let id = itemID
        withAnimation(.snappy) { paintingAfter = work }
        Task {
            defer { withAnimation(.snappy) { paintingAfter = nil } }
            do {
                let updated = try await model.backend.paint(itemID: id, after: work.id)
                if let left = model.me?.paintLeft { model.me?.paintLeft = max(0, left - 1) }
                versionShown(updated, painted: true)
            } catch let BackendError.http(status, _) where status == 429 {
                if model.me?.paintLeft != nil { model.me?.paintLeft = 0 }
                model.notices.warn("Na dziś to już wszystkie malowania", "Kolejne jutro.")
            } catch let BackendError.http(status, _) where status == 422 {
                model.notices.warn(
                    "Nie udało się namalować", "Według tego dzieła się nie da. Wybierz inny wzór."
                )
            } catch let BackendError.http(status, _) where status == 409 {
                model.notices.warn("Malowanie jest dziś niedostępne", "Spróbuj jutro.")
            } catch {
                if !error.isCancellation { model.notices.fail("Nie udało się namalować", "Spróbuj ponownie.") }
            }
        }
    }

    /// A painting of the photo, or the photo again, shown on the card
    /// (painted just now: said in a note, with the frame's "Pokaż teraz"
    /// when the photo is on it).
    private func versionShown(_ updated: Item, painted: Bool) {
        withAnimation(.easeInOut(duration: 0.4)) { item = updated }
        pictureSize = updated.sharper.map { ($0.width, $0.height) }
        lowKnown = updated.sharper.map { LowRes.side(max($0.width, $0.height)) }
        restoreKnown = nil
        guard painted else { return }
        let id = itemID
        let by = updated.paintings?.last.map { $0.artist.isEmpty ? $0.title : Names.artist($0.artist) } ?? ""
        let title = by.isEmpty ? "Namalowane" : "Namalowane według: \(by)"
        if model.player?.current?.item?.id == id, !model.isGuest {
            model.notices.info(
                title, "Ramka pokaże obraz przy następnej zmianie.",
                action: Notice.Action(label: "Pokaż teraz") {
                    Task { _ = await model.show(itemID: id, hold: .untilNextChange) }
                }
            )
        } else {
            model.notices.info(title, "Zdjęcie i inne wersje są w „Wersjach” na karcie.")
        }
    }

    // MARK: Copies

    /// A copy picked in "Szukaj lepszej kopii": the card fades to it. On the
    /// frame now, the frame can show it at once; otherwise a short note that
    /// goes by itself (another copy is one more pick in the same sheet).
    private func copyPicked(_ updated: Item) {
        withAnimation(.easeInOut(duration: 0.4)) { item = updated }
        pictureSize = updated.sharper.map { ($0.width, $0.height) }
        lowKnown = updated.sharper.map { LowRes.side(max($0.width, $0.height)) }
        restoreKnown = nil  // the copy's own side counts now
        let id = itemID
        if model.player?.current?.item?.id == id, !model.isGuest {
            model.notices.info(
                "Zdjęcie podmienione", "Ramka pokaże je przy następnej zmianie.",
                action: Notice.Action(label: "Pokaż teraz") {
                    Task { _ = await model.show(itemID: id, hold: .untilNextChange) }
                }
            )
        } else {
            model.notices.info("Zdjęcie podmienione")
        }
    }

    /// Whether "…" may be held as it is: the card has heard what its entries
    /// wait for. The menu's content appears when the toolbar is built, not
    /// only when it opens, and goes without a word: held before the card
    /// was described, it stayed without "Zdejmij werniks" for good (Mateusz
    /// 2026-12-09 19:49 UTC: "Również wtedy nie widać opcji", the server had
    /// said "varnish" in half a second).
    private var offerSettled: Bool {
        described == itemID && (recoveryKey.isEmpty || recovery != nil || item?.cleanedShown != nil)
    }

    /// What "…" offers now (`menuHeld` while it is open).
    private func menuOffer(_ item: Item) -> MenuOffer {
        MenuOffer(
            pictureSide: pictureSize.map { max($0.0, $0.1) },
            pro: canRestorePro(item),
            proSpent: proSpent(item),
            proWaiting: proWaiting(item) && item.sharper?.isPro != true,
            recover: recoveryKind != nil && !cleaning,
            recoveryKind: recoveryKind ?? .varnish
        )
    }

    /// Our restorer, on the phone by itself when the card opens (Mateusz
    /// 2026-11-27: „Wszystko.”; "…" keeps only PRO): for everyone, a museum
    /// work whose picture is under 1800 px and not drawn again yet, nor
    /// waiting for PRO.
    private func restoresOnPhone(_ item: Item) -> Bool {
        item.kind == .artwork && item.look == nil && item.sharper?.isRestored != true && restoreSide > 0
            && !proWaiting(item)
    }

    /// "Restaurator Pro" in the menu (Mateusz 2026-11-26): Google's model
    /// for a small picture, or one the server's own model drew, while this
    /// person's day allows (the server says no past it).
    private func canRestorePro(_ item: Item) -> Bool {
        item.kind == .artwork && item.look == nil && !proWaiting(item) && item.sharper?.isPro != true
            && (restoreSide > 0 || item.sharper?.isRestored == true)
            && model.me?.proLeft != 0
    }

    /// The same work past this person's day: the entry stays, dimmed, and
    /// says so (Mateusz 2026-11-28; it was left out without a word).
    private func proSpent(_ item: Item) -> Bool {
        item.kind == .artwork && item.look == nil && !proWaiting(item) && item.sharper?.isPro != true
            && (restoreSide > 0 || item.sharper?.isRestored == true)
            && model.me?.proLeft == 0
    }

    /// Waiting for "Restauracja PRO": the plain one is not offered, and the
    /// PRO entry spins, not to be tapped (Mateusz 2026-11-26).
    private func proWaiting(_ item: Item) -> Bool {
        orderingPro || proOrdered || item.restoringPro == true
    }

    /// "Restauracja PRO": sent to Google's Batch; a notification says when
    /// it is drawn (it then goes into "Restaurator"). Said at once on the
    /// tap (Mateusz 2026-11-26: "Musi być zaraz po kliknięciu"), taken
    /// back if the server says no.
    private func orderPro() async {
        orderingPro = true
        defer { orderingPro = false }
        let ordered = model.notices.info(
            "Zamówiona Restauracja",
            "Damy znać, gdy będzie gotowe, zwykle w ciągu kilku godzin."
        )
        do {
            _ = try await model.restorePro(itemID: itemID)
        } catch let BackendError.http(status, body) where status == 429 || status == 409 {
            // "Zamówiona" taken back: only the refusal stays (Mateusz 2026-11-28).
            proOrdered = false
            model.notices.drop(ordered)
            if status == 429, model.me != nil { model.me?.proLeft = 0 }
            model.notices.warn(LowRes.proName, Self.detail(body))
        } catch let BackendError.http(status, body) where status == 422 && body.contains("refused") {
            proOrdered = false
            model.notices.drop(ordered)
            model.notices.warn(LowRes.proName, "Model Google odmówił pracy, bo to dzieło chronione")
        } catch {
            proOrdered = false
            model.notices.drop(ordered)
            if !error.isCancellation { model.show(error) }
        }
    }

    /// The server's message out of its JSON answer (`{"detail": "…"}`).
    private static func detail(_ body: String) -> String {
        guard let data = body.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let detail = json["detail"] as? String else { return body }
        return detail
    }

    private func loaded(_ item: Item) -> some View {
        CardColumns(
            sides: sides, aspect: CGFloat(aspect(item)), restLeast: CardColumns<EmptyView, EmptyView>.restStacked,
            overGlow: true, leave: leave
        ) {
            picture(item)
        } rest: {
            Group {
            titleBlock(item).id("title")
            Group {
            // On its side between the artist and the buttons, off the work.
            if sides.on {
                VStack(alignment: .leading, spacing: 10) {
                    switcher(item)
                    frameNote
                }
            }
            actions(item)
            // A painted photo's versions ("Namaluj", variant A).
            if Self.paintable(item), !(item.paintings ?? []).isEmpty || paintingAfter != nil {
                PaintVersions(item: item, changed: { versionShown($0, painted: false) }, pending: paintingAfter)
                    .id("versions")
            }
            if !item.colors.isEmpty { palette(item).id("palette") }
            // A tile set is looked at in full screen, not listed.
            if let fragments, !fragments.fragments.isEmpty, !fragments.tiled {
                fragmentsSection(item, fragments)
                    .transition(.opacity)
            }
            if let details, details.whole != nil || !details.details.isEmpty {
                detailsSection(details)
                    .transition(.opacity)
            }
            about(item)
            ownNote(item)
            studySection(item)
            // Above the facts (Mateusz 2026-11-13: "umieśćmy ją nad blokiem
            // ze słowami kluczowymi, techniką etc.").
            LooksLikeSection(item: item).id("looks")
            // Just above the facts (Mateusz 2026-11-15: „moduł pokażmy nad
            // blokiem «słowa kluczowe, technika, rodzaj…»”): "Pełny kadr",
            // the museum's photograph of a work cut out of it, a print's
            // paper said.
            if item.isCropped || item.cut?.hasPaper == true {
                FullPhotoSection(item: item, correct: { correctingCut = true })
                    .transition(.opacity)
            }
            Group {
                facts(item)
                // The owner's: which steps of its way the work has behind it.
                if model.isOwner, item.kind == .artwork, !item.isOwnWork {
                    ItemWaySection(itemID: item.id).id("way")
                }
            }
            }
            .modifier(LeftBehind(leave: leave))
            }
            .modifier(restOfCard)
        }
        .layoutProbe("column")
        // The phone's restorer goes with a loaded card (kept out of the
        // body, which the compiler can type-check only so long).
        .background { phoneRestorer }
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 40)
        .modifier(CardHeld(leave: leave))
    }

    /// The work, at once from the last visit if there was one, then fresh
    /// from the server; keywords and Polish texts after it.
    private func load() async {
        loadFailed = false
        if item == nil { item = ItemPeeks.cards[itemID] }
        do {
            let fresh = try await model.backend.item(id: itemID)
            if holding, let view = try? await model.backend.polish(itemID: itemID, wait: 0) {
                // Written already (it was on the frame): the card opens with it.
                polishHeard = itemID
                showPolish(view, animated: false)
            }
            await arrivalSettled()
            item = fresh
            if fresh.kind == .artwork { model.cardShows(fresh) }
            holding = false
            self.fresh = itemID
            if LaunchRoute.screen == "original" {  // CI screenshots
                // `-framePull 1`: opened from "W ramie", the work in its frame whole.
                if fresh.framed != nil, UserDefaults.standard.double(forKey: "framePull") >= 0.5 {
                    inFrame = true
                    wide = true
                }
                opened = .original
            }
        } catch {
            holding = false
            if item == nil {
                loadFailed = true
                model.show(error)
            }
            return
        }
        // Keywords and Polish texts ahead of the background queue; the
        // museum's labels the server knows in Polish come back at once.
        if let view = try? await model.backend.describe(itemID: itemID, wait: 0) {
            seen = view.words
            labels = view
        }
        described = itemID
        await loadStudy()
        await loadPolish()
    }

    /// Whether the work has a study; one on its way (asked before the app
    /// was closed) is followed on a card at the bottom.
    private func loadStudy() async {
        // Only where it is: the page's lists would keep the server busy.
        guard let found = try? await model.backend.study(itemID: itemID, wait: 0, lists: false) else { return }
        study = found
        // Ordered for later and made since: the card's last word is stale.
        if model.studies[itemID]?.isLater == true, !found.isLater { model.studies[itemID] = found }
        if found.isPending, let item {
            let name = title(item)
            Task { await model.resumeStudy(itemID: itemID, title: name, view: found) }
        }
    }

    // MARK: Loading

    /// The card before the work is here: the picture, title and artist of
    /// the tile it was opened from (or quiet shapes where there was none),
    /// laid out as the card will be, so the work fades in over them.
    private var loading: some View {
        let peek = ItemPeeks.tiles[itemID]
        return CardColumns(
            sides: sides, aspect: CGFloat(peek?.summary.aspectRatio ?? 4.0 / 3.0),
            restLeast: CardColumns<EmptyView, EmptyView>.restStacked, overGlow: true, leave: leave
        ) {
            VStack(spacing: 12) {
                Color.clear
                    .aspectRatio(CGFloat(peek?.summary.aspectRatio ?? 4.0 / 3.0), contentMode: .fit)
                    .overlay {
                        ArtImage(
                            ref: peek?.thumb ?? .thumb(itemID), placeholder: peek?.summary.placeholderColor ?? Theme.mat,
                            maxPixel: 700, contentMode: .fit, priority: .high, brighten: true
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 16, y: 12)
                    .background {
                        if let edgeGlow {
                            GeometryReader { box in
                                Glow(edges: edgeGlow, size: box.size, offset: .zero)
                                    .opacity(scheme == .light ? 0.62 : 1)
                                    // Gone as the card is drawn back to Galeria's
                                    // whole work, which has none: there at full,
                                    // the page under showed in one frame, lighter
                                    // (the probe's run 27).
                                    .modifier(LeftBehind(leave: leave))
                                    .frame(width: box.size.width, height: box.size.height)
                            }
                            // As on the card it turns into: no other edge.
                            .modifier(GlowStopsRight(
                                on: sides.on, leave: leave, edges: edgeGlow, strength: scheme == .light ? 0.62 : 1
                            ))
                        }
                    }
                    .background { farGlowBehind }
                    .modifier(arriving)
                    .pictureBox(maxHeight: sides.pictureMost)
                if !sides.on {
                    waitingSwitcher
                        .modifier(LeftBehind(leave: leave))
                        .modifier(restOfCard)
                }
            }
            .padding(.top, sides.on ? 0 : 8)
        } rest: {
            Group {
            if let summary = peek?.summary {
                peekTitle(summary)
            } else {
                TitleSkeleton()
            }
            if sides.on {
                waitingSwitcher
                    .modifier(LeftBehind(leave: leave))
            }
            FittingActions(stacked: sides.on) {
                Button {} label: { Label("Pokaż na ramce", systemImage: "photo.fill") }
                    .buttonStyle(ActionButtonStyle(prominent: true))
                Button {} label: { Label("Dodaj do kolejki", systemImage: QueueButton.symbol) }
                    .buttonStyle(ActionButtonStyle())
            }
            .disabled(true)
            .opacity(0.45)
            .modifier(LeftBehind(leave: leave))
            if loadFailed {
                Button("Spróbuj ponownie", systemImage: "arrow.clockwise") {
                    Task { await load() }
                }
                .buttonStyle(ActionButtonStyle(wide: false))
                .frame(maxWidth: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            }
            .modifier(restOfCard)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.bottom, 40)
        .modifier(CardHeld(leave: leave))
    }

    /// The title block as the tile knew it.
    private func peekTitle(_ summary: ItemSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // The museum the work is in; a source that only gathers
            // pictures (Commons) is no museum, so nothing until it is known.
            let held = summary.isOwnWork ? Names.ownCollection(summary.own?.hangs)
                : summary.kind == .artwork ? summary.heldBy ?? Names.source(summary.source)
                : Names.source(summary.source)
            if !held.isEmpty {
                Eyebrow(held, color: Theme.vermilion)
            }
            // The year on a badge at the title's end, as below.
            let photo = summary.kind == .photo
            // A photo's line under its title: when and where.
            let date = photo
                ? summary.subtitle ?? summary.dateText
                : nonEmpty(polish?.date) ?? summary.dateText
            TitleWithYear(
                title: nonEmpty(polish?.title) ?? (summary.shownTitle.isEmpty ? "Bez tytułu" : summary.shownTitle),
                date: photo ? "" : date,
                font: .serif(30, weight: .semibold),
                zoom: summary.zoom == true ? Fragments.depth(fragments, scale: displayScale) ?? 0 : nil,
                lowSide: summary.lowSide,
                restored: summary.restored == true,
                cropped: summary.isCropped,
                cleaned: summary.isCleaned
            )
                .fixedSize(horizontal: false, vertical: true)
            if !summary.artist.isEmpty {
                // Not Text: it cut the name short with "…" (NameText).
                NameText(text: Names.artist(summary.artist))
            }
            if photo, !date.isEmpty {
                Text(bound: date).font(.subheadline).foregroundStyle(Theme.inkSoft)
            }
        }
    }

    // MARK: Crop

    /// Item, orientation and presentation: a crop belongs to all three.
    private var draftKey: String {
        [itemID, model.settings?.presentationKey ?? ""].joined(separator: "|")
    }

    private var cropping: Bool {
        draft.key == draftKey && draft.view?.windows.isEmpty == false
    }

    private var previewRef: ImageRef {
        let current = draft.key == draftKey
        return .framePreview(
            itemID, settings: model.settings,
            framing: current ? draft.trial ?? applied : nil
        )
    }

    /// The crop as the server has it, once "Na ramce" is opened; an edited
    /// one is kept while the settings stay the same.
    private func loadFraming() async {
        let key = draftKey
        guard view == .frame, draft.key != key else { return }
        draft = FramingDraft()
        applied = nil
        let orientation = model.settings?.orientation ?? "landscape"
        guard let loaded = await FramingDraft.load(model.backend, itemID: itemID, orientation: orientation, key: key),
              key == draftKey
        else { return }
        draft = loaded
    }

    /// "Zapisz kadr" on the crop screen; the picture on the frame now is
    /// redrawn with it there.
    private func saveFromCropScreen() async -> Bool {
        guard draft.key == draftKey, draft.change != nil else { return true }
        let onFrame = model.player?.current?.item?.id == itemID
        guard await saveCrop() else { return false }
        if onFrame {
            Task { await model.followPlayer() }  // the send bar shows the redraw
        } else {
            model.notices.done("Zapisano kadr")
        }
        return true
    }

    /// Saves the crop edited, if it was; false if that failed, so nothing
    /// goes out with the old crop.
    private func saveCrop() async -> Bool {
        guard draft.key == draftKey, let change = draft.change else { return true }
        saving = true
        defer { saving = false }
        let key = draft.key
        do {
            let saved = try await model.applyFraming(itemID: itemID, change)
            guard key == draft.key else { return true }
            draft = FramingDraft(saved: saved, key: key)
            applied = draft.savedCrops
            return true
        } catch {
            model.show(error)
            return false
        }
    }

    private func show(_ hold: HoldSpec) async {
        taps += 1
        sent = nil
        sending = true
        defer { sending = false }
        let cropped = draft.key == draftKey && draft.change != nil
        guard await saveCrop() else {
            sent = .failed
            return
        }
        if cropped, hold == .untilNextChange, model.player?.current?.item?.id == itemID {
            // Already on the frame: the server redraws it with the new crop.
            await model.followPlayer()
            sent = model.player?.lastError?.isEmpty ?? true ? .done : .failed
            return
        }
        sent = await model.show(itemID: itemID, hold: hold) ? .done : .failed
    }

    // MARK: Polish

    /// The Polish texts shown, unless the museum's own are asked for.
    private var shownPolish: PolishText? { showOriginal ? nil : polish }

    /// Asks the server for the work's Polish texts; one being written now
    /// (a few seconds, half a minute for a note from the picture) is waited
    /// for a few times. Without a key or with the switch off: nothing.
    /// The title comes first: the server answers as soon as it is written,
    /// the texts are waited for after it.
    private func loadPolish() async {
        showOriginal = false
        // At once whether a note is being written: the card says so from the
        // start, not after the first long wait.
        if polish == nil, let view = try? await model.backend.polish(itemID: itemID, wait: 0) {
            guard !Task.isCancelled else { return }
            polishHeard = itemID
            showPolish(view)
            if view.status != "waiting" {
                polishSettled = itemID
                return
            }
        }
        defer { if !Task.isCancelled { polishSettled = itemID } }
        var waits = 0
        while waits < 4 {
            let early = polish == nil && earlyTitle == nil
            guard let view = try? await model.backend.polish(
                itemID: itemID, wait: waits == 0 ? 20 : 30, early: early
            ),
                !Task.isCancelled
            else { break }
            polishHeard = itemID
            showPolish(view)
            if view.status != "waiting" { break }
            // A round that brought the title is not one of the waits.
            if !(early && earlyTitle != nil) { waits += 1 }
        }
        if polishWaiting {
            withAnimation(.easeInOut) { polishWaiting = false }
        }
    }

    /// Takes the server's answer, kept for the next visit. Polish texts
    /// that come while the museum's are on the card fade in over them
    /// (opened from search, say), with no jump: the title alone first, while
    /// "O dziele" is still being translated, then the rest.
    private func showPolish(_ view: PolishView, animated: Bool = true) {
        let waiting = view.status == "waiting"
        // Being written again: the texts on the card stay meanwhile.
        let text = view.text ?? (waiting ? polish : nil)
        ItemPeeks.keep(text, for: itemID)
        let busy = waiting && text == nil
        let title = busy ? nonEmpty(view.title) ?? earlyTitle : nil
        guard text != polish || busy != polishWaiting || title != earlyTitle else { return }
        // The card was typing (no text of its own): the note is typed in.
        let typed = item.map { $0.isOwnWork || $0.description.isEmpty } ?? false
        if animated, typed, polishWaiting, polish == nil, text != nil { typingNote = itemID }
        withAnimation(animated ? .easeInOut(duration: 0.6) : nil) {
            polish = text
            polishWaiting = busy
            earlyTitle = title
        }
    }

    /// A museum's work in the library: its photograph may be cut down to
    /// the work (not the owner's photos, nor a work drawn again).
    static func canCut(_ item: Item) -> Bool {
        if item.isOwnWork { return true }  // his own photograph of it
        return item.kind == .artwork && item.look == nil && !item.isFragment
            && !["upload", "icloud", "cli", "frame"].contains(item.source)
    }

    /// The phone's model cuts it by itself: never a restored work's drawing,
    /// which he cuts by hand ("Popraw kadr", Mateusz 2026-11-26).
    static func cutsByItself(_ item: Item) -> Bool {
        canCut(item) && item.sharper?.isRestored != true
    }

    /// The card opened: a museum's work not looked at yet is looked at (a
    /// frame, an easel, a board around it) by the phone's own model
    /// (`MuseumCrop`, Mateusz 2026-11-20) when the server says so, and cut
    /// down to the work; the card takes the cut picture as it comes.
    private func checkCut() async {
        guard let id = fresh, id == itemID, let item, item.kind == .artwork, Self.cutsByItself(item) else { return }
        guard model.isOwner, !item.isOwnWork, !Task.isCancelled else { return }
        // The picture the card shows, not the museum's photograph asked
        // for again: one download, and no queue behind it on the server.
        let shown = item.originalRef
        let found = try? await MuseumCrop.look(itemID: id, backend: model.backend, picture: shown) { seen, image in
            // Cut: shown at once, cut on the phone from the picture on
            // the screen, while the server cuts its own.
            guard id == itemID, seen.verdict == "cut", let work = seen.work else { return }
            let request = model.backend.request(for: shown)
            let sharp = request.flatMap { ImageLoader.inMemory(for: $0, maxPixel: 1800) } ?? image
            let made = await Task.detached(priority: .userInitiated) { OwnPicture.cut(sharp, corners: work) }.value
            guard !Task.isCancelled, id == itemID, let item = self.item, item.cutAspect == nil else { return }
            // Every picture of the work takes it (the card's, the lists'
            // thumbnails), as when the full screen switches its colours.
            await model.phoneShows(item, on: PhonePicture.on(in: item.pictureVersion), picture: made)
            withAnimation(.easeInOut(duration: 0.35)) { cutNow = (id, made) }
        }
        let made = cutNow?.id == id ? cutNow?.image : nil
        guard let found, found.cut else {
            // Not cut after all (or not told): the photograph whole again.
            if made != nil {
                model.phoneForget(id)
                withAnimation(.easeInOut(duration: 0.35)) { cutNow = nil }
            }
            if let found, !found.verdict.isEmpty { await model.refreshCropReview() }
            return
        }
        if let made, let server = found.item.cutAspect, made.size.height > 0,
           abs(Double(made.size.width / made.size.height) / server - 1) < 0.02 {
            // The server's cut is the phone's: its picture stays, nothing
            // is downloaded and nothing changes on the screen.
            await model.phoneShows(found.item, on: PhonePicture.on(in: found.item.pictureVersion), picture: made, pending: false)
        } else if made != nil {
            model.phoneForget(id)  // cut otherwise there: the server's picture
        }
        // Cut, or left to him: "Sprawdź kadry" in Diagnostyka shows it at once.
        if !found.verdict.isEmpty { await model.refreshCropReview() }
        guard !Task.isCancelled, id == itemID else { return }
        cutChanged(found.item)
    }

    private func cutChanged(_ updated: Item) {
        let switched = item?.id == updated.id && (item?.cleanedShown != nil) != (updated.cleanedShown != nil)
        withAnimation(.easeInOut(duration: 0.4)) { item = updated }
        model.cardShows(updated, changed: true)
        if updated.isOwnWork { model.ownWorkChanged(updated) }
        if switched { followColours(updated) }
    }

    /// The colours and the bar of a picture whose colours were switched
    /// (the card's menu, the full screen's button): the server answers the
    /// switch at once and measures them on the picture it makes after, so
    /// the card asks again until they have changed (Mateusz 2026-11-22:
    /// "Pasek po zdjęciu werniksu zmienia się dopiero gdy wyjdę i wejdę
    /// ponownie w dzieło"), for a minute and a half at most.
    private func followColours(_ asked: Item) {
        coloursFollow?.cancel()
        let before = asked.colors
        let on = asked.cleanedShown != nil
        coloursFollow = Task {
            for wait in [2, 2, 3, 3, 5, 5, 10, 15, 20, 25] {
                try? await Task.sleep(for: .seconds(wait))
                // Gone, another work, or switched again: that one follows.
                guard !Task.isCancelled, let shown = item, shown.id == asked.id,
                      (shown.cleanedShown != nil) == on
                else { return }
                guard let fresh = try? await model.backend.item(id: asked.id), !Task.isCancelled,
                      item?.id == asked.id, (item?.cleanedShown != nil) == on
                else { continue }
                if (fresh.cleanedShown != nil) != on { return }
                if fresh.colors != before {
                    withAnimation(.easeInOut(duration: 0.4)) { item = fresh }
                    model.cardShows(fresh)
                    return
                }
            }
        }
    }

    /// "Edytuj opis", "Zrób zdjęcie ponownie", "Usuń z katalogu": a work of
    /// someone's own, for whoever added it and the owner (Mateusz 2026-11-19).
    private func ownActions(_ item: Item) -> Bool { item.isOwnWork && model.mayEditOwn(item) }

    private func deleteOwn() async {
        if await model.deleteOwnWork(itemID) { dismiss() }
    }

    /// The owner's corners, of the work and of its frame or sheet.
    private func setCut(_ update: CutUpdate) async -> Bool {
        do {
            cutChanged(try await model.backend.setCut(itemID: itemID, update: update))
            return true
        } catch {
            model.show(error)
            return false
        }
    }

    private func undoCut() async {
        do {
            cutChanged(try await model.backend.removeCut(itemID: itemID))
        } catch {
            model.show(error)
        }
    }

    /// When the work's picture is poor, the server looks for a sharper copy
    /// in other sources (half a minute or so); one found takes the
    /// picture's place on the card, as it fades in.
    private func sharpen() async {
        guard let id = described, id == itemID, item?.kind == .artwork, item?.sharper == nil else { return }
        // First at once: how small the picture is, for "…" (Mateusz
        // 2026-11-26: entries came under his finger), then the long wait.
        for attempt in 0..<5 {
            guard let view = try? await model.backend.sharpen(
                itemID: id, wait: attempt == 0 ? 0 : attempt == 1 ? 25 : 30
            ),
                  !Task.isCancelled, id == itemID
            else { return }
            if let width = view.width, let height = view.height, width > 0 {
                pictureSize = (width, height)
            }
            if let low = view.lowSide { lowKnown = low }
            if let side = view.restoreSide { restoreKnown = side }
            if let held = view.heldBy, !held.isEmpty, item?.heldBy?.isEmpty != false {
                withAnimation(.easeOut(duration: 0.3)) { item?.heldBy = held }
                if let key = view.heldAt, !key.isEmpty { item?.heldAt = key }
            }
            // Its original came as another photograph than its thumbnail
            // while the server looked (a mirror's, the museum being down):
            // the card shows it already, the lists' thumbnail follows
            // (Mateusz 2026-11-17: "A miniatura została stara").
            if let stamp = view.pictureStamp, !stamp.isEmpty, item?.pictureStamp != stamp {
                item?.pictureStamp = stamp
                if view.sharper == nil, let item { model.cardShows(item) }
            }
            if let copy = view.sharper {
                item?.sharper = copy
                // The lists' thumbnail and marks too.
                if let item { model.cardShows(item) } else { model.pictureSeen(id, copy: copy.itemId) }
                return
            }
            if view.status != "looking" { return }
        }
    }

    /// A work from a source that gathers pictures (Commons, Openverse,
    /// WikiArt) names no museum: the server looks it up on Wikidata and
    /// Commons as the card opens, and it fades in above the title.
    private func findHolder() async {
        guard let id = described, id == itemID, item?.kind == .artwork, item?.heldBy == "" else { return }
        for attempt in 0..<3 {
            guard let view = try? await model.backend.holder(itemID: id, wait: attempt == 0 ? 15 : 30),
                  !Task.isCancelled, id == itemID
            else { return }
            if view.status == "found", !view.name.isEmpty {
                if item?.heldBy?.isEmpty != false {
                    withAnimation(.easeOut(duration: 0.3)) { item?.heldBy = view.name }
                    if let key = view.key, !key.isEmpty { item?.heldAt = key }
                }
                return
            }
            if view.status != "looking" { return }
        }
    }

    /// A work whose source names no technique (WikiArt, Commons, some of
    /// Europeana's) was painted in oil on "Kolorystyka" (Mateusz
    /// 2026-11-12 15:28, of Wyspiański's pastel „Śpiący Staś”: „Może jest
    /// szansa na uzupełnienie danych o technice dzieł”): the server looks
    /// it up in the work's record, on Commons and Wikidata as the card
    /// opens, and the bar is painted again in the technique found.
    private func findMedium() async {
        guard let id = described, id == itemID, item?.kind == .artwork,
              item?.medium.trimmingCharacters(in: .whitespaces).isEmpty == true
        else { return }
        for attempt in 0..<3 {
            guard let view = try? await model.backend.medium(itemID: id, wait: attempt == 0 ? 15 : 30),
                  !Task.isCancelled, id == itemID
            else { return }
            if view.status == "found", !view.medium.isEmpty {
                if item?.medium.trimmingCharacters(in: .whitespaces).isEmpty == true {
                    withAnimation(.easeOut(duration: 0.3)) { item?.medium = view.medium }
                }
                return
            }
            if view.status != "looking" { return }
        }
    }

    /// Waits for the keywords asked for as the card opened.
    private func loadSeen() async {
        seenDone = false
        guard let id = described, id == itemID else { return }
        defer { if !Task.isCancelled { seenDone = true } }
        for attempt in 0..<3 {
            guard let view = try? await model.backend.describe(itemID: id, wait: attempt == 0 ? 20 : 30),
                  !Task.isCancelled
            else { return }
            withAnimation(.easeInOut(duration: 0.3)) {
                seen = view.words
                labels = view
            }
            if view.status != "waiting" { return }
        }
    }

    /// "Słowa kluczowe": what the model saw, then the museum's styles and
    /// subjects it did not (in Polish from the server; as the museum wrote
    /// them only once the server has nothing better).
    private func keywords(_ item: Item) -> [String] {
        let museum = labels?.tags ?? (seenDone ? item.styles + item.subjects : [])
        var shown: [String] = []
        for word in seen + museum where !shown.contains(where: { $0.lowercased() == word.lowercased() }) {
            shown.append(word)
        }
        return shown
    }

    /// "O dziele": the museum's description, its Polish translation or a
    /// note written by the model, with where the text comes from.
    /// Of a work of his own: the curator's note as of any work (Mateusz
    /// 2026-11-16: "powinno mieć normalnie tworzoną notatkę"), his own
    /// note under it, as he wrote it (`ownNote`).
    @ViewBuilder
    private func about(_ item: Item) -> some View {
        let own = item.isOwnWork
        let text = shownPolish?.full ?? (own ? "" : item.description)
        // Nothing of its own to show: the curator is writing, from the card's
        // first frame until the server says otherwise.
        let typing = typingNote == itemID && !showOriginal
        let writing = typing || (text.isEmpty && !showOriginal
            && (polishWaiting || (polish == nil && polishHeard != itemID && item.kind == .artwork)))
        if !text.isEmpty || polish != nil || writing || polishWaiting {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow("O dziele")
                if writing {
                    CuratorWriting(words: typedWords(item), note: typing ? text : nil) {
                        withAnimation(.easeInOut(duration: 0.3)) { typingNote = nil }
                    }
                    .transition(.opacity)
                } else if !text.isEmpty {
                    // Not Text: it cut long notes short with "…".
                    ReadingText(text: text)
                } else if showOriginal {
                    Text("Muzeum nie podaje opisu.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkSoft)
                }
                if polishWaiting, !writing {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(bound: "Piszę po polsku…")
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.inkSoft)
                }
                if let polish, !writing { polishOrigin(polish, original: own ? "" : item.description) }
            }
            .id("about")
        }
    }

    /// What he wrote of a work of his own ("Notatka"), word for word.
    @ViewBuilder
    private func ownNote(_ item: Item) -> some View {
        let text = item.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if item.isOwnWork, !text.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Eyebrow("Twoja notatka")
                ReadingText(text: text)
            }
        }
    }

    /// The work's study as last heard of: from the card at the bottom
    /// (asked in this session) or from the server.
    private var studyState: StudyView? { model.studies[itemID] ?? study }

    /// Whether the study is written: "Otwórz studium" then sits under the
    /// frame buttons instead of under "O dziele".
    private var studyReady: Bool { studyState?.status == "ready" }

    /// The curator's note is on the card, or none is coming: only then is a
    /// study offered.
    private var noteSettled: Bool {
        typingNote != itemID && (polish != nil || (polishSettled == itemID && !polishWaiting))
    }

    /// What the card types while the note is written: what the model saw,
    /// the colours and the facts, taken in turn.
    private func typedWords(_ item: Item) -> [String] {
        let seen = keywords(item)
        let colours = item.colorTags.map { ColorTag.name($0).lowercased() }
        let facts = [
            nonEmpty(labels?.classification), nonEmpty(item.dateText), nonEmpty(labels?.culture),
            nonEmpty(item.museumShown), nonEmpty(item.artist),
        ].compactMap { $0 }
        var words: [String] = []
        for index in 0 ..< max(seen.count, colours.count, facts.count) {
            for list in [seen, colours, facts] where index < list.count {
                if !words.contains(list[index]) { words.append(list[index]) }
            }
        }
        return words
    }

    /// "Otwórz studium" under the frame buttons; held: "Przygotuj od nowa".
    private func openStudyButton(_ item: Item) -> some View {
        Button {
            showStudy()
        } label: {
            Label("Otwórz studium", systemImage: "sparkles")
        }
        .buttonStyle(ActionButtonStyle(fill: Theme.raised))
        .labelButtonMenu {
            Button("Przygotuj od nowa", systemImage: "arrow.clockwise") { prepareStudy(item, again: true) }
                .disabled(model.studiesSpent)
        }
        .sensoryFeedback(.impact(weight: .light), trigger: studyTaps)
        .transition(.opacity)
    }

    /// "Przygotuj studium dzieła" under "O dziele": Claude writes the work
    /// of the day's page for this work; the card at the bottom follows it
    /// and opens it once ready. A study made is kept, and "Otwórz studium"
    /// moves up under the frame buttons (`actions`). Held: "Przygotuj na
    /// już" or "Przygotuj na później", the latter for half the price through
    /// Anthropic's batches, told by a notification when ready (Mateusz
    /// 2026-11-04); ordered so, held again it is made now.
    @ViewBuilder
    private func studySection(_ item: Item) -> some View {
        if let state = studyState, state.status != "off", state.status != "ready",
            state.isPending || state.isLater || state.status == "failed" || noteSettled
        {
            VStack(alignment: .leading, spacing: 8) {
                if state.isPending {
                    Button {} label: {
                        Label {
                            Text("Przygotowuję studium…")
                        } icon: {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .disabled(true)
                    studyNote("Postęp widać w dymku na dole; możesz w tym czasie przeglądać dalej.")
                } else if state.isLater {
                    Button {} label: {
                        Label("Zamówione na później", systemImage: "clock")
                    }
                    .labelButtonMenu {
                        studyNowOption(item, state, again: false)
                    }
                    studyNote("Claude napisze je za pół ceny, zwykle w ciągu kilku godzin; dam znać powiadomieniem. Przytrzymaj, by przygotować na już.")
                } else {
                    let failed = state.status == "failed"
                    Button {
                        prepareStudy(item, again: failed)
                    } label: {
                        Label(failed ? "Spróbuj ponownie" : "Przygotuj studium dzieła", systemImage: "sparkles")
                    }
                    .labelButtonMenu {
                        studyNowOption(item, state, again: failed)
                        Button {
                            orderStudyLater(item)
                        } label: {
                            Label("Przygotuj na później", systemImage: "clock")
                            Text(bound: Self.laterHint(state))
                        }
                    }
                    // Past this person's day: dimmed, saying why, not a
                    // refusal after the tap (Mateusz 2026-11-28).
                    .disabled(model.studiesSpent)
                    // `ActionButtonStyle` looks the same disabled: dimmed here.
                    .opacity(model.studiesSpent ? 0.45 : 1)
                    if model.studiesSpent {
                        studyNote(AppModel.studiesSpentNote)
                    }
                    if failed, !state.error.isEmpty {
                        studyNote(state.error, color: Theme.bad)
                    }
                }
            }
            .buttonStyle(ActionButtonStyle(fill: Theme.raised))
            .labelStyle(ActionLabelStyle())
            .sensoryFeedback(.impact(weight: .light), trigger: studyTaps)
            .animation(.easeInOut(duration: 0.2), value: state.status)
        }
    }

    /// The study on top of this card, on the same stack, so the works it
    /// shows open on top of it in turn; in a sheet off such a stack.
    private func showStudy() {
        if let openStudy {
            openStudy(itemID)
        } else {
            model.studySheet = itemID
        }
    }

    private func prepareStudy(_ item: Item, again: Bool = false) {
        studyTaps += 1
        let name = title(item)
        Task { await model.prepareStudy(itemID: item.id, title: name, again: again) }
    }

    private func orderStudyLater(_ item: Item) {
        studyTaps += 1
        let name = title(item)
        Task { await model.orderStudyLater(itemID: item.id, title: name) }
    }

    /// "Przygotuj na już" in the held menu: what it costs, about.
    private func studyNowOption(_ item: Item, _ state: StudyView, again: Bool) -> some View {
        Button {
            prepareStudy(item, again: again)
        } label: {
            Label("Przygotuj na już", systemImage: "sparkles")
            Text(bound: state.costUsd > 0 ? "W 1–3 minuty · ok. \(Money.usd(state.costUsd))" : "W 1–3 minuty")
        }
    }

    /// Under "Przygotuj na później": half the price, in hours.
    private static func laterHint(_ state: StudyView) -> String {
        guard let later = state.laterCostUsd, later > 0 else { return "Za pół ceny, zwykle w ciągu kilku godzin" }
        return "Zwykle w ciągu kilku godzin · ok. \(Money.usd(later))"
    }

    private func studyNote(_ text: String, color: Color = Theme.inkSoft) -> some View {
        Text(bound: text)
            .font(.footnote)
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// ``original``: the museum's own text; without one there is nothing to
    /// show "Pokaż oryginał" for (Mateusz 2026-11-14), the button is left out.
    private func polishOrigin(_ polish: PolishText, original: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(Theme.inkSoft)
            // A note says no more than that (Mateusz 2026-11-14: "tylko
            // iskierki i „kurator”"), not the model and its sources.
            Text(bound: polish.isNote ? "Kurator" : "Tłumaczenie maszynowe")
                .foregroundStyle(Theme.inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button(showOriginal ? "Pokaż po polsku" : "Pokaż oryginał") {
                    withAnimation(.easeInOut) { showOriginal.toggle() }
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .font(.footnote)
    }

    // MARK: Colour recovery

    /// What the menu offers: the way back for a work shown cleaned, else
    /// what the server says its picture may get.
    private var recoveryKind: ColourRecovery.Kind? {
        if let kind = ColourRecovery.kind(item?.cleanedShown) ?? ColourRecovery.kind(recovery) { return kind }
        // A painting of his own has its varnish on offer at once, not when
        // the server has looked at the picture: "…" opened before that
        // answer stayed without it (Mateusz 2026-12-09 19:30 UTC: "Nie
        // widzę opcji usuwania werniksu", the server said "varnish").
        guard let item, item.isOwnWork, recovery?.kind != "none", !recoveryKey.isEmpty,
              ColourRecovery.made(item) == "oil"
        else { return nil }
        return .varnish
    }

    /// The picture, and the way the work is made, that the server is asked
    /// about: "" while the card is not here, or for what has nothing to
    /// recover (photographs, posters, objects).
    private var recoveryKey: String {
        // His own works too (Mateusz 2026-12-05: "Dodaj opcje „usuwania
        // werniksu” dla własnych dzieł").
        guard let item, described == itemID, item.kind == .artwork || item.isOwnWork,
              let made = ColourRecovery.made(item)
        else { return "" }
        return "\(item.id)|\(item.pictureVersion)|\(made)"
    }

    /// Asks the server whether the work may be shown cleaned, a moment
    /// after the card's own questions (nothing on the card waits for it).
    /// Another picture, or a technique found since, starts over; a work
    /// shown cleaned is not asked about.
    private func findRecovery() async {
        let key = recoveryKey
        guard !key.isEmpty, let item, item.cleanedShown == nil,
              let made = ColourRecovery.made(item)
        else {
            recovery = nil
            return
        }
        if let known = ColourRecovery.cached(key) {
            recovery = known
            return
        }
        recovery = nil
        // At once: "…" waits for it (Mateusz 2026-11-26).
        guard !Task.isCancelled, let told = try? await model.backend.recovery(itemID: item.id, made: made),
              !Task.isCancelled, key == recoveryKey
        else { return }
        ColourRecovery.keep(told, for: key)
        recovery = told
    }

    /// The menu's entry: the server makes the work's picture again, cleaned
    /// ("Zdejmij werniks", "Odżółć papier") or as it came ("Przywróć…"),
    /// and measures its colours on it. The lists' pictures follow.
    private func toggleCleaning() async {
        guard let item, !cleaning else { return }
        let on = item.cleanedShown != nil
        guard let kind = recoveryKind, on || ColourRecovery.made(item) != nil else { return }
        withAnimation(.easeInOut(duration: 0.3)) {
            view = .original
            cleaning = true
        }
        defer { withAnimation(.easeInOut(duration: 0.3)) { cleaning = false } }
        let made = ColourRecovery.made(item) ?? "paper"
        // The picture switched on the phone at once, as the full screen does
        // it, not when the server has made its own again (Mateusz
        // 2026-11-21: "Pomimo komunikatu odżółconym papierze, dzieło
        // pozostaje zażółcone jeszcze przez wiele sekund").
        let key = switchKey
        let ready = prepared.flatMap { !key.isEmpty && $0.key == key ? $0.picture : nil }
        if ready != nil { switchedOnPhone = true }  // no badge, not even a moment
        defer { switchedOnPhone = false }
        if let ready {
            // Made before the touch: shown before anything is asked.
            await model.phoneShows(item, on: !on, picture: ready)
        }
        async let shown: Void = ready != nil ? () : showOnPhone(item, on: !on, made: made)
        do {
            let updated = on
                ? try await model.backend.unclean(itemID: item.id)
                : try await model.backend.clean(itemID: item.id, made: made)
            await shown
            guard item.id == itemID else { return }
            model.phoneConfirmed(item.id)
            cutChanged(updated)
            model.notices.done(ColourRecovery.done(kind, on: on))
        } catch BackendError.http(let status, _) where status == 422 {
            await shown
            model.phoneForget(item.id)
            // Read again by the server, the picture has nothing to take off.
            recovery = nil
            model.notices.info("Nie ma czego korygować", "Ten obraz nie ma pożółkłego werniksu ani arkusza.")
        } catch {
            await shown
            model.phoneForget(item.id)
            if !error.isCancellation { model.show(error) }
        }
    }

    /// The work's picture with its colours corrected (`on`) or as it came,
    /// made on the phone and given to the card and every thumbnail of it
    /// (`AppModel.phoneShows`): the varnish or the sheet's yellow taken off
    /// by the server's numbers (`/colours`), the picture as it came had
    /// from the server's kept copy.
    private func showOnPhone(_ item: Item, on: Bool, made: String) async {
        guard let picture = await madeOnPhone(item, on: on, made: made) else { return }
        await model.phoneShows(item, on: on, picture: picture)
        withAnimation(.easeInOut(duration: 0.3)) { switchedOnPhone = true }
    }

    /// What the menu's entry switches now: the work's picture, how it is
    /// made and which way; "" while the menu offers no switch.
    private var switchKey: String {
        guard let item, recoveryKind != nil, !recoveryKey.isEmpty else { return "" }
        return "\(recoveryKey)|\(item.cleanedShown != nil)"
    }

    /// The menu's other picture made while the card is read, as the full
    /// screen makes its own (Mateusz 2026-11-21: the card's "Odżółć
    /// papier" waited many seconds): a moment after the card is here, so
    /// nothing it loads waits for it.
    private func prepareSwitch() async {
        let key = switchKey
        guard !key.isEmpty, prepared?.key != key, let item else { return }
        prepared = nil
        try? await Task.sleep(for: .milliseconds(800))
        guard !Task.isCancelled else { return }
        let made = ColourRecovery.made(item) ?? "paper"
        guard let picture = await madeOnPhone(item, on: item.cleanedShown == nil, made: made),
              !Task.isCancelled, key == switchKey
        else { return }
        prepared = (key, picture)
    }

    /// The work's picture corrected (`on`) or as it came, made on the
    /// phone: the varnish or the sheet's yellow taken off by the server's
    /// numbers (`/colours`), the picture as it came had from the server's
    /// kept copy.
    private func madeOnPhone(_ item: Item, on: Bool, made: String) async -> UIImage? {
        guard item.kind == .artwork else { return nil }
        if on {
            guard let view = try? await model.backend.colours(itemID: item.id, made: made),
                  let request = model.backend.request(for: item.originalRef),
                  let base = try? await ImageLoader.shared.image(
                      for: request, maxPixel: PhonePicture.largeSide, priority: .high
                  )
            else { return nil }
            let picture: UIImage?
            if view.kind == "varnish" {
                let sum = VarnishSum(view)
                picture = await Task.detached(priority: .userInitiated) { sum.apply(to: base) }.value
            } else if let sum = SheetSum(view) {
                picture = await Task.detached(priority: .userInitiated) { sum.apply(to: base) }.value
            } else {
                picture = nil
            }
            return picture
        } else {
            let plain = ImageRef.treated(item.id, restored: true, cleaned: false, version: item.pictureVersion)
            guard let request = model.backend.request(for: plain),
                  let picture = try? await ImageLoader.shared.image(
                      for: request, maxPixel: PhonePicture.largeSide, priority: .high
                  )
            else { return nil }
            return picture
        }
    }

    // MARK: Coming from Galeria

    /// The work on its way from Galeria to its place here.
    private var arriving: ArrivingPicture {
        ArrivingPicture(pending: arrival, arrived: arrived, home: arrivalHome, leave: leave) { rect in
            // Its place followed till the way starts: the first measure can
            // come before the box has its width (at the left, small), and a
            // way from there ran on a slant (Mateusz 2026-11-24 10:48:
            // "dzieło 'wędruje po skosie'").
            guard !arrived, rect.width > 60 else { return }
            arrivalHome = rect
            guard let arrival, !arrivalStarted else { return }
            arrivalStarted = true
            GalleryLog.note("card: its work's place known, at \(Int(rect.minY))")
            Task { @MainActor in
                // A couple of frames for the card's layout to settle.
                try? await Task.sleep(for: .milliseconds(70))
                arrivedAt = .now
                withAnimation(arrival.from == nil ? CardArrival.surface : CardArrival.move) { arrived = true }
                GalleryLog.note("card: the work on its way to its place")
            }
        }
    }

    /// From Galeria the work is on its way to its place here for a moment:
    /// what is loaded takes the place of what the tile knew only once the
    /// work is there. Coming across the way, the two were seen one over
    /// the other, each at its own place (the film of 2026-11-24).
    private func arrivalSettled() async {
        guard arrival != nil else { return }
        let until = ContinuousClock.now + .milliseconds(1500)
        while !Task.isCancelled, ContinuousClock.now < until {
            if let arrivedAt, ContinuousClock.now - arrivedAt > .milliseconds(460) { return }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }

    /// The rest of the card, appearing once the work is on its way: from
    /// the work held in Galeria it rides up with the work, from under it
    /// (Mateusz 2026-11-24 18:51: "pociągnięcie w górę otwiera płynnie
    /// kartę dzieła").
    private var restOfCard: RestOfCard {
        var rise: CGFloat = 0
        var placed = false
        if sides.on {
            // On its side the work goes to the left column and the rest
            // comes in from the right.
            return RestOfCard(
                shown: arrived, animation: arrival.map(CardArrival.rest) ?? .default,
                aside: arrival == nil ? 0 : RestOfCard.fromSide, leave: leave
            )
        }
        if let from = arrival?.from, let home = arrivalHome {
            rise = from.maxY - home.maxY
            // There at once under the work, where Galeria had the card's
            // head: the title never goes while the card comes. Not by a
            // place the card's first layout passes through (above the
            // screen, for one).
            placed = home.minY >= 0 && rise > -1
        }
        return RestOfCard(
            shown: arrived, placed: placed, animation: arrival.map(CardArrival.rest) ?? .default, rise: rise,
            leave: leave, rest: arrival?.rest
        )
    }

    /// Galeria's glow, the screen full of it, behind the work on its way
    /// here: it fades as the work arrives, the card's own under it.
    @ViewBuilder
    private var farGlowBehind: some View {
        if let farGlow {
            GeometryReader { box in
                Glow(edges: farGlow, size: box.size, offset: .zero, spread: Glow.far)
                    .modifier(BroughtBack(leave: leave, shown: !arrived, strength: scheme == .light ? 0.62 : 1))
                    .frame(width: box.size.width, height: box.size.height)
            }
            .modifier(GlowStopsRight(
                on: sides.on, leave: leave, edges: farGlow, spread: Glow.far, strength: scheme == .light ? 0.62 : 1
            ))
        }
    }

    /// Back to Galeria: the card, as it is, melts into the work cut to the
    /// screen there (`GalleryView.open`'s `back`), with no slide. Not the
    /// way it came turned round: the whole work is there only under a
    /// finger now, and the work's trip back to where it was held, to give
    /// way to the cut one at once, was a jump (Mateusz 2026-11-25: "Powrót
    /// z karty dzieła do pełnego ekranu źle wygląda - jest jakiś skok").
    private func leaveToGallery() {
        guard let back = arrival?.back, !leavingCard else { return }
        leavingCard = true
        back(false)
    }

    /// The finger that drew the card down has lifted (`CardLeave`): far
    /// enough, the card goes the rest of the way back to the whole work
    /// and Galeria takes over from there, the work growing to the screen
    /// again; not far enough, the scroll's own spring brings the card back.
    private func letGoDrawnDown() {
        guard let leave, leave.on, !leavingCard, let back = arrival?.back else { return }
        let share = leave.share
        GalleryLog.note("card: let go drawn down, \(Int((share * 100).rounded()))% of the way back")
        guard share >= CardLeave.enough else { return }
        leavingCard = true
        if share > 0.98 {
            leave.gone = true
            back(true)
            return
        }
        withAnimation(.easeOut(duration: 0.14)) { leave.gone = true }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            back(true)
        }
    }

    /// The glow behind the work: Galeria's own when it made one, else made
    /// here from the thumbnail.
    private func makeEdgeGlow() async {
        guard edgeGlow == nil else { return }
        let ref = ItemPeeks.tiles[itemID]?.thumb ?? .thumb(itemID)
        guard let request = model.backend.request(for: ref),
              let thumb = try? await ImageLoader.shared.image(for: request, maxPixel: 700, priority: .normal),
              !Task.isCancelled
        else { return }
        let made = await Task.detached(priority: .utility) { Glow.edges(of: thumb) }.value
        guard let made, !Task.isCancelled else { return }
        Glow.kept[itemID] = made
        withAnimation(.easeOut(duration: 0.4)) { edgeGlow = made }
    }

    // MARK: Sections

    /// The switch while the work is on its way.
    private var waitingSwitcher: some View {
        Picker("Widok", selection: .constant(ViewMode.original)) {
            ForEach(ViewMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .controlSize(sides.on ? .small : .regular)
        .frame(maxWidth: sides.on ? 200 : 260)
        .disabled(true)
    }

    /// "Oryginał" / "Na ramce", and the frame's switch beside it: under
    /// the work upright, on its side in the text's column between the
    /// artist and the buttons, off the work (variant D, Mateusz 2026-12-04
    /// 14:57: "przełącznik pomiędzy autorem a »Pokaż na ramce«"; 14:31:
    /// "Przeszkadza mi to, że przełącznik nachodzi na dzieło").
    /// On its side small, as it was on the work: in full, with "W ramie",
    /// it wanted about 289 points (the columns' loop of run 57 on the Mac),
    /// more than the text's column has on a phone with its screen enlarged
    /// (260).
    private func switcher(_ item: Item) -> some View {
        HStack(spacing: 12) {
            Picker("Widok", selection: $view.animation(.easeInOut)) {
                ForEach(ViewMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .controlSize(sides.on ? .small : .regular)
            .frame(maxWidth: sides.on ? 200 : 260)
            // Beside it, only where there is a frame to show (variant C).
            if view == .original, let look = item.framed {
                FrameToggle(look: look, on: wide) { toggleFrame(item) }
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
    }

    /// What the frame's view says of itself, under the switch.
    @ViewBuilder
    private var frameNote: some View {
        if view == .frame {
            Text(bound: frameHint)
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(sides.on ? .leading : .center)
                .contentTransition(.opacity)
        }
    }

    private func picture(_ item: Item) -> some View {
        VStack(spacing: 12) {
            Group {
                if view == .original {
                    // The tile's thumbnail, already loaded, under the
                    // original until it is here.
                    // A sharper copy, found while the card is open, fades in
                    // over the museum's own.
                    // The box sets the size, the picture only fills it: an
                    // `.aspectRatio` on the picture itself takes the size the
                    // picture reports, so a guessed shape (4:3 for a museum
                    // that gives no size) shrank a portrait leaf to a stamp.
                    Color.clear
                        .aspectRatio(CGFloat(wide ? item.framed?.aspect ?? aspect(item) : aspect(item)), contentMode: .fit)
                        .layoutProbe("box")
                        .overlay {
                            // "W ramie": the photograph in its frame under the
                            // work, the camera pulling back from the work to it;
                            // the work itself always this picture.
                            WorkInFrame(pull: pull, inner: inFrame ? item.framed?.inner : nil) {
                                ArtImage(
                                    ref: item.originalRef, fallback: .thumb(item.id), placeholder: .clear,
                                    maxPixel: 1800, contentMode: .fit, priority: .high, crossfade: true, brighten: true
                                )
                                    .background {
                                        ArtImage(
                                            ref: ItemPeeks.tiles[item.id]?.thumb ?? .thumb(item.id),
                                            placeholder: item.placeholderColor, maxPixel: 700,
                                            contentMode: .fit, priority: .high, brighten: true
                                        )
                                    }
                            } around: {
                                ArtImage(
                                    ref: framedRef(item), placeholder: .clear, maxPixel: 1800,
                                    contentMode: .fill, priority: .high, crossfade: true, brighten: true
                                )
                            }
                        }
                        .overlay {
                            if cleaning, !switchedOnPhone, let kind = recoveryKind {
                                LoadingBadge(text: ColourRecovery.working(kind, on: item.cleanedShown != nil))
                                    .transition(.opacity)
                            }
                        }
                        .contentShape(Rectangle())
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        // The whole screen grows out of it ("pop").
                        .matchedTransitionSource(id: item.id, in: zoomSpace) {
                            $0.clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .shadow(color: .black.opacity(0.22), radius: 16, y: 12)
                        .picturePress { opened = .original }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint(Text("Otwiera obraz na całym ekranie"))
                } else {
                    framePreview(item)
                }
            }
            .background {
                if view == .original, let edgeGlow {
                    GeometryReader { box in
                        Glow(edges: edgeGlow, size: box.size, offset: .zero)
                            .opacity(scheme == .light ? 0.62 : 1)
                            .modifier(LeftBehind(leave: leave))
                            .frame(width: box.size.width, height: box.size.height)
                    }
                    .modifier(GlowStopsRight(
                        on: sides.on, leave: leave, edges: edgeGlow, strength: scheme == .light ? 0.62 : 1
                    ))
                    .transition(.opacity)
                }
            }
            .background { farGlowBehind }
            .modifier(arriving)
            .pictureBox(maxHeight: sides.pictureMost)
            .layoutProbe("group")
            // On its side the switch is in the text's column (`loaded`).
            if !sides.on {
                switcher(item)
                    .modifier(LeftBehind(leave: leave))
                    .modifier(restOfCard)
                frameNote
            }
            // A work shown with its colours corrected or drawn again says
            // so by its title only (Mateusz 2026-11-16: "Wystarczą ikonki
            // przy tytule"); the full screen shows it with and without.
        }
        // On its side its column has its own margins (`CardSides.top`).
        .padding(.top, sides.on ? 0 : 8)
        .fullScreenCover(item: $opened) { screen in
            switch screen {
            case .original:
                OriginalViewer(
                    item: item, inFrame: inFrame && wide,
                    cleaningOffered: recoveryKind != nil, onChange: { cutChanged($0) }
                )
                .navigationTransition(.zoom(sourceID: item.id, in: zoomSpace))
            case .crop:
                CropScreen(
                    itemID: item.id, preview: previewRef,
                    aspectRatio: model.isPortrait ? 9.0 / 16.0 : 16.0 / 9.0, moulding: model.moulding,
                    placeholder: item.placeholderColor,
                    onFrame: model.player?.current?.item?.id == item.id,
                    draft: $draft, save: saveFromCropScreen, home: cropHome, previewLoaded: loadedPreview,
                    onOpen: { cropAway = true }, onClose: { opened = nil }, homeGrow: cropGrow
                )
                .standsUpright()
            }
        }
    }

    /// The picture as the frame will show it; a tap opens it on the crop
    /// screen once its crop is loaded.
    private func framePreview(_ item: Item) -> some View {
        let ref = previewRef
        return FramedArtwork(
            ref: ref, aspectRatio: model.isPortrait ? 9.0 / 16.0 : 16.0 / 9.0, moulding: model.moulding,
            placeholder: item.placeholderColor, shadow: false
        ) {
            EmptyView()
        }
        .environment(\.artImageLoaded) { loaded in
            guard loaded == previewRef else { return }
            withAnimation(.easeOut(duration: 0.3)) { loadedPreview = loaded }
        }
        .frameShadow()
        .overlay {
            if loadedPreview != ref {
                LoadingBadge(text: "Wczytuję podgląd…")
            }
        }
        // Under the crop screen's frame while it is open: that one flies.
        .opacity(opened == .crop && cropAway ? 0 : 1)
        // Tap or hold (the phone taps closer and closer), like the picture.
        .picturePress(enabled: cropping) { held in
            cropGrow = held ? PressHold.pictureGrow : 1
            CropScreen.present {
                cropAway = false
                opened = .crop
            }
        }
        // Cropping's frame comes out of it and goes back onto it. Out here,
        // so the place is the preview's own, not grown by the press.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cropHome = $0 }
        .accessibilityAddTraits(cropping ? .isButton : [])
        .accessibilityHint(Text(cropping ? "Otwiera kadrowanie na całym ekranie" : ""))
    }

    /// "W ramie"'s picture of the work shown now.
    private func framedRef(_ item: Item) -> ImageRef {
        let look = item.framed.map { "\($0.kind)\($0.aspect)\($0.inner.minX)\($0.inner.minY)\($0.inner.width)" } ?? ""
        return .framed(item.id, side: 1800, version: "\(item.pictureVersion)|\(look)")
    }

    /// "W ramie" on and off: the framed photograph laid over the work at
    /// the work's size, then the camera pulls back to the whole of it while
    /// the box takes its shape; off, the other way and the work again.
    private func toggleFrame(_ item: Item) {
        guard item.framed != nil else { return }
        if inFrame {
            withAnimation(.easeInOut(duration: 0.45)) {
                pull = 0
                wide = false
            } completion: {
                if !wide { inFrame = false }
            }
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            pull = 0
            inFrame = true
        }
        Task { @MainActor in
            await Task.yield()
            withAnimation(.easeInOut(duration: 0.45)) {
                pull = 1
                wide = true
            }
        }
    }

    /// Back to the work alone, at once (another view, another picture).
    private func leaveFrame() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            inFrame = false
            wide = false
            pull = 0
        }
    }

    /// The framed photograph fetched as the card opens, so the camera
    /// pulls back onto it rather than onto nothing.
    private func warmFramed() async {
        guard let item, item.framed != nil, let request = model.backend.request(for: framedRef(item)) else { return }
        _ = try? await ImageLoader.shared.image(for: request, maxPixel: 1800, priority: .normal)
        // CI and simulator screenshots: `-framePull 1` opens it framed
        // (`0.5` halfway through the camera's move).
        if LaunchRoute.screen == "detail", UserDefaults.standard.object(forKey: "framePull") != nil {
            let pull = UserDefaults.standard.double(forKey: "framePull")  // a launch argument comes as text
            inFrame = true
            wide = pull >= 0.5
            self.pull = CGFloat(pull)
        }
        // `-cutPart work|frame` opens "Popraw kadr" on those corners.
        if LaunchRoute.screen == "detail", UserDefaults.standard.string(forKey: "cutPart") != nil {
            correctingCut = true
        }
    }

    /// One short line under the preview.
    private var frameHint: String {
        cropping
            ? "Dotknij podglądu, żeby wykadrować obraz."
            : "Podgląd w oryginalnych kolorach. Kolory dopasowuje dopiero ekran."
    }

    /// The picture's shape: the one shown (a sharper copy's or the
    /// source's as downloaded), the museum's size, else the tile's, measured
    /// on its thumbnail by the server when the museum gives no size (V&A):
    /// without it such a work would come as landscape.
    private func aspect(_ item: Item) -> Double {
        if let cut = item.cutAspect { return cut }  // the work cut out of the photograph
        if let now = cutNow, now.id == item.id, now.image.size.height > 0 {
            return Double(now.image.size.width / now.image.size.height)  // cut on the phone, the server's coming
        }
        if let size = pictureSize, size.0 > 0, size.1 > 0 { return Double(size.0) / Double(size.1) }
        // The copy shown (a restored drawing of the work cut out is not the
        // museum photograph's shape: its corners sharp, bars beside it,
        // Mateusz 2026-11-26).
        if let copy = item.sharper, copy.width > 0, copy.height > 0 {
            return Double(copy.width) / Double(copy.height)
        }
        if let w = item.width, let h = item.height, w > 0, h > 0 { return Double(w) / Double(h) }
        return ItemPeeks.tiles[item.id]?.summary.aspectRatio ?? 4 / 3
    }

    private func titleBlock(_ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // The museum the work is in, not where its picture is from
            // ("Zdjęcie dzieła" says that); nothing while it is not known.
            let held = item.isOwnWork ? Names.ownCollection(item.own?.hangs)
                : item.kind == .artwork ? item.heldBy ?? Names.source(item.source)
                : Names.source(item.source)
            if !held.isEmpty {
                Eyebrow(held, color: Theme.vermilion)
                    .transition(.opacity)
                    .placePress(item.kind == .artwork ? item.heldAt : nil) {
                        model.searchPlace(item.heldAt ?? "", name: held)
                    }
            }
            let shown = title(item)
            let original = OriginalTitle.of(item.isFragment ? Fragments.title(item.title) : item.title, shown: shown)
            // The year on a badge at its end (Mateusz 2026-11-04, as on
            // Teraz); a photo keeps its date on a line of its own.
            let photo = item.kind == .photo
            let date = photo ? item.photoLine : nonEmpty(shownPolish?.date) ?? item.dateText
            let said = peeking ? original ?? shown : shown
            // On its side a title three lines would not hold at its size
            // has a smaller one, and three lines, whole on a tap: the
            // buttons under it stay on the screen (variant D, the
            // reviewer's note on the sketches of 2026-12-04).
            let long = sides.on && titleOver
            TitleWithYear(
                title: said,
                date: photo ? "" : date,
                font: .serif(long ? 24 : 30, weight: .semibold),
                // "Pod lupą": its picture's tiles are laid on it while the
                // full screen zooms in (a Commons tile set has places).
                zoom: item.isFragment ? nil : Fragments.depth(fragments, scale: displayScale),
                lowSide: lowSide,
                restored: item.sharper?.isPro == true,
                restoredPro: item.sharper?.isPro == true,
                cropped: item.isCropped,
                cleaned: item.cleanedShown != nil,
                painted: item.sharper?.isPainted == true
            )
                .lineLimit(long && !titleWhole ? 3 : nil)
                .fixedSize(horizontal: false, vertical: true)
                // Whether three lines hold it at 30 points, laid out
                // hidden at the column's width: guessed from its letters, a
                // title of 125 took four (run 59 on the Mac, "fold-shape-1").
                .background(alignment: .topLeading) {
                    if sides.on, titleWidth > 0 {
                        TitleFits(over: $titleOver) {
                            TitleWithYear(
                                title: said, date: photo ? "" : date, font: .serif(30, weight: .semibold),
                                zoom: item.isFragment ? nil : Fragments.depth(fragments, scale: displayScale),
                                lowSide: lowSide, restored: item.sharper?.isPro == true,
                                cropped: item.isCropped, cleaned: item.cleanedShown != nil,
                                painted: item.sharper?.isPainted == true
                            )
                        }
                        .frame(width: titleWidth, alignment: .topLeading)
                    }
                }
                // The museum's title fades into the Polish one.
                .contentTransition(.opacity)
                // Opened in Polish: a light passes over it once, a hint
                // that a hold does something. Not when Polish fades in later.
                .titleGlint(enabled: original != nil && !peeking)
                // Held: the museum's own, until held again. Tapped, a long
                // one on its side whole or in three lines again.
                .titlePeek(enabled: original != nil, peeking: $peeking, onTap: long ? {
                    withAnimation(.easeInOut(duration: 0.25)) { titleWhole.toggle() }
                } : nil)
            if let part = Fragments.label(item) { TagLabel(text: part) }
            // Nationality and years right under the name, as on Teraz.
            let bio = nonEmpty(shownPolish?.artistNote) ?? item.artistBio
            if !item.artist.isEmpty || !bio.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    if !item.artist.isEmpty {
                        // Their other works, on Discover's search.
                        // Not Text: it cut "Piotr Mondrian" short with "…" (NameText).
                        NameText(text: Names.artist(item.artist))
                            .artistPress { model.artistSearch = item.artist }
                    }
                    if !bio.isEmpty {
                        Text(bound: bio).font(.subheadline).foregroundStyle(Theme.inkSoft)
                            .contentTransition(.opacity)
                    }
                }
            }
            if photo, !date.isEmpty {
                Text(bound: date).font(.subheadline).foregroundStyle(Theme.inkSoft)
                    .contentTransition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { titleWidth = $0 }
    }

    private func title(_ item: Item) -> String {
        let title = nonEmpty(shownPolish?.title) ?? (showOriginal ? nil : earlyTitle)
            ?? (item.displayTitle.isEmpty ? "Bez tytułu" : item.displayTitle)
        // A fragment's number is on its own tag under the title.
        return item.isFragment ? Fragments.title(title) : title
    }

    private func nonEmpty(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text
    }

    /// The two ways onto the frame, side by side: now, or next; under them
    /// "Otwórz studium" once the work has a study. Keeping it (favourite,
    /// playlist, hiding it) is in the navigation bar.
    private func actions(_ item: Item) -> some View {
        VStack(spacing: 12) {
            if !model.isGuest {  // a guest sends nothing to the frame
                FittingActions(stacked: sides.on) {
                    showButton
                    queueButton(item)
                }
            }
            if studyReady { openStudyButton(item) }
        }
        .labelStyle(ActionLabelStyle())
        .animation(.easeInOut(duration: 0.2), value: studyReady)
    }

    /// "Pokaż na ramce": until the next change on a tap, longer when held.
    /// It gives way under the finger, a spinner while the picture is on its
    /// way and a tick once it went out.
    private var showButton: some View {
        // Sent while the frame sleeps: says when it shows until it does.
        let waiting = sending ? nil : model.waitingLabel(for: itemID)
        return Button {
            Task { await show(.untilNextChange) }
        } label: {
            Label {
                Text(bound: sending ? "Wysyłam…" : waiting ?? (sent == .done ? "Wysłano" : "Pokaż na ramce"))
            } icon: {
                if sending {
                    ProgressView().tint(Theme.paper)
                } else {
                    Image(systemName: waiting != nil ? "clock" : sent == .done ? "checkmark" : "photo.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
            }
        }
        .buttonStyle(ActionButtonStyle(prominent: true))
        .labelButtonMenu {
            FramesHoldMenu(itemID: itemID) {
                ForEach(HoldSpec.allCases) { spec in
                    Button(spec.label) {
                        Task { await show(spec) }
                    }
                }
            }
        }
        .disabled(saving || sending)
        .animation(.easeInOut(duration: 0.2), value: sending)
        .animation(.easeInOut(duration: 0.2), value: sent)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .sensoryFeedback(trigger: sent) { _, outcome in
            switch outcome {
            case .done: return .success
            case .failed: return .error
            case nil: return nil
            }
        }
        .task(id: sent) {
            // The tick for a moment, then the button as it was.
            guard sent == .done else { return }
            try? await Task.sleep(for: .seconds(2.5))
            sent = nil
        }
    }

    /// "Dodaj do kolejki": shown at the next change; once it is first in
    /// line, the button says so.
    private func queueButton(_ item: Item) -> some View {
        let next = model.player?.queued?.first == item.id
        return Button {
            queueTaps += 1
            Task {
                guard await saveCrop() else { return }
                await model.queueNext(itemID: item.id)
            }
        } label: {
            Label(
                next ? "Następne na ramce" : "Dodaj do kolejki",
                systemImage: next ? "checkmark" : QueueButton.symbol
            )
            .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(ActionButtonStyle())
        .disabled(next || saving || sending)
        .sensoryFeedback(.impact(weight: .light), trigger: queueTaps)
        .sensoryFeedback(.success, trigger: next) { _, now in now }
    }

    /// The work's colours as a bar in its own technique, there at once
    /// and with no shares under it (Mateusz 2026-11-12 10:47: „bez
    /// procentów”, „bez ruchu, od razu gotowy”); the flat strip for a
    /// work whose technique is none of those painted („wektorowy pasek,
    /// ale bez procentów”; a work that names no technique at all is taken
    /// for a painting since 12:25, `PaintStyle.of`), none for a sculpture
    /// („rzeźba - bez paska”).
    @ViewBuilder
    private func palette(_ item: Item) -> some View {
        let rows = ColorTag.rows(item.colorTags).filter { !$0.isEmpty }
        let bare = PaintStyle.sculpted(item)
        if !bare || !rows.isEmpty {
            palette(item, bare: bare, rows: rows)
        }
    }

    private func palette(_ item: Item, bare: Bool, rows: [[String]]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Eyebrow("Kolorystyka")
            if bare {
                EmptyView()
            } else {
                Group {
                    if let style = PaintStyle.of(item), !PaintedStrip.shares(item.colors).isEmpty {
                        PaintedStrip(swatches: item.colors, style: style, seed: Paint.seed(item.id), whole: true, relief: Paint.relief(item),
                                     contour: ContourLine(item), gold: Gold.kind(medium: item.medium, style: style))
                    } else {
                        PaletteStrip(swatches: item.colors, height: Paint.shown, cornerRadius: 6)
                    }
                }
                // Its colours, for the probe that it follows a switch.
                .accessibilityElement()
                .accessibilityLabel(Text(bound: "Pasek barw"))
                .accessibilityValue(item.colors.map(\.hex).joined(separator: " "))
                .accessibilityIdentifier("colour-bar")
            }
            // One row each, in the Kolor sheet's order: colours, accents, moods.
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(rows, id: \.self) { row in
                        FlowLayout(spacing: 6) {
                            ForEach(row, id: \.self) { tag in
                                TagLabel(text: ColorTag.name(tag), colorTag: tag)
                            }
                        }
                    }
                }
            }
        }
    }

    private func facts(_ item: Item) -> some View {
        Card {
            fact("Słowa kluczowe", keywords(item).joined(separator: ", "))
            fact("Technika", nonEmpty(shownPolish?.medium) ?? item.medium)
            if let own = item.own {
                // What he wrote of a work of his own (Mateusz 2026-11-15).
                fact("Rozmiar", own.sizeText ?? "")
                fact("Gdzie wisi", own.hangs)
                fact("Skąd", own.origin)
            }
            // In Polish once the server answers (as the museum wrote them
            // when it knows no better), not English first.
            let answered = (labels != nil && labels?.status != "waiting") || seenDone
            fact("Rodzaj", nonEmpty(labels?.classification) ?? (answered ? item.classification : ""))
            fact("Pochodzenie", nonEmpty(labels?.culture) ?? (answered ? item.culture : ""))
            fact("Kolekcja", item.museumShown)
            if item.kind == .artwork && item.look == nil {
                pictureFact(item).id("picture")
            }
            fact("Licencja", item.license)
            if item.showCount > 0 {
                fact("Na ramce", "\(item.showCount)×, ostatnio \(When.ago(item.lastShownAt) ?? "")")
            }
        }
    }

    /// The picture's long side when it is small for the frame (`LowRes`).
    /// The tile's word only when it showed the picture the card shows: a
    /// tile from before a copy was picked, or a search's (the museum's own
    /// picture), said „600 px” of Wyspiański's „Macierzyństwo” shown from
    /// a copy of 1920 × 2548 (Mateusz 2026-11-15); the card asks the server
    /// only of a work with no copy (`sharpen`), so the copy's size counts.
    /// Under 1800 px, the restorer is offered (the mark stays under 1600).
    private var restoreSide: Int {
        if let copy = item?.sharper, !copy.isRestored, restoreKnown == nil {
            let side = max(copy.width, copy.height)
            return side < LowRes.restoreLimit ? side : 0
        }
        return restoreKnown ?? lowSide ?? 0
    }

    private var lowSide: Int? {
        if let lowKnown { return lowKnown }
        let tile = ItemPeeks.tiles[itemID]?.summary
        guard let item else { return tile?.lowSide }
        if let tile, tile.picture == nil || tile.picture == (item.sharper?.itemId ?? "") { return tile.lowSide }
        if let copy = item.sharper, copy.isPlain {
            // Our own model's drawing: marked as the picture it was drawn from.
            return copy.before.map(LowRes.side)
        }
        if let copy = item.sharper { return copy.isRestored ? 0 : LowRes.side(max(copy.width, copy.height)) }
        return nil  // the own picture: the server tells (`sharpen`)
    }

    /// Where the picture is from and how large it is, and whether that is
    /// little for the frame; a tap looks for a better copy elsewhere
    /// ("Szukaj lepszej kopii").
    private func pictureFact(_ item: Item) -> some View {
        let place: String?
        var size: String?
        let restored = item.sharper?.isPro == true
        if let sharper = item.sharper, sharper.isPlain {
            // Drawn by our own model on the phone: no word of it (Mateusz
            // 2026-11-27), its museum under Kolekcja, the drawing's size.
            place = nil
            size = "\(sharper.width) × \(sharper.height) px"
        } else if let sharper = item.sharper, !restored {
            place = sharper.museum.isEmpty ? Names.source(sharper.source) : sharper.museum
            size = "\(sharper.width) × \(sharper.height) px"
        } else if let sharper = item.sharper {
            // Drawn again from the museum's picture (its museum is under
            // Kolekcja): the drawing's size, the restorer's name under it.
            place = nil
            size = "\(sharper.width) × \(sharper.height) px"
        } else {
            let source = item.museum.isEmpty ? Names.source(item.source) : item.museum
            // A later copy of the work (the museum named over the title has
            // the original): "Chromolitografia, Wellcome Collection".
            if let copy = item.reproduction, !copy.isEmpty {
                place = "\(copy), \(source)"
            } else {
                place = source
            }
            size = pictureSize.map { "\($0.0) × \($0.1) px" }
        }
        // Another copy changes the picture for everyone: the owner's to
        // pick (Mateusz 2026-11-20); the others only read the line.
        let picks = model.isOwner
        return Button { if picks { findingCopies = true } } label: {
            HStack(alignment: .firstTextBaseline) {
                Text("Zdjęcie dzieła").foregroundStyle(Theme.inkSoft)
                Spacer(minLength: 16)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(bound: [place, size].compactMap { $0 }.joined(separator: ", "))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(Theme.ink)
                        .contentTransition(.opacity)
                    if restored {
                        RestoredTag(pro: item.sharper?.isPro == true)
                    } else if item.sharper?.isChosen == true {
                        Text("wybrane przez Ciebie").font(.caption).foregroundStyle(Theme.inkSoft)
                    }
                    if !restored, let side = lowSide, side > 0 {
                        CopyTag(tag: .init(text: "Niska rozdzielczość", tone: .plain))
                    }
                }
                if picks {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            .font(.subheadline)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!picks)
        .accessibilityHint(picks ? "Szuka lepszej kopii w innych muzeach" : "")
    }

    /// CI screenshots (`-sheet playlists`): "Do playlisty" open, with one
    /// playlist ticked.
    private func openSheetForScreenshot() async {
        guard LaunchRoute.screen == "detail", let sheet = LaunchRoute.sheet, sheet.hasPrefix("playlists"),
              model.demoMode, let item, !showingPlaylists
        else { return }
        if sheet == "playlists", let first = model.playlists.first(where: { $0.kind == .manual }) {
            _ = try? await model.backend.addToPlaylist(id: first.id, itemIDs: [item.id])
            await model.refreshPlaylists()
        }
        try? await Task.sleep(for: .seconds(1))
        showingPlaylists = true
    }

    @ViewBuilder
    private func fact(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(bound: label).foregroundStyle(Theme.inkSoft)
                Spacer(minLength: 16)
                Text(bound: value).multilineTextAlignment(.trailing).foregroundStyle(Theme.ink)
                    .contentTransition(.opacity)
            }
            .font(.subheadline)
        }
    }
}

/// What the app already knows of a work before its card loads: the tile it
/// was opened from, and the card itself from the last visit. The card shows
/// them at once instead of an empty page.
@MainActor
enum ItemPeeks {
    struct Tile {
        var summary: ItemSummary
        /// The picture the tile showed, so the card asks for the same one.
        var thumb: ImageRef
    }

    private(set) static var tiles: [String: Tile] = [:]
    private(set) static var cards: [String: Item] = [:]
    /// Polish texts already seen (on "Teraz", on the card before), so the
    /// card shows them from its first frame instead of swapping them in.
    private(set) static var polish: [String: PolishText] = [:]

    static func remember(_ summary: ItemSummary, thumb: ImageRef) {
        if tiles.count > 3000 { tiles.removeAll() }
        tiles[summary.id] = Tile(summary: summary, thumb: thumb)
    }

    static func keep(_ item: Item) {
        if cards.count > 200 { cards.removeAll() }
        cards[item.id] = item
    }

    /// The work's Polish texts; nil forgets them (switched off).
    static func keep(_ text: PolishText?, for id: String) {
        if polish.count > 300 { polish.removeAll() }
        polish[id] = text
    }
}

/// Where the title and artist will be, before anything is known of them.
struct TitleSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Capsule().fill(Theme.mat).frame(width: 70, height: 9)
            Capsule().fill(Theme.mat).frame(height: 24).padding(.trailing, 60)
            Capsule().fill(Theme.mat).frame(width: 150, height: 14)
        }
        .breathing()
        .accessibilityElement()
        .accessibilityLabel("Wczytuję dzieło")
    }
}

/// The picture's place on a work's card ("Oryginał", "Na ramce" and the
/// tile's picture before the work is here): as wide as the page, as tall as
/// the picture's shape makes it, at most `maxHeight`, whatever height the
/// page offers. Under a plain `.frame(maxHeight: 460)` the picture took the
/// height the card's stack offered it, and the stack offered less as the
/// card's sections came in: the picture was the only part that gave way
/// (Mateusz 2026-11-13: "zaraz po wejściu w kartę dzieła podgląd dzieła się
/// zmniejsza i nie wypełnia właściwie pola"; The Mussel Harvest 250 × 207 pt
/// on a 400 pt page, `CardPictureLayoutTests`).
struct PictureBox: Layout {
    var maxHeight: CGFloat = 460

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let picture = subviews.first else { return .zero }
        // The page's width, never its height.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let fitted = picture.sizeThatFits(ProposedViewSize(width: width, height: maxHeight))
        return CGSize(width: width ?? fitted.width, height: min(fitted.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for picture in subviews {
            picture.place(
                at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center,
                proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
            )
        }
    }
}

extension View {
    /// See `PictureBox`.
    func pictureBox(maxHeight: CGFloat = 460) -> some View {
        PictureBox(maxHeight: maxHeight) { self }
            .frame(maxWidth: .infinity)
    }
}

/// Debug builds (tests): the sizes parts of the card were laid out at, as
/// they come (`CardPictureLayoutTests`).
enum LayoutProbe {
    nonisolated(unsafe) static var log: [String] = []
}

extension View {
    func layoutProbe(_ name: String) -> some View {
        #if DEBUG
        onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            if LayoutProbe.log.count > 500 { LayoutProbe.log.removeFirst(250) }
            LayoutProbe.log.append("\(name) \(Int(size.width))x\(Int(size.height))")
        }
        #else
        self
        #endif
    }

    /// Debug builds (tests): where on screen the view is, as it moves
    /// (`PlaylistScrollTests`).
    func framePositionProbe(_ name: String) -> some View {
        #if DEBUG
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            FramePositionProbe.frames[name] = frame
        }
        #else
        self
        #endif
    }
}

/// Debug builds (tests): the last frame on screen of the probed views.
enum FramePositionProbe {
    nonisolated(unsafe) static var frames: [String: CGRect] = [:]
}

/// The card's own way back to Galeria (`leaveToGallery`): a back button
/// of its own and the swipe from the left edge, in place of the pop's
/// slide.
/// The card's scroll: how far it is scrolled, for the glow at its top
/// (`glowLift`); and, where the card came from Galeria's whole work, how
/// far a finger has drawn it past its top, and the finger lifting
/// (`CardLeave`). One modifier on the card's body, which the compiler
/// can only just type-check as it is.
/// Whether a text wants more than three lines where it is: laid out twice,
/// hidden, in three lines and whole, and their heights compared.
private struct TitleFits<Content: View>: View {
    @Binding var over: Bool
    @ViewBuilder let content: () -> Content
    @State private var three: CGFloat = 0
    @State private var whole: CGFloat = 0

    var body: some View {
        ZStack(alignment: .topLeading) {
            content()
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { three = $0 }
            content()
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { whole = $0 }
        }
        .hidden()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
        .onChange(of: whole > three + 1, initial: true) { _, now in over = now }
    }
}

private struct CardScroll: ViewModifier {
    @Environment(\.verticalSizeClass) private var vertical
    @Binding var lift: CGFloat
    @Binding var sides: CardSides
    /// The cut or the camera over the card: upright (`Turning.coverUp`).
    let covered: Bool
    let leave: CardLeave?
    let letGo: () -> Void

    func body(content: Content) -> some View {
        scroll(content)
            .onChange(of: covered, initial: true) { _, up in Turning.coverUp = up }
            .onScrollGeometryChange(for: CardSides.self) { geometry in
                // The container is the height seen already, between the
                // bars (less its insets again, the work had some 160 points
                // of a 402 high screen: the probe's film of 2026-12-03).
                // Whether it lies on its side is the card's (`sides`): the
                // scroll's shape only for the probe (`-cardSidesByShape`).
                CardSides(geometry, on: geometry.containerSize.width > geometry.containerSize.height)
            } action: { old, now in
                GalleryLog.trace("card sides: shape on \(now.on), room \(now.room), above \(now.above), below \(now.below), down \(now.down)")
                if !now.sameShape(as: old) { CardSides.seeHome() }
                sides = now
            }
            // Nothing fades under the bar on its side: the work stands at
            // the top of its column, and a blur went over it (Mateusz
            // 2026-12-04 07:04: "Gradient zawsze musi być za tekstem").
            .scrollEdgeEffectHidden(vertical == .compact, for: .top)
    }

    @ViewBuilder
    private func scroll(_ content: Content) -> some View {
        if let leave {
            content
                .glowLift($lift)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    max(-(geometry.contentOffset.y + geometry.contentInsets.top), 0)
                } action: { _, over in
                    leave.scrolled(over: over)
                }
                .onScrollPhaseChange { before, now in
                    leave.touching = now == .interacting || now == .tracking
                    if before == .interacting, now != .interacting { letGo() }
                }
                .sensoryFeedback(.impact(weight: .medium), trigger: leave.reached)
        } else {
            content.glowLift($lift)
        }
    }
}

private struct GalleryWayBack: ViewModifier {
    let on: Bool
    let leave: () -> Void

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(on)
            .toolbar {
                if on {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Wróć", systemImage: "chevron.backward", action: leave)
                    }
                }
            }
            .gesture(SideSwipe(fromEdge: true, action: leave))
    }
}

/// The card on its side (Galeria turned, `Turning`): how it is laid out,
/// from its scroll view.
struct CardSides: Equatable {
    /// Wider than tall: two columns.
    var on = false
    /// The height seen between the bars (points).
    var room: CGFloat = 0
    /// How far the card is scrolled from its top (points; less than 0
    /// drawn down past it).
    var down: CGFloat = 0
    /// What the bar covers at the page's top (points): on its side the
    /// work's column goes up over it.
    var above: CGFloat = 0
    /// What covers the page's foot (points).
    var below: CGFloat = 0

    /// On its side the work has the screen's whole height, the tab bar
    /// folded (`TabFold`): from 12 points under the screen's top, beside
    /// the back button, to 10 over the home indicator (variant D, Mateusz
    /// 2026-12-04 15:08; 15:10: "w studium dzieła wielkość dzieła także
    /// można zwiększyć").
    static let top: CGFloat = 12
    static let foot: CGFloat = 10

    /// How far the work's column goes up over the page's top on its side.
    var lift: CGFloat { on ? max(above - Self.top, 0) : 0 }

    /// The work's column on its side: the scroll's whole height (the room
    /// between the bars and what they cover) less the margins and the home
    /// indicator. The same whether the bars are there yet or not: the
    /// page's insets come only at the end of its way in (run 52 on the
    /// Mac: none at its foot until then).
    var tall: CGFloat { max(room + above + below - Self.top - Self.foot - Self.home, 0) }

    /// The work's picture: upright no taller than on every card; on its
    /// side as tall as its column.
    var pictureMost: CGFloat {
        on ? max(tall, 160) : 460
    }

    /// The home indicator's room at the screen's foot on its side (the
    /// window's safe area, 21 points on the 18 Pro Max), as last seen.
    nonisolated(unsafe) static var home: CGFloat = 21

    /// The same page but for how far it is scrolled: the home indicator's
    /// room is not looked for again with every point (the reviewer's note).
    func sameShape(as other: CardSides) -> Bool {
        on == other.on && room == other.room && above == other.above && below == other.below
    }

    /// The home indicator's room seen again (the phone may have been
    /// upright when the page was made).
    @MainActor static func seeHome() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first?.keyWindow ?? scenes.first?.windows.first,
              window.bounds.width > window.bounds.height else { return }
        home = window.safeAreaInsets.bottom
    }

    /// As the screen is now, before the scroll view has said: the card
    /// opened on its side is laid in two columns from its first frame, and
    /// its work goes straight to its place there (its first place was the
    /// one of a card upright, far above the screen: the probe's log of
    /// 2026-12-03, "its work's place known, at -193").
    @MainActor static var now: CardSides {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first?.keyWindow ?? scenes.first?.windows.first else { return CardSides() }
        let size = window.bounds.size, safe = window.safeAreaInsets
        guard size.width > size.height else { return CardSides() }
        home = safe.bottom
        // The bar at the top, small on its side.
        return CardSides(on: true, room: size.height - safe.top - safe.bottom - 44, above: safe.top + 44, below: safe.bottom)
    }

    /// As the scroll view says it (`onScrollGeometryChange`).
    init(on: Bool = false, room: CGFloat = 0, down: CGFloat = 0, above: CGFloat = 0, below: CGFloat = 0) {
        self.on = on
        self.room = room
        self.down = down
        self.above = above
        self.below = below
    }

    init(_ geometry: ScrollGeometry, on: Bool) {
        self.init(
            on: on, room: geometry.containerSize.height,
            down: geometry.contentOffset.y + geometry.contentInsets.top,
            above: geometry.contentInsets.top, below: geometry.contentInsets.bottom
        )
    }

    /// How far down the work's column goes to stay where it is.
    var pinned: CGFloat { on ? max(down, 0) : 0 }
}

/// The card's two actions side by side, with only their icons where their
/// words do not fit (Mateusz 2026-12-03 07:15: "przy szerokich dziełach
/// tekst na guzikach się nie mieści. Dajmy wtedy same ikonki").
/// Chosen by the room, not by the words of the moment ("Wysyłam…",
/// "Wysłano" would switch the row while it sends; the reviewer's note).
struct FittingActions<Content: View>: View {
    /// One under the other, in full (the card on its side: its text's
    /// column narrower, the work wider; variant D, Mateusz 2026-12-04).
    var stacked = false
    @ViewBuilder let content: () -> Content
    @State private var narrow = false

    /// What "POKAŻ NA RAMCE" and "DODAJ DO KOLEJKI" want side by side.
    static var least: CGFloat { 330 }

    var body: some View {
        if stacked {
            VStack(spacing: 12) { content() }
                .labelStyle(ActionLabelStyle())
        } else {
            VStack(spacing: 0) {
                Color.clear
                    .frame(height: 0)
                    .onGeometryChange(for: Bool.self) { $0.size.width < Self.least } action: { narrow = $0 }
                HStack(spacing: 12) { content() }
                    .labelStyle(ActionLabelStyle(iconOnly: narrow))
            }
        }
    }
}

extension EnvironmentValues {
    /// A card shown here turns with the phone (`Turning.cardsUp`); not in a
    /// sheet, whose list under it stands upright.
    @Entry var cardTurns = true
}

/// The work's glow on its side fades out under the right column, where
/// the text is (Mateusz 2026-12-03 07:15: "gradient łuny nachodzi na teksty
/// w prawej kolumnie"); only the glow, never the work on its way.
/// One fading over the whole screen, from its left edge to its right, with
/// no line anywhere (2026-12-04 22:26: "Łuny nadal odcinają się za ostro.
/// Szczególnie widać to w trybie ciemnym. Najlepiej jeżeli łuna będzie
/// płynnie zanikać od lewej do prawej strony ekranu"; whole to the work's
/// right edge and from there down to what the text reads on in 76 points,
/// a light print's on the dark page was cut).
/// Under the text it is no stronger than the text reads on (`under`): a
/// light print's cream glow under the light text of the dark page, or a
/// dark painting's under the dark text of the light one, fades sooner, all
/// the way from the left (run 65 on the Mac: "Japanese, 1797–1858" lost
/// on a Hiroshige's).
struct GlowStopsRight: ViewModifier {
    let on: Bool
    /// Drawn back to Galeria (`CardLeave`): the glow goes out over the
    /// whole screen, as Galeria's is, while the text fades (`OverTheGlow`).
    /// (Drawn in to the gap first, in one frame or two it left a flat
    /// ground with an edge beside the work: run 65's film.)
    var leave: CardLeave?
    /// The glow's picture (`Glow.edges`), how far out it was made, and how
    /// strongly it lies on the page: what the text is read on.
    var edges: UIImage?
    var spread: CGFloat = Glow.reach
    var strength: Double = 1
    @Environment(\.colorScheme) private var scheme

    /// Past the screen's edges, whatever the glow's reach.
    static let beyond: CGFloat = 2000

    func body(content: Content) -> some View {
        let back = Double(leave?.share ?? 0)
        let under = Self.under(edges, spread: spread, strength: strength, dark: scheme == .dark)
        content.mask {
            if on {
                GeometryReader { box in
                    let around = Self.around(work: box.size.width)
                    let width = max(around.left + box.size.width + around.right, 1)
                    HStack(spacing: 0) {
                        Color.black.frame(width: Self.beyond)
                        LinearGradient(
                            stops: Self.stops(text: around.text / width, under: under, back: back),
                            startPoint: .leading, endPoint: .trailing
                        )
                        .frame(width: width)
                        Color.black.opacity(back).frame(width: Self.beyond)
                    }
                    .frame(height: box.size.height + 2 * Self.beyond)
                    .offset(x: -Self.beyond - around.left, y: -Self.beyond)
                }
            } else {
                Color.black.padding(-Self.beyond)
            }
        }
    }

    /// The work's box on its side, how far it lies from the screen's left
    /// edge and its right, and where the text's column starts (from the
    /// screen's left): the two columns from the safe area's and the card's
    /// margin (`CardColumns.spanNow`), the work in the middle of its column.
    @MainActor static func around(work: CGFloat) -> (left: CGFloat, right: CGFloat, text: CGFloat) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first?.keyWindow ?? scenes.first?.windows.first else { return (0, 0, work) }
        let span = CardColumns<EmptyView, EmptyView>.spanNow
        let column = max(work, span * 0.3)
        let aside = max(column - work, 0) / 2
        let left = window.safeAreaInsets.left + Theme.gutter + CardColumns<EmptyView, EmptyView>.clear + aside
        let right = max(window.bounds.width - left - work, 0)
        return (left, right, left + work + aside + CardColumns<EmptyView, EmptyView>.gap)
    }

    /// From the screen's left edge (0) to its right (1): half a cosine,
    /// flat at both ends, so no line shows where the glow starts fading or
    /// where it is gone. Raised to a power where under the text's start
    /// (`text` of the way) it would be stronger than `under`: the same
    /// curve, only gone sooner, from the left. Drawn back by `back`, it
    /// goes to whole everywhere.
    static func stops(text: CGFloat, under: Double, back: Double) -> [Gradient.Stop] {
        func cosine(_ t: Double) -> Double { 0.5 * (1 + cos(.pi * t)) }
        let atText = cosine(min(max(Double(text), 0.05), 0.95))
        let power = atText > under ? log(max(under, 0.01)) / log(atText) : 1
        let steps = 32
        return (0 ... steps).map { step in
            let t = Double(step) / Double(steps)
            let level = pow(cosine(t), power)
            return Gradient.Stop(color: .black.opacity(level + (1 - level) * back), location: CGFloat(t))
        }
    }

    /// How strong the glow may lie under the text's start (0…1): the most
    /// at which the text (`ink`, 4.5 : 1) and its grey lines (`inkSoft`,
    /// 3 : 1) still read on it, by the glow's colour just right of the work.
    @MainActor static func under(_ edges: UIImage?, spread: CGFloat, strength: Double, dark: Bool) -> Double {
        guard let edges, let glow = rightColour(edges, spread: spread) else { return 1 }
        let style = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        func rgb(_ colour: Color) -> SIMD3<Double> {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor(colour).resolvedColor(with: style).getRed(&r, green: &g, blue: &b, alpha: &a)
            return SIMD3(Double(r), Double(g), Double(b))
        }
        let paper = rgb(Theme.paper), ink = rgb(Theme.ink), soft = rgb(Theme.inkSoft)
        func ground(_ level: Double) -> SIMD3<Double> {
            // `Glow` lies at 0.9, premultiplied.
            let share = 0.9 * strength * level
            return paper * (1 - glow.alpha * share) + glow.colour * share
        }
        func reads(_ level: Double) -> Bool {
            let on = ground(level)
            return contrast(ink, on) >= 4.5 && contrast(soft, on) >= 3
        }
        var level = 1.0
        while level > 0.15, !reads(level) { level -= 0.05 }
        return level
    }

    static func contrast(_ one: SIMD3<Double>, _ other: SIMD3<Double>) -> Double {
        func light(_ c: SIMD3<Double>) -> Double {
            func lin(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * lin(c.x) + 0.7152 * lin(c.y) + 0.0722 * lin(c.z)
        }
        let a = light(one), b = light(other)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// The glow's mean colour (premultiplied) and cover in a strip just
    /// right of the work, the work's height: once for each glow.
    @MainActor private static var seen = NSMapTable<UIImage, NSArray>(
        keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
    )

    @MainActor static func rightColour(_ edges: UIImage, spread: CGFloat) -> (colour: SIMD3<Double>, alpha: Double)? {
        if let known = seen.object(forKey: edges) as? [Double], known.count == 4 {
            return (SIMD3(known[0], known[1], known[2]), known[3])
        }
        guard let cg = edges.cgImage else { return nil }
        let width = cg.width, height = cg.height
        guard width > 4, height > 4, width * height < 4_000_000 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        // Made `spread` of the work's longer side out on every side.
        let long = Double(max(width, height)) / (1 + 2 * Double(spread))
        let pad = Double(spread) * long
        let work = (w: Double(width) - 2 * pad, h: Double(height) - 2 * pad)
        let x0 = Int(pad + work.w), x1 = min(Int(pad + work.w + max(pad * 0.25, 2)), width)
        let y0 = Int(pad), y1 = min(Int(pad + work.h), height)
        guard x1 > x0, y1 > y0 else { return nil }
        var sum = SIMD4<Double>(repeating: 0)
        for y in y0 ..< y1 {
            for x in x0 ..< x1 {
                let i = (y * width + x) * 4
                sum += SIMD4(Double(pixels[i]), Double(pixels[i + 1]), Double(pixels[i + 2]), Double(pixels[i + 3]))
            }
        }
        let mean = sum / Double((x1 - x0) * (y1 - y0) * 255)
        if seen.count > 300 { seen.removeAllObjects() }
        seen.setObject([mean.x, mean.y, mean.z, mean.w] as NSArray, forKey: edges)
        return (SIMD3(mean.x, mean.y, mean.z), mean.w)
    }
}

/// The card's text over the work's glow, which goes on under it
/// (`GlowStopsRight`). Drawn back to Galeria the text is gone by
/// `gone` of the way, its title too, before the work on its way to the
/// screen's middle comes under it. Read here, the way back's share
/// redraws only this, not the card.
struct OverTheGlow: ViewModifier {
    let on: Bool
    let leave: CardLeave?

    static let gone: CGFloat = 0.45

    func body(content: Content) -> some View {
        let back = min((leave?.share ?? 0) / Self.gone, 1)
        content
            .opacity(on ? 1 - Double(back) : 1)
            .zIndex(on ? 2 : 0)
    }
}

/// The card's work and the rest of it: one under the other, or on its side
/// two columns, the work at the left standing still while the rest is
/// scrolled at the right (Mateusz 2026-12-03 00:10: "na pewno trzeba
/// dorobić kartę w 2 kolumnach").
struct CardColumns<Picture: View, Rest: View>: View {
    let sides: CardSides
    /// The work's shape (width over height): its column is as wide as the
    /// work is at the column's height.
    var aspect: CGFloat = 4.0 / 3.0
    /// The text's column no narrower than this (the study's `restLeast`,
    /// the card's `restStacked`).
    var textLeast: CGFloat = 320
    /// The text over the work's glow (the card's, `OverTheGlow`), till the
    /// card is drawn back by `leave`.
    var overGlow = false
    var leave: CardLeave?
    let picture: Picture
    let rest: Rest
    @State private var span = CardColumns<EmptyView, EmptyView>.spanNow

    init(
        sides: CardSides, aspect: CGFloat, restLeast: CGFloat = CardColumns<EmptyView, EmptyView>.restLeast,
        overGlow: Bool = false, leave: CardLeave? = nil,
        @ViewBuilder picture: () -> Picture, @ViewBuilder rest: () -> Rest
    ) {
        self.sides = sides
        self.aspect = aspect
        textLeast = restLeast
        self.overGlow = overGlow
        self.leave = leave
        self.picture = picture()
        self.rest = rest()
    }

    /// Between the two columns.
    static var gap: CGFloat { 28 }
    /// The work's column: as wide as the rest leaves it, the rest no
    /// narrower than its buttons want (at half of a 402 point phone's
    /// width, "Dodaj do kolejki" ran out of its box), and never more than
    /// half (Mateusz 2026-12-03 00:50: "Dzieło pokazywane z lewej powinno
    /// być możliwie największe").
    /// The text's column on its side, its buttons one under the other in
    /// full (once side by side in 380 points; Mateusz 2026-12-03 08:34:
    /// "ograniczmy podział … tak, żeby guziki zawsze miały pełny tekst").
    /// The study's: its text read in lines not much shorter than upright
    /// (362 points), the work larger than in 380 (Mateusz 2026-12-04
    /// 15:10: "w studium dzieła wielkość dzieła także można zwiększyć").
    static var restLeast: CGFloat { 320 }
    /// The card's, its buttons one under the other on its side: no
    /// narrower than "DODAJ DO KOLEJKI" in full, so a wide work has up to
    /// 60% of the width (variant D, Mateusz 2026-12-04 15:08: 459 points
    /// of the 18 Pro Max's 956, some 380 before).
    static var restStacked: CGFloat { 260 }
    /// A tall work's column is as narrow as the work, and the text has the
    /// rest (the reviewer's note of 2026-12-03: a fixed column left a
    /// portrait work an empty column round it).
    /// `width` is the two columns' own, between the card's margins (the
    /// scroll view's was wider by the safe area: the text had 240 points of
    /// a Pro Max on its side and its buttons were cut, 2026-12-03).
    static func column(
        of width: CGFloat, aspect: CGFloat, tallest: CGFloat, restLeast: CGFloat = CardColumns<EmptyView, EmptyView>.restLeast
    ) -> CGFloat {
        let most = max(min(width - restLeast - gap, width * 0.6), width * 0.3)
        return min(max(aspect * tallest, width * 0.3), most)
    }

    /// The two columns' width before they are laid out: the window's, less
    /// its safe area, the card's margins and the room by the buttons
    /// (`clear`).
    @MainActor static var spanNow: CGFloat {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.first?.keyWindow ?? scenes.first?.windows.first else { return 0 }
        return window.bounds.width - window.safeAreaInsets.left - window.safeAreaInsets.right - 2 * Theme.gutter - clear
    }

    /// On its side the back button and the folded tab bar lie at the
    /// screen's left, over the safe area and into the card's margin: the
    /// work starts 8 points right of them, its corners never under them (the
    /// reviewer's note; 7 points on the 18 Pro Max, 9 on a phone with its
    /// screen enlarged).
    @MainActor static var clear: CGFloat {
        guard let safe = TabFold.safeSide else { return 0 }
        return max(TabFold.leading(safe: safe.side) + TabFold.side + 8 - safe.side - Theme.gutter, 0)
    }

    var body: some View {
        if sides.on {
            VStack(alignment: .leading, spacing: 0) {
            // The two columns' width as it is offered, never as their
            // content makes it: measured on the columns themselves, a text
            // column wider than its share by a point (likely the switch,
            // `switcher`) made them wider, the work's column wider with
            // them, and so on: "span 792.0 ↔ 792.87" 2,100 times as
            // the card turned upright, the app never idle (run 57 on the
            // Mac, `testTurnedUprightAgain`).
            Color.clear
                .frame(height: 0)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    GalleryLog.trace("card columns: span \(width)")
                    span = width
                }
            HStack(alignment: .top, spacing: Self.gap) {
                // Less than half: the card's buttons want the room (the
                // probe's run 6: "Dodaj do kolejki" ran out of its box).
                // In the middle of the height seen, standing still.
                // From under the screen's top to over the home indicator,
                // the work in its middle (`CardSides.tall`): up over the
                // page's top by the bar's height, laid out no taller than
                // the page under it (a short card scrolled no further).
                VStack(spacing: 0) { picture }
                    .frame(minHeight: sides.tall, alignment: .center)
                    .frame(width: Self.column(of: span, aspect: max(aspect, 0.1), tallest: sides.pictureMost, restLeast: textLeast))
                    // The work's own shape known once it is here: the column
                    // goes to it, not jumps (the film of 02a6ed4f).
                    .animation(.easeInOut(duration: 0.3), value: aspect)
                    .frame(height: max(sides.tall - sides.lift, 0), alignment: .bottom)
                    .offset(y: sides.pinned)
                    .zIndex(1)
                VStack(alignment: .leading, spacing: 24) { rest }
                    .padding(.top, 8)
                    // Never wider than it is given: a content wider than
                    // its column (a width held from before) widened the two
                    // columns past the screen, the work under the back
                    // button (the study of 2026-12-04 19:20).
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    .modifier(OverTheGlow(on: overGlow, leave: leave))
                    // Scrolled up, the text goes on to the screen's top,
                    // sharp under the bar's buttons, with nothing fading
                    // (Mateusz 2026-12-04 11:46: "Niech treść przy
                    // przewijaniu dochodzi do góry ekranu. Bez gradientu").
            }
            }
            .padding(.leading, Self.clear)
        } else {
            VStack(alignment: .leading, spacing: 24) {
                picture
                rest
            }
        }
    }
}

/// What follows the work on the card, appearing after it from Galeria.
private struct RestOfCard: ViewModifier {
    let shown: Bool
    /// Seen before it is `shown`, below its place by `rise`: under the
    /// work held in Galeria, which had the card's head there.
    var placed = false
    let animation: Animation
    /// How far below its place it starts (and leaves): as far as the work
    /// is from its own.
    var rise: CGFloat = 0
    /// On its side (two columns): how far right of its place it starts.
    var aside: CGFloat = 0
    /// Drawn down again, it goes with the work to where Galeria has the
    /// whole work's head: under the work resting there (`rest`).
    var leave: CardLeave?
    var rest: CGRect?

    static let fromSide: CGFloat = 60

    func body(content: Content) -> some View {
        content
            .offset(x: shown ? 0 : aside, y: shown ? 0 : rise)
            .animation(CardArrival.move, value: shown)
            .offset(y: fall)
            .opacity(shown || placed ? 1 : 0)
            .animation(animation, value: shown)
    }

    private var fall: CGFloat {
        guard let leave, let rest, let lies = leave.home else { return 0 }
        return (rest.maxY - lies.maxY) * leave.share
    }
}
