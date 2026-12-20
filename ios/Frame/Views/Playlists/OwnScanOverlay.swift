import SwiftUI

/// What the scan's camera draws over its picture and says under it
/// (Mateusz 2026-11-16: "pierwsze zdjęcie na wprost, a kolejne pod większym
/// kątem z ramką pomocniczą na ekranie pokazująca gdzie ma się znajdować
/// dzieło"; 09:52 UTC: no shutter, "skoro zdjęcie robi się samo", and the
/// helper says to come nearer or step back). The camera fills it from what
/// it sees, the screenshots' scene from a look's name.
struct OwnScanLook: Equatable {
    /// Which step of the scan this is: 1, the first photograph from the
    /// front; 2, the ones from the sides, taken on one walk round the
    /// work (`OwnScanArc`).
    var number = 1
    var advice = OwnScanAdvice.lost
    /// The work's outline as the camera sees it now (0–1 on the screen's
    /// picture): drawn whole before the first photograph, as its four
    /// corners before a side one.
    var live: [CGPoint]?
    /// The left side has its photograph, and the right.
    var left = false
    var right = false
    /// From how far to the side the side photographs so far were taken.
    var shots: [Double] = []
    /// How much of the way to the left and to the right is walked
    /// (degrees from the front, `OwnScanArc.filled`).
    var filled = [0.0, 0.0]
    /// The work has not been seen for a while, or seen and its photograph
    /// not taken: he takes the photograph himself.
    var manual = false
    /// Little light: the photograph may come out blurred or grainy.
    var dim = false
    /// The room's light falls on the work unevenly (`OwnEven.said`).
    var uneven = false
    /// More works than one are in the picture and he has pointed at none
    /// (`OwnCameraSession.crowded`).
    var several = false
    /// The phone looks down at a work lying before it (`OwnScanView.down`):
    /// held right, it is level there, not upright.
    var down = false
    /// Where the phone stands, in degrees to the side of the work
    /// (negative: to its left); nil before the first photograph.
    var angle: Double?
    /// How the phone is held: 0 upright, 1 its top to the left, -1 to the
    /// right. The app's screen stays upright, so what is said over the
    /// picture is turned to be read.
    var quarter = 0
    /// A colour chart beside the work, where the camera has found one
    /// before the first photograph (0–1 on the screen's picture, the
    /// corners of its patches; `OwnChartSeen`).
    var chart: [CGPoint]?
    /// What is photographed is a further frame's chart of inks, in one
    /// photograph (`OwnCamera.inks`): no way round it is drawn, and the
    /// words are of the chart.
    var inks = false

    static let good = Color(red: 0.36, green: 0.86, blue: 0.48)
    static let wait = Color(red: 1.0, green: 0.80, blue: 0.30)

    var matched: Bool { advice == .hold }

    /// Which way he is to walk now (true: to the left); nil when not.
    var walk: Bool? {
        switch advice {
        case .go(let left), .turned(let left): number > 1 ? left : nil
        default: nil
        }
    }

    /// He is to walk round the work now, whichever way.
    var either: Bool { number > 1 && advice == .either }

    /// Beyond where a side's photograph is taken, and told to come back.
    private var beyond: Bool {
        guard case .go(let left) = advice, let angle else { return false }
        return abs(angle) > OwnScanView.near.upperBound && left == (angle > 0)
    }

    /// The word over the picture: the one thing he is to do now, and the
    /// only thing said that changes as he moves (Mateusz 2026-12-06 18:35
    /// UTC: "Dobrze teraz działa łuk pod dziełem, strzałki po bokach, ale
    /// drobne, szybko zmieniające się komunikaty ciężko czytać": a word
    /// over the picture, a sentence under it and a smaller one under that
    /// all changed at once).
    var pill: (text: String, symbol: String, colour: Color)? {
        switch advice {
        case .hold: ("Nie ruszaj telefonu", "camera.aperture", Self.good)
        // (Beside these two words the sign itself is drawn, `OwnStepSign`.)
        case .nearer: ("Podejdź bliżej", "chevron.up", Self.wait)
        case .farther: ("Odsuń się", "chevron.down", Self.wait)
        case .close: ("Odsuń się", "chevron.down", Self.wait)
        case .straight: ("Stań na wprost", "arrow.left.and.right", Self.wait)
        case .level: ("Trzymaj telefon prosto", "iphone", Self.wait)
        case .aim: ("Wyceluj w dzieło", "scope", Self.wait)
        case .turned: ("Nie obracaj telefonu", "iphone", Self.wait)
        case .rolled: ("Nie obracaj telefonu", "iphone", Self.wait)
        case .corners: ("Pokaż całe dzieło", "viewfinder", Self.wait)
        case .moved: ("Telefon się poruszył", "arrow.counterclockwise", Self.wait)
        case .lost where manual && !inks: ("Nie widzę krawędzi dzieła", "viewfinder", .white)
        case .go where number > 1 && beyond: ("Wróć trochę", "arrow.uturn.backward", Self.wait)
        default: nil
        }
    }

    /// The work is to grow in the picture (true) or to be smaller in it
    /// (false): a sign in its middle says which, and the same sign by
    /// the word (`OwnStepSign`; Mateusz 2026-12-06 18:46 UTC: "A gdyby do
    /// odsuń się / podejdź bliżej - dodać strzałki, jakiś animowany
    /// symbol od narożników?"). nil when neither is asked.
    var grows: Bool? {
        switch advice {
        case .nearer: true
        case .farther, .close: false
        default: nil
        }
    }

    /// The one line under the picture: what this step is. It stays as it
    /// is while he does the step, whatever the word over the picture
    /// asks; only a photograph being taken (`taking`), the shutter being
    /// his and the room's light change it.
    func said(taking: OwnShotTaking.Kind? = nil) -> String {
        switch taking {
        case .front: return inks ? "Robię zdjęcie planszy" : "Robię zdjęcie na wprost"
        case .side: return "Robię zdjęcie z boku"
        case .last: return "Ostatnie zdjęcia, lampa błyśnie"
        case nil: break
        }
        if advice == .moved { return "Zdjęcie przerwane. Zrobię je od nowa." }
        if inks {
            if dim { return "Mało światła. Doświetl planszę, jeśli możesz." }
            return "Plansza i karta koloru w kadrze, bez odblasków. Zdjęcie zrobi się samo albo naciśnij przycisk."
        }
        if manual {
            return number == 1 ? "Zrób zdjęcie przyciskiem" : "Zrób zdjęcie przyciskiem, gdy widać całe dzieło"
        }
        if dim { return "Mało światła. Doświetl dzieło, jeśli możesz." }
        if number == 1 {
            if several { return "Kilka dzieł w kadrze. Stuknij to, które skanujesz." }
            return uneven
                ? "Światło pada na dzieło nierówno. Wyrównam je w skanie."
                : "Stań na wprost dzieła. Zdjęcie zrobi się samo."
        }
        if left != right { return "\(left ? "Lewa" : "Prawa") strona gotowa. Teraz \(left ? "prawa" : "lewa")." }
        return "Obejdź dzieło łukiem. Zdjęcia zrobią się same."
    }
}

/// What is drawn over the camera's picture: before the first photograph
/// the work's outline as the camera finds it; before a side one its four
/// corners. Under them the way round the work seen from above
/// (`OwnScanPlan`), on which a dot goes where the phone goes, to the
/// stretch on either side where a photograph is taken (Mateusz
/// 2026-11-16 12:58 UTC: "może wpadniesz na jakiś jeszcze lepszy - np.
/// celowanie AR? jakieś znaczniki? chciałbym żeby było to możliwie
/// intuicyjne": one thing to watch, moved by the one thing he does,
/// walking). Arrows the way to walk, and a ring that fills while the
/// photograph is taken ("trzeba dodać jakiś wskaźnik
/// wykonywania zdjęcia - np. wypełniający się okrąg?").
struct OwnScanOverlay: View {
    let look: OwnScanLook
    /// Since when all has been as the photograph needs it.
    var holding: Date? = nil
    /// The photograph the camera is taking, and how far it is.
    var taking: OwnShotTaking? = nil
    /// What the next photograph is (the ring is its whole time).
    var coming = OwnShotTaking.Kind.side

    /// The word over the picture. On its side the phone's own line under
    /// the picture lies sideways (and is not shown: Mateusz 2026-11-16
    /// 15:02 UTC "tekst u dołu ekranu się nie obraca i zostaje bokiem"),
    /// so with no word to say the line is said here.
    private var word: (text: String, symbol: String?, colour: Color)? {
        if taking != nil { return ("Nie ruszaj telefonu", "camera.aperture", OwnScanLook.good) }
        if let pill = look.pill { return (pill.text, pill.symbol, pill.colour) }
        return look.quarter == 0 ? nil : (look.said(), nil, .white)
    }

    var body: some View {
        GeometryReader { geo in
            let turned = look.quarter != 0
            ZStack {
                // In the picture's own frame: with the phone on its side
                // what is said below is as wide as the picture is tall, the
                // stack grew to that, and the outline, drawn across all it
                // is given, came out a third longer than the work each way
                // (Mateusz 2026-11-16 18:49 UTC: "błędna (za wysoka) ramka
                // wykrycia dzieła dotyczy robienia skanu w poziomie").
                ZStack { drawn(geo.size) }
                    .frame(width: geo.size.width, height: geo.size.height)
                // As the world stands, whichever way the phone is held.
                said
                    .frame(width: turned ? geo.size.height : geo.size.width, height: turned ? geo.size.width : geo.size.height)
                    .rotationEffect(.degrees(Double(look.quarter) * 90))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .animation(.easeOut(duration: 0.2), value: look.advice)
        .animation(.easeInOut(duration: 0.3), value: look.quarter)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(word?.text ?? look.said(taking: taking?.kind))
    }

    /// The outlines, where they are on the screen.
    @ViewBuilder
    private func drawn(_ size: CGSize) -> some View {
        if look.number == 1, let live = look.live {
            // The work found: four corners a little way off it, white with
            // a dark edge on any wall (Mateusz 2026-12-07 19:03 UTC, of
            // the whole line round it: "Teraz bardzo skacze i nie wygląda
            // bardzo czytelnie"; 19:25, of corners on the work: "może
            // mogą być odrobinę dalej od dzieła? Innego koloru niż
            // zielony? Teraz bywa że ramka nie trafia idealnie w dzieło").
            // One colour throughout: the ring and the word say when all
            // is as the photograph needs it.
            let apart = OwnOutlineShown.apart(live, in: size)
            ZStack {
                // From one look of the camera to the next, not in jumps.
                OutlineShape(corners: apart, marks: OwnOutlineShown.arm)
                    .stroke(.black.opacity(0.75), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                    .animation(.linear(duration: OwnOutlineShown.glide), value: apart)
                OutlineShape(corners: apart, marks: OwnOutlineShown.arm)
                    .stroke(.white, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                    .animation(.linear(duration: OwnOutlineShown.glide), value: apart)
            }
            .shadow(color: .black.opacity(0.3), radius: 3)
            .transition(.opacity)
        } else if look.number > 1 {
            if let live = look.live {
                // The four corners the photograph must hold.
                let whole = OwnScanView.fits(live)
                OutlineShape(corners: live, marks: 0.2)
                    .stroke(look.matched ? OwnScanLook.good : whole ? .white : OwnScanLook.wait,
                            style: StrokeStyle(lineWidth: look.matched ? 5 : 4, lineCap: .round, lineJoin: .round))
                    .shadow(color: .black.opacity(0.45), radius: 3)
                    .animation(.linear(duration: 0.14), value: live)
                    .transition(.opacity)
            }
        }
        // The colour chart's mark.
        if look.number == 1, let chart = look.chart, chart.count == 4 {
            OwnChartMark(corners: chart, quarter: look.quarter, size: size)
                .animation(.linear(duration: 0.3), value: chart)
                .transition(.opacity)
        }
        // Over the outline: the way to step, as the world stands.
        if let live = look.live, let nearer = look.grows, taking == nil,
           let at = OwnStepSign.place(live, in: size) {
            OwnStepSign(nearer: nearer)
                .frame(width: OwnStepSign.large.width, height: OwnStepSign.large.height)
                .rotationEffect(.degrees(Double(look.quarter) * 90))
                .position(at)
                .animation(.linear(duration: 0.14), value: live)
                .transition(.opacity)
        }
    }

    /// The arrows, the ring, the plan and the word.
    private var said: some View {
        let turned = look.quarter != 0
        return ZStack {
            // Which way to walk; both ways while either will do.
            ForEach([true, false], id: \.self) { left in
                if taking == nil, look.either || look.walk == left {
                    OwnScanArrows(left: left)
                        .frame(maxWidth: .infinity, alignment: left ? .leading : .trailing)
                        .padding(.horizontal, 12)
                        .transition(.opacity)
                }
            }
            if holding != nil || taking != nil {
                OwnShotRing(since: holding, taking: taking, coming: coming)
            }
            VStack(spacing: turned ? 8 : 10) {
                if !look.inks {
                    OwnScanPlan(
                        front: look.number > 1, left: look.left, right: look.right, shots: look.shots,
                        filled: look.filled, angle: look.angle, matched: look.matched
                    )
                        .frame(height: turned ? 56 : 64)
                        .frame(maxWidth: 340)
                        .padding(.horizontal, 30)
                }
                // Its room is kept, so the plan stays where it is.
                ZStack { spoken(turned: turned) }
                    .frame(minHeight: 46)
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, turned ? 12 : 18)
        }
    }

    /// The word, and on a phone held on its side the smaller line with it.
    @ViewBuilder
    private func spoken(turned: Bool) -> some View {
        if let word {
            VStack(spacing: 2) {
                Label {
                    Text(bound: word.text)
                } icon: {
                    if let nearer = look.grows, taking == nil {
                        OwnStepSign(nearer: nearer, colour: .black, shaded: false)
                            .frame(width: OwnStepSign.small.width, height: OwnStepSign.small.height)
                    } else if let symbol = word.symbol {
                        Image(systemName: symbol)
                    }
                }
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(word.colour, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .frame(maxWidth: 440)
            .transition(.opacity)
        }
    }
}

/// Which way to walk: three arrowheads, lit one after another that way.
/// (A walking figure went before them for a day, against the arrowheads
/// being read as "turn the phone that way"; Mateusz 2026-11-16 16:44
/// UTC: "bez ikonki ludzika".)
struct OwnScanArrows: View {
    let left: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20)) { time in
            let phase = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            HStack(spacing: -6) {
                ForEach(0 ..< 3, id: \.self) { index in
                    Image(systemName: left ? "chevron.left" : "chevron.right")
                        .font(.system(size: 30, weight: .heavy))
                        .opacity(Self.lit(left ? 2 - index : index, at: phase))
                }
            }
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.55), radius: 4)
        }
        .accessibilityHidden(true)
    }

    /// How bright the `step`-th arrowhead along the way is at `phase`
    /// (0–1) of the wave.
    static func lit(_ step: Int, at phase: Double) -> Double {
        let off = abs(phase - Double(step) / 3)
        return 0.3 + 0.7 * max(0, 1 - min(off, 1 - off) * 3)
    }
}

/// A photograph being taken, in the parts it is taken in: the ring says
/// how far it is (Mateusz 2026-12-06 18:35 UTC: "Dla ujęcia na wprost
/// i z prawej pod kątem które chwile trwają (ich zrobienie) dobrze byłoby
/// dodać jakieś kółko postępu, odliczanie? Coś co da wyraźną informację
/// że ujęcia są robione i trzeba czekać": the ring was full at once and
/// only turned, for three seconds before the work and four at the last
/// side).
struct OwnShotTaking: Equatable {
    enum Kind: Equatable {
        /// The first, from the front: the photograph with the work's
        /// depth, the sharper camera's focus, its photograph.
        case front
        /// One from a side.
        case side
        /// The last from a side, and after it the work without the lamp
        /// and with its flash (`OwnPair`): the side's photograph, the
        /// camera started again, the room's photograph, the flash's.
        case last

        /// About how long each part takes (seconds; his scans of
        /// 2026-12-06: the pair is done 4.0 s after its side's photograph).
        var parts: [TimeInterval] {
            switch self {
            case .front: [0.6, 1.0, 1.4]
            case .side: [0.4]
            case .last: [0.4, 0.7, 1.5, 1.8]
            }
        }

        var time: TimeInterval { parts.reduce(0, +) }
    }

    var kind: Kind
    /// Which part is being taken, and since when.
    var part = 0
    var since = Date.now

    /// The part being taken is taken: the next one now.
    mutating func next(at now: Date = .now) {
        guard part < kind.parts.count - 1 else { return }
        part += 1
        since = now
    }

    /// How much of it is taken `now` (0–1): the parts taken, and of the
    /// one being taken as much as its time gone says, never all of it
    /// (a part that takes longer than it does about creeps on).
    func filled(at now: Date) -> Double {
        let parts = kind.parts, here = min(part, parts.count - 1)
        let gone = max(0, now.timeIntervalSince(since)) / parts[here]
        let within = gone <= 1 ? 0.9 * gone : 0.9 + 0.1 * (gone - 1) / gone
        return (parts[..<here].reduce(0, +) + within * parts[here]) / kind.time
    }
}

/// The photograph being taken: a ring that fills while the phone is held
/// as it should be and on while the camera takes the photograph, with
/// the seconds left in it where that is more than a moment.
struct OwnShotRing: View {
    /// Since when all has been as the photograph needs it.
    let since: Date?
    /// The photograph the camera is taking.
    let taking: OwnShotTaking?
    /// What the photograph is that the phone is held for.
    var coming = OwnShotTaking.Kind.side

    /// How long the phone is held before the photograph is taken.
    static let time: TimeInterval = 0.7

    /// How full the ring is `now`: the holding and the taking are one
    /// way round it.
    static func filled(since: Date?, taking: OwnShotTaking?, coming: OwnShotTaking.Kind, now: Date) -> Double {
        let kind = taking?.kind ?? coming
        let lead = time / (time + kind.time)
        if let taking { return lead + (1 - lead) * taking.filled(at: now) }
        guard let since else { return 0 }
        return lead * min(1, max(0, now.timeIntervalSince(since) / time))
    }

    /// The whole seconds left `now`, at least one; nil where the
    /// photograph is one of a moment (a side's).
    static func left(since: Date?, taking: OwnShotTaking?, coming: OwnShotTaking.Kind, now: Date) -> Int? {
        let kind = taking?.kind ?? coming
        guard kind != .side else { return nil }
        let all = time + kind.time
        let left = (1 - filled(since: since, taking: taking, coming: coming, now: now)) * all
        return max(1, Int((left - 1e-6).rounded(.up)))
    }

    var body: some View {
        TimelineView(.animation) { now in
            ZStack {
                Circle().fill(.black.opacity(0.45))
                Circle().stroke(.white.opacity(0.35), lineWidth: 9).padding(7)
                Circle()
                    .trim(from: 0, to: Self.filled(since: since, taking: taking, coming: coming, now: now.date))
                    .stroke(OwnScanLook.good, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(7)
                if let left = Self.left(since: since, taking: taking, coming: coming, now: now.date) {
                    Text(bound: "\(left)")
                        .font(.system(size: 46, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .contentTransition(.numericText(countsDown: true))
                } else {
                    Image(systemName: "camera.fill").font(.title2).foregroundStyle(.white)
                }
            }
            .frame(width: 116, height: 116)
        }
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
        .accessibilityLabel("Robię zdjęcie")
    }
}

/// The work is to grow in the picture, or to be smaller in it: three
/// arrowheads in its middle, as a way seen along the floor (the far one
/// small, the near one large), lit one after another into the picture
/// for "come nearer" and out of it for "step back" (as `OwnScanArrows`
/// say which way to walk). The same sign, small, stands by the word.
/// Arrowheads at the work's corners went before it for a day, and
/// sketches of a frame to reach, arrows at its sides and a disc in its
/// middle (Mateusz 2026-12-06 20:42 UTC, of arrows at the sides: "nie
/// jestem przekonany czy nie zbyt podobne do przejdź w lewo / prawo";
/// 20:49, of these in a sketch: "D, ale strzałki większe. Rozumiem że
/// animowane. Takie same strzałki trzeba dać przy podpisie").
struct OwnStepSign: View {
    /// Into the picture: come nearer.
    let nearer: Bool
    var colour: Color = .white
    /// Over a picture: with a shade about each arrowhead.
    var shaded = true

    /// One arrowhead: its two ends, its tip, which of the three it is,
    /// counted the way they are lit, and how thick its line is.
    struct Mark: Equatable {
        var from: CGPoint
        var tip: CGPoint
        var to: CGPoint
        var step: Int
        var line: CGFloat
    }

    /// The sign over the work, and by the word (points).
    static let large = CGSize(width: 92, height: 96)
    static let small = CGSize(width: 24, height: 24)

    /// Each arrowhead from the far one to the near: half its width (of
    /// the sign's), where its middle is (of the sign's height) and how
    /// thick its line is (of the nearest's); how deep one is, of half
    /// its width; the nearest's line, of the sign's width.
    static let halves: [CGFloat] = [0.22, 0.34, 0.5]
    static let heights: [CGFloat] = [0.14, 0.42, 0.79]
    static let lines: [CGFloat] = [0.7, 0.85, 1]
    static let deep: CGFloat = 0.62
    static let line: CGFloat = 0.065

    /// The arrowheads in a sign of `size`: the far one at the top, all
    /// pointing up (into the picture: `nearer`) or down, and lit from
    /// the near one to the far or from the far one to the near.
    static func marks(nearer: Bool, in size: CGSize) -> [Mark] {
        guard size.width > 0, size.height > 0 else { return [] }
        let thick: CGFloat = max(1.5, size.width * line)
        let room: CGFloat = size.width - thick
        var marks: [Mark] = []
        for row in 0 ..< 3 {
            let half: CGFloat = halves[row] * room
            let middle: CGFloat = heights[row] * size.height
            let point: CGFloat = (nearer ? -0.5 : 0.5) * deep * half
            marks.append(Mark(
                from: CGPoint(x: size.width / 2 - half, y: middle - point),
                tip: CGPoint(x: size.width / 2, y: middle + point),
                to: CGPoint(x: size.width / 2 + half, y: middle - point),
                step: nearer ? 2 - row : row,
                line: max(1.5, thick * lines[row])
            ))
        }
        return marks
    }

    /// Where the large sign stands in a picture of `size`: the middle of
    /// the work (`corners`, 0–1 on the picture), and within the picture
    /// where the work is half out of it.
    static func place(_ corners: [CGPoint], in size: CGSize) -> CGPoint? {
        let across: CGFloat = large.width / 2 + 8, down: CGFloat = large.height / 2 + 8
        guard corners.count == 4, size.width > 2 * across, size.height > 2 * down else { return nil }
        let x: CGFloat = corners.map(\.x).reduce(0, +) / 4 * size.width
        let y: CGFloat = corners.map(\.y).reduce(0, +) / 4 * size.height
        return CGPoint(x: min(max(x, across), size.width - across), y: min(max(y, down), size.height - down))
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { time in
            let phase = time.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            Canvas { context, size in
                for mark in Self.marks(nearer: nearer, in: size) {
                    var path = Path()
                    path.move(to: mark.from)
                    path.addLine(to: mark.tip)
                    path.addLine(to: mark.to)
                    context.stroke(
                        path, with: .color(colour.opacity(OwnScanArrows.lit(mark.step, at: phase))),
                        style: StrokeStyle(lineWidth: mark.line, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .shadow(color: .black.opacity(shaded ? 0.55 : 0), radius: 4)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The colour chart beside the work, found: a green line round its
/// patches and a small tick on the line's corner (Mateusz 2026-12-07
/// 21:03 UTC, of the large tick that stood on the chart from 19:03:
/// "Karta koloru - mało czytelne. Trzeba jednak zaznaczyć samą kartę";
/// K of the four he was shown). The line stands a little off the patches
/// and is steadied as the work's corners are (`OwnOutlineShown`).
struct OwnChartMark: View {
    /// The corners of the chart's patches (0–1 on the picture).
    let corners: [CGPoint]
    /// How the phone is held (`OwnScanLook.quarter`): the tick is turned
    /// to be read.
    let quarter: Int
    let size: CGSize

    /// How far off the patches the line is drawn, how wide it is, and
    /// how large the tick's disc is (points).
    static let gap: CGFloat = 4
    static let line: CGFloat = 3
    static let tick: CGFloat = 24

    /// `corners` each `gap` further from the chart's middle.
    static func apart(_ corners: [CGPoint], in size: CGSize) -> [CGPoint] {
        guard corners.count == 4, size.width > 0, size.height > 0 else { return corners }
        let x = corners.map(\.x).reduce(0, +) / 4, y = corners.map(\.y).reduce(0, +) / 4
        return corners.map {
            CGPoint(x: $0.x + ($0.x > x ? gap : -gap) / size.width, y: $0.y + ($0.y > y ? gap : -gap) / size.height)
        }
    }

    /// Where the tick stands (points): on the line's corner furthest to
    /// the right and down the screen, whole within the picture.
    static func place(_ corners: [CGPoint], in size: CGSize) -> CGPoint {
        let line = apart(corners, in: size).map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let corner = line.max { $0.x + $0.y < $1.x + $1.y } ?? .zero
        let room = tick / 2 + 4
        return CGPoint(
            x: min(max(corner.x, room), max(room, size.width - room)),
            y: min(max(corner.y, room), max(room, size.height - room))
        )
    }

    var body: some View {
        let apart = Self.apart(corners, in: size)
        ZStack {
            OutlineShape(corners: apart)
                .stroke(.black.opacity(0.75), style: StrokeStyle(lineWidth: Self.line + 2.5, lineJoin: .round))
            OutlineShape(corners: apart)
                .stroke(OwnScanLook.good, style: StrokeStyle(lineWidth: Self.line, lineJoin: .round))
            Image(systemName: "checkmark")
                .font(.system(size: Self.tick * 0.5, weight: .bold))
                .foregroundStyle(.black.opacity(0.85))
                .rotationEffect(.degrees(Double(quarter) * 90))
                .frame(width: Self.tick, height: Self.tick)
                .background(OwnScanLook.good, in: Circle())
                .overlay(Circle().strokeBorder(.black.opacity(0.75), lineWidth: 1.25))
                .position(Self.place(corners, in: size))
        }
        .shadow(color: .black.opacity(0.3), radius: 3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Karta koloru rozpoznana")
    }
}

/// The way round the work seen from above: the work as a bar at the top,
/// the place in front of it at the bottom, and up the arc to either side
/// the stretch where that side's photograph is taken; a dot goes along
/// the arc as the phone goes round the work, with a line from it to the
/// work it aims at. The same drawing through the whole scan (Mateusz
/// 2026-11-16 15:02 UTC, of the plan that was under the first photograph
/// only: "nie ma swojej kontynuacji na kolejnych ekranach"). A stretch
/// turns green when its side has its photograph, whichever comes first,
/// and every side photograph leaves a small mark where it was taken
/// (the one arc, 2026-11-18).
struct OwnScanPlan: View {
    /// The photograph from the front is taken.
    let front: Bool
    /// The left side has its photograph, and the right.
    var left = false
    var right = false
    /// From how far to the side the side photographs were taken.
    var shots: [Double] = []
    /// How much of the way to the left and to the right he has walked
    /// (degrees from the front): so much of it is green.
    var filled = [0.0, 0.0]
    /// Where the phone stands, in degrees to the side of the work; nil
    /// before the first photograph.
    let angle: Double?
    /// It stands where a photograph is being taken.
    let matched: Bool

    /// How far round the drawn arc the side places are, in degrees: the
    /// way is drawn wider than it is, to be read.
    static let spread = 58.0
    /// The dot goes this far beyond the side places.
    static let most = OwnScanView.side * 1.25
    /// Where the work's bar is from the top, and how much room the place
    /// in front has under it.
    static let top = 5.0
    static let foot = 17.0

    /// Where `degrees` to the side of the work is on a plan of `size`.
    static func place(_ degrees: Double, in size: CGSize) -> CGPoint {
        let turn = max(-most, min(most, degrees)) / OwnScanView.side * spread * .pi / 180
        return CGPoint(
            x: Double(size.width) * (0.5 + 0.46 * sin(turn)),
            y: top + (Double(size.height) - top - foot) * cos(turn)
        )
    }

    /// The arc between two places.
    static func way(from: Double, to: Double, in size: CGSize) -> Path {
        var path = Path()
        let steps = 24
        for step in 0 ... steps {
            let point = place(from + (to - from) * Double(step) / Double(steps), in: size)
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    /// How a side's stretch is drawn: green with its photograph taken or
    /// being taken, bright once the first photograph is, faint before.
    private func stretch(left side: Bool) -> Color {
        let here = matched && front && angle.map { ($0 < 0) == side } == true
        if (side ? left : right) || here { return OwnScanLook.good }
        return .white.opacity(front ? 0.9 : 0.4)
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let work = CGPoint(x: size.width / 2, y: Self.top)
            let before = Self.place(0, in: size)
            Self.way(from: -Self.most, to: Self.most, in: size)
                .stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .shadow(color: .black.opacity(0.5), radius: 2)
            // Where a side's photograph is taken: from 22° to 38°.
            ForEach([true, false], id: \.self) { side in
                let to: Double = side ? -1 : 1
                Self.way(from: to * OwnScanView.near.lowerBound, to: to * OwnScanView.near.upperBound, in: size)
                    .stroke(stretch(left: side), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .shadow(color: .black.opacity(0.35), radius: 2)
            }
            // The way fills up as he walks it, as the ring does when a
            // face is first shown to the phone (Mateusz 2026-11-18 16:11
            // UTC): thin up to where a side's photograph is taken, and
            // as wide as that place within it.
            ForEach([true, false], id: \.self) { side in
                let to: Double = side ? -1 : 1
                let far = min(filled[side ? 0 : 1], OwnScanView.near.upperBound)
                let band = OwnScanView.near.lowerBound
                if far > 0.5 {
                    Self.way(from: 0, to: to * min(far, band), in: size)
                        .stroke(OwnScanLook.good, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                }
                if far > band {
                    Self.way(from: to * band, to: to * far, in: size)
                        .stroke(OwnScanLook.good, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                }
            }
            // From where he stands (before the first photograph: is to
            // stand) to the work he aims at.
            let from = angle.map { Self.place($0, in: size) } ?? before
            Path { path in
                path.move(to: from)
                path.addLine(to: work)
            }
            .stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
            .shadow(color: .black.opacity(0.5), radius: 2)
            // The work.
            Capsule().fill(.white)
                .frame(width: size.width * 0.3, height: 5)
                .position(work)
                .shadow(color: .black.opacity(0.5), radius: 2)
            mark.position(before)
            // Where each side photograph was taken.
            ForEach(Array(shots.enumerated()), id: \.offset) { _, shot in
                Circle().fill(.white)
                    .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 0.5))
                    .frame(width: 5, height: 5)
                    .position(Self.place(shot, in: size))
            }
            if let angle {
                // The phone.
                Circle().fill(.white)
                    .frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.6), radius: 3)
                    .position(Self.place(angle, in: size))
                    .animation(.linear(duration: 0.1), value: angle)
            }
        }
        .animation(.easeOut(duration: 0.2), value: matched)
        .animation(.easeOut(duration: 0.25), value: left)
        .animation(.easeOut(duration: 0.25), value: right)
        .accessibilityHidden(true)
    }

    /// The place in front of the work: where the first photograph is
    /// taken from, or was.
    private var mark: some View {
        ZStack {
            Circle().fill(front ? OwnScanLook.good : .black.opacity(0.45))
            Circle().strokeBorder(front || matched ? OwnScanLook.good : .white, lineWidth: front ? 2 : 3)
            if front { Image(systemName: "checkmark").font(.system(size: 11, weight: .heavy)).foregroundStyle(.black) }
        }
        .frame(width: front ? 22 : 34, height: front ? 22 : 34)
        .shadow(color: .black.opacity(0.4), radius: 2)
    }
}

/// The two lines under the camera's picture.
struct OwnScanCaption: View {
    let look: OwnScanLook
    /// The photograph being taken, if one is.
    var taking: OwnShotTaking.Kind? = nil

    var body: some View {
        Text(bound: look.said(taking: taking))
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(0.9))
            .multilineTextAlignment(.center)
            .frame(minHeight: 40)
        // With the phone on its side these would lie sideways: they are
        // said over the picture, turned.
        .opacity(look.quarter == 0 ? 1 : 0)
        .animation(.easeInOut(duration: 0.3), value: look.quarter)
    }
}

/// Where he pointed at a work in the camera's picture (0–1 across and
/// down it); each pointing is its own.
struct OwnAim: Equatable {
    var at: CGPoint
    var id = UUID()
}

/// The mark of a pointing: a ring that closes on the point and goes.
struct OwnAimRing: View {
    @State private var gone = false

    var body: some View {
        Circle()
            .stroke(.white, lineWidth: 2)
            .shadow(color: .black.opacity(0.5), radius: 2)
            .frame(width: 64, height: 64)
            .scaleEffect(gone ? 0.7 : 1.15)
            .opacity(gone ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 0.8)) { gone = true } }
    }
}

/// The work's outline as it is drawn before the first photograph. What
/// the camera finds trembles from look to look and now and then jumps to
/// a shade or an inner edge and back (Mateusz 2026-12-07 19:03 UTC:
/// "Teraz bardzo skacze"): the drawn one leaves a tremble out, goes after
/// a real move part of the way at every look, and stands still while the
/// phone is held for the photograph. Only what is drawn: what the camera
/// asks of him goes by what it found.
struct OwnOutlineShown: Equatable {
    private(set) var corners: [CGPoint]?

    /// A corner moved less than this is trembling (of the picture's side).
    static let still = 0.012
    /// Past this the camera has gone to another work, or the phone to
    /// another place: the outline is there at once.
    static let leap = 0.15
    /// How much of the way to what the camera found it goes at a look.
    static let follows = 0.4
    /// How long the drawing takes from one place to the next (seconds).
    static let glide = 0.2
    /// How far off the work its corners are drawn (points), and how much
    /// of a side each has.
    static let gap: CGFloat = 12
    static let arm = 0.15

    /// `corners` (0–1 on a picture of `size` points) each `gap` further
    /// from the work's middle, across and down: the marks stand off the
    /// work, and one a little out of place no longer shows as that.
    static func apart(_ corners: [CGPoint], in size: CGSize) -> [CGPoint] {
        guard corners.count == 4, size.width > 0, size.height > 0 else { return corners }
        let x = corners.map(\.x).reduce(0, +) / 4, y = corners.map(\.y).reduce(0, +) / 4
        return corners.map {
            CGPoint(x: $0.x + ($0.x > x ? gap : -gap) / size.width, y: $0.y + ($0.y > y ? gap : -gap) / size.height)
        }
    }

    /// The camera looked: `found` is the work's outline, or none; `held`:
    /// the phone is held as the photograph needs.
    mutating func see(_ found: [CGPoint]?, held: Bool) {
        guard let found, found.count == 4 else {
            corners = nil
            return
        }
        guard let old = corners, old.count == 4 else {
            corners = found
            return
        }
        let moved = zip(old, found).map { Double(hypot($0.x - $1.x, $0.y - $1.y)) }.max() ?? 0
        if moved > Self.leap {
            corners = found
        } else if !held, moved >= Self.still {
            let part = CGFloat(Self.follows)
            corners = zip(old, found).map { CGPoint(x: $0.x + ($1.x - $0.x) * part, y: $0.y + ($1.y - $0.y) * part) }
        }
    }
}

/// Four corners as one value a drawing can pass through on its way from
/// one outline to the next.
struct OutlineCorners: VectorArithmetic {
    var values = [Double](repeating: 0, count: 8)

    init() {}

    init(_ corners: [CGPoint]) {
        for (index, corner) in corners.prefix(4).enumerated() {
            values[index * 2] = Double(corner.x)
            values[index * 2 + 1] = Double(corner.y)
        }
    }

    var corners: [CGPoint] {
        (0 ..< 4).map { CGPoint(x: values[$0 * 2], y: values[$0 * 2 + 1]) }
    }

    static var zero: OutlineCorners { OutlineCorners() }

    static func + (a: OutlineCorners, b: OutlineCorners) -> OutlineCorners {
        var sum = a
        for index in sum.values.indices { sum.values[index] += b.values[index] }
        return sum
    }

    static func - (a: OutlineCorners, b: OutlineCorners) -> OutlineCorners {
        var difference = a
        for index in difference.values.indices { difference.values[index] -= b.values[index] }
        return difference
    }

    mutating func scale(by factor: Double) {
        for index in values.indices { values[index] *= factor }
    }

    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
}

/// An outline through four corners given as fractions of the view.
struct OutlineShape: Shape {
    var corners: [CGPoint]
    /// Nil, the outline whole; else only its corners, each with so much
    /// of its two sides (0–0.5).
    var marks: Double? = nil

    var animatableData: OutlineCorners {
        get { OutlineCorners(corners) }
        set { if corners.count == 4 { corners = newValue.corners } }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = corners.first else { return path }
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height) }
        if let marks {
            let places = corners.map(point)
            for (index, corner) in places.enumerated() {
                let before = places[(index + places.count - 1) % places.count]
                let after = places[(index + 1) % places.count]
                path.move(to: CGPoint(x: corner.x + (before.x - corner.x) * marks, y: corner.y + (before.y - corner.y) * marks))
                path.addLine(to: corner)
                path.addLine(to: CGPoint(x: corner.x + (after.x - corner.x) * marks, y: corner.y + (after.y - corner.y) * marks))
            }
            return path
        }
        path.move(to: point(first))
        for corner in corners.dropFirst() { path.addLine(to: point(corner)) }
        path.closeSubpath()
        return path
    }
}

/// The shutter, for when the photograph does not take itself.
struct OwnShutter: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4).frame(width: 78, height: 78)
                Circle().fill(.white).frame(width: 64, height: 64)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Zrób zdjęcie")
    }
}
