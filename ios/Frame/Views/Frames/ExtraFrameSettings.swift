import SwiftUI

/// "Harmonogram" of a further frame: what it plays, when its picture
/// changes and whether it wakes in between. Such a frame sleeps with its
/// Wi-Fi off between its wakes, as the main frame does in "Oszczędny".
struct ExtraScheduleSection: View {
    @Environment(AppModel.self) private var model
    @Binding var frame: ExtraFrame
    /// The server sends it its pictures: no wakes and no button to set.
    var pushed = false

    private let everyDays: [(Int, String)] = [
        (1, "codziennie"), (2, "co 2 dni"), (3, "co 3 dni"), (7, "co tydzień"),
    ]
    private let checks: [(Int, String)] = [
        (0, "brak"), (1, "co godzinę"), (2, "co 2 godziny"), (3, "co 3 godziny"), (4, "co 4 godziny"),
        (6, "co 6 godzin"), (12, "co 12 godzin"),
    ]
    private let maxTimes = 12

    /// What a further frame can play: every playlist but an album still
    /// kept on the phone alone is the server's to say; here all are offered.
    private var playlists: [PlaylistSummary] { model.playlists.filter { $0.ownWorks != true } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Harmonogram")
            Card {
                row("Gra") {
                    Picker("Gra", selection: $frame.playlistId) {
                        Text("Propozycje dnia").tag(Int?.none)
                        ForEach(playlists) { playlist in
                            Text(playlist.name).tag(Int?.some(playlist.id))
                        }
                    }
                    .labelsHidden()
                }
                if frame.playlistId == nil {
                    caption("Te same propozycje co na ramce głównej, w innej kolejności.")
                }
                Divider()
                row("Zmiana") {
                    Picker("Zmiana", selection: $frame.changeEveryDays) {
                        ForEach(everyDays, id: \.0) { days, label in Text(label).tag(days) }
                    }
                    .labelsHidden()
                }
                Divider()
                times
                Divider()
                if pushed {
                    TogglePill(title: "Losowo", systemImage: "shuffle", isOn: $frame.shuffle)
                    caption("Obrazy wysyła nasz serwer. Jeśli w aplikacji InkJoy działa na tej ramce pokaz albo harmonogram, wyłącz go, bo będzie je zastępował.")
                } else {
                    wakes
                }
            }
            .tint(Theme.ink)
        }
    }

    @ViewBuilder private var wakes: some View {
        row("Dodatkowe pobudki") {
            Picker("Dodatkowe pobudki", selection: $frame.checkEveryHours) {
                ForEach(checks, id: \.0) { hours, label in Text(label).tag(hours) }
            }
            .labelsHidden()
        }
        caption(
            frame.checkEveryHours == 0
                ? "Ramka budzi się tylko na zmianę obrazu. To, co wyślesz z aplikacji, pokaże wtedy albo po naciśnięciu przycisku z tyłu."
                : "Między zmianami ramka sprawdza, czy coś jej wysłano. Każda pobudka zużywa baterie, także gdy obraz się nie zmienia."
        )
        Divider()
        HStack(spacing: 10) {
            TogglePill(title: "Losowo", systemImage: "shuffle", isOn: $frame.shuffle)
            TogglePill(title: "Przycisk", systemImage: "forward.end", isOn: $frame.buttonNext)
        }
        caption(
            frame.buttonNext
                ? "Przycisk z tyłu ramki pokazuje następne dzieło z kolejki."
                : "Przycisk z tyłu tylko budzi ramkę: pokaże to, co czeka, albo zostawi obraz."
        )
    }

    private var times: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(bound: frame.changeTimes.count > 1 ? "Godziny zmiany obrazu" : "Godzina zmiany obrazu")
                    .foregroundStyle(Theme.ink)
                Spacer()
                if frame.changeTimes.count < maxTimes {
                    Button {
                        frame.changeTimes = ScheduleSection.sorted(
                            frame.changeTimes + [ScheduleSection.nextFreeTime(after: frame.changeTimes)]
                        )
                    } label: {
                        Image(systemName: "plus")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(Theme.paper)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Theme.ink))
                    }
                    .buttonStyle(PressableStyle())
                    .accessibilityLabel("Dodaj godzinę")
                }
            }
            FlowLayout(spacing: 8) {
                ForEach(frame.changeTimes.indices, id: \.self) { index in
                    ChangeTimeChip(
                        label: frame.changeTimes[index],
                        time: time(at: index),
                        remove: frame.changeTimes.count > 1 ? { remove(at: index) } : nil
                    )
                }
            }
        }
    }

    private func remove(at index: Int) {
        guard frame.changeTimes.count > 1, frame.changeTimes.indices.contains(index) else { return }
        frame.changeTimes.remove(at: index)
    }

    private func time(at index: Int) -> Binding<Date> {
        Binding(
            get: {
                let text = frame.changeTimes.indices.contains(index) ? frame.changeTimes[index] : "07:00"
                let parts = text.split(separator: ":").compactMap { Int($0) }
                return Calendar.current.date(
                    bySettingHour: parts.first ?? 0, minute: parts.dropFirst().first ?? 0, second: 0, of: .now
                ) ?? .now
            },
            set: { date in
                // Sorted by the server on save, so the one being set does
                // not jump away under the finger.
                guard frame.changeTimes.indices.contains(index) else { return }
                let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
                frame.changeTimes[index] = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            }
        )
    }

    private func row<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack {
            Text(bound: title).foregroundStyle(Theme.ink).fixedSize()
            Spacer(minLength: 12)
            // The whole rest of the row, not half of it beside the Spacer.
            content().layoutPriority(1)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(bound: text).font(.caption).foregroundStyle(Theme.inkSoft)
    }
}

/// "Prezentacja" of a further frame: how it hangs and how works and
/// photographs lie on it, chosen as on the main frame (Mateusz
/// 2026-12-26: "opcje wyświetlania jak przy ramce Samsung").
struct ExtraPresentationSection: View {
    @Binding var frame: ExtraFrame
    /// The panel's short side in millimetres (`ExtraFrameView.shortMm`).
    let shortMm: Double
    /// The server knows "Opis" here (`ExtraFrameView.describes`).
    let describes: Bool
    var pushed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Prezentacja")
            Card {
                Text("Orientacja").foregroundStyle(Theme.ink)
                Picker("Orientacja", selection: $frame.upright) {
                    Text("Pozioma").tag(false)
                    Text("Pionowa").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle(isOn: $frame.flipped) {
                    Text(bound: "Obróć obraz o 180°").foregroundStyle(Theme.ink)
                }
                caption(pushed
                    ? "Włącz, gdy obraz na ramce stoi do góry nogami."
                    : "Ramka sama odwraca obraz, gdy wisi do góry nogami. Włącz tylko wtedy, gdy mimo to obraz jest odwrócony.")
                Divider()
                Text("Dzieła").foregroundStyle(Theme.ink)
                fits($frame.art, describes ? ["fit", "fill", "description"] : ["fit", "fill"])
                caption(Self.fitNote(frame.art.fit))
                if frame.art.fit != "fill" {
                    HStack(spacing: 0) {
                        ForEach(MatSwatch.names, id: \.self) { name in
                            MatSwatch(name: name, selected: frame.art.mat == name) { frame.art.mat = name }
                        }
                    }
                    .padding(.top, 2)
                    // "Opis" has one margin of its own, as on the main frame.
                    if frame.art.fit != "description" { margin($frame.art.margin) }
                }
                Divider()
                Text("Zdjęcia").foregroundStyle(Theme.ink)
                fits($frame.photo, ["fit", "fill"])
                if frame.photo.fit != "fill" {
                    HStack(spacing: 0) {
                        ForEach(MatSwatch.names, id: \.self) { name in
                            MatSwatch(name: name, selected: frame.photo.mat == name) { frame.photo.mat = name }
                        }
                    }
                    .padding(.top, 2)
                    margin($frame.photo.margin)
                }
            }
            .tint(Theme.ink)
        }
    }

    /// The main frame's miniatures. "auto", which they do not have, stays
    /// on a frame it was chosen for until another is.
    private func fits(_ show: Binding<ExtraShow>, _ options: [String]) -> some View {
        HStack(spacing: 8) {
            ForEach(options, id: \.self) { fit in
                FitOption(
                    title: FrameFit.name(fit), fit: fit, mat: MatSwatch.color(show.wrappedValue.mat),
                    darkMat: MatSwatch.isDark(show.wrappedValue.mat), closeUps: false,
                    selected: show.wrappedValue.fit == fit
                ) {
                    show.wrappedValue.fit = fit
                }
            }
        }
    }

    static func fitNote(_ fit: String) -> String {
        switch fit {
        case "fill": "Dzieło wypełnia całą ramkę; to, co się nie mieści, jest przycięte."
        case "description": "Całe dzieło, a obok lub pod nim tytuł, autor i opis."
        case "auto": "Dobierane samo: na całej ramce, gdy przycięcie jest niewielkie, inaczej w passe-partout."
        default: "Całe dzieło w passe-partout."
        }
    }

    /// The board's width as a share of the frame's short side, said in
    /// millimetres of this frame.
    private func margin(_ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(bound: "Szerokość passe-partout").font(.subheadline).foregroundStyle(Theme.ink)
                Spacer()
                Text("\(Int((value.wrappedValue * shortMm).rounded())) mm")
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkSoft)
            }
            Slider(value: value, in: 0 ... 0.2, step: 0.01) {
                Text("Szerokość passe-partout")
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(bound: text).font(.caption).foregroundStyle(Theme.inkSoft)
    }
}

/// "Barwy" of a further frame: its pictures tuned by eye.
struct ExtraLookSection: View {
    @Environment(AppModel.self) private var model
    @Binding var frame: ExtraFrame
    /// The frame as it stands: an InkJoy's dots are its maker's cloud's or ours.
    let view: ExtraFrameView

    /// The sliders are of our own dither alone.
    private var tuned: Bool { !view.isPushed || frame.dots == true }
    private var compared: Bool { view.currentWhat == "trial" || view.waitingWhat == "trial" }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(title: "Barwy", subtitle: "Jak serwer przygotowuje obraz dla tej ramki")
            Card {
                if view.isPushed { dots }
                if tuned {
                    if view.isPushed { Divider() }
                    slider("Jasność", $frame.look.lightness)
                    slider("Kontrast", $frame.look.contrast)
                    slider("Nasycenie", $frame.look.saturation)
                    if !frame.look.isPlain {
                        Button("Przywróć ustawienia domyślne") { frame.look = InkLook() }
                            .font(.subheadline)
                            .foregroundStyle(Theme.ink)
                    }
                }
                Text(bound: view.isPushed ? "Po „Zapisz” serwer od razu wyśle obraz po nowemu." : "Po „Zapisz” ramka pokaże obraz po nowemu przy najbliższej pobudce albo po naciśnięciu przycisku z tyłu.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
            .tint(Theme.ink)
        }
    }

    /// Whose dots its pictures are made of, and both on the frame itself.
    @ViewBuilder private var dots: some View {
        Text(bound: "Przygotowanie obrazu").foregroundStyle(Theme.ink)
        Picker("Przygotowanie obrazu", selection: Binding(
            get: { frame.dots == true }, set: { frame.dots = $0 }
        )) {
            Text(bound: compared ? "Lewa: InkJoy" : "InkJoy").tag(false)
            Text(bound: compared ? "Prawa: Frame" : "Frame").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        Text(bound: "Każdy obraz trzeba zamienić na kropki sześciu farb. InkJoy robi to po swojemu, Frame tak jak dla innych ramek i wtedy barwy można dostroić suwakami.")
            .font(.caption)
            .foregroundStyle(Theme.inkSoft)
        Button(compared ? "Wróć do dzieła" : "Porównaj na ramce", systemImage: compared ? "arrow.uturn.backward" : "square.split.2x1") {
            Task { await model.compareDots(view, on: !compared) }
        }
        .buttonStyle(ActionButtonStyle(wide: false, compact: true))
        .disabled(!compared && view.current == nil)
        Text(bound: compared
            ? "Popatrz na ramkę z odległości, z jakiej zwykle na nią patrzysz, wybierz wyżej lepszą połowę i zapisz."
            : "Ramka pokaże to samo dzieło w dwóch połowach: lewą przygotuje InkJoy, prawą Frame. InkJoy przyjmuje około 50 obrazów na dobę, porównanie to jeden z nich.")
            .font(.caption)
            .foregroundStyle(Theme.inkSoft)
    }

    private func slider(_ title: String, _ value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(bound: title).foregroundStyle(Theme.ink)
                Spacer()
                Text(Self.signed(value.wrappedValue))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(Theme.inkSoft)
            }
            Slider(value: value, in: -1 ... 1, step: 0.1) { Text(title) }
        }
    }

    static func signed(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded())
        if tenths == 0 { return "0" }
        return "\(tenths > 0 ? "+" : "−")\(abs(tenths))"
    }
}

/// The address the frame asks for its picture: to be typed into the
/// frame's own settings once ("Download URL" of its offline firmware).
struct ExtraAddressSection: View {
    @Environment(AppModel.self) private var model
    let view: ExtraFrameView

    var body: some View {
        if !view.url.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                SectionHeader(title: "Adres dla ramki", subtitle: "Wpisujesz go w ramce raz, przy jej przygotowaniu")
                Card {
                    Text(view.url)
                        .font(.footnote.monospaced())
                        .foregroundStyle(Theme.ink)
                        .textSelection(.enabled)
                    Button("Kopiuj adres", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = view.url
                        model.notices.done("Skopiowano adres")
                    }
                    .buttonStyle(ActionButtonStyle(wide: false, compact: true))
                    Text(bound: "W ustawieniach ramki (firmware offline) wklej go w pole „Download-URL”. Pola „Settings-JSON-URL” nie wypełniaj. Nie klikaj „Prüfen” obok adresu: strona producenta może go wtedy wysłać do obcego serwera. Adres jest tajny: kto go zna, zobaczy obraz tej ramki.")
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                    if view.url.count > 128 {
                        NoticeRow(
                            icon: "exclamationmark.triangle", color: Theme.warn,
                            text: "Adres ma ponad 128 znaków i ramka go nie przyjmie. Ustaw krótszy adres serwera w Konfiguracji."
                        )
                    }
                }
            }
        }
    }
}
