import SwiftUI

/// The work's card, for the owner: which steps of its way the work has
/// behind it and which it waits for (Mateusz 2026-11-30: "logika
/// procesowania każdego dzieła krok po kroku"; why a work has no cut or no
/// text yet), and "Przeprowadź teraz" to take it through them at once.
/// Nothing for his photographs and his own works (no way of this kind).
struct ItemWaySection: View {
    @Environment(AppModel.self) private var model
    let itemID: String
    @State private var way: ItemWay?
    @State private var going = false

    var body: some View {
        // Not a Group: empty until the way is here, it would never start
        // the task that asks for it.
        VStack(spacing: 0) {
            if let way, !way.steps.isEmpty {
                Card {
                    HStack(alignment: .firstTextBaseline) {
                        Text(bound: "Ciąg dzieła")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                        Spacer(minLength: 8)
                        Text(bound: Self.count(way))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.inkSoft)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(way.steps.filter { $0.state != "none" }) { step in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: step.state == "done" ? "checkmark.circle.fill" : "clock")
                                    .font(.footnote)
                                    .foregroundStyle(step.state == "done" ? Theme.ink : Theme.inkSoft)
                                    .frame(width: 18)
                                Text(bound: Self.line(step))
                                    .font(.subheadline)
                                    .foregroundStyle(step.state == "done" ? Theme.ink : Theme.inkSoft)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if let out = way.leftOut {
                        Text(bound: "\(out.label): nie idzie dalej.")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if way.at != nil {
                        Button {
                            Task { await run() }
                        } label: {
                            HStack(spacing: 8) {
                                Text(bound: going ? "Przeprowadzam…" : "Przeprowadź teraz")
                                if going { ProgressView() }
                            }
                            .font(.subheadline.weight(.semibold))
                        }
                        .disabled(going)
                    }
                }
                .transition(.opacity)
            }
        }
        .task(id: itemID) {
            way = try? await model.backend.itemWay(id: itemID)
        }
    }

    /// "3 z 5".
    static func count(_ way: ItemWay) -> String {
        way.at == nil && way.leftOut == nil ? "wszystkie kroki" : "\(way.done) z \(way.of)"
    }

    /// "Obraz", "Opisy: czeka Polski opis".
    static func line(_ step: ItemWay.Step) -> String {
        guard step.state != "done" else { return step.label }
        let parts = step.waits.filter { $0 != step.label }
        return parts.isEmpty ? "\(step.label): czeka" : "\(step.label): czeka \(parts.joined(separator: ", "))"
    }

    /// The work through its steps on the server, in the background there:
    /// asked again a few times while it goes.
    private func run() async {
        going = true
        defer { going = false }
        do {
            way = try await model.backend.runItemWay(id: itemID)
        } catch {
            model.show(error)
            return
        }
        for _ in 0 ..< 8 {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            guard let fresh = try? await model.backend.itemWay(id: itemID) else { continue }
            let moved = fresh != way
            withAnimation(.easeInOut(duration: 0.25)) { way = fresh }
            if fresh.at == nil || (!moved && fresh.done == fresh.of) { return }
        }
    }
}
