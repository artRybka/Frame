import SwiftUI

/// Konfiguracja → Kolejne ramki: the frames beside the main one, and "Dodaj ramkę" (Mateusz 2026-12-20: "dodaj opcję
/// dodawania kolejnych takich ramek").
struct ExtraFramesSection: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var upright = false
    @State private var kind = ExtraFrameKind.openPaper
    /// Which of the account's InkJoys is added.
    @State private var device: String?
    /// The name put in the field for him, his to change.
    @State private var offered: String?
    @State private var adding = false
    @FocusState private var typing: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var devices: [InkjoyDevice] { model.inkjoyDevices.filter(\.canBeAdded) }
    private var chosen: InkjoyDevice? { devices.first { $0.id == device } ?? devices.first }
    private var signedIn: Bool { model.inkjoyAccount?.email != nil && model.inkjoyAccount?.refused != true }
    /// Everything but the name is there to add the frame.
    private var ready: Bool { kind != .inkJoy || (signedIn && chosen != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionHeader(
                title: "Kolejne ramki",
                subtitle: "Obok ramki głównej, każda z własną kolejką i harmonogramem"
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
                HStack {
                    Text("Model").foregroundStyle(Theme.ink)
                    Spacer()
                    // (A server before InkJoy says nothing of its account.)
                    if model.inkjoyAccount != nil {
                        Picker("Model", selection: $kind) {
                            ForEach(ExtraFrameKind.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        // On one line: beside the Spacer it was given half the row.
                        .fixedSize()
                    } else {
                        Text(bound: ExtraFrameKind.openPaper.title).foregroundStyle(Theme.inkSoft)
                    }
                }
                if kind == .inkJoy {
                    Divider()
                    InkjoyAccountRow()
                    if signedIn { deviceRow }
                    Divider()
                }
                TextField("Nazwa, np. Kuchnia", text: $name)
                    .textInputAutocapitalization(.sentences)
                    .focused($typing)
                    .submitLabel(.done)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Theme.mat.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Picker("Orientacja", selection: $upright) {
                    Text("Pozioma").tag(false)
                    Text("Pionowa").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Button(adding ? "Dodaję…" : "Dodaj ramkę") { add() }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(trimmed.isEmpty || adding || !ready)
                    .opacity(trimmed.isEmpty || !ready ? 0.45 : 1)
                Text(bound: kind == .inkJoy ? "Nasz serwer będzie wysyłał obrazy na ramkę przez chmurę InkJoy, także Twoje zdjęcia, jeśli je na niej pokażesz. Aplikacja InkJoy działa dalej. Ramka główna też działa bez zmian." : "Ramka dostanie własny adres, kolejkę i harmonogram. Na karcie Ramka pojawi się jej blok, a na jej stronie adres do wpisania w ramce. Ramka główna działa dalej bez zmian.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
            .tint(Theme.ink)
        }
        .task {
            await model.loadExtraFrames()
            await model.loadInkjoy()
        }
        .onChange(of: chosen, initial: true) { _, new in
            // As it hangs by InkJoy's own app.
            if kind == .inkJoy, let new { take(new) }
        }
        .onChange(of: kind) { _, new in
            if new == .inkJoy, let chosen { take(chosen) }
        }
    }

    /// The account's frame as InkJoy's own app has it: its name too, unless he has typed one.
    private func take(_ new: InkjoyDevice) {
        upright = new.upright
        if trimmed.isEmpty || name == offered { name = new.name }
        offered = new.name
    }

    @ViewBuilder private var deviceRow: some View {
        if devices.isEmpty {
            Text(bound: model.inkjoyDevices.isEmpty
                ? "Na tym koncie nie ma jeszcze ramki. Dodaj ją najpierw w aplikacji InkJoy."
                : "Wszystkie ramki 13,3″ z tego konta są już dodane.")
                .font(.caption)
                .foregroundStyle(Theme.inkSoft)
        } else {
            HStack {
                Text(bound: "Ramka na koncie").foregroundStyle(Theme.ink)
                Spacer()
                if devices.count == 1, let only = devices.first {
                    Text(bound: only.name).foregroundStyle(Theme.inkSoft)
                } else {
                    Picker("Ramka na koncie", selection: Binding(
                        get: { chosen?.id ?? "" }, set: { device = $0 }
                    )) {
                        ForEach(devices) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                }
            }
        }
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
        guard !new.isEmpty, ready else { return }
        var asked = NewExtraFrame(name: new, kind: kind.rawValue, upright: upright)
        if kind == .inkJoy, let chosen {
            asked.deviceId = chosen.id
            // Turned by its owner's choice here, it hangs as we do not know.
            if chosen.upright == upright { asked.flipped = chosen.flipped }
        }
        adding = true
        typing = false
        Task {
            if let view = await model.addExtraFrame(asked) {
                name = ""
                model.notices.done(
                    "Dodano ramkę „\(new)”",
                    view.isPushed ? "Pierwsze dzieło pojawi się na niej za kilka minut." : "Jej adres jest na jej stronie, w „Adres dla ramki”."
                )
                await model.loadInkjoy()
            }
            adding = false
        }
    }
}

/// His account at InkJoy: its e-mail and password, checked by the server
/// with a login before they are kept there (Konfiguracja is where every
/// key and password is entered), or whose it is and "Usuń konto".
struct InkjoyAccountRow: View {
    @Environment(AppModel.self) private var model
    @State private var email = ""
    @State private var password = ""
    @State private var saving = false
    @State private var confirming = false

    private var trimmed: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var ready: Bool { !trimmed.isEmpty && !password.isEmpty && !saving }

    private func save() {
        guard ready else { return }
        saving = true
        Task {
            if await model.saveInkjoy(email: trimmed, password: password) { password = "" }
            saving = false
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let kept = model.inkjoyAccount?.email, model.inkjoyAccount?.refused != true {
                HStack {
                    Text(bound: "Konto InkJoy").foregroundStyle(Theme.ink)
                    Spacer(minLength: 12)
                    Label(kept, systemImage: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Theme.good)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Button("Usuń konto", role: .destructive) { confirming = true }
                    .font(.subheadline)
                    .confirmationDialog("Usunąć konto InkJoy z serwera?", isPresented: $confirming, titleVisibility: .visible) {
                        Button("Usuń konto", role: .destructive) { Task { await model.forgetInkjoy() } }
                        Button("Anuluj", role: .cancel) {}
                    } message: {
                        Text(bound: "Serwer przestanie wysyłać obrazy na ramki InkJoy. Samo konto i ramki zostają bez zmian.")
                    }
            } else {
                Text(bound: "Konto InkJoy").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                if model.inkjoyAccount?.refused == true {
                    Text(bound: "InkJoy nie przyjmuje już zapisanego hasła. Wpisz je jeszcze raz.")
                        .font(.caption)
                        .foregroundStyle(Theme.bad)
                }
                TextField("adres e-mail", text: $email)
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Divider()
                SecureField("hasło", text: $password)
                    .textContentType(.password)
                    // The keyboard lies over the button below: its own key saves too.
                    .submitLabel(.go)
                    .onSubmit(save)
                Button(action: save) {
                    HStack {
                        Text(bound: "Zapisz i sprawdź").labelButtonType()
                        if saving { ProgressView() }
                    }
                }
                .buttonStyle(ActionButtonStyle(wide: false, compact: true))
                .disabled(!ready)
                .opacity(ready || saving ? 1 : 0.45)
                Text(bound: "To samo konto co w aplikacji InkJoy. Zostaje na Twoim serwerze, aplikacja nigdy nie pokaże hasła.")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .onAppear { if email.isEmpty { email = model.inkjoyAccount?.email ?? "" } }
    }
}

extension String {
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
