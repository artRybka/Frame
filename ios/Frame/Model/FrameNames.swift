import Foundation

/// One of the frames, all alike to the app (Mateusz 2026-12-26: "Chciałbym
/// aby wszystkie ramki były traktowane w ten sam sposób"): the one the
/// server plays itself, or one of `AppModel.extraFrames`.
enum FrameTarget: Hashable, Identifiable, Sendable {
    case main
    case extra(String)

    var id: String {
        switch self {
        case .main: "main"
        case let .extra(id): "extra-" + id
        }
    }
}

/// What a frame is called: the name of its place he gave it, never its
/// product's ("Bez nazwy produktu (np. Openpaper L)"); without one it is
/// "Ramka 1", "Ramka 2" by its place on Ramka.
enum FrameNames {
    /// Words of the products' names: a name of these alone is a product's.
    private static let products: Set<String> = [
        "samsung", "emdx", "em32dx", "em32", "color", "e-paper", "epaper", "openpaper", "paperlesspaper", "inkjoy",
        "muse", "frame", "l", "7", "10", "13", "13,3", "13.3", "32",
    ]

    /// `name` where it names a place, "" where it is empty or a product's.
    static func place(_ name: String?) -> String {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let words = name.lowercased().split { $0.isWhitespace || "()/\"″”".contains($0) }
        return words.allSatisfy { products.contains(String($0)) } ? "" : name
    }

    /// `number`: its place on Ramka, from 1; `alone`: there is no other.
    static func shown(_ name: String?, number: Int, alone: Bool = false) -> String {
        let place = place(name)
        if !place.isEmpty { return place }
        return alone ? "Moja ramka" : "Ramka \(number)"
    }
}
