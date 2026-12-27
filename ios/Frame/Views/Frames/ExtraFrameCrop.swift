import SwiftUI

/// A work to be cropped for a further frame's own shape (`AppModel.extraCrop`).
struct ExtraCropAsk: Identifiable {
    let frame: ExtraFrameView
    let item: ItemSummary
    /// The preview tapped, which the screen's frame flies out of: where it
    /// lies (global) and its picture. nil from a menu: the screen fades in.
    var home: CGRect?
    var shown: ImageRef?
    /// Each asking is a screen of its own.
    let id = UUID()
}

/// The root's cover for `AppModel.extraCrop`: a modifier of its own, as
/// the root's body with one more binding in it took the compiler on CI
/// too long to type-check.
struct ExtraCropCover: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content.fullScreenCover(item: $model.extraCrop) { ask in
            ExtraFrameCrop(ask: ask)
        }
    }
}

/// "Kadruj dla tej ramki" in the menu of a work on a further frame or in
/// its line, and "Kadruj" on the frame's page.
struct ExtraCropButton: View {
    @Environment(AppModel.self) private var model
    let frame: ExtraFrameView
    let item: ItemSummary
    var title = "Kadruj dla tej ramki"

    var body: some View {
        Button(title, systemImage: "crop") {
            CropScreen.present { model.extraCrop = ExtraCropAsk(frame: frame, item: item) }
        }
    }
}

/// A work cropped for a further frame's own shape (Mateusz 2026-12-20
/// 17:42 UTC: "Brakuje mi opcji kadrowania pod te proporcje ramki."): the
/// main frame's crop screen on that frame's canvas, 3:4 for an OpenPaper L
/// hung upright. The cut is kept with the work for frames of that shape,
/// beside the main frame's own and never in its place; until he sets one
/// the frame goes by the main frame's (the server's `frames.extra`).
struct ExtraFrameCrop: View {
    @Environment(AppModel.self) private var model
    let ask: ExtraCropAsk

    /// Its key never changes while the screen is up: the crop comes in
    /// under it (`CropScreen` closes when another picture's does).
    @State private var draft: FramingDraft
    /// The crop asked for, kept back while the frame is in flight: its
    /// windows and its preview coming in on the way slid in the frame.
    @State private var fetched: FramingView?
    @State private var flying: Bool
    /// The cut saved here: the preview under the windows is its.
    @State private var applied: FramingCrops?
    /// The preview it came from shows what is on the frame, which takes the
    /// new cut only when it wakes: nothing to fly back onto then.
    @State private var saved = false
    /// One address for this opening's previews: a picture kept from
    /// before another cut is not shown.
    @State private var opened = String(Int(Date.now.timeIntervalSince1970))

    init(ask: ExtraCropAsk) {
        self.ask = ask
        _draft = State(initialValue: FramingDraft(key: "\(ask.frame.id)|\(ask.item.id)"))
        _flying = State(initialValue: ask.home != nil)
    }

    /// The frame as the server has it now (asked again after a cut is saved).
    private var frame: ExtraFrameView { model.extraFrame(ask.frame.id) ?? ask.frame }

    var body: some View {
        CropScreen(
            itemID: ask.item.id,
            preview: preview,
            aspectRatio: ask.frame.aspect, moulding: frame.moulding, placeholder: Theme.matWhite,
            draft: $draft, save: save, home: saved ? nil : ask.home, previewLoaded: ask.shown,
            onOpen: ask.home == nil ? nil : { model.extraCropAway = ask.frame.id },
            onClose: { model.extraCrop = nil },
            automatic: {
                try await model.backend.extraFrameFraming(id: ask.frame.id, itemID: ask.item.id, automatic: true)
            },
            savedHint: hint,
            toolsToCome: (ask.frame.fits?[ask.item.id] ?? ask.frame.settingsFit(ask.item)) == "fit",
            onFlight: { sets in
                flying = sets
                settle()
            }
        )
        .standsUpright()
        .task { await load() }
    }

    /// The preview tapped until its crop came in, so the frame flies with
    /// its picture in it.
    private var preview: ImageRef {
        if draft.view == nil, let shown = ask.shown { return shown }
        return ask.frame.cutPreviewRef(itemID: ask.item.id, framing: draft.trial ?? applied, version: opened)
    }

    /// The frame shows the work or has it waiting: it is drawn again.
    private var onFrame: Bool {
        frame.current?.id == ask.item.id || frame.waiting?.id == ask.item.id
    }

    private var hint: String {
        onFrame
            ? "Po zapisaniu ramka pokaże nowy kadr, gdy się obudzi."
            : "Zapisany kadr ramka „\(model.frameName(ask.frame))” pokaże, gdy dzieło na nią trafi."
    }

    private func load() async {
        guard draft.view == nil else { return }
        do {
            let view = try await model.backend.extraFrameFraming(id: ask.frame.id, itemID: ask.item.id, automatic: false)
            fetched = view
            settle()
        } catch {
            model.show(error)
            CropScreen.present { model.extraCrop = nil }
        }
    }

    private func settle() {
        guard !flying, draft.view == nil, let fetched else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            draft = FramingDraft(saved: fetched, key: draft.key)
        }
    }

    private func save() async -> Bool {
        guard let change = draft.change else { return true }
        let shown = onFrame
        do {
            let saved = try await model.applyExtraFraming(ask.frame, itemID: ask.item.id, change)
            draft = FramingDraft(saved: saved, key: draft.key)
            applied = draft.savedCrops
            self.saved = true
            model.extraCropAway = nil
        } catch {
            model.show(error)
            return false
        }
        model.notices.done("Zapisano kadr", shown ? AppModel.extraWakeNote(frame) : nil)
        return true
    }
}
