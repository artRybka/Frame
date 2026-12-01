import SwiftUI

/// Szukaj's works when a choice changes (Mateusz 2026-12-01: the last
/// search's works hung on as if they were the new one's, "nic nie sugeruje
/// zmiany"): they fall one after another, the lowest first, down past the
/// screen's edge, while "Szukam…" waits; the new ones appear in their
/// places ("niech stare wyniki spadną jeden po drugim na dół, za krawędź
/// ekranu, a w ich miejsce pojawiają się nowe"; sketched on film first,
/// /mnt/project-files/szukaj-ladowanie/spadanie.mp4; a mist before it was
/// given up).
enum SearchFall {
    /// The most tiles that fall: more are off the screen.
    static let leavingAtMost = 16

    /// From the lowest tile on the screen to the highest, the start of
    /// their falls spreads over this.
    static let fallSpread = 0.28
    /// Points per second squared, and the speed a tile leaves with: off a
    /// phone's screen in about 0.6 s (Mateusz 2026-12-01 on TestFlight:
    /// "Spadanie szybsze, dynamiczniej.").
    static let gravity: CGFloat = 4200
    static let push: CGFloat = 350
    /// How long the last tile takes to be gone.
    static var leaveSpan: Double { fallSpread + jitter + 0.7 }

    /// From the highest new tile to the lowest, their appearing spreads
    /// over this; each takes `appear`.
    static let comeSpread = 0.2
    static let appear = 0.25
    static var comeSpan: Double { comeSpread + appear }

    /// A work's own little lateness, so that a row's two works don't fall
    /// together (seen on the simulator's film).
    static let jitter = 0.08
    static func late(_ id: String) -> Double {
        jitter * Double((hash(id) >> 16) & 0xffff) / 65535
    }

    private static func hash(_ id: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return hash
    }

    /// Where a tile stands on the screen, 0 at the top of the scroll view
    /// and 1 at its bottom.
    static func height(_ proxy: GeometryProxy) -> Double {
        guard let view = proxy.bounds(of: .scrollView), view.height > 0 else { return 0 }
        let frame = proxy.frame(in: .scrollView)
        return min(1, max(0, (frame.minY - view.minY) / view.height))
    }
}

/// The last search's works falling, laid where they were.
struct LeavingWorks: Identifiable, Equatable {
    let id = UUID()
    let known: [ItemSummary]
    let remotes: [RemoteItem]
    let since = Date.now

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
}

/// Where a tile is in its way: moved down, scaled, how seen.
struct FallPose {
    var y: CGFloat = 0
    var scale: CGFloat = 1
    var opacity: Double = 1

    /// Falling, `t` seconds into its own fall: straight down, no hop, no
    /// turn (Mateusz 2026-12-01: "Spadanie prosto. Bez przekręcenia. Bez
    /// podskoku.").
    static func falling(t: Double, reduceMotion: Bool) -> FallPose {
        if reduceMotion { return FallPose(opacity: 1 - min(1, max(0, t / 0.3))) }
        let t = max(0, t)
        return FallPose(y: SearchFall.push * t + 0.5 * SearchFall.gravity * t * t)
    }

    /// Appearing, `t` seconds into its own coming: out of nothing, settling.
    static func appearing(t: Double, reduceMotion: Bool) -> FallPose {
        let x = min(1, max(0, t / SearchFall.appear))
        let e = 1 - pow(1 - x, 3)
        let settle = reduceMotion ? 0 : 1 - e
        return FallPose(y: 6 * settle, scale: 1 - 0.04 * settle, opacity: e)
    }
}

/// A tile falling (from `since`) or appearing (from `since`); as it is
/// once `since` is nil.
struct FallTile: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: String
    let since: Date?
    let leaving: Bool

    func body(content: Content) -> some View {
        if let since {
            TimelineView(.animation) { context in
                let elapsed = context.date.timeIntervalSince(since)
                let late = SearchFall.late(id)
                let leaving = leaving
                let reduceMotion = reduceMotion
                content.visualEffect { content, proxy in
                    let at = SearchFall.height(proxy)
                    // The lowest falls first; the highest appears first.
                    let pose = leaving
                        ? FallPose.falling(t: elapsed - (1 - at) * SearchFall.fallSpread - late, reduceMotion: reduceMotion)
                        : FallPose.appearing(t: elapsed - at * SearchFall.comeSpread, reduceMotion: reduceMotion)
                    return content
                        .offset(y: pose.y)
                        .scaleEffect(pose.scale)
                        .opacity(pose.opacity)
                }
            }
        } else {
            content
        }
    }
}
