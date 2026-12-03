import Foundation

/// A page's measure of itself (its size, its scroll view's inset, where a
/// picture lies) that feeds its own layout again: past `limit` changes
/// within a second it is held at the last one until a quiet second has
/// passed, so the page and the measure can never keep laying each other
/// out. On Mateusz's phone Ramka laid itself out without end when turned
/// on its side, never on the Mac's simulator (1.145.518, 2026-12-03 19:46:
/// the page stayed upright in a corner, then 0x8BADF00D, "scene-update
/// watchdog" in the middle of the turn's layout).
@MainActor
final class Settle {
    let name: String
    private var times: [TimeInterval] = []
    private static let limit = 12

    init(_ name: String) { self.name = name }

    /// Whether the new measure may be taken.
    func allows() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        times.removeAll { now - $0 > 1 }
        times.append(now)
        guard times.count > Self.limit else { return true }
        if times.count == Self.limit + 1 { LayoutLoops.note(name) }
        return false
    }
}

/// Which measures were held (`Settle`), and when last: shown under the
/// switch "Cała aplikacja w poziomie" while the turning is a trial, so he
/// can say which one his phone stopped.
@MainActor
enum LayoutLoops {
    private static let key = "layoutLoops"

    static func note(_ name: String) {
        var held = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        held[name, default: 0] += 1
        UserDefaults.standard.set(held, forKey: key)
        UserDefaults.standard.set(Date.now, forKey: key + "At")
        GalleryLog.note("layout loop held: \(name)")
    }

    /// "Ramka: wcięcie ×2, wymiary ×1 (3.12, 19:46)", or nil.
    static var summary: String? {
        guard let held = UserDefaults.standard.dictionary(forKey: key) as? [String: Int], !held.isEmpty else {
            return nil
        }
        let names = held.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")
        guard let at = UserDefaults.standard.object(forKey: key + "At") as? Date else { return names }
        return names + " (" + at.formatted(date: .abbreviated, time: .shortened) + ")"
    }
}
