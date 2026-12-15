import SwiftUI

/// "Namaluj…" (Mateusz 2026-12-15): a photo from the roll or an iCloud
/// album painted by Google's model after a work of the catalogue. The sheet
/// offers three works like the photo and three of other, characteristic
/// manners ("Zamiast ulubionych pokazuj 3 różne, charakterystyczne
/// style"), and a search; always "swobodnie", with no choice. The painting
/// comes back as a version of the photo, with the palette's mark
/// (`PaintedMark`), switched in the card's "Wersje".
struct PaintSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: Item
    /// Told the photo as the server keeps it, painted.
    let painted: (Item) -> Void

    @State private var styles: PaintStyles?
    @State private var loadFailed = false
    @State private var chosen: ItemSummary?
    @State private var text = ""
    @State private var found: [ItemSummary] = []
    @State private var searching = false
    @State private var painting = false
    @State private var trouble: String?
    @FocusState private var typing: Bool

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    pair
                    searchField
                    if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                        results
                    } else {
                        suggestions
                    }
                    if let trouble {
                        Text(bound: trouble)
                            .font(.footnote)
                            .foregroundStyle(Theme.vermilion)
                    }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.top, 8)
                .padding(.bottom, 30)
                .pageWidth()
            }
            .paperPage()
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { paintButton }
            .navigationTitle("Namaluj")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Zamknij", systemImage: "xmark") { dismiss() }
                        .disabled(painting)
                }
            }
        }
        .interactiveDismissDisabled(painting)
        .task { await loadStyles() }
        .task(id: text) { await search() }
    }

    // MARK: Parts

    /// The photo and the work it is painted after, side by side.
    private var pair: some View {
        HStack(spacing: 12) {
            framed(ref: .thumb(item.paintedPhoto ?? item.id), label: "Zdjęcie")
            Image(systemName: "arrow.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.inkSoft)
            if let chosen {
                framed(ref: .thumb(chosen.id), label: chosen.artist.isEmpty ? chosen.shownTitle : chosen.artist)
            } else {
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(Theme.inkSoft.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                        .overlay {
                            GroupMark(kind: PaintedMark.kind, side: 22).foregroundStyle(Theme.inkSoft)
                        }
                        .aspectRatio(1, contentMode: .fit)
                    Text(bound: "Wybierz wzór")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func framed(ref: ImageRef, label: String) -> some View {
        VStack(spacing: 6) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { ArtImage(ref: ref, placeholder: Theme.mat, maxPixel: 400) }
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(bound: label)
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.inkSoft)
            TextField("Szukaj dzieła lub artysty", text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($typing)
            if !text.isEmpty {
                Button("Wyczyść", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.mat, in: Capsule())
    }

    @ViewBuilder private var suggestions: some View {
        if let styles {
            if !styles.alike.isEmpty {
                section("Pasuje do zdjęcia", works: styles.alike, captions: nil)
            }
            if !styles.other.isEmpty {
                section("Inne style", works: styles.other, captions: styles.manners)
            }
        } else if loadFailed {
            Text(bound: "Nie udało się wczytać propozycji. Wyszukaj dzieło powyżej.")
                .font(.footnote)
                .foregroundStyle(Theme.inkSoft)
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
        }
    }

    @ViewBuilder private var results: some View {
        if searching && found.isEmpty {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
        } else if found.isEmpty {
            Text(bound: "Nic nie znalazłem.")
                .font(.footnote)
                .foregroundStyle(Theme.inkSoft)
        } else {
            section("Wyniki", works: found, captions: nil)
        }
    }

    private func section(_ title: String, works: [ItemSummary], captions: [String]?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(title)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(Array(works.enumerated()), id: \.element.id) { index, work in
                    tile(work, caption: captions.flatMap { index < $0.count ? $0[index] : nil })
                }
            }
        }
    }

    private func tile(_ work: ItemSummary, caption: String?) -> some View {
        let picked = chosen?.id == work.id
        return Button {
            typing = false
            trouble = nil
            withAnimation(.snappy) { chosen = picked ? nil : work }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay { ArtImage(ref: .thumb(work.id), placeholder: Theme.mat, maxPixel: 300) }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Theme.ink, lineWidth: picked ? 2.5 : 0)
                    }
                    .overlay(alignment: .topTrailing) {
                        if picked {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white, Theme.ink)
                                .padding(5)
                        }
                    }
                Text(bound: caption ?? (work.artist.isEmpty ? work.shownTitle : Names.artist(work.artist)))
                    .font(.caption.weight(caption == nil ? .regular : .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                if caption != nil {
                    Text(bound: work.artist.isEmpty ? work.shownTitle : Names.artist(work.artist))
                        .font(.caption2)
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// "Namaluj", with what it costs and what is left of the day.
    private var paintButton: some View {
        VStack(spacing: 6) {
            Button {
                Task { await paint() }
            } label: {
                HStack(spacing: 8) {
                    if painting {
                        ProgressView().tint(Theme.paper)
                        Text(bound: "Maluję…")
                    } else {
                        GroupMark(kind: PaintedMark.kind, side: 16)
                        Text(bound: "Namaluj")
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(chosen == nil || painting || styles?.enabled == false || spent)
            Text(bound: note)
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var note: String {
        if painting { return "Model Google maluje, zwykle 20–40 sekund" }
        guard let styles else { return "Model Google" }
        if !styles.enabled { return "Potrzebny klucz Google w Konfiguracji" }
        if spent { return "Limit na dziś wykorzystany. Kolejne jutro." }
        let cost = Self.usd(styles.usd)
        // A member's or guest's own day (Konfiguracja → Domownicy); the
        // owner's is the image model's dollars.
        if let left = paintsLeft { return "ok. \(cost) · na dziś zostało \(left)" }
        return "ok. \(cost) · zostało \(Self.usd(styles.left)) na dziś"
    }

    /// Photos this person may still have painted today (nil: no limit).
    private var paintsLeft: Int? { styles?.paintsLeft ?? model.me?.paintLeft }
    private var spent: Bool { paintsLeft == 0 }

    static func usd(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(2)).locale(Locale(identifier: "pl_PL"))) + " USD"
    }

    // MARK: Asking

    private func loadStyles() async {
        do {
            styles = try await model.backend.paintStyles(itemID: item.id)
        } catch {
            if !error.isCancellation { loadFailed = true }
        }
    }

    private func search() async {
        let words = text.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else {
            found = []
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        var rules = PlaylistRules()
        rules.query = words
        rules.kinds = [.artwork]
        do {
            let page = try await model.backend.items(LibraryQuery(rules: rules, sort: "relevance", limit: 30))
            guard !Task.isCancelled else { return }
            found = page.items
        } catch {
            if !error.isCancellation { found = [] }
        }
    }

    private func paint() async {
        guard let chosen else { return }
        painting = true
        trouble = nil
        defer { painting = false }
        do {
            let updated = try await model.backend.paint(itemID: item.id, after: chosen.id)
            if let left = model.me?.paintLeft { model.me?.paintLeft = max(0, left - 1) }
            painted(updated)
            dismiss()
        } catch let BackendError.http(status, _) where status == 429 {
            if model.me?.paintLeft != nil { model.me?.paintLeft = 0 }
            styles?.paintsLeft = 0
            trouble = "Limit „Namaluj” na dziś wykorzystany. Kolejne jutro."
        } catch let BackendError.http(status, _) where status == 422 {
            trouble = "Google nie namalował zdjęcia według tego dzieła. Wybierz inny wzór."
        } catch let BackendError.http(status, _) where status == 409 {
            trouble = "Na dziś limit modelu Google jest wykorzystany albo brakuje klucza w Konfiguracji."
        } catch {
            if !error.isCancellation { trouble = "Nie udało się namalować. Spróbuj ponownie." }
        }
    }
}

/// The card's "Wersje" of a painted photo (variant A, Mateusz 2026-12-15):
/// the photo and each painting of it; a tap shows that one on the card and
/// the frame, a hold offers to delete a painting.
struct PaintVersions: View {
    @Environment(AppModel.self) private var model
    let item: Item
    /// Told the photo as the server keeps it now.
    let changed: (Item) -> Void
    @State private var busy: String?
    @State private var dropping: Painting?

    private var shown: String { item.sharper?.isPainted == true ? item.sharper?.url ?? "" : "" }

    var body: some View {
        let paintings = item.paintings ?? []
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Wersje")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    version(
                        ref: .thumb(item.paintedPhoto ?? item.id), url: "", label: "Zdjęcie", painting: nil
                    )
                    ForEach(paintings) { painting in
                        version(
                            ref: .thumb(painting.url), url: painting.url,
                            label: painting.artist.isEmpty ? painting.title : Names.artist(painting.artist),
                            painting: painting
                        )
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private func version(ref: ImageRef, url: String, label: String, painting: Painting?) -> some View {
        let on = shown == url
        return Button {
            Task { await show(url) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear
                    .frame(width: 84, height: 84)
                    .overlay { ArtImage(ref: ref, placeholder: Theme.mat, maxPixel: 260) }
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.ink, lineWidth: on ? 2.5 : 0)
                    }
                    .overlay {
                        if busy == url { ProgressView().tint(.white) }
                    }
                HStack(spacing: 3) {
                    if painting != nil {
                        PaintedMark.image.foregroundStyle(Theme.inkSoft)
                    }
                    Text(bound: label).lineLimit(1)
                }
                .font(.caption2)
                .foregroundStyle(on ? Theme.ink : Theme.inkSoft)
                .frame(width: 84, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .disabled(busy != nil)
        .accessibilityAddTraits(on ? .isSelected : [])
        .contextMenu {
            if let painting {
                Button("Usuń tę wersję", systemImage: "trash", role: .destructive) { dropping = painting }
            }
        }
        // On the version that asks: on iOS 26 a popover pointing at it.
        .confirmationDialog(
            "Usunąć tę wersję?",
            isPresented: Binding(
                get: { painting != nil && dropping?.url == painting?.url },
                set: { if !$0 { dropping = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Usuń", role: .destructive) {
                if let painting { Task { await drop(painting) } }
            }
        } message: {
            Text(bound: "Namalowany obraz zniknie z serwera. Zdjęcie zostaje.")
        }
    }

    private func show(_ url: String) async {
        guard url != shown else { return }
        busy = url
        defer { busy = nil }
        do {
            changed(try await model.backend.showPainting(itemID: item.id, url: url))
        } catch {
            if !error.isCancellation { model.show(error) }
        }
    }

    private func drop(_ painting: Painting) async {
        dropping = nil
        busy = painting.url
        defer { busy = nil }
        do {
            changed(try await model.backend.dropPainting(itemID: item.id, url: painting.url))
        } catch {
            if !error.isCancellation { model.show(error) }
        }
    }
}
