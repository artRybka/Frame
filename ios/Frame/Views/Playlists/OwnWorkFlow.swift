import Accelerate
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import SwiftUI

/// "Dodaj własne dzieło" (Mateusz 2026-11-15, variant A with hints): from
/// the "+" in Playlisty, three steps on the whole screen. A photograph from
/// the camera, open at once with one line of advice (or from Photos beside
/// its shutter; Mateusz 2026-11-15 23:52, sketch A), the steps after it in
/// the app's own navigation bar; the work found in it by the server and cut out
/// of its frame and mount, its corners his to move; then what he knows of
/// it, with what was read off the picture (signature, date, technique) as
/// chips to take. One work at a time. "Zrób zdjęcie ponownie" on its card
/// takes the first two steps again and keeps what he wrote.
struct OwnWorkFlow: View {
    enum Mode {
        case add
        /// A new photograph of a work of his ("Zrób zdjęcie ponownie").
        case retake(Item)
        /// A further frame's chart of inks, scanned from the frame's own
        /// "Kalibracja farb" (Mateusz 2026-12-20 12:38 UTC: "Kalibrację
        /// barw w całości przeprowadź w karcie kalibracja farb. Pomiń
        /// dodawanie do galerii etc."): the camera's one photograph, from
        /// the front or a little from the side, with nothing from the
        /// sides made one with it and no corners for him to set (22:33
        /// UTC: "Trzeba zostawić zdjęcie na wprost lub pod lekkim kątem.
        /// bez składania z bocznymi. Myślę że kadrowanie może zrobić
        /// automat po znacznika w narożnych planszy."): the server finds
        /// the chart by the markers in its corners and reads the frame's
        /// inks from it. Nothing is described and nothing added to his
        /// collection. The photograph is left as its colour chart
        /// measured it (no choice of how light, the room's light not
        /// taken out by what is about the frame: the chart's own fields
        /// say whether the light was even).
        case chart(ExtraFrameView)
    }

    enum Step: Int, CaseIterable {
        case photo, cut, describe

        var name: String {
            switch self {
            case .photo: "Zdjęcie"
            case .cut: "Kadr"
            case .describe: "Opis"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let mode: Mode
    /// The work as added: its card opens. (A new photograph of a work he
    /// has is kept behind its card, `AppModel.retakeOwnWork`.)
    let done: (Item) -> Void
    /// A further frame's inks as read from the scan of its chart (`Mode.chart`).
    var read: ((InksRead) -> Void)?

    @State private var step = Step.photo
    @State private var photo: UIImage?
    @State private var incoming: OwnIncoming?
    /// The server is sending or looking at the photograph.
    @State private var finding = false
    /// The corners the server found; nil when none.
    @State private var found: [[Double]]?
    /// They are the rectangle the camera followed, not the server's answer.
    @State private var foundByCamera = false
    /// The outer edge of the work's frame found with it (on the
    /// photograph shown); nil when none was.
    @State private var frameFound: [[Double]]?
    /// The corners he went on with; nil, the photograph whole. On the
    /// photograph as taken, which the server, the merge and the LiDAR's
    /// depth go by.
    @State private var corners: [[Double]]?
    /// The same as they are on the pictures shown: where the lens's bend
    /// is known (`OwnIncoming.straight`) he sees the photograph without
    /// it, as the work will be kept, and sets the corners on that (Mateusz
    /// 2026-11-19 09:52 UTC: "prostowanie obiektywu. Czy tego także nie
    /// lepiej robić na iPhone?").
    @State private var cutShown: [[Double]]?
    @State private var cutBy = "auto"
    /// The work cut out on the phone, for the description's header.
    @State private var picture: UIImage?
    @State private var hints: OwnHints?
    @State private var readingHints = false
    @State private var text = OwnDescription()
    @State private var adding = false
    /// The LiDAR's depth of the first photograph, and the size it gave
    /// between the corners he went on with.
    @State private var depth: OwnDepth?
    @State private var measured: OwnDepth.Size?
    /// The glare taken out by the side photographs.
    @State private var merged: OwnMerged?
    /// The first photograph without it, as the server keeps it now.
    @State private var clean: UIImage?
    /// The first photograph as it was taken and the scan made of the
    /// three, both cut to the work: the page that shows what the scan gave.
    @State private var compared: (before: UIImage, after: UIImage)?
    /// The white balance he set on that page (no colour chart beside the
    /// work): 0, as taken.
    @State private var balance = 0.0
    /// A colour chart beside the work the phone read itself, in the first
    /// photograph's sensor's light (`PhoneChart`): the photographs are in
    /// its colours, and the way the side ones are put in them.
    @State private var phoneChart: PhoneChart.Made?
    /// How light he chooses the work shown where the phone set its colours
    /// by a chart (`OwnBright`; Mateusz 2026-12-05 09:08 UTC: "Ustawienie
    /// jasności - daj wybór przy każdym skanie"), and whether he is asked.
    @State private var bright = OwnBright.middle
    @State private var lightable = false
    /// The room's light across the photograph shown, told by the wall
    /// about the work as he cut it (`OwnEven`; none where no wall tells or
    /// the light is even), the photograph and the scan in even light, the
    /// two of the scan's page cut from those (Mateusz 2026-12-05 17:21
    /// UTC, of the trial on his forest: "Próba którą pokazałeś wygląda
    /// super"). It is always taken out where it was found: his to turn
    /// off on the scan's page until 2026-12-07 21:52 UTC ("przełącznik
    /// „światło jak było/wyrownanie” - nie pokazuj go, zawsze wyrównane").
    @State private var evenField: ScanCore.Even?
    @State private var evened: (photo: UIImage, clean: UIImage?)?
    @State private var comparedEven: (before: UIImage, after: UIImage)?
    /// The light fell on the work unevenly and nothing told the scan how
    /// (`OwnEven.left`): the scan's page says so.
    @State private var unevened = false
    /// A scan's photographs on their way to the server from the moment
    /// each is taken.
    @State private var sending = OwnSending()
    /// What is made of a scan's first photograph while he walks round
    /// the work.
    @State private var ahead: OwnAhead?
    /// The room's light as the scan's first photograph told it while he
    /// walked round the work (`OwnAhead.light`), and whose it is: where
    /// the wall told it surely the camera takes no pair with the flash.
    @State private var firstLight: OwnAhead.Light?
    @State private var firstLit: Data?
    /// The three photographs being made one, while he sets the corners on
    /// the first: by the phone itself (`PhoneScan`; Mateusz 2026-11-19
    /// 07:42 UTC: "Tak, składaj na iPhonie"), by the server where the
    /// phone cannot.
    @State private var merging: Task<Void, Never>?
    /// It is done with them (whether or not anything was taken out).
    @State private var mergeEnded = false
    /// The phone's scan still to be made, within the corners he sets:
    /// nothing was found on the photograph for it to go by.
    @State private var mergeLater: (([[Double]]) async -> Void)?
    /// The phone's own scan of this scan's photographs.
    @State private var scanning = OwnPhoneScan()
    /// The corners the phone's scan was made within; nil, the server made it.
    @State private var cleaned: [[Double]]?
    /// The phone's scan on its way to the server, which keeps it in the
    /// first photograph's place; `owed` until it is kept there.
    @State private var owed: OwnPhoneScan.Owed?
    @State private var delivering: Task<OwnPhoneScan.Delivery, Never>?
    /// "Dalej" was pressed in "Kadr" and the scan is not made yet.
    @State private var awaited = false
    /// "Dalej" was pressed on the scan's page.
    @State private var going = false
    @State private var findingText = "Szukam dzieła na zdjęciu…"
    /// The scan made whole on the phone and sent as one photograph once he
    /// has seen it (`OwnHere`; Mateusz 2026-12-05 13:15 UTC: "Cała obróbka
    /// na telefonie. Na serwer idzie już połączone, jedno zdjęcie."): the
    /// camera's own photographs never go to the server one by one.
    @State private var here: OwnHere?

    private var retaking: Item? {
        if case let .retake(item) = mode { return item }
        return nil
    }

    private var charting: ExtraFrameView? {
        if case let .chart(frame) = mode { return frame }
        return nil
    }

    private var steps: [Step] {
        if charting != nil { return [.photo] }
        return retaking == nil ? Step.allCases : [.photo, .cut]
    }

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .photo:
                    if ["own-scan", "own-scan2"].contains(LaunchRoute.screen) {
                        OwnScanSketch(close: back)  // the scan's camera as a scene, for screenshots
                    } else {
                        OwnCamera(
                            close: back, took: take, early: early,
                            walled: OwnPair.spared && OwnAhead.spares(firstLight),
                            inks: charting != nil,
                            finding: finding ? photo : nil, findingText: findingText
                        )
                    }
                case .cut:
                    if let compared {
                        let shown = comparedEven ?? compared
                        OwnScanResult(
                            before: shown.before, after: shown.after,
                            scanned: merged != nil,
                            doubt: merged?.doubt ?? false,
                            nothing: (merged?.replaced ?? 0) == 0,
                            sides: merged?.used ?? 2,
                            unevened: unevened,
                            balance: incoming?.chart == nil && !lightable ? $balance : nil,
                            bright: lightable ? $bright : nil,
                            again: again,
                            next: { single in
                                Task {
                                    going = true
                                    // A new photograph of a work he has: the
                                    // choice goes with it, behind the card.
                                    var kept = true
                                    if here != nil {
                                        if single { kept = await keepFirst() } else { kept = await finishHere(single: false) }
                                        if kept { _ = await cutDone() }
                                        going = false
                                        return
                                    }
                                    if single, retaking == nil { kept = await keepFirst() }
                                    if kept { _ = await cutDone(single: single) }
                                    going = false
                                }
                            },
                            busy: going
                        )
                    } else {
                        cutStep
                    }
                case .describe: describeStep
                }
            }
            .paperPage()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: back) {
                        Image(systemName: "chevron.backward")
                    }
                    .accessibilityLabel(step == steps.first ? "Zamknij" : "Wstecz")
                    .disabled(adding)
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(bound: retaking == nil ? "Własne dzieło" : "Nowe zdjęcie")
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                        Text(bound: "\(step.name) · \((steps.firstIndex(of: step) ?? 0) + 1) z \(steps.count)")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .toolbar(step == .photo || compared != nil ? .hidden : .visible, for: .navigationBar)
        }
        .task {
            OwnPhoneScan.sweep()
            await openForScreenshot()
        }
    }

    /// The arrow at the top left: a step back, out from the first.
    private func back() {
        switch step {
        case .photo: dismiss()
        case .cut: again()
        case .describe: withAnimation(.easeInOut(duration: 0.3)) { step = .cut }
        }
    }

    // MARK: 1. The photograph

    /// A scan's photographs so far (nil: begun anew), the next still to be
    /// taken: they go to the server meanwhile, and the work is looked for
    /// in the first (Mateusz 2026-11-16 16:44 UTC: "etap „łączę trzy
    /// zdjęcia, usuwam odblaski” trwa bardzo długo […] może niektóre
    /// procesy robić w tle a w międzyczasie wykonać np. Kadrowanie?"; the
    /// three were sent one after another, some 3 s each, only after the
    /// third was taken, then Opus looked for the work, 4 s).
    private func early(_ shots: OwnShots?) {
        if shots?.sides.isEmpty ?? true { sending = OwnSending() }
        // Made whole here: nothing goes before the one photograph.
        if let shots, !Self.madeHere(shots, demo: model.demoMode) { sending.send(shots, with: model.backend) }
        // What was begun of the first photograph stays while it is the
        // scan's first: a side photograph taken changes nothing of it.
        let first = shots.flatMap { Self.madeHere($0, demo: model.demoMode) ? $0.file(0) : nil }
        ahead = OwnAhead.kept(ahead, first: first)
        if first == nil || first != firstLit {
            firstLight = nil
            firstLit = first
        }
        if ahead == nil, let shots, let first {
            let begun = OwnAhead(
                file: first, raw: shots.raw, picture: Self.upright(shots.first), outline: shots.outline,
                seen: shots.chart
            )
            ahead = begun
            Task {
                let told = await begun.light.value
                // (Still the scan this photograph began.)
                if firstLit == begun.file { firstLight = told }
            }
        }
    }

    /// Back to the camera, for the photographs anew.
    private func again() {
        sending = OwnSending()
        here = nil
        merging?.cancel()
        merging = nil
        mergeLater = nil
        ahead?.drop()
        ahead = nil
        firstLight = nil
        firstLit = nil
        forget()
        withAnimation(.easeInOut(duration: 0.3)) {
            compared = nil
            step = .photo
        }
    }

    /// The photograph upright (the camera's turn drawn in), sent with the
    /// ones from the sides (what of them is not with the server yet), and
    /// the work looked for in it. Then "Kadr" at once, on the first
    /// photograph: the server makes the three one meanwhile.
    private func take(_ shots: OwnShots) {
        let image = Self.upright(shots.first)
        photo = image
        depth = shots.depth
        merged = nil
        clean = nil
        compared = nil
        balance = 0
        // (A frame's chart of inks: as the colour chart measured it.)
        bright = charting == nil ? OwnBright.middle : 0
        phoneChart = nil
        lightable = false
        evenField = nil
        evened = nil
        comparedEven = nil
        unevened = false
        merging?.cancel()
        merging = nil
        mergeLater = nil
        mergeEnded = false
        forget()
        here = nil
        finding = true
        if Self.madeHere(shots, demo: model.demoMode) {
            takeHere(shots, image: image)
            return
        }
        findingText = shots.sides.isEmpty ? "Szukam dzieła na zdjęciu…" : "Wysyłam zdjęcia…"
        Task {
            defer { finding = false }
            sending.send(shots, with: model.backend)
            do {
                // The sensor's light read for a chart first: some seconds
                // of the phone's, said while they pass.
                if shots.raw != nil {
                    findingText = "Ustawiam barwy według karty…"
                    _ = await sending.charted()
                    findingText = shots.sides.isEmpty ? "Szukam dzieła na zdjęciu…" : "Wysyłam zdjęcia…"
                }
                var sent = try await sending.photo()
                if let frame = charting {
                    // A frame's chart of inks (the demo's): read at once.
                    incoming = sent
                    await chartRead(frame)
                    return
                }
                // A chart the phone read itself: the photograph it sent is
                // in its colours, and so is what is shown from here on.
                var shots = shots
                let own = await sending.charted()
                if let own, !shots.files.isEmpty {
                    shots.files[0] = own.file
                    photo = own.shown
                    phoneChart = own
                    lightable = true
                }
                // Any of the side ones failing leaves the first photograph as it was.
                let scanned = await sending.sidesSent()
                if !shots.sides.isEmpty { findingText = "Szukam dzieła na zdjęciu…" }
                // No key, or Opus could not: he sets the corners himself.
                if let looked = await sending.looked() { sent = looked }
                // A colour chart beside the work: the server set the
                // photograph's colours by it, and that photograph is the
                // one shown from here on ("Kadr", "Na wprost", the header).
                if sent.chart != nil, own == nil,
                   let data = try? await model.backend.ownPhoto(token: sent.token, side: Int(OwnPicture.shownSide)),
                   let trued = UIImage(data: data) {
                    photo = trued
                }
                // The lens's bend is known: from here on he is shown the
                // photograph without it, as the work will be kept, and
                // the phone takes it out of the scan it makes. Where what
                // is shown cannot be straightened nothing is, and the
                // server straightens the work as before.
                if let bend = sent.straight {
                    let bowed = photo ?? image
                    let made = await Task.detached(priority: .userInitiated) {
                        OwnPicture.straight(bowed, by: bend)
                    }.value
                    if let made { photo = made } else { sent.straight = nil }
                }
                incoming = sent
                // Where the model has no answer for a rectangle, the one the
                // camera followed (Mateusz 2026-11-16: "czy to potrzebne
                // skoro mamy już dane z iPhone?"): a start nearer than the
                // photograph whole.
                let seen = sent.corners == nil && (sent.shape.isEmpty || sent.shape == "rectangle") ? shots.outline : nil
                found = Self.shown(sent.corners ?? seen, of: sent)
                foundByCamera = seen != nil
                frameFound = seen == nil ? Self.shown(sent.surround, of: sent) : nil
                if scanned {
                    let token = sent.token
                    // Within the corners the server's merge would go by:
                    // the model's, else what the camera followed. With
                    // none, or without the memory to spare, the server
                    // makes the scan as before; so it does of a
                    // photograph with a colour chart when it gives no
                    // tables of it for the phone's own photographs.
                    let charted = sent.chart != nil && own == nil
                    let may = charted ? sent.tables == true : sent.phone == true
                    let table = own?.table
                    let within = may ? PhoneScan.valid(sent.corners) ?? PhoneScan.valid(shots.outline) : nil
                    let here = within != nil && OwnPhoneScan.can(shots, size: (sent.width, sent.height))
                    let straight = sent.straight
                    merging = Task {
                        if here, let within,
                           await scanHere(
                               shots, token: token, corners: within, charted: charted, table: table, straight: straight
                           ) {
                            return
                        }
                        // He went back to the camera: nothing is asked of the server.
                        guard !Task.isCancelled else { return }
                        await merge(token: token, outline: shots.outline, trace: shots.trace)
                    }
                }
                withAnimation(.easeInOut(duration: 0.3)) { step = .cut }
            } catch {
                sending = OwnSending()
                model.show(error)
            }
        }
    }

    /// Whether the scan is made whole on the phone: always but in the demo,
    /// whose server is the app's own (Mateusz 2026-12-05 13:46 UTC:
    /// "Reasumując - serwer nigdy się tym nie zajmuje. Wszystko robi
    /// telefon."). What the phone cannot merge goes as the one photograph.
    static func madeHere(_ shots: OwnShots, demo: Bool) -> Bool { !demo }

    /// `take` where the phone makes the scan whole: the chart read in the
    /// sensor's light, the lens's bend chosen (`OwnLensChoice`), the work
    /// found by the phone's model, and the three made one meanwhile, all
    /// here, nothing asked of the server; "Kadr" on the first photograph.
    private func takeHere(_ shots: OwnShots, image: UIImage) {
        // The camera's own file; a picture with none (from Photos) drawn anew.
        guard let file = shots.file(0) ?? Self.upright(shots.first).jpegData(compressionQuality: 0.95),
              let size = PhoneScan.size(of: file)
        else {
            finding = false
            model.show(OwnHere.Failed(told: "nie udało się odczytać zdjęcia"))
            return
        }
        findingText = shots.raw != nil ? "Ustawiam barwy według karty…" : "Szukam dzieła na zdjęciu…"
        let said = OwnLensSaid.read(file, camera: shots.depth?.lens)
        Task {
            defer { finding = false }
            let began = ProcessInfo.processInfo.systemUptime
            var made = OwnHere(first: file, said: said)
            // What the app may still take, step by step (MB): a scan after
            // another had less each time, and nothing told where it went.
            var spare = ["taken": PhoneScan.spare()]
            made.raw = shots.raw
            made.camera = file
            made.sides = shots.sides.indices.compactMap { shots.file($0 + 1) }
            made.same = shots.same
            made.lamps = shots.lamps
            made.pair = shots.pair
            // (What is no number is no JSON.)
            made.taken = [
                "angles": shots.angles.map { $0.isFinite ? $0 : 0 },
                "trace": shots.trace.filter { $0.value.isFinite },
            ]
            if let outline = shots.outline { made.taken["outline"] = outline }
            if let seen = shots.chart { made.taken["chart_seen"] = seen }
            if !shots.lamps.isEmpty { made.taken["lamp"] = shots.lamps.map(\.told) }
            if let pair = shots.pair { made.taken["pair"] = pair.told }
            var shots = shots
            // What was begun of the first photograph while he walked
            // round the work (`OwnAhead`), where it is this photograph's.
            let before = ahead.flatMap { $0.file == file ? $0 : nil }
            ahead = nil
            if before != nil { made.note["ahead"] = true }
            var own: PhoneChart.Made?
            if let before {
                own = await before.chart.value
            } else if let raw = shots.raw {
                own = await Task.detached(priority: .userInitiated) {
                    try? PhoneChart.make(raw: raw, picture: file)
                }.value
            }
            if let own {
                shots.files[0] = own.file
                made.first = own.file
                photo = own.shown
                phoneChart = own
                lightable = true
                var told = own.chart.told
                told["seconds"] = (own.seconds * 100).rounded() / 100
                made.note["chart"] = told
                spare["chart"] = PhoneScan.spare()
            }
            // (A frame's chart of inks is found by the server, by the
            // markers in its corners: nothing is looked for here.)
            if charting == nil { findingText = "Szukam dzieła na zdjęciu…" }
            var spotted: OwnLocalCut.Found?
            if charting != nil {
                spotted = nil
            } else if let before {
                spotted = await before.cut.value
            } else {
                spotted = await OwnLocalCut.find(file: file, picture: Self.upright(shots.first))
            }
            // Corners that lean as the camera's outline did not are a
            // slip of the model: what the camera followed is the start.
            if let work = spotted?.work,
               !OwnLocalCut.borneOut(work, by: shots.outline, aspect: Double(size.columns) / Double(size.rows)) {
                spotted = nil
            }
            // Where the model has no answer, what the camera followed is
            // the start: a rectangle of its running picture, brought to
            // the work's own edges in the photograph taken
            // (`OwnOutlineDock`; Mateusz 2026-12-08 08:00 UTC: „Teraz to
            // chyba ogólny prostokąt złapany przed pierwszym zdjęciem?”).
            var seen: [[Double]]?
            if spotted == nil, charting == nil, let outline = shots.outline {
                seen = await OwnOutlineDock.start(outline, file: file, picture: Self.upright(shots.first))
                if let seen, seen != outline {
                    made.note["outline_docked"] = seen.map { $0.map { ($0 * 100_000).rounded() / 100_000 } }
                }
            }
            var sent = OwnIncoming(token: OwnHere.token(), width: size.columns, height: size.rows)
            sent.corners = spotted?.work
            sent.surround = spotted?.surround
            sent.shape = spotted != nil ? "rectangle" : ""
            sent.phoneCuts = true
            if let own { sent.chart = own.chart.corners }
            if let bend = said.flatMap(OwnLensChoice.bend) {
                let bowed = photo ?? image
                if let straight = await Task.detached(priority: .userInitiated, operation: {
                    OwnPicture.straight(bowed, by: bend)
                }).value {
                    photo = straight
                    sent.straight = bend
                }
            }
            made.note["ready"] = ((ProcessInfo.processInfo.systemUptime - began) * 100).rounded() / 100
            spare["ready"] = PhoneScan.spare()
            made.note["spare"] = spare
            here = made
            incoming = sent
            if let frame = charting {
                await chartRead(frame)
                return
            }
            found = Self.shown(sent.corners ?? seen, of: sent)
            foundByCamera = seen != nil
            frameFound = seen == nil ? Self.shown(sent.surround, of: sent) : nil
            if !shots.sides.isEmpty {
                let token = sent.token, table = own?.table, straight = sent.straight, whole = own?.whole
                let within = PhoneScan.valid(sent.corners) ?? PhoneScan.valid(seen) ?? PhoneScan.valid(shots.outline)
                let size = (sent.width, sent.height)
                // The scan of the three, within four corners of the work.
                let make: ([[Double]]) async -> Void = { within in
                    defer { if incoming?.token == token { mergeEnded = true } }
                    // What developing the first photograph took is given
                    // back a moment later: short of memory, the scan waits.
                    var cannot = OwnPhoneScan.cannot(shots, size: size)
                    var waited = 0
                    while case .memory = cannot, waited < OwnPhoneScan.memoryWaits, !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        waited += 1
                        cannot = OwnPhoneScan.cannot(shots, size: size)
                    }
                    if let cannot {
                        unmerged(cannot.told, token: token)
                        return
                    }
                    let scanning = self.scanning, heat = ProcessInfo.processInfo.thermalState
                    spared("merge")
                    guard let scan = await scanning.make(
                        shots, corners: within, table: table, straight: straight, whole: whole
                    )
                    else {
                        unmerged(scanning.failed ?? "the scan could not be made", token: token)
                        return
                    }
                    guard incoming?.token == token, !Task.isCancelled else { return }
                    if waited > 0 { here?.note["waited"] = waited }
                    await scanMade(scan, by: scanning, token: token, heat: (heat, ProcessInfo.processInfo.thermalState))
                    spared("merged")
                }
                if let within {
                    merging = Task { await make(within) }
                } else {
                    // Neither the model nor the camera found the work:
                    // the scan is made within his corners, once he has
                    // set them (his still life of 2026-12-06 14:08 UTC
                    // went on with its reflections: "nie połączył 3
                    // obrazów").
                    mergeLater = make
                }
            }
            withAnimation(.easeInOut(duration: 0.3)) { step = .cut }
        }
    }

    /// A further frame's chart of inks (`Mode.chart`): the one photograph
    /// goes to the server as it is, which finds the chart by its markers
    /// and reads the frame's inks from it, keeping no work of it. Not
    /// read: said on a card, and the camera is his for another (the
    /// photograph waits with the server no longer).
    private func chartRead(_ frame: ExtraFrameView) async {
        findingText = "Czytam farby z planszy…"
        guard await finishHere(single: true), let token = incoming?.token,
              let inks = await model.readExtraFrameInks(frame, token: token, charted: lightable)
        else {
            again()
            return
        }
        read?(inks)
        dismiss()
    }

    /// The side photographs were not made one with the first: why, with
    /// what goes to the server of the scan (its `unmerged`), so that the
    /// next one that stays with its reflections says what stopped it.
    private func unmerged(_ why: String, token: String) {
        guard incoming?.token == token, !Task.isCancelled else { return }
        here?.note["unmerged"] = why
    }

    /// What the app may still take at `step` of the scan, into its note.
    private func spared(_ step: String) {
        var all = here?.note["spare"] as? [String: Int] ?? [:]
        all[step] = PhoneScan.spare()
        here?.note["spare"] = all
    }

    /// The scan he saw made whole (the one photograph where he chose it:
    /// `single`) and sent to the server, before anything goes on from it.
    /// False, and a word of it, where it could not be.
    private func finishHere(single: Bool) async -> Bool {
        spared("finish")
        guard var made = here, let waiting = incoming else { return true }
        let scan = single ? nil : made.made?.picture
        let bend = waiting.straight
        let balance = lightable ? 0 : self.balance
        let bright = lightable ? self.bright : nil
        let first = made.first, mergedStraight = made.made?.straight
        let light = evenField
        // Pixel for pixel where the phone kept them so: the chart's
        // colours' picture (only where that is the first), the merge's.
        let firstWhole = phoneChart.flatMap { $0.file == first ? $0.whole : nil }
        let mergedWhole = scan != nil ? made.made?.whole : nil
        guard let finished = await Task.detached(priority: .userInitiated, operation: {
            OwnFinish.make(
                first: first, merged: scan, mergedStraight: mergedStraight, bend: bend, balance: balance,
                bright: bright, even: light, firstWhole: firstWhole, mergedWhole: mergedWhole
            )
        }).value
        else {
            model.show(OwnHere.Failed(told: "nie udało się przygotować zdjęcia"))
            return false
        }
        var told: [String: Any] = ["shape": waiting.shape]
        // A frame's chart of inks: the server makes no work's pictures of it.
        if charting != nil { told["no_work"] = true }
        if let corners = waiting.corners { told["corners"] = corners }
        if let surround = waiting.surround { told["surround"] = surround }
        if let said = made.said { told["lens"] = said.json }
        if let by = finished.straight { told["straight"] = by.told }
        var note = made.note
        note["single"] = single
        note["finish"] = (finished.seconds * 100).rounded() / 100
        note["bytes"] = finished.file.count
        if lightable { note["bright"] = bright } else { note["balance"] = balance }
        // The room's light as the wall told it, and whether it was taken out.
        if let evenField {
            note["light"] = evenField.told
            note["evened"] = finished.evened
        }
        if unevened { note["unevened"] = true }
        // The corners the light was looked for by (his, on the photograph
        // shown) and the frame's: what the scan's making is tested on.
        if let cutShown {
            var cut: [String: Any] = ["work": cutShown, "by": cutBy]
            if let frameFound { cut["frame"] = frameFound }
            note["cut"] = cut
        }
        // What the first photograph told of it while he walked round the
        // work, and whether that is what was gone by.
        if let firstLight { note["first_light"] = firstLight.told }
        told["note"] = note
        guard let body = try? JSONSerialization.data(withJSONObject: told, options: [.sortedKeys]) else { return false }
        do {
            let kept = try await model.backend.sendOwnFinished(finished.file, finished: body)
            // He may have gone back to the camera meanwhile.
            guard incoming?.token == waiting.token else { return false }
            made.kept = kept.token
            here = made
            // What it was made of, after it and in no one's way.
            var noted = told
            noted.merge(made.taken) { said, _ in said }
            let app = Bundle.main.infoDictionary ?? [:]
            noted["app"] = "\(app["CFBundleShortVersionString"] ?? "?") (\(app["CFBundleVersion"] ?? "?"))"
            noted["phone"] = ScanTrial.model
            if let table = phoneChart?.table { noted["table"] = table.map { (Double($0) * 100_000).rounded() / 100_000 } }
            if let camera = made.camera, JSONSerialization.isValidJSONObject(noted),
               let note = try? JSONSerialization.data(withJSONObject: noted, options: [.sortedKeys]) {
                OwnSources(
                    raw: made.raw, first: camera, sides: made.sides, same: made.same, lamps: made.lamps, pair: made.pair,
                    trued: phoneChart != nil ? made.first : nil, merged: made.made?.picture, note: note
                ).send(token: kept.token, by: model.backend)
            }
            // From here on the server's: the hints, the work added.
            incoming?.token = kept.token
            return true
        } catch {
            model.show(error)
            return false
        }
    }

    /// The side photographs laid over the first on the server; where they
    /// took a glare out, the photograph as the server keeps it now. Any
    /// of it failing leaves the first photograph as it was, with nothing
    /// to choose between.
    private func merge(token: String, outline: [[Double]]?, trace: [String: Double]) async {
        defer { if incoming?.token == token { mergeEnded = true } }
        guard let done = try? await model.backend.mergeOwnPhotos(token: token, outline: outline, trace: trace), done.used > 0
        else { return }
        var made: UIImage?
        if done.replaced > 0 {
            // For the screen: whole, it is 48 MP.
            guard let data = try? await model.backend.ownPhoto(token: token, side: Int(OwnPicture.shownSide)),
                  let image = UIImage(data: data)
            else { return }
            made = image
            // The server's scan is of the photographs as taken (it
            // straightens the work as it is added): shown as the rest is.
            if let bend = incoming?.straight, incoming?.token == token {
                made = await Task.detached(priority: .userInitiated) {
                    OwnPicture.straight(image, by: bend)
                }.value ?? image
            }
        }
        // He may have gone back to the camera meanwhile.
        guard incoming?.token == token, !Task.isCancelled else { return }
        clean = made
        merged = done
    }

    /// The scan made by the phone of its camera's own photographs, shown
    /// as soon as it is made (some 5 s; the server was 34 s at it) and
    /// sent to the server meanwhile. False when the phone could not make
    /// it: the server then does.
    private func scanHere(
        _ shots: OwnShots, token: String, corners: [[Double]], charted: Bool, table: [Float]?, straight: OwnBend?
    ) async -> Bool {
        let scanning = self.scanning, heat = ProcessInfo.processInfo.thermalState
        // A colour chart beside the work: the phone's own photographs are
        // put in its colours first, by what the server read of it.
        var chart: Data?
        if charted {
            guard let given = try? await model.backend.ownChartTables(token: token) else { return false }
            chart = given
        }
        guard let made = await scanning.make(shots, corners: corners, chart: chart, table: table, straight: straight)
        else { return false }
        // He may have gone back to the camera meanwhile.
        guard incoming?.token == token, !Task.isCancelled else { return true }
        await scanMade(made, by: scanning, token: token, heat: (heat, ProcessInfo.processInfo.thermalState))
        if incoming?.token == token { mergeEnded = true }
        return true
    }

    /// What the phone made of the scan: the first photograph without its
    /// reflections shown (small, for the screen), and the whole of it on
    /// its way to the server.
    private func scanMade(
        _ made: PhoneScan.Made, by scanning: OwnPhoneScan, token: String,
        heat: (before: ProcessInfo.ThermalState, after: ProcessInfo.ThermalState)
    ) async {
        var shown: UIImage?
        if made.note.used > 0, let picture = made.picture {
            // For the screen: whole, it is 48 MP.
            shown = await Task.detached(priority: .userInitiated) { OwnPicture.shown(picture) }.value
        }
        guard let incoming, incoming.token == token, !Task.isCancelled else { return }
        cleaned = made.corners
        clean = shown
        merged = made.note.used > 0
            ? OwnMerged(
                token: token, width: incoming.width, height: incoming.height, used: made.note.used,
                replaced: made.picture == nil ? 0 : made.note.removed, doubt: made.note.doubt
            )
            : nil
        if here != nil {
            // Made whole here: kept for "Dalej", what the phone noted of it with it.
            here?.made = made
            let told = PhoneScan.told(made, trace: scanning.trace, heat: heat)
            here?.note["scan"] = try? JSONSerialization.jsonObject(with: told)
            return
        }
        owed = OwnPhoneScan.Owed(
            token: token, note: PhoneScan.told(made, trace: scanning.trace, heat: heat), picture: made.picture,
            outline: scanning.outline, trace: scanning.trace
        )
        deliver()
    }

    /// The phone's scan sent to the server, after any sent before it: the
    /// later one is the one kept.
    private func deliver() {
        guard let owed else { return }
        let backend = model.backend, before = delivering
        delivering = Task {
            _ = await before?.value
            return await OwnPhoneScan.deliver(owed, with: backend)
        }
    }

    /// Whether the server keeps the scan he saw, before anything goes on
    /// from it. What is left of sending it is waited for; lost on the
    /// way, it is sent once more; not taken by the server, the server
    /// makes the scan of the photographs it has, as before.
    private func delivered() async -> Bool {
        guard let owed, let sent = delivering else { return true }
        var how = await sent.value
        if case .lost = how {
            deliver()
            how = await delivering?.value ?? how
        }
        // He may have gone back to the camera meanwhile.
        guard self.owed?.token == owed.token else { return false }
        switch how {
        case .kept:
            self.owed = nil
            delivering = nil
            return true
        case .refused:
            self.owed = nil
            delivering = nil
            cleaned = nil
            clean = nil
            merged = nil
            await merge(token: owed.token, outline: owed.outline, trace: owed.trace)
            return true
        case let .lost(told):
            model.show(OwnPhoneScan.Lost(told: told))
            return false
        }
    }

    /// The phone's scan let go of: its photographs, and what was owed
    /// the server of it.
    private func forget() {
        scanning.clear()
        scanning = OwnPhoneScan()
        cleaned = nil
        owed = nil
        delivering = nil
    }

    // MARK: 2. The cut

    private var cutNote: String {
        if let shape = incoming?.shape, !shape.isEmpty, shape != "rectangle" {
            return "To dzieło nie jest prostokątem, więc zostaje całe zdjęcie. Możesz je przyciąć sam."
        }
        if awaited { return "Jeszcze chwila: kończę łączyć trzy zdjęcia i usuwać odblaski…" }
        let chart = incoming?.chart != nil ? "Barwy ustawione według wzornika. " : ""
        let cleaned = merged.map { $0.replaced > 0 && $0.doubt != true } ?? false
        // Made here and not made one: said, for the photographs to be
        // taken again (it went on in silence, the reflections with it).
        let alone = here != nil && merged == nil && merging != nil && mergeEnded
        let stays = "Nie udało się połączyć zdjęć z boków, więc odblaski zostają. Możesz zrobić zdjęcia jeszcze raz. "
        let later = "Nie znalazłem dzieła na zdjęciu. Ustaw narożniki, a połączę trzy zdjęcia i usunę odblaski. "
        // (Of two where one side photograph did not come out.)
        let glare = chart + (cleaned ? "Odblaski usunięte z \(merged?.used == 1 ? "dwóch" : "trzech") zdjęć. "
            : merged == nil && merging != nil && !mergeEnded ? "W tle łączę trzy zdjęcia i usuwam odblaski. "
            : merged == nil && mergeLater != nil ? later
            : alone ? stays : "")
        if foundByCamera { return glare + "Zaznaczyłem to, co widział aparat. Popraw narożniki, jeśli trzeba." }
        if found != nil, frameFound != nil {
            return glare + "Zaznaczyłem dzieło i jego ramę. Popraw narożniki, jeśli trzeba."
        }
        if found != nil { return glare + "Zaznaczyłem dzieło. Ramę dodasz w „Rama”, jeśli trzeba." }
        return glare + "Nie znalazłem dzieła na zdjęciu. Ustaw narożniki sam."
    }

    @ViewBuilder
    private var cutStep: some View {
        if let photo, let incoming {
            CutEditor(
                photo: .local(photo), aspect: incoming.aspect, corners: found, frame: frameFound,
                saveTitle: retaking == nil ? "Dalej" : "Zapisz", savesUnchanged: true,
                note: cutNote,
                cancel: again
            ) { chosen, frame, frameMoved in
                await cutChosen(chosen, frame: frame, frameMoved: frameMoved)
            }
        }
    }

    private func cutChosen(_ chosen: [[Double]], frame: [[Double]]?, frameMoved: Bool) async -> Bool {
        let whole = chosen == [[0, 0], [1, 0], [1, 1], [0, 1]]
        // Set on the photograph shown; said as on the one taken.
        cutShown = whole ? nil : chosen
        corners = whole ? nil : incoming.flatMap { Self.taken(chosen, of: $0) } ?? chosen
        cutBy = chosen == found ? "auto" : "owner"
        guard let waiting = incoming else { return false }
        // The frame he set, or took away ("Rama", "Bez ramy"): kept by
        // the server for the work added (its `_surround`), as on the
        // photograph taken.
        if frameMoved, here != nil {
            frameFound = frame
            incoming?.surround = corners != nil ? Self.taken(frame, of: waiting) : nil
        } else if frameMoved, let corners {
            frameFound = frame
            try? await model.backend.ownFound(
                token: waiting.token, corners: corners, surround: Self.taken(frame, of: waiting), owner: true
            )
        }
        // The scan is made while he sets the corners; what is left of
        // that is waited for here, under a word of it.
        if let merging {
            awaited = !mergeEnded
            await merging.value
            awaited = false
        }
        // Nothing was found for the scan to go by: it is made now,
        // within his corners.
        if merged == nil, let later = mergeLater, let token = incoming?.token {
            mergeLater = nil
            if let his = PhoneScan.valid(corners) {
                awaited = true
                await later(his)
                awaited = false
                if merged != nil { here?.note["late"] = true }
            } else {
                unmerged("no four corners of the work to go by", token: token)
            }
        }
        // His corners reach beyond what the phone's scan cleaned: it is
        // made once more within them, for him to see (the server does so
        // only as the work is added: its `_again`, which still does when
        // the phone cannot).
        if merged != nil, let had = cleaned, let token = incoming?.token, let his = PhoneScan.valid(corners),
           PhoneScan.beyond(his, cleaned: had) {
            awaited = true
            let scanning = self.scanning, heat = ProcessInfo.processInfo.thermalState
            if let made = await scanning.again(corners: his), made.note.used > 0 {
                await scanMade(made, by: scanning, token: token, heat: (heat, ProcessInfo.processInfo.thermalState))
            }
            awaited = false
        }
        await lightFound()
        if merged != nil, let photo {
            // What the scan gave: the work alone, as he cut it (the same
            // twice where the side photographs took nothing off).
            let both = (OwnPicture.cut(photo, corners: cutShown), OwnPicture.cut(clean ?? photo, corners: cutShown))
            comparedEven = evened.map {
                (
                    before: OwnPicture.cut($0.photo, corners: cutShown),
                    after: OwnPicture.cut($0.clean ?? $0.photo, corners: cutShown)
                )
            }
            withAnimation(.easeInOut(duration: 0.3)) { compared = both }
            return true
        }
        if incoming?.chart == nil || lightable, let photo {
            // No colour chart beside it: the work alone, for him to set
            // its white balance by; one the phone read: for him to choose
            // how light it is shown.
            let one = OwnPicture.cut(photo, corners: cutShown)
            if let evened {
                let lit = OwnPicture.cut(evened.photo, corners: cutShown)
                comparedEven = (lit, lit)
            }
            withAnimation(.easeInOut(duration: 0.3)) { compared = (one, one) }
            return true
        }
        return await cutDone()
    }

    /// The room's light looked for by the wall about the work as he cut
    /// it (`OwnEven`), where the scan is made whole here, and the
    /// photograph and the scan he is shown put in even light: the scan's
    /// page shows them so, and the one photograph is made so. It is
    /// looked for in the scan of the three where there is one: a mount
    /// under glass with the room's reflections on it was too far off any
    /// field to tell the light (his cows of 2026-12-06). Where no wall
    /// and no mount tells it, the scan's pair does (`OwnPairLight`: the
    /// work without the phone's lamp and with its flash).
    private func lightFound() async {
        evenField = nil
        evened = nil
        comparedEven = nil
        unevened = false
        let staged = LaunchRoute.screen == "own-bright" && UserDefaults.standard.bool(forKey: "scanEven")
        guard here != nil || staged, let photo, let work = cutShown, let waiting = incoming else { return }
        let surround = OwnEven.held(frameFound, about: work), chart = Self.shown(waiting.chart, of: waiting)
        let clean = self.clean, pair = here?.pair
        // The first photograph's light as it was before a picture was
        // made of it, and the corners as they are on that photograph.
        let raw = phoneChart?.light
        let asTaken = (
            work: Self.taken(work, of: waiting) ?? work, surround: Self.taken(surround, of: waiting),
            chart: waiting.chart
        )
        // What the wall told in the first photograph, while he walked on.
        let spared = OwnPair.spared && OwnAhead.spares(firstLight)
        typealias Found = (ScanCore.Even, UIImage, UIImage?)
        // (What the pair and the wall said goes as JSON: it crosses from
        // the task.)
        let (made, lamp, wall, found) = await Task.detached(priority: .userInitiated) { () -> (Found?, Data?, Data?, Bool) in
            // The wall is read twice, the second time from a little
            // further out: a canvas's shadow lies nearest it.
            let told = OwnEven.twice(in: clean ?? photo, work: work, surround: surround, chart: chart)
            var field = told.field
            var noted: [String: Any] = ["sure": told.sure]
            if let field { noted["spread"] = field.spread }
            var lamp: Data?
            // The phone's lamp, where the scan has its pair: alone where
            // no wall and no mount tells the light, a second witness
            // beside a wall's word (`OwnEven.chosen`).
            if let pair, field?.border != true {
                let asked = OwnEven.asked(in: clean ?? photo, work: work, chart: chart, by: pair)
                var said = asked.said
                if let wall = field {
                    said["wall"] = wall.spread
                    if let other = asked.field, let apart = OwnEven.apart(wall, other, work: work) {
                        said["apart"] = (apart * 1000).rounded() / 1000
                    }
                }
                field = OwnEven.chosen(field, lamp: asked.field, work: work)
                said["taken"] = field?.lamp ?? false
                lamp = try? JSONSerialization.data(withJSONObject: said)
            }
            // The wall told it surely in the first photograph (no pair
            // was taken for that) and the scan made of the three tells
            // nothing, or its wall not surely (the three made one move a
            // shadow's edge): the first photograph's own wall, by the
            // same corners, where that tells it.
            if spared, pair == nil, clean != nil, field?.border != true, field == nil || !told.sure {
                let first = OwnEven.twice(in: photo, work: work, surround: surround, chart: chart)
                if let one = first.field, !one.border, field == nil || first.sure {
                    field = one
                    noted["first"] = true
                }
            }
            // Nothing told it: a wall lit past the picture's white (the
            // chart's) shows nothing of its light in a picture, and the
            // same wall is read in the photograph's light as it was
            // (his Girl with a Pearl of 2026-12-08 under a lamp from the
            // left; Mateusz 17:23 UTC: "Spróbuj zadziałać w obydwu
            // sytuacjach").
            if field == nil, let raw {
                let lit = OwnEven.twice(
                    light: raw, work: asTaken.work, surround: asTaken.surround, chart: asTaken.chart
                )
                if let one = lit.field {
                    field = one
                    noted["raw"] = true
                    noted["sure"] = lit.sure
                    noted["spread"] = one.spread
                    noted["left"] = one.left
                }
            }
            let wall = try? JSONSerialization.data(withJSONObject: noted)
            // (Whether anything told the scan's light at all.)
            let found = field != nil
            // (`-scanEven YES`: a light made up, for the screenshots.)
            if staged, !OwnEven.uneven(field) {
                field = ScanCore.Even(
                    light: [0, -0.35, -0.55, 0, 0, 0], red: [0, 0, 0], blue: [0, 0, 0], at: [0.5, 0.5],
                    left: 0.02, sides: 4, spread: 1.6
                )
            }
            guard let field, OwnEven.uneven(field), let lit = OwnEven.applied(photo, by: field) else {
                return (nil, lamp, wall, found)
            }
            guard let clean else { return ((field, lit, nil), lamp, wall, found) }
            guard let scan = OwnEven.applied(clean, by: field) else { return (nil, lamp, wall, found) }
            return ((field, lit, scan), lamp, wall, found)
        }.value
        guard incoming?.token == waiting.token else { return }
        // The first photograph's wall said the light differs, and nothing
        // told the scan made how: he is told it stayed (his Girl with a
        // Pearl of 2026-12-08).
        unevened = OwnEven.left(first: firstLight?.field?.spread, told: found)
        if let lamp, let said = try? JSONSerialization.jsonObject(with: lamp) { here?.note["lamp"] = said }
        if let wall, let said = try? JSONSerialization.jsonObject(with: wall) { here?.note["wall"] = said }
        guard let made else { return }
        evenField = made.0
        evened = (photo: made.1, clean: made.2)
    }

    /// "Na wprost" on "Skan gotowy": the server keeps the first
    /// photograph as it was taken, and so does the rest of the way.
    private func keepFirst() async -> Bool {
        guard let token = incoming?.token else { return false }
        // Made whole here: the photograph from the front is the one sent.
        if here != nil {
            guard await finishHere(single: true) else { return false }
            clean = nil
            merged = nil
            evened?.clean = nil
            return true
        }
        // The server keeps the scan's photographs with the scan: that first.
        guard await delivered() else { return false }
        do {
            try await model.backend.keepOwnFirstPhoto(token: token)
        } catch {
            model.show(error)
            return false
        }
        clean = nil
        merged = nil
        return true
    }

    /// The corners are his and the scan (if any) seen: on to what he
    /// knows of the work, or the new photograph kept in the old one's
    /// place.
    private func cutDone(single: Bool = false) async -> Bool {
        guard let incoming else { return false }
        // The phone's scan is with the server before the work is made of it.
        guard await delivered() else { return false }
        if let item = retaking {
            // The server is some seconds at it: the card says so meanwhile.
            model.retakeOwnWork(
                itemID: item.id,
                OwnPhotoCut(
                    token: incoming.token, corners: corners, by: cutBy, shape: incoming.shape,
                    balance: here != nil || incoming.chart != nil || lightable ? 0 : balance,
                    bright: here == nil && lightable ? bright : nil
                ),
                single: single
            )
            dismiss()
            return true
        }
        let lit = evened
        if let shown = lit.map({ $0.clean ?? $0.photo }) ?? clean ?? photo {
            let cut = OwnBalance.tinted(OwnPicture.cut(shown, corners: cutShown), balance: balance)
            picture = lightable ? OwnBright.lit(cut, bright: bright) : cut
        }
        // The LiDAR's size between his corners (none for the photograph whole).
        measured = corners.flatMap { depth?.size($0) }
        withAnimation(.easeInOut(duration: 0.3)) {
            compared = nil
            step = .describe
        }
        readHints()
        return true
    }

    /// What can be read off the work (Sonnet, about a grosz): the chips
    /// come in while he writes. None without a key, and no word of it.
    private func readHints() {
        guard let incoming, hints == nil, !readingHints else { return }
        readingHints = true
        Task {
            defer { readingHints = false }
            if let read = try? await model.backend.ownHints(token: incoming.token, corners: corners), !read.isEmpty {
                withAnimation(.easeOut(duration: 0.3)) { hints = read }
            }
        }
    }

    // MARK: 3. The description

    private var describeStep: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    OwnDescriptionForm(
                        text: $text, picture: picture, aspect: picture.map { Double($0.size.width / max($0.size.height, 1)) },
                        hints: hints, readingHints: readingHints, places: places, measured: measured,
                        authors: authors, scroller: proxy
                    )
                    .pageWidth()
                    .padding(.horizontal, Theme.gutter)
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: text.hangs) { _, hangs in
                    // CI screenshots: the lower fields, filled.
                    guard LaunchRoute.scroll == "filled", !hangs.isEmpty else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(400))
                        withAnimation(nil) { proxy.scrollTo("size", anchor: .center) }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await add() }
                } label: {
                    if adding { ProgressView() } else { Text("Dodaj") }
                }
                .disabled(adding)
            }
        }
    }

    /// Where his other works hang: chips under "Gdzie wisi".
    private var places: [String] {
        var seen = Set<String>()
        return model.ownWorks.compactMap { $0.own?.hangs }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Who made his other works: offered while he writes the author.
    private var authors: [String] {
        // CI screenshots: the demo has no works of his yet.
        if model.demoMode, LaunchRoute.scroll == "author" { return ["Claude Monet", "Camille Pissarro"] }
        return OwnAuthors.known(model.ownWorks)
    }

    private func add() async {
        guard let incoming else { return }
        adding = true
        defer { adding = false }
        do {
            let item = try await model.backend.addOwnWork(
                NewOwnWork(
                    token: incoming.token, corners: corners, by: cutBy, shape: incoming.shape,
                    balance: here != nil || incoming.chart != nil || lightable ? 0 : balance,
                    bright: here == nil && lightable ? bright : nil,
                    text: text.trimmed
                )
            )
            model.ownWorkChanged(item)
            model.notices.info("Dodane do kolekcji", item.title.isEmpty ? "Bez tytułu" : item.title)
            done(item)
            dismiss()
        } catch {
            model.show(error)
        }
    }

    // MARK: Screenshots

    /// `-screen own-cut|own-describe` (demo): the demo's photograph taken,
    /// the flow at that step.
    private func openForScreenshot() async {
        let screens = ["own-cut", "own-balance", "own-bright", "own-describe", "own-card"]
        guard model.demoMode, screens.contains(LaunchRoute.screen), photo == nil,
              let demo = DemoOwn.photo()
        else { return }
        take(OwnShots(first: demo))
        guard LaunchRoute.screen != "own-cut" else { return }
        for _ in 0 ..< 50 where step != .cut { try? await Task.sleep(for: .milliseconds(200)) }
        guard step == .cut else { return }
        // As though the phone had read a chart beside the work (the demo
        // has no sensor's light): how light, as `-scanBright` sets it.
        if LaunchRoute.screen == "own-bright" {
            lightable = true
            bright = OwnBright.launched
        }
        _ = await cutChosen(DemoOwn.work, frame: nil, frameMoved: false)
        // The page with the white balance (the demo has no colour chart),
        // as set by `-scanBalance`; the later screens go on from it.
        balance = OwnBalance.launched
        guard !["own-balance", "own-bright"].contains(LaunchRoute.screen) else { return }
        if compared != nil { _ = await cutDone() }
        if LaunchRoute.scroll == "measured" { measured = OwnDepth.Size(heightCm: 65, widthCm: 81) }
        if LaunchRoute.scroll == "filled" || LaunchRoute.screen == "own-card" {
            try? await Task.sleep(for: .seconds(2))
            text.title = "Spacer po klifie"
            text.artist = "Claude Monet"
            text.dateText = "1882"
            text.technique = "olej"
            text.support = "płótno"
            text.heightCm = 65
            text.widthCm = 81
            text.hangs = "Salon"
            text.origin = "Prezent od dziadka"
        }
        if LaunchRoute.scroll == "author" {
            // A title of two lines, and the author as he begins to write it.
            try? await Task.sleep(for: .seconds(2))
            text.title = "Spacer po klifie w Pourville, wczesne lato"
            text.artist = "Cla"
        }
        if LaunchRoute.screen == "own-card" {
            try? await Task.sleep(for: .seconds(1))
            await add()  // the card opens
        }
    }

    /// Corners on a photograph as taken (the server's, the camera's) as
    /// they are on the photograph shown: without its lens's bend where
    /// that is known (the server's `lens.moved`).
    static func shown(_ corners: [[Double]]?, of incoming: OwnIncoming) -> [[Double]]? {
        guard let corners, let bend = incoming.straight else { return corners }
        return (try? ScanCore.moved(corners, columns: incoming.width, rows: incoming.height, by: bend)) ?? corners
    }

    /// The other way: corners he set on the photograph shown as they are
    /// on the one taken (the server's `lens.bent`).
    static func taken(_ corners: [[Double]]?, of incoming: OwnIncoming) -> [[Double]]? {
        guard let corners, let bend = incoming.straight else { return corners }
        return (try? ScanCore.moved(corners, columns: incoming.width, rows: incoming.height, by: bend, back: true))
            ?? corners
    }

    /// The camera's photograph as it was held: pixels upright, so the
    /// corners mean the same on the phone and on the server.
    static func upright(_ image: UIImage) -> UIImage {
        let side = OwnPicture.shownSide  // for the screen; the server is sent the camera's file
        let scale = min(1, side / max(image.size.width, image.size.height))
        guard image.imageOrientation != .up || scale < 1 else { return image }
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// A scan's photographs on their way to the server from the moment each is
/// taken, and the work looked for in the first: by the time the third is
/// taken, only that one is left to send.
@MainActor
final class OwnSending {
    private var first: Task<OwnIncoming, Error>?
    private var look: Task<OwnIncoming?, Never>?
    /// A colour chart beside the work read in the first photograph's
    /// sensor's light, and the photograph put in its colours (`PhoneChart`).
    private var charting: Task<PhoneChart.Made?, Never>?
    /// One after another: the server numbers them as they come.
    private var sides: [Task<Void, Error>] = []

    /// The photographs taken so far: those not yet on their way are sent.
    func send(_ shots: OwnShots, with backend: any FrameBackend) {
        let first = self.first ?? begin(shots, with: backend)
        for index in shots.sides.indices.dropFirst(sides.count) {
            let file = shots.file(index + 1), picture = shots.sides[index], before = sides.last
            let angle = shots.angle(index)
            sides.append(Task<Void, Error> {
                let token = try await first.value.token
                if let before { try await before.value }
                // The camera's own file, every pixel of it; a demo's is drawn.
                guard let data = file ?? OwnWorkFlow.upright(picture).jpegData(compressionQuality: 0.9)
                else { throw CancellationError() }
                try await backend.sendOwnSide(token: token, data, angle: angle)
            })
        }
    }

    private func begin(_ shots: OwnShots, with backend: any FrameBackend) -> Task<OwnIncoming, Error> {
        let file = shots.file(0), picture = shots.first
        // What the camera said of its lens for this photograph: of its
        // own file only (a picture drawn anew names no camera).
        let lens = file != nil ? shots.depth?.lens : nil
        // The sensor's light: a chart beside the work is read in it here,
        // and the server is sent the photograph in its colours.
        let raw = shots.raw
        let charting = Task<PhoneChart.Made?, Never> {
            guard let raw, let file else { return nil }
            return await Task.detached(priority: .userInitiated) {
                try? PhoneChart.make(raw: raw, picture: file)
            }.value
        }
        self.charting = charting
        let sent = Task<OwnIncoming, Error> {
            if let made = await charting.value {
                return try await backend.sendOwnPhoto(made.file, lens: lens, chart: made.told)
            }
            guard let data = file ?? OwnWorkFlow.upright(picture).jpegData(compressionQuality: 0.9)
            else { throw CancellationError() }
            return try await backend.sendOwnPhoto(data, lens: lens)
        }
        first = sent
        look = Task<OwnIncoming?, Never> {
            guard let token = try? await sent.value.token,
                  var seen = try? await backend.findOwnWork(token: token)
            else { return nil }
            // The server asked no one: the phone finds the work itself.
            if seen.phoneCuts == true, seen.corners == nil,
               let found = await OwnLocalCut.find(file: file, picture: OwnWorkFlow.upright(picture)) {
                seen.corners = found.work
                seen.surround = found.surround
                seen.shape = "rectangle"
                try? await backend.ownFound(token: token, corners: found.work, surround: found.surround, owner: false)
            }
            return seen
        }
        return sent
    }

    /// The chart the phone read beside the work, and the first photograph
    /// in its colours as the server has it; nil where it read none.
    func charted() async -> PhoneChart.Made? {
        await charting?.value
    }

    /// The first photograph as the server keeps it.
    func photo() async throws -> OwnIncoming {
        guard let first else { throw CancellationError() }
        return try await first.value
    }

    /// Whether there are side photographs and each is with the server.
    func sidesSent() async -> Bool {
        do {
            for side in sides { try await side.value }
        } catch {
            return false
        }
        return !sides.isEmpty
    }

    /// The first photograph with the work found in it; nil when the
    /// server could not look (no key, Opus down).
    func looked() async -> OwnIncoming? {
        guard let look else { return nil }
        return await look.value
    }
}

/// The work cut out of a photograph on the phone, as the server cuts it.
enum OwnPicture {
    private static let context = CIContext()

    /// The long side of the photograph the steps show (the corners are set
    /// on it): the file itself is 48 MP, 200 MB once drawn.
    static let shownSide: CGFloat = 4000

    /// A photograph's file as a picture for the screen: upright, no longer
    /// than `shownSide`, read at that size (never whole into memory).
    static func shown(_ file: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: shownSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg, scale: 1, orientation: .up)
    }

    /// `image` as a lens without `bend` would have drawn it (the server's
    /// `lens.straight`, by the scan's core): what the steps show of a
    /// photograph whose work the server keeps without its lens's bend. nil
    /// where it could not be made. A moment of all the phone's cores:
    /// never on the main thread.
    static func straight(_ image: UIImage, by bend: OwnBend) -> UIImage? {
        // (What the steps show is upright already: `OwnWorkFlow.upright`.)
        guard image.imageOrientation == .up, let cg = image.cgImage else { return nil }
        let columns = cg.width, rows = cg.height
        guard columns > 0, rows > 0 else { return nil }
        // In the picture's own colours where they are plain ones; the
        // camera's wide ones (and what was drawn of them, which runs past
        // a byte's ends) in Display P3, which holds them.
        var spaces: [CGColorSpace] = []
        if let own = cg.colorSpace, own.model == .rgb, own.supportsOutput, !own.isWideGamutRGB { spaces.append(own) }
        if let wide = CGColorSpace(name: CGColorSpace.displayP3) { spaces.append(wide) }
        spaces.append(CGColorSpaceCreateDeviceRGB())
        var drawing: (context: CGContext, colours: CGColorSpace)?
        for space in spaces where drawing == nil {
            if let made = CGContext(
                data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) {
                drawing = (made, space)
            }
        }
        guard let (context, colours) = drawing else { return nil }
        context.interpolationQuality = .none  // pixel for pixel
        context.draw(cg, in: CGRect(x: 0, y: 0, width: columns, height: rows))
        guard let drawn = context.data else { return nil }
        var pixels = [UInt8](repeating: 0, count: rows * columns * 3)
        let rowBytes = context.bytesPerRow
        let converted = pixels.withUnsafeMutableBytes { raw -> vImage_Error in
            guard let base = raw.baseAddress else { return kvImageNullPointerArgument }
            var from = vImage_Buffer(
                data: drawn, height: vImagePixelCount(rows), width: vImagePixelCount(columns), rowBytes: rowBytes
            )
            var to = vImage_Buffer(
                data: base, height: vImagePixelCount(rows), width: vImagePixelCount(columns), rowBytes: columns * 3
            )
            return vImageConvert_RGBA8888toRGB888(&from, &to, vImage_Flags(kvImageNoFlags))
        }
        guard converted == kvImageNoError else { return nil }
        do {
            try ScanCore.straight(&pixels, rows: rows, columns: columns, by: bend)
        } catch {
            return nil
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let made = CGImage(
                  width: columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: columns * 3,
                  space: colours, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              )
        else { return nil }
        return UIImage(cgImage: made, scale: image.scale, orientation: .up)
    }

    /// Whether the server reads such a file as it is (JPEG, HEIC): others
    /// (RAW, PNG with its own colours) are drawn anew for it.
    static func sendable(_ file: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil),
              let type = CGImageSourceGetType(source) as String?
        else { return false }
        return ["public.jpeg", "public.heic", "public.heif"].contains(type)
    }

    /// The work inside `corners` of `image`, upright; in the shape of his
    /// size (`own`) when he gave one near enough, as the server keeps it.
    static func cut(_ image: UIImage, corners: [[Double]]?, own: OwnWork?) -> UIImage {
        let upright = cut(image, corners: corners)
        guard corners != nil, let own, let source = CIImage(image: upright) else { return upright }
        let w = source.extent.width, h = source.extent.height
        guard h > 0, let ratio = own.ratio(Double(w / h)) else { return upright }
        let area = Double(w * h)
        let width = CGFloat((area * ratio).squareRoot()), height = CGFloat((area / ratio).squareRoot())
        let scaled = source.transformed(by: CGAffineTransform(scaleX: width / w, y: height / h))
        guard let cg = context.createCGImage(scaled, from: scaled.extent) else { return upright }
        return UIImage(cgImage: cg)
    }

    static func cut(_ image: UIImage, corners: [[Double]]?) -> UIImage {
        guard let corners, corners.count == 4, let source = CIImage(image: image) else { return image }
        let w = source.extent.width, h = source.extent.height
        func point(_ p: [Double]) -> CGPoint { CGPoint(x: p[0] * w, y: (1 - p[1]) * h) }
        let straighten = CIFilter.perspectiveCorrection()
        straighten.inputImage = source
        straighten.topLeft = point(corners[0])
        straighten.topRight = point(corners[1])
        straighten.bottomRight = point(corners[2])
        straighten.bottomLeft = point(corners[3])
        guard let out = straighten.outputImage, let cg = context.createCGImage(out, from: out.extent) else { return image }
        return UIImage(cgImage: cg)
    }
}

extension OwnDescription {
    /// Without spaces at the ends.
    var trimmed: OwnDescription {
        var out = self
        let paths: [WritableKeyPath<OwnDescription, String>] = [
            \.title, \.artist, \.dateText, \.technique, \.support, \.description, \.hangs, \.origin,
        ]
        for path in paths {
            out[keyPath: path] = out[keyPath: path].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return out
    }
}

/// A scan made whole on the phone (`OwnWorkFlow.takeHere`), until it goes
/// to the server as one photograph.
struct OwnHere {
    struct Failed: LocalizedError {
        let told: String
        var errorDescription: String? { "Nie udało się zapisać skanu: \(told)" }
    }

    /// What the work is made of where the scan took nothing off: the
    /// camera's first photograph, or the same in a chart's colours.
    var first: Data
    /// What the camera's file says took it.
    var said: OwnLensSaid?
    /// The phone's scan of the three, when it made one.
    var made: PhoneScan.Made?
    /// What the server is told the phone did (its log, for the tuning).
    var note: [String: Any] = [:]
    /// The server's token of the photograph sent.
    var kept: String?
    /// What the scan was made of, for the server to keep (`OwnSources`):
    /// the sensor's light, the camera's own first photograph, the side
    /// ones' files, and what the camera noted of the scan.
    var raw: Data?
    var camera: Data?
    var sides: [Data] = []
    var same: Data?
    var lamps: [OwnLampShot] = []
    var pair: OwnPairShot?
    var taken: [String: Any] = [:]

    init(first: Data, said: OwnLensSaid?) {
        self.first = first
        self.said = said
    }

    /// A waiting photograph's token while it is the phone's alone.
    static func token() -> String { "here-" + UUID().uuidString.lowercased() }
}
