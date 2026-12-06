import Foundation

/// How near a work may be photographed. Mateusz 2026-12-06 17:13 UTC:
/// "Zdjęcia małych dzieł »np. 10x10 cm«. Wychodzą teraz nieostre. To
/// pewnie kwestia obiektywu? Jesteśmy w stanie to jakoś ująć?". The
/// helper asked him nearer until the work took half the picture: some
/// 20 cm from a work of 10 cm, where the main camera's lens no longer
/// focuses (and, wide open at f/1.48, has a few millimetres sharp). The
/// camera says the least distance it focuses at
/// (`AVCaptureDevice.minimumFocusDistance`), and the LiDAR how far the
/// work is while he aims: nearer than the lens can focus he is asked
/// back, and near enough to that he is not asked nearer, however small
/// the work is in the picture. Where either is not known, nothing
/// changes.
enum OwnReach {
    /// Nearer than this many times the least distance the lens focuses
    /// at, the photograph will not be sharp: he is asked back.
    static let close = 1.15
    /// Within this many times it, a work small in the picture is as near
    /// as it is to be: he is not asked nearer.
    static let enough = 1.6

    /// The part of the depth's picture that is looked at, about its
    /// middle: this share of each side.
    static let window = 0.2
    /// What the LiDAR says of a place it does not see is no depth
    /// (metres).
    static let depths: ClosedRange<Float> = 0.03 ... 20
    /// At least this share of the window is to have a depth.
    static let known = 0.5

    /// The focus of a camera just put in the session is waited for at
    /// least so long and at most so long (seconds), and looked at every
    /// `look`: near a small work it takes longer to rest than before a
    /// wall.
    static let settles: ClosedRange<TimeInterval> = 0.7 ... 2.0
    static let look: TimeInterval = 0.1

    /// How far what the camera's middle looks at is (metres): the middle
    /// one of the depths about the middle of the LiDAR's picture (`width`
    /// by `height`, row after row); nil where too few are known.
    static func middle(_ values: [Float], width: Int, height: Int) -> Double? {
        guard width > 0, height > 0, values.count == width * height else { return nil }
        let across = max(1, Int((Double(width) * window).rounded())), down = max(1, Int((Double(height) * window).rounded()))
        let left = (width - across) / 2, top = (height - down) / 2
        var found: [Float] = []
        found.reserveCapacity(across * down)
        for y in top ..< top + down {
            for x in left ..< left + across {
                let z = values[y * width + x]
                if z.isFinite, depths.contains(z) { found.append(z) }
            }
        }
        guard Double(found.count) >= known * Double(across * down) else { return nil }
        found.sort()
        return Double(found[found.count / 2])
    }

    /// How many times the least distance the lens focuses at the work is
    /// away; nil where either is not known.
    static func times(metres: Double?, least: Double?) -> Double? {
        guard let metres, let least, metres > 0, least > 0 else { return nil }
        return metres / least
    }

    /// The least distance a camera focuses at in metres, of what it says
    /// in millimetres (nothing, or less than nothing, where it does not).
    static func least(millimetres: Int) -> Double? {
        millimetres > 0 ? Double(millimetres) / 1000 : nil
    }
}
