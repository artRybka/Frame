import SwiftUI
import XCTest
@testable import Frame

/// The further frames (`frames/` on the server): what it sends is read,
/// and what the app sends back says only what changed.
final class ExtraFrameTests: XCTestCase {
    /// `FrameView` as the server writes it (2026-12-20).
    private static let json = """
    {"frame": {"id": "kuchnia", "token": "tok", "kind": "openpaper-l", "name": "Kuchnia",
               "created_at": "2026-12-20T10:00:00Z", "playlist_id": null, "change_times": ["07:00"],
               "change_every_days": 1, "check_every_hours": 0, "shuffle": true, "avoid_repeat_days": 14,
               "upright": false, "flipped": false,
               "art": {"fit": "fit", "mat": "white", "margin": 0.05, "label": false},
               "photo": {"fit": "fill", "mat": "white", "margin": 0.05, "label": false},
               "button_next": true, "look": {"lightness": 0.0, "contrast": 0.0, "saturation": 0.0},
               "inks_mixed": false},
     "kind_name": "paperlesspaper L (13,3″)", "url": "http://192.168.1.20:8099/op/tok.bmp",
     "width": 1600, "height": 1200, "short_mm": 202.8, "current": null, "current_what": "notice", "picture": "a b/c",
     "taken_at": null, "waiting": null, "waiting_what": null, "waiting_picture": null,
     "upcoming": [], "queued": [], "last_change_at": null, "next_change_at": "2026-12-21T06:00:00Z",
     "next_wake_at": null,
     "seen": {"at": "2026-12-20T10:00:00Z", "status": 200, "battery_mv": 5480, "usb": false,
              "charging": false, "firmware": "0.1.54", "display": "epd13", "wakeup": "button",
              "rssi": -58, "orientation": 1},
     "missed": false, "battery_low": false, "battery_level": 74, "calibrated_at": null,
     "inks_mixed_read": false, "inks": [{"name": "black", "rgb": [33, 42, 57]}], "last_error": null}
    """

    private func view() throws -> ExtraFrameView {
        try LiveBackend.decoder().decode(ExtraFrameView.self, from: Data(Self.json.utf8))
    }

    func testDecodesAFrameFromTheServer() throws {
        let view = try view()
        XCTAssertEqual(view.id, "kuchnia")
        XCTAssertEqual(view.frame.changeTimes, ["07:00"])
        XCTAssertEqual(view.frame.art.fit, "fit")
        XCTAssertEqual(view.frame.inksMixed, false)
        XCTAssertEqual(view.seen?.batteryMv, 5480)
        XCTAssertEqual(view.batteryLevel, 74)
        XCTAssertEqual(view.aspect, 4.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(view.shortMm, 202.8)
        XCTAssertNil(view.current)
        XCTAssertEqual(view.inks.first?.rgb, [33, 42, 57])
    }

    /// A server before the inks' two ways and the waiting picture.
    func testDecodesAFrameFromAnOlderServer() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.json.utf8)) as? [String: Any])
        for key in ["inks_mixed_read", "battery_level", "waiting_picture", "waiting", "current", "short_mm"] { object[key] = nil }
        var frame = try XCTUnwrap(object["frame"] as? [String: Any])
        frame["inks_mixed"] = nil
        object["frame"] = frame
        let view = try LiveBackend.decoder().decode(
            ExtraFrameView.self, from: JSONSerialization.data(withJSONObject: object)
        )
        XCTAssertNil(view.frame.inksMixed)
        XCTAssertNil(view.batteryLevel)
        XCTAssertNil(view.waitingRef())
    }

    /// The picture is asked for by what the frame shows, so a new one is
    /// a new address.
    func testThePictureIsAskedForByItsVersion() throws {
        let view = try view()
        guard case .path(let path)? = view.pictureRef(width: 600) else { return XCTFail("no picture") }
        XCTAssertEqual(path, "/api/frames/kuchnia/picture?which=current&look=own&width=600&v=a%20b%2Fc")
        XCTAssertNil(view.waitingRef())
    }

    /// The place's name he gave, never the product's; else its number.
    func testAFrameIsCalledByItsPlaceNeverItsProduct() {
        XCTAssertEqual(FrameNames.shown("Kuchnia", number: 2), "Kuchnia")
        XCTAssertEqual(FrameNames.shown(" Salon na dole ", number: 1), "Salon na dole")
        for name in ["OpenPaper L", "InkJoy Muse 13,3″", "Samsung EM32DX", "", nil] {
            XCTAssertEqual(FrameNames.shown(name, number: 3), "Ramka 3", name ?? "nil")
        }
        XCTAssertEqual(FrameNames.shown(nil, number: 1, alone: true), "Moja ramka")
    }

    /// A server before a line could be put in order offers no moving.
    func testAnOlderServersLineIsNotMoved() throws {
        XCTAssertFalse(try view().arranges)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.json.utf8)) as? [String: Any])
        object["fits"] = ["a": "fill"]
        let view = try LiveBackend.decoder().decode(
            ExtraFrameView.self, from: JSONSerialization.data(withJSONObject: object)
        )
        XCTAssertTrue(view.arranges)
        XCTAssertTrue(view.fills)
    }

    func testTheDemosLineIsMovedAndAWorkLeavesIt() async throws {
        let demo = DemoBackend()
        let frame = try await demo.addExtraFrame(NewExtraFrame(name: "Kuchnia", upright: true))
        var line = try await demo.extraFrame(id: frame.id).upcoming.map(\.id)
        XCTAssertGreaterThan(line.count, 2)
        line.swapAt(0, 1)
        let moved = try await demo.arrangeOnExtraFrame(id: frame.id, itemIDs: line)
        XCTAssertEqual(moved.upcoming.map(\.id), line)
        let own = try await demo.setFitOnExtraFrame(id: frame.id, itemID: line[0], fit: "fill")
        XCTAssertEqual(own.fits?[line[0]], "fill")
        let left = try await demo.unqueueOnExtraFrame(id: frame.id, itemID: line[0])
        XCTAssertFalse(left.upcoming.contains { $0.id == line[0] })
        XCTAssertEqual(left.upcoming.first?.id, line[1])
    }

    /// Browsed place by place: back through what it showed, on through its line.
    func testATimelineGoesBackAndAhead() throws {
        let items = try JSONDecoder().decode([ItemSummary].self, from: Data("[]".utf8))
        let line = FrameTimeline(now: nil, history: items, upcoming: items)
        XCTAssertFalse(line.canGo(1, from: 0))
        XCTAssertFalse(line.canGo(-1, from: 0))
        XCTAssertTrue(line.canGo(-1, from: 1))
        XCTAssertNil(line.browsed(at: 0))
    }

    /// A work of its line is shown as it is to lie on the frame, asked for
    /// again when that changes; a server before it names no tile.
    func testATileIsTheWorkAsTheFrameShowsIt() throws {
        XCTAssertNil(try view().tileRef("smk:a_b/1"))
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.json.utf8)) as? [String: Any])
        object["tiles"] = ["smk:a_b/1": "12ab"]
        let view = try LiveBackend.decoder().decode(
            ExtraFrameView.self, from: JSONSerialization.data(withJSONObject: object)
        )
        guard case .path(let path)? = view.tileRef("smk:a_b/1") else { return XCTFail("no tile") }
        XCTAssertEqual(path, "/api/frames/kuchnia/tile/smk:a_b%2F1?width=400&v=12ab")
    }

    /// Where a work's subject is goes to the server by the frame's shape,
    /// within the picture.
    func testAnAimIsKeptByTheFramesShape() {
        let work = AimWanted(itemId: "aic:1", picture: "ab", shapes: ["3x4": 0.75, "4x3": 4.0 / 3])
        let found = AimFound(work, shapes: ["3x4", "4x3"], points: [UnitPoint(x: 0.25, y: 0.5), UnitPoint(x: 1.02, y: -0.1)])
        XCTAssertEqual(found.points, ["3x4": [0.25, 0.5], "4x3": [1, 0]])
        XCTAssertEqual(found.picture, "ab")
    }

    /// A work framed for the frame, for its crop screen: the cut tried
    /// goes in the address, so each cut is a picture of its own.
    func testAWorkFramedForTheFrameIsAskedForByItsCut() throws {
        let view = try view()
        guard case .path(let plain) = view.cutPreviewRef(itemID: "smk:KKS1984-23/366", framing: nil, version: "7")
        else { return XCTFail("no address") }
        XCTAssertEqual(plain, "/api/frames/kuchnia/framing/smk:KKS1984-23%2F366/preview?width=1000&v=7")
        let tried = FramingCrops(mode: "fit", crops: [Crop(aspect: 0.75)])
        guard case .path(let path) = view.cutPreviewRef(itemID: "a", framing: tried, version: "7", width: 600)
        else { return XCTFail("no address") }
        let items = try XCTUnwrap(URLComponents(string: path)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "width" }?.value, "600")
        let sent = try XCTUnwrap(items.first { $0.name == "framing" }?.value)
        let framing = try JSONDecoder().decode(FramingCrops.self, from: Data(sent.utf8))
        XCTAssertEqual(framing.fit?.aspect, 0.75)
        XCTAssertNil(framing.fill)
    }

    /// The demo's further frame answers for a work's cut as the server
    /// does: one window of the frame's shape, his cut kept by that shape.
    func testTheDemoKeepsAWorksCutForTheFramesShape() async throws {
        let demo = DemoBackend()
        let frame = try await demo.addExtraFrame(NewExtraFrame(name: "Kuchnia", upright: true))
        var show = frame.frame
        show.art.fit = "fill"
        _ = try await demo.updateExtraFrame(id: frame.id, ExtraFrameUpdate.from(frame.frame, to: show))
        let shown = try await demo.extraFrame(id: frame.id)
        let item = try XCTUnwrap(shown.upcoming.first)
        let before = try await demo.extraFrameFraming(id: frame.id, itemID: item.id, automatic: false)
        XCTAssertEqual(before.fit, "fill")
        XCTAssertEqual(before.windows.count, 1)
        XCTAssertEqual(before.windows[0].aspect, 0.75, accuracy: 0.001)
        XCTAssertFalse(before.windows[0].custom)
        var crop = before.windows[0].crop
        crop.zoom = 2
        let kept = try await demo.saveExtraFrameFraming(id: frame.id, itemID: item.id, crops: [crop])
        XCTAssertTrue(kept.windows[0].custom)
        XCTAssertEqual(kept.windows[0].crop.zoom, 2)
        // The main frame's own cut of the work is as it was.
        let mains = try await demo.framing(itemID: item.id, orientation: "portrait", automatic: false)
        XCTAssertFalse(mains.windows.contains(where: \.custom))
        let back = try await demo.resetExtraFrameFraming(id: frame.id, itemID: item.id)
        XCTAssertFalse(back.windows[0].custom)
    }

    /// "Opis" (Mateusz 2026-12-26): offered as on the main frame, where the
    /// server knows it; the whole work and its text, with no close-ups.
    func testAFurtherFrameDescribesAWork() async throws {
        XCTAssertFalse(try view().describes)  // a server before it
        let demo = DemoBackend()
        for upright in [true, false] {
            let frame = try await demo.addExtraFrame(NewExtraFrame(name: "Kuchnia", upright: upright))
            let work = try XCTUnwrap(frame.upcoming.first { $0.kind == .artwork })
            XCTAssertEqual(frame.fitOptions(work), ["fit", "fill", "description"])
            let described = try await demo.setFitOnExtraFrame(id: frame.id, itemID: work.id, fit: "description")
            XCTAssertNotEqual(described.tiles?[work.id], frame.tiles?[work.id])
            // Nothing for Vision to aim while no work fills the frame.
            var framed = described
            framed.frame.photo.fit = "fit"
            XCTAssertFalse(framed.fills)
            let cut = try await demo.extraFrameFraming(id: frame.id, itemID: work.id, automatic: false)
            XCTAssertEqual(cut.fit, "description")
            XCTAssertEqual(cut.windows.map(\.role), ["picture"])
            XCTAssertFalse(cut.windows[0].custom)
            let kept = try await demo.saveExtraFrameFraming(id: frame.id, itemID: work.id, crops: [Crop(zoom: 2)])
            XCTAssertTrue(kept.windows[0].custom)
            XCTAssertEqual(kept.windows[0].crop.zoom, 2)
        }
    }

    func testTheWorkAndItsTextStandApartOnAFurtherFrame() {
        let text = DemoFraming.TextBlock(
            title: "Sypialnia w Arles", meta: ["Vincent van Gogh", "1889 · olej na płótnie"],
            body: String(repeating: "Mocne barwy miały dawać spokój. ", count: 12)
        )
        for canvas in [CGSize(width: 1200, height: 1600), CGSize(width: 1600, height: 1200)] {
            for ratio in [0.2, 0.46, 0.75, 1, 1.33, 1.85, 3.5] {
                let plan = DemoFraming.plan(
                    CGSize(width: 800 * ratio, height: 800), canvas: canvas,
                    presentation: Presentation(preset: "painting", fit: "description", margin: 0.05, label: false),
                    caption: false, crops: nil, text: text, closeUps: false
                )
                XCTAssertEqual(plan.windows.count, 1)
                let work = plan.windows[0].rect
                XCTAssertTrue(CGRect(origin: .zero, size: canvas).contains(work))
                // As large as it goes; of the frame's own shape, cut slightly.
                XCTAssertTrue(work.width == canvas.width || work.height == canvas.height, "\(ratio) on \(canvas)")
                if abs(ratio / (canvas.width / canvas.height) - 1) >= 0.15 {
                    XCTAssertEqual(work.width / work.height, ratio, accuracy: ratio * 0.02)
                }
                XCTAssertTrue(!plan.texts.isEmpty || plan.cardAt != nil)
                for each in plan.texts {
                    XCTAssertFalse(each.rect.intersects(work), "\(ratio) on \(canvas)")
                }
            }
        }
    }

    func testAnUpdateSaysOnlyWhatChanged() throws {
        let old = try view().frame
        var new = old
        new.changeTimes = ["07:00", "19:00"]
        new.flipped = true
        let sent = try JSONSerialization.jsonObject(
            with: LiveBackend.encoder().encode(ExtraFrameUpdate.from(old, to: new))
        ) as? [String: Any]
        XCTAssertEqual(Set(sent?.keys.map { $0 } ?? []), ["change_times", "flipped"])
        XCTAssertEqual(sent?["change_times"] as? [String], ["07:00", "19:00"])
    }

    /// "Wygląd ramki": not chosen, a frame looks as those of its kind do on
    /// his walls; the server is told of a choice alone.
    func testAFrameLooksAsItsKindUntilOneIsChosen() throws {
        var frame = try view().frame
        XCTAssertNil(frame.moulding)
        XCTAssertEqual(frame.drawnMoulding, .wood)
        frame.kind = ExtraFrameKind.inkJoy.rawValue
        XCTAssertEqual(frame.drawnMoulding, .black)
        frame.moulding = "gold"
        XCTAssertEqual(frame.drawnMoulding, .black)
        let old = frame
        frame.drawnMoulding = .white
        XCTAssertEqual(ExtraFrameUpdate.from(old, to: frame).moulding, "white")
        let sent = try JSONSerialization.jsonObject(
            with: LiveBackend.encoder().encode(ExtraFrameUpdate.from(old, to: frame))
        ) as? [String: Any]
        XCTAssertEqual(sent?.count, 1)
    }

    /// In every look the screen keeps its own shape, whichever way it hangs,
    /// and the whole frame is as large as the place it is given.
    func testTheScreenKeepsItsShapeInEveryLook() {
        for look in FrameMoulding.all + FrameMoulding.all.map(\.forCropping) {
            for aspect in [9.0 / 16, 3.0 / 4, 1, 4.0 / 3, 16.0 / 9] as [CGFloat] {
                let frame = look.fitted(aspect, in: CGSize(width: 320, height: 300))
                XCTAssertTrue(frame.width <= 320.01 && frame.height <= 300.01)
                XCTAssertEqual(look.height(width: frame.width, aspect: aspect), frame.height, accuracy: 0.01)
                let around = look.around(frame: frame, aspect: aspect)
                let screen = CGSize(width: frame.width - 2 * around.width, height: frame.height - 2 * around.height)
                XCTAssertEqual(screen.width / screen.height, aspect, accuracy: 0.001, "\(look.id) \(aspect)")
            }
        }
        // The white one as it was: nothing of the main frame's has moved.
        XCTAssertEqual(FrameMoulding.white.around(frame: CGSize(width: 320, height: 192), aspect: 16.0 / 9).width, 6, accuracy: 0.001)
        XCTAssertEqual(FrameMoulding.white.standing(232, most: 300), 232)
        XCTAssertEqual(FrameMoulding.wood.standing(232, most: 300), 300)
    }

    /// "Propozycje dnia" in place of a playlist is said in words: a
    /// playlist left out is "leave it" to the server.
    func testBackToSuggestionsIsSaid() throws {
        var old = try view().frame
        old.playlistId = 7
        var new = old
        new.playlistId = nil
        let update = ExtraFrameUpdate.from(old, to: new)
        XCTAssertEqual(update.suggestions, true)
        XCTAssertNil(update.playlistId)
        new.playlistId = 9
        XCTAssertNil(ExtraFrameUpdate.from(old, to: new).suggestions)
        XCTAssertEqual(ExtraFrameUpdate.from(old, to: new).playlistId, 9)
    }

    /// An InkJoy: its pictures are sent to it, so nothing is said of an
    /// address, wakes or a button, and its battery is a share, not volts.
    @MainActor
    func testAFrameItsPicturesAreSentTo() throws {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.json.utf8)) as? [String: Any])
        object["pushed"] = true
        object["sending"] = false
        object["url"] = ""
        object["battery_level"] = 83
        object["seen"] = [
            "at": "2026-12-24T11:00:00Z", "status": 200, "battery": 83, "link": "ONLINE", "charging": false,
            "rssi": -60, "firmware": "1.4.2", "orientation": 0,
        ] as [String: Any]
        var frame = try XCTUnwrap(object["frame"] as? [String: Any])
        frame["kind"] = "inkjoy-13"
        frame["device_id"] = "d1"
        frame["dots"] = false
        object["frame"] = frame
        var view = try LiveBackend.decoder().decode(
            ExtraFrameView.self, from: JSONSerialization.data(withJSONObject: object)
        )
        XCTAssertTrue(view.isPushed)
        XCTAssertEqual(view.frame.deviceId, "d1")
        XCTAssertEqual(ExtraFrameState.batteryNote(view), "na baterii")
        XCTAssertEqual(ExtraFrameState.sentence(view), "Połączona")
        XCTAssertTrue(ExtraFrameState.blockSentence(view).hasPrefix("Zmiana "))
        XCTAssertFalse(AppModel.extraWakeNote(view).contains("przycisk"))
        view.sending = true
        XCTAssertEqual(ExtraFrameState.blockSentence(view), "Obraz jest w drodze")
        view.seen?.link = "OFFLINE"
        XCTAssertEqual(ExtraFrameState.sentence(view), "Brak połączenia z ramką")
        view.currentWhat = "trial"
        XCTAssertEqual(ExtraFrameState.withoutWork(view), "Próba barw")
        var ours = view.frame
        ours.dots = true
        let sent = try JSONSerialization.jsonObject(
            with: LiveBackend.encoder().encode(ExtraFrameUpdate.from(view.frame, to: ours))
        ) as? [String: Any]
        XCTAssertEqual(Set(sent?.keys.map { $0 } ?? []), ["dots"])
    }

    /// The account, the frames on it, one of them added once.
    func testTheDemoAddsAnInkJoyFromItsAccount() async throws {
        let demo = DemoBackend()
        let account = try await demo.saveInkjoyAccount(InkjoyAccountUpdate(email: "ala@example.com", password: "x"))
        XCTAssertEqual(account.email, "ala@example.com")
        let found = try await demo.inkjoyDevices()
        let device = try XCTUnwrap(found.first)
        XCTAssertTrue(device.canBeAdded)
        let view = try await demo.addExtraFrame(
            NewExtraFrame(name: "Salon", kind: "inkjoy-13", upright: true, deviceId: device.id)
        )
        XCTAssertTrue(view.isPushed)
        XCTAssertTrue(view.url.isEmpty)
        let after = try await demo.inkjoyDevices()
        let again = try XCTUnwrap(after.first)
        XCTAssertFalse(again.canBeAdded)
        let compared = try await demo.compareDotsOnExtraFrame(id: view.id, on: true)
        XCTAssertEqual(compared.currentWhat, "trial")
    }

    func testWhatIsSaidOfAFrame() throws {
        var view = try view()
        XCTAssertEqual(ExtraFrameState.arcs(view.seen?.rssi), 3)
        XCTAssertFalse(ExtraFrameState.troubled(view))
        XCTAssertEqual(ExtraFrameState.batteryNote(view), "5,48 V")
        XCTAssertNil(ExtraFrameState.waiting(view))
        view.waitingWhat = "chart"
        XCTAssertEqual(ExtraFrameState.waiting(view), "Czeka na pobudkę: plansza barw")
        view.seen?.batteryMv = 3900
        XCTAssertTrue(ExtraFrameState.empty(view))
        XCTAssertEqual(ExtraFrameState.blockSentence(view), "Baterie wyczerpane")
        view.seen?.usb = true
        XCTAssertFalse(ExtraFrameState.empty(view))
        view.seen = nil
        XCTAssertEqual(ExtraFrameState.sentence(view), "Czeka na pierwsze połączenie")
    }

    /// The wall behind a frame has its work's hue at a wall's lightness:
    /// the name and "Zmiana…" are read on it whatever the work.
    func testAFramesWallIsInItsWorksColours() throws {
        for hex in ["#0A1A33", "#F2C230", "#101010", "#FFFFFF", "#8B1E1E", "#5F7F4A", "#D9C7A8"] {
            let work = try XCTUnwrap(WallTone.rgb(hex))
            let day = WallTone.tone(work, dark: false), night = WallTone.tone(work, dark: true)
            XCTAssertGreaterThanOrEqual(WallTone.luminance(day), WallTone.lightest - 0.001, hex)
            XCTAssertLessThanOrEqual(WallTone.luminance(night), WallTone.darkest + 0.001, hex)
        }
        // The lines on the wall at the least contrast there can be.
        for (ink, dark) in [
            (Theme.wallInk, false), (Theme.wallVermilion, false), (Theme.wallWarn, false),
            (Theme.wallInk, true), (Theme.wallVermilion, true), (Theme.wallWarn, true),
        ] {
            let light = Self.light(ink, dark: dark)
            let wall = dark ? WallTone.darkest : WallTone.lightest
            XCTAssertGreaterThanOrEqual((max(light, wall) + 0.05) / (min(light, wall) + 0.05), 4.5)
        }
        let blue = WallTone.tone(try XCTUnwrap(WallTone.rgb("#1F4E9C")), dark: false)
        XCTAssertGreaterThan(blue[2], blue[0] + 0.05)
        let grey = WallTone.tone([0.4, 0.4, 0.4], dark: false)
        XCTAssertEqual(grey[0], grey[2], accuracy: 0.06)
        // A dark brown's wall is a greyish one, never a pink (Mateusz's
        // self-portrait of van Gogh).
        let brown = WallTone.tone(try XCTUnwrap(WallTone.rgb("#463F3A")), dark: false)
        XCTAssertLessThan((brown.max() ?? 1) - (brown.min() ?? 0), 0.08)
        XCTAssertEqual(WallTone.of([], dark: false).count, 3)
        XCTAssertEqual(WallTone.of([ColorSwatch(hex: "#1F4E9C", weight: 1)], dark: true).count, 3)
    }

    /// "Następne" lies on a ground darker than the wall and the card, in its
    /// works' colours, and its lines are read there.
    func testTheQueuesGroundIsDarkerThanTheCard() throws {
        for hex in ["#0A1A33", "#F2C230", "#101010", "#FFFFFF", "#8B1E1E", "#5F7F4A", "#D9C7A8"] {
            let work = try XCTUnwrap(WallTone.rgb(hex))
            for day in [WallTone.shelf(work, dark: false), WallTone.shelfGround([work], dark: false)] {
                XCTAssertGreaterThanOrEqual(WallTone.luminance(day), WallTone.shelfDeepest - 0.001, hex)
                XCTAssertLessThanOrEqual(WallTone.luminance(day), WallTone.shelfPalest + 0.001, hex)
            }
            XCTAssertLessThanOrEqual(WallTone.luminance(WallTone.shelf(work, dark: true)), WallTone.shelfNight + 0.001, hex)
        }
        XCTAssertLessThan(WallTone.shelfPalest, WallTone.lightest - 0.1)
        // Muted by day, whatever the work: "zdecydowanie bardziej stonowane".
        for hex in ["#0A1A33", "#F2C230", "#8B1E1E", "#00A0FF"] {
            let day = WallTone.shelf(try XCTUnwrap(WallTone.rgb(hex)), dark: false)
            XCTAssertLessThan((day.max() ?? 1) - (day.min() ?? 0), 0.2, hex)
        }
        XCTAssertLessThan(WallTone.shelfNight, Self.light(Theme.frameCard, dark: true))
        for ink in [Theme.shelfInk, Theme.shelfVermilion] {
            XCTAssertGreaterThanOrEqual((WallTone.shelfDeepest + 0.05) / (Self.light(ink, dark: false) + 0.05), 4.5)
            XCTAssertGreaterThanOrEqual((Self.light(ink, dark: true) + 0.05) / (WallTone.shelfNight + 0.05), 4.5)
        }
    }

    private static func light(_ color: Color, dark: Bool) -> Double {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
            .getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return WallTone.luminance([red, green, blue].map { Double($0) })
    }

    func testTheTabSaysHowManyFrames() {
        XCTAssertEqual(RootView.Screen.now.name(severalFrames: false), "Ramka")
        XCTAssertEqual(RootView.Screen.now.name(severalFrames: true), "Ramki")
        XCTAssertEqual(RootView.Screen.gallery.name(severalFrames: true), "Galeria")
    }
}
