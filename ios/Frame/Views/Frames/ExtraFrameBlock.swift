import SwiftUI

/// A further frame's page, pushed on "Ramka".
struct ExtraFrameRoute: Hashable {
    let id: String
}

/// A further frame's own block on "Ramka", under the main frame's
/// "Następne" (Mateusz 2026-12-20: "ten moduł pod kolejką "następne" ramki
/// Samsung"; "najlepiej jeżeli każda ramka będzie miała swój wyraźny
/// 'blok'/moduł na karcie Ramka"): its picture about as its inks show it,
/// its name and state, its battery and signal by the marks of the main
/// frame's tiles ("ikony jak dla Samsung."), the work on it and its own
/// line. The head opens the frame's page.
struct ExtraFrameBlock: View {
    @Environment(AppModel.self) private var model
    let view: ExtraFrameView

    var body: some View {
        Card {
            NavigationLink(value: ExtraFrameRoute(id: view.id)) { head }
                .buttonStyle(.plain)
                .accessibilityHint("Otwiera stan i ustawienia tej ramki")
            Divider()
            onFrame
            notes
            if !view.upcoming.isEmpty {
                ExtraFrameLine(view: view, tile: ExtraFrameLine.small(view), bleed: 18)
                    .padding(.top, 4)
            }
        }
    }

    private var head: some View {
        HStack(alignment: .top, spacing: 16) {
            FramedArtwork(ref: view.pictureRef(width: 600), aspectRatio: view.aspect, placeholder: Theme.matWhite)
                .frame(width: view.frame.upright ? 104 : 150)
                .padding(.bottom, 10)  // the frame's shadow
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(view.kindName)
                    .padding(.trailing, 34)  // the arrow in the corner
                Text(bound: view.frame.name)
                    .font(.serif(26, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                Text(bound: ExtraFrameState.blockSentence(view))
                    .font(.subheadline)
                    .foregroundStyle(ExtraFrameState.troubled(view) ? Theme.warn : Theme.inkSoft)
                    .multilineTextAlignment(.leading)
                ExtraFrameMarks(view: view)
                    .padding(.top, 6)
            }
            Spacer(minLength: 0)
        }
        // In the corner, over the column: beside it the column was too
        // narrow for the frame's state on one line.
        .overlay(alignment: .topTrailing) { TileBadge(systemImage: "chevron.right") }
        .contentShape(Rectangle())
    }

    /// What the frame shows: a work (its card a tap away), its inks' chart
    /// or the server's first word to it.
    @ViewBuilder private var onFrame: some View {
        if let item = view.current {
            NavigationLink(value: item.id) {
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow("Na ramce")
                    Text(bound: item.shownTitle)
                        .font(.serif(20, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    let byline = ArtCard.byline(item)
                    if !byline.isEmpty {
                        Text(bound: byline).font(.subheadline).foregroundStyle(Theme.inkSoft).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                if !model.isGuest {
                    ExtraCropButton(frame: view, item: item)
                    Divider()
                }
                WorkMenu(item: item, beside: view.id)
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow("Na ramce")
                Text(bound: ExtraFrameState.withoutWork(view))
                    .font(.serif(20, weight: .semibold))
                    .foregroundStyle(Theme.ink)
            }
        }
    }

    /// Only what needs saying: batteries to change, a picture that waits.
    @ViewBuilder private var notes: some View {
        if view.batteryLow, !ExtraFrameState.empty(view) {
            NoticeRow(icon: "exclamationmark.triangle", color: Theme.warn, text: view.isPushed ? "Naładuj ramkę wkrótce" : "Wymień baterie wkrótce")
        }
        if let waiting = ExtraFrameState.waiting(view) {
            NoticeRow(icon: "clock", color: Theme.inkSoft, text: waiting)
        }
    }
}

/// A further frame's battery and signal in one line: the ring and the
/// arcs of the main frame's Bateria and Sieć tiles, made small.
struct ExtraFrameMarks: View {
    let view: ExtraFrameView

    var body: some View {
        HStack(spacing: 12) {
            if view.seen?.usb == true {
                Label(view.seen?.charging == true ? "ładuje się" : "na kablu", systemImage: "powerplug")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.ink)
            } else if let level = view.batteryLevel {
                HStack(spacing: 7) {
                    SmallRing(level: level)
                    Text("\(level)%")
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.ink)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Bateria \(level)%")
            }
            if let arcs = ExtraFrameState.arcs(view.seen?.rssi) {
                WifiStrengthIcon(arcs: arcs, color: arcs > 1 ? Theme.good : Theme.warn)
                    .scaleEffect(0.72, anchor: .leading)
                    .frame(width: 22, height: 18, alignment: .leading)
                    .accessibilityLabel("Wi-Fi: \(ExtraFrameState.signal(view.seen?.rssi))")
            }
        }
    }
}

/// `BatteryRing`'s ring alone, 20 points across.
struct SmallRing: View {
    let level: Int

    static func color(_ level: Int) -> Color {
        level <= 15 ? Theme.bad : level <= 35 ? Theme.warn : Theme.good
    }

    var body: some View {
        ZStack {
            Circle().stroke(Theme.mat, lineWidth: 3.6)
            Circle()
                .trim(from: 0, to: Double(level) / 100)
                .stroke(Self.color(level), style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: 17, height: 17)
        .padding(1.8)
    }
}

/// "Następne" of a further frame: its line as thumbnails in the frame's
/// shape, each as it is to lie on the frame: with "Wypełnij" over the
/// whole of it, about its subject (Mateusz 2026-12-25: "pomimo że wybrano
/// opcję „wypełnij” pokazuje się passe-partout na miniaturach"). Held, a work can be
/// shown at the frame's next wake, taken out of the line where it was
/// added from the app, and has the options of every work (`WorkMenu`).
struct ExtraFrameLine: View {
    @Environment(AppModel.self) private var model
    let view: ExtraFrameView
    let tile: CGSize
    /// How far the line runs past its sides to the edges of the card it
    /// lies in, where its tiles are cut off: left unclipped, they were drawn
    /// over the card's border and on the page beside it.
    var bleed: CGFloat = 0

    /// In the frame's block on Ramka: of a width that leaves a part of the
    /// next tile in sight at the card's edge (a sliver of it read as a smudge).
    static func small(_ view: ExtraFrameView) -> CGSize {
        view.frame.upright ? CGSize(width: 64, height: 85.3) : CGSize(width: 92, height: 69)
    }

    /// On the frame's own page.
    static func large(_ view: ExtraFrameView) -> CGSize {
        view.frame.upright ? CGSize(width: 96, height: 128) : CGSize(width: 126, height: 94.5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow("Następne")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(view.upcoming) { item in
                        NavigationLink(value: item.id) { cell(item) }
                            .buttonStyle(.plain)
                            .onAppear { ItemPeeks.remember(item, thumb: .thumb(item.id)) }
                            .contextMenu {
                                if !model.isGuest {
                                    Button(view.isPushed ? "Pokaż teraz na tej ramce" : "Pokaż przy najbliższej pobudce", systemImage: ExtraFramesMenu.symbol) {
                                        Task { await model.show(itemID: item.id, on: view) }
                                    }
                                    if view.queued.contains(item.id) {
                                        Button("Usuń z kolejki tej ramki", systemImage: "minus.circle") {
                                            Task { await model.unqueue(itemID: item.id, on: view) }
                                        }
                                    }
                                    ExtraCropButton(frame: view, item: item)
                                    Divider()
                                }
                                WorkMenu(item: item, beside: view.id)
                            }
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, bleed > 0 ? 12 : 4)
                .padding(.horizontal, bleed)
            }
            .scrollClipDisabled(bleed == 0)
            .padding(.horizontal, -bleed)
            .padding(.bottom, bleed > 0 ? -8 : 0)
        }
    }

    /// The work as the frame shows it; from a server that does not say,
    /// whole on a white board.
    @ViewBuilder private func picture(_ item: ItemSummary) -> some View {
        if let ref = view.tileRef(item.id) {
            ArtImage(ref: ref, placeholder: item.placeholderColor, maxPixel: 400, crossfade: true)
        } else {
            ArtImage(ref: .thumb(item.id), placeholder: item.placeholderColor, maxPixel: 400, contentMode: .fit)
                .padding(min(tile.width, tile.height) * 0.05)
        }
    }

    private func cell(_ item: ItemSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            picture(item)
                .frame(width: tile.width, height: tile.height)
                .background(Theme.matWhite)
                .clipShape(RoundedRectangle(cornerRadius: StripTile.radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: StripTile.radius, style: .continuous)
                        .strokeBorder(Theme.ink.opacity(0.12), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
            Text(bound: item.shownTitle)
                .font(.serif(13, weight: .medium))
                .foregroundStyle(Theme.ink)
                .lineLimit(2)
                .frame(width: tile.width, alignment: .leading)
            if view.queued.contains(item.id) {
                Text(bound: "W kolejce")
                    .font(.caption2)
                    .foregroundStyle(Theme.vermilion)
                    .frame(width: tile.width, alignment: .leading)
            }
        }
    }
}
