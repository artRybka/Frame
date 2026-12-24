import Foundation

/// The further frames: ones that fetch their picture themselves (an
/// OpenPaper) or are sent it through their maker's cloud (an InkJoy), beside the main frame. Each has its own settings, line and
/// hours on the server (`frames/`); nothing here touches the main frame's.
extension AppModel {
    /// A failed or cancelled ask keeps what is shown.
    func loadExtraFrames() async {
        if let found = try? await backend.extraFrames() { extraFrames = found }
    }

    func extraFrame(_ id: String) -> ExtraFrameView? {
        extraFrames.first { $0.id == id }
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
            if redrawn { follow(view) }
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
        do {
            let view = try await backend.showOnExtraFrame(id: frame.id, itemID: itemID, now: now)
            keep(view)
            if now { follow(view) }
            if now, view.isPushed {
                notices.done("Wysyłam na ramkę „\(frame.frame.name)”", Self.extraWakeNote(view))
            } else if now {
                notices.done("Czeka na ramkę „\(frame.frame.name)”", Self.extraWakeNote(view))
            } else {
                notices.done("W kolejce ramki „\(frame.frame.name)”")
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
