import Foundation

/// The further frames: ones that fetch their picture themselves (an
/// OpenPaper), beside the main frame. Each has its own settings, line and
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
    func addExtraFrame(name: String, upright: Bool) async -> ExtraFrameView? {
        do {
            let view = try await backend.addExtraFrame(NewExtraFrame(name: name, upright: upright))
            keep(view)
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
            keep(try await backend.updateExtraFrame(id: old.id, ExtraFrameUpdate.from(old, to: new)))
            let redrawn = old.art != new.art || old.photo != new.photo || old.look != new.look
                || old.upright != new.upright || old.flipped != new.flipped || old.inksMixed != new.inksMixed
            notices.done("Zapisano", redrawn ? "Ramka pokaże obraz po nowemu, gdy się obudzi." : nil)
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

    /// When a further frame shows what was sent to it: such a frame cannot
    /// be woken from here.
    static func extraWakeNote(_ view: ExtraFrameView) -> String {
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
            if now {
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
            notices.done("Następne dzieło czeka na ramkę", Self.extraWakeNote(view))
        } catch { show(error) }
    }

    /// The inks' chart on the frame at its next wake, or the work back.
    func extraFrameChart(_ frame: ExtraFrameView, on: Bool) async {
        do {
            let view = try await backend.extraFrameChart(id: frame.id, on: on)
            keep(view)
            if on {
                notices.done("Plansza barw czeka na ramkę", Self.extraWakeNote(view))
            } else {
                notices.done("Plansza barw odwołana")
            }
        } catch { show(error) }
    }

    /// The frame's inks read from the scan of its chart just made
    /// (`token`: the finished scan with the server); nil with the reason
    /// on a card.
    func readExtraFrameInks(_ frame: ExtraFrameView, token: String, charted: Bool) async -> InksRead? {
        do {
            let read = try await backend.readExtraFrameInks(id: frame.id, token: token, charted: charted)
            keep(read.frame)
            return read
        } catch {
            show(error)
            return nil
        }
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

    func forgetExtraFrameInks(_ frame: ExtraFrameView) async {
        do {
            keep(try await backend.forgetExtraFrameInks(id: frame.id))
            notices.done("Przywrócono farby producenta")
        } catch { show(error) }
    }
}
