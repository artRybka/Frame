import SwiftUI

// The parts a short first-run guide is made of (Mateusz 2026-12-07: a guide
// to Galeria's gestures and one to the scan of an own work, one look for
// both): a step's caption, its dots, the buttons under it, the finger that
// shows a gesture, and the "seen already" each guide keeps.
//
// Text is drawn in the hierarchical styles: a guide over a dark picture
// sets `.environment(\.colorScheme, .dark)` around it.

/// Whether a guide has been seen, kept under `guide.<name>`. A guide is
/// shown once by itself and again whenever asked for (`forget`).
enum GuideSeen {
    static func key(_ name: String) -> String { "guide.\(name)" }

    static func seen(_ name: String) -> Bool {
        UserDefaults.standard.bool(forKey: key(name))
    }

    static func mark(_ name: String) {
        UserDefaults.standard.set(true, forKey: key(name))
    }

    /// Shown again at the next chance.
    static func forget(_ name: String) {
        UserDefaults.standard.removeObject(forKey: key(name))
    }
}

/// One step of a guide: what it is called and what to do, in one sentence.
struct GuideStep: Identifiable, Hashable {
    let title: String
    let line: String
    var id: String { title }
}

/// The step's caption: "2 Z 6", its title in the serif and its sentence.
struct GuideCaption: View {
    let step: GuideStep
    let index: Int
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: "\(index + 1) Z \(count)")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.2)
                .foregroundStyle(Theme.vermilion)
            Text(bound: step.title)
                .font(.serif(27, weight: .semibold))
                .foregroundStyle(.primary)
            Text(bound: step.line)
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .id(step.id)
        .transition(.opacity.combined(with: .offset(y: 8)))
    }
}

/// The steps as dots, the one shown full.
struct GuideDots: View {
    let count: Int
    let index: Int

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<count, id: \.self) { step in
                Circle()
                    .fill(.primary.opacity(step == index ? 1 : 0.3))
                    .frame(width: 6.5, height: 6.5)
            }
        }
        .animation(.easeOut(duration: 0.2), value: index)
        .accessibilityHidden(true)
    }
}

/// "Pomiń" on the left, the dots in the middle and "Dalej" on the right;
/// on the last step "Dalej" says `last` and "Pomiń" goes.
struct GuideButtons: View {
    let count: Int
    let index: Int
    var last = "Zaczynam"
    let skip: () -> Void
    let next: () -> Void

    private var isLast: Bool { index >= count - 1 }

    var body: some View {
        ZStack {
            GuideDots(count: count, index: index)
            HStack {
                Button(action: skip) { Text(bound: "Pomiń") }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                    .opacity(isLast ? 0 : 1)
                    .disabled(isLast)
                Spacer()
                Button(action: next) {
                    Text(bound: isLast ? last : "Dalej")
                        .font(.system(size: 16, weight: .semibold))
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
    }
}

/// The caption and the buttons together, as the bottom of a guide.
struct GuideFooter: View {
    let steps: [GuideStep]
    let index: Int
    var last = "Zaczynam"
    let skip: () -> Void
    let next: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            GuideCaption(step: steps[index], index: index, count: steps.count)
            GuideButtons(count: steps.count, index: index, last: last, skip: skip, next: next)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
        .animation(.easeOut(duration: 0.25), value: index)
    }
}

/// A finger on the glass: a white ring, pressed in a little while it
/// touches, with a fading trail behind it as it moves.
struct GuideFinger: View {
    /// 0 lifted, 1 pressed.
    var press: CGFloat = 0
    /// Where it was a moment ago, oldest first, relative to where it is now.
    var trail: [CGSize] = []

    static let size: CGFloat = 52

    var body: some View {
        ZStack {
            ForEach(Array(trail.enumerated()), id: \.offset) { at, place in
                let share = CGFloat(at + 1) / CGFloat(max(trail.count, 1))
                Circle()
                    .fill(.white.opacity(0.14 * share))
                    .frame(width: Self.size * (0.5 + 0.4 * share))
                    .offset(place)
            }
            Circle()
                .fill(.white.opacity(0.28 + 0.22 * press))
                .overlay(Circle().strokeBorder(.white.opacity(0.92), lineWidth: 3))
                // Seen on a light page too.
                .overlay(Circle().strokeBorder(.black.opacity(0.22), lineWidth: 1).padding(-1))
                .frame(width: Self.size, height: Self.size)
                .scaleEffect(1 - 0.16 * press)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
