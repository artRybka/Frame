import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// The camera's outline of a work brought to the work's own edges in the
/// photograph taken (Mateusz 2026-12-08 08:00 UTC, of the corners "Kadr"
/// starts with where the model found no work: „Czy na ekranie kadru
/// możemy jakoś poprawić kadrowanie dzieła? Teraz to chyba ogólny
/// prostokąt złapany przed pierwszym zdjęciem?”). What the camera
/// followed is a rectangle of its small running picture, some seconds
/// old: 1 to 10 % of the work's side off its edges in his scans of
/// 2026-12-05 to 07. Each side is moved to the straight line the light
/// changes most across all along it, the four by one kind of edge where
/// one kind is found all round, and a side with no such line stays.
///
/// The server's `imaging/outline.py` is the truth and says why; this is
/// it written a second time, number for number (`tests/test_outline.py`
/// holds the two by a made-up picture and these numbers): a change of
/// one is a change of the other.
enum OwnOutlineDock {
    /// The long side of the grey picture the edges are looked for in.
    static let long = 1280
    /// How far a side may move, of the outline's shortest side, and the
    /// least (pixels); an outline with a shorter side than `least` is
    /// left alone.
    static let reach = 0.1
    static let reachLeast = 4
    static let least = 8.0
    /// How much further one end of a side may move than the other.
    static let lean = 1.0
    /// The part of a side the edge is looked for along.
    static let along = (0.08, 0.92)
    /// The places along a side, and the parts their steps are averaged in.
    static let places = 160
    static let parts = 8
    /// What a line at the reach's end loses to one where the camera had it.
    static let near = 0.35
    /// The four sides go by one kind of edge where that kind finds so
    /// much of what any kind does.
    static let one = 0.8
    /// A side moves only to a line whose step is so many times the mean
    /// step of the band it was looked for in.
    static let sure = 1.2
    /// No corner goes further than so many times the reach.
    static let far = 2.0

    /// A grey picture, row after row from the top, 0–255.
    struct Grey: Sendable {
        let columns: Int
        let rows: Int
        let light: [Double]
    }

    /// What "Kadr" starts with where the model found no work: the
    /// camera's outline (0–1 across and down the photograph as taken,
    /// upright) brought to the edges in the photograph, and as it was
    /// where that cannot be done. The photograph's file (any size) or,
    /// without one, its picture drawn upright.
    static func start(_ outline: [[Double]]?, file: Data?, picture: UIImage) async -> [[Double]]? {
        guard let outline, outline.count == 4,
              outline.allSatisfy({ $0.count == 2 && $0[0].isFinite && $0[1].isFinite })
        else { return outline }
        return await Task.detached(priority: .userInitiated) { () -> [[Double]] in
            guard let looked = grey(file: file, picture: picture), let made = docked(outline, in: looked) else {
                return outline
            }
            return made.map { $0.map { min(max($0, 0), 1) } }
        }.value
    }

    /// The photograph as the grey picture the edges are looked for in.
    static func grey(file: Data?, picture: UIImage) -> Grey? {
        guard let image = file.flatMap(small) ?? picture.cgImage else { return nil }
        return grey(of: image)
    }

    /// The file upright and no longer than `long`, never drawn whole.
    private static func small(_ file: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(file as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: long,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func grey(of image: CGImage) -> Grey? {
        let scale = Double(long) / Double(max(image.width, image.height, 1))
        let w = max(Int((Double(image.width) * scale).rounded()), 3)
        let h = max(Int((Double(image.height) * scale).rounded()), 3)
        var bytes = [UInt8](repeating: 0, count: w * h)
        let drawn = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return Grey(columns: w, rows: h, light: bytes.map { Double($0) })
    }

    /// The four corners (0–1 across and down the picture, in order round
    /// the work) with each side brought to the edge by it (`outline.docked`);
    /// nil where they are no four corners, or two sides would meet far
    /// from where the corner was.
    static func docked(_ corners: [[Double]], in picture: Grey) -> [[Double]]? {
        guard corners.count == 4, corners.allSatisfy({ $0.count == 2 && $0[0].isFinite && $0[1].isFinite }),
              picture.columns >= 3, picture.rows >= 3, picture.light.count == picture.columns * picture.rows
        else { return nil }
        let w = Double(picture.columns), h = Double(picture.rows)
        let q = corners.map { (x: $0[0] * w, y: $0[1] * h) }
        var sides: [Double] = []
        for i in 0 ..< 4 {
            let dx = q[(i + 1) % 4].x - q[i].x, dy = q[(i + 1) % 4].y - q[i].y
            sides.append((dx * dx + dy * dy).squareRoot())
        }
        guard let shortest = sides.min(), shortest >= least else { return nil }
        let reach = max(reachLeast, Int((self.reach * shortest + 0.5).rounded(.down)))
        let softened = soft(picture)
        let found = (0 ..< 4).map { i in
            side(softened, columns: picture.columns, rows: picture.rows, from: q[i], to: q[(i + 1) % 4], reach: reach)
        }
        var totals = [0.0, 0.0, 0.0]
        for lines in found {
            for kind in 0 ..< 3 { totals[kind] += lines[kind].counted }
        }
        var kind = 0
        if max(totals[1], totals[2]) >= one * totals[0] { kind = totals[1] >= totals[2] ? 1 : 2 }
        // Each side's line, by its two ends.
        var lines: [(x0: Double, y0: Double, x1: Double, y1: Double)] = []
        for i in 0 ..< 4 {
            let a = q[i], b = q[(i + 1) % 4]
            let dx = b.x - a.x, dy = b.y - a.y
            let outX = dy / sides[i], outY = -dx / sides[i]
            var first = Double(found[i][kind].first), last = Double(found[i][kind].last)
            if found[i][kind].over < sure {
                first = 0
                last = 0
            }
            lines.append((
                x0: a.x + dx * along.0 + outX * first, y0: a.y + dy * along.0 + outY * first,
                x1: a.x + dx * along.1 + outX * last, y1: a.y + dy * along.1 + outY * last
            ))
        }
        var made: [[Double]] = []
        for i in 0 ..< 4 {
            let before = lines[(i + 3) % 4], after = lines[i]
            let d1x = before.x1 - before.x0, d1y = before.y1 - before.y0
            let d2x = after.x1 - after.x0, d2y = after.y1 - after.y0
            let across = d1x * d2y - d1y * d2x
            guard abs(across) >= 1e-9 else { return nil }
            let s = ((after.x0 - before.x0) * d2y - (after.y0 - before.y0) * d2x) / across
            let x = before.x0 + d1x * s, y = before.y0 + d1y * s
            let goneX = x - q[i].x, goneY = y - q[i].y
            guard (goneX * goneX + goneY * goneY).squareRoot() <= far * Double(reach) else { return nil }
            made.append([x / w, y / h])
        }
        return made
    }

    /// The picture a little soft: 1 4 6 4 1 over 16 across and down, its
    /// border's pixels said again beyond it (`outline._soft`).
    static func soft(_ picture: Grey) -> [Double] {
        let w = picture.columns, h = picture.rows
        let weights: [Double] = [1, 4, 6, 4, 1]
        var across = [Double](repeating: 0, count: w * h)
        picture.light.withUnsafeBufferPointer { from in
            across.withUnsafeMutableBufferPointer { to in
                for y in 0 ..< h {
                    for x in 0 ..< w {
                        var total = 0.0
                        for k in 0 ..< 5 {
                            total = total + weights[k] * from[y * w + min(max(x + k - 2, 0), w - 1)]
                        }
                        to[y * w + x] = total / 16
                    }
                }
            }
        }
        var down = [Double](repeating: 0, count: w * h)
        across.withUnsafeBufferPointer { from in
            down.withUnsafeMutableBufferPointer { to in
                for y in 0 ..< h {
                    for x in 0 ..< w {
                        var total = 0.0
                        for k in 0 ..< 5 {
                            total = total + weights[k] * from[min(max(y + k - 2, 0), h - 1) * w + x]
                        }
                        to[y * w + x] = total / 16
                    }
                }
            }
        }
        return down
    }

    /// The best line by a side for one kind of edge: what it counts for,
    /// how far out its two ends are (pixels) and how many times the
    /// band's mean step its own is.
    struct Line: Sendable {
        var counted: Double
        var first: Int
        var last: Int
        var over: Double
    }

    /// The best line by the side for each kind of edge: any step, lighter
    /// outside, darker outside (`outline._side`, with `_steps` and `_at`).
    static func side(
        _ soft: [Double], columns: Int, rows: Int,
        from a: (x: Double, y: Double), to b: (x: Double, y: Double), reach: Int
    ) -> [Line] {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = (dx * dx + dy * dy).squareRoot()
        let outX = dy / length, outY = -dx / length
        let count = 2 * reach + 1
        // The light at every place, a pixel further each way than the steps.
        var light = [Double](repeating: 0, count: (count + 2) * places)
        soft.withUnsafeBufferPointer { soft in
            for k in 0 ..< count + 2 {
                let off = Double(k - reach - 1)
                for j in 0 ..< places {
                    let t: Double = along.0 + ((along.1 - along.0) * Double(j)) / Double(places - 1)
                    let px: Double = (a.x + dx * t) + outX * off
                    let py: Double = (a.y + dy * t) + outY * off
                    let x = min(max(px - 0.5, 0), Double(columns - 1))
                    let y = min(max(py - 0.5, 0), Double(rows - 1))
                    let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
                    let x1 = min(x0 + 1, columns - 1), y1 = min(y0 + 1, rows - 1)
                    let fx = x - Double(x0), fy = y - Double(y0)
                    let top: Double = soft[y0 * columns + x0] * (1 - fx) + soft[y0 * columns + x1] * fx
                    let bottom: Double = soft[y1 * columns + x0] * (1 - fx) + soft[y1 * columns + x1] * fx
                    light[k * places + j] = top * (1 - fy) + bottom * fy
                }
            }
        }
        var steps = [Double](repeating: 0, count: count * places)
        var plain = 0.0
        for k in 0 ..< count {
            for j in 0 ..< places {
                let step = (light[(k + 2) * places + j] - light[k * places + j]) / 2
                steps[k * places + j] = step
                plain += abs(step)
            }
        }
        plain /= Double(count * places)
        let each = places / parts
        let most = Int((lean * Double(reach) + 0.5).rounded(.down))
        var best = [Line](repeating: Line(counted: -1, first: 0, last: 0, over: 0), count: 3)
        steps.withUnsafeBufferPointer { steps in
            for first in 0 ..< count {
                for end in max(0, first - most) ..< min(count, first + most + 1) {
                    var either = 0.0, lighter = 0.0, darker = 0.0
                    for part in 0 ..< parts {
                        var mean = 0.0
                        for place in part * each ..< (part + 1) * each {
                            let way = Double(place) / Double(places - 1)
                            let at: Double = Double(first) + Double(end - first) * way + 0.5
                            let row = Int(at.rounded(.down))
                            mean = mean + steps[row * places + place]
                        }
                        mean = mean / Double(each)
                        either = either + abs(mean)
                        lighter = lighter + max(mean, 0)
                        darker = darker + max(-mean, 0)
                    }
                    let off = Double(abs(first - reach) + abs(end - reach))
                    let nearness: Double = 1 - (near * off) / (2 * Double(reach))
                    for kind in 0 ..< 3 {
                        let found: Double = (kind == 0 ? either : kind == 1 ? lighter : darker) / Double(parts)
                        let counted = found * nearness
                        if counted > best[kind].counted {
                            best[kind] = Line(
                                counted: counted, first: first - reach, last: end - reach,
                                over: plain > 0 ? found / plain : 0
                            )
                        }
                    }
                }
            }
        }
        return best
    }
}
