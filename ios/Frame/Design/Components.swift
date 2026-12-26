import SwiftUI

/// Small-caps label above titles, like a museum wall text.
/// Small stars after a title whose text Claude wrote (the study's
/// sections; Mateusz 2026-11-03: in place of a note at the end).
struct AiMark: View {
    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.inkSoft.opacity(0.8))
            .accessibilityLabel(Text("napisał Claude"))
    }
}

struct Eyebrow: View {
    let text: String
    var color: Color = Theme.inkSoft

    init(_ text: String, color: Color = Theme.inkSoft) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(bound: text.uppercased())
            .font(.system(size: 11, weight: .semibold))
            .tracking(1.4)
            .foregroundStyle(color)
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(bound: title)
                .font(.serif(22, weight: .semibold))
                .foregroundStyle(Theme.ink)
            if let subtitle {
                Text(bound: subtitle)
                    .font(.subheadline)
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The white moulding around the screen, as a share of the screen's shorter
/// side, so a frame keeps its proportions at any size: the preview on Teraz,
/// the card or the study and the large one in Kadr flying out of it are the
/// same frame (Mateusz 2026-11-07: a fixed width jumped as Kadr opened and
/// closed). About the EM32DX's own (~14 mm around a 398 mm tall screen).
enum Moulding {
    static let share: CGFloat = 1.0 / 30

    /// The whole frame's shape, the moulding included, for a screen of `aspect`.
    static func frameAspect(_ aspect: CGFloat) -> CGFloat {
        let screen = aspect >= 1 ? CGSize(width: aspect, height: 1) : CGSize(width: 1, height: 1 / aspect)
        return (screen.width + 2 * share) / (screen.height + 2 * share)
    }

    /// The moulding's width on a frame of `size` (the moulding included).
    static func width(frame size: CGSize) -> CGFloat {
        max(min(size.width, size.height), 0) * share / (1 + 2 * share)
    }

    /// A frame's height at `width`, the moulding included.
    static func height(width: CGFloat, aspect: CGFloat) -> CGFloat {
        width / frameAspect(aspect)
    }

    /// The frame (moulding included) as large as fits in `space`.
    static func fitted(_ aspect: CGFloat, in space: CGSize) -> CGSize {
        let shape = frameAspect(aspect)
        guard space.width > 0, space.height > 0 else { return .zero }
        return space.width / space.height > shape
            ? CGSize(width: space.height * shape, height: space.height)
            : CGSize(width: space.width, height: space.width / shape)
    }
}

/// A picture in a real-looking frame: white moulding, as the real frame,
/// in proportion to its size (`Moulding`).
/// `inner` is laid over the picture (e.g. the crop windows on "Teraz").
struct FramedArtwork<Inner: View>: View {
    let ref: ImageRef?
    var aspectRatio: CGFloat = 16.0 / 9.0
    var placeholder: Color = Theme.mat
    /// Off when the frame is turned: the caller casts it, so it keeps falling down.
    var shadow = true
    /// A new picture fades in over the one before (`ArtImage.crossfade`).
    var crossfade = false
    @ViewBuilder var inner: Inner

    var body: some View {
        // The screen's shape is the frame's own, whatever the picture's: one
        // made for the other orientation (the panel still shows it after
        // Orientacja changed) sits in it with the mat around, instead of
        // giving the frame its own shape and shrinking it.
        Color.clear
            .aspectRatio(Moulding.frameAspect(aspectRatio), contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    screen
                        .padding(Moulding.width(frame: geo.size))
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .background(
                LinearGradient(
                    colors: [Theme.moulding, Theme.moulding.opacity(0.94)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .overlay(RoundedRectangle(cornerRadius: 2).strokeBorder(Theme.mouldingEdge, lineWidth: 0.5))
            .frameShadow(shadow)
    }

    private var screen: some View {
        Color.clear
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay {
                if let ref {
                    ArtImage(
                        ref: ref, placeholder: placeholder, maxPixel: 1600, contentMode: .fit, priority: .high,
                        crossfade: crossfade
                    )
                } else {
                    Rectangle().fill(placeholder.gradient)
                }
            }
            .overlay { inner }
            .background(Theme.matWhite)
            .overlay { ScreenEdge().allowsHitTesting(false) }
    }
}

extension View {
    /// The shadow a frame casts on the wall.
    func frameShadow(_ on: Bool = true) -> some View {
        shadow(color: .black.opacity(on ? 0.22 : 0), radius: 18, x: 0, y: 14)
            .shadow(color: .black.opacity(on ? 0.12 : 0), radius: 2, x: 0, y: 1)
    }
}

/// Where the screen meets the moulding: a short shadow, darkest right at the
/// edge, and a fine line, so a light picture or a white passe-partout does
/// not run into the white frame.
private struct ScreenEdge: View {
    var body: some View {
        ZStack {
            // Centred on the edge, so it is darkest there and fades within ~3 pt.
            Rectangle()
                .stroke(Color.black.opacity(0.3), lineWidth: 3)
                .blur(radius: 1.5)
            Rectangle()
                .strokeBorder(Color.black.opacity(0.16), lineWidth: 0.75)
        }
        .clipped()
    }
}

extension FramedArtwork where Inner == EmptyView {
    init(ref: ImageRef?, aspectRatio: CGFloat = 16.0 / 9.0, placeholder: Color = Theme.mat, shadow: Bool = true) {
        self.init(ref: ref, aspectRatio: aspectRatio, placeholder: placeholder, shadow: shadow) {
            EmptyView()
        }
    }
}

private struct ArtCardAspectsKey: EnvironmentKey {
    static let defaultValue: ClosedRange<Double> = 0.45...2.2
}

extension EnvironmentValues {
    /// The proportions an `ArtCard` shows; a work outside them is cropped
    /// around its subject.
    var artCardAspects: ClosedRange<Double> {
        get { self[ArtCardAspectsKey.self] }
        set { self[ArtCardAspectsKey.self] = newValue }
    }
}

/// Grid tile: the picture, title and artist.
struct ArtCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.artCardAspects) private var aspects
    let item: ItemSummary
    var showsCaption = true
    /// Where the picture comes from; the server's thumbnail by default.
    var ref: ImageRef?
    /// The heart in the corner of a favourite; off where a `TileHeart`
    /// takes its place.
    var showsFavorite = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The box keeps the card's proportions; the picture fills it and
            // is cropped, so a panorama can't spill over the next column.
            Color.clear
                .aspectRatio(aspects.clamp(item.aspectRatio), contentMode: .fit)
                .overlay {
                    ArtImage(
                        ref: ref ?? .thumb(item.id),
                        fallback: ref.flatMap { $0 == .thumb(item.id) ? nil : ImageRef.thumb(item.id) },
                        placeholder: item.placeholderColor,
                        maxPixel: 700,
                        // Only a work the box crops: the rest show whole.
                        subjectFocus: aspects.clamp(item.aspectRatio) != item.aspectRatio
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if showsFavorite, model.liked(item) {
                        HeartMark(on: true)
                            .padding(7)
                            .accessibilityLabel("W ulubionych")
                    }
                }
                .shadow(color: .black.opacity(0.14), radius: 8, x: 0, y: 5)
            if showsCaption {
                VStack(alignment: .leading, spacing: 2) {
                    // "Pod lupą": a small magnifier right after the title, in
                    // the caption's soft ink, not a mark on the picture.
                    title
                        .lineLimit(2)
                        // A long title gives way in the middle, not at its
                        // end: the marks after it stay in sight.
                        .truncationMode(marked ? .middle : .tail)
                    Text(bound: Self.byline(item))
                        .font(.caption)
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                }
            }
        }
        // The card opened from here shows this much while it loads.
        .onAppear {
            ItemPeeks.remember(item, thumb: ref ?? .thumb(item.id))
            // Another copy since the thumbnail was kept: had anew.
            if let picture = shown.pictureVersion { model.pictureSeen(item.id, copy: picture) }
        }
    }

    /// The work with the marks its card has had since this list was loaded.
    private var shown: ItemSummary { model.asOnCard(item) }

    /// A mark follows the title (`title`).
    private var marked: Bool { Self.hasMarks(shown) }

    private var title: Text {
        Self.markedTitle(shown, title: item.shownTitle.isEmpty ? "Bez tytułu" : item.shownTitle, weight: .medium)
    }

    /// Whether a mark follows `item`'s title (`markedTitle`).
    static func hasMarks(_ item: ItemSummary, zoom: Bool = true) -> Bool {
        (zoom && item.zoom == true) || item.restored == true || (item.lowSide ?? 0) > 0 || item.isCropped
            || item.isCleaned
    }

    /// The title, and after it, wrapping with the last word: the crop's
    /// corners for a work cut out of its photograph, for a "Pod lupą" work
    /// a magnifier, for a picture small for the frame its pixels' stairs
    /// (`LowRes`), the restorer's sparkles, the mark of colours corrected
    /// (`CleanedMark`). Every tile with a work's title
    /// shows them so: the playlists', Szukaj's, Odkrywaj's (Mateusz
    /// 2026-11-15: "Na listach w Odkrywaj brakuje znaczników").
    /// `zoom: false` where every tile is "Pod lupą".
    static func markedTitle(
        _ item: ItemSummary, title shown: String, weight: Font.Weight, zoom: Bool = true
    ) -> Text {
        let font = Font.serif(15, weight: weight)
        var text = Text(bound: shown).font(font).foregroundStyle(Theme.ink)
        var label = shown
        // Cut out of the museum's photograph: where the year stands on the
        // card, here the first mark (Mateusz 2026-11-14).
        if item.isCropped {
            text = text
                + Text("\u{00A0}").font(font)
                + Text(Cropped.image)
                    .foregroundStyle(Theme.inkSoft)
            label += ", \(Cropped.spoken)"
        }
        // A photo painted after a work ("Namaluj"): the palette, as the
        // crop's and the cleaning's, what was done to the picture.
        if item.isPainted {
            text = text
                + Text("\u{00A0}").font(font)
                + Text(PaintedMark.image)
                    .foregroundStyle(Theme.inkSoft)
            label += ", \(PaintedMark.spoken)"
        }
        // Shown with its colours corrected ("Korekta barw"): the next mark,
        // with the crop's what was done to the picture.
        if item.isCleaned {
            text = text
                + Text("\u{00A0}").font(font)
                + Text(CleanedMark.image)
                    .foregroundStyle(Theme.inkSoft)
            label += ", \(CleanedMark.spoken)"
        }
        if zoom, item.zoom == true {
            text = text
                + Text("\u{00A0}").font(font)
                + Text(Image(systemName: TitleYear.zoomSymbol))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.inkSoft)
            label += ", można mocno przybliżyć"
        }
        if item.restored == true {
            // Restaurator Pro's in gold (Mateusz 2026-11-26); on a tile it
            // stands still, at the title on the card it glints with the turn.
            let pro = item.restoredPro == true
            text = text
                + Text("\u{00A0}").font(font)
                + Text(Image(systemName: LowRes.restoredSymbol))
                    .font(.system(size: 11.5, weight: pro ? .semibold : .medium))
                    .foregroundStyle(pro ? ProGold.rest : LowRes.tint)
            label += pro ? ", \(LowRes.proSpoken)" : ", odnowione restauracją dzieła"
        } else if let side = item.lowSide, side > 0 {
            text = text
                + Text("\u{00A0}").font(font)
                + Text(LowRes.image)
                    .foregroundStyle(LowRes.tint)
            label += ", \(LowRes.spoken(side))"
        }
        guard label != shown else { return text }
        return text.accessibilityLabel(Text(label))
    }

    /// The line under the title: a photo's day and town, a work's artist,
    /// else where the picture is from.
    static func byline(_ item: ItemSummary) -> String {
        if item.kind == .photo, let line = item.subtitle, !line.isEmpty { return line }
        return item.artist.isEmpty ? Names.source(item.source) : Names.artist(item.artist)
    }
}

/// The glass drop with a symbol on the "Ukryte" cover: the one mark that
/// stays glass (Mateusz 2026-11-10: glass suits a misted cover, not a
/// picture's corner).
struct GlassBadge: View {
    let systemImage: String
    /// The symbol in gold glinting with the phone's turn ("Restaurator",
    /// Mateusz 2026-11-29: „iskierki … złote, mieniące”).
    var gold = false

    var body: some View {
        Group {
            if gold {
                GoldGlint(systemImage: systemImage)
            } else {
                Image(systemName: systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.inkSoft)
            }
        }
        .frame(width: 30, height: 30)
        .glassEffect(.regular, in: .circle)
    }
}

/// A symbol in Restaurator Pro's gold that glints as the phone turns, as
/// the sparkles after a restored work's title do (`ProGold.colour`, `Tilt`;
/// Mateusz 2026-11-29 07:36 UTC: „pod wpływem żyroskopu (tak jak przy
/// tytułach) a nie jako animacja”). Still with Reduce Motion: the gold alone.
struct GoldGlint: View {
    let systemImage: String
    var font: Font = .footnote.weight(.semibold)
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Image(systemName: systemImage)
            .font(font)
            .foregroundStyle(ProGold.colour(still ? nil : Tilt.shared, dark: scheme == .dark))
            .followsTilt()
    }
}

/// Marks on thumbnails and tiles, kept in order (Mateusz 2026-11-10, sheet
/// szklane-znaczki/szkic-2): on the picture only what the finger presses,
/// and only in the top right corner; what merely tells (the kind of a
/// collection, "Pod lupą", on the frame, in the queue) goes to the caption.
///
/// A heart without a circle: off, a heart of the system's own glass (Liquid
/// Glass in a heart's shape, its edge catching the light as iOS buttons
/// do; Mateusz 2026-11-10 12:13), the clear kind so the picture shows
/// through (12:40: "bardziej przezierne"); on, the same glass tinted red.
struct HeartMark: View {
    let on: Bool
    var size: CGFloat = 18
    /// Pressed (Szukaj): the glass answers the finger.
    var interactive = false

    var body: some View {
        Color.clear
            .frame(width: size + 4, height: size + 2)
            .glassEffect(glass, in: HeartShape())
            // The same glass in dark mode as in light (18:27).
            .environment(\.colorScheme, .light)
    }

    /// The same clear glass both ways; on, red laid under it (Mateusz
    /// 2026-11-10 17:18: "czerwony podłożony pod szkło clear"), a little
    /// see-through and the same red in both modes (18:27).
    private var glass: Glass {
        let glass: Glass = on ? .clear.tint(Self.red) : .clear
        return interactive ? glass.interactive() : glass
    }

    private static let red = Color(red: 0xD2 / 255, green: 0x46 / 255, blue: 0x3A / 255).opacity(0.81)
}

/// A heart drawn to fill its frame, for glass in its shape.
struct HeartShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height / 0.95
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        var path = Path()
        path.move(to: pt(0.5, 0.92))
        path.addCurve(to: pt(0.02, 0.31), control1: pt(0.22, 0.74), control2: pt(0.02, 0.55))
        path.addCurve(to: pt(0.28, 0.03), control1: pt(0.02, 0.14), control2: pt(0.14, 0.03))
        path.addCurve(to: pt(0.5, 0.17), control1: pt(0.38, 0.03), control2: pt(0.46, 0.09))
        path.addCurve(to: pt(0.72, 0.03), control1: pt(0.54, 0.09), control2: pt(0.62, 0.03))
        path.addCurve(to: pt(0.98, 0.31), control1: pt(0.86, 0.03), control2: pt(0.98, 0.14))
        path.addCurve(to: pt(0.5, 0.92), control1: pt(0.98, 0.55), control2: pt(0.78, 0.74))
        path.closeSubpath()
        return path
    }
}

/// A round mark pressed on a tile's top right corner: ink with a ring of
/// the page, as the tick on a chosen miniature in Prezentacja
/// (`miniatureChoice`), light in the dark. Remove (minus, cross) and the
/// editor's added tick; `light` is the editor's plus before it is added.
struct CornerMark: View {
    let systemImage: String
    var size: CGFloat = 22
    var light = false

    var body: some View {
        ZStack {
            Circle().fill(Theme.card)
            if light {
                Circle().strokeBorder(Theme.hairline, lineWidth: 0.75)
            } else {
                Circle().fill(Theme.ink).padding(2)
            }
            Image(systemName: systemImage)
                .font(.system(size: (size * 0.45).rounded(), weight: .bold))
                .foregroundStyle(light ? Theme.ink : Theme.card)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.22), radius: 3, y: 1.5)
    }

    /// How far a remove mark sits out over the corner, as the tick does.
    static let overhang: CGFloat = 6
}

/// The heart over a tile's top right corner, as `ArtCard` shows a
/// favourite's, but tapped: into Ulubione and out again. Put over the tile's
/// link, so the tap doesn't open the work.
/// A tile's heart to press, over the card's top right corner: in Odkrywaj,
/// its sets and playlists as in Szukaj (Mateusz 2026-11-10).
struct LikeHeart: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary

    var body: some View {
        let on = model.liked(item)
        TileHeart(favorite: on) {
            Task { await model.like(item, !on) }
        }
    }
}

struct TileHeart: View {
    let favorite: Bool
    let toggle: () -> Void
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            toggle()
        } label: {
            HeartMark(on: favorite, interactive: true)
                .animation(.snappy, value: favorite)
                .padding(7)
                // A finger's room (44 pt), the heart where the favourite's is.
                .padding([.leading, .bottom], 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        .accessibilityLabel(favorite ? "Usuń z ulubionych" : "Dodaj do ulubionych")
    }
}

/// "Dodaj do kolejki" in a picture's context menu: the next one on the frame.
struct QueueButton: View {
    @Environment(AppModel.self) private var model
    let itemID: String

    var body: some View {
        // A guest sends nothing to the frame.
        if !model.isGuest {
            Button("Dodaj do kolejki", systemImage: QueueButton.symbol) {
                Task { await model.queueNext(itemID: itemID) }
            }
        }
    }

    static let symbol = "text.line.first.and.arrowtriangle.forward"
}

/// "Pokaż na ramce" wherever a work is sent to a frame (a context menu,
/// the menu under "Pokaż na ramce" held; Mateusz 2026-12-20: "w różnych
/// miejscach aplikacji są odniesienia do pokazania dzieła na ramce. Jest tam
/// też menu kontekstowe"): the frames by their names, all alike (2026-12-26).
/// Nothing where there is one frame alone.
struct FramesMenu: View {
    @Environment(AppModel.self) private var model
    let itemID: String
    /// The frame whose own menu this is: it has its entry there already.
    var except: FrameTarget?

    static let symbol = "photo.on.rectangle"

    var body: some View {
        // A guest sends nothing to a frame.
        if !model.isGuest, !model.extraFrames.isEmpty {
            let targets = model.frameTargets.filter { $0 != except }
            if targets.count == 1, let target = targets.first {
                Button("Pokaż na ramce „\(model.frameName(target))”", systemImage: Self.symbol) {
                    Task { await model.show(itemID: itemID, on: target) }
                }
            } else {
                Menu(except == nil ? "Pokaż na ramce" : "Pokaż na innej ramce", systemImage: Self.symbol) {
                    FrameChoices(targets: targets) { target in await model.show(itemID: itemID, on: target) }
                }
            }
        }
    }

    /// The same for a UIKit menu ("Następne" on Ramka).
    @MainActor
    static func elements(itemID: String, except: FrameTarget, model: AppModel) -> [UIMenuElement] {
        guard !model.isGuest else { return [] }
        let targets = model.frameTargets.filter { $0 != except }
        let image = UIImage(systemName: symbol)
        if targets.count == 1, let target = targets.first {
            return [UIAction(title: "Pokaż na ramce „\(model.frameName(target))”", image: image) { _ in
                Task { await model.show(itemID: itemID, on: target) }
            }]
        }
        guard !targets.isEmpty else { return [] }
        let actions = targets.map { target in
            UIAction(title: model.frameName(target)) { _ in Task { await model.show(itemID: itemID, on: target) } }
        }
        return [UIMenu(title: "Pokaż na innej ramce", image: image, children: actions)]
    }
}

/// The frames by their names, one to be chosen in a menu.
struct FrameChoices: View {
    @Environment(AppModel.self) private var model
    let targets: [FrameTarget]
    let choose: (FrameTarget) async -> Void

    var body: some View {
        ForEach(targets) { target in
            Button(model.frameName(target)) { Task { await choose(target) } }
        }
    }
}

/// "Dodaj do kolejki" of a work in a menu: the frame's, or with several
/// a menu of whose.
struct QueueMenu: View {
    @Environment(AppModel.self) private var model
    let itemID: String

    var body: some View {
        if model.isGuest || model.extraFrames.isEmpty {
            QueueButton(itemID: itemID)
        } else {
            Menu("Dodaj do kolejki", systemImage: QueueButton.symbol) {
                FrameChoices(targets: model.frameTargets) { target in await model.queueNext(itemID: itemID, on: target) }
            }
        }
    }
}

/// The menu under "Pokaż na ramce" held: for how long (`times`, of the
/// frame the button sends to), and the other frames, each under its name.
/// With one frame the menu is the times alone.
struct FramesHoldMenu<Times: View>: View {
    @Environment(AppModel.self) private var model
    let itemID: String
    @ViewBuilder let times: Times

    var body: some View {
        if model.isGuest || model.extraFrames.isEmpty {
            times
        } else {
            Section(model.frameName(.main)) { times }
            ForEach(model.extraFrames) { frame in
                Section(model.frameName(frame)) {
                    Button(frame.isPushed ? "Pokaż teraz" : "Pokaż po obudzeniu", systemImage: FramesMenu.symbol) {
                        Task { await model.show(itemID: itemID, on: frame) }
                    }
                    Button("Dodaj do kolejki", systemImage: QueueButton.symbol) {
                        Task { await model.queueNext(itemID: itemID, on: .extra(frame.id)) }
                    }
                }
            }
        }
    }
}

/// `FramesMenu` under a hold of a button that sends a work to one frame
/// (`except`): the other frames. Nothing is added to the button where
/// there is one frame alone.
struct OtherFramesHold: ViewModifier {
    @Environment(AppModel.self) private var model
    let itemID: String?
    let except: FrameTarget

    func body(content: Content) -> some View {
        if let itemID, !model.isGuest, !model.extraFrames.isEmpty {
            content.contextMenu { FramesMenu(itemID: itemID, except: except) }
        } else {
            content
        }
    }
}

/// What holding a work's tile offers, in every grid of works (Mateusz
/// 2026-11-29: "W menu kontekstowym dodaj opcję dodania do ulubionych,
/// dodania do playlisty i szukania podobnych"): "Dodaj do kolejki", the
/// heart, "Dodaj do playlisty" (the sheet of the card's button, shown from
/// the root, `AppModel.playlistAsk`) and "Szukaj podobnych" (Szukaj's
/// "Podobne do", as the card's button). `queue: false` where the host says
/// something else about the queue (Teraz's "Usuń z kolejki").
struct WorkMenu: View {
    @Environment(AppModel.self) private var model
    let item: ItemSummary
    var queue = true

    var body: some View {
        if queue { QueueMenu(itemID: item.id) }
        FramesMenu(itemID: item.id)
        let on = model.liked(item)
        Button(
            on ? "Usuń z ulubionych" : "Dodaj do ulubionych",
            systemImage: on ? "heart.slash" : "heart"
        ) {
            Task { await model.like(item, !on) }
        }
        Button("Dodaj do playlisty", systemImage: "text.badge.plus") {
            model.playlistAsk = item.id
        }
        // Looks are made of museums' works and his own (`LooksLikeSection`).
        if item.kind == .artwork || item.isOwnWork {
            Button("Szukaj podobnych", systemImage: "eye") {
                model.searchLike(item.id, title: item.shownTitle)
            }
        }
    }
}

/// Two-column waterfall layout using the pictures' aspect ratios. A work
/// wider than `wide` takes the whole row, once the columns above it end
/// about level.
///
/// The columns are cut into short blocks that end where both columns are
/// about level, and only the list of blocks is lazy: the columns inside a
/// block are plain stacks. Lazy columns nested in an `HStack` guessed the
/// heights of the cards they hadn't made yet, so the grid grew and shrank
/// while scrolling (the results jumped back) and could lose its cards
/// altogether (an empty screen) until scrolled again.
///
/// Up to `measuredUpTo` works the blocks are a plain stack instead.
///
/// A wide work rides in the lazy list with the block above it, so a short
/// row never comes in alone under a guessed height (the page jumped as a
/// wide work came on screen). And the works whose pictures are missing
/// are left out when the list changes, never under the finger: a picture
/// that fails on screen keeps its tile (with the arrow to try again)
/// until the list is loaded again, instead of every card after it moving
/// over, which at the end of a playlist took the page back up each time.
struct MasonryGrid<Content: View>: View {
    @Environment(AppModel.self) private var model
    let items: [ItemSummary]
    var columns = 2
    var spacing: CGFloat = 16
    @ViewBuilder let content: (ItemSummary) -> Content

    /// From this width / height on a work spans the columns.
    static var wide: Double { 2.0 }
    /// A spanning work is shown whole up to this; wider ones are cropped.
    static var panorama: Double { 4.5 }
    /// Columns this much apart (in column widths) count as level.
    static var level: Double { 0.3 }
    /// A wide work waits for level columns behind at most this many cards.
    static var maxDeferred: Int { 3 }
    /// A block ends at level columns once it holds this many cards...
    static var minBlock: Int { 4 }
    /// ...and at the latest with this many, level or not.
    static var maxBlock: Int { 16 }

    enum Block: Identifiable {
        case columns([[ItemSummary]])
        case row(ItemSummary)

        var id: String {
            switch self {
            case .columns(let buckets): return "columns-" + (buckets.first?.first?.id ?? "")
            case .row(let item): return item.id
            }
        }
    }

    /// One place in the lazy list: a block of columns with the wide works
    /// after it.
    struct Chunk: Identifiable {
        var columns: [[ItemSummary]] = []
        var rows: [ItemSummary] = []

        var id: String {
            if let first = columns.first?.first { return "columns-" + first.id }
            return rows.first?.id ?? ""
        }
    }

    /// The blocks as the lazy list holds them: each wide row joins the
    /// block above it; only wide works at the very top start one alone.
    static func chunks(_ blocks: [Block]) -> [Chunk] {
        var chunks: [Chunk] = []
        for block in blocks {
            switch block {
            case .columns(let buckets):
                chunks.append(Chunk(columns: buckets))
            case .row(let item):
                if chunks.isEmpty { chunks.append(Chunk()) }
                chunks[chunks.count - 1].rows.append(item)
            }
        }
        return chunks
    }

    /// Up to this many works the grid is a plain stack, measured whole:
    /// a lazy list guesses the height of what it has not made yet, so the
    /// page grew and shrank by thousands of points while scrolling (10 386
    /// → 7 984 pt for 51 works, `PlaylistScrollTests`), opened with small
    /// jumps and stopped short of its end (Mateusz 2026-11-14). Longer
    /// lists stay lazy, so their pictures do not all load at once.
    static var measuredUpTo: Int { 160 }

    /// A column's width on a phone, until the grid is measured.
    static var phoneColumn: Double { 170 }

    /// A card's height in column widths: the picture and its caption, the
    /// title on one or two lines as it fits the column (`ArtCard`: serif
    /// 15 pt title, caption-size artist, 8 pt apart).
    static func height(_ item: ItemSummary, columnWidth: Double = phoneColumn) -> Double {
        let title = item.shownTitle.isEmpty ? "Bez tytułu" : item.shownTitle
        let lines = Double(title.count) * 8 > columnWidth ? 2.0 : 1.0
        let caption = 8 + lines * 19 + 2 + 16
        return 1 / (0.45...wide).clamp(item.aspectRatio) + caption / max(columnWidth, 60)
    }

    /// The blocks for these works. Only the last block changes as works
    /// are added at the end, so the ones above keep their place.
    static func blocks(_ items: [ItemSummary], columns: Int = 2, columnWidth: Double = phoneColumn) -> [Block] {
        var blocks: [Block] = []
        var buckets = Array(repeating: [ItemSummary](), count: columns)
        var heights = Array(repeating: 0.0, count: columns)
        var waiting: [ItemSummary] = []
        var deferred = 0
        var count = 0
        // The same work twice would confuse the lazy list.
        var seen = Set<String>()

        func isLevel() -> Bool { (heights.max() ?? 0) - (heights.min() ?? 0) <= level }
        func flush() {
            if buckets.contains(where: { !$0.isEmpty }) { blocks.append(.columns(buckets)) }
            blocks += waiting.map(Block.row)
            buckets = Array(repeating: [], count: columns)
            heights = Array(repeating: 0, count: columns)
            waiting = []
            deferred = 0
            count = 0
        }

        for item in items {
            guard seen.insert(item.id).inserted else { continue }
            if columns > 1, item.aspectRatio >= wide {
                waiting.append(item)
                if isLevel() { flush() }
                continue
            }
            let target = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            buckets[target].append(item)
            heights[target] += height(item, columnWidth: columnWidth)
            count += 1
            if !waiting.isEmpty {
                deferred += 1
                if isLevel() || deferred >= maxDeferred { flush() }
            } else if columns > 1, (count >= minBlock && isLevel()) || count >= maxBlock {
                flush()
            }
        }
        flush()
        return blocks
    }

    /// The grid's width, for how long the titles are in a column.
    @State private var width: CGFloat = 0
    /// The works left out for their pictures, as they were when the list
    /// last changed; nil before the first look.
    @State private var leftOut: Set<String>?

    private var columnWidth: Double {
        guard width > 0 else { return Self.phoneColumn }
        return Double((width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// Works with no picture anywhere, or none for now (the museum turned
    /// the server away): an empty tile helps nobody. Read from the model
    /// only until the list is first seen, so a failure later does not move
    /// the cards.
    private var shown: [ItemSummary] {
        if let leftOut {
            return leftOut.isEmpty ? items : items.filter { !leftOut.contains($0.id) }
        }
        return model.missingPictures.isEmpty && model.pausedPictures.isEmpty
            ? items : items.filter { !model.hidesPicture($0.id) }
    }

    var body: some View {
        Group {
            if MasonryProbe.lazy ?? (items.count > Self.measuredUpTo) {
                LazyVStack(alignment: .leading, spacing: spacing + 6) { chunkViews }
            } else {
                VStack(alignment: .leading, spacing: spacing + 6) { chunkViews }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: items.map(\.id), initial: true) {
            leftOut = Set(items.lazy.map(\.id).filter { model.hidesPicture($0) })
        }
    }

    private var chunkViews: some View {
        ForEach(Self.chunks(Self.blocks(shown, columns: columns, columnWidth: columnWidth))) { chunk in
            VStack(alignment: .leading, spacing: spacing + 6) {
                if !chunk.columns.isEmpty {
                    HStack(alignment: .top, spacing: spacing) {
                        ForEach(Array(chunk.columns.enumerated()), id: \.offset) { _, column in
                            VStack(spacing: spacing + 6) {
                                ForEach(column) { item in
                                    content(item)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .top)
                        }
                    }
                    .environment(\.artCardAspects, 0.45...Self.wide)
                }
                ForEach(chunk.rows) { item in
                    content(item)
                        .environment(\.artCardAspects, Self.wide...Self.panorama)
                }
            }
        }
    }
}

/// Tests only: the grid lazy (true) or a plain stack (false) whatever
/// its length, to compare the two.
enum MasonryProbe {
    nonisolated(unsafe) static var lazy: Bool?
}

private extension ClosedRange where Bound == Double {
    func clamp(_ value: Double) -> Double { Swift.min(Swift.max(value, lowerBound), upperBound) }
}

struct Chip: View {
    let title: String
    var systemImage: String?
    /// A colour or mood tag whose dot leads the title.
    var colorTag: String?
    var selected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let colorTag {
                    ColorTagDot(tag: colorTag)
                }
                if let systemImage {
                    Image(systemName: systemImage).font(.caption.weight(.semibold))
                }
                Text(bound: title).font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .foregroundStyle(selected ? Theme.paper : Theme.ink)
            .background(selected ? Theme.ink : Theme.card, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? .clear : Theme.hairline))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// Static tag (no action).
struct TagLabel: View {
    let text: String
    /// A colour or mood tag whose dot leads the text.
    var colorTag: String?
    /// A symbol before the text, as the chip of the same rule in Szukaj has
    /// (a title's quote, a look's eye).
    var systemImage: String?

    var body: some View {
        HStack(spacing: 5) {
            if let colorTag {
                ColorTagDot(tag: colorTag, size: 9)
            }
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Theme.inkSoft)
            }
            Text(bound: text)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(Theme.ink)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Theme.mat.opacity(0.7), in: Capsule())
    }
}

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// The look of every button that does something, like a museum wall label:
/// nearly square corners, capitals with a little letter-spacing, and ink.
/// A prominent one is filled with ink, the other only outlined; nothing in
/// the app is blue any more.
enum LabelButton {
    static let corner: CGFloat = 4
    static let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
    static let font = Font.caption.weight(.semibold)
    static let tracking: CGFloat = 1.2

    /// Ink on paper, or paper on ink when filled (cream on black in the dark).
    static func foreground(_ filled: Bool) -> Color { filled ? Theme.paper : Theme.ink }

    /// `fill`: under an outlined one, to make it stand out (`Theme.raised`).
    @ViewBuilder
    static func background(_ filled: Bool, fill: Color? = nil) -> some View {
        if filled {
            shape.fill(Theme.ink)
        } else if let fill {
            shape.fill(fill).overlay(shape.strokeBorder(Theme.ink, lineWidth: 1))
        } else {
            shape.strokeBorder(Theme.ink, lineWidth: 1)
        }
    }
}

/// The arrow in the corner of a card that opens a page (the study of the
/// day, "Teraz prezentowane"): only a hint, the whole card is the link.
struct CardArrow: View {
    var body: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Theme.paper)
            .frame(width: 30, height: 30)
            .background(LabelButton.shape.fill(Theme.ink))
            .accessibilityHidden(true)
    }
}

extension View {
    /// Capitals with the label buttons' letter-spacing.
    func labelButtonType() -> some View {
        font(LabelButton.font)
            .tracking(LabelButton.tracking)
            .textCase(.uppercase)
    }

    /// Options under a long press on a label button ("Pokaż na ramce" held
    /// for longer). The lifted button keeps its nearly square corners: left
    /// alone, the system cuts it out with its own rounder ones, and the
    /// corners pop back when the menu closes. The paper under it: an
    /// outlined button is otherwise lifted with nothing inside its frame,
    /// the page dimmed behind showing through (Mateusz 2026-11-04, held
    /// "Przygotuj studium dzieła"); on the page it looks the same.
    func labelButtonMenu<MenuItems: View>(@ViewBuilder _ items: () -> MenuItems) -> some View {
        background(Theme.paper, in: LabelButton.shape)
            .contentShape(.contextMenuPreview, LabelButton.shape)
            .contextMenu(menuItems: items)
    }
}

/// The label of a system prominent button filled with one of the theme's
/// colours (`.borderedProminent` with `.tint(Theme.ink)`, `Theme.inkSoft`,
/// `Theme.vermilion`): the system writes it in white, and all three are
/// light in the dark, so "Uruchom cały ciąg teraz" was white on cream
/// (Mateusz 2026-11-30: „Jasne teksty na jasnych guzikach w trybie
/// ciemnym”). Paper on them, as on the app's own filled buttons
/// (`LabelButton.foreground`). A disabled button keeps the system's grey:
/// its fill is no longer the tint.
struct OnFilled: ViewModifier {
    @Environment(\.isEnabled) private var enabled

    func body(content: Content) -> some View {
        if enabled {
            content.foregroundStyle(Theme.paper)
        } else {
            content
        }
    }
}

extension View {
    /// On the label of a `.borderedProminent` button (`OnFilled`);
    /// `PageLayoutTests` fails on a prominent button without it.
    func onFilled() -> some View { modifier(OnFilled()) }
}

/// Wide filled call-to-action.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelButtonType()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(LabelButton.foreground(true))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 15)
            .background(LabelButton.background(true))
            .contentShape(LabelButton.shape)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// Wide outlined button, for the second of two.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelButtonType()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(LabelButton.foreground(false))
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 10)
            .padding(.vertical, 15)
            .background(LabelButton.background(false))
            .contentShape(LabelButton.shape)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

/// Icon and title on one line, shrinking a little before it would wrap,
/// for two actions sharing a row; only the icon for a narrow one of three.
struct ActionLabelStyle: LabelStyle {
    var iconOnly = false

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        if iconOnly {
            configuration.icon
                .font(.subheadline.weight(.semibold))  // as tall as a title beside it
                // Its words still said (VoiceOver: "Pokaż na ramce").
                .accessibilityRepresentation { configuration.title }
        } else {
            HStack(spacing: 7) {
                configuration.icon
                    .font(.footnote.weight(.semibold))
                configuration.title
                    .labelButtonType()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }
}

/// One of two actions sharing a row, like "Pokaż na ramce" and "Dodaj do
/// kolejki": filled with ink when prominent, else outlined; a narrow one is
/// as wide as its label. With only its icon, it is a narrow one of three
/// ("Teraz", "Pomiń"). A compact one is a small button inside a card, like
/// "Szczegóły".
struct ActionButtonStyle: ButtonStyle {
    var prominent = false
    var wide = true
    var iconOnly = false
    var compact = false
    /// Under an outlined one (`LabelButton.background`).
    var fill: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(ActionLabelStyle(iconOnly: iconOnly))
            .foregroundStyle(LabelButton.foreground(prominent))
            .frame(maxWidth: wide ? .infinity : nil)
            .frame(width: iconOnly ? (compact ? 32 : 54) : nil)
            .padding(.horizontal, wide || iconOnly ? 0 : (compact ? 12 : 18))
            .padding(.vertical, compact ? 8 : 14)
            .background(LabelButton.background(prominent, fill: fill))
            .contentShape(LabelButton.shape)
            .opacity(configuration.isPressed && !prominent ? 0.6 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

/// Rounded card container.
struct Card<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.corner, style: .continuous)
                .strokeBorder(Theme.hairline.opacity(0.7))
        )
    }
}

/// Proportional strip of the picture's colours: the dominant ones, then its
/// accents (small, vivid areas), each by its share of the picture.
struct PaletteStrip: View {
    let swatches: [ColorSwatch]
    var height: CGFloat = 10
    /// Rounded ends by default.
    var cornerRadius: CGFloat? = nil

    static let spacing: CGFloat = 2

    /// Each part's width in a strip `width` wide: its share, at least 4 points.
    static func widths(_ swatches: [ColorSwatch], in width: CGFloat) -> [CGFloat] {
        let room = max(width - spacing * CGFloat(max(swatches.count - 1, 0)), 0)
        let total = max(swatches.reduce(0) { $0 + $1.weight }, 0.001)
        let widths = swatches.map { max(4, room * $0.weight / total) }
        let scale = min(1, room / max(widths.reduce(0, +), 0.001))
        return widths.map { $0 * scale }
    }

    var body: some View {
        GeometryReader { geo in
            let widths = Self.widths(swatches, in: geo.size.width)
            HStack(spacing: Self.spacing) {
                ForEach(Array(swatches.enumerated()), id: \.offset) { index, swatch in
                    Rectangle()
                        .fill(Color(hexString: swatch.hex) ?? Theme.mat)
                        .frame(width: widths[index])
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius ?? height / 2, style: .continuous))
    }
}

/// Soft background tinted by the current picture's palette.
struct EmptyStateView: View {
    let title: String
    let message: String
    var systemImage = "photo.fill"

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 42, weight: .light))
                .foregroundStyle(Theme.inkSoft)
            Text(bound: title).font(.serif(20, weight: .semibold)).foregroundStyle(Theme.ink)
            Text(bound: message)
                .font(.subheadline)
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

/// A search that found nothing (Mateusz's words): one quiet line, and under it the choices
/// that, given up, would find something, as chips with how many works
/// the library has without them ("Pomarańcz · obecny · 3 dzieła"; no
/// strike-through, Mateusz). A tap gives the choice up.
struct NothingFound: View {
    let without: [(token: SearchToken, count: Int)]
    /// A phrase typed ("nocna straż"): offered as its words, each a chip of
    /// its own (all of them still wanted, anywhere in the work's texts).
    var phrase: SearchToken? = nil
    var splitUp: (SearchToken) -> Void = { _ in }
    let giveUp: (SearchToken) -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text("Brak dzieł spełniających kryteria")
                .font(.serif(17).italic())
                .foregroundStyle(Theme.inkSoft)
                .multilineTextAlignment(.center)
            if let phrase {
                Button { splitUp(phrase) } label: {
                    Label("Szukaj słów osobno", systemImage: "text.word.spacing")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(Theme.ink.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
                .accessibilityHint("„\(phrase.name)” jako osobne słowa")
            }
            if !without.isEmpty {
                Text(bound: "Usuń jedno z poniższych:")
                    .font(.caption)
                    .foregroundStyle(Theme.inkSoft)
                    .padding(.top, 8)
                ForEach(without, id: \.token) { row in
                    Button { giveUp(row.token) } label: {
                        HStack(spacing: 6) {
                            if row.token.kind == "color" {
                                ColorTagDot(tag: row.token.key, size: 9, stroke: nil)
                            }
                            Text(bound: row.token.shownName).foregroundStyle(Theme.ink)
                            Text("· " + Names.works(row.count)).foregroundStyle(Theme.inkSoft)
                        }
                        .font(.footnote)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Theme.ink.opacity(0.06), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Bez: \(row.token.shownName), \(Names.works(row.count))")
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 56)
        .frame(maxWidth: .infinity)
    }
}

/// How far each picture of a cover is enlarged inside its tile, around the
/// middle: museum scans often carry a strip of the frame, the mount or the
/// photographer's backdrop at the edge, and a few percent more keeps it out
/// of the small squares (Mateusz 2026-11-05). Playlist collages, Propozycje
/// and the theme cards in Odkrywaj.
enum CoverZoom {
    static let scale: CGFloat = 1.12
}

/// 2×2 collage of playlist covers, each cropped around its subject.
/// Playlist cover: up to four works, laid out by how many there are. An
/// empty playlist gets a monogram on a mat instead of blank tiles.
struct Collage: View {
    let itemIDs: [String]
    var title: String = ""
    var spacing: CGFloat = 2
    /// Each picture opens its work (a playlist's header); else the collage
    /// is one picture inside a tile that opens the playlist.
    var opensWorks = false

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            switch itemIDs.count {
            case 0:
                EmptyCover(title: title)
            case 1:
                tile(0, w, h)
            case 2:
                HStack(spacing: spacing) {
                    tile(0, (w - spacing) / 2, h)
                    tile(1, (w - spacing) / 2, h)
                }
            case 3:
                HStack(spacing: spacing) {
                    tile(0, (w - spacing) * 0.6, h)
                    VStack(spacing: spacing) {
                        tile(1, (w - spacing) * 0.4, (h - spacing) / 2)
                        tile(2, (w - spacing) * 0.4, (h - spacing) / 2)
                    }
                }
            default:
                VStack(spacing: spacing) {
                    ForEach(0 ..< 2, id: \.self) { row in
                        HStack(spacing: spacing) {
                            ForEach(0 ..< 2, id: \.self) { col in
                                tile(row * 2 + col, (w - spacing) / 2, (h - spacing) / 2)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tile(_ index: Int, _ width: CGFloat, _ height: CGFloat) -> some View {
        // The work without its paper or mount (Mateusz 2026-11-12).
        let picture = ArtImage(
            ref: .tile(itemIDs[index]), fallback: .thumb(itemIDs[index]), maxPixel: 400, subjectFocus: true
        )
            .frame(width: width, height: height)
            .scaleEffect(CoverZoom.scale)
            .clipped()
            .contentShape(Rectangle())  // taps only where the tile shows
        if opensWorks {
            NavigationLink(value: itemIDs[index]) { picture }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Otwórz dzieło \(index + 1) z okładki")
        } else {
            picture
        }
    }
}

/// Cover for a playlist with nothing in it yet: a passe-partout with the
/// playlist's initial, like an empty frame waiting for a picture.
private struct EmptyCover: View {
    let title: String

    private var monogram: String {
        title.first.map { String($0).uppercased() } ?? "∗"
    }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                Theme.mat
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(Theme.hairline, lineWidth: max(1, side / 90))
                    .padding(side * 0.14)
                Text(monogram)
                    .font(.serif(side * 0.34, weight: .light))
                    .italic()
                    .foregroundStyle(Theme.inkSoft.opacity(0.7))
            }
        }
    }
}

/// A work's title with its date at the end on a small badge, "W oranżerii
/// [1890]" (Mateusz 2026-11-04, variant 9: a light tint of ink, thin
/// figures): Teraz and the work's card. The badge moves
/// to the next line whole with the title's last word.
struct TitleWithYear: View {
    let title: String
    let date: String
    let font: Font
    /// "Pod lupą": a magnifier and how far the full screen zooms in ("17×")
    /// on a badge after the year; 0, the magnifier alone (not known yet);
    /// nil, no badge.
    var zoom: Int? = nil
    /// A picture small for the frame: its long side on a badge after the
    /// year ("950 px", `LowRes`); 0 or nil, no badge.
    var lowSide: Int? = nil
    /// Drawn again by the image model: amber sparkles on a badge in place
    /// of the low resolution's (`LowRes.restoredSymbol`).
    var restored = false
    /// By "Restaurator Pro": the sparkles alone, in gold glinting with the turn.
    var restoredPro = false
    /// Cut out of the museum's photograph (`Item.cut`): the crop's symbol
    /// on a badge right after the year (Mateusz 2026-11-14).
    var cropped = false
    /// Shown with its colours corrected (`Item.cleaned`): its mark on a
    /// badge after the crop's.
    var cleaned = false
    /// A photo shown painted after a work ("Namaluj"): the palette on a
    /// badge after the crop's.
    var painted = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let pro = restored && restoredPro
        // Read only for a Pro mark: the title is laid out again with the turn.
        let gold = pro ? ProGold.colour(still ? nil : Tilt.shared, dark: scheme == .dark) : nil
        TitleYear.text(
            title, date: date, font: font, scheme: scheme, scale: scale, zoom: zoom, lowSide: lowSide,
            restored: restored, gold: gold, cropped: cropped, cleaned: cleaned, painted: painted
        )
        .modifier(FollowsTiltWhen(on: pro))
    }
}

/// The gyroscope kept running only while a glinting mark is on screen.
private struct FollowsTiltWhen: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on { content.followsTilt() } else { content }
    }
}

/// Restaurator Pro's gold (Mateusz 2026-11-26): the sparkles go from a
/// deep gold through the metal's own to a pale glint as the phone turns
/// (`Tilt`); still, the metal's own.
enum ProGold {
    static let rest = Color(light: 0xC99A2E, dark: 0xD9AE45)

    @MainActor static func colour(_ tilt: Tilt?, dark: Bool) -> Color {
        guard let tilt else { return rest }
        // Both turns, so it glints whichever way the phone is moved.
        let t = 0.5 + 0.5 * sin(Double.pi * (tilt.x * 1.4 + tilt.y * 0.7))
        let deep = dark ? (0.62, 0.45, 0.12) : (0.55, 0.38, 0.08)
        let glint = dark ? (1.0, 0.93, 0.62) : (0.98, 0.86, 0.45)
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        return Color(red: mix(deep.0, glint.0), green: mix(deep.1, glint.1), blue: mix(deep.2, glint.2))
    }
}

/// A work whose picture is small for the frame (Mateusz 2026-11-12): its
/// long side, when known, under the server's `low_res.LOW_SIDE` (1600 px;
/// the frame's 2560 enlarge it 1.6 times or more). Not a button, so not on
/// the picture: after the title, as "Pod lupą"'s magnifier. The pixels of
/// an enlarged picture's jagged edge, a staircase in two strengths
/// (Mateusz 2026-11-13, variant D: gentler than the coarse screen's full
/// dots, `circle.grid.3x3.fill`); drawn in the assets, no SF Symbol has it.
enum LowRes {
    /// The asset's name (`LowResStairs.imageset`, 11 pt): a template, in
    /// the text's colour, its pale pixels at 38 %.
    static let symbol = "LowResStairs"
    static var image: Image { Image(symbol).renderingMode(.template) }
    /// A picture drawn again by the image model ("Kreatywny restaurator",
    /// Mateusz 2026-11-12): AI's sparkles in the same amber, in place of
    /// the dots.
    static let restoredSymbol = "sparkles"
    static let restoredName = "Restauracja"
    /// "Restaurator Pro" (Mateusz 2026-11-26): Google's model through its
    /// Batch, ordered within each person's day. Its mark after the title:
    /// the sparkles alone, in gold that glints as the phone turns
    /// (`ProGold`; 13:28 UTC: „znaczek iskierki tylko złote, mieniące się
    /// przy przechyleniu”).
    static let proName = "Restauracja"  // "PRO" no more (Mateusz 2026-11-27)
    /// Its entry in "…": the sparkles with a small plus at their corner
    /// (`SparklesPlus.imageset`, a template; Mateusz 2026-11-26).
    static var proMenuImage: Image { Image("SparklesPlus").renderingMode(.template) }
    static let proSpoken = "odnowione Restauracją"
    /// The marks' grey, not a warning's amber (Mateusz 2026-11-14: the
    /// low resolution's, the restorer's and the crop's marks grey).
    static let tint = Theme.inkSoft

    /// The server's `LOW_SIDE`, for a copy picked on the card before the
    /// server is asked again.
    static let limit = 1600

    /// `side` when it is small for the frame, else 0.
    static func side(_ side: Int) -> Int { side > 0 && side < limit ? side : 0 }

    /// The server's `RESTORE_SIDE`: "Restauracja" is offered under it
    /// (Mateusz 2026-11-26: "Rozszerzmy zdjęcia kwalifikujące się do 1800px").
    static let restoreLimit = 1800

    static func spoken(_ side: Int) -> String { "niska rozdzielczość, \(side) pikseli" }
}

/// A work cut out of the museum's photograph (a frame, an easel, a board
/// around it; Mateusz 2026-11-14): the crop's symbol on a badge right
/// after the year, in the marks' grey (`LowRes.tint`), as the other marks.
enum Cropped {
    /// The asset's name (`CroppedCorners.imageset`, 11 pt, a template):
    /// four corners of a frame around a small picture, "the work alone".
    static let symbol = "CroppedCorners"
    static var image: Image { Image(symbol).renderingMode(.template) }
    static let spoken = "przycięte ze zdjęcia muzeum"
}

/// A work shown with its colours corrected by calculation ("Korekta
/// barw": its aged varnish taken off or its sheet de-yellowed; Mateusz
/// 2026-11-15: "ikonkę która będzie mówić że to wersja z poprawioną /
/// odzyskaną kolorystyką (na wzór ikonek rozdzielczości, restauratora czy
/// kadrowania) - widoczna w tych samych miejscach co tamte"). In the
/// marks' grey, after the crop's.
/// The mark of a photo painted after a work ("Namaluj", Mateusz
/// 2026-12-15): the palette Szukaj's "Styl" is marked with (`GroupMark`,
/// 18:47 UTC: "Skorzystajmy z tej, która już jest w szukaj dla „Styl”"),
/// in the menu, after the title on the card and on the tiles.
@MainActor
enum PaintedMark {
    /// `YearBadge`'s key for it.
    static let symbol = "painted.palette"
    static let kind = "style"
    private static var drawn: Image?
    /// The palette at 12 points, a template, for text and badges.
    static var image: Image {
        if let drawn { return drawn }
        let made = GroupMark.picture(kind: kind, side: 12).map { Image(uiImage: $0) }
            ?? Image(systemName: "paintpalette")
        drawn = made.renderingMode(.template)
        return drawn ?? made
    }
    private static var menuDrawn: Image?
    /// The palette at a menu's own size (Mateusz 2026-12-16: the 12 points
    /// in "…" were "Za mała ikonka").
    static var menuImage: Image {
        if let menuDrawn { return menuDrawn }
        let made = GroupMark.picture(kind: kind, side: 22).map { Image(uiImage: $0) }
            ?? Image(systemName: "paintpalette")
        menuDrawn = made.renderingMode(.template)
        return menuDrawn ?? made
    }
    static let spoken = "namalowane według dzieła"
}

enum CleanedMark {
    /// The asset's name (11 pt, a template): a drop, the solvent a
    /// conservator takes a varnish off with (Mateusz 2026-11-15 19:32,
    /// from a sheet of five on real tiles: "A. Kropla").
    static let symbol = "CleanedDrop"
    static var image: Image { Image(symbol).renderingMode(.template) }
    static let spoken = "barwy skorygowane"
}

@MainActor
enum TitleYear {
    static func text(
        _ title: String, date: String, font: Font, scheme: ColorScheme, scale: CGFloat, zoom: Int? = nil,
        lowSide: Int? = nil, restored: Bool = false, gold: Color? = nil, cropped: Bool = false,
        cleaned: Bool = false, painted: Bool = false
    ) -> Text {
        var text = Text(bound: title).font(font).foregroundStyle(Theme.ink)
        var label = title
        let date = unbroken(date)
        // An image inside the text wraps with it; it sits on the baseline,
        // lowered so the badge's middle meets the small letters'.
        if !date.isEmpty, let badge = badge(date, scheme: scheme, scale: scale) {
            text = text + Text(" ").font(font) + Text(badge).baselineOffset(-3)
            label += ", \(date)"
        }
        if cropped, let badge = badge("", scheme: scheme, scale: scale, symbol: Cropped.symbol, soft: true) {
            text = text + Text(" ").font(font) + Text(badge).baselineOffset(-3)
            label += ", \(Cropped.spoken)"
        }
        if painted, let badge = badge("", scheme: scheme, scale: scale, symbol: PaintedMark.symbol, soft: true) {
            text = text + Text(" ").font(font) + Text(badge).baselineOffset(-3)
            label += ", \(PaintedMark.spoken)"
        }
        if cleaned, let badge = badge("", scheme: scheme, scale: scale, symbol: CleanedMark.symbol, soft: true) {
            text = text + Text(" ").font(font) + Text(badge).baselineOffset(-3)
            label += ", \(CleanedMark.spoken)"
        }
        if let zoom, let badge = badge(zoom > 0 ? "\(zoom)×" : "", scheme: scheme, scale: scale, symbol: zoomSymbol) {
            text = text + Text(" ").font(font) + Text(badge).baselineOffset(-3)
            label += zoom > 0 ? ", można przybliżyć \(zoom) razy" : ", można mocno przybliżyć"
        }
        if restored, let gold {
            // Restaurator Pro's: the sparkles alone, in gold, no badge.
            text = text + Text(" ").font(font)
                + Text(Image(systemName: LowRes.restoredSymbol))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(gold)
            label += ", \(LowRes.proSpoken)"
        } else if restored,
           let badge = badge("", scheme: scheme, scale: scale, symbol: LowRes.restoredSymbol, soft: true) {
            text = text + Text(" ").font(font) + Text(badge).baselineOffset(-3)
            label += ", odnowione restauracją dzieła"
        } else if let lowSide, lowSide > 0,
           let badge = badge("\(lowSide) px", scheme: scheme, scale: scale, symbol: LowRes.symbol, soft: true) {
            text = text + Text(" ").font(font) + Text(badge).baselineOffset(-3)
            label += ", \(LowRes.spoken(lowSide))"
        }
        return text.accessibilityLabel(Text(label))
    }

    static let zoomSymbol = "plus.magnifyingglass"

    /// No line break inside the date: spaces held, dashes joined.
    nonisolated static func unbroken(_ date: String) -> String {
        date.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "\u{00A0}")
            .replacingOccurrences(of: "–", with: "\u{2060}–\u{2060}")
            .replacingOccurrences(of: "-", with: "\u{2011}")
    }

    private static var drawn: [String: Image] = [:]

    /// The badge drawn once per date, look and screen.
    private static func badge(
        _ date: String, scheme: ColorScheme, scale: CGFloat, symbol: String? = nil, soft: Bool = false
    ) -> Image? {
        let key = "\(date)|\(symbol ?? "")|\(soft)|\(scheme == .dark)|\(scale)"
        if let image = drawn[key] { return image }
        let renderer = ImageRenderer(content: YearBadge(date: date, dark: scheme == .dark, symbol: symbol, soft: soft))
        renderer.scale = scale
        guard let cgImage = renderer.cgImage else { return nil }
        // Decorative: VoiceOver reads the date from the text's label.
        let image = Image(decorative: cgImage, scale: scale)
        if drawn.count > 200 { drawn.removeAll() }
        drawn[key] = image
        return image
    }
}

/// The year's badge: a light tint of the title's ink, no outline, figures
/// thin in the title's colour; a label, not a button (Mateusz 2026-11-04,
/// variant 9: a filled black one looked like "Szczegóły").
private struct YearBadge: View {
    /// The year's line: the badges' height without their padding.
    static let lineHeight = UIFont.systemFont(ofSize: 12.5, weight: .light).lineHeight
    let date: String
    let dark: Bool
    /// A symbol before the figures ("Pod lupą": a magnifier before "17×").
    var symbol: String? = nil
    /// In the marks' grey (`LowRes.tint`: the low resolution's, the
    /// restorer's, the crop's), not the title's ink.
    var soft = false

    var body: some View {
        let ink = soft
            ? Color(hex: dark ? 0xA79F94 : 0x6E675E)
            : Color(hex: dark ? 0xF1ECE4 : 0x1D1B18)
        HStack(spacing: 3) {
            if symbol == LowRes.symbol {
                LowRes.image
            } else if symbol == Cropped.symbol {
                Cropped.image
            } else if symbol == CleanedMark.symbol {
                CleanedMark.image
            } else if symbol == PaintedMark.symbol {
                PaintedMark.image
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .regular))
            }
            if !date.isEmpty {
                Text(bound: date)
                    .font(.system(size: 12.5, weight: .light))
                    .monospacedDigit()
                    .tracking(0.3)
            }
        }
        // A symbol alone (the crop, the restorer's sparkles) is as tall as
        // the year's badge: all of them stand on one line, the same top and
        // bottom (Mateusz 2026-11-14).
        .frame(minHeight: Self.lineHeight)
        .foregroundStyle(ink)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(ink.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}
