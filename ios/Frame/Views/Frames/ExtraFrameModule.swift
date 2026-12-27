import SwiftUI

/// A further frame's page, pushed on "Ramka".
struct ExtraFrameRoute: Hashable {
    let id: String
}

/// A further frame's block on "Ramka", under the main frame's and as it
/// is (Mateusz 2026-12-26, his choice of the sketch "A: ramki jedna pod
/// drugą"), one card (`FrameCard`): its name and state, its picture in the
/// work's own colours to swipe through and to crop with a tap, the work and
/// "Następne" with its menu, moved with a finger.
struct ExtraFrameModule: View {
    @Environment(AppModel.self) private var model
    let view: ExtraFrameView
    /// Opens a work's card.
    let open: (String) -> Void
    /// The colours of the work shown here, for the page's glow.
    var lights: ([ColorSwatch]) -> Void = { _ in }

    @State private var browsed: Browsed?
    @State private var details: [String: Item] = [:]
    @State private var loadedHero: ImageRef?
    @State private var sending = false

    private var timeline: FrameTimeline {
        FrameTimeline(now: view.current?.id, history: view.history ?? [], upcoming: view.upcoming)
    }

    private var offset: Int { timeline.offset(of: browsed) }
    /// The work shown here: on the frame, or browsed to.
    private var shown: ItemSummary? { offset == 0 ? view.current : browsed?.summary }

    private var colours: [ColorSwatch] {
        guard let shown else { return [] }
        return shown.colors.isEmpty ? details[shown.id]?.colors ?? [] : shown.colors
    }

    var body: some View {
        FrameCard {
            VStack(alignment: .leading, spacing: 18) {
                FrameHead(
                    name: model.frameName(view), line: ExtraFrameState.blockSentence(view),
                    troubled: ExtraFrameState.troubled(view), marks: FrameMarks(view), route: ExtraFrameRoute(id: view.id)
                )
                hero
                controls
            }
            .frameWall(colours)
            work
            if !view.upcoming.isEmpty {
                QueueRow(target: .extra(view.id), items: view.upcoming, queued: Set(view.queued), open: open)
                    .frameShelf()
            }
        }
        .onChange(of: colours, initial: true) { _, now in lights(now) }
        .task(id: shown?.id) { await loadDetails() }
        .onChange(of: view.current?.id) { _, id in
            // The picture sent has arrived: back to "on the frame now".
            if let id, browsed?.summary.id == id { browsed = nil }
        }
    }

    // MARK: The picture

    /// Where it lies on the screen, for the crop screen's frame to fly out of.
    @State private var cropHome = CropHome()

    private var heroRef: ImageRef? {
        guard offset != 0, let browsed else { return view.pictureRef(width: 1200) }
        let id = browsed.summary.id
        return view.cutPreviewRef(itemID: id, framing: nil, version: view.tiles?[id] ?? "")
    }

    private var hero: some View {
        FramedArtwork(
            ref: heroRef, aspectRatio: view.aspect, moulding: view.moulding,
            placeholder: shown?.placeholderColor ?? Theme.matWhite,
            shadow: false, crossfade: offset == 0
        ) {
            EmptyView()
        }
        .environment(\.artImageLoaded) { ref in
            guard ref == heroRef else { return }
            withAnimation(.easeOut(duration: 0.3)) { loadedHero = ref }
        }
        .frameShadow()
        // Under the crop screen's frame while it is open: that one flies.
        .opacity(model.extraCropAway == view.id ? 0 : 1)
        .pictureTap(enabled: canCrop) {
            guard let shown else { return }
            CropScreen.present {
                model.extraCrop = ExtraCropAsk(frame: view, item: shown, home: cropHome.frame, shown: heroRef)
            }
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cropHome.frame = $0 }
        .accessibilityAddTraits(canCrop ? .isButton : [])
        .accessibilityHint(Text(canCrop ? "Otwiera kadrowanie dla tej ramki" : ""))
        .id(offset == 0 ? "now" : shown?.id ?? "")
        .overlay {
            if heroRef != nil, loadedHero != heroRef { LoadingBadge(text: "Wczytuję podgląd…") }
        }
        .frame(maxWidth: view.frame.upright ? FrameCardLook.standing(view.moulding) : .infinity)
        .modifier(BrowseSwipe(
            enabled: !sending, canGo: { timeline.canGo($0, from: offset) },
            browse: { direction in
                guard timeline.canGo(direction, from: offset) else { return }
                browsed = timeline.browsed(at: offset + direction)
            }
        ))
    }

    private var canCrop: Bool { !model.isGuest && !sending && shown != nil && loadedHero == heroRef }

    // MARK: Under it

    private var controls: some View {
        VStack(spacing: 12) {
            if offset != 0 {
                placeLine
                if !model.isGuest {
                    BrowseButtons(
                        itemID: shown?.id, target: .extra(view.id), ahead: offset > 0, sending: sending, enabled: true,
                        back: { withAnimation(.easeInOut(duration: 0.25)) { browsed = nil } },
                        skip: canSkip ? { Task { await skip() } } : nil, show: { Task { await send() } }
                    )
                    .frame(maxWidth: view.frame.upright ? 420 : .infinity)
                }
            } else {
                notes
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, -8)  // close under the frame
        .sensoryFeedback(.impact(weight: .medium), trigger: sending) { _, now in now }
    }

    private var placeLine: some View {
        let place = switch offset {
        case -1: "Poprzednio na ramce"
        case ..<0: "Wcześniej na ramce"
        case 1: "Następny w kolejce"
        default: "W kolejce, za \(offset) \(Names.changes(offset))"
        }
        let when = offset == 1 ? When.schedule(view.nextChangeAt)
            : offset < 0 ? When.past(shown.flatMap { view.historyAt?[$0.id] }) : nil
        let added = offset > 0 && shown.map { view.queued.contains($0.id) } == true ? " · dodany przez Ciebie" : ""
        let first = Text(bound: place + added).fontWeight(.semibold).foregroundStyle(Theme.wallVermilion)
        let second = Text(bound: when.map { " · \($0)" } ?? "").foregroundStyle(Theme.wallInk)
        return Text("\(first)\(second)")
            .font(.footnote)
            .multilineTextAlignment(.center)
    }

    /// Only what needs saying: batteries to change, a picture that waits.
    @ViewBuilder private var notes: some View {
        if view.batteryLow, !ExtraFrameState.empty(view) {
            NoticeRow(
                icon: "exclamationmark.triangle", color: Theme.warn,
                text: view.isPushed ? "Naładuj ramkę wkrótce" : "Wymień baterie wkrótce"
            )
        }
        if let waiting = ExtraFrameState.waiting(view) {
            NoticeRow(icon: "clock", color: Theme.wallInk, text: waiting)
        }
    }

    private var canSkip: Bool { offset > 0 && view.arranges && view.upcoming.count > 1 }

    /// The work leaves the line for this round; the one after it takes its
    /// place here.
    private func skip() async {
        guard let shown else { return }
        let place = offset
        await model.unqueue(itemID: shown.id, on: view)
        guard let now = model.extraFrame(view.id), !now.upcoming.contains(where: { $0.id == shown.id }) else { return }
        let line = FrameTimeline(now: now.current?.id, history: now.history ?? [], upcoming: now.upcoming)
        withAnimation(.easeInOut(duration: 0.25)) { browsed = line.browsed(at: place) }
    }

    private func send() async {
        guard let shown else { return }
        sending = true
        await model.show(itemID: shown.id, on: view)
        sending = false
        withAnimation(.easeInOut(duration: 0.25)) { browsed = nil }
    }

    // MARK: The work

    @ViewBuilder private var work: some View {
        if let shown {
            if let item = details[shown.id] {
                ArtworkInfo(item: item, open: { open(shown.id) }).id(shown.id).frameSection()
            } else {
                // Its name at once; the rest with the whole work.
                VStack(alignment: .leading, spacing: 12) {
                    Text(bound: shown.shownTitle.isEmpty ? "Bez tytułu" : shown.shownTitle)
                        .font(.serif(24, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(3)
                    Text(bound: ArtCard.byline(shown)).foregroundStyle(Theme.inkSoft)
                }
                .frameSection()
            }
        } else if offset == 0 {
            Text(bound: ExtraFrameState.withoutWork(view))
                .font(.serif(24, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frameSection()
        }
    }

    private func loadDetails() async {
        guard let id = shown?.id, details[id] == nil else { return }
        if let loaded = try? await model.backend.item(id: id) { details[id] = loaded }
    }
}
