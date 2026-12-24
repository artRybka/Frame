import SwiftUI

/// "Kalibracja farb" of a further frame, all of it here (Mateusz
/// 2026-12-20 12:38 UTC: "Kalibrację barw w całości przeprowadź w karcie
/// kalibracja farb. Pomiń dodawanie do galerii etc."): its chart on the
/// frame, the chart photographed from this page with the colour chart
/// beside it (`OwnWorkFlow`'s `chart`: one photograph, the chart found
/// in it by its markers), its inks read from that at once. The
/// photograph is never a work of his. The pictures are then made for the
/// inks as they are, not as their maker names them.
///
/// A frame whose look was found by his eye (the server's `look_kept`)
/// has that look for the inks it has: the page shows them and offers
/// neither a new measure nor the maker's inks (Mateusz 2026-12-24 08:35
/// UTC, of the three buttons here: "Może je usuń? Bo chyba mogą popsuć
/// całą kalibrację."). The server refuses both then, whoever asks.
struct ExtraFrameInksSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String

    @State private var scanning = false
    @State private var read: InksRead?
    @State private var asking = false
    @State private var confirmingForget = false

    private var view: ExtraFrameView? { model.extraFrame(id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let view {
                        now(view)
                        if view.lookKept == true {
                            kept(view)
                        } else {
                            step(1, "Pokaż planszę barw na ramce") { first(view) }
                            step(2, "Zeskanuj planszę") { second(view) }
                            if view.calibratedAt != nil { after(view) }
                        }
                    }
                }
                .pageWidth()
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .paperPage()
            .navigationTitle(view?.lookKept == true ? "Farby" : "Kalibracja farb")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Gotowe") { dismiss() }
                }
            }
            .task { await model.refreshExtraFrame(id) }
            .fullScreenCover(isPresented: $scanning) {
                if let view {
                    OwnWorkFlow(mode: .chart(view), done: { _ in }, read: { read = $0 })
                        .standsUpright()
                }
            }
        }
    }

    /// The inks the frame's pictures are made for now.
    private func now(_ view: ExtraFrameView) -> some View {
        Card {
            HStack(spacing: 14) {
                FrameInkDots(inks: view.inks, size: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(bound: view.calibratedAt == nil ? "Farby producenta" : "Farby zmierzone")
                        .font(.headline)
                        .foregroundStyle(Theme.ink)
                    Text(bound: view.calibratedAt == nil
                        ? "Obrazy powstają dla farb, jak je podaje producent panelu."
                        : "Obrazy powstają dla farb tej ramki, jak wyszły na skanie\(When.past(view.calibratedAt).map { " (\($0))" } ?? "").")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
        }
    }

    /// In place of the steps where the frame's look is kept: why there
    /// is nothing to measure, and the way back to the works should its
    /// chart still be on it.
    private func kept(_ view: ExtraFrameView) -> some View {
        Card {
            NoticeRow(
                icon: "lock", color: Theme.inkSoft,
                text: "Wygląd obrazów na tej ramce jest dobrany na oko do tych farb. Nowy pomiar albo powrót do farb producenta przesunąłby wszystkie barwy, dlatego kalibracja jest tu wyłączona."
            )
            if view.currentWhat == "chart" || view.waitingWhat == "chart" {
                Button("Wróć do dzieł") { Task { await model.extraFrameChart(view, on: false) } }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func step<Content: View>(_ number: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)")
                    .font(.footnote.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(Theme.paper)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Theme.ink))
                Text(bound: title)
                    .font(.serif(20, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }
            Card { content() }
        }
    }

    @ViewBuilder private func first(_ view: ExtraFrameView) -> some View {
        if view.currentWhat == "chart" {
            NoticeRow(icon: "checkmark.circle", color: Theme.good, text: "Plansza barw jest na ramce.")
        } else if view.waitingWhat == "chart" {
            NoticeRow(icon: "clock", color: Theme.inkSoft, text: "Plansza czeka na pobudkę. \(AppModel.extraWakeNote(view))")
        } else {
            caption("Serwer przygotuje planszę z polami sześciu farb, każdej w kilku miejscach. Ramka pokaże ją, gdy się obudzi.")
            Button("Pokaż planszę barw") {
                asking = true
                Task {
                    await model.extraFrameChart(view, on: true)
                    asking = false
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(asking)
        }
    }

    /// The chart's photograph, taken here and read at once: the camera
    /// of a work's scan for its one photograph from the front, nothing
    /// kept in his collection.
    @ViewBuilder private func second(_ view: ExtraFrameView) -> some View {
        caption("Połóż ramkę płasko, a obok niej kartę koloru. Wystarczy jedno zdjęcie, na wprost albo pod lekkim kątem, tak żeby w szybce nie odbijało się żadne światło.")
        caption("W kadrze ma być cała plansza z czterema znacznikami w rogach i karta koloru. Planszę znajdę po znacznikach i od razu odczytam farby, a zdjęcie nie trafi do Kolekcji prywatnej.")
        if view.currentWhat != "chart" {
            NoticeRow(icon: "clock", color: Theme.inkSoft, text: "Skanuj dopiero, gdy plansza jest na ramce.")
        }
        Button(read == nil ? "Zeskanuj planszę" : "Zeskanuj jeszcze raz") { scanning = true }
            .buttonStyle(PrimaryButtonStyle())
        if let read {
            Divider()
            HStack(spacing: 14) {
                FrameInkDots(inks: read.inks, size: 26)
                Text(bound: "Farby odczytane.")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
            }
            ForEach(read.warnings, id: \.self) { warning in
                NoticeRow(icon: "exclamationmark.triangle", color: Theme.warn, text: warning)
            }
            caption("Ramka pokaże dzieło po nowemu, gdy się obudzi.")
        }
    }

    /// With measured inks: the way back to the maker's. The inks are
    /// their plain fields' alone: those that told the chart's mixed
    /// fields best were his to switch to until 1.145.627 and gave his
    /// frame a violet black (2026-12-20).
    @ViewBuilder private func after(_ view: ExtraFrameView) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Po kalibracji")
            Card {
                if view.currentWhat == "chart" || view.waitingWhat == "chart" {
                    Button("Wróć do dzieł") { Task { await model.extraFrameChart(view, on: false) } }
                        .buttonStyle(SecondaryButtonStyle())
                }
                Button("Przywróć farby producenta", role: .destructive) { confirmingForget = true }
                    .buttonStyle(SecondaryButtonStyle())
                    .confirmationDialog(
                        "Przywrócić farby producenta?", isPresented: $confirmingForget, titleVisibility: .visible
                    ) {
                        Button("Przywróć", role: .destructive) {
                            read = nil
                            Task { await model.forgetExtraFrameInks(view) }
                        }
                        Button("Anuluj", role: .cancel) {}
                    } message: {
                        Text(bound: "Pomiar tej ramki zostanie usunięty. Kalibrację można powtórzyć.")
                    }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(bound: text).font(.subheadline).foregroundStyle(Theme.inkSoft)
    }
}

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
