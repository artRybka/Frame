import SwiftUI

/// Behind the empty Szukaj, soft glows that come and go on their own: each
/// is born somewhere, swells, wanders and changes its shape (a few slowly
/// turning lobes), and fades again after some ten seconds, so two to five
/// are lit at a time. Their colours are a few palettes passing into one
/// another. Once works are found the glows take the colours of the works
/// coming in and stay under them (Mateusz 2026-12-03:
/// "przenikające się delikatnie łuny … muszą delikatnie zanikać gdy
/// pojawiają się wyniki"; 10:35, after 1.145.510 glowed with works'
/// edges: "słabsze, zdecydowanie bardziej rozlane … przygotować kilka
/// palet które będą się przenikać", "zdecydowanie wolniej zanikające";
/// 11:07: "muszą się zmieniać, wyglądać naturalniej i organicznie. Raz 3,
/// potem dochodzą 2 kolejne … środek nie musi być zawsze aż tak pusty";
/// 11:28, the sketch kept: "niech gasną przez 10 sekund. Mogą wtedy też
/// brać kolory z miniatur które przychodzą"; 12:30: "łuny z wyników
/// wyglądają fajnie. zostawmy je bez limitu 10s": they stay, drawn less
/// often among the works; 13:40: fainter there on paper, and floating
/// off as they fade while the list moves, back once it stops).
struct SearchGlow: View {
    /// Works found are on the screen: the glows stay under them in their
    /// colours (12:30: "łuny z wyników wyglądają fajnie. zostawmy je bez
    /// limitu 10s").
    let amongWorks: Bool
    /// The colours of the works found, as they come (hex).
    var found: [String] = []
    /// The list is moving, and which way the glows float off: -1 up, 1
    /// down, 0 at rest (13:40: "gdy przewijam niech odpływają z zanikiem i
    /// pojawiają się ponownie po zatrzymaniu. Teraz irytuje że stoją w
    /// miejscu").
    /// Kept in a box of its own: changed at every scroll's start and end,
    /// it must redraw only the glows, never the results' page (the rule of
    /// `GroupsShown`).
    let drift: GlowDrift

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Some time back, so the glows are already on their way when it opens.
    @State private var start = Date.now.addingTimeInterval(-20)
    /// When the glows began turning to the works' colours, or back.
    @State private var turnedAt: Date?
    /// The works' colours last had: kept while the glows turn back.
    @State private var colours: [String] = []
    /// On the screen (not under a work's card opened from the results).
    /// True from the start: Szukaj's tab, first chosen after a launch,
    /// did not always say it appeared, and the glows waited (Mateusz
    /// 2026-12-03 18:14: "Zaraz po wejściu w szukaj po uruchomieniu
    /// aplikacji łun brak").
    @State private var seen = true
    /// Floated off and faded all the way: nothing drawn till the list stops.
    @State private var away = false

    /// Seconds the glows take to turn to the colours of the works found,
    /// and back.
    static let turning = 3.0
    /// Frames a second: among the works, under the grid, fewer do.
    static let rate = 30.0
    static let rateAmongWorks = 15.0
    /// How far the glows float off while the list moves (points), how fast
    /// they go and come back after it stops.
    static let floatOff: CGFloat = 90
    static let goes = 0.7
    static let comesBack = 1.4

    private var drifting: CGFloat { drift.way }

    var body: some View {
        TimelineView(.animation(
            minimumInterval: 1 / (amongWorks ? Self.rateAmongWorks : Self.rate),
            paused: reduceMotion || !seen || away
        )) { context in
            let now = context.date
            Canvas { canvas, size in
                draw(at: now.timeIntervalSince(start), turned: turned(at: now), in: &canvas, size: size)
            }
        }
        .offset(y: drifting * Self.floatOff)
        .opacity(drifting == 0 ? 1 : 0)
        .animation(drifting == 0 ? .easeInOut(duration: Self.comesBack) : .easeOut(duration: Self.goes), value: drifting)
        .task(id: drifting) {
            guard drifting != 0 else {
                away = false
                return
            }
            try? await Task.sleep(for: .seconds(Self.goes + 0.1))
            if !Task.isCancelled { away = true }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            seen = true
            drift.way = 0
        }
        // A scroll cut off by a work's card or another tab never says it
        // stopped: the glows are back when the page is (Mateusz 16:21:
        // "nie zawsze mam łuny w szukaj").
        .onDisappear {
            seen = false
            drift.way = 0
        }
        .onChange(of: amongWorks) { turnedAt = .now }
        .onChange(of: found, initial: true) { _, now in
            if !now.isEmpty { colours = now }
        }
    }

    /// How far the glows have turned to the works' colours (0 to 1).
    private func turned(at now: Date) -> Double {
        guard !colours.isEmpty else { return 0 }
        guard let turnedAt else { return amongWorks ? 1 : 0 }
        let x0 = min(max(now.timeIntervalSince(turnedAt) / Self.turning, 0), 1)
        let x = x0 * x0 * (3 - 2 * x0)
        return amongWorks ? x : 1 - x
    }

    private func draw(at time: Double, turned: Double, in canvas: inout GraphicsContext, size: CGSize) {
        guard size.width > 0 else { return }
        let light = scheme == .light
        let works = colours.compactMap(Self.rgb).map { light ? Self.onPaper($0) : $0 }
        canvas.addFilter(.blur(radius: size.width * Self.blur))
        for life in Life.around(time) {
            let level = life.level(at: time)
            guard level > 0 else { continue }
            var colour = Palettes.colour(life.index, born: life.born)
            if turned > 0, !works.isEmpty {
                colour += (works[life.index % works.count] - colour) * turned
            }
            if !light { colour *= Self.dimmed }
            let shape = life.shape(at: time, level: level, in: size)
            var layer = canvas
            let strength = light ? Self.strength + (Self.strengthAmongWorks - Self.strength) * turned : Self.strengthDark
            layer.opacity = level * strength * shape.calm
            layer.fill(
                shape.path,
                with: .color(Color(.sRGB, red: colour.x, green: colour.y, blue: colour.z))
            )
        }
    }

    /// The blur, as a share of the screen's width.
    static let blur = 0.12
    /// How much of the paper a glow covers where it is whole.
    static let strength = 0.38
    /// On paper under the works found, fainter (13:40: "Łuny gdy są już
    /// wyniki słabsze w trybie jasnym").
    static let strengthAmongWorks = 0.22
    static let strengthDark = 0.5
    /// In the dark the palettes' colours, dimmed.
    static let dimmed = 0.42

    /// "#aabbcc" as 0 to 1.
    static func rgb(_ hex: String) -> SIMD3<Double>? {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xFF) / 255
        let g = Double((value >> 8) & 0xFF) / 255
        let b = Double(value & 0xFF) / 255
        return SIMD3<Double>(r, g, b)
    }

    /// A work's colour as a glow on paper: its hue kept, a little livelier,
    /// its darkness lifted (an old painting's browns greyed the page).
    static func onPaper(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let top = max(c.x, c.y, c.z), bottom = min(c.x, c.y, c.z)
        let v = 0.72 + 0.28 * top
        guard top > bottom else { return SIMD3<Double>(repeating: v) }
        let s = min(1, (top - bottom) / top * 1.35)
        let place: SIMD3<Double> = (c - SIMD3<Double>(repeating: bottom)) / (top - bottom)
        let low: Double = v * (1 - s)
        return SIMD3<Double>(repeating: low) + place * (v - low)
    }
}

/// Which way the glows float off while the list moves: -1 up, 1 down, 0 at
/// rest. Only `SearchGlow` reads it.
@Observable
@MainActor
final class GlowDrift {
    var way: CGFloat = 0
}

extension SearchGlow {
    /// A few colours that go together, one palette passing into the next.
    enum Palettes {
        static let all: [[SIMD3<Double>]] = [
            // Water lilies.
            [rgb(176, 150, 214), rgb(120, 170, 210), rgb(232, 160, 170), rgb(150, 200, 190), rgb(238, 200, 150)],
            // A sunset.
            [rgb(240, 190, 110), rgb(232, 140, 100), rgb(250, 214, 150), rgb(200, 160, 120), rgb(236, 170, 150)],
            // Blue and ochre.
            [rgb(90, 130, 200), rgb(230, 196, 110), rgb(150, 180, 220), rgb(210, 170, 120), rgb(120, 160, 170)],
            // A garden.
            [rgb(120, 180, 150), rgb(220, 200, 120), rgb(170, 200, 140), rgb(230, 170, 140), rgb(110, 160, 190)],
            // Pastels.
            [rgb(230, 130, 130), rgb(110, 170, 190), rgb(240, 190, 140), rgb(190, 140, 200), rgb(150, 200, 170)],
        ]
        /// Seconds a palette lasts; the next comes in over its second half.
        static let period = 14.0

        static func rgb(_ r: Double, _ g: Double, _ b: Double) -> SIMD3<Double> { SIMD3<Double>(r, g, b) / 255 }

        /// The colour of the glow born at `born`, the `index`th.
        static func colour(_ index: Int, born: Double) -> SIMD3<Double> {
            let p = max(born, 0) / period
            let n = Int(p.rounded(.down))
            let k0 = max(0, (p - Double(n) - 0.5) / 0.5)
            let k = k0 * k0 * (3 - 2 * k0)
            let a = all[n % all.count][index % 5]
            let b = all[(n + 1) % all.count][index % 5]
            return a + (b - a) * k
        }
    }

    /// One glow's life: when it is born, how long it lives, where it is and
    /// how it moves, all from its number (the same every time).
    struct Life {
        let index: Int
        let born: Double
        let span: Double
        let angle: Double
        let distance: Double
        let size: Double
        let drift: Double
        let speed: Double
        let seed: Double

        /// Seconds between births on average; each one is up to `jitter`
        /// earlier or later.
        static let gap = 3.25
        static let jitter = 1.6
        /// The longest a glow lives.
        static let longest = 16.0

        init(_ index: Int) {
            self.index = index
            let i = Double(index)
            born = i * Self.gap + (Self.random(i, 1) * 2 - 1) * Self.jitter
            span = 9 + 7 * Self.random(i, 2)
            angle = Self.random(i, 3) * 2 * .pi
            distance = 0.35 + 0.45 * Self.random(i, 4)
            size = 0.26 + 0.16 * Self.random(i, 5)
            drift = Self.random(i, 6) * 2 * .pi
            speed = 0.01 + 0.015 * Self.random(i, 7)
            seed = Self.random(i, 8) * 100
        }

        /// The glows that may be lit at `time`.
        static func around(_ time: Double) -> [Life] {
            let last = Int(((time + jitter) / gap).rounded(.up))
            let first = max(0, Int(((time - longest - jitter) / gap).rounded(.down)))
            return (first ... max(first, last)).map(Life.init)
        }

        /// 0 to 1: swelling over its first 30%, fading over its last 35%.
        func level(at time: Double) -> Double {
            let x = (time - born) / span
            guard x > 0, x < 1 else { return 0 }
            let v = min(1, x / 0.3, (1 - x) / 0.35)
            return v * v * (3 - 2 * v)
        }

        /// Its lobes as one path, and how much calmer it is near the
        /// screen's middle.
        func shape(at time: Double, level: Double, in size: CGSize) -> (path: Path, calm: Double) {
            let age = time - born
            let a = angle + 0.25 * sin(age * 0.07 + seed)
            let d = distance + age * speed * cos(drift)
            let cx = size.width * (0.5 + 0.55 * d * cos(a))
            let cy = size.height * (0.5 + 0.55 * d * sin(a))
            let r0 = size.width * self.size * (0.75 + 0.25 * level)
            var path = Path()
            for j in 0 ..< 3 {
                let jj = Double(j)
                let turn = seed + jj * 2.1 + age * (0.05 + 0.02 * jj)
                let ox = cos(turn) * r0 * 0.35
                let oy = sin(turn * 1.3) * r0 * 0.45
                let rr = r0 * (0.55 + 0.15 * sin(age * 0.11 + jj * 1.7 + seed))
                path.addEllipse(in: CGRect(x: cx + ox - rr, y: cy + oy - rr * 1.2, width: rr * 2, height: rr * 2.4))
            }
            let fromMiddle = min(1, abs(1.1 * d) / 0.8)
            return (path, 0.55 + 0.45 * fromMiddle)
        }

        /// A number from 0 to 1 for this glow and this property.
        static func random(_ i: Double, _ salt: Double) -> Double {
            let x = sin(i * 12.9898 + salt * 78.233) * 43758.5453
            return x - x.rounded(.down)
        }
    }
}
