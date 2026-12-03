import SwiftUI
import UIKit

/// Behind the empty Szukaj, the glows of works drifting into one another,
/// in the colours Galeria glows with behind a whole work: three at a time,
/// each giving way to the next work's in turn. Once the works found are
/// there, they fade out under them (Mateusz 2026-12-03 08:49: "przenikające
/// się delikatnie łuny … muszą delikatnie zanikać gdy pojawiają się
/// wyniki"; 08:56: "Łuny w kolorach jak za dziełami w galerii w trybie
/// całego dzieła. Mogą zmieniać i się przenikać. Gdy schodzą, to muszą być
/// za a nie na dziełach"; the sketch kept at 09:10).
///
/// The works are those waiting in Galeria (`GalleryView.ahead`), else the
/// study of the day and the studies. Each glow is only its work's edges, as
/// Galeria's (`Glow`): drawn outwards and in from every side, nothing of
/// the middle. On paper they are lightened, keeping their hue: an old
/// painting's dark edges greyed the page.
struct SearchGlow: View {
    /// Nothing found is on the screen yet.
    let shown: Bool

    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var patches: [Patch] = []
    @State private var start = Date.now

    /// How many works' glows go round.
    static let works = 6
    /// Glows on the screen at once.
    static let slots = 3
    /// Seconds a work's glow stays before the next one's takes its place,
    /// and the share of that the two take to cross.
    static let period = 8.0
    static let crossing = 0.38
    /// How long the glows take to go once the works are there, and to
    /// come back.
    static let fade = 0.9
    /// A work's longer side, as a share of the screen's width.
    static let size = 0.42
    /// How much of the paper one glow covers where it is whole.
    static let strength = 0.7

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !shown || patches.isEmpty)) { context in
            let time = context.date.timeIntervalSince(start)
            Canvas { canvas, size in
                draw(at: time, in: &canvas, size: size)
            }
        }
        .opacity(shown && !patches.isEmpty ? 1 : 0)
        .animation(.easeInOut(duration: Self.fade), value: shown)
        .animation(.easeIn(duration: Self.fade), value: patches.isEmpty)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task { await load() }
    }

    private func draw(at time: Double, in canvas: inout GraphicsContext, size: CGSize) {
        guard !patches.isEmpty, size.width > 0 else { return }
        let light = scheme == .light
        // The patches are small: smooth them where they are drawn large.
        canvas.addFilter(.blur(radius: size.width * 0.05))
        for slot in 0 ..< Self.slots {
            let s = Double(slot)
            // Each slot changes its work in turn, a third of a period apart.
            let phase = time / Self.period - s / Double(Self.slots)
            let turn = Int(phase.rounded(.down))
            let into = max(0, (phase - Double(turn) - (1 - Self.crossing)) / Self.crossing)
            let eased = into * into * (3 - 2 * into)
            // Each its own slow way, none in step.
            let a = time * (0.07 + 0.02 * s) + s * 2.1
            let centre = CGPoint(
                x: size.width * (0.5 + 0.26 * cos(a) * (slot == 1 ? -1 : 1)),
                y: size.height * (0.2 + 0.3 * s + 0.06 * sin(a * 0.8))
            )
            for (which, level) in [(turn, 1 - eased), (turn + 1, eased)] where level > 0.001 {
                let count = patches.count
                let patch = patches[((which * Self.slots + slot) % count + count) % count]
                let image = light ? patch.light : patch.dark
                let scale = size.width * Self.size / patch.long
                let rect = CGRect(
                    x: centre.x - CGFloat(image.width) * scale / 2,
                    y: centre.y - CGFloat(image.height) * scale / 2,
                    width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale
                )
                var layer = canvas
                layer.opacity = Self.strength * level
                layer.draw(Image(decorative: image, scale: 1), in: rect)
            }
        }
    }

    private func load() async {
        guard patches.isEmpty else { return }
        var works = GalleryView.ahead(Self.works * 2)
        if works.count < Self.slots {
            works += [model.daily?.item].compactMap { $0 } + (model.studyList ?? []).map(\.item)
        }
        var seen = Set<String>()
        works = works.filter { $0.item.kind == .artwork && seen.insert($0.id).inserted }
        var made: [Patch] = []
        for work in works {
            guard made.count < Self.works,
                  let request = GalleryView.thumb(of: work.item, model.backend),
                  let image = try? await ImageLoader.shared.image(for: request, maxPixel: 120),
                  let cg = image.cgImage
            else { continue }
            if let patch = await Task.detached(priority: .utility, operation: { Patch.make(of: cg) }).value {
                made.append(patch)
            }
            // The first glows as soon as they are made, the rest after.
            if made.count == Self.slots || made.count == Self.works { patches = made }
        }
        if patches.count != made.count { patches = made }
    }
}

extension SearchGlow {
    /// One work's glow, small: its edges' colours flowing out and in, fading
    /// out all round, for the paper and for the dark.
    struct Patch: @unchecked Sendable {
        let light: CGImage
        let dark: CGImage
        /// The work's longer side in the patch's pixels.
        let long: CGFloat

        /// The work's longer side, in pixels: a glow this wide needs no more.
        static let side = 16
        /// How far out the glow reaches past the work, as a share of its
        /// longer side.
        static let reach = 1.0

        static func make(of picture: CGImage) -> Patch? {
            let n = side
            let wide = picture.width >= picture.height
            let ratio = Double(min(picture.width, picture.height)) / Double(max(picture.width, picture.height, 1))
            let short = max(3, Int((Double(n) * ratio).rounded()))
            let (tw, th) = wide ? (n, short) : (short, n)
            guard let work = pixels(of: picture, width: tw, height: th) else { return nil }
            let pad = Int(Double(n) * reach)
            let w = tw + 2 * pad, h = th + 2 * pad
            // The work's edges drawn outwards (the nearest edge pixel's colour).
            var field = [SIMD3<Double>](repeating: .zero, count: w * h)
            var known = [Bool](repeating: true, count: w * h)
            for y in 0 ..< h {
                for x in 0 ..< w {
                    let wx = min(max(x - pad, 0), tw - 1), wy = min(max(y - pad, 0), th - 1)
                    field[y * w + x] = work[wy * tw + wx]
                    // Inside, only the edge's ring is the work's own.
                    let inside = x - pad > 0 && x - pad < tw - 1 && y - pad > 0 && y - pad < th - 1
                    if inside { known[y * w + x] = false }
                }
            }
            // The middle from the edges alone: each pixel the mean of its
            // neighbours, till it settles.
            for _ in 0 ..< 120 {
                for y in 1 ..< h - 1 {
                    for x in 1 ..< w - 1 where !known[y * w + x] {
                        let i = y * w + x
                        let across: SIMD3<Double> = field[i - 1] + field[i + 1]
                        let along: SIMD3<Double> = field[i - w] + field[i + w]
                        field[i] = (across + along) * 0.25
                    }
                }
            }
            field = smoothed(field, w, h, passes: 3)
            // Whole near the work, gone `reach` out.
            var alpha = [Double](repeating: 0, count: w * h)
            for y in 0 ..< h {
                for x in 0 ..< w {
                    let dx = max(0, abs(Double(x) + 0.5 - Double(w) / 2) - Double(tw) / 2)
                    let dy = max(0, abs(Double(y) + 0.5 - Double(h) / 2) - Double(th) / 2)
                    let d = min(1, (dx * dx + dy * dy).squareRoot() / Double(pad))
                    let t = max(0, (d - 0.15) / 0.85)
                    alpha[y * w + x] = 1 - t * t * (3 - 2 * t)
                }
            }
            guard let light = image(field, alpha, w, h, saturation: 1.35, floor: 0.72, keep: 0.28),
                  let dark = image(field, alpha, w, h, saturation: 1.2, floor: 0.14, keep: 0.5)
            else { return nil }
            return Patch(light: light, dark: dark, long: CGFloat(n))
        }

        /// The picture's colours at this size, 0 to 1.
        private static func pixels(of picture: CGImage, width: Int, height: Int) -> [SIMD3<Double>]? {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
                guard let context = CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
                ) else { return false }
                context.interpolationQuality = .medium
                context.draw(picture, in: CGRect(x: 0, y: 0, width: width, height: height))
                return true
            }
            guard drawn else { return nil }
            var colours = [SIMD3<Double>](repeating: .zero, count: width * height)
            for i in 0 ..< width * height {
                let r = Double(bytes[i * 4]) / 255
                let g = Double(bytes[i * 4 + 1]) / 255
                let b = Double(bytes[i * 4 + 2]) / 255
                colours[i] = SIMD3<Double>(r, g, b)
            }
            return colours
        }

        private static func smoothed(_ field: [SIMD3<Double>], _ w: Int, _ h: Int, passes: Int) -> [SIMD3<Double>] {
            var out = field
            for _ in 0 ..< passes {
                let was = out
                for y in 0 ..< h {
                    for x in 0 ..< w {
                        var sum = SIMD3<Double>.zero
                        for dy in -1 ... 1 {
                            for dx in -1 ... 1 {
                                let sx = min(max(x + dx, 0), w - 1), sy = min(max(y + dy, 0), h - 1)
                                sum += was[sy * w + sx]
                            }
                        }
                        out[y * w + x] = sum / 9.0
                    }
                }
            }
            return out
        }

        /// The glow's colours livelier by `saturation`, their brightness
        /// `floor + keep × brightness`: on paper light, in the dark dim.
        private static func image(
            _ field: [SIMD3<Double>], _ alpha: [Double], _ w: Int, _ h: Int,
            saturation: Double, floor: Double, keep: Double
        ) -> CGImage? {
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            for i in 0 ..< w * h {
                let c = toned(field[i], saturation: saturation, floor: floor, keep: keep)
                let a = alpha[i]
                // Premultiplied.
                bytes[i * 4] = UInt8((c.x * a * 255).rounded())
                bytes[i * 4 + 1] = UInt8((c.y * a * 255).rounded())
                bytes[i * 4 + 2] = UInt8((c.z * a * 255).rounded())
                bytes[i * 4 + 3] = UInt8((a * 255).rounded())
            }
            return bytes.withUnsafeMutableBytes { raw in
                CGContext(
                    data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                )?.makeImage()
            }
        }

        /// The colour's hue kept, in HSV.
        static func toned(_ c: SIMD3<Double>, saturation: Double, floor: Double, keep: Double) -> SIMD3<Double> {
            let top = max(c.x, c.y, c.z), bottom = min(c.x, c.y, c.z)
            let s = top > 0 ? (top - bottom) / top : 0
            let v = floor + keep * top
            let s2 = min(1, s * saturation)
            guard top > 0, top > bottom else { return SIMD3(repeating: v) }
            // The same hue: each channel's place between the lowest and the highest.
            let place: SIMD3<Double> = (c - SIMD3<Double>(repeating: bottom)) / (top - bottom)
            let low: Double = v * (1 - s2)
            return SIMD3<Double>(repeating: low) + place * (v - low)
        }
    }
}
