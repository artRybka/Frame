import SwiftUI
import UIKit

// The light on Ramka: the glow at the page's top and the wall behind each
// frame are in the colours of the work on it (Mateusz 2026-12-27: "Łuna w
// górnej części ekranu musi się zmieniać na zgodną z ramką która jest na
// ekranie. Podobnie „ściana” za ramką").

/// The wall behind a frame: the work's first colours, as a room is lit by
/// them, brought to a wall's lightness, so the name and the line under it
/// are read on any of them. Without colours, the plain wall.
struct FrameWall: View {
    @Environment(\.colorScheme) private var scheme
    let swatches: [ColorSwatch]

    var body: some View {
        let tones = WallTone.of(swatches, dark: scheme == .dark)
        // The same makeup with colours and without, so one work's wall goes
        // over into the next one's.
        Rectangle()
            .fill(LinearGradient(colors: [tones[0], tones[1]], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                EllipticalGradient(
                    colors: [tones[2], tones[2].opacity(0)], center: UnitPoint(x: 0.9, y: 0.25),
                    startRadiusFraction: 0, endRadiusFraction: 0.75
                )
            }
            .animation(.easeInOut(duration: 0.8), value: swatches)
    }
}

/// A work's colour as a wall's.
enum WallTone {
    /// The least of the light a wall gives back by day and the most in the
    /// dark: the soft ink reads on it as on the plain wall.
    static let lightest = 0.66
    static let darkest = 0.045

    /// Three tones, whatever is known of the work.
    static func of(_ swatches: [ColorSwatch], dark: Bool) -> [Color] {
        let found = swatches.prefix(3).compactMap { rgb($0.hex) }.map { tone($0, dark: dark) }
        guard let first = found.first, let last = found.last else { return [Theme.wall, Theme.wallLow, Theme.wallLow] }
        let three = [first, found.count > 1 ? found[1] : first, last]
        return three.map { Color(.sRGB, red: $0[0], green: $0[1], blue: $0[2]) }
    }

    static func rgb(_ hex: String) -> [Double]? {
        let digits = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        return [16, 8, 0].map { Double((value >> $0) & 0xFF) / 255 }
    }

    /// The colour's hue at a wall's lightness: pale by day, deep in the
    /// dark. A near black has hardly a hue of its own, so little of it stays.
    static func tone(_ rgb: [Double], dark: Bool) -> [Double] {
        let top = rgb.max() ?? 0, low = rgb.min() ?? 0
        let saturation = top > 0 ? (top - low) / top * min(1, top / 0.3) : 0
        let kept = dark ? min(saturation * 0.85, 0.6) : min(saturation * 0.6, 0.38)
        let bright = dark ? 0.27 : 0.94
        var tone = rgb.map { channel -> Double in
            let along = top > low ? (channel - low) / (top - low) : 1
            return bright * (1 - kept * (1 - along))
        }
        for _ in 0 ..< 40 {
            let light = luminance(tone)
            if dark ? light <= darkest : light >= lightest { break }
            tone = tone.map { dark ? $0 * 0.95 : $0 + (1 - $0) * 0.05 }
        }
        return tone
    }

    static func luminance(_ rgb: [Double]) -> Double {
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}

extension View {
    /// `target`'s card says when it is the one on the screen: the card that
    /// lies a little over the screen's middle, where its picture is seen.
    /// Between two cards the one before stays.
    func lightsRamka(_ target: FrameTarget, seen: Binding<FrameTarget>) -> some View {
        onGeometryChange(for: Bool.self) { proxy in
            guard let screen = proxy.bounds(of: .scrollView) else { return false }
            let line = screen.minY + screen.height * RamkaLight.line
            return line >= 0 && line < proxy.size.height
        } action: { on in
            if on { seen.wrappedValue = target }
        }
    }
}

enum RamkaLight {
    static let line: CGFloat = 0.45
}

/// A finger moving sideways over a frame's picture. UIKit's, as Galeria's
/// swipes are: a move up or down is refused at once and is the page's from
/// its start (Mateusz 2026-12-27: "gdy palec jest nad ramka „łapie” stukanie
/// w celu kadrowania dzieła na ramce zamiast przewijać"; SwiftUI's own drag
/// there took every move first and the page now and then stood still).
struct BrowsePan: UIGestureRecognizerRepresentable {
    var on = true
    /// How far the finger has gone (points).
    let changed: (CGFloat) -> Void
    /// Let go: how far it went and where it would have ended.
    let ended: (_ move: CGFloat, _ flung: CGFloat) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = on
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.isEnabled != on { recognizer.isEnabled = on }
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let move = recognizer.translation(in: nil).x
        switch recognizer.state {
        case .began, .changed: changed(move)
        case .ended: ended(move, move + recognizer.velocity(in: nil).x * 0.25)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }

    @MainActor final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let move = pan.translation(in: nil), speed = pan.velocity(in: nil)
            // By the way gone; a pan told with none yet, by its speed.
            let way = abs(move.x) + abs(move.y) > 1 ? move : speed
            return abs(way.x) > abs(way.y) * 1.2
        }

        /// The page's scroll waits till this one has said no: at the same
        /// move it would begin with itself.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
