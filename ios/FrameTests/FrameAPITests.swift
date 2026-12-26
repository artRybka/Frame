import UIKit
import SwiftUI
import XCTest
@testable import Frame

final class FrameAPITests: XCTestCase {
    func testDecodesPlayerViewFromServer() throws {
        let json = """
        {
          "mode": "art",
          "playlist": {"id": 3, "name": "Japońskie drzeworyty", "description": "", "kind": "smart",
                       "rules": {"query": "woodblock", "artists": [], "styles": [], "subjects": [],
                                 "colors": [], "kinds": [], "sources": [], "year_from": null,
                                 "year_to": null, "favorites_only": false, "min_suitability": null},
                       "item_count": 21, "cover_item_ids": ["aic:24645"]},
          "current": {"title": "Under the Wave off Kanagawa", "description": "Katsushika Hokusai",
                      "source": "aic", "created": "2026-10-24T05:00:00+00:00",
                      "preview_url": "/api/previews/ABC.png", "item": null},
          "upcoming": [{"id": "aic:4371", "kind": "artwork", "source": "aic", "title": "Hamamatsu",
                        "artist": "Utagawa Hiroshige", "date_text": "1832", "year": 1832,
                        "colors": [{"hex": "#c1b59d", "weight": 0.4}], "width": 900, "height": 600,
                        "favorite": false, "suitability": 0.88}],
          "queued": ["aic:4371"],
          "history": [],
          "hold": {"until": null, "forever": true},
          "last_change_at": "2026-10-24T05:00:00+00:00",
          "next_change_at": "2026-10-25T05:00:00+00:00",
          "busy": false,
          "last_error": null,
          "progress": {"stage": "downloading", "phase": "loading", "active": true,
                       "title": "Under the Wave off Kanagawa", "fraction": 0.31, "seconds_left": 47,
                       "started_at": "2026-10-24T05:00:00+00:00", "finished_at": null, "message": null}
        }
        """
        let view = try LiveBackend.decoder().decode(PlayerView.self, from: Data(json.utf8))
        XCTAssertEqual(view.progress?.stage, "downloading")
        XCTAssertEqual(view.progress?.phaseIndex, 1)
        XCTAssertEqual(view.progress?.secondsLeft, 47)
        XCTAssertEqual(view.playlist?.itemCount, 21)
        XCTAssertEqual(view.playlist?.rules.query, "woodblock")
        XCTAssertEqual(view.current?.previewUrl, "/api/previews/ABC.png")
        XCTAssertEqual(view.upcoming.first?.aspectRatio ?? 0, 1.5, accuracy: 0.001)
        XCTAssertEqual(view.queued, ["aic:4371"])
        XCTAssertEqual(view.hold?.forever, true)
        XCTAssertNotNil(When.schedule(view.nextChangeAt))
    }

    func testDailyWorkDecodesFromServer() throws {
        // GET /api/daily as the server answers it (tests/test_daily.py).
        let json = """
        {
         "day": "2026-10-30",
         "item": {
          "item": {
           "id": "met:1",
           "kind": "artwork",
           "source": "met",
           "source_id": "met:1",
           "title": "Under the Wave off Kanagawa",
           "artist": "Katsushika Hokusai",
           "artist_bio": "",
           "date_text": "ca. 1830–32",
           "year": 1831,
           "medium": "",
           "classification": "",
           "styles": [],
           "subjects": [],
           "culture": "",
           "museum": "",
           "credit": "",
           "license": "",
           "url": "",
           "description": "",
           "image_url": "",
           "thumb_url": "",
           "width": 3000,
           "height": 2000,
           "colors": [],
           "color_tags": [],
           "keywords": [],
           "terms": [],
           "suitability": 0.95,
           "tint_spread": null,
           "favorite": false,
           "excluded": false,
           "pooled": false,
           "added_at": "2026-10-30T20:07:09+00:00",
           "last_shown_at": null,
           "show_count": 0,
           "photo": null,
           "framing": {},
           "look": null
          },
          "in_library": true,
          "work": "hokusai|under wave off kanagawa",
          "twin": null,
          "replaces": null
         },
         "title": "Wielka fala w Kanagawie",
         "teaser": "Fala z pazurami i święta góra schowana w jej dolinie.",
         "focus": {
          "x": 0.64,
          "y": 1.0
         },
         "why_today": "Jutro mija 266 lat od urodzin Hokusaia.",
         "writing": false,
         "written": true,
         "headline": "Pocztówka z pielgrzymki",
         "context": [
          "Hokusai miał około siedemdziesięciu lat.",
          "Nowością był błękit pruski."
         ],
         "artist": "Katsushika Hokusai, malarz i rysownik z Edo, zmieniał imię ponad trzydzieści razy.",
         "facts": [],
         "composition_versions": [
          {"made": "2026-11-02T08:00:00+00:00", "shown": false},
          {"made": "2026-11-03T15:10:00+00:00", "shown": true}
         ],
         "composition_pending": false,
         "composition": {
          "views": [
           {
            "title": "Geometria",
            "grid": "golden",
            "text": "Szczyt w złotym punkcie.",
            "marks": [
             {"shape": "loop", "points": [{"x": 0.62, "y": 0.62}, {"x": 0.66, "y": 0.66}], "title": "Fudżi", "text": "w złotym punkcie"},
             {"shape": "arrow", "points": [{"x": 0.1, "y": 0.9}, {"x": 0.3, "y": 0.1}, {"x": 0.55, "y": 0.35}], "title": "Łuk fali", "text": ""}
            ]
           }
          ],
          "points": [
           {
            "x": 0.63,
            "y": 0.66,
            "title": "Fudżi",
            "text": "Mała i nieruchoma."
           },
           {
            "x": 1.0,
            "y": 0.0,
            "title": "Poza obrazem",
            "text": "Przycięty do brzegu."
           }
          ],
          "lines": [
           {
            "label": "Łuk fali",
            "points": [
             {
              "x": 0.0,
              "y": 0.97
             },
             {
              "x": 0.4,
              "y": 0.1
             }
            ]
           }
          ]
         },
         "colour": "Dwa błękity i biel papieru.",
         "details": [
          {"title": "Pazury piany", "text": "Grzbiet rozpada się w palce.", "x": 0.4, "y": 0.1,
           "w": 0.2, "h": 0.3, "image": "/api/daily/detail?day=2026-10-30&n=0&v=ab12"}
         ],
         "on_frame": "Błękit i biel to czyste tusze ramki.",
         "similar": [
          {
           "item": {
            "item": {
             "id": "met:2",
             "kind": "artwork",
             "source": "met",
             "source_id": "met:2",
             "title": "South Wind, Clear Sky",
             "artist": "Katsushika Hokusai",
             "artist_bio": "",
             "date_text": "",
             "year": 1831,
             "medium": "",
             "classification": "",
             "styles": [],
             "subjects": [],
             "culture": "",
             "museum": "",
             "credit": "",
             "license": "",
             "url": "",
             "description": "",
             "image_url": "",
             "thumb_url": "",
             "width": 3000,
             "height": 2000,
             "colors": [],
             "color_tags": [],
             "keywords": [],
             "terms": [],
             "suitability": 0.7,
             "tint_spread": null,
             "favorite": false,
             "excluded": false,
             "pooled": false,
             "added_at": "2026-10-30T20:07:09+00:00",
             "last_shown_at": null,
             "show_count": 0,
             "photo": null,
             "framing": {},
             "look": null
            },
            "in_library": true,
            "work": "hokusai|south wind clear sky",
            "twin": null,
            "replaces": null
           },
           "why": "ta sama seria"
          }
         ],
         "legacy": [
          {
           "year": "1905",
           "who": "Claude Debussy",
           "title": "Morze",
           "text": "Fala na okładce partytury.",
           "quote": "",
           "search": "Debussy La Mer",
           "item": null
          }
         ],
         "by_artist": [
          {
            "item": {
             "id": "met:2",
             "kind": "artwork",
             "source": "met",
             "source_id": "met:2",
             "title": "South Wind, Clear Sky",
             "artist": "Katsushika Hokusai",
             "artist_bio": "",
             "date_text": "",
             "year": 1831,
             "medium": "",
             "classification": "",
             "styles": [],
             "subjects": [],
             "culture": "",
             "museum": "",
             "credit": "",
             "license": "",
             "url": "",
             "description": "",
             "image_url": "",
             "thumb_url": "",
             "width": 3000,
             "height": 2000,
             "colors": [],
             "color_tags": [],
             "keywords": [],
             "terms": [],
             "suitability": 0.7,
             "tint_spread": null,
             "favorite": false,
             "excluded": false,
             "pooled": false,
             "added_at": "2026-10-30T20:07:09+00:00",
             "last_shown_at": null,
             "show_count": 0,
             "photo": null,
             "framing": {},
             "look": null
            },
            "in_library": true,
            "work": "hokusai|south wind clear sky",
            "twin": null,
            "replaces": null
           }
         ],
         "sources": [
          "obraz",
          "Wikipedia"
         ],
         "model": "claude-opus-5-6",
         "previous": []
        }
        """
        let work = try LiveBackend.decoder().decode(DailyWork.self, from: Data(json.utf8))
        XCTAssertTrue(work.written)
        XCTAssertEqual(work.title, "Wielka fala w Kanagawie")
        XCTAssertEqual(work.focus?.y, 1.0)
        XCTAssertEqual(work.headline, "Pocztówka z pielgrzymki")
        XCTAssertEqual(work.artist?.hasPrefix("Katsushika Hokusai"), true)
        XCTAssertEqual(work.composition?.points.first?.title, "Fudżi")
        XCTAssertEqual(work.composition?.lines.first?.points.count, 2)
        XCTAssertEqual(work.compositionVersions?.map(\.shown), [false, true])
        XCTAssertNotNil(When.date(work.compositionVersions?.last?.made))
        XCTAssertEqual(work.compositionPending, false)
        XCTAssertEqual(work.details?.first?.title, "Pazury piany")
        XCTAssertEqual(work.details?.first?.image, "/api/daily/detail?day=2026-10-30&n=0&v=ab12")
        XCTAssertEqual(work.similar.first?.why, "ta sama seria")
        XCTAssertNil(work.legacy.first?.item)
        XCTAssertEqual(work.byArtist?.map(\.id), ["met:2"])
        // Kept for the next launch with Discover's rows, and read back.
        let brief = StudyBrief(item: work.item, title: work.title, day: work.day)
        let snapshot = DiscoverCache.Snapshot(rows: [], themes: [], daily: work, studies: [brief])
        let saved = try LiveBackend.decoder().decode(
            DiscoverCache.Snapshot.self, from: try LiveBackend.encoder().encode(snapshot)
        )
        XCTAssertEqual(saved.daily, work)
        XCTAssertEqual(saved.studies, [brief])
        let older = try LiveBackend.decoder().decode(
            DiscoverCache.Snapshot.self, from: Data(#"{"rows": [], "themes": []}"#.utf8)
        )
        XCTAssertNil(older.daily)
        XCTAssertNil(older.studies)
        let take = try XCTUnwrap(work.composition?.takes.first)
        XCTAssertEqual(take.grid, "golden")
        XCTAssertEqual(take.marks.map(\.shape), ["loop", "arrow"])
        let size = CGSize(width: 300, height: 200)
        for mark in take.marks {
            XCTAssertFalse(Pencil.paths(for: mark, in: size, seed: 1).isEmpty)
            let spot = Pencil.numberSpot(for: mark, in: size)
            XCTAssertTrue((0...size.width).contains(spot.x) && (0...size.height).contains(spot.y))
        }
        // The analysis' own marks: a rhythm (pairs), a perspective's rays, a movement.
        let rhythm = DailyWork.Mark(
            shape: "rhythm",
            points: [.init(x: 0.2, y: 0.8), .init(x: 0.21, y: 0.3), .init(x: 0.4, y: 0.3), .init(x: 0.4, y: 0.8), .init(x: 0.6, y: 0.82), .init(x: 0.59, y: 0.32)],
            title: "Rytm masztów", text: ""
        )
        let rays = DailyWork.Mark(
            shape: "rays", points: [.init(x: 0.5, y: 0.45), .init(x: 0, y: 0), .init(x: 1, y: 0), .init(x: -0.2, y: 0.9)],
            title: "Punkt zbiegu", text: ""
        )
        let motion = DailyWork.Mark(
            shape: "motion", points: [.init(x: 0.9, y: 0.6), .init(x: 0.6, y: 0.65), .init(x: 0.3, y: 0.5)],
            title: "Lot", text: ""
        )
        XCTAssertEqual(Pencil.paths(for: rhythm, in: size, seed: 1).count, 3)  // a stroke a beat, nothing between
        XCTAssertEqual(Pencil.paths(for: rays, in: size, seed: 1).count, 3)
        XCTAssertGreaterThan(Pencil.paths(for: motion, in: size, seed: 1).count, 3)  // with speed lines and a head
        let strokes = Pencil.beats(rhythm.points.map { CGPoint(x: $0.x * 300, y: $0.y * 200) })
        let slopes = Set(strokes.map { (($0[1].x - $0[0].x) / ($0[1].y - $0[0].y) * 1e6).rounded() })
        XCTAssertEqual(slopes.count, 1)  // parallel
        XCTAssertEqual(rays.anchor, rays.points[0])
        // A wedge keeps its corners: a stroke a side, not one curve swinging wide.
        let wedge = [CGPoint(x: 300, y: 40), CGPoint(x: 100, y: 55), CGPoint(x: 98, y: 140), CGPoint(x: 300, y: 160)]
        XCTAssertEqual(Pencil.corners(wedge).count, 3)
        XCTAssertEqual(Pencil.corners([CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 10), CGPoint(x: 200, y: 0)]).count, 1)
        let wedgeMark = DailyWork.Mark(
            shape: "line", points: wedge.map { .init(x: $0.x / 300, y: $0.y / 200) }, title: "Klin", text: ""
        )
        XCTAssertEqual(Pencil.paths(for: wedgeMark, in: size, seed: 1).count, 3)
        for mark in [rhythm, rays, motion] {
            let spot = Pencil.numberSpot(for: mark, in: size)
            XCTAssertTrue((0...size.width).contains(spot.x) && (0...size.height).contains(spot.y))
        }
        // 0.42 servers: the points and lines become one take.
        var old = try XCTUnwrap(work.composition)
        old.views = nil
        XCTAssertEqual(old.takes.first?.marks.first?.title, "Fudżi")
        XCTAssertEqual(old.takes.first?.marks.count, 3)
    }

    func testPhotoBoardDecodesFromServer() throws {
        let json = """
        {"photos": ["icloud:a", "icloud:b"], "mat": "#1f1e1c",
         "layouts": [{"orientation": "portrait", "grid": "auto", "shown": "B",
                      "windows": [{"photo": 1, "rect": [0.05, 0.05, 0.9, 0.4], "crop": [0.0, 0.1, 1.0, 0.5]},
                                  {"photo": 0, "rect": [0.05, 0.5, 0.9, 0.45], "crop": [0.2, 0.0, 0.6, 1.0]}]}]}
        """
        let board = try LiveBackend.decoder().decode(PhotoBoard.self, from: Data(json.utf8))
        XCTAssertEqual(board.layout(portrait: true, grid: "auto")?.shown, "B")
        XCTAssertNil(board.layout(portrait: false, grid: "auto"))
        XCTAssertEqual(board.layout(portrait: true, grid: "auto")?.windows.first?.photo, 1)
    }

    func testNotificationSettingsDecodeFromServer() throws {
        let json = """
        {"key": {"key_id": "ABCDE12345", "team_id": "3MQRJF4A9D", "added_at": "2026-10-31T12:00:00+00:00"},
         "kinds": [{"key": "battery", "title": "Bateria poniżej 20%", "hint": "Raz na rozładowanie."},
                   {"key": "daily", "title": "Dzieło dnia", "hint": "Codziennie o 8:30."}],
         "device": {"token": "abab", "sandbox": false, "kinds": ["daily"], "name": "iPhone",
                    "added_at": "2026-10-31T12:00:00+00:00", "last_sent_at": null, "last_error": null},
         "devices": 1}
        """
        let settings = try LiveBackend.decoder().decode(NotificationSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.key?.keyId, "ABCDE12345")
        XCTAssertEqual(settings.kinds.map(\.key), ["battery", "daily"])
        XCTAssertEqual(settings.device?.kinds, ["daily"])
        let body = try LiveBackend.encoder().encode(PushDeviceUpdate(sandbox: true, kinds: nil, name: "iPhone"))
        let sent = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(sent?["sandbox"] as? Bool, true)
        XCTAssertNil(sent?["kinds"])  // nil keeps the server's kinds
    }

    func testStudyViewDecodesFromServer() throws {
        // GET /api/study/<id> while Claude writes (tests/test_study.py).
        let json = #"{"status": "writing", "error": "", "work": null, "cost_usd": 0.14}"#
        let view = try LiveBackend.decoder().decode(StudyView.self, from: Data(json.utf8))
        XCTAssertTrue(view.isPending)
        XCTAssertNil(view.work)
        XCTAssertEqual(view.costUsd, 0.14, accuracy: 0.001)
    }

    func testStudiesListWorksOfTheDayToo() throws {
        // GET /api/studies (tests/test_study.py): a work of the day opens its
        // day's page, a study asked for its study; older servers send no day.
        let item = """
         {
          "item": {
           "id": "met:1",
           "kind": "artwork",
           "source": "met",
           "source_id": "met:1",
           "title": "Under the Wave off Kanagawa",
           "artist": "Katsushika Hokusai",
           "artist_bio": "",
           "date_text": "ca. 1830–32",
           "year": 1831,
           "medium": "",
           "classification": "",
           "styles": [],
           "subjects": [],
           "culture": "",
           "museum": "",
           "credit": "",
           "license": "",
           "url": "",
           "description": "",
           "image_url": "",
           "thumb_url": "",
           "width": 3000,
           "height": 2000,
           "colors": [],
           "color_tags": [],
           "keywords": [],
           "terms": [],
           "suitability": 0.95,
           "tint_spread": null,
           "favorite": false,
           "excluded": false,
           "pooled": false,
           "added_at": "2026-10-30T20:07:09+00:00",
           "last_shown_at": null,
           "show_count": 0,
           "photo": null,
           "framing": {},
           "look": null
          },
          "in_library": true,
          "work": "hokusai|under wave off kanagawa",
          "twin": null,
          "replaces": null
         }
        """
        let json = """
        [{"item": \(item), "title": "Wielka fala", "day": "2026-10-30"},
         {"item": \(item), "title": "Wielka fala", "day": null},
         {"item": \(item), "title": "Wielka fala"}]
        """
        let briefs = try LiveBackend.decoder().decode([StudyBrief].self, from: Data(json.utf8))
        XCTAssertEqual(briefs.map(\.route), [
            DailyRoute(day: "2026-10-30", study: "met:1"),
            DailyRoute(day: nil, study: "met:1"),
            DailyRoute(day: nil, study: "met:1"),
        ])
    }

    func testNowCacheKeepsTeraz() throws {
        let json = """
        {"playlist": null,
         "current": {"title": "Fala", "description": "", "source": "aic",
                     "created": "2026-10-31T06:00:00+00:00", "preview_url": "/api/previews/ABC.png",
                     "item": null, "polish": null},
         "upcoming": [{"id": "aic:4371", "kind": "artwork", "source": "aic", "title": "Hamamatsu",
                       "artist": "Utagawa Hiroshige", "date_text": "1832", "year": 1832,
                       "colors": [{"hex": "#c1b59d", "weight": 0.4}], "width": 900, "height": 600,
                       "favorite": false, "suitability": 0.88}],
         "queued": ["aic:4371"], "history": [], "hold": null,
         "last_change_at": null, "next_change_at": "2026-11-01T06:00:00+00:00",
         "busy": false, "last_error": null,
         "history_marks": {"europeana:/2048_x/Item": {"at": "2026-10-30T06:00:00+00:00", "origin": "app"}}}
        """
        let player = try LiveBackend.decoder().decode(PlayerView.self, from: Data(json.utf8))
        let snapshot = NowCache.Snapshot(player: player, orientation: "portrait", imageURL: "/api/previews/ABC.png")
        let data = try XCTUnwrap(NowCache.encode(snapshot))
        let back = try XCTUnwrap(NowCache.decode(data))
        XCTAssertEqual(back.orientation, "portrait")
        XCTAssertEqual(back.imageURL, back.player.current?.previewUrl)
        XCTAssertEqual(back.player.upcoming.map(\.id), ["aic:4371"])
        XCTAssertEqual(back.player.queued, ["aic:4371"])
        XCTAssertEqual(back.player.nextChangeAt, "2026-11-01T06:00:00+00:00")
        XCTAssertEqual(
            back.player.historyMarks?.keys.sorted(), player.historyMarks?.keys.sorted(),
            "ids as the server sent them, not turned into camel case"
        )
        XCTAssertNil(NowCache.decode(Data("{}".utf8)))
    }

    func testDecodesUndeliveredPicture() throws {
        let json = """
        {"state": "failed", "failure": "timeout", "failed_at": "2026-10-26T06:00:00+00:00",
         "message": "panel did not download the image in time", "asleep_until": null,
         "shown_at": "2026-10-25T18:00:02.120+00:00",
         "on_frame": {"title": "Most w Argenteuil", "description": "", "source": "aic",
                      "created": "2026-10-25T18:00:00+00:00", "preview_url": "/api/previews/OLD.png",
                      "item": null}}
        """
        var delivery = try LiveBackend.decoder().decode(Delivery.self, from: Data(json.utf8))
        XCTAssertTrue(delivery.isFailed)
        XCTAssertFalse(delivery.isShown)
        XCTAssertEqual(delivery.headline, "Nie dotarł na ramkę")
        XCTAssertTrue(delivery.explanation.contains("ramka nie pobrała obrazu"))
        XCTAssertEqual(delivery.onFrame?.previewUrl, "/api/previews/OLD.png")
        delivery = Delivery(state: "waiting", asleepUntil: "07:00")
        XCTAssertEqual(delivery.explanation, "Ramka śpi do 07:00, obraz trafi na nią po przebudzeniu.")
        XCTAssertTrue(Delivery(state: "unknown").isShown)

        // Economy: when the frame's alarm brings it, and a wake it missed.
        let wake = ISO8601DateFormatter().string(from: Date.now.addingTimeInterval(3 * 3600 + 600))
        delivery = Delivery(state: "waiting", asleepUntil: "19:00", asleepUntilAt: wake)
        XCTAssertTrue(delivery.headline.hasPrefix("Pojawi się "))
        XCTAssertEqual(delivery.explanation, "Aby pokazać obraz wcześniej, naciśnij przycisk na ramce.")
        delivery.missedWakeAt = wake
        XCTAssertTrue(delivery.headline.hasPrefix("Ramka nie obudziła się o "))
        XCTAssertTrue(delivery.explanation.hasPrefix("Spróbuje znowu "))
    }

    func testDraftKeepsAPlaylistPresentedMeanwhile() {
        var base = FrameSettings.defaults
        base.playlistId = 1  // Vermeer
        var draft = base
        draft.art.mat = "picture_dark"  // edited on the Frame tab
        var current = base
        current.playlistId = 2  // Van Gogh, presented from Playlists
        let saved = draft.rebased(from: base, onto: current)
        XCTAssertEqual(saved.playlistId, 2)
        XCTAssertEqual(saved.art.mat, "picture_dark")
        // A playlist picked in the draft itself wins.
        draft.playlistId = nil
        XCTAssertNil(draft.rebased(from: base, onto: current).playlistId)
    }

    func testSamplePhotosReachTheServerAndComeBack() throws {
        var settings = FrameSettings.defaults
        settings.multiPhotos = ["p1", "p2"]
        let json = try LiveBackend.encoder().encode(settings)
        XCTAssertTrue(String(decoding: json, as: UTF8.self).contains("\"multi_photos\":[\"p1\",\"p2\"]"))
        let decoded = try LiveBackend.decoder().decode(FrameSettings.self, from: json)
        XCTAssertEqual(decoded.multiPhotos, ["p1", "p2"])
        // A Frame tab draft made before they were added keeps them.
        let draft = FrameSettings.defaults
        XCTAssertEqual(draft.rebased(from: draft, onto: decoded).multiPhotos, ["p1", "p2"])
    }

    func testEconomySettingsAndCountdown() throws {
        var settings = FrameSettings.defaults
        settings.changeTimes = ["07:00", "19:00"]
        XCTAssertEqual(settings.checkMinutes, [])
        settings.powerMode = "economy"
        settings.checkEveryHours = 4
        // On the clock from midnight, but not at a change nor from 22:00 to 07:00.
        XCTAssertEqual(settings.checkMinutes, [8 * 60, 12 * 60, 16 * 60, 20 * 60])
        settings.checkQuietStart = nil
        XCTAssertEqual(settings.checkMinutes, [0, 4 * 60, 8 * 60, 12 * 60, 16 * 60, 20 * 60])
        settings.checkEveryHours = 1
        XCTAssertFalse(settings.checkMinutes.contains(7 * 60))
        XCTAssertEqual(settings.checkMinutes.count, 22)
        settings.checkQuietStart = "22:00"
        settings.changeTimes = ["00:50", "03:50"]
        settings.checkEveryHours = 4
        XCTAssertEqual(settings.checkMinutes, [8 * 60, 12 * 60, 16 * 60, 20 * 60])
        let json = try LiveBackend.encoder().encode(settings)
        XCTAssertTrue(String(decoding: json, as: UTF8.self).contains("\"power_mode\":\"economy\""))
        let decoded = try LiveBackend.decoder().decode(FrameSettings.self, from: json)
        XCTAssertTrue(decoded.isEconomy)
        XCTAssertEqual(decoded.checkQuietStart, "22:00")
        XCTAssertEqual(decoded.checkQuietEnd, "07:00")

        let now = Date.now
        let iso = { (seconds: TimeInterval) in ISO8601DateFormatter().string(from: now.addingTimeInterval(seconds)) }
        XCTAssertEqual(When.countdown(iso(6 * 3600 + 12 * 60), from: now), "za 6 h 12 min")
        XCTAssertEqual(When.countdown(iso(12 * 60), from: now), "za 12 min")
        XCTAssertEqual(When.countdown(iso(30), from: now), "za chwilę")
        XCTAssertEqual(Names.wakes(2), "pobudki")
        XCTAssertEqual(Names.wakes(5), "pobudek")
    }

    func testServerUpdateKeepsTheVersionBeingReplaced() throws {
        let json = """
        {"version": "0.42.0", "addon": false, "updater": true, "state": "updating",
         "update_available": false, "latest_version": "0.42.0", "updating_from": "0.41.2"}
        """
        let update = try LiveBackend.decoder().decode(ServerUpdate.self, from: Data(json.utf8))
        XCTAssertEqual(update.updatingFrom, "0.41.2")
        XCTAssertTrue(update.busy)
        let older = try LiveBackend.decoder().decode(
            ServerUpdate.self,
            from: Data(#"{"version": "0.42.0", "addon": false, "updater": true, "state": "idle", "update_available": false}"#.utf8)
        )
        XCTAssertNil(older.updatingFrom)
    }

    func testPanelAppDecodes() throws {
        let json = """
        {"active": true,
         "package": {"version": "2.0.0", "size": 24576, "uploaded_at": "2026-10-28T09:00:00+00:00",
                     "source": "0123456789ab"},
         "state": {"active": true, "seen_at": "2026-10-28T09:05:00+00:00", "build": "2.0.0",
                   "code": "abc", "screen": "2560x1440@1", "asleep": true,
                   "wake_at": "2026-10-28T19:00:00+01:00", "standby": false,
                   "missed_wake": null, "installed_at": null},
         "certificates": [{"role": "author", "subject": "CN=Frame", "expires_at": "2027-10-27T23:59:59+00:00"},
                          {"role": "distributor", "subject": "CN=Samsung", "expires_at": "2027-10-27T23:59:59+00:00"}],
         "certificates_expire_at": "2027-10-27T23:59:59+00:00"}
        """
        let app = try LiveBackend.decoder().decode(PanelAppView.self, from: Data(json.utf8))
        XCTAssertTrue(app.active)
        XCTAssertEqual(app.package?.size, 24576)
        XCTAssertEqual(app.state.standby, false)
        XCTAssertEqual(app.certificates?.map(\.role), ["author", "distributor"])
        XCTAssertNotNil(app.certificatesExpireAt)
        let status = try LiveBackend.decoder().decode(
            DeviceStatus.self,
            from: Data(#"{"configured": true, "panel_app": true, "certificates_expire_at": "2027-10-27T23:59:59+00:00", "mode_pending": "online", "power_state": "deep_sleep"}"#.utf8)
        )
        XCTAssertEqual(status.panelApp, true)
        XCTAssertEqual(status.certificatesExpireAt, "2027-10-27T23:59:59+00:00")
        XCTAssertEqual(status.modePending, "online")
        XCTAssertEqual(
            modePendingText(status),
            "Ramka przejdzie w tryb Online przy najbliższej pobudce albo po naciśnięciu przycisku na ramce. Teraz śpi bez Wi-Fi i zmiana do niej nie dotrze."
        )
    }

    func testNightTasksDecodeInPackages() throws {
        let json = """
        {"tasks": [
           {"name": "twins", "label": "Powtórki i detale", "paid": false, "group": "duplicates",
            "last": {"at": "2026-11-11T05:00:00+00:00", "took": 310.9, "failed": false,
                     "count": 1639, "nothing": false, "asked": false}},
           {"name": "gatekeeper", "label": "Strażnik katalogu", "paid": true, "group": "duplicates",
            "last": null},
           {"name": "rijks", "label": "Spis Rijksmuseum", "paid": false, "group": "indexes", "last": null}],
         "groups": [
           {"key": "duplicates", "label": "Powtórki i jakość", "about": "Powtórki i detale…",
            "tasks": ["twins", "gatekeeper"]},
           {"key": "indexes", "label": "Spisy muzeów", "about": "Lokalne spisy…", "tasks": ["rijks"]}],
         "running": null, "night_start": "01:30", "night_end": "06:00", "last_night": "2026-11-11"}
        """
        let night = try LiveBackend.decoder().decode(NightTasks.self, from: Data(json.utf8))
        XCTAssertEqual(night.groups?.map(\.key), ["duplicates", "indexes"])
        XCTAssertEqual(night.entries(of: night.groups![0]).map(\.name), ["twins", "gatekeeper"])
        XCTAssertEqual(night.tasks[1].group, "duplicates")
        // An older server: no packages, one list.
        let older = #"{"tasks": [{"name": "tidy", "label": "Porządki w plikach", "paid": false, "last": null}], "running": null, "night_start": "01:30", "night_end": "06:00", "last_night": null}"#
        let old = try LiveBackend.decoder().decode(NightTasks.self, from: Data(older.utf8))
        XCTAssertNil(old.groups)
        XCTAssertNil(old.tasks[0].group)
        XCTAssertNil(old.stages)
    }

    /// The steps of a work's way (Mateusz 2026-11-30), as the server gives
    /// them, and a work's own way for its card.
    func testTheWorksWayDecodes() throws {
        let json = """
        {"tasks": [
           {"name": "media", "label": "Technika dzieł", "paid": false, "group": "descriptions",
            "stage": "facts", "last": null},
           {"name": "tidy", "label": "Porządki w plikach", "paid": false, "group": "catalogue",
            "stage": null, "last": null}],
         "stages": [
           {"key": "facts", "label": "Fakty", "about": "Technika, muzeum…", "tasks": ["media"],
            "waiting": 610, "parts": [{"key": "medium", "label": "Technika", "waiting": 410}]},
           {"key": "picture", "label": "Obraz", "about": "Lepsza kopia…", "tasks": [], "beside": ["tidy"],
            "waiting": 0, "parts": []},
           {"key": "texts", "label": "Opisy", "about": "Słowa…", "tasks": [], "waiting": null, "parts": []}],
         "left": ["themes"], "groups": [], "background": ["media"],
         "running": null, "night_start": "01:30", "night_end": "06:00", "last_night": "2026-11-30"}
        """
        let night = try LiveBackend.decoder().decode(NightTasks.self, from: Data(json.utf8))
        XCTAssertEqual(night.stages?.map(\.key), ["facts", "picture", "texts"])
        XCTAssertEqual(night.stages?[0].parts?.first?.waiting, 410)
        XCTAssertNil(night.stages?[2].waiting)
        // What is no step of a work's way stands with the step the server
        // names, and nothing is left beside the way.
        XCTAssertNil(night.stages?[0].beside)
        XCTAssertEqual(night.beside(of: night.stages![1]).map(\.name), ["tidy"])
        XCTAssertEqual(WayTasks.besideRows(night, uses: []).count, 0)
        XCTAssertEqual(night.background, ["media"])
        XCTAssertTrue(WayTasks.waySubtitle(night).hasSuffix("serwer nadrabia w tle bezpłatne kroki."))
        XCTAssertEqual(night.tasks.map(\.stage), ["facts", nil])
        XCTAssertEqual(night.left, ["themes"])
        let way = """
        {"steps": [{"key": "copies", "label": "Kopie i detale", "state": "done", "waits": []},
                   {"key": "texts", "label": "Opisy", "state": "waits", "waits": ["Polski opis"]}],
         "at": "texts", "left_out": {"why": "copy", "label": "Kopia dzieła"}, "done": 1, "of": 2}
        """
        let got = try LiveBackend.decoder().decode(ItemWay.self, from: Data(way.utf8))
        XCTAssertEqual(got.at, "texts")
        XCTAssertEqual(got.leftOut?.why, "copy")
        XCTAssertEqual(ItemWaySection.line(got.steps[1]), "Opisy: czeka Polski opis")
        XCTAssertEqual(ItemWaySection.count(got), "1 z 2")
        let start = try LiveBackend.encoder().encode(NightStart(stage: "intake", works: 600))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: start) as? [String: Any])
        XCTAssertEqual(sent["stage"] as? String, "intake")
        XCTAssertEqual(sent["works"] as? Int, 600)
    }

    /// The whole way started for a chosen time (Mateusz 2026-12-01): the
    /// lengths the server offers, with the works each takes in, and the
    /// length a run was started for.
    func testTheWholeWaysLengthsDecode() throws {
        let json = """
        {"tasks": [{"name": "tidy", "label": "Porządki w plikach", "paid": false, "last": null}],
         "lengths": [{"seconds": 1800, "works": 300}, {"seconds": 3600, "works": 600},
                     {"seconds": 7200, "works": 1200}, {"seconds": 5400, "works": 900}],
         "running": {"tasks": ["tidy"], "asked": true, "started_at": "2026-12-01T10:00:00+00:00",
                     "current": "tidy", "done": [], "stopping": false, "seconds": 3600.0},
         "night_start": "01:30", "night_end": "06:00", "last_night": null}
        """
        let night = try LiveBackend.decoder().decode(NightTasks.self, from: Data(json.utf8))
        XCTAssertEqual(night.lengths?.map(\.seconds), [1800, 3600, 7200, 5400])
        XCTAssertEqual(night.running?.seconds, 3600)
        XCTAssertEqual(night.lengths.map { $0.map(LastNightCard.choice) }, [
            "30 minut · około 300 nowych dzieł", "1 godzina · około 600 nowych dzieł",
            "2 godziny · około \(1200.grouped) nowych dzieł", "1 godzina 30 minut · około 900 nowych dzieł",
        ])
        XCTAssertEqual(LastNightCard.asks(night), "Na jak długo uruchomić cały ciąg?")
        XCTAssertEqual(NightDuration.words(5 * 3600), "5 godzin")
        XCTAssertEqual(NightDuration.words(22 * 60), "22 minuty")
        let line = RunningCard.sinceLine("od 12 min", running: try XCTUnwrap(night.running))
        XCTAssertTrue(line.hasPrefix("Uruchomione od 12 min · najdalej do "), line)
        // An older server: one button, two hours.
        let older = #"{"tasks": [], "running": null, "night_start": "01:30", "night_end": "06:00", "last_night": null}"#
        let old = try LiveBackend.decoder().decode(NightTasks.self, from: Data(older.utf8))
        XCTAssertNil(old.lengths)
        XCTAssertEqual(LastNightCard.asks(old), "Uruchomić cały ciąg?")
        let start = try LiveBackend.encoder().encode(NightStart(seconds: 7200))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: start) as? [String: Any])
        XCTAssertEqual(sent["seconds"] as? Int, 7200)
        XCTAssertNil(sent["tasks"])
    }

    func testALastRunDecodes() throws {
        let run = try LiveBackend.decoder().decode(
            NightTasks.LastRun.self,
            from: Data(#"{"at": "2026-11-11T05:00:00+00:00", "took": 311, "failed": false, "count": 1639, "nothing": false, "asked": false, "summary": "1639 obrazów obejrzanych, 18 kopii"}"#.utf8)
        )
        XCTAssertEqual(run.summary, "1639 obrazów obejrzanych, 18 kopii")
        XCTAssertNil(run.idle)
        // Done by day in the background: no night's run, and told so.
        let idle = try LiveBackend.decoder().decode(
            NightTasks.LastRun.self,
            from: Data(#"{"at": "2026-11-30T13:00:00+00:00", "took": 600, "failed": false, "count": 375, "nothing": false, "asked": true, "idle": true, "summary": "375 przyciętych"}"#.utf8)
        )
        XCTAssertEqual(idle.idle, true)
        let entry = NightTasks.Entry(name: "crops", label: "Kadrowanie zdjęć dzieł", paid: false, last: idle)
        XCTAssertEqual(ServerTaskRow.lastText([entry])?.text.hasSuffix("375 przyciętych · w tle"), true)
    }

    func testPanelWifiDecodesAndExplainsAWrongNetwork() throws {
        let json = """
        {"configured": true, "panel_app": true, "wifi": {"read_at": "2026-10-28T20:00:00+00:00",
         "signal": 0.6, "level": 3, "ssid": "Sasiad IoT", "ip": "198.51.100.20", "frequency": 2437,
         "expected_ip": "192.0.2.20", "home_ssid": "Frame_IoT", "wrong_network": true}}
        """
        let status = try LiveBackend.decoder().decode(DeviceStatus.self, from: Data(json.utf8))
        let wifi = try XCTUnwrap(status.wifi)
        XCTAssertEqual(wifi.band, "2,4 GHz")
        XCTAssertEqual(wifi.strength, "sygnał średni (3/5)")
        XCTAssertTrue(wifi.warning?.contains("Sasiad IoT zamiast Frame_IoT") == true)
        let home = PanelWifi(readAt: "2026-10-28T20:00:00+00:00", signal: 0.2, ssid: "Frame_IoT")
        XCTAssertNil(home.warning)
        XCTAssertEqual(home.strength, "sygnał słaby (20 %)")
        XCTAssertNil(home.band)
        // The Wi-Fi icon's arcs: the panel's 0-5 bars, or the signal.
        XCTAssertEqual(wifi.arcs, 2)
        XCTAssertEqual(home.arcs, 1)
        XCTAssertEqual([0, 1, 2, 3, 4, 5].map { PanelWifi(readAt: "", level: $0).arcs }, [0, 1, 2, 2, 3, 3])
        XCTAssertEqual(PanelWifi(readAt: "", signal: 0.87).arcs, 3)
        XCTAssertNil(PanelWifi(readAt: "").arcs)
    }

    func testRestDecodes() throws {
        let status = try LiveBackend.decoder().decode(
            DeviceStatus.self,
            from: Data(#"{"configured": true, "battery_per_day": 9.2, "battery_days": 8.7, "rest_until": "2026-10-31T12:00:00+00:00", "switched_off": false}"#.utf8)
        )
        XCTAssertEqual(status.batteryDays, 8.7)
        XCTAssertEqual(status.restUntil, "2026-10-31T12:00:00+00:00")
        XCTAssertEqual(status.switchedOff, false)
        let rest = try LiveBackend.decoder().decode(
            RestResult.self, from: Data(#"{"ok": true, "until": null, "applies": "at_wake"}"#.utf8)
        )
        XCTAssertNil(rest.until)
        XCTAssertEqual(rest.applies, "at_wake")
    }

    func testBatteryEstimateDecodesAndReads() throws {
        let json = #"{"configured": true, "battery_days": 3.4, "battery": {"per_day":23.27,"days":3.4,"days_low":1.9,"days_high":13.8,"full_days":4.3,"full_days_low":2.4,"full_days_high":17.2,"hours_measured":0.0,"readings":0,"costs":{"standby_per_day":36.0,"deep_per_day":0.12,"per_wake":0.25,"per_change":0.3,"learnt":[0.0,0.0,0.0,0.0]},"day":{"standby_hours":15.0,"deep_hours":9.0,"wakes":2.0,"changes":1.0,"standby_cost":22.42,"deep_cost":0.04,"wakes_cost":0.5,"changes_cost":0.3}}}"#
        let status = try LiveBackend.decoder().decode(DeviceStatus.self, from: Data(json.utf8))
        let battery = try XCTUnwrap(status.battery)
        XCTAssertEqual(battery.costs.standbyPerDay, 36.0)
        XCTAssertEqual(battery.day.wakes, 2.0)
        XCTAssertEqual(BatteryText.span(3.4, low: 1.9, high: 13.8), "2–14 dni")
        XCTAssertEqual(BatteryText.span(9.2, low: 8.5, high: 10.1), "9 dni")
        XCTAssertEqual(BatteryText.span(1.0, low: nil, high: nil), "24 godz.")
        XCTAssertEqual(BatteryText.span(200, low: nil, high: nil), "7 mies.")
        XCTAssertEqual(BatteryText.percent(22.42), "22%")
        XCTAssertEqual(BatteryText.percent(0.26), "0,3%")
        XCTAssertEqual(BatteryText.percent(0.04), "<0,1%")
        XCTAssertEqual(BatteryText.count(2, one: "pobudka", few: "pobudki", many: "pobudek"), "2 pobudki")
        XCTAssertEqual(BatteryText.count(5, one: "pobudka", few: "pobudki", many: "pobudek"), "5 pobudek")
        XCTAssertEqual(BatteryText.count(1, one: "zmiana", few: "zmiany", many: "zmian"), "1 zmiana")
    }

    func testBatteryDayLinesReadingsAndCheckDecode() throws {
        let json = #"{"configured": true, "battery": {"per_day":7.0,"days":12.1,"days_low":9.2,"days_high":16.4,"full_days":14.3,"full_days_low":10.8,"full_days_high":19.3,"hours_measured":98.0,"readings":36,"costs":{"standby_per_day":41.0,"deep_per_day":0.5,"per_wake":0.55,"per_change":0.15,"learnt":[0.98,0.1,0.6,0.3],"per_change_wake":0.7,"per_check":0.72,"app_awake_minutes":3.0,"check_minutes":3.5},"day":{"standby_hours":0.0,"deep_hours":23.3,"wakes":9.0,"changes":2.0,"standby_cost":0.0,"deep_cost":0.47,"wakes_cost":6.1,"changes_cost":0.3,"checks":7.0,"sends":1.0,"lines":[{"kind":"checks","count":7.0,"each":0.72,"cost":5.0},{"kind":"changes","count":2.0,"each":0.7,"cost":1.4}]},"recent":[["2026-11-04T21:00:00+00:00",90],["2026-11-05T21:00:00+00:00",87]],"check":{"hours":24.0,"used":6.0,"expected":7.1}}}"#
        let status = try LiveBackend.decoder().decode(DeviceStatus.self, from: Data(json.utf8))
        let battery = try XCTUnwrap(status.battery)
        XCTAssertEqual(battery.day.lines?.map(\.kind), ["checks", "changes"])
        XCTAssertEqual(battery.recent?.last?.level, 87)
        XCTAssertNotNil(battery.recent?.first?.date)
        XCTAssertEqual(battery.check?.used, 6.0)
        XCTAssertEqual(battery.costs.checkMinutes, 3.5)
        XCTAssertEqual(BatteryText.every(0.5), "co 2 dni")
        XCTAssertEqual(BatteryText.minutes(3.5), "3,5 min")
        XCTAssertEqual(BatteryText.lineTitle("checks"), "Puste kontrole")
        XCTAssertEqual(BatteryText.lastSpan(24), "Ostatnia doba")
    }

    func testBatteryEstimatedWhileAsleepDecodes() throws {
        let json = #"{"configured": true, "battery_level": 80, "battery": {"per_day":10.0,"days":7.8,"full_days":10.0,"full_days_low":8.0,"full_days_high":12.0,"hours_measured":40.0,"readings":20,"costs":{"standby_per_day":12.0,"deep_per_day":0.12,"per_wake":0.25,"per_change":0.3,"learnt":[0.7,0.0,0.3,0.2]},"day":{"standby_hours":15.0,"deep_hours":9.0,"wakes":2.0,"changes":1.0,"standby_cost":7.5,"deep_cost":0.04,"wakes_cost":0.5,"changes_cost":0.3},"level":78,"read_level":80,"read_at":"2026-11-02T00:10:00+00:00"}}"#
        let status = try LiveBackend.decoder().decode(DeviceStatus.self, from: Data(json.utf8))
        let battery = try XCTUnwrap(status.battery)
        XCTAssertEqual(battery.level, 78)
        XCTAssertEqual(battery.readLevel, 80)
        XCTAssertNotNil(When.date(battery.readAt))
        // An older server: no estimate.
        let older = #"{"per_day":10.0,"full_days":10.0,"full_days_low":8.0,"full_days_high":12.0,"hours_measured":0.0,"readings":0,"costs":{"standby_per_day":12.0,"deep_per_day":0.12,"per_wake":0.25,"per_change":0.3,"learnt":[0,0,0,0]},"day":{"standby_hours":15.0,"deep_hours":9.0,"wakes":2.0,"changes":1.0,"standby_cost":7.5,"deep_cost":0.04,"wakes_cost":0.5,"changes_cost":0.3}}"#
        XCTAssertNil(try LiveBackend.decoder().decode(BatteryEstimate.self, from: Data(older.utf8)).level)
    }

    func testProgressPhasesAndLabels() {
        var progress = DisplayProgress(stage: "refreshing", phase: "displaying", active: true,
                                       title: "", fraction: 0.8, secondsLeft: 150)
        XCTAssertEqual(progress.phaseIndex, 2)
        progress = DisplayProgress(stage: "done", active: false, title: "", fraction: 1)
        XCTAssertEqual(progress.phaseIndex, DisplayProgress.phases.count)
        XCTAssertEqual(progress.stageLabel, "Obraz jest na ramce")
        // Waiting for the economy mode's wake: when it shows, not a warning.
        let wake = ISO8601DateFormatter().string(from: Date.now.addingTimeInterval(60))
        progress = DisplayProgress(stage: "waiting", active: false, title: "", fraction: 0.2, wakesAt: wake)
        XCTAssertTrue(progress.stageLabel.hasPrefix("Pojawi się "))
        progress.wakesAt = nil
        XCTAssertEqual(progress.stageLabel, "Obraz poczeka, aż ramka się obudzi")
    }

    func testEachPhaseFillsItsOwnPart() throws {
        let json = #"{"stage": "refreshing", "phase": "displaying", "active": true, "title": "Uliczka", "fraction": 0.7, "phase_fraction": 0.25}"#
        let progress = try LiveBackend.decoder().decode(DisplayProgress.self, from: Data(json.utf8))
        XCTAssertEqual(progress.stageLabel, "Ramka rysuje obraz")
        XCTAssertEqual(DisplayProgress.phases.map(\.label), ["Przygotowanie", "Wysyłanie", "Rysowanie"])
        XCTAssertEqual(progress.phaseFill(0), 1)
        XCTAssertEqual(progress.phaseFill(1), 1)
        XCTAssertEqual(progress.phaseFill(2), 0.25, accuracy: 0.001)
        // An older server: the whole way's share stands in for the phase's.
        let older = DisplayProgress(stage: "rendering", phase: "processing", active: true, title: "", fraction: 0.05)
        XCTAssertEqual(older.phaseFill(0), 0.05, accuracy: 0.001)
        XCTAssertEqual(older.phaseFill(2), 0)
        // With "Ogranicz ruch" the old picture stays at first, the new one whole at the end.
        XCTAssertEqual(FrameDevelop.faded(at: 0), 0, accuracy: 0.001)
        XCTAssertEqual(FrameDevelop.faded(at: 1), 1, accuracy: 0.001)
    }

    func testPanelAddressChecks() {
        XCTAssertEqual(PanelAddress.host(" http://203.0.113.152/ "), "203.0.113.152")
        XCTAssertNil(PanelAddress.host("203.0.113.152; rm"))
    }

    func testPanelConfigUpdateKeepsPinUnlessTyped() throws {
        let update = PanelConfigUpdate(host: "203.0.113.152", pin: nil, port: 1515)
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: LiveBackend.encoder().encode(update)) as? [String: Any]
        )
        XCTAssertNil(json["pin"])  // left out: the server keeps its PIN
        XCTAssertNil(json["mac"])  // the server takes the frame's own
        let config = try LiveBackend.decoder().decode(
            PanelConfig.self,
            from: Data(#"{"host": "203.0.113.152", "mac": null, "port": 1515, "pin_set": true, "from_app": true}"#.utf8)
        )
        XCTAssertTrue(config.pinSet)
        XCTAssertTrue(config.fromApp)
    }

    func testSourceKeysFromServer() throws {
        let json = #"""
        [{"source": "si", "name": "Smithsonian", "about": "Muzea sztuki.",
          "signup": "https://api.data.gov/signup/", "key_set": true, "key_tail": "1234",
          "key_from_app": true},
         {"source": "paris", "name": "Paris Musées", "about": "Paryż.",
          "signup": "https://apicollections.parismusees.paris.fr/user/register",
          "key_set": false, "key_tail": null, "key_from_app": false}]
        """#
        let keys = try LiveBackend.decoder().decode([SourceKey].self, from: Data(json.utf8))
        XCTAssertEqual(keys.map(\.id), ["si", "paris"])
        XCTAssertEqual(keys[0].keyTail, "1234")
        XCTAssertFalse(keys[1].keySet)
    }

    func testAiSettingsFromServerAndPartialUpdates() throws {
        let json = #"""
        {"key_set": true, "key_tail": "abcd", "key_from_app": true, "pl_text": true,
         "keywords_artworks": true, "keywords_photos": false, "monthly_limit_usd": 5.0,
         "spent_usd": 0.42, "spent_by_kind": {"keywords": 0.42},
         "keywords_progress": {"done": 120, "waiting": 34, "refused": 1, "batch_items": 0,
                               "batch_done": 0},
         "pl_text_progress": null, "error": null}
        """#
        let settings = try LiveBackend.decoder().decode(AiSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.keyTail, "abcd")
        XCTAssertFalse(settings.keywordsPhotos)
        XCTAssertEqual(settings.keywordsProgress.done, 120)
        XCTAssertNil(settings.plTextProgress)

        let data = try LiveBackend.encoder().encode(AiSettingsUpdate(keywordsPhotos: false))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object as? [String: Bool], ["keywords_photos": false])  // the rest stays
    }

    func testEncodesSettingsInSnakeCase() throws {
        var settings = FrameSettings.defaults
        settings.playlistId = 4
        let data = try LiveBackend.encoder().encode(settings)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["playlist_id"] as? Int, 4)
        XCTAssertEqual(object["change_times"] as? [String], ["07:00"])
        XCTAssertEqual(object["change_every_days"] as? Int, 1)
        XCTAssertNotNil(object["quiet_start"])
        XCTAssertNil(object["interval_minutes"])
    }

    func testQuietHoursOffIsSentAsNull() throws {
        var settings = FrameSettings.defaults
        settings.quietStart = nil
        let text = String(decoding: try LiveBackend.encoder().encode(settings), as: UTF8.self)
        XCTAssertTrue(text.contains("\"quiet_start\":null"))
    }

    func testQuietHoursEndAtTheNextChange() {
        var settings = FrameSettings.defaults
        settings.changeTimes = ["19:00", "07:30"]
        XCTAssertEqual(settings.quietEnd, "07:30")
        settings.quietStart = "05:00"
        XCTAssertEqual(settings.quietEnd, "07:30")
        settings.quietStart = "07:30"
        XCTAssertEqual(settings.quietEnd, "19:00")
        settings.changeTimes = ["07:30"]
        XCTAssertNil(settings.quietEnd)
        XCTAssertEqual(ScheduleSection.nextFreeTime(after: ["07:00"]), "10:00")
        XCTAssertEqual(ScheduleSection.nextFreeTime(after: ["07:00", "22:00"]), "01:00")
    }

    func testDecodesSettingsFromAnOlderServer() throws {
        let json = """
        {"mode": "art", "playlist_id": null, "interval_minutes": 1440,
         "interval_minutes_battery": 1440, "quiet_start": "22:00", "quiet_end": "06:30",
         "shuffle": true, "avoid_repeat_days": 14, "orientation": "portrait", "rotation": 90,
         "art": {"preset": "painting", "fit": "auto", "margin": 0.05, "label": false},
         "photo": {"preset": "photo", "fit": "fill", "margin": 0, "label": false},
         "album_url": "", "timezone": "Europe/Warsaw", "status_poll_minutes": 15}
        """
        let settings = try LiveBackend.decoder().decode(FrameSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.changeTimes, ["06:30"])
        XCTAssertEqual(settings.changeEveryDays, 1)
        XCTAssertEqual(settings.quietStart, "22:00")
    }

    func testPhotoMultiSettingsRoundTrip() throws {
        var settings = FrameSettings.defaults
        settings.photo.fit = "multi"
        settings.photo.multiCount = 6
        settings.photo.multiGrid = "B"
        let data = try LiveBackend.encoder().encode(settings)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"multi_count\":6"))
        XCTAssertTrue(text.contains("\"multi_grid\":\"B\""))
        let back = try LiveBackend.decoder().decode(FrameSettings.self, from: data)
        XCTAssertEqual(back.photo, settings.photo)
        // Older servers send no multi fields.
        let old = #"{"preset": "photo", "fit": "fill", "margin": 0, "label": false}"#
        let pres = try LiveBackend.decoder().decode(Presentation.self, from: Data(old.utf8))
        XCTAssertEqual(pres.multiCount, 4)
        XCTAssertEqual(pres.multiGrid, "auto")
    }

    func testMultiGridsMatchTheServer() {
        XCTAssertEqual(Array(MultiGrid.all.keys).sorted(), Array(MultiGrid.counts))
        let canvas = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        for (count, grids) in MultiGrid.all {
            for grid in grids {
                let rects = grid.rects(in: canvas.size, margin: 0.07)
                XCTAssertEqual(rects.count, count)
                XCTAssertTrue(rects.allSatisfy { canvas.contains($0) })
            }
        }
        // Two portrait windows; on a portrait frame, two landscape ones.
        let pair = MultiGrid.grids(2)[0]
        let wide = pair.rects(in: canvas.size, margin: 0.07)[0]
        XCTAssertGreaterThan(wide.height, wide.width)
        let tall = pair.rects(in: CGSize(width: 1440, height: 2560), margin: 0.07)[0]
        XCTAssertGreaterThan(tall.width, tall.height)
    }

    func testRequestsCarryTokenAndEscapeIDs() throws {
        let api = LiveBackend(baseURL: URL(string: "http://frame.local:8099")!, token: "secret")
        let request = try XCTUnwrap(api.request(for: .thumb("aic:24645")))
        XCTAssertEqual(request.url?.absoluteString, "http://frame.local:8099/api/library/items/aic:24645/thumb")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        let preview = try XCTUnwrap(api.request(for: .path("/api/previews/X.png")))
        XCTAssertEqual(preview.url?.path, "/api/previews/X.png")
    }

    func testASharperCopyIsAskedForUnderItsOwnAddress() throws {
        // POST /api/library/items/<id>/sharpen (tests/test_sharper.py).
        let json = """
        {"status": "found", "sharper": {"url": "https://upload.wikimedia.org/a.jpg", "item_id": "wmc:9",
         "source": "wmc", "museum": "Wikimedia Commons", "width": 3600, "height": 2400}}
        """
        let view = try LiveBackend.decoder().decode(SharperView.self, from: Data(json.utf8))
        let copy = try XCTUnwrap(view.sharper)
        XCTAssertEqual(copy.itemId, "wmc:9")
        let api = LiveBackend(baseURL: URL(string: "http://frame.local:8099")!, token: "secret")
        let request = try XCTUnwrap(api.request(for: .original("aic:4760", version: copy.itemId)))
        XCTAssertEqual(request.url?.path, "/api/library/items/aic:4760/image")
        XCTAssertEqual(request.url?.query, "v=wmc:9")
        XCTAssertEqual(ImageRef.original("aic:4760", version: "wmc:9").itemID, "aic:4760")
    }

    func testRequestsFollowTheServerAddressInUse() throws {
        let home = try XCTUnwrap(URL(string: "http://192.0.2.10:8099"))
        let remote = try XCTUnwrap(URL(string: "http://nas.tail0.ts.net:8099/"))
        XCTAssertFalse(ServerRoute(home: home, remote: home).hasRemote)
        XCTAssertEqual(ServerRoute(home: home, active: .remote).active, .home)

        let atHome = ServerRoute(home: home, remote: remote)
        let built = LiveBackend(route: atHome, token: "secret").request("/api/items", query: [URLQueryItem(name: "q", value: "a b")])
        XCTAssertEqual(built.url?.absoluteString, "http://192.0.2.10:8099/api/items?q=a%20b")
        XCTAssertNil(atHome.rebased(built))

        let away = ServerRoute(home: home, remote: remote, active: .remote)
        let api = LiveBackend(route: away, token: "secret")
        let thumb = try XCTUnwrap(api.request(for: .thumb("aic:1")))
        XCTAssertEqual(thumb.url?.absoluteString, "http://nas.tail0.ts.net:8099/api/library/items/aic:1/thumb")
        let moved = try XCTUnwrap(away.rebased(built))
        XCTAssertEqual(moved.url?.absoluteString, "http://nas.tail0.ts.net:8099/api/items?q=a%20b")
        XCTAssertEqual(moved.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
        XCTAssertTrue(ServerRoute.neverArrived(URLError(.cannotConnectToHost)))
        XCTAssertFalse(ServerRoute.neverArrived(URLError(.timedOut)))
        XCTAssertTrue(ServerRoute.unreachable(URLError(.timedOut)))
        XCTAssertFalse(ServerRoute.unreachable(URLError(.cancelled)))
    }

    /// "Teraz" remembered at home shows away from home at once: the server's
    /// pictures are kept by their path, whichever address they came from.
    func testServerPicturesAreTheSameAtEitherAddress() async throws {
        let home = try XCTUnwrap(URL(string: "http://192.0.2.11:8099"))
        let remote = try XCTUnwrap(URL(string: "http://nas.tail1.ts.net:8099/"))
        ImageLoader.sameServer(ServerRoute(home: home, remote: remote))
        defer { ImageLoader.sameServer(nil) }
        let atHome = LiveBackend(route: ServerRoute(home: home, remote: remote), token: nil)
        let away = LiveBackend(route: ServerRoute(home: home, remote: remote, active: .remote), token: nil)
        let path = "/api/previews/same-at-both.jpg"
        let saved = try XCTUnwrap(atHome.request(for: .path(path)))
        let asked = try XCTUnwrap(away.request(for: .path(path)))
        XCTAssertNotEqual(saved.url, asked.url)

        let picture = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { _ in }
        await ImageLoader.shared.remember(picture, for: saved, maxPixel: 1600)
        XCTAssertTrue(ImageLoader.inMemory(for: asked, maxPixel: 1600) === picture)
        let found = try await ImageLoader.shared.image(for: asked, maxPixel: 1600, priority: .high)
        XCTAssertTrue(found === picture)
        // Somewhere else's picture of the same path is not the server's.
        let elsewhere = URLRequest(url: try XCTUnwrap(URL(string: "https://example.org\(path)")))
        XCTAssertNil(ImageLoader.inMemory(for: elsewhere, maxPixel: 1600))
    }

    /// A GET left waiting at the home address goes to the other one as soon
    /// as the app moves there, instead of waiting for the home one to time out.
    func testRequestsWaitingAtAnAddressLeftFollowTheServer() async throws {
        let home = try XCTUnwrap(URL(string: "http://192.0.2.12:8099"))
        let remote = try XCTUnwrap(URL(string: "http://nas.tail2.ts.net:8099"))
        let route = ServerRoute(home: home, remote: remote)
        let request = URLRequest(url: home.appending(path: "api/previews/x.jpg"))
        XCTAssertTrue(route.serves(request))
        XCTAssertFalse(route.serves(URLRequest(url: try XCTUnwrap(URL(string: "https://example.org/x.jpg")))))

        let started = Date.now
        let answer = Task {
            try await route.follow(request) { sent -> String in
                if sent.url?.host == "192.0.2.12" { try await Task.sleep(for: .seconds(60)) }
                return sent.url?.absoluteString ?? ""
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        route.use(.remote)
        let url = try await answer.value
        XCTAssertEqual(url, "http://nas.tail2.ts.net:8099/api/previews/x.jpg")
        XCTAssertLessThan(Date.now.timeIntervalSince(started), 5)

        // A write goes once, where it was meant to.
        var write = request
        write.httpMethod = "POST"
        route.use(.home)
        let posted = try await route.follow(write) { $0.url?.host ?? "" }
        XCTAssertEqual(posted, "192.0.2.12")
    }

    func testRequestsCutShortByTheBackgroundAreNotServerErrors() async {
        let absence = Absence()
        let timedOut = URLError(.timedOut)
        let before = absence.mark()
        XCTAssertFalse(absence.interrupted(timedOut, since: before))  // a server that did not answer

        absence.left()
        XCTAssertTrue(absence.interrupted(timedOut, since: before))  // frozen with the app
        let back = Date.now
        absence.cameBack(at: back)
        XCTAssertTrue(absence.interrupted(timedOut, since: before, now: back.addingTimeInterval(60)))

        let sentOnReturn = absence.mark()
        XCTAssertTrue(absence.interrupted(URLError(.notConnectedToInternet), since: sentOnReturn, now: back.addingTimeInterval(2)))
        XCTAssertFalse(absence.interrupted(timedOut, since: sentOnReturn, now: back.addingTimeInterval(60)))
        XCTAssertFalse(absence.interrupted(URLError(.cancelled), since: before))
        XCTAssertFalse(absence.interrupted(BackendError.http(status: 500, body: ""), since: before))

        absence.left()
        let waited = Task { await absence.whenBack(pause: 0) }
        absence.cameBack()
        await waited.value  // let go when the app is back
    }

    func testChangesCutShortGoAgainOnlyToAServerThatKeepsTheirAnswers() throws {
        let url = try XCTUnwrap(URL(string: "http://frame:8099/api/playlists"))
        var post = URLRequest(url: url)
        post.httpMethod = "POST"
        let keyed = Replays.keyed(post)
        let key = try XCTUnwrap(keyed.value(forHTTPHeaderField: Replays.keyHeader))
        XCTAssertEqual(Replays.keyed(keyed).value(forHTTPHeaderField: Replays.keyHeader), key)  // the same key again
        XCTAssertNil(Replays.keyed(URLRequest(url: url)).value(forHTTPHeaderField: Replays.keyHeader))  // a read

        let replays = Replays()
        let lost = URLError(.networkConnectionLost)
        XCTAssertTrue(replays.mayResend(URLRequest(url: url), after: lost))
        XCTAssertTrue(replays.mayResend(keyed, after: URLError(.cannotConnectToHost)))
        XCTAssertFalse(replays.mayResend(keyed, after: lost))  // an older server: it may have run

        let marked = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Frame-Replays": "1"]))
        replays.saw(marked)
        XCTAssertTrue(replays.mayResend(keyed, after: lost))
        XCTAssertFalse(replays.mayResend(post, after: lost))  // no key, no second run

        let image = try XCTUnwrap(URL(string: "http://frame:8099/panel/images/a.png"))
        replays.saw(try XCTUnwrap(HTTPURLResponse(url: image, statusCode: 200, httpVersion: nil, headerFields: [:])))
        XCTAssertTrue(replays.serverKeeps)  // only the API's answers count
        replays.saw(try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:])))
        XCTAssertFalse(replays.serverKeeps)
    }

    func testMultipartBodyContainsFieldsAndFile() throws {
        var form = MultipartForm()
        form.addField("hold", "forever")
        form.addFile("file", filename: "a.jpg", mimeType: "image/jpeg", data: Data([0xFF, 0xD8]))
        let body = String(decoding: form.body(), as: UTF8.self)
        XCTAssertTrue(body.contains("name=\"hold\"\r\n\r\nforever\r\n"))
        XCTAssertTrue(body.contains("filename=\"a.jpg\""))
        XCTAssertTrue(body.hasSuffix("--\(form.boundary)--\r\n"))
    }

    func testPolishPlurals() {
        XCTAssertEqual(Names.works(1), "1 dzieło")
        XCTAssertEqual(Names.works(3), "3 dzieła")
        XCTAssertEqual(Names.works(5), "5 dzieł")
        XCTAssertEqual(Names.works(12), "12 dzieł")
        XCTAssertEqual(Names.works(22), "22 dzieła")
    }

    func testDemoSuggestionsAndThemes() async throws {
        let demo = DemoBackend()
        let rows = try await demo.suggestions()
        XCTAssertEqual(rows.map(\.key), ["for-you", "theme", "zoom"])
        XCTAssertTrue(rows.allSatisfy { !$0.items.isEmpty })
        let themes = try await demo.themes()
        let theme = try XCTUnwrap(themes.first { $0.key == rows[1].theme })
        XCTAssertNotNil(theme.group)
        XCTAssertFalse(theme.cover?.isEmpty ?? true)
        // "Motyw dnia" comes after the artist of the week and before the cards
        // "Ponieważ lubisz" of "Dziś dla Ciebie" (Mateusz 2026-11-07).
        let shown = DiscoverLayout.themes(themes, rows: rows)
        let weekly = shown.filter { $0.group == DiscoverLayout.weekly }
        XCTAssertEqual(weekly.map(\.key), ["week-artist-utagawa-hiroshige", theme.key, "like-claude-monet", "like-katsushika-hokusai"])
        let day = weekly[1]
        XCTAssertEqual(day.name, "Motyw dnia: \(theme.name)")
        XCTAssertFalse(day.cover?.isEmpty ?? true)
        // The server's pick for the card's cover (paintings first) leads it.
        var picked = rows[1]
        let chosen = Array(picked.items.suffix(2).map(\.id))
        picked.cover = chosen
        let pickedCard = try XCTUnwrap(DiscoverLayout.dayCard(picked, themes: themes))
        XCTAssertEqual(pickedCard.cover?.prefix(2).map(\.id), chosen)
        XCTAssertEqual(pickedCard.cover?.count, min(4, picked.items.count))
        // Cover tiles ask for the work without its paper; the server's copy.
        XCTAssertEqual(page0Tile(picked), .tile(picked.items[0].id))
        // An older server names the group "Na ten tydzień": the same group.
        let old = themes.map { theme in
            var theme = theme
            if theme.group == DiscoverLayout.weekly { theme.group = DiscoverLayout.oldWeekly }
            return theme
        }
        let shownOld = DiscoverLayout.themes(old, rows: rows)
        XCTAssertFalse(shownOld.contains { $0.group == DiscoverLayout.oldWeekly })
        XCTAssertEqual(shownOld.filter { $0.group == DiscoverLayout.weekly }.count, shown.filter { $0.group == DiscoverLayout.weekly }.count)
        let page = try await demo.themePage(key: theme.key, page: 1)
        XCTAssertFalse(page.items.isEmpty)
        XCTAssertFalse(page.more)
        XCTAssertEqual(page.items.first?.thumb, .thumb(page.items[0].id))  // demo works are on the server
        XCTAssertNil(page.items[0].thumbFallback)
    }

    private func page0Tile(_ row: SuggestionRow) -> ImageRef? { row.items.first?.tile }

    func testTileAsksForTheWorkInsideItsPaper() throws {
        let backend = LiveBackend(baseURL: URL(string: "http://frame.local:8099")!, token: "t")
        let request = try XCTUnwrap(backend.request(for: .tile("cma:133655")))
        XCTAssertEqual(request.url?.path, "/api/library/items/cma:133655/thumb")
        XCTAssertEqual(request.url?.query, "tile=true")
        XCTAssertEqual(ImageRef.tile("cma:1").itemID, "cma:1")
    }

    func testThemeStreamsInLines() async throws {
        let json = #"{"items":[],"end":true,"more":true,"next_page":5,"failed":false}"#
        let last = try LiveBackend.decoder().decode(ThemeLine.self, from: Data(json.utf8))
        XCTAssertTrue(last.end && last.more && !last.failed)
        XCTAssertEqual(last.nextPage, 5)

        let demo = DemoBackend()
        let themes = try await demo.themes()
        let theme = try XCTUnwrap(themes.first)
        let page = try await demo.themePage(key: theme.key, page: 1)
        var lines: [ThemeLine] = []
        for try await line in try await demo.themeLines(key: theme.key, page: 1) { lines.append(line) }
        XCTAssertEqual(lines.last?.end, true)
        XCTAssertEqual(lines.flatMap(\.items).map(\.id), page.items.map(\.id))
        XCTAssertEqual(lines.count, (page.items.count + 3) / 4 + 1)  // a few works at a time
    }

    func testAHiddenWorkLeavesTheLibraryForUkryte() async throws {
        let demo = DemoBackend()
        let library = try await demo.items(LibraryQuery())
        let first = try XCTUnwrap(library.items.first)
        let hiddenBefore = try await demo.hiddenItems().items
        XCTAssertTrue(hiddenBefore.isEmpty)
        _ = try await demo.setExcluded(id: first.id, true)
        let hidden = try await demo.hiddenItems().items.map(\.id)
        XCTAssertEqual(hidden, [first.id])
        let listed = try await demo.items(LibraryQuery()).items.map(\.id)
        XCTAssertFalse(listed.contains(first.id))
        _ = try await demo.setExcluded(id: first.id, false)
        let after = try await demo.hiddenItems().items
        XCTAssertTrue(after.isEmpty)
    }

    func testMuseumThumbnailComesFromTheServer() async throws {
        let demo = DemoBackend()
        let themes = try await demo.themes()
        let theme = try XCTUnwrap(themes.first)
        let page = try await demo.themePage(key: theme.key, page: 1)
        var item = try XCTUnwrap(page.items.first).item
        item.thumbUrl = "https://www.artic.edu/iiif/2/abc/full/600,/0/default.jpg"
        let remote = RemoteItem(item: item, inLibrary: false)
        XCTAssertEqual(remote.thumb, .thumb(item.id))  // never straight from the museum
        XCTAssertNil(remote.thumbFallback)
    }

    func testMeasuredShapeOfAWorkWithoutSizeReachesTheGrid() async throws {
        let demo = DemoBackend()
        let themes = try await demo.themes()
        let theme = try XCTUnwrap(themes.first)
        let page = try await demo.themePage(key: theme.key, page: 1)
        var item = try XCTUnwrap(page.items.first).item
        item.width = nil
        item.height = nil
        var remote = RemoteItem(item: item, inLibrary: false)
        XCTAssertEqual(remote.summary.aspectRatio, 4.0 / 3.0, accuracy: 0.001)  // not known: landscape
        remote.aspect = 0.5
        XCTAssertEqual(remote.summary.aspectRatio, 0.5, accuracy: 0.001)
        item.width = 300
        item.height = 100
        remote.item = item
        XCTAssertEqual(remote.summary.aspectRatio, 3, accuracy: 0.001)  // the museum's own size first
    }

    func testSavingToPhotosPrefersTheMuseumsImage() async throws {
        let demo = DemoBackend()
        let themes = try await demo.themes()
        let page = try await demo.themePage(key: try XCTUnwrap(themes.first).key, page: 1)
        var item = try XCTUnwrap(page.items.first).item
        item.kind = .artwork
        item.imageUrl = "https://images.metmuseum.org/CRDImages/ep/original/DT1567.jpg"
        let sources = PhotoSaver.sources(for: item, backend: demo).map(\.url)
        XCTAssertEqual(sources.first, URL(string: item.imageUrl))
        XCTAssertEqual(sources.last, demo.request(for: .image(item.id))?.url)
        // A sharper copy from another source goes first: larger than the museum's own.
        item.sharper = SharperCopy(
            url: "https://upload.wikimedia.org/a.jpg", itemId: "wmc:9", source: "wmc",
            museum: "Wikimedia Commons", width: 3600, height: 2400
        )
        XCTAssertEqual(PhotoSaver.sources(for: item, backend: demo).first?.url, URL(string: "https://upload.wikimedia.org/a.jpg"))
        item.sharper = nil
        // Seen with its varnish taken off: saved so, from the server (Mateusz 2026-11-20).
        item.cleaned = Cleaned(kind: "varnish")
        XCTAssertEqual(PhotoSaver.sources(for: item, backend: demo).map(\.url), [demo.request(for: item.originalRef)?.url])
        XCTAssertEqual(PhotoSaver.colourNote(item), "Bez werniksu")
        item.cleaned = nil
        XCTAssertNil(PhotoSaver.colourNote(item))
        XCTAssertTrue(PhotoSaver.sources(for: item, framed: true, backend: demo).isEmpty)  // nothing around it
        item.kind = .photo  // an iCloud photo's address expires: the server's copy only
        XCTAssertEqual(PhotoSaver.sources(for: item, backend: demo).count, 1)
        item.artist = "Vincent van Gogh"
        item.title = "Irysy / Irises"
        XCTAssertEqual(PhotoSaver.fileName(for: item), "Vincent van Gogh – Irysy Irises")
    }

    func testThemesBecomePlaylists() async throws {
        let demo = DemoBackend()
        let made = try await demo.themePlaylist(key: "sea", play: false)
        XCTAssertEqual(made.playlist.theme, "sea")
        XCTAssertGreaterThan(made.playlist.itemCount, 0)
        let again = try await demo.themePlaylist(key: "sea", play: false)
        XCTAssertEqual(again.playlist.id, made.playlist.id)
        let card = try await demo.themes().first { $0.key == "sea" }
        XCTAssertEqual(card?.playlistId, made.playlist.id)
    }

    func testSearchPhrases() async throws {
        // One chip is one phrase; saved before phrases, each word a chip.
        XCTAssertEqual(SearchPhrases.tokens("\"nocna straż\" portret"), ["nocna straż", "portret"])
        XCTAssertEqual(SearchPhrases.tokens("nocna straż"), ["nocna", "straż"])
        XCTAssertEqual(SearchPhrases.tokens("  \"nocna   straż\" \"\" \"nocna straż"), ["nocna straż"])
        XCTAssertEqual(SearchPhrases.query(["nocna straż", "portret", " "]), "\"nocna straż\" portret")
        XCTAssertEqual(SearchPhrases.words(" nocna  straż "), ["nocna", "straż"])

        let chips = [
            SearchToken(kind: "word", key: "nocna straż", name: "nocna straż"),
            SearchToken(kind: "word", key: "portret", name: "portret"),
        ]
        var rules = PlaylistRules()
        rules.setTokens(chips)
        XCTAssertEqual(rules.query, "\"nocna straż\" portret")
        XCTAssertEqual(rules.tokens(names: [:]), chips)
    }

    func testSearchTokensRoundTrip() async throws {
        var rules = PlaylistRules(query: "mgła", artists: ["Claude Monet"], styles: ["Impressionism"])
        rules.terms = ["subject:sea", "years:1880-1914"]
        let tokens = rules.tokens(names: ["subject:sea": "Morze"])
        XCTAssertEqual(tokens.map(\.name), ["Claude Monet", "Morze", "1880–1914", "Impressionism", "mgła"])
        XCTAssertEqual(tokens[2].kind, "period")
        var back = PlaylistRules()
        back.setTokens(tokens)
        // The words put in anew are "Słowa" (Mateusz 2026-11-19).
        var slowa = rules
        slowa.seen = true
        XCTAssertEqual(back, slowa)
        XCTAssertEqual(rules.suggestedName(names: ["subject:sea": "Morze"]), "Claude Monet · Morze · 1880–1914")

        let demo = DemoBackend()
        let hits = try await demo.terms("mor")
        XCTAssertEqual(hits.first { $0.kind == "subject" }?.key, "subject:sea")
        XCTAssertEqual(hits.last?.kind, "word")
        let sea = try await demo.items(LibraryQuery(rules: PlaylistRules(terms: ["subject:sea"])))
        XCTAssertGreaterThan(sea.total, 0)
        let json = #"{"kind": "artist", "key": "Hokusai", "name": "Hokusai", "detail": "", "count": 3}"#
        XCTAssertEqual(try LiveBackend.decoder().decode(TermHit.self, from: Data(json.utf8)).count, 3)
    }

    func testLaterPagesLeaveOutCopiesOfWorks() async throws {
        let demo = DemoBackend()
        let themes = try await demo.themes()
        let theme = try XCTUnwrap(themes.first)
        let page = try await demo.themePage(key: theme.key, page: 1)
        var item = try XCTUnwrap(page.items.first).item
        item.year = 1889
        item.source = "met"
        let met = RemoteItem(item: item, inLibrary: false, work: "gogh|irises")
        // The same work from Commons: another id and source.
        let encoded = try LiveBackend.encoder().encode(item)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields["id"] = "wmc:1"
        fields["source"] = "wmc"
        fields["year"] = NSNull()
        let data = try JSONSerialization.data(withJSONObject: fields)
        var copy = try LiveBackend.decoder().decode(Item.self, from: data)
        let commons = RemoteItem(item: copy, inLibrary: false, work: "gogh|irises")
        copy.year = 1880
        let older = RemoteItem(item: copy, inLibrary: false, work: "gogh|irises")
        let other = RemoteItem(item: copy, inLibrary: false, work: "")
        XCTAssertEqual([met].adding([commons, met]).map(\.id), [met.id])
        XCTAssertEqual([met].adding([older]).map(\.id), [met.id, "wmc:1"])
        XCTAssertEqual([met].adding([other]).map(\.id), [met.id, "wmc:1"])
        // A better copy, come later, takes the place of the one shown.
        var better = met
        better.replaces = "wmc:1"
        XCTAssertEqual([commons].adding([better]).map(\.id), [met.id])
        let decoded = try LiveBackend.decoder().decode(
            RemoteItem.self, from: try LiveBackend.encoder().encode(met)
        )
        XCTAssertEqual(decoded.work, "gogh|irises")
    }

    func testMuseumIsWhereTheWorkHangsNotWhereItsPictureIsFrom() async throws {
        let demo = DemoBackend()
        let themes = try await demo.themes()
        let theme = try XCTUnwrap(themes.first)
        let page = try await demo.themePage(key: theme.key, page: 1)
        let item = try XCTUnwrap(page.items.first).item
        let encoded = try LiveBackend.encoder().encode(item)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        fields["source"] = "wmc"
        fields["museum"] = "Wikimedia Commons"
        // A server before 1.81 says nothing: the source, as before.
        fields.removeValue(forKey: "held_by")
        var older = try LiveBackend.decoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertNil(older.heldBy)
        XCTAssertEqual(older.museumShown, "Wikimedia Commons")
        older.kind = .photo
        XCTAssertEqual(older.museumShown, "Wikimedia Commons")
        // Not known yet: nothing, the picture's source is no museum.
        fields["held_by"] = ""
        let unknown = try LiveBackend.decoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertEqual(unknown.museumShown, "")
        fields["held_by"] = "Muzeum Narodowe w Warszawie"
        let known = try LiveBackend.decoder().decode(Item.self, from: JSONSerialization.data(withJSONObject: fields))
        XCTAssertEqual(known.museumShown, "Muzeum Narodowe w Warszawie")
        XCTAssertEqual(known.summary.heldBy, "Muzeum Narodowe w Warszawie")
        let view = try LiveBackend.decoder().decode(
            HolderView.self, from: Data(#"{"status": "found", "name": "Louvre"}"#.utf8)
        )
        XCTAssertEqual(view.name, "Louvre")
        let sharper = try LiveBackend.decoder().decode(
            SharperView.self, from: Data(#"{"status": "none", "held_by": "Louvre"}"#.utf8)
        )
        XCTAssertEqual(sharper.heldBy, "Louvre")
    }

    /// After another copy of a work's picture was picked, its thumbnail and
    /// previews are kept under new names, its original and other works'
    /// pictures under the old (Mateusz 2026-11-04: the old thumbnail stayed).
    func testAPictureChangeRenamesTheWorksThumbnailAndPreviews() throws {
        let base = "http://frame.local:8099/api/library/items"
        let thumb = URLRequest(url: try XCTUnwrap(URL(string: "\(base)/test%3Arepicture/thumb")))
        let preview = URLRequest(url: try XCTUnwrap(URL(string: "\(base)/test%3Arepicture/preview?orientation=portrait")))
        let image = URLRequest(url: try XCTUnwrap(URL(string: "\(base)/test%3Arepicture/image")))
        let other = URLRequest(url: try XCTUnwrap(URL(string: "\(base)/test%3Aother/thumb")))
        let before = [thumb, preview, image, other].map { ImageLoader.pictureKey($0) }
        ImageLoader.repictured("test:repicture", requests: [thumb])
        let after = [thumb, preview, image, other].map { ImageLoader.pictureKey($0) }
        XCTAssertNotEqual(after[0], before[0])
        XCTAssertNotEqual(after[1], before[1])
        XCTAssertEqual(after[2], before[2])
        XCTAssertEqual(after[3], before[3])

        let json = #"{"id": "aic:1", "kind": "artwork", "source": "aic", "title": "", "artist": "", "date_text": "", "year": null, "colors": [], "width": null, "height": null, "favorite": false, "suitability": null, "picture": "wmc:9"}"#
        let summary = try LiveBackend.decoder().decode(ItemSummary.self, from: Data(json.utf8))
        XCTAssertEqual(summary.picture, "wmc:9")
    }

    func testDecodesThemePage() throws {
        let json = #"{"items": [], "more": true}"#
        let page = try LiveBackend.decoder().decode(ArtThemePage.self, from: Data(json.utf8))
        XCTAssertTrue(page.more)
        XCTAssertNil(page.nextPage)
        let skipped = #"{"items": [], "more": true, "next_page": 4}"#
        XCTAssertEqual(try LiveBackend.decoder().decode(ArtThemePage.self, from: Data(skipped.utf8)).nextPage, 4)
        let row = #"{"key": "theme", "title": "Motyw dnia", "subtitle": "", "theme": "ukiyo-e", "items": []}"#
        let decoded = try LiveBackend.decoder().decode(SuggestionRow.self, from: Data(row.utf8))
        XCTAssertEqual(decoded.theme, "ukiyo-e")
    }

    func testDemoBackendFiltersAndPlaylists() async throws {
        let demo = DemoBackend()
        let all = try await demo.items(LibraryQuery())
        XCTAssertGreaterThan(all.total, 10)
        var query = LibraryQuery()
        query.artists = ["Utagawa Hiroshige"]
        let hiroshige = try await demo.items(query)
        XCTAssertGreaterThan(hiroshige.total, 0)
        XCTAssertTrue(hiroshige.items.allSatisfy { $0.artist == "Utagawa Hiroshige" })

        let playlists = try await demo.playlists()
        XCTAssertFalse(playlists.isEmpty)

        let before = try await demo.player()
        try await demo.next()
        let after = try await demo.player()
        XCTAssertNotEqual(before.current?.item?.id, after.current?.item?.id)
        try await demo.previous()
        let back = try await demo.player()
        XCTAssertEqual(back.current?.item?.id, before.current?.item?.id)
    }

    func testRemovingSingleWorksFromPlaylists() async throws {
        let demo = DemoBackend()
        let playlists = try await demo.playlists()
        let smart = try XCTUnwrap(playlists.first { $0.kind == .smart && $0.itemCount > 1 })
        let detail = try await demo.playlist(id: smart.id)
        let victim = try XCTUnwrap(detail.items.first)
        let trimmed = try await demo.removeFromPlaylist(id: smart.id, itemID: victim.id)
        XCTAssertEqual(trimmed.playlist.itemCount, smart.itemCount - 1)
        XCTAssertFalse(trimmed.items.contains { $0.id == victim.id })
        XCTAssertEqual(trimmed.playlist.rules.excludeIds, [victim.id])

        let manual = try await demo.savePlaylist(
            Playlist(name: "Wybór", kind: .manual, itemIds: trimmed.items.prefix(2).map(\.id))
        )
        let left = try await demo.removeFromPlaylist(id: manual.playlist.id, itemID: manual.itemIds[0])
        XCTAssertEqual(left.itemIds, [manual.itemIds[1]])
    }

    /// "Do playlisty" ticks the manual playlists holding the work, and a
    /// tap's change shows in the next answer.
    func testDoPlaylistyTicksThePlaylistsHoldingAWork() async throws {
        let demo = DemoBackend()
        let playlists = try await demo.playlists()
        let bedroom = try XCTUnwrap(playlists.first { $0.kind == .manual && $0.name == "Do sypialni" })
        let water = try XCTUnwrap(playlists.first { $0.kind == .manual && $0.name == "Woda i fale" })
        let ticked = try await demo.playlistsHolding(itemID: "aic:28560")
        XCTAssertEqual(ticked, [PlaylistHolding(playlistId: bedroom.id, itemId: "aic:28560")])

        _ = try await demo.addToPlaylist(id: water.id, itemIDs: ["aic:28560"])
        let both = try await demo.playlistsHolding(itemID: "aic:28560")
        XCTAssertEqual(Set(both.map(\.playlistId)), [bedroom.id, water.id])
        _ = try await demo.removeFromPlaylist(id: bedroom.id, itemID: "aic:28560")
        let left = try await demo.playlistsHolding(itemID: "aic:28560")
        XCTAssertEqual(left.map(\.playlistId), [water.id])
    }

    func testRulesFromOlderServersHaveNoExceptions() throws {
        let json = """
            {"query": "", "artists": ["Ala"], "styles": [], "subjects": [], "colors": [], "kinds": [],
             "sources": [], "year_from": null, "year_to": null, "favorites_only": false, "min_suitability": null}
            """
        let rules = try LiveBackend.decoder().decode(PlaylistRules.self, from: Data(json.utf8))
        XCTAssertEqual(rules.artists, ["Ala"])
        XCTAssertEqual(rules.excludeIds, [])
        XCTAssertEqual(rules.excludeSources, [])
        XCTAssertTrue(PlaylistRules(excludeIds: ["x"]).isEmpty)
        // Museums left out alone are no rule either.
        XCTAssertTrue(PlaylistRules(excludeSources: ["yale"]).isEmpty)
    }

    func testMuseumsLeftOutGoToTheServerAsSkip() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let json = try XCTUnwrap(String(data: encoder.encode(PlaylistRules(excludeSources: ["yale"])), encoding: .utf8))
        XCTAssertTrue(json.contains(#""exclude_sources":["yale"]"#))
        let query = LibraryQuery(rules: PlaylistRules(excludeSources: ["yale"]))
        XCTAssertEqual(query.excludeSources, ["yale"])
    }

    func testDemoBackendUsesBundledImages() throws {
        let demo = DemoBackend()
        let thumb = try XCTUnwrap(demo.request(for: .thumb("aic:24645"))?.url)
        XCTAssertTrue(thumb.isFileURL)
        XCTAssertEqual(thumb.lastPathComponent, "aic_24645.jpg")
        let preview = try XCTUnwrap(demo.request(for: .path("/demo/aic:24645?key"))?.url)
        XCTAssertTrue(preview.isFileURL)
        XCTAssertTrue(preview.lastPathComponent.hasPrefix("aic_24645-landscape-"))
    }

    func testDemoPresentationWaitsForTheNextPicture() async throws {
        let demo = DemoBackend()
        let before = try await demo.player().current?.previewUrl
        var settings = try await demo.settings()
        settings.art.fit = "fill"
        _ = try await demo.saveSettings(settings)
        // The picture on the frame stays as it was drawn.
        let kept = try await demo.player().current?.previewUrl
        XCTAssertEqual(before, kept)
        let current = try await demo.player().current
        let id = try XCTUnwrap(current?.item?.id)
        let framed = try XCTUnwrap(demo.request(for: .framePreview(id))?.url)
        XCTAssertTrue(framed.lastPathComponent.contains("-fill-"))
        // Turning the screen redraws it, with the new presentation too.
        settings.orientation = settings.orientation == "portrait" ? "landscape" : "portrait"
        _ = try await demo.saveSettings(settings)
        let after = try await demo.player().current?.previewUrl
        XCTAssertNotEqual(before, after)
    }

    func testFrameNameRoundTrip() throws {
        var settings = FrameSettings.defaults
        var text = String(decoding: try LiveBackend.encoder().encode(settings), as: UTF8.self)
        XCTAssertFalse(text.contains("\"name\""))
        settings.name = "Salon"
        let data = try LiveBackend.encoder().encode(settings)
        text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"name\":\"Salon\""))
        XCTAssertEqual(try LiveBackend.decoder().decode(FrameSettings.self, from: data).name, "Salon")
        // A turned screen redraws the picture; a new presentation does not.
        var restyled = settings
        restyled.art.mat = "black"
        XCTAssertEqual(restyled.screenKey, settings.screenKey)
        XCTAssertNotEqual(restyled.presentationKey, settings.presentationKey)
    }

    func testDemoCropCorrections() async throws {
        let demo = DemoBackend()
        let current = try await demo.player().current
        let id = try XCTUnwrap(current?.item?.id)  // a tall woodblock print: a description
        let view = try await demo.framing(itemID: id, orientation: "landscape")
        XCTAssertEqual(view.fit, "description")
        XCTAssertEqual(view.windows.first?.role, "picture")
        XCTAssertGreaterThanOrEqual(view.windows.count, 2)
        XCTAssertTrue(view.windows.dropFirst().allSatisfy { $0.role == "detail" })
        XCTAssertFalse(view.windows.contains(where: \.custom))

        var crops = view.windows.map(\.crop)
        crops[0].zoom = 3
        let saved = try await demo.saveFraming(itemID: id, orientation: "landscape", crops: crops)
        XCTAssertTrue(saved.windows.allSatisfy(\.custom))
        XCTAssertEqual(saved.windows[0].crop.zoom, 3)
        let after = try await demo.player().current?.previewUrl
        XCTAssertNotEqual(current?.previewUrl, after)

        // "Kadr automatyczny" is offered without forgetting the saved crop.
        let auto = try await demo.framing(itemID: id, orientation: "landscape", automatic: true)
        XCTAssertFalse(auto.windows.contains(where: \.custom))
        XCTAssertEqual(auto.windows.map(\.crop), view.windows.map(\.crop))
        let still = try await demo.framing(itemID: id, orientation: "landscape")
        XCTAssertEqual(still.windows[0].crop.zoom, 3)

        // The windows' places, to crop right on the preview: two apart, on the canvas.
        let rects = try saved.windows.map { try XCTUnwrap($0.frame) }
        let canvas = CGRect(x: 0, y: 0, width: 1, height: 1).insetBy(dx: -0.0001, dy: -0.0001)
        XCTAssertTrue(rects.allSatisfy { canvas.contains($0) && $0.width > 0.05 && $0.height > 0.05 })
        XCTAssertFalse(rects[0].intersects(rects[1].insetBy(dx: 0.001, dy: 0.001)))
        for (window, rect) in zip(saved.windows, rects) {
            XCTAssertEqual(rect.width * 1280 / (rect.height * 720), window.aspect, accuracy: 0.01)
        }

        let reset = try await demo.resetFraming(itemID: id, orientation: "landscape")
        XCTAssertFalse(reset.windows.contains(where: \.custom))

        // Only the close-up, as older versions sent it: the picture stays whole.
        let one = try await demo.saveFraming(itemID: id, orientation: "landscape", crops: [Crop(x: 0.4, y: 0.6, zoom: 2)])
        XCTAssertEqual(one.windows[1].crop, Crop(x: 0.4, y: 0.6, zoom: 2))
        XCTAssertEqual(one.windows[0].crop, DemoFraming.wholeCrop)
    }

    func testFramingDraft() {
        let window = FramingWindow(role: "picture", aspect: 0.667, crop: Crop(zoom: 1.04), custom: true,
                                   rect: [0.3, 0.05, 0.4, 0.8], area: [0.05, 0.05, 0.9, 0.8])
        let view = FramingView(orientation: "landscape", fit: "fit", width: 800, height: 1200, windows: [window])
        var draft = FramingDraft(key: "a", view: view, saved: [window.crop], crops: [window.crop])
        XCTAssertNil(draft.change)
        XCTAssertNil(draft.trial)

        draft.crops[0].x = 0.4  // moved: saved on sending, same window
        XCTAssertEqual(draft.change, .save(orientation: "landscape", crops: draft.crops))
        XCTAssertFalse(draft.reshaped)

        draft.crops[0].aspect = 1  // a square window: the preview tries it first
        XCTAssertTrue(draft.reshaped)
        XCTAssertEqual(draft.trial, FramingCrops(fit: Crop(aspect: 1)))
        XCTAssertEqual(draft.aspect(0), 1)

        // Back to automatic: sending forgets the saved crop.
        draft.automatic = [Crop()]
        draft.crops = [Crop()]
        XCTAssertEqual(draft.change, .reset(orientation: "landscape"))
    }

    func testCropSavedFromWorkDetails() async throws {
        let demo = DemoBackend()
        let current = try await demo.player().current
        let id = try XCTUnwrap(current?.item?.id)
        let view = try await demo.framing(itemID: id, orientation: "landscape")
        var draft = FramingDraft(saved: view, key: "k")
        XCTAssertNil(draft.change)

        draft.crops[0].zoom = 3
        guard case let .save(orientation, crops)? = draft.change else { return XCTFail("no change to save") }
        let saved = try await demo.saveFraming(itemID: id, orientation: orientation, crops: crops)
        let after = FramingDraft(saved: saved, key: "k")
        XCTAssertNil(after.change)
        XCTAssertEqual(after.crops[0].zoom, 3)

        // The preview names the crops just saved: the one cached under the
        // plain address still shows the old crop.
        let named = try XCTUnwrap(after.savedCrops)
        XCTAssertEqual(named.picture?.zoom, 3)
        let api = LiveBackend(baseURL: URL(string: "http://frame.local:8099")!, token: "secret")
        let plain = try XCTUnwrap(api.request(for: .framePreview(id))?.url)
        let fresh = try XCTUnwrap(api.request(for: .framePreview(id, framing: named))?.url)
        XCTAssertNotEqual(plain, fresh)
        // Prezentacja tries the settings for photos on a photo sent once.
        let tried = try XCTUnwrap(api.request(for: .framePreview(id, ownLook: false))?.url)
        XCTAssertTrue(tried.query?.contains("own_look=false") == true)
        XCTAssertFalse(plain.query?.contains("own_look") == true)
    }

    func testChangesPlural() {
        XCTAssertEqual([1, 2, 4, 5, 12, 22, 25].map(Names.changes),
                       ["zmianę", "zmiany", "zmiany", "zmian", "zmian", "zmiany", "zmian"])
    }

    func testDemoFramingMatchesServerLayout() {
        let canvas = DemoFraming.canvas("landscape")
        let fit = Presentation(preset: "painting", fit: "fit", margin: 0.05, label: false)
        // Portrait 2:3 picture, 5% passe-partout: as layout.plan_layout on the server.
        let framed = DemoFraming.plan(CGSize(width: 800, height: 1200), canvas: canvas, presentation: fit, caption: false, crops: nil)
        XCTAssertEqual(framed.fit, "fit")
        XCTAssertEqual(framed.windows[0].rect, CGRect(x: 424, y: 36, width: 432, height: 648))
        // Nearly 16:9: "auto" fills; a portrait picture gets a description.
        var auto = fit
        auto.fit = "auto"
        let wide = DemoFraming.plan(CGSize(width: 1500, height: 900), canvas: canvas, presentation: auto, caption: false, crops: nil)
        XCTAssertEqual(wide.fit, "fill")
        XCTAssertEqual(wide.windows[0].rect.width, 1280, accuracy: 0.5)
        let tall = DemoFraming.plan(CGSize(width: 800, height: 1200), canvas: canvas, presentation: auto, caption: true, crops: nil)
        XCTAssertEqual(tall.fit, "description")
        XCTAssertEqual(tall.windows.first?.role, "picture")
        XCTAssertTrue(tall.windows.dropFirst().allSatisfy { $0.role == "detail" })
        // The whole work from edge to edge, centred, no passe-partout round it.
        XCTAssertEqual(tall.windows[0].rect, CGRect(x: 400, y: 0, width: 480, height: 720))
        XCTAssertNil(tall.captionAt)
        // The whole picture, to its edges: nothing hidden behind the mat.
        XCTAssertEqual(tall.windows[0].box.minX, 0, accuracy: 0.5)
        XCTAssertEqual(framed.windows[0].box.maxY, 1200, accuracy: 0.5)
        // "Opis": close-ups at its left, the text at its right; a close-up at least 1.8× the picture.
        XCTAssertLessThan(tall.windows[1].rect.maxX, tall.windows[0].rect.minX)
        XCTAssertGreaterThan(tall.texts.first?.rect.minX ?? 0, tall.windows[0].rect.maxX)
        let scale = tall.windows.map { $0.rect.width / $0.box.width }
        XCTAssertGreaterThanOrEqual(scale[1] / scale[0], 1.8 - 1e-6)
        // The picture moved and zoomed in its window, which keeps its shape.
        var description = fit
        description.fit = "description"
        let crops = DemoFraming.Crops(picture: Crop(x: 0.3, y: 0.4, zoom: 2))
        let zoomed = DemoFraming.plan(CGSize(width: 800, height: 1200), canvas: canvas, presentation: description, caption: false, crops: crops)
        XCTAssertEqual(zoomed.windows[0].rect, tall.windows[0].rect)
        XCTAssertEqual(zoomed.windows[0].box.width, 400, accuracy: 0.5)
        XCTAssertEqual(zoomed.windows[0].box.midX, 240, accuracy: 0.5)
    }

    func testDescriptionCropsFromTheDraft() {
        let both = FramingCrops(mode: "description", crops: [Crop(zoom: 2), Crop(x: 0.2, zoom: 3)])
        XCTAssertEqual(both, FramingCrops(detail: Crop(x: 0.2, zoom: 3), picture: Crop(zoom: 2)))
        let three = FramingCrops(mode: "description", crops: [Crop(zoom: 2), Crop(x: 0.2, zoom: 3), Crop(x: 0.8, zoom: 3)])
        XCTAssertEqual(three.more, [Crop(x: 0.8, zoom: 3)])
        XCTAssertEqual(FramingCrops(mode: "description", crops: [Crop(zoom: 3)]), FramingCrops(picture: Crop(zoom: 3)))
    }

    func testChosenModesAlwaysApply() {
        let canvas = DemoFraming.canvas("landscape")
        // A 16:9 picture in "Opis" on the 16:9 frame: it fills the screen,
        // its caption on a card (Mateusz 2026-12-17: no thin bands).
        let pres = Presentation(preset: "painting", fit: "description", margin: 0.05, label: true)
        let plan = DemoFraming.plan(CGSize(width: 1600, height: 900), canvas: canvas, presentation: pres, caption: true, crops: nil)
        XCTAssertEqual(plan.fit, "description")
        XCTAssertEqual(plan.windows[0].rect, CGRect(origin: .zero, size: canvas))
        XCTAssertNotNil(plan.cardAt)
        XCTAssertTrue(plan.texts.isEmpty)
        // Nearly its shape (Monet's haystacks, 1.69): a slight cut opens a strip for a turned caption.
        let stacks = DemoFraming.plan(CGSize(width: 1690, height: 1000), canvas: canvas, presentation: pres, caption: true, crops: nil)
        XCTAssertEqual(stacks.windows.count, 1)
        XCTAssertEqual(stacks.texts.first?.turned, true)
        XCTAssertEqual(stacks.texts.first?.brief, true)
    }

    func testPassePartoutCropTakesAnyShape() {
        let canvas = DemoFraming.canvas("landscape")
        let pres = Presentation(preset: "painting", fit: "fit", margin: 0.05, label: false)
        let plain = DemoFraming.plan(CGSize(width: 800, height: 1200), canvas: canvas, presentation: pres, caption: false, crops: nil)
        XCTAssertEqual(plain.windows[0].crop, DemoFraming.wholeCrop)
        let crops = DemoFraming.Crops(fit: Crop(x: 0.5, y: 0.3, zoom: 1.5, aspect: 1))
        let square = DemoFraming.plan(CGSize(width: 800, height: 1200), canvas: canvas, presentation: pres, caption: false, crops: crops)
        let rect = square.windows[0].rect
        XCTAssertEqual(rect.width, rect.height)
        XCTAssertEqual(rect.height, 648)
        XCTAssertEqual(square.windows[0].box.width, 800 / 1.5, accuracy: 0.5)
    }

    func testPhotoUploadReadsExifDates() {
        XCTAssertEqual(PhotoUpload.iso(exif: "2026:07:01 10:00:00"), "2026-07-01T10:00:00")
        XCTAssertNil(PhotoUpload.iso(exif: "garbage"))
        XCTAssertEqual(PickedPhoto.title("2026-07-01T10:00:00"), "Zdjęcie z 1 lipca 2026")
        XCTAssertEqual(PickedPhoto.title(nil), "Zdjęcie z rolki")
        XCTAssertEqual(Names.photos(1), "1 zdjęcie")
        XCTAssertEqual(Names.photos(3), "3 zdjęcia")
        XCTAssertEqual(Names.photos(12), "12 zdjęć")
        XCTAssertEqual(Names.photos(22), "22 zdjęcia")
    }

    func testDemoUploadedPhotosJoinAPlaylist() async throws {
        let demo = DemoBackend()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200), format: format)
            .jpegData(withCompressionQuality: 0.8) { context in
                UIColor.systemTeal.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            }
        let item = try await demo.uploadPhoto(PhotoUpload(data: jpeg, title: "Morze", takenAt: "2026-07-01T10:00:00"))
        XCTAssertEqual(item.kind, .photo)
        XCTAssertEqual(item.dateText, "2026-07-01")
        XCTAssertNotNil(demo.request(for: .thumb(item.id)))
        let saved = try await demo.savePlaylist(Playlist(name: "Wakacje", kind: .manual, itemIds: [item.id]))
        XCTAssertEqual(saved.itemIds, [item.id])
    }

    func testDemoPhotoSentOnceHasItsOwnLook() async throws {
        let demo = DemoBackend()
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let jpeg = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200), format: format)
            .jpegData(withCompressionQuality: 0.8) { context in
                UIColor.systemOrange.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            }
        var photo = PhotoUpload(data: jpeg, title: "Zdjęcie z rolki")
        var look = Look(FrameSettings.defaults.photo)
        XCTAssertEqual(look.fit, "fill")
        look.fit = "fit"
        look.mat = "cream"
        photo.look = look
        let item = try await demo.uploadPhoto(photo)
        XCTAssertEqual(item.look, look)
        var query = LibraryQuery()
        query.kinds = [.photo]
        let photos = try await demo.items(query)
        XCTAssertFalse(photos.items.contains { $0.id == item.id })  // never listed
        let framed = try await demo.framing(itemID: item.id, orientation: "portrait")
        XCTAssertEqual(framed.fit, "fit")

        look.fit = "fill"
        let changed = try await demo.setLook(itemID: item.id, look)
        XCTAssertEqual(changed.look?.fit, "fill")
        let filled = try await demo.framing(itemID: item.id, orientation: "portrait")
        XCTAssertEqual(filled.fit, "fill")
        try await demo.deleteItem(id: item.id)
        let gone = try? await demo.item(id: item.id)
        XCTAssertNil(gone)

        var settings = FrameSettings.defaults
        settings.photo = settings.photo.with(look)
        XCTAssertEqual(settings.photo.preset, "auto")
        XCTAssertFalse(settings.photo.label)
    }

    func testDecodesAlbumPlaylists() throws {
        let json = """
        {"id": 7, "name": "Rodzina", "description": "", "kind": "album",
         "rules": {"query": "", "artists": [], "styles": [], "subjects": [], "colors": [], "kinds": [],
                   "sources": [], "year_from": null, "year_to": null, "favorites_only": false,
                   "min_suitability": null, "exclude_ids": []},
         "item_count": 12, "cover_item_ids": ["icloud:G1"],
         "album": {"url": "https://www.icloud.com/sharedalbum/#B0aGWZuqDGKPOC", "order": "newest"},
         "album_sync": {"at": "2026-10-25T09:00:00+00:00", "name": "Rodzina", "count": 12, "added": 2,
                        "error": ""}}
        """
        let summary = try LiveBackend.decoder().decode(PlaylistSummary.self, from: Data(json.utf8))
        XCTAssertEqual(summary.kind, .album)
        XCTAssertEqual(summary.album?.order, .newest)
        XCTAssertEqual(summary.albumSync?.added, 2)
        XCTAssertEqual(summary.countText, "12 zdjęć")

        let playlist = Playlist(name: "Góry", kind: .album, album: AlbumSource(url: "https://x", order: .added))
        let text = String(decoding: try LiveBackend.encoder().encode(playlist), as: UTF8.self)
        XCTAssertTrue(text.contains("\"order\":\"added\""))
        XCTAssertTrue(text.contains("\"kind\":\"album\""))
    }

    /// Over the grid: the order, short (Mateusz 2026-11-13, variant B).
    func testPlaylistSortShortCaption() {
        XCTAssertEqual(PlaylistSort(.artist).shortCaption, "Artysta, A–Z")
        XCTAssertEqual(PlaylistSort(.year).shortCaption, "Rok, od najstarszych")
        XCTAssertEqual(PlaylistSort(.year, reverse: true).shortCaption, "Rok, od najnowszych")
        XCTAssertEqual(PlaylistSort(.added).shortCaption, "Ostatnio dodane")
        XCTAssertEqual(PlaylistSort(.added, reverse: true).shortCaption, "Kolejność dodania")
        XCTAssertEqual(PlaylistSort(.format).shortCaption, "Najpierw pionowe")
        XCTAssertEqual(PlaylistSort(.quality).shortCaption, "Najpierw największe")
        var unknown = PlaylistSort(.artist)
        unknown.key = "mood"
        XCTAssertNil(unknown.shortCaption)
    }

    /// A rule chip that only repeats the playlist's name is left out.
    @MainActor
    func testRulesChipRepeatingTheNameIsLeftOut() {
        var rules = PlaylistRules()
        rules.artists = ["Giorgio de Chirico"]
        XCTAssertFalse(RulesSummary.hasChips(rules, name: "Giorgio de Chirico"))
        XCTAssertFalse(RulesSummary.hasChips(rules, name: "giorgio de chirico "))
        XCTAssertTrue(RulesSummary.hasChips(rules, name: "Metafizyka"))
        XCTAssertTrue(RulesSummary.hasChips(rules, name: nil))
        rules.yearFrom = 1910
        XCTAssertTrue(RulesSummary.hasChips(rules, name: "Giorgio de Chirico"))
        var styles = PlaylistRules()
        styles.styles = ["Impresjonizm"]
        XCTAssertFalse(RulesSummary.hasChips(styles, name: "Impresjonizm"))
        var favourites = PlaylistRules()
        favourites.favoritesOnly = true
        XCTAssertFalse(RulesSummary.hasChips(favourites, name: "Ulubione"))
        XCTAssertTrue(RulesSummary.hasChips(favourites, name: "Paulina"))
    }

    /// Every kind of rule has its chip under the name: a smart playlist's
    /// title words, look, look-alike, terms, kinds (Mateusz 2026-11-14:
    /// "Paul Cezanne · Bathers" showed only the artist).
    @MainActor
    func testRulesSummaryShowsEveryRule() {
        var rules = PlaylistRules()
        rules.artists = ["Paul Cezanne"]
        rules.title = "Bathers"
        let name = "Paul Cezanne · Bathers"
        XCTAssertEqual(RulesSummary.chips(rules, name: name).map(\.text), ["Paul Cezanne", "Bathers"])
        XCTAssertEqual(RulesSummary.chips(rules, name: name).last?.icon, "photo.circle")

        var all = PlaylistRules()
        all.terms = ["style:impressionism", "years:1880-1914", MineTerm.favorites.key, "subject:sea"]
        all.look = "mglisty poranek"
        all.like = "abc"
        all.kinds = [.photo]
        all.query = "most \"nad wodą\""
        all.colors = ["blue"]
        all.yearFrom = 1800
        all.yearTo = 1900
        let texts = RulesSummary.chips(all, name: nil, names: ["style:impressionism": "Impresjonizm"]).map(\.text)
        XCTAssertEqual(texts, [
            "Impresjonizm", "1880–1914", "Ulubione", "sea", "„most”", "„nad wodą”", "mglisty poranek",
            "Podobne do dzieła", ColorTag.name("blue"), "od 1800", "do 1900", "zdjęcia",
        ])
        // Every kind is no rule.
        var kinds = PlaylistRules()
        kinds.kinds = ItemKind.allCases
        XCTAssertFalse(RulesSummary.hasChips(kinds, name: nil))
        // Only a title repeating the name: nothing to show.
        var title = PlaylistRules()
        title.title = "Bathers"
        XCTAssertFalse(RulesSummary.hasChips(title, name: "bathers"))
        XCTAssertTrue(RulesSummary.hasChips(title, name: "Kąpiące się"))
        var term = PlaylistRules()
        term.terms = ["style:impressionism"]
        XCTAssertFalse(RulesSummary.hasChips(term, name: "Impresjonizm", names: ["style:impressionism": "Impresjonizm"]))
    }

    func testDemoAlbumPlaylists() async throws {
        let demo = DemoBackend()
        let check = try await demo.checkAlbum(url: "https://www.icloud.com/sharedalbum/#B0aGWZuqDGKPOC")
        XCTAssertEqual(check.name, "Rodzina")
        do {
            _ = try await demo.checkAlbum(url: "https://example.com")
            XCTFail("a link that is not an album")
        } catch {}
        let saved = try await demo.savePlaylist(
            Playlist(name: "Rodzina", kind: .album, album: AlbumSource(url: "https://www.icloud.com/sharedalbum/#B0"))
        )
        XCTAssertEqual(saved.playlist.album?.order, .random)
        XCTAssertNotNil(saved.playlist.albumSync)
        let job = try await demo.syncAlbum(playlistID: saved.playlist.id)
        let status = try await demo.job(id: job)
        XCTAssertTrue(status.finished)
    }

    func testDecodesMuseumAnswerLines() throws {
        let line = #"{"source":"aic","total":120,"items":[],"failed":[],"next":4}"#
        let answer = try LiveBackend.decoder().decode(MuseumAnswer.self, from: Data(line.utf8))
        XCTAssertEqual(answer.source, "aic")
        XCTAssertEqual(answer.next, 4)
        let last = try LiveBackend.decoder().decode(
            MuseumAnswer.self, from: Data(#"{"source":"cma","total":3,"items":[],"next":null}"#.utf8)
        )
        XCTAssertNil(last.next)
    }

    func testDemoMuseumsAnswerOneByOne() async throws {
        let demo = DemoBackend()
        var sources: [String] = []
        for try await answer in try await demo.museumAnswers(PlaylistRules(), sources: ["aic", "met"], page: 1) {
            sources.append(answer.source)
        }
        XCTAssertEqual(sources, ["aic", "met"])

        // Every museum but the ones left out.
        var rest: [String] = []
        let rules = PlaylistRules(excludeSources: ["met"])
        for try await answer in try await demo.museumAnswers(rules, sources: [], page: 1) {
            rest.append(answer.source)
        }
        XCTAssertFalse(rest.isEmpty)
        XCTAssertFalse(rest.contains("met"))
    }

    func testDescriptionKeepsWholeSentences() {
        XCTAssertEqual(
            DemoFraming.sentences("Painted c. 1890 in Paris. It shows the artist's room! “Quoted” one."),
            ["Painted c. 1890 in Paris.", "It shows the artist's room!", "“Quoted” one."]
        )
    }

    func testCropBoxClampsInsideThePicture() {
        let box = DemoFraming.cropBox(CGSize(width: 1000, height: 1000), aspect: 16.0 / 9.0, crop: Crop(x: 0, y: 1, zoom: 2))
        XCTAssertEqual(box.minX, 0, accuracy: 0.001)
        XCTAssertEqual(box.maxY, 1000, accuracy: 0.001)
        XCTAssertEqual(box.width, 500, accuracy: 0.001)
    }
}
