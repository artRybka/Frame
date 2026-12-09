import SwiftUI

/// What runs now: the task, how far along, and a way to stop it.
struct RunningCard: View {
    @Environment(AppModel.self) private var model
    let night: NightTasks
    let running: NightTasks.Running

    var body: some View {
        Card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(bound: running.asked ? "Trwa na żądanie" : "Trwa nocna praca")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.inkSoft)
                    Text(bound: night.label(running.current) ?? (running.stopping ? "Zatrzymuję…" : "Zaczynam…"))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                }
                Spacer()
                Text("\(min(running.done.count + 1, running.tasks.count)) z \(running.tasks.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.inkSoft)
            }
            ProgressView(value: Double(running.done.count), total: Double(max(running.tasks.count, 1)))
                .tint(Theme.ink)
            if let since = When.since(running.startedAt) {
                Text(bound: Self.sinceLine(since, running: running))
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
            if running.asked {
                Button(role: .destructive) {
                    Task { await model.stopNightTasks() }
                } label: {
                    Label(running.stopping ? "Zatrzymuję" : "Zatrzymaj", systemImage: "stop.fill")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .disabled(running.stopping)
            }
        }
    }

    /// "Uruchomione od 12 min", and of a run with a chosen length
    /// "Uruchomione od 12 min · najdalej do 11:42".
    static func sinceLine(_ since: String, running: NightTasks.Running) -> String {
        guard let seconds = running.seconds, let started = When.date(running.startedAt) else {
            return "Uruchomione \(since)"
        }
        let end = started.addingTimeInterval(seconds)
            .formatted(.dateTime.hour().minute().locale(Locale(identifier: "pl_PL")))
        return "Uruchomione \(since) · najdalej do \(end)"
    }
}

enum NightDuration {
    /// "0,4 s", "14 s", "6 min", "1 h 20 min".
    static func text(_ seconds: Double) -> String {
        if seconds < 10 {
            return seconds.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "pl_PL"))) + " s"
        }
        if seconds < 90 { return "\(Int(seconds.rounded())) s" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    /// "30 minut", "1 godzina", "2 godziny", "1 godzina 30 minut": a length
    /// to choose, in words.
    static func words(_ seconds: Int) -> String {
        let minutes = Int((Double(seconds) / 60).rounded())
        let hours = minutes / 60, rest = minutes % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) \(plural(hours, "godzina", "godziny", "godzin"))") }
        if rest > 0 || hours == 0 { parts.append("\(rest) \(plural(rest, "minuta", "minuty", "minut"))") }
        return parts.joined(separator: " ")
    }

    private static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        if n == 1 { return one }
        let last = n % 10, tens = n % 100
        return (2...4).contains(last) && !(12...14).contains(tens) ? few : many
    }
}

/// Konfiguracja → Miejsce na serwerze: how many works the server has
/// gathered and how many in large pictures (Mateusz 2026-11-10).
struct CatalogueCountSection: View {
    let counts: CatalogueCounts

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Zebrane dzieła", subtitle: "Ile dzieł ma serwer i ile w dużej rozdzielczości")
            Card {
                VStack(alignment: .leading, spacing: 8) {
                    Text(bound: Names.worksGrouped(counts.works))
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.ink)
                    row("Wszystkie obrazy z muzeów, z kopiami i detalami", counts.pictures)
                }
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    row("W dużej rozdzielczości na serwerze", counts.originals)
                    row("W tym co najmniej 2560 px (pełny ekran ramki)", counts.frameSize)
                    Text("Reszta to miniatury: duży obraz serwer pobiera, gdy jest potrzebny.")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
                if counts.own > 0 {
                    Divider()
                    row("Twoje prace i zdjęcia", counts.own)
                }
            }
        }
    }

    private func row(_ title: String, _ count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(bound: title)
                .font(.subheadline)
                .foregroundStyle(Theme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Text(bound: count.grouped)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Theme.inkSoft)
        }
    }
}

extension Int {
    /// "70 239": thousands apart, as in Polish.
    var grouped: String {
        formatted(.number.grouping(.automatic).locale(Locale(identifier: "pl_PL")))
    }
}

extension Names {
    /// "70 239 dzieł": as `works`, the number with its thousands apart.
    static func worksGrouped(_ count: Int) -> String {
        let text = works(count)
        guard let space = text.firstIndex(of: " ") else { return text }
        return count.grouped + String(text[space...])
    }
}
