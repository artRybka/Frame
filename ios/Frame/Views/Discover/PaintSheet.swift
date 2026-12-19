import SwiftUI

/// "Namaluj…" (Mateusz 2026-12-15): a photo from the roll or an iCloud
/// album painted by an image model after a work of the catalogue. The sheet
/// offers nine styles, always the same, each by one work (Mateusz
/// 2026-12-16: "pokaż 9 stałych propozycji odmiennych i
/// charakterystycznych"), and under them a search for another work; always
/// "swobodnie", with no choice. The painting
/// comes back as a version of the photo, with the palette's mark
/// (`PaintedMark`), switched in the card's "Wersje". A tap on "Namaluj"
/// closes the sheet at once and the card paints behind it (Mateusz
/// 2026-12-18: "Ekran »maluje« po wybraniu też wisi długo bez sensu").
struct PaintSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: Item
    /// Told the work to paint the photo after; the card does it.
    let start: (ItemSummary) -> Void

    @State private var styles: PaintStyles?
    @State private var loadFailed = false
    @State private var chosen: ItemSummary?
    @State private var text = ""
    @State private var found: [ItemSummary] = []
    @State private var searching = false
    @State private var foundQuery: LibraryQuery?
    @State private var foundTotal = 0
    @FocusState private var typing: Bool

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10),
                           GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    pair
                    // The field keeps its place in the view, so typing keeps it
                    // focused as the styles give way to the results.
                    if text.trimmingCharacters(in: .whitespaces).isEmpty {
                        suggestions
                    }
                    searchField
                    if !text.trimmingCharacters(in: .whitespaces).isEmpty {
                        results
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
                }
            }
        }
        .task { await loadStyles() }
        .task(id: text) { await search() }
    }

    // MARK: Parts

    /// The photo and the work it is painted after, side by side.
    private var pair: some View {
        HStack(spacing: 12) {
            framed(ref: .thumb(Self.photo(of: item)), label: "Zdjęcie")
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
            TextField("Inny wzór: szukaj dzieła lub artysty", text: $text)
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
            if !styles.other.isEmpty {
                section("Styl", works: styles.other, captions: styles.manners, focus: styles.focus)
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
            section(foundTotal > found.count ? "Wyniki" : "Wyniki: \(found.count)", works: found, captions: nil)
            if found.count < foundTotal {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .task(id: found.count) { await more() }
            }
        }
    }

    private func section(
        _ title: String, works: [ItemSummary], captions: [String]?, focus: [[Double]]? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(title)
            LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                ForEach(Array(works.enumerated()), id: \.element.id) { index, work in
                    tile(
                        work,
                        caption: captions.flatMap { index < $0.count ? $0[index] : nil },
                        closer: focus.flatMap { index < $0.count && $0[index].count == 2 ? $0[index] : nil }
                    )
                }
            }
        }
    }

    /// How much closer a style's tile looks at its work (Mateusz 2026-12-16:
    /// "Wszystkie ikony znacznie powiększony kadr").
    static let closer: CGFloat = 2.2

    private func tile(_ work: ItemSummary, caption: String?, closer point: [Double]? = nil) -> some View {
        let picked = chosen?.id == work.id
        return Button {
            typing = false
            withAnimation(.snappy) { chosen = picked ? nil : work }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Color.clear
                    .aspectRatio(1, contentMode: .fit)
                    .overlay {
                        if let point {
                            // A detail: its marks are the style.
                            // Drawn larger than its tile: never in the way of
                            // a neighbour's tap.
                            ArtImage(ref: .image(work.id), placeholder: Theme.mat, maxPixel: 900)
                                .scaleEffect(Self.closer, anchor: UnitPoint(x: point[0], y: point[1]))
                                .allowsHitTesting(false)
                        } else {
                            ArtImage(ref: .thumb(work.id), placeholder: Theme.mat, maxPixel: 300)
                        }
                    }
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
            // The whole tile takes the tap: its picture is no hit (a clear
            // colour under an image that only takes a retry), so only the
            // caption did (Mateusz 2026-12-18: "Musze dłużej przytrzymać
            // ikonkę?").
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(picked ? .isSelected : [])
    }

    /// The work chosen and "Namaluj", with how many photos are left of the
    /// day (never money, nor whose model: Mateusz 2026-12-16). The choice
    /// is said here too: a tap in the results far down left the pair out
    /// of sight (18.12).
    private var paintButton: some View {
        VStack(spacing: 8) {
            if let chosen {
                HStack(spacing: 10) {
                    Color.clear
                        .frame(width: 34, height: 34)
                        .overlay { ArtImage(ref: .thumb(chosen.id), placeholder: Theme.mat, maxPixel: 120) }
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(bound: "Według: \(chosen.shownTitle)")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                        if !chosen.artist.isEmpty {
                            Text(bound: Names.artist(chosen.artist))
                                .font(.caption)
                                .foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
                .id(chosen.id)
            }
            Button {
                guard let chosen else { return }
                start(chosen)
                dismiss()
            } label: {
                HStack(spacing: 8) {
                    GroupMark(kind: PaintedMark.kind, side: 22)
                    Text(bound: "Namaluj")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(chosen == nil || styles?.enabled == false || spent)
            if !note.isEmpty {
                Text(bound: note)
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var note: String {
        guard let styles else { return "" }
        if !styles.enabled { return "Malowanie jest teraz niedostępne" }
        if spent { return "Na dziś to już wszystkie malowania. Kolejne jutro." }
        guard let left = paintsLeft else { return "" }
        return "Na dziś zostało \(Self.paintings(left))"
    }

    /// Photos this person may still have painted today (nil: no limit). A
    /// member's or guest's own day (Konfiguracja → Domownicy); the owner's
    /// is what is left of the image model's day, counted in paintings.
    private var paintsLeft: Int? {
        if let own = styles?.paintsLeft ?? model.me?.paintLeft { return own }
        guard let styles, styles.usd > 0 else { return nil }
        return Int((styles.left / styles.usd).rounded(.down))
    }
    private var spent: Bool { paintsLeft == 0 }

    /// The photo itself: its kept copy once painted, else the work's own
    /// picture (the server says "" for a photo never painted).
    static func photo(of item: Item) -> String {
        guard let kept = item.paintedPhoto, !kept.isEmpty else { return item.id }
        return kept
    }

    static func paintings(_ count: Int) -> String {
        let tens = count % 100, ones = count % 10
        if count == 1 { return "1 malowanie" }
        if (2...4).contains(ones) && !(12...14).contains(tens) { return "\(count) malowania" }
        return "\(count) malowań"
    }

    // MARK: Asking

    private func loadStyles() async {
        do {
            let offered = try await model.backend.paintStyles(itemID: item.id)
            styles = offered
            // The first style at hand: one tap paints (his sketch of 16.12).
            if chosen == nil { chosen = offered.other.first }
        } catch {
            if !error.isCancellation { loadFailed = true }
        }
    }

    /// The catalogue as Szukaj asks it, in its pages (Mateusz 2026-12-16:
    /// "przy szukaj musisz pokazywać więcej wyszukań … Może zwykle szukaj?").
    private func search() async {
        let words = text.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else {
            found = []
            foundQuery = nil
            foundTotal = 0
            return
        }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        searching = true
        defer { searching = false }
        var rules = PlaylistRules()
        rules.query = words
        rules.kinds = [.artwork]
        let query = LibraryQuery(rules: rules, limit: WorkSearch.catalogueStep)
        do {
            let page = try await model.backend.items(query)
            guard !Task.isCancelled else { return }
            found = page.items
            foundTotal = page.total
            foundQuery = query
        } catch {
            if !error.isCancellation { found = [] }
        }
    }

    /// The next page, once the last tile of this one is in sight.
    private func more() async {
        guard !searching, var query = foundQuery, found.count < foundTotal else { return }
        searching = true
        defer { searching = false }
        query.offset = found.count
        do {
            let page = try await model.backend.items(query)
            guard query.text == foundQuery?.text else { return }
            let known = Set(found.map(\.id))
            let new = page.items.filter { !known.contains($0.id) }
            if new.isEmpty { foundTotal = found.count }
            found += new
        } catch {
            if !error.isCancellation { foundTotal = found.count }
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
    /// The work the photo is being painted after now, if it is.
    var pending: ItemSummary?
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
                        ref: .thumb(PaintSheet.photo(of: item)), url: "", label: "Zdjęcie", painting: nil
                    )
                    ForEach(paintings) { painting in
                        version(
                            ref: .thumb(painting.url), url: painting.url,
                            label: painting.artist.isEmpty ? painting.title : Names.artist(painting.artist),
                            painting: painting
                        )
                    }
                    if let pending { coming(pending) }
                }
            }
            .scrollClipDisabled()
            if let idea = paintings.first(where: { $0.url == shown })?.idea, !idea.isEmpty {
                // What the painter meant by it (19.12), under the versions.
                Text(bound: idea)
                    .font(.footnote)
                    .italic()
                    .foregroundStyle(Theme.inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The painting on its way: its work under a veil, "Maluję…".
    private func coming(_ work: ItemSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear
                .frame(width: 84, height: 84)
                .overlay { ArtImage(ref: .thumb(work.id), placeholder: Theme.mat, maxPixel: 260) }
                .overlay { Color.black.opacity(0.35) }
                .overlay { ProgressView().tint(.white) }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 3) {
                PaintedMark.image.foregroundStyle(Theme.inkSoft)
                Text(bound: "Maluję…").lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(Theme.inkSoft)
            .frame(width: 84, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Maluję według: \(work.shownTitle)")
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
            .contentShape(Rectangle())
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
