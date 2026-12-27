import Foundation

/// The further frames: ones that fetch their picture themselves (an
/// OpenPaper) or are sent it through their maker's cloud (an InkJoy), beside the main frame. Each has its own settings, line and
/// hours on the server (`frames/`); nothing here touches the main frame's.
extension AppModel {
    /// A failed or cancelled ask keeps what is shown.
    func loadExtraFrames() async {
        if let found = try? await backend.extraFrames() {
            extraFrames = found
            UserDefaults.standard.set(!found.isEmpty, forKey: Self.severalFramesKey)
        }
        Task(priority: .utility) { await aimExtraFrames() }
    }

    /// Works that fill a further frame are cut about their subject as
    /// Galeria cuts them (Mateusz 2026-12-25: "podobnie jak kadruje
    /// Galeria w podglądzie na pełen ekran"): what Vision sees in them only
    /// a phone can say, and the frames change with none about. So the works
    /// they show soon are looked at here while the app is open, a few times
    /// over, and the server keeps where each is cut.
    func aimExtraFrames() async {
        guard !aimingExtraFrames, !isGuest, extraFrames.contains(where: \.fills) else { return }
        aimingExtraFrames = true
        defer { aimingExtraFrames = false }
        var asked: Set<AimWanted> = []
        for _ in 0 ..< 4 {
            guard let wanted = try? await backend.wantedAims(itemID: nil) else { return }
            // What could not be looked at (no thumbnail) is asked for again
            // each time: the rest of the line is left for another day then.
            let new = wanted.filter { asked.insert($0).inserted }
            guard !new.isEmpty, await lookForSubjects(in: new) else { return }
            if let found = try? await backend.extraFrames() { extraFrames = found }
        }
    }

    /// The subjects of `works` found and handed to the server; false:
    /// nothing was. `priority`: of their thumbnails, after what is on the
    /// screen unless one is waited for.
    private func lookForSubjects(in works: [AimWanted], priority: ImageLoader.Priority = .ahead) async -> Bool {
        var found: [AimFound] = []
        for work in works {
            guard !Task.isCancelled else { return false }
            guard let request = backend.request(for: work.thumbRef),
                  let image = try? await ImageLoader.shared.image(
                      for: request, maxPixel: GalleryView.gridPixel, priority: priority
                  )
            else { continue }
            let shapes = work.shapes.sorted { $0.key < $1.key }
            guard let points = await SubjectFocus.points(in: image, screens: shapes.map { CGFloat($0.value) })
            else { continue }
            found.append(AimFound(work, shapes: shapes.map(\.key), points: points))
        }
        guard !found.isEmpty else { return false }
        return (try? await backend.saveAims(found)) != nil
    }

    /// A work about to be sent to a further frame looked at first, so it is
    /// drawn once; it is sent all the same when that takes too long.
    private func aim(_ itemID: String, for frame: ExtraFrameView) async {
        guard frame.fills else { return }
        let look = Task { [backend] in
            guard let wanted = try? await backend.wantedAims(itemID: itemID), !wanted.isEmpty else { return }
            _ = await lookForSubjects(in: wanted, priority: .high)
        }
        let limit = Task {
            try? await Task.sleep(for: .seconds(3))
            look.cancel()
        }
        await look.value
        limit.cancel()
    }

    func extraFrame(_ id: String) -> ExtraFrameView? {
        extraFrames.first { $0.id == id }
    }

    // MARK: All the frames alike

    /// Every frame there is, in their order on Ramka.
    var frameTargets: [FrameTarget] { [.main] + extraFrames.map { .extra($0.id) } }

    /// Until the others come: as it was at the last launch, or "Moja ramka"
    /// would turn into "Ramka 1" before his eyes.
    var severalFrames: Bool { !extraFrames.isEmpty || UserDefaults.standard.bool(forKey: Self.severalFramesKey) }

    func frameName(_ target: FrameTarget) -> String {
        switch target {
        case .main:
            // Before the settings came: as it was called at the last launch.
            let name = settings == nil ? UserDefaults.standard.string(forKey: Self.mainNameKey) : settings?.name
            return FrameNames.shown(name, number: 1, alone: !severalFrames)
        case let .extra(id):
            guard let index = extraFrames.firstIndex(where: { $0.id == id }) else { return "Ramka" }
            return FrameNames.shown(extraFrames[index].frame.name, number: index + 2)
        }
    }

    func frameName(_ view: ExtraFrameView) -> String { frameName(.extra(view.id)) }

    static let mainNameKey = "mainFrameName"
    static let mainMouldingKey = "mainFrameMoulding"
    static let severalFramesKey = "severalFrames"

    func rememberMainName() {
        guard let settings else { return }
        UserDefaults.standard.set(settings.name, forKey: Self.mainNameKey)
        UserDefaults.standard.set(settings.moulding, forKey: Self.mainMouldingKey)
    }

    /// The main frame's look; before the settings came, as at the last launch.
    var moulding: FrameMoulding {
        let name = settings == nil ? UserDefaults.standard.string(forKey: Self.mainMouldingKey) : settings?.moulding
        return FrameMoulding.named(name) ?? .white
    }

    /// "Pokaż na ramce": the work there now, or as soon as that frame wakes.
    func show(itemID: String, on target: FrameTarget) async {
        switch target {
        case .main: _ = await show(itemID: itemID, hold: .untilNextChange)
        case let .extra(id): if let view = extraFrame(id) { await show(itemID: itemID, on: view) }
        }
    }

    /// "Dodaj do kolejki": the next one there.
    func queueNext(itemID: String, on target: FrameTarget) async {
        switch target {
        case .main: await queueNext(itemID: itemID)
        case let .extra(id): if let view = extraFrame(id) { await show(itemID: itemID, on: view, now: false) }
        }
    }

    /// "Następne" of a further frame moved with a finger.
    func arrangeQueue(_ itemIDs: [String], on frame: ExtraFrameView) async {
        do {
            keep(try await backend.arrangeOnExtraFrame(id: frame.id, itemIDs: itemIDs))
        } catch {
            show(error)
            await refreshExtraFrame(frame.id)
        }
    }

    /// A work's own way on a further frame (nil: as its settings say).
    func setFit(_ item: ItemSummary, _ fit: String?, on frame: ExtraFrameView) async {
        do {
            let view = try await backend.setFitOnExtraFrame(id: frame.id, itemID: item.id, fit: fit)
            keep(view)
            if view.waitingWhat != nil || view.current?.id == item.id { follow(view) }
        } catch { return show(error) }
        notices.done("„\(item.shownTitle)”: \(fit.map(FrameFit.name) ?? "jak w ustawieniach")")
        Task { await aimExtraFrames() }
    }

    /// The frame as the server just answered, in its place in the list.
    private func keep(_ view: ExtraFrameView) {
        if let index = extraFrames.firstIndex(where: { $0.id == view.id }) {
            extraFrames[index] = view
        } else {
            extraFrames.append(view)
        }
    }

    func refreshExtraFrame(_ id: String) async {
        if let view = try? await backend.extraFrame(id: id) { keep(view) }
    }

    /// "Dodaj ramkę": the frame added, or nil with the error on a card.
    func addExtraFrame(_ new: NewExtraFrame) async -> ExtraFrameView? {
        do {
            let view = try await backend.addExtraFrame(new)
            keep(view)
            follow(view)
            return view
        } catch {
            show(error)
            return nil
        }
    }

    /// The frame's settings saved; false with the error on a card.
    @discardableResult
    func saveExtraFrame(_ old: ExtraFrame, as new: ExtraFrame) async -> Bool {
        do {
            let view = try await backend.updateExtraFrame(id: old.id, ExtraFrameUpdate.from(old, to: new))
            keep(view)
            let redrawn = old.art != new.art || old.photo != new.photo || old.look != new.look
                || old.upright != new.upright || old.flipped != new.flipped || old.inksMixed != new.inksMixed
                || old.dots != new.dots
            if redrawn {
                follow(view)
                Task { await aimExtraFrames() }
            }
            let when = view.isPushed ? "Serwer zaraz wyśle obraz po nowemu." : "Ramka pokaże obraz po nowemu, gdy się obudzi."
            notices.done("Zapisano", redrawn ? when : nil)
            return true
        } catch {
            show(error)
            return false
        }
    }

    @discardableResult
    func removeExtraFrame(_ id: String) async -> Bool {
        do {
            try await backend.removeExtraFrame(id: id)
            extraFrames.removeAll { $0.id == id }
            UserDefaults.standard.set(!extraFrames.isEmpty, forKey: Self.severalFramesKey)
            notices.done("Usunięto ramkę")
            return true
        } catch {
            show(error)
            return false
        }
    }

    /// A frame its pictures are sent to shows a new one within a minute or
    /// so: it is asked about until then.
    private func follow(_ view: ExtraFrameView) {
        guard view.isPushed else { return }
        let id = view.id
        Task { [weak self] in
            for wait in [10, 15, 20, 30, 45, 60] {
                try? await Task.sleep(for: .seconds(wait))
                guard let self, self.extraFrame(id) != nil else { return }
                await self.refreshExtraFrame(id)
                if let now = self.extraFrame(id), now.takenAt != nil, now.waitingWhat == nil { return }
            }
        }
    }

    /// The work on an InkJoy by halves, dithered by its maker's cloud and
    /// by the server (`on` false: back to the work).
    func compareDots(_ frame: ExtraFrameView, on: Bool) async {
        do {
            let view = try await backend.compareDotsOnExtraFrame(id: frame.id, on: on)
            keep(view)
            follow(view)
            notices.done(on ? "Próba barw w drodze na ramkę" : "Dzieło wraca na ramkę", Self.extraWakeNote(view))
        } catch { show(error) }
    }

    // MARK: His InkJoy account

    func loadInkjoy() async {
        guard let account = try? await backend.inkjoyAccount() else { return }
        inkjoyAccount = account
        guard account.email != nil else {
            inkjoyDevices = []
            return
        }
        if let found = try? await backend.inkjoyDevices() { inkjoyDevices = found }
    }

    /// True when InkJoy let the server in and the account is kept.
    func saveInkjoy(email: String, password: String) async -> Bool {
        do {
            inkjoyAccount = try await backend.saveInkjoyAccount(InkjoyAccountUpdate(email: email, password: password))
        } catch BackendError.http(400, _) {
            notices.fail("InkJoy nie wpuścił serwera", "Sprawdź adres e-mail i hasło, te same co w aplikacji InkJoy.")
            return false
        } catch BackendError.http(429, _) {
            notices.fail("Za dużo prób logowania", "InkJoy każe chwilę odczekać. Konto nie zostało zapisane.")
            return false
        } catch BackendError.http(502, _) {
            notices.fail("InkJoy teraz nie odpowiada", "Konto nie zostało zapisane. Spróbuj za chwilę.")
            return false
        } catch {
            show(error)
            return false
        }
        notices.done("Połączono z InkJoy")
        await loadInkjoy()
        return true
    }

    func forgetInkjoy() async {
        do {
            inkjoyAccount = try await backend.deleteInkjoyAccount()
            inkjoyDevices = []
            notices.done("Usunięto konto InkJoy")
        } catch { show(error) }
    }

    /// When a further frame shows what was sent to it: such a frame cannot
    /// be woken from here.
    static func extraWakeNote(_ view: ExtraFrameView) -> String {
        if view.isPushed {
            return view.seen?.link == "ONLINE"
                ? "Pojawi się na ramce za minutę lub dwie."
                : "Pojawi się, gdy ramka znów będzie połączona."
        }
        let button = "Naciśnij dwa razy przycisk z tyłu ramki, a pojawi się po niespełna minucie."
        guard let wake = When.at(view.nextWakeAt ?? view.nextChangeAt) else { return button }
        return "Ramka obudzi się \(wake). \(button)"
    }

    /// "Pokaż na …": the work on a further frame at its next wake, or
    /// (`now` false) next in its line.
    func show(itemID: String, on frame: ExtraFrameView, now: Bool = true) async {
        await aim(itemID, for: frame)
        do {
            let view = try await backend.showOnExtraFrame(id: frame.id, itemID: itemID, now: now)
            keep(view)
            if now { follow(view) }
            if now, view.isPushed {
                notices.done("Wysyłam na ramkę „\(frameName(frame))”", Self.extraWakeNote(view))
            } else if now {
                notices.done("Czeka na ramkę „\(frameName(frame))”", Self.extraWakeNote(view))
            } else {
                notices.done("W kolejce ramki „\(frameName(frame))”")
            }
        } catch { show(error) }
    }

    func unqueue(itemID: String, on frame: ExtraFrameView) async {
        do {
            keep(try await backend.unqueueOnExtraFrame(id: frame.id, itemID: itemID))
            notices.done("Usunięto z kolejki")
        } catch { show(error) }
    }

    /// "Następne dzieło": the next of its line when the frame next wakes.
    func nextOnExtraFrame(_ frame: ExtraFrameView) async {
        do {
            let view = try await backend.nextOnExtraFrame(id: frame.id)
            keep(view)
            follow(view)
            notices.done(view.isPushed ? "Wysyłam następne dzieło" : "Następne dzieło czeka na ramkę", Self.extraWakeNote(view))
        } catch { show(error) }
    }

    /// A work's cut for a further frame's shape saved (or forgotten); the
    /// cut as the server has it now. What the frame shows or has waiting
    /// of the work is drawn again there, so the frame is asked anew.
    func applyExtraFraming(_ frame: ExtraFrameView, itemID: String, _ change: FramingChange) async throws -> FramingView {
        let saved: FramingView
        switch change {
        case let .save(_, crops):
            saved = try await backend.saveExtraFrameFraming(id: frame.id, itemID: itemID, crops: crops)
        case .reset:
            saved = try await backend.resetExtraFrameFraming(id: frame.id, itemID: itemID)
        }
        await refreshExtraFrame(frame.id)
        return saved
    }
}
