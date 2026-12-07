import SwiftUI

/// The scan of an own work explained before the first one (Mateusz
/// 2026-12-07 15:03 UTC: "Przygotuj animację z krótką instrukcją jak
/// wykonać skanowanie dzieła. Krok po kroku."): the camera's own helper
/// played as a scene on the demo's wall (`OwnScanOverlay`, as the
/// screenshots' `OwnScanSketch` shows it), a step at a time, over the
/// parts every guide has (`GuideFooter`). A step goes on to the next by
/// itself and by "Dalej"; "Pomiń" and the last step's "Zaczynam" open the
/// camera. Shown once by itself (`GuideSeen`) and again from the camera's
/// "?". No camera runs under it.
struct OwnScanIntro: View {
    /// Leaves the steps (the back arrow at the top left).
    let close: () -> Void
    /// To the camera.
    let done: () -> Void

    /// What `GuideSeen` keeps it under.
    static let name = "scan"

    static let steps: [GuideStep] = [
        GuideStep(title: "Przygotuj dzieło", line: "Zadbaj o równe światło. Jeśli masz kartę koloru, połóż ją obok dzieła."),
        GuideStep(title: "Stań na wprost", line: "Pokaż całe dzieło. Aparat powie, czy podejść bliżej, czy się odsunąć."),
        GuideStep(title: "Nie ruszaj telefonu", line: "Pierwsze zdjęcie robi się samo. Trwa około czterech sekund."),
        GuideStep(title: "Obejdź dzieło łukiem", line: "Przejdź w lewo, potem w prawo, celując w dzieło. Zdjęcia z boków zrobią się same."),
        GuideStep(title: "Poczekaj na błysk", line: "Na końcu lampa czasem błyśnie. Trzymaj telefon nieruchomo, aż kółko się zamknie."),
        GuideStep(title: "Sprawdź kadr i jasność", line: "Popraw narożniki, ustaw jasność i dodaj opis. Gotowe."),
    ]

    /// How long each step plays before the next comes by itself (seconds).
    static let lasts: [Double] = [4.0, 6.2, 5.0, 8.6, 5.8, 6.4]

    /// `-guideStep 3 -guideAt 2.5`: that step held at that second of it,
    /// for a screenshot.
    static let launched: (step: Int, at: Double)? = {
        guard let step = UserDefaults.standard.string(forKey: "guideStep").flatMap({ Int($0) }),
              steps.indices.contains(step)
        else { return nil }
        return (step, UserDefaults.standard.string(forKey: "guideAt").flatMap { Double($0) } ?? 0)
    }()

    @State private var index = OwnScanIntro.launched?.step ?? 0
    /// When the step shown began.
    @State private var began = Date.now.addingTimeInterval(-(OwnScanIntro.launched?.at ?? 0))
    /// The last step's rounds: it plays again while he reads.
    @State private var round = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                top
                Spacer(minLength: 12)
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: Self.launched != nil)) { now in
                    OwnScanIntroStage(
                        moment: Self.moment(index, at: Self.launched?.at ?? now.date.timeIntervalSince(began)),
                        began: began
                    )
                }
                // As the camera's picture is: across the whole screen, square.
                .aspectRatio(3 / 4, contentMode: .fit)
                .clipped()
                .accessibilityHidden(true)
                Spacer(minLength: 16)
                GuideFooter(steps: Self.steps, index: index, skip: finish, next: next)
            }
        }
        .environment(\.colorScheme, .dark)
        .task(id: [index, round]) {
            guard Self.launched == nil else { return }
            try? await Task.sleep(for: .seconds(Self.lasts[index]))
            guard !Task.isCancelled else { return }
            if index < Self.steps.count - 1 {
                show(index + 1)
            } else {
                began = .now
                round += 1
            }
        }
    }

    private var top: some View {
        HStack {
            Button(action: close) {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel("Zamknij")
            Spacer()
            Text(bound: "Jak skanować")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .glassEffect()
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 4)
    }

    private func show(_ step: Int) {
        began = .now
        index = step
    }

    private func next() {
        if index < Self.steps.count - 1 { show(index + 1) } else { finish() }
    }

    private func finish() {
        GuideSeen.mark(Self.name)
        done()
    }

    // MARK: What each step shows

    /// 0 to 1, slow at both ends.
    static func ease(_ x: Double) -> Double {
        let x = min(1, max(0, x))
        return x * x * (3 - 2 * x)
    }

    /// The photograph of `kind` begun `start` seconds into the step, as it
    /// is at `t`: nil before it and once it is taken.
    static func taking(_ kind: OwnShotTaking.Kind, from start: Double, at t: Double) -> OwnScanMoment.Taking? {
        guard t >= start else { return nil }
        var begun = start
        for (part, time) in kind.parts.enumerated() {
            if t < begun + time { return .init(kind: kind, part: part, since: begun) }
            begun += time
        }
        return nil
    }

    /// The side photographs' places, as the camera takes them: one in
    /// passing and one where the side ends.
    static let passing = 12.6
    static let side = 29.4

    /// The first photograph's step: from when the phone is held as the
    /// photograph needs, and from when the photograph is taken (the ring
    /// counts the two as one, from four).
    static let held = 0.4
    static let first = held + OwnShotRing.time
    /// How far into the flash's photograph the lamp flashes (seconds).
    static let lit = 0.5

    /// Where the colour chart hangs on the demo's wall (fractions of the
    /// photograph, as the camera's outline of it goes).
    static let chart: [[Double]] = [[0.62, 0.10], [0.86, 0.10], [0.86, 0.195], [0.62, 0.195]]

    /// What the scene is `t` seconds into `step`.
    static func moment(_ step: Int, at t: Double) -> OwnScanMoment {
        var moment = OwnScanMoment()
        switch step {
        case 0:
            // The work on its wall, a colour chart beside it: nothing asked yet.
            break
        case 1:
            // Too far, then too near, then where the work fills the picture.
            moment.zoom = 0.5 + 1.3 * ease((t - 1.6) / 1.0) - 0.8 * ease((t - 4.0) / 1.0)
            // The ring waits for the next step, which is about it.
            moment.advice = moment.zoom < 0.85 ? .nearer : moment.zoom > 1.12 ? .farther : t > 4 ? .hold : .nearer
        case 2:
            // The first photograph, then round the work.
            let photograph = OwnShotTaking.Kind.front
            if t < first + photograph.time {
                moment.advice = .hold
                if t >= held { moment.held = held }
                moment.taking = taking(photograph, from: first, at: t)
            } else {
                moment.walking = true
            }
        case 3:
            // To the left, a photograph in passing and one at the end; then to the right.
            moment.walking = true
            if t < 0.8 {
                break
            } else if t < 3.4 {
                moment.stands = -side * ease((t - 0.8) / 2.6)
                moment.advice = .go(left: true)
                if moment.stands <= -passing { moment.shots = [-passing] }
            } else if t < 4.0 {
                moment.stands = -side
                moment.advice = .hold
                moment.taking = taking(.side, from: 3.4, at: t)
                moment.shots = moment.taking == nil ? [-passing, -side] : [-passing]
            } else {
                moment.stands = -side + (side + 22) * ease((t - 4.2) / 3.8)
                moment.advice = .go(left: false)
                moment.shots = moment.stands >= passing ? [-passing, -side, passing] : [-passing, -side]
            }
        case 4:
            // The last side's photograph and, after it, the room's and the flash's.
            moment.walking = true
            moment.stands = 22 + (side - 22) * ease(t / 0.8)
            moment.shots = [-passing, -side, passing]
            if t < 0.8 {
                moment.advice = .go(left: false)
            } else {
                let photograph = OwnShotTaking.Kind.last
                moment.advice = .hold
                moment.taking = taking(photograph, from: 0.9, at: t)
                if t >= 0.9 + (photograph.parts.first ?? 0) { moment.shots.append(side) }
                // Its last part is the flash's photograph.
                let flash = 0.9 + photograph.parts.dropLast().reduce(0, +) + lit
                if t >= flash {
                    let gone = max(0, 1 - (t - flash) / 0.5)
                    moment.flash = gone * gone
                }
            }
        default:
            // The work's corners, one of them out of place and set right; then
            // the scan and how light it is.
            if t < 2.8 {
                moment.corner = 1 - ease((t - 0.9) / 1.0)
            } else {
                moment.scan = 0.5 + 0.3 * (ease((t - 3.6) / 0.8) - ease((t - 4.9) / 0.8))
            }
        }
        return moment
    }
}

/// One moment of the scan's guide: where the phone stands before the
/// demo's wall and what the camera's helper says there.
struct OwnScanMoment: Equatable {
    /// A photograph being taken: which, its part, and at what second of
    /// the step that part began.
    struct Taking: Equatable {
        var kind: OwnShotTaking.Kind
        var part: Int
        var since: Double
    }

    /// Where the phone stands (degrees to the side of the work).
    var stands = 0.0
    /// How large the wall shows: the phone too far from it, or too near.
    var zoom = 1.0
    /// The first photograph is taken: the ones from the sides now.
    var walking = false
    /// From where the side photographs so far were taken.
    var shots: [Double] = []
    /// What the helper asks. `.either` before the first photograph asks nothing.
    var advice = OwnScanAdvice.either
    /// At what second of the step the phone began to be held as the photograph needs.
    var held: Double?
    var taking: Taking?
    /// How bright the lamp's flash is over the picture (0–1).
    var flash = 0.0
    /// "Kadr": how far one corner is out of place (0–1), a finger setting it right.
    var corner: Double?
    /// "Skan gotowy": the scan, and where its brightness stands (0–1).
    var scan: Double?
}

/// The guide's picture at one moment: the wall as the phone sees it from
/// there under the camera's own overlay, and from above where the phone
/// stands; at the end the work's corners and the scan.
struct OwnScanIntroStage: View {
    let moment: OwnScanMoment
    /// When the step began: what the moment's seconds count from.
    let began: Date

    private var look: OwnScanLook {
        let zoom = moment.zoom
        func zoomed(_ point: CGPoint) -> CGPoint {
            CGPoint(x: 0.5 + (point.x - 0.5) * zoom, y: 0.5 + (point.y - 0.5) * zoom)
        }
        let front = DemoOwn.outer.map { CGPoint(x: $0[0], y: $0[1]) }
        var look = OwnScanLook(number: moment.walking ? 2 : 1)
        look.live = OwnScanView.seen(front, from: moment.stands).map(zoomed)
        look.advice = moment.advice
        if moment.walking {
            var arc = OwnScanArc()
            for shot in moment.shots { arc.took(shot) }
            arc.walked(to: moment.stands)
            look.left = arc.done(left: true)
            look.right = arc.done(left: false)
            look.shots = arc.taken
            look.filled = [arc.filled(left: true), arc.filled(left: false)]
            look.angle = moment.stands
        } else {
            // A colour chart on the wall over the work, found.
            look.chart = OwnScanIntro.chart.map { zoomed(CGPoint(x: $0[0], y: $0[1])) }
        }
        return look
    }

    private var taking: OwnShotTaking? {
        moment.taking.map { OwnShotTaking(kind: $0.kind, part: $0.part, since: began.addingTimeInterval($0.since)) }
    }

    var body: some View {
        ZStack {
            Color(red: 0.84, green: 0.80, blue: 0.73)
            if let light = moment.scan {
                scan(light)
            } else {
                if let wall = OwnScanIntroWall.shared.wall(from: moment.stands) {
                    Image(uiImage: wall).resizable().scaledToFill().scaleEffect(moment.zoom)
                }
                if let corner = moment.corner {
                    corners(corner)
                } else {
                    OwnScanOverlay(
                        look: look, holding: moment.held.map { began.addingTimeInterval($0) }, taking: taking,
                        coming: moment.walking ? .side : .front
                    )
                    OwnScanIntroAbove(
                        stands: moment.stands, away: moment.zoom, walking: moment.walking, shots: moment.shots
                    )
                    .frame(width: 104, height: 104)
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    if moment.flash > 0 {
                        Color.white.opacity(0.85 * moment.flash)
                    }
                }
            }
        }
    }

    /// "Kadr": the work's four corners on the photograph, one of them out
    /// of place and a finger setting it right.
    private func corners(_ out: Double) -> some View {
        GeometryReader { geo in
            let work = DemoOwn.work.enumerated().map { at, corner in
                CGPoint(x: corner[0] + (at == 1 ? 0.045 * out : 0), y: corner[1] - (at == 1 ? 0.06 * out : 0))
            }
            ZStack {
                Color.black.opacity(0.25)
                OutlineShape(corners: work, marks: 0.2)
                    .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .shadow(color: .black.opacity(0.45), radius: 3)
                // Rests on the corner, drags it to its place, lets go.
                GuideFinger(press: out > 0.001 && out < 0.999 ? 1 : 0)
                    .position(x: work[1].x * geo.size.width + 14, y: work[1].y * geo.size.height + 18)
            }
        }
    }

    /// "Skan gotowy": the work alone, and how light it is under it.
    private func scan(_ light: Double) -> some View {
        ZStack {
            Color.black
            VStack(spacing: 22) {
                if let work = OwnScanIntroWall.shared.scan {
                    Image(uiImage: work).resizable().scaledToFit()
                        .brightness((light - 0.5) * 0.35)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                HStack(spacing: 14) {
                    Image(systemName: "cloud.fill").foregroundStyle(Color(red: 0.72, green: 0.82, blue: 0.98))
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.28)).frame(height: 4)
                            Circle().fill(.white).frame(width: 26, height: 26)
                                .offset(x: (geo.size.width - 26) * light)
                        }
                        .frame(maxHeight: .infinity)
                    }
                    .frame(height: 26)
                    Image(systemName: "sun.max.fill").foregroundStyle(OwnScanLook.wait)
                }
                .padding(.horizontal, 8)
            }
            .padding(28)
        }
    }
}

/// The room from above: the wall, the work on it, the phone where it
/// stands and what it sees of the work; once he walks, the way round the
/// work and how much of it is done.
struct OwnScanIntroAbove: View {
    /// Degrees to the side of the work.
    let stands: Double
    /// How large the work shows in the camera's picture: the smaller, the
    /// further away the phone is.
    let away: Double
    let walking: Bool
    let shots: [Double]

    var body: some View {
        Canvas { context, size in
            let width = Double(size.width), unit = width / 104
            let middle = width / 2, wall = 24 * unit, half = 19 * unit, reach = 46 * unit
            let span = OwnScanIntro.side * .pi / 180
            func place(_ angle: Double, _ distance: Double) -> CGPoint {
                CGPoint(x: middle + distance * sin(angle), y: wall + distance * cos(angle))
            }
            var line = Path()
            line.move(to: CGPoint(x: 10 * unit, y: wall))
            line.addLine(to: CGPoint(x: width - 10 * unit, y: wall))
            context.stroke(line, with: .color(.white.opacity(0.5)), lineWidth: 1.5 * unit)
            let work = CGRect(x: middle - half, y: wall - 2.5 * unit, width: half * 2, height: 5 * unit)
            context.fill(Path(roundedRect: work, cornerRadius: 1.5 * unit), with: .color(Color(red: 0.84, green: 0.67, blue: 0.33)))
            if walking {
                func way(_ from: Double, _ to: Double) -> Path {
                    var path = Path()
                    let steps = 24
                    for step in 0 ... steps {
                        let point = place(from + (to - from) * Double(step) / Double(steps), reach)
                        if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                    return path
                }
                context.stroke(way(-span, span), with: .color(.white.opacity(0.4)), style: StrokeStyle(lineWidth: 1.5 * unit, lineCap: .round))
                let left = shots.min().map { min($0, 0) } ?? 0, right = shots.max().map { max($0, 0) } ?? 0
                if right > left {
                    context.stroke(
                        way(left * .pi / 180, right * .pi / 180), with: .color(OwnScanLook.good),
                        style: StrokeStyle(lineWidth: 2.5 * unit, lineCap: .round)
                    )
                }
            }
            // The further away, the smaller the work shows.
            let distance = reach / min(max(away, 0.55), 1.9)
            let angle = stands * .pi / 180
            let phone = place(angle, distance)
            for end in [middle - half, middle + half] {
                var sight = Path()
                sight.move(to: phone)
                sight.addLine(to: CGPoint(x: end, y: wall + 2.5 * unit))
                context.stroke(sight, with: .color(.white.opacity(0.3)), lineWidth: unit)
            }
            context.translateBy(x: phone.x, y: phone.y)
            context.rotate(by: .radians(-angle))
            let shape = CGRect(x: -7 * unit, y: -2.5 * unit, width: 14 * unit, height: 5 * unit)
            context.fill(Path(roundedRect: shape, cornerRadius: 1.5 * unit), with: .color(.white))
        }
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) {
            Text(bound: "widok z góry")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.bottom, 7)
        }
        .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.18)))
    }
}

/// The demo's wall as it shows from the side, for the angles just shown
/// (the photograph is made once: `DemoOwn.photo` draws it anew at every
/// call), a colour chart on it beside the work, and the work cut out of
/// it as the scan gives it.
@MainActor
final class OwnScanIntroWall {
    static let shared = OwnScanIntroWall()

    private lazy var photo = DemoOwn.photo().map { OwnScanIntroWall.charted($0) }
    private var kept: [Int: UIImage] = [:]
    private var order: [Int] = []

    /// The work alone, without its glare.
    private(set) lazy var scan: UIImage? = DemoOwn.photo(glare: 0).map { OwnPicture.cut($0, corners: DemoOwn.work) }

    /// A colour chart's twenty-four patches, about as they look.
    private static let patches: [[Double]] = [
        [115, 82, 68], [194, 150, 130], [98, 122, 157], [87, 108, 67], [133, 128, 177], [103, 189, 170],
        [214, 126, 44], [80, 91, 166], [193, 90, 99], [94, 60, 108], [157, 188, 64], [224, 163, 46],
        [56, 61, 150], [70, 148, 73], [175, 54, 60], [231, 199, 31], [187, 86, 149], [8, 133, 161],
        [243, 243, 242], [200, 200, 200], [160, 160, 160], [122, 122, 121], [85, 85, 85], [52, 52, 52],
    ]

    /// `photo`, the demo's wall, with a colour chart hung where the
    /// camera's outline of one goes (`OwnScanIntro.chart`).
    static func charted(_ photo: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = photo.scale
        return UIGraphicsImageRenderer(size: photo.size, format: format).image { context in
            photo.draw(at: .zero)
            let w = Double(photo.size.width), h = Double(photo.size.height)
            let corners = OwnScanIntro.chart
            let card = CGRect(
                x: corners[0][0] * w, y: corners[0][1] * h,
                width: (corners[1][0] - corners[0][0]) * w, height: (corners[2][1] - corners[0][1]) * h
            ).insetBy(dx: 0.004 * w, dy: 0.004 * w)
            let cg = context.cgContext
            cg.saveGState()
            cg.setShadow(
                offset: CGSize(width: 0.004 * w, height: 0.007 * w), blur: 0.01 * w,
                color: UIColor.black.withAlphaComponent(0.3).cgColor
            )
            UIColor(white: 0.13, alpha: 1).setFill()
            UIBezierPath(roundedRect: card, cornerRadius: 0.005 * w).fill()
            cg.restoreGState()
            let columns = 6, rows = 4
            let gap = 0.004 * w
            let wide = (Double(card.width) - gap * Double(columns + 1)) / Double(columns)
            let tall = (Double(card.height) - gap * Double(rows + 1)) / Double(rows)
            for (at, patch) in patches.enumerated() {
                let column = at % columns, row = at / columns
                UIColor(red: patch[0] / 255, green: patch[1] / 255, blue: patch[2] / 255, alpha: 1).setFill()
                UIBezierPath(
                    roundedRect: CGRect(
                        x: Double(card.minX) + gap + Double(column) * (wide + gap),
                        y: Double(card.minY) + gap + Double(row) * (tall + gap), width: wide, height: tall
                    ),
                    cornerRadius: 0.0015 * w
                ).fill()
            }
        }
    }

    /// The wall from `degrees` to the side, to half a degree.
    func wall(from degrees: Double) -> UIImage? {
        let key = Int((degrees * 2).rounded())
        if let image = kept[key] { return image }
        guard let photo = photo, let image = OwnScanSketch.wall(photo, from: Double(key) / 2) else { return nil }
        kept[key] = image
        order.append(key)
        if order.count > 6 { kept[order.removeFirst()] = nil }
        return image
    }
}
