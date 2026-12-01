import SwiftUI

/// Szukaj's works when a choice changes (Mateusz 2026-12-01: the last
/// search's works hung on as if they were the new one's, "nic nie sugeruje
/// zmiany"): they blow away like mist, outward and up, each at its own pace,
/// while "Szukam…" waits; the new ones condense out of it. Sketched on film
/// first (/mnt/project-files/szukaj-ladowanie/mgla3.mp4, "Rozwianie na
/// boki i ku górze. W trochę różnym tempie każde dzieło.").
enum SearchMist {
    /// How long one tile takes to go, at its own pace 1.
    static let leave = 1.7
    /// How long one tile takes to condense.
    static let come = 1.5
    /// The latest a tile starts.
    static let latest = 0.3
    /// After this no tile moves any more (the slowest, the latest).
    static var leaveSpan: Double { latest + leave / slowest }
    static var comeSpan: Double { latest + come / slowest }
    /// The slowest pace.
    static let slowest = 0.75
    /// How far a tile's parts go on leaving: sideways at the screen's edge,
    /// and up (points); condensing ones come a shorter way in, settling down from a little above.
    static let leaveDrift = CGSize(width: 84, height: 70)
    static let comeDrift = CGSize(width: -26, height: 19)
    /// Room round a tile for what drifts and blurs.
    static let pad: CGFloat = 64
    /// The grid's coordinate space: where a tile is in it.
    static let space = "searchMistGrid"
    /// The most tiles that blow away: more are off the screen.
    static let leavingAtMost = 16

    /// A work's own start and pace, the same every time.
    static func timing(_ id: String) -> (delay: Double, pace: Double) {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        let a = Double(hash & 0xffff) / 65535
        let b = Double((hash >> 16) & 0xffff) / 65535
        return (latest * a, slowest + (1.2 - slowest) * b)
    }

    static func seed(_ id: String) -> Float {
        Float(timing(id).delay / latest * 97 + 3)
    }

    /// The tile's progress (0 as it is, 1 gone) `elapsed` seconds after
    /// the change, leaving or coming.
    static func progress(_ id: String, elapsed: Double, leaving: Bool) -> Double {
        let (delay, pace) = timing(id)
        let along = max(0, elapsed - delay) * pace / (leaving ? leave : come)
        return leaving ? min(1, along) : max(0, 1 - along)
    }
}

/// The last search's works going, laid over where they were.
struct LeavingWorks: Identifiable, Equatable {
    let id = UUID()
    let known: [ItemSummary]
    let remotes: [RemoteItem]
    let since = Date.now

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

/// A tile leaving (from `since`) or condensing (from `since`); as it is
/// once `since` is nil.
struct MistTile: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String
    let since: Date?
    let leaving: Bool
    /// Half the grid's width, for which way is outward (and where the
    /// screen's edges are).
    let half: CGFloat

    func body(content: Content) -> some View {
        if let since {
            TimelineView(.animation) { context in
                let p = SearchMist.progress(id, elapsed: context.date.timeIntervalSince(since), leaving: leaving)
                if reduceMotion {
                    content.opacity(1 - p)
                } else {
                    content.modifier(MistLayer(
                        progress: p, seed: SearchMist.seed(id), half: half, leaving: leaving
                    ))
                }
            }
        } else {
            content
        }
    }
}

private struct MistLayer: ViewModifier {
    let progress: Double
    let seed: Float
    let half: CGFloat
    let leaving: Bool

    func body(content: Content) -> some View {
        let pad = SearchMist.pad
        let drift = leaving ? SearchMist.leaveDrift : SearchMist.comeDrift
        let progress = Float(progress)
        let seed = seed
        let half = max(1, half)
        content
            .padding(pad)
            .visualEffect { content, proxy in
                // Where the tile is in the grid: outward from its middle,
                // and how far below its top (the mist thins out above it,
                // over the button, and at the screen's edges).
                let frame = proxy.frame(in: .named(SearchMist.space))
                let outward = Float((frame.midX - half) / half)
                let below = Float(frame.minY + pad)
                return content.layerEffect(
                    ShaderLibrary.mist(
                        .float2(proxy.size), .float(Float(pad)), .float(progress), .float(seed),
                        .float(outward), .float2(Float(drift.width), Float(drift.height)),
                        .float(Float(half)), .float(below)
                    ),
                    maxSampleOffset: CGSize(width: abs(drift.width) + 24, height: abs(drift.height) + 24)
                )
            }
            .padding(-pad)
    }
}
