import XCTest
@testable import Frame

/// Konfiguracja → Zadania (Mateusz 2026-11-17): each task of the month's
/// rest with when it runs, how many a night, its amounts and its mode.
final class TasksTests: XCTestCase {
    func testATasksSettingsDecodeAndTellTheList() throws {
        let json = """
        {"key": "pl_text", "label": "Polskie opisy katalogu", "about": "…",
         "on": true, "able": true, "waiting": 125323, "each_usd": 0.0066, "waiting_usd": 824.84,
         "a_night": 1000, "done": 2000, "done_usd": 13.16, "now_each_usd": 0.0132,
         "when": "night", "a_night_choices": [250, 500, 1000], "night_usd": 10,
         "period_usd": null, "mode": "normal", "modes": ["batch", "normal"],
         "period_spent_usd": 13.16}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let use = try decoder.decode(LeftoverUse.self, from: Data(json.utf8))
        XCTAssertEqual(use.when, .night)
        XCTAssertEqual(use.mode, .normal)
        XCTAssertEqual(use.modes, [.batch, .normal])
        XCTAssertEqual(use.nightUsd, 10)
        XCTAssertNil(use.periodUsd)
        let line = TasksSection.line(use)
        XCTAssertTrue(line.hasPrefix("noc do 10 USD · czeka 125"), line)
        XCTAssertTrue(line.contains("w okresie 13,16"), line)
        XCTAssertFalse(line.contains("okres do"), line)
        // the mode tells what a work costs so, and what the night's amount buys
        let note = TaskPage.modeNote(use)
        XCTAssertTrue(note.contains("0,013 USD za dzieło"), note)
        XCTAssertTrue(note.contains("10 USD to ok. 757 dzieł"), note)
    }

    func testAnOlderServersUseIsAsBefore() throws {
        let json = """
        {"key": "audit", "label": "Większy nocny przegląd", "about": "…", "on": false,
         "able": true, "waiting": null, "each_usd": 0.002, "waiting_usd": null,
         "a_night": 270, "done": 0, "done_usd": 0}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let use = try decoder.decode(LeftoverUse.self, from: Data(json.utf8))
        XCTAssertNil(use.when)
        XCTAssertNil(use.modes)
        XCTAssertEqual(TasksSection.whenChip(.rest), "Koniec okresu")
        XCTAssertEqual(TasksSection.amount(2.5), Money.usd(2.5))
        XCTAssertEqual(TasksSection.amount(50), "50 USD")
        XCTAssertTrue(TaskPage.modeNote(use).hasPrefix("Przez Batch"))
    }

    func testTheUpdateSendsOnlyWhatChanged() throws {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        let data = try encoder.encode(TaskUpdate(when: .demand, nightUsd: 0))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(sent["when"] as? String, "demand")
        XCTAssertEqual(sent["night_usd"] as? Double, 0)
        XCTAssertNil(sent["a_night"])
        XCTAssertNil(sent["mode"])
    }

    func testTheDemoSetsATask() async throws {
        let demo = DemoBackend()
        let got = try await demo.saveTask(key: "studies", update: TaskUpdate(when: .night, aNight: 10, periodUsd: 0))
        let studies = try XCTUnwrap(got.leftoverState?.uses?.first { $0.key == "studies" })
        XCTAssertEqual(studies.when, .night)
        XCTAssertEqual(studies.aNight, 10)
        XCTAssertNil(studies.periodUsd)
        XCTAssertTrue(studies.on)
    }

    /// Mateusz 2026-11-17: the tasks named by what they do, small ones
    /// together, every when and mode on each; the study of the day and the
    /// curator's picks only switches; a row tells when, how and what it
    /// cost.
    func testTheTasksAreNamedByWhatTheyDo() async throws {
        let settings = try await DemoBackend().aiSettings()
        let uses = try XCTUnwrap(settings.leftoverState?.uses)
        XCTAssertEqual(TasksSection.discover(settings).map(\.title), ["Studium dnia", "Propozycje kuratora"])
        XCTAssertEqual(TasksSection.groups.map(\.title), ["Katalog", "Obraz", "Opisy i fakty", "Odkrywaj"])
        // The looks are SigLIP's on the server since 2026-11-23: no switch.
        XCTAssertEqual(TasksSection.switches("Obraz", settings).map(\.title), [])
        // Nor are the museum photographs cut by Claude: the phone does it.
        XCTAssertNil(uses.first { $0.key == "crops" })
        let grouped = Set(TasksSection.groups.flatMap(\.keys))
        XCTAssertTrue(uses.allSatisfy { grouped.contains($0.key) })
        // every when a task can have: "when asked" only for what can run now
        let tidy = try XCTUnwrap(uses.first { $0.key == "tidy" })
        XCTAssertTrue(tidy.isCheck)
        XCTAssertEqual(tidy.whens, [.night, .demand, .off])
        XCTAssertEqual(tidy.nightTasks, ["gatekeeper", "twins judge"])
        // the night audit is gone (Mateusz 2026-11-30)
        XCTAssertNil(uses.first { $0.key == "audit" })
        XCTAssertEqual(uses.first { $0.key == "studies" }?.whens, [.rest, .night, .off])
        let texts = try XCTUnwrap(uses.first { $0.key == "pl_text" })
        XCTAssertEqual(TasksSection.chips(texts), ["Koniec okresu", "Batch ½"])
        XCTAssertEqual(TasksSection.costLine(texts, settings: settings), "7 dni: " + AiSection.usd(0.21))
        XCTAssertEqual(TasksSection.costLine(tidy, settings: settings), "7 dni: " + AiSection.usd(0.11))
        let studies = try XCTUnwrap(uses.first { $0.key == "studies" })
        XCTAssertTrue(TasksSection.costLine(studies, settings: settings).hasPrefix("w okresie"))
        XCTAssertEqual(TasksSection.extras("tidy", settings).map(\.title), ["Strażnik katalogu", "Sędzia powtórek"])
        XCTAssertEqual(
            TasksSection.extras("keywords", settings).map(\.title),
            ["Nowe dzieła od razu", "Twoje zdjęcia", "Błękit pod werniksem", "Tłumaczenie słów w Szukaj"]
        )
    }

    /// Mateusz 2026-11-17: "A możemy je dać do listy powyżej i tylko
    /// iskierkami oznaczyć co robi AI a co nie?": the server's own work in
    /// the groups by what it does, small tasks together, none left over and
    /// none of the AI's twice.
    func testTheServersWorkStandsAmongTheTasks() async throws {
        let night = try await DemoBackend().nightTasks()
        let rows = Dictionary(uniqueKeysWithValues: TasksSection.groups.map {
            ($0.title, TasksSection.serverRows($0, night).map(\.label))
        })
        XCTAssertEqual(rows["Katalog"], [
            "Nowe dzieła do katalogu", "Powtórki i detale", "Kopie razem i podpowiedzi Szukaj",
            "Porządki w plikach", "Spisy muzeów",
        ])
        XCTAssertEqual(rows["Obraz"], ["Ostrzejsze kopie", "Kafle „Pod lupą”", "Oryginały Twoich dzieł"])
        XCTAssertEqual(rows["Odkrywaj"]?.last, "Kolejka ramki i playlisty")
        let shown = TasksSection.groups.flatMap { TasksSection.serverRows($0, night) }.flatMap(\.entries)
        XCTAssertFalse(shown.contains(where: \.paid))
        XCTAssertEqual(Set(shown.map(\.name)), Set(night.tasks.filter { !$0.paid }.map(\.name)))
        XCTAssertTrue(TasksSection.otherServerRows(night).isEmpty)
    }

    /// Mateusz 2026-11-30: Zadania as a work's way. Every task is a step's
    /// or stands on a step's page beside its own, none twice; nothing is
    /// left "beside the way" („czy sekcje „obok ciągu” da się może wpleść
    /// w nasze 7 kroków?”).
    func testTheTasksFollowAWorksWay() async throws {
        let demo = DemoBackend()
        let night = try await demo.nightTasks()
        let settings = try await demo.aiSettings()
        let uses = try XCTUnwrap(settings.leftoverState?.uses)
        let stages = try XCTUnwrap(night.stages)
        XCTAssertEqual(stages.map(\.label), [
            "Nowe dzieła", "Kopie i detale", "Selekcja", "Obraz", "Fakty", "Opisy", "Odkrywaj i ramka",
        ])
        let stepped = stages.flatMap(\.tasks)
        XCTAssertEqual(stepped.count, Set(stepped).count)
        XCTAssertTrue(stepped.allSatisfy { name in night.tasks.contains { $0.name == name } })
        let woven = stages.flatMap { $0.beside ?? [] }
        XCTAssertEqual(woven.count, Set(woven).count)
        XCTAssertTrue(Set(woven).isDisjoint(with: stepped))
        XCTAssertEqual(Set(stepped + woven), Set(night.tasks.map(\.name)))
        XCTAssertTrue(WayTasks.besideRows(night, uses: uses).isEmpty)
        XCTAssertTrue(WayTasks.besideUses(uses, stages: stages).isEmpty)
        // the museums' indexes one row with the new works, the files'
        // tidying with the picture; the studies from the spare money are
        // their AI task's on the last step's page, not a row of their own
        XCTAssertEqual(WayTasks.besideRows(of: stages[0], night, uses: uses).map(\.label), ["Spisy muzeów"])
        XCTAssertEqual(
            WayTasks.besideRows(of: stages[3], night, uses: uses).map(\.label),
            ["Porządki w plikach", "Kafle „Pod lupą”"]
        )
        XCTAssertTrue(WayTasks.besideRows(of: stages[6], night, uses: uses).isEmpty)
        XCTAssertEqual(WayTasks.uses(of: "discover", uses).map(\.key), ["studies"])
        // a server that names no step for them: all beside the way, as before
        var older = night
        older.stages = stages.map { var stage = $0; stage.beside = nil; return stage }
        XCTAssertEqual(WayTasks.besideRows(older, uses: uses).first?.label, "Spisy muzeów")
        // what the switch of the month's rest goes on, told under it
        XCTAssertTrue(WayTasks.restNote(settings).contains("Koniec okresu"))
        XCTAssertEqual(WayTasks.switches("discover", settings).map(\.title), ["Studium dnia", "Propozycje kuratora"])
        XCTAssertEqual(WayTasks.waitingText(2140), "czeka " + 2140.grouped)
        XCTAssertEqual(WayTasks.waitingText(0), "nic nie czeka")
        XCTAssertNil(WayTasks.waitingText(nil))
        XCTAssertEqual(StageRow.line(stages[4], night.entries(of: stages[4])).text.hasSuffix("czeka " + 610.grouped), true)
        // the cut is the phone's (Mateusz 2026-12-01): shown as a part of the
        // picture's step, never counted as waiting for the server
        XCTAssertEqual(StageRow.line(stages[3], night.entries(of: stages[3])).text.hasSuffix("nic nie czeka"), true)
        XCTAssertEqual(stages[3].parts?.map(\.label), ["Kadr (na telefonie)"])
        // a step started now marks its tasks
        let started = try await demo.startNightTasks(NightStart(stage: "facts"))
        XCTAssertEqual(started.tasks.first { $0.name == "media" }?.last?.asked, true)
        XCTAssertEqual(started.tasks.first { $0.name == "twins" }?.last?.asked, false)
    }

    /// The night's hours (Mateusz 2026-12-09): its length past midnight, and
    /// the demo shares the new works' part by it.
    @MainActor
    func testTheNightsHoursGoPastMidnightAndShareTheNight() async throws {
        XCTAssertEqual(NightHoursRow.span("23:00", "06:00"), 7 * 3600)
        XCTAssertEqual(NightHoursRow.span("00:00", "07:00"), 7 * 3600)
        XCTAssertEqual(NightHoursRow.span("01:00", "04:30"), 3.5 * 3600)
        let demo = DemoBackend()
        let night = try await demo.setNightHours(NightHours(start: "01:00", end: "04:30"))
        XCTAssertEqual(night.nightStart, "01:00")
        XCTAssertEqual(night.catalogueMinutes, 110)
    }
}
