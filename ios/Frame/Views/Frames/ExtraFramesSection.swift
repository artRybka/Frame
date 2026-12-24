import SwiftUI

/// Konfiguracja → Kolejne ramki: the frames that fetch their picture
/// themselves, and "Dodaj ramkę" (Mateusz 2026-12-20: "dodaj opcję
/// dodawania kolejnych takich ramek").
struct ExtraFramesSection: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var upright = false
    @State private var adding = false
    @FocusState private var typing: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(
                title: "Kolejne ramki",
                subtitle: "Ramki, które same pobierają obraz z serwera, obok ramki głównej"
            )
            if !model.extraFrames.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(model.extraFrames.enumerated()), id: \.element.id) { index, view in
                        if index > 0 { Divider().padding(.leading, 14) }
                        NavigationLink(value: ExtraFrameRoute(id: view.id)) { row(view) }
                            .buttonStyle(.plain)
                    }
                }
                .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                        .strokeBorder(Theme.hairline.opacity(0.7))
                )
            }
            Card {
                Text(bound: "Dodaj ramkę").font(.headline).foregroundStyle(Theme.ink)
                TextField("Nazwa, np. Kuchnia", text: $name)
                    .textInputAutocapitalization(.sentences)
                    .focused($typing)
                    .submitLabel(.done)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.mat.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack {
                    Text("Model").foregroundStyle(Theme.ink)
                    Spacer()
                    Text(bound: "OpenPaper L (13,3″)").foregroundStyle(Theme.inkSoft)
                }
                Picker("Orientacja", selection: $upright) {
                    Text("Pozioma").tag(false)
                    Text("Pionowa").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Button(adding ? "Dodaję…" : "Dodaj ramkę") { add() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(trimmed.isEmpty || adding)
                Text(bound: "Ramka dostanie własny adres, kolejkę i harmonogram. Na karcie Ramka pojawi się jej blok, a na jej stronie adres do wpisania w ramce. Ramka główna działa dalej bez zmian.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
            .tint(Theme.ink)
        }
        .task { await model.loadExtraFrames() }
    }

    private func row(_ view: ExtraFrameView) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bound: view.frame.name).foregroundStyle(Theme.ink)
                Text(bound: "\(view.kindName) · \(ExtraFrameState.blockSentence(view).lowercasedFirst)")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.inkSoft.opacity(0.6))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func add() {
        let new = String(trimmed.prefix(40))
        guard !new.isEmpty else { return }
        adding = true
        typing = false
        Task {
            if await model.addExtraFrame(name: new, upright: upright) != nil {
                name = ""
                model.notices.done("Dodano ramkę „\(new)”", "Jej adres jest na jej stronie, w „Adres dla ramki”.")
            }
            adding = false
        }
    }
}

extension String {
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
