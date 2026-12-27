import SwiftUI

/// A further frame's own page, built as the main frame's (`FrameTabView`):
/// its picture and state, the four tiles (Bateria, Budzenie, Farby, Sieć),
/// the work on it and its line, then how it plays and how its pictures
/// are made. Its settings are the owner's.
struct ExtraFramePage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String

    @State private var draft: ExtraFrame?
    /// What `draft` was taken from.
    @State private var base: ExtraFrame?
    @State private var refreshing = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmingRemove = false
    @State private var saving = false
    /// A work of "Następne" tapped: its card.
    @State private var opened: String?
    /// `-screen extra-crop` has opened the crop screen (CI screenshots).
    @State private var routed = false

    private var view: ExtraFrameView? { model.extraFrame(id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if let view {
                    hero(view)
                    tiles(view)
                    notices(view)
                    onFrame(view)
                    if !view.upcoming.isEmpty {
                        // Its links by value need no path of this page's.
                        QueueRow(
                            target: .extra(view.id), items: view.upcoming, queued: Set(view.queued),
                            open: { opened = $0 }
                        )
                    }
                    if model.isOwner, draft != nil {
                        ExtraScheduleSection(frame: binding, pushed: view.isPushed)
                        ExtraPresentationSection(frame: binding, shortMm: view.shortMm ?? 203, describes: view.describes, pushed: view.isPushed)
                        // Only where the server keeps it.
                        if view.frame.moulding != nil {
                            MouldingSection(
                                moulding: binding.drawnMoulding, ref: view.pictureRef(width: 800), aspect: view.aspect
                            )
                        }
                        ExtraLookSection(frame: binding, view: view)
                        ExtraAddressSection(view: view)
                        remove(view)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                }
            }
            .pageWidth()
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 40)
        }
        .paperPage()
        .navigationDestination(item: $opened) { ItemDetailView(itemID: $0) }
        .navigationTitle("")
        .serverLinkBadge()
        .toolbar {
            if let draft, let base, draft != base {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Zapisz") { save(draft, from: base) }
                        .fontWeight(.semibold)
                        .disabled(saving)
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cofnij") { self.draft = base }
                }
            }
        }
        .refreshable { await Task { await model.refreshExtraFrame(id) }.value }
        .onAppear {
            follow(view?.frame)
            Task { await model.refreshExtraFrame(id) }
            if model.isOwner, model.playlists.isEmpty { Task { await model.refreshPlaylists() } }
        }
        .onChange(of: view?.frame) { _, new in follow(new) }
        .onChange(of: view?.current?.id, initial: true) { _, _ in
            guard LaunchRoute.screen == "extra-crop", !routed, let view, let item = view.current else { return }
            routed = true
            model.extraCrop = ExtraCropAsk(frame: view, item: item)
        }
        .alert("Nazwa ramki", isPresented: $renaming) {
            TextField("Nazwa", text: $newName)
                .textInputAutocapitalization(.sentences)
            Button("Zapisz") { rename() }
            Button("Anuluj", role: .cancel) {}
        }
    }

    /// What changed on the server comes into the draft where he has not
    /// changed it himself.
    private func follow(_ frame: ExtraFrame?) {
        guard let frame else { return }
        if draft == nil || draft == base { draft = frame }
        base = frame
    }

    private var binding: Binding<ExtraFrame> {
        Binding(
            get: { draft ?? base ?? view!.frame },
            set: { draft = $0 }
        )
    }

    private func save(_ draft: ExtraFrame, from base: ExtraFrame) {
        saving = true
        Task {
            if await model.saveExtraFrame(base, as: draft), let kept = model.extraFrame(id)?.frame {
                // As the server keeps it (times sorted).
                self.draft = kept
                self.base = kept
            }
            saving = false
        }
    }

    private func startRenaming(_ view: ExtraFrameView) {
        newName = FrameNames.place(view.frame.name)
        renaming = true
    }

    private func rename() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let frame = view?.frame, name != frame.name else { return }
        var renamed = frame
        renamed.name = String(name.prefix(40))
        Task {
            if await model.saveExtraFrame(frame, as: renamed), let kept = model.extraFrame(id)?.frame {
                if draft == base { draft = kept } else { draft?.name = kept.name }
                base = kept
            }
        }
    }

    // MARK: The frame

    @State private var cropHome = CropHome()

    /// As he is choosing it below, before it is saved.
    private func drawnMoulding(_ view: ExtraFrameView) -> FrameMoulding { (draft ?? view.frame).drawnMoulding }

    private func hero(_ view: ExtraFrameView) -> some View {
        HStack(spacing: 18) {
            FramedArtwork(
                ref: view.pictureRef(width: 800), aspectRatio: view.aspect, moulding: drawnMoulding(view),
                placeholder: Theme.matWhite
            )
                .frame(width: drawnMoulding(view).standing(view.frame.upright ? 108 : 150, most: view.frame.upright ? 136 : 164))
                // Tapped, the work on it is cropped for this frame's shape,
                // as the main frame's preview on Ramka is.
                .onTapGesture {
                    guard !model.isGuest, let item = view.current else { return }
                    CropScreen.present {
                        model.extraCrop = ExtraCropAsk(
                            frame: view, item: item, home: cropHome.frame, shown: view.pictureRef(width: 800)
                        )
                    }
                }
                // Under the crop screen's frame while it is open.
                .opacity(model.extraCropAway == view.id ? 0 : 1)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cropHome.frame = $0 }
                .accessibilityAddTraits(!model.isGuest && view.current != nil ? .isButton : [])
                .accessibilityHint(Text(!model.isGuest && view.current != nil ? "Otwiera kadrowanie dla tej ramki" : ""))
            VStack(alignment: .leading, spacing: 4) {
                Text(bound: model.frameName(view))
                    .font(.serif(26, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .multilineTextAlignment(.leading)
                    .pressHold(enabled: model.isOwner) { startRenaming(view) }
                    .accessibilityAction(named: "Zmień nazwę") {
                        if model.isOwner { startRenaming(view) }
                    }
                Text(bound: ExtraFrameState.sentence(view))
                    .font(.subheadline)
                    .foregroundStyle(ExtraFrameState.troubled(view) ? Theme.warn : Theme.inkSoft)
                if model.isOwner, FrameNames.place(view.frame.name).isEmpty { NameFrameButton { startRenaming(view) } }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
    }

    private func tiles(_ view: ExtraFrameView) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
            StatusTile(title: "Bateria") {
                BatteryRing(
                    level: view.seen?.usb == true ? nil : view.batteryLevel,
                    charging: view.seen?.charging == true,
                    note: ExtraFrameState.batteryNote(view)
                )
            }
            StatusTile(title: view.isPushed ? "Zmiana" : "Budzenie") {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: view.missed ? "exclamationmark.triangle" : view.isPushed ? "clock" : "moon.zzz")
                        .font(.title2)
                        .foregroundStyle(view.missed ? Theme.warn : Theme.inkSoft)
                    Text(bound: wakeTitle(view)).font(.headline).foregroundStyle(Theme.ink)
                    Text(bound: wakeNote(view)).font(.caption).foregroundStyle(Theme.inkSoft).lineLimit(3)
                }
            }
            inksTile(view)
            Button {
                guard !refreshing else { return }
                refreshing = true
                Task {
                    await model.refreshExtraFrame(id)
                    refreshing = false
                }
            } label: {
                StatusTile(title: "Sieć", badge: TileBadge(systemImage: "arrow.clockwise", working: refreshing)) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let arcs = ExtraFrameState.arcs(view.seen?.rssi) {
                            WifiStrengthIcon(arcs: arcs, color: arcs > 1 ? Theme.good : Theme.warn)
                        } else {
                            Image(systemName: "wifi.slash").font(.title2).foregroundStyle(Theme.inkSoft)
                        }
                        Text(bound: ExtraFrameState.signal(view.seen?.rssi).capitalizedFirst)
                            .font(.headline)
                            .foregroundStyle(Theme.ink)
                        if let seen = When.past(view.seen?.at) {
                            Text(bound: "ostatnio \(seen)").font(.caption).foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Pyta serwer, co ramka ostatnio o sobie powiedziała")
        }
    }

    private func wakeTitle(_ view: ExtraFrameView) -> String {
        if view.isPushed { return When.schedule(view.nextChangeAt)?.capitalizedFirst ?? "Zaraz" }
        if view.seen == nil { return "Jeszcze nie pytała" }
        if view.missed { return "Nie odezwała się" }
        return When.schedule(view.nextWakeAt)?.capitalizedFirst ?? "Przyciskiem"
    }

    private func wakeNote(_ view: ExtraFrameView) -> String {
        if view.isPushed {
            return view.missed ? "gdy ramka znów będzie połączona" : "serwer wyśle następne dzieło"
        }
        if view.seen == nil { return "wpisz w ramce jej adres, jest niżej" }
        if view.missed {
            let was = When.past(view.nextWakeAt).map { "miała \($0)" } ?? "o swojej porze"
            return "\(was) · sprawdź baterie i Wi-Fi"
        }
        return "wcześniej: przycisk z tyłu ramki"
    }

    /// Farby: the frame's six inks as its pictures are made for them,
    /// and whether they were measured. Only told: nothing in the app
    /// measures them or gives a measure up (Mateusz 2026-12-24 08:35
    /// UTC, of "Kalibracja farb" that opened from here: "Może je usuń?
    /// Bo chyba mogą popsuć całą kalibrację."; his choice of the same
    /// day: out of the app for every frame). A frame's look is found by
    /// eye for the inks it has, and both are set from his Mac.
    private func inksTile(_ view: ExtraFrameView) -> some View {
        StatusTile(title: "Farby") {
            VStack(alignment: .leading, spacing: 8) {
                FrameInkDots(inks: view.inks)
                Text(bound: view.calibratedAt == nil ? "Producenta" : "Zmierzone")
                    .font(.headline)
                    .foregroundStyle(Theme.ink)
                Text(bound: view.calibratedAt == nil
                    ? "jak podaje producent panelu"
                    : When.past(view.calibratedAt).map { "skan z \($0)" } ?? "ze skanu planszy barw")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
                    .lineLimit(2)
            }
        }
    }

    @ViewBuilder private func notices(_ view: ExtraFrameView) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let error = view.lastError, !error.isEmpty {
                NoticeRow(icon: "exclamationmark.triangle", color: Theme.warn, text: error)
            }
            if ExtraFrameState.empty(view) {
                NoticeRow(
                    icon: "battery.0percent", color: Theme.bad,
                    text: "Baterie są zbyt słabe, żeby ramka zmieniła obraz. Wymień wszystkie cztery i naciśnij przycisk z tyłu."
                )
            } else if view.batteryLow, view.isPushed {
                NoticeRow(icon: "exclamationmark.triangle", color: Theme.warn, text: "Bateria słabnie. Podłącz ramkę do ładowania.")
            } else if view.batteryLow {
                NoticeRow(icon: "exclamationmark.triangle", color: Theme.warn, text: "Baterie słabną. Wymień je wkrótce, wszystkie cztery naraz.")
            }
            if let waiting = ExtraFrameState.waiting(view) {
                NoticeRow(icon: "clock", color: Theme.inkSoft, text: "\(waiting). \(AppModel.extraWakeNote(view))")
            } else if view.isPushed {
                if view.missed {
                    NoticeRow(
                        icon: "wifi.slash", color: Theme.warn,
                        text: "InkJoy nie ma połączenia z ramką. Sprawdź jej baterię i Wi-Fi. Gdy wróci, dostanie to, co ma teraz pokazać."
                    )
                }
            } else if view.seen != nil {
                NoticeRow(
                    icon: "hand.tap", color: Theme.inkSoft,
                    text: view.frame.buttonNext
                        ? "Aby zmienić obraz wcześniej, naciśnij dwa razy przycisk z tyłu ramki. Następne dzieło pojawi się po niespełna minucie; po jednym naciśnięciu ramka czeka najpierw pół minuty na Bluetooth."
                        : "Ramki nie da się obudzić z aplikacji: to, co jej wyślesz, pokaże przy najbliższej pobudce albo po naciśnięciu przycisku z tyłu."
                )
            }
        }
    }

    /// The work on the frame and "Następne dzieło"; with its inks' chart
    /// on it, the way back to the work.
    @ViewBuilder private func onFrame(_ view: ExtraFrameView) -> some View {
        Card {
            if let item = view.current {
                NavigationLink(value: item.id) {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(When.past(view.takenAt).map { "Na ramce od \($0)" } ?? (view.isPushed ? "W drodze na ramkę" : "Na ramce"))
                        Text(bound: item.shownTitle)
                            .font(.serif(22, weight: .semibold))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                        let byline = ArtCard.byline(item)
                        if !byline.isEmpty {
                            Text(bound: byline).font(.subheadline).foregroundStyle(Theme.inkSoft)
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
                    WorkMenu(item: item)
                }
            } else {
                Eyebrow("Na ramce")
                Text(bound: ExtraFrameState.withoutWork(view))
                    .font(.serif(22, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                if view.currentWhat == "trial", view.isPushed {
                    Text(bound: "Lewą połowę rozłożył InkJoy, prawą nasz serwer. Wybierz niżej, w „Barwach”, i wróć do dzieła.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkSoft)
                } else if view.currentWhat != "chart", view.currentWhat != "trial" {
                    Text(bound: view.isPushed
                        ? "Serwer przygotowuje pierwsze dzieło i zaraz je wyśle."
                        : "Pierwsze dzieło pojawi się, gdy ramka zapyta serwer o obraz.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.inkSoft)
                }
            }
            if !model.isGuest {
                HStack {
                    Spacer(minLength: 0)
                    // (Its chart of inks on it or waiting: they are being
                    // measured, from his Mac, and nothing is sent meanwhile.)
                    if view.currentWhat != "chart", view.waitingWhat != "chart",
                       !view.upcoming.isEmpty || view.current != nil {
                        if let item = view.current {
                            ExtraCropButton(frame: view, item: item, title: "Kadruj")
                                .buttonStyle(ActionButtonStyle(wide: false, compact: true))
                        }
                        Button("Następne dzieło", systemImage: "forward.end") {
                            Task { await model.nextOnExtraFrame(view) }
                        }
                        .buttonStyle(ActionButtonStyle(wide: false, compact: true))
                    }
                }
            }
        }
    }

    private func remove(_ view: ExtraFrameView) -> some View {
        Button("Usuń ramkę", systemImage: "trash", role: .destructive) { confirmingRemove = true }
            .buttonStyle(SecondaryButtonStyle())
            .confirmationDialog(
                "Usunąć ramkę „\(model.frameName(view))”?", isPresented: $confirmingRemove, titleVisibility: .visible
            ) {
                Button("Usuń ramkę", role: .destructive) {
                    Task {
                        if await model.removeExtraFrame(view.id) { dismiss() }
                    }
                }
                Button("Anuluj", role: .cancel) {}
            } message: {
                Text(bound: view.isPushed ? "Serwer zapomni jej ustawienia i kolejkę. Na ramce zostanie ostatni obraz, a w aplikacji InkJoy nic się nie zmieni." : "Serwer zapomni jej ustawienia, kolejkę i zmierzone farby. Sama ramka zostanie z ostatnim obrazem, a przy kolejnych pobudkach pokaże błąd pobierania i będzie próbować coraz rzadziej, dopóki nie dostanie nowego adresu.")
            }
    }
}

/// A frame's inks as round samples, overlapping a little.
struct FrameInkDots: View {
    let inks: [InkSwatch]
    var size: CGFloat = 18

    var body: some View {
        HStack(spacing: -3) {
            ForEach(inks, id: \.name) { ink in
                Circle()
                    .fill(Self.color(ink))
                    .overlay(Circle().strokeBorder(Theme.card, lineWidth: 1.5))
                    .frame(width: size, height: size)
            }
        }
        .frame(height: 24, alignment: .leading)
        .accessibilityHidden(true)
    }

    static func color(_ ink: InkSwatch) -> Color {
        guard ink.rgb.count == 3 else { return Theme.mat }
        return Color(red: Double(ink.rgb[0]) / 255, green: Double(ink.rgb[1]) / 255, blue: Double(ink.rgb[2]) / 255)
    }
}

extension String {
    /// "jutro, 07:00" as a tile's headline: "Jutro, 07:00".
    var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
