import UIKit

/// The demo's stand-in for the server's render: an artwork's e-paper look
/// (Resources/DemoImages/<stem>-ink.jpg, made by the server pipeline) laid
/// out on the panel canvas as the presentation settings say. Mirrors
/// server/src/frame_server/imaging/layout.py (plan_layout), mat.py,
/// caption.py and text.py, without the dithering.
enum DemoFraming {
    struct Art: Sendable {
        let caption: String
        let text: TextBlock
        let isPhoto: Bool
        var tint: UIColor?  // the "picture" mat, as the server picks it
        var darkTint: UIColor?  // and the "picture_dark" one
    }

    /// The wall text "Opis" prints on the mat (server: text.TextBlock).
    struct TextBlock: Hashable, Sendable {
        var title = ""
        var meta: [String] = []
        var body = ""

        /// The title and the credit as one line, for a card on the picture.
        var line: String { ([title] + meta).filter { !$0.isEmpty }.joined(separator: " · ") }
    }

    /// Crops for one orientation: chosen by the server's interest analysis
    /// for the demo works (DemoLibrary.json "framing"), or corrected by the user.
    typealias Crops = FramingCrops

    struct Window {
        let rect: CGRect  // on the canvas
        let box: CGRect  // part of the picture shown, in its pixels
        let role: String  // "picture", "fill" or "detail"
        let crop: Crop?
    }

    struct Plan {
        let fit: String  // resolved: "fit", "fill" or "description"
        let canvas: CGSize
        let windows: [Window]
        let captionAt: CGRect?  // right-aligned within; origin = top-left of the line
        var texts: [Lettering] = []  // "description": where the text is printed on the mat
        /// "fill": the caption on a white card on the picture; its bottom
        /// right corner and widest width (layout.Plan.card_at).
        var cardAt: (corner: CGPoint, width: CGFloat)?
    }

    /// "description": where the text goes and how (layout.Lettering).
    struct Lettering {
        let rect: CGRect
        var turned = false  // a quarter turn, read from the bottom up
        var brief = false  // the title and one credit line, no text below
        /// What of the text goes here: the title with the credit and the
        /// text itself side by side in a shallow strip.
        var part = Part.all

        enum Part { case all, head, body }

        func said(_ block: TextBlock) -> TextBlock {
            switch part {
            case .all: brief ? DemoFraming.brief(block) : block
            case .head: TextBlock(title: block.title, meta: block.meta)
            case .body: TextBlock(title: "", meta: [], body: block.body)
            }
        }
    }

    /// A further frame's letters over the main frame's for its canvas
    /// (`frames.extra.TEXT_SCALE`).
    static let smallFrameText: CGFloat = 1.4

    /// The canvas letters are sized by, `smallFrameText` times larger for a
    /// further frame.
    private static func lettered(_ canvas: CGSize, closeUps: Bool) -> CGSize {
        let scale = closeUps ? 1 : smallFrameText
        return CGSize(width: canvas.width * scale, height: canvas.height * scale)
    }

    /// The panel canvas at half resolution (the frame is 2560×1440).
    static func canvas(_ orientation: String) -> CGSize {
        orientation == "portrait" ? CGSize(width: 720, height: 1280) : CGSize(width: 1280, height: 720)
    }

    static func stem(_ id: String) -> String {
        id.replacingOccurrences(of: ":", with: "_").replacingOccurrences(of: "/", with: "_")
    }

    /// Museum-label text, as the server's `caption_for(dated=False)`: the
    /// label on the frame goes without the date.
    static func caption(for item: Item) -> String {
        if item.kind == .photo {
            return [item.displayTitle, item.photoLine].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return [item.artist, item.title].filter { !$0.isEmpty }.joined(separator: " — ")
    }

    /// What "Opis" prints, as the server's `text_block_for`.
    static func textBlock(for item: Item) -> TextBlock {
        if item.kind == .photo {
            let meta = [item.photoLine, item.photo?.contributor ?? ""].filter { !$0.isEmpty }
            return TextBlock(title: item.displayTitle, meta: meta)
        }
        // The author's nationality before the date (player.text_block_for: the museum's own word).
        let head = item.artistBio.split(whereSeparator: { ",(;".contains($0) }).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        let who = head.isEmpty || head.contains(where: \.isNumber) ? "" : head
        let detail = [who, item.dateText, item.medium].filter { !$0.isEmpty }.joined(separator: " · ")
        let body = item.description.isEmpty
            ? [item.museum, item.credit].filter { !$0.isEmpty }.joined(separator: ", ")
            : item.description
        return TextBlock(title: item.title, meta: [item.artist, detail].filter { !$0.isEmpty }, body: body)
    }

    /// Pixel size of the image the demo frames (the e-paper look, else the original).
    static func pixelSize(_ id: String) -> CGSize? {
        guard let url = source(id), let image = UIImage(contentsOfFile: url.path)?.cgImage else { return nil }
        return CGSize(width: image.width, height: image.height)
    }

    /// The image the demo frames: the bundled e-paper look, else the bundled
    /// original, else a photo uploaded in this demo session. `own`: in the
    /// work's own colours, as a further frame's pictures are in the app.
    static func source(_ id: String, own: Bool = false) -> URL? {
        let stem = stem(id)
        for name in own ? [stem] : [stem + "-ink", stem] {
            if let url = Bundle.main.url(forResource: name, withExtension: "jpg") { return url }
        }
        let upload = uploadURL(id)
        return FileManager.default.fileExists(atPath: upload.path) ? upload : nil
    }

    /// Where the demo keeps a photo "uploaded" from the camera roll.
    static func uploadURL(_ id: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DemoUploads", isDirectory: true)
            .appendingPathComponent(stem(id) + ".jpg")
    }

    /// The dark mat from the light one, where the server's is not known: the
    /// same hue, deep and muted.
    static func deep(_ tint: UIColor) -> UIColor {
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        tint.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return UIColor(hue: hue, saturation: min(0.1 + saturation * 1.5, 0.35), brightness: 0.25, alpha: 1)
    }

    /// A rough stand-in for the server's picture tint (mat.picture_tint), for
    /// photos uploaded in the demo: the average hue, pale.
    static func tint(of image: CGImage) -> UIColor {
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        pixel.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        let average = UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        return UIColor(hue: hue, saturation: min(saturation * 0.3, 0.16), brightness: 0.93, alpha: 1)
    }

    // MARK: Planning (layout.py)

    static func captionSize(_ canvas: CGSize) -> CGFloat {
        max(9, (min(canvas.width, canvas.height) * 0.02).rounded())
    }

    static func captionBand(_ canvas: CGSize) -> CGFloat {
        (captionSize(canvas) * 2.6).rounded()
    }

    /// The picture in a mat window: all of it, to its edges (layout.whole).
    static func whole(_ size: CGSize) -> CGRect {
        CGRect(origin: .zero, size: size)
    }

    static func cropBox(_ size: CGSize, aspect: CGFloat, crop: Crop) -> CGRect {
        var w = size.width, h = size.height
        if size.width / size.height > aspect { w = size.height * aspect } else { h = size.width / aspect }
        w /= crop.zoom
        h /= crop.zoom
        let cx = min(max(crop.x * size.width, w / 2), size.width - w / 2)
        let cy = min(max(crop.y * size.height, h / 2), size.height - h / 2)
        return CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h)
    }

    /// Canvas share left beside the picture at full height (or width).
    private static func room(_ size: CGSize, _ canvas: CGSize) -> CGFloat {
        let ratio = size.width / size.height
        if ratio < canvas.width / canvas.height { return 1 - canvas.height * ratio / canvas.width }
        return 1 - canvas.width / ratio / canvas.height
    }

    static func resolveFit(_ size: CGSize, canvas: CGSize, fit: String) -> String {
        let ratio = size.width / size.height, target = canvas.width / canvas.height
        if fit == "auto" {
            if abs(ratio - target) / max(ratio, target) <= 0.12 { return "fill" }
            return room(size, canvas) >= 0.35 ? "description" : "fit"
        }
        return fit
    }

    static func plan(
        _ size: CGSize, canvas: CGSize, presentation: Presentation, caption: Bool, crops: Crops?,
        text: TextBlock? = nil, closeUps: Bool = true
    ) -> Plan {
        switch resolveFit(size, canvas: canvas, fit: presentation.fit) {
        case "fill":
            return planFill(size, canvas, caption, crops?.fill)
        case "description":
            // Without the text at hand: about a short wall text's height.
            let height: (CGFloat) -> CGFloat = { width in
                text.map { textHeight($0, width: width, canvas: lettered(canvas, closeUps: closeUps)) }
                    ?? (min(canvas.width, canvas.height) * 0.28).rounded()
            }
            guard closeUps else { return planWorkAndText(size, canvas, crops?.picture, height) }
            return planDescription(size, canvas, crops, height)
        default:
            return planFit(size, canvas, presentation.margin, caption, crops?.fit)
        }
    }

    /// "Passe-partout" uncropped: `whole` as a crop (layout.WHOLE).
    static let wholeCrop = Crop(zoom: 1)

    private static func fitted(_ aspect: CGFloat, _ availW: CGFloat, _ availH: CGFloat) -> CGSize {
        if availW / availH > aspect { return CGSize(width: max(1, (availH * aspect).rounded()), height: availH) }
        return CGSize(width: availW, height: max(1, (availW / aspect).rounded()))
    }

    /// "Passe-partout": where the mat window may go (layout.fit_area).
    static func fitArea(_ canvas: CGSize, margin: Double, caption: Bool) -> CGRect {
        let pad = (min(canvas.width, canvas.height) * margin).rounded()
        let bottom = caption ? max(pad, captionBand(canvas)) : pad
        return CGRect(x: pad, y: pad, width: canvas.width - 2 * pad, height: canvas.height - pad - bottom)
    }

    /// The picture in one mat window: whole, or cropped to any shape.
    private static func planFit(_ size: CGSize, _ canvas: CGSize, _ margin: Double, _ caption: Bool, _ crop: Crop?) -> Plan {
        let chosen = crop ?? wholeCrop
        let aspect = chosen.aspect.map { CGFloat($0) } ?? size.width / size.height
        let area = fitArea(canvas, margin: margin, caption: caption)
        let pad = area.minY, availW = area.width, availH = area.height
        let sized = fitted(aspect, availW, availH)
        let rect = CGRect(
            x: ((canvas.width - sized.width) / 2).rounded(.down), y: pad + ((availH - sized.height) / 2).rounded(.down),
            width: sized.width, height: sized.height
        )
        let at = caption ? CGRect(x: rect.minX, y: rect.maxY + (captionSize(canvas) * 0.6).rounded(), width: rect.width, height: captionSize(canvas) * 1.4) : nil
        let window = Window(rect: rect, box: cropBox(size, aspect: aspect, crop: chosen), role: "picture", crop: chosen)
        return Plan(fit: "fit", canvas: canvas, windows: [window], captionAt: at)
    }

    private static func planFill(_ size: CGSize, _ canvas: CGSize, _ caption: Bool, _ crop: Crop?) -> Plan {
        let rect = CGRect(origin: .zero, size: canvas)
        let chosen = crop ?? Crop()
        let window = Window(rect: rect, box: cropBox(size, aspect: rect.width / rect.height, crop: chosen), role: "fill", crop: chosen)
        var plan = Plan(fit: "fill", canvas: canvas, windows: [window], captionAt: nil)
        if caption {  // layout.CARD_INSET, CARD_MAX_WIDTH
            let pad = (min(canvas.width, canvas.height) * 0.018).rounded()
            plan.cardAt = (CGPoint(x: canvas.width - pad, y: canvas.height - pad), canvas.width * 0.6)
        }
        return plan
    }

    /// The close-up as close as the source's pixels allow, and at least 1.8×
    /// the picture beside it, shown at `picture` canvas points per source
    /// pixel (layout.detail_zoom).
    static func detailZoom(_ size: CGSize, aspect: CGFloat, windowWidth: CGFloat, picture: CGFloat) -> CGFloat {
        let cover = min(size.width, size.height * aspect)
        // The demo's canvas is half the panel's: its window half as wide.
        let closest = cover * 1.6 / (windowWidth * 2)
        let least = 1.8 * picture * cover / windowWidth
        return min(max(1.5, min(3, closest), least), 8)
    }

    /// "description" (Mateusz 2026-12-17): the whole work from edge to edge,
    /// its close-ups and its text sharing the rest within one fixed margin
    /// (layout._plan_description): a very narrow work centred with a
    /// close-up each side, a narrower one centred with close-ups at its left
    /// and the text at its right, one a little wider than square at the left
    /// with two close-ups and the text beside it, a wide one on top with the
    /// text and up to three close-ups below; one of about the frame's shape
    /// keeps only a caption.
    private static func planDescription(
        _ size: CGSize, _ canvas: CGSize, _ crops: Crops?, _ textHeight: (CGFloat) -> CGFloat
    ) -> Plan {
        let (cw, ch) = (canvas.width, canvas.height)
        let short = min(cw, ch)
        func px(_ v: CGFloat) -> CGFloat { (v * short / 1440).rounded() }
        let u = (short * Panel.descriptionMargin).rounded()
        let ratio = size.width / size.height
        var texts: [Lettering] = []
        var rects: [CGRect] = []
        let main: CGRect
        if ratio <= cw / ch {  // the full height
            let pw = min(cw, (ch * ratio).rounded())
            let x0 = ((cw - pw) / 2).rounded(.down)
            let side = x0 - 2 * u, h = ch - 2 * u, strip = cw - pw - 2 * u
            if side > px(850) {
                main = CGRect(x: x0, y: 0, width: pw, height: ch)
                let right = x0 + pw + u
                let th = min(textHeight(side), h - px(300) - u)
                rects.append(CGRect(x: u, y: u, width: side, height: h))
                if th > 0 {
                    rects.append(CGRect(x: right, y: u, width: side, height: h - th - u))
                    texts.append(Lettering(rect: CGRect(x: right, y: u + h - th, width: side, height: th)))
                } else {
                    rects.append(CGRect(x: right, y: u, width: side, height: h))
                }
            } else if side >= px(300) {
                main = CGRect(x: x0, y: 0, width: pw, height: ch)
                let (n, dh, _) = shared(h, side, u, px(300))
                rects += (0 ..< n).map { CGRect(x: u, y: u + CGFloat($0) * (dh + u), width: side, height: dh) }
                texts.append(Lettering(rect: CGRect(x: x0 + pw + u, y: u, width: side, height: h), turned: side < px(480)))
            } else if strip >= px(480) {
                main = CGRect(x: 0, y: 0, width: pw, height: ch)
                let x = pw + u, th = textHeight(strip)
                let room = th > 0 ? h - th - u : h
                let n = ((room - u) / 2).rounded(.down) >= px(300) ? 2 : room >= px(300) ? 1 : 0
                let dh = n > 0 ? ((room - CGFloat(n - 1) * u) / CGFloat(n)).rounded(.down) : 0
                rects += (0 ..< n).map { CGRect(x: x, y: u + CGFloat($0) * (dh + u), width: strip, height: dh) }
                if th > 0 {
                    let at = n > 0 ? u + h - th : u
                    texts.append(Lettering(rect: CGRect(x: x, y: at, width: strip, height: h - at + u)))
                }
            } else if strip >= px(120) {
                main = CGRect(x: 0, y: 0, width: pw, height: ch)
                texts.append(Lettering(rect: CGRect(x: pw + u, y: u, width: strip, height: h), turned: true, brief: strip < px(240)))
            } else {
                return nearlyItsShape(size, canvas, crops?.picture, u, px(120))
            }
        } else {  // the full width
            let ph = min(ch, (cw / ratio).rounded())
            let h = ch - ph - 2 * u
            guard h >= px(120) else { return nearlyItsShape(size, canvas, crops?.picture, u, px(120)) }
            main = CGRect(x: 0, y: 0, width: cw, height: ph)
            let y = ph + u, w = cw - 2 * u
            if h < px(300) {
                texts.append(Lettering(rect: CGRect(x: u, y: y, width: w, height: h), brief: h < px(240)))
            } else {
                let tw = min(px(620), w)
                let rest = w - tw - u, x = u + tw + u
                let (n, dw, across) = shared(rest, h, u, px(300), row: true)
                let (_, _, down) = shared(h, rest, u, px(300))
                let pair = ((w - u) / 2).rounded(.down), th = textHeight(w)
                let pairH = min((pair * 4 / 3).rounded(), th > 0 ? h - th - u : h)
                if down > across, pairH >= px(300) {
                    // A tall strip (the portrait frame): two close-ups side by side, the text under them.
                    let top = y + ((h - pairH - (th > 0 ? u + th : 0)) / 2).rounded(.down)
                    rects += (0 ..< 2).map { CGRect(x: u + CGFloat($0) * (pair + u), y: top, width: pair, height: pairH) }
                    if th > 0 { texts.append(Lettering(rect: CGRect(x: u, y: top + pairH + u, width: w, height: th))) }
                } else {
                    rects += (0 ..< n).map { CGRect(x: x + CGFloat($0) * (dw + u), y: y, width: dw, height: h) }
                    texts.append(Lettering(rect: CGRect(x: u, y: y, width: rects.isEmpty ? w : tw, height: h)))
                }
            }
        }
        let shown = crops?.picture ?? wholeCrop
        let box = crops?.picture.map { cropBox(size, aspect: main.width / main.height, crop: $0) } ?? whole(size)
        var windows = [Window(rect: main, box: box, role: "picture", crop: shown)]
        if let first = rects.first {
            let aspect = first.width / first.height
            // Without the server's hint: the upper middle, then either side of it.
            let zoom = detailZoom(size, aspect: aspect, windowWidth: first.width, picture: main.width / box.width)
            let given = [crops?.detail].compactMap { $0 } + (crops?.more ?? [])
            let guesses = [Crop(x: 0.5, y: 0.35, zoom: zoom), Crop(x: 0.3, y: 0.6, zoom: zoom), Crop(x: 0.7, y: 0.6, zoom: zoom)]
            for (index, rect) in rects.enumerated() {
                let crop = index < given.count ? given[index] : guesses[index % guesses.count]
                windows.append(Window(rect: rect, box: cropBox(size, aspect: rect.width / rect.height, crop: crop), role: "detail", crop: crop))
            }
        }
        return Plan(fit: "description", canvas: canvas, windows: windows, captionAt: nil, texts: texts)
    }

    /// "Opis" of a further frame: the whole work and its text, no close-ups
    /// (layout._plan_work_and_text).
    private static func planWorkAndText(
        _ size: CGSize, _ canvas: CGSize, _ picture: Crop?, _ textHeight: (CGFloat) -> CGFloat
    ) -> Plan {
        let (cw, ch) = (canvas.width, canvas.height)
        let short = min(cw, ch), ratio = size.width / size.height
        let u = (short * Panel.descriptionMargin).rounded()
        let least = (short * 0.3 * smallFrameText).rounded(), widest = (short * 0.5 * smallFrameText).rounded()
        let low = (short * 0.13 * smallFrameText).rounded()
        func under(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> [Lettering] {
            if w < 2.9 * least { return [Lettering(rect: CGRect(x: x, y: y, width: w, height: h))] }
            let head = ((w - u) * 2 / 5).rounded(.down)
            return [
                Lettering(rect: CGRect(x: x, y: y, width: head, height: h), part: .head),
                Lettering(rect: CGRect(x: x + head + u, y: y, width: w - u - head, height: h), part: .body),
            ]
        }
        var main: CGRect
        var texts: [Lettering] = []
        let beside = cw - (ch * ratio).rounded() - 2 * u, below = ch - (cw / ratio).rounded() - 2 * u
        if textHeight(least) == 0 {
            let whole = fitted(ratio, cw, ch)
            main = CGRect(x: ((cw - whole.width) / 2).rounded(.down), y: ((ch - whole.height) / 2).rounded(.down), width: whole.width, height: whole.height)
        } else if beside >= least {
            let pw = (ch * ratio).rounded(), tw = min(beside, widest)
            let th = min(textHeight(tw), ch - 2 * u)
            let x = beside > tw * 1.25 ? max(0, ((cw - pw - 2 * u - tw) / 2).rounded(.down)) : 0
            main = CGRect(x: x, y: 0, width: pw, height: ch)
            texts = [Lettering(rect: CGRect(x: x + pw + u, y: ch - u - th, width: tw, height: th + u))]
        } else if below >= low {
            let ph = (cw / ratio).rounded(), w = cw - 2 * u
            main = CGRect(x: 0, y: 0, width: cw, height: ph)
            texts = under(u, ph + u, w, below + (u / 2).rounded(.down))
            let spare = below - textHeight(min(w, widest))
            if texts.count == 1, spare > 0 {
                main.origin.y = spare >= ch / 5 ? (spare / 2).rounded(.down) : 0
                let top = main.maxY + u
                texts = [Lettering(rect: CGRect(x: u, y: top, width: w, height: ch - top))]
            }
        } else {
            // Little room left: the work stays as large, the text gives way.
            let strip = (short * 120 / 1440 * smallFrameText).rounded()
            if ratio <= cw / ch, beside >= strip {
                let pw = (ch * ratio).rounded()
                main = CGRect(x: 0, y: 0, width: pw, height: ch)
                texts = [Lettering(
                    rect: CGRect(x: pw + u, y: u, width: beside, height: ch - 2 * u), turned: true, brief: beside < 2 * strip
                )]
            } else if ratio > cw / ch, below >= strip {
                let ph = (cw / ratio).rounded()
                main = CGRect(x: 0, y: 0, width: cw, height: ph)
                texts = [Lettering(rect: CGRect(x: u, y: ph + u, width: cw - 2 * u, height: below), brief: true)]
            } else {
                return nearlyItsShape(size, canvas, picture, u, strip, scale: smallFrameText)
            }
        }
        let box = picture.map { cropBox(size, aspect: main.width / main.height, crop: $0) } ?? whole(size)
        let window = Window(rect: main, box: box, role: "picture", crop: picture ?? wholeCrop)
        return Plan(fit: "description", canvas: canvas, windows: [window], captionAt: nil, texts: texts)
    }

    /// How many close-ups (up to three) share a column (`row`: a row), the
    /// length of each and how good their shape is (layout._shared).
    private static func shared(
        _ length: CGFloat, _ breadth: CGFloat, _ gap: CGFloat, _ least: CGFloat, row: Bool = false
    ) -> (Int, CGFloat, CGFloat) {
        var best: (Int, CGFloat, CGFloat) = (0, 0, -1)
        for n in 1 ... 3 {
            let each = ((length - CGFloat(n - 1) * gap) / CGFloat(n)).rounded(.down)
            if each < least { break }
            let good = goodShape(row ? each / breadth : breadth / each)
            let better = row ? good > 0 && good >= best.2 - 0.05 : good > best.2 + 0.05
            if best.0 == 0 || better { best = (n, each, row ? max(good, best.2) : good) }
        }
        return best
    }

    /// 1 for a close-up between 3:4 and 7:5, less the further outside.
    private static func goodShape(_ aspect: CGFloat) -> CGFloat {
        let off = max(log(0.75) - log(aspect), log(aspect) - log(1.4), 0)
        return max(0, 1 - off / 0.8)
    }

    /// About the frame's shape: cut a little to open a strip for a caption,
    /// or filling the screen with it on a card (layout._nearly_its_shape).
    private static func nearlyItsShape(_ size: CGSize, _ canvas: CGSize, _ picture: Crop?, _ u: CGFloat, _ least: CGFloat, scale: CGFloat = 1) -> Plan {
        let (cw, ch) = (canvas.width, canvas.height)
        let ratio = size.width / size.height, beside = ratio <= cw / ch
        let need = least + 2 * u
        let openedRatio = beside ? (cw - need) / ch : cw / (ch - need)
        let opened = 1 - min(ratio, openedRatio) / max(ratio, openedRatio)
        let filled = 1 - min(ratio, cw / ch) / max(ratio, cw / ch)
        let chosen = picture ?? Crop(), shown = picture ?? wholeCrop
        if opened < filled {
            let main: CGRect, text: Lettering
            if beside {
                main = CGRect(x: 0, y: 0, width: cw - need, height: ch)
                text = Lettering(rect: CGRect(x: cw - need + u, y: u, width: least, height: ch - 2 * u), turned: true, brief: true)
            } else {
                main = CGRect(x: 0, y: 0, width: cw, height: ch - need)
                text = Lettering(rect: CGRect(x: u, y: ch - need + u, width: cw - 2 * u, height: least), brief: true)
            }
            let window = Window(rect: main, box: cropBox(size, aspect: main.width / main.height, crop: chosen), role: "picture", crop: shown)
            return Plan(fit: "description", canvas: canvas, windows: [window], captionAt: nil, texts: [text])
        }
        let window = Window(rect: CGRect(origin: .zero, size: canvas), box: cropBox(size, aspect: cw / ch, crop: chosen), role: "picture", crop: shown)
        var plan = Plan(fit: "description", canvas: canvas, windows: [window], captionAt: nil)
        let pad = (min(cw, ch) * 0.018).rounded()
        plan.cardAt = (CGPoint(x: cw - pad, y: ch - pad), cw * min(0.6 * scale, 0.9))
        return plan
    }

    // MARK: Drawing (mat.py, caption.py)

    /// The mats as the server's preview shows them: nominal colours, the
    /// correction for the inks is left to the panel's image.
    static func matColor(_ name: String) -> UIColor {
        switch name {
        case "cream": UIColor(red: 1, green: 0.973, blue: 0.855, alpha: 1)
        case "grey": UIColor(white: 0.68, alpha: 1)
        case "black": .black
        default: .white
        }
    }

    /// File URL of the framed preview; rendered once per framing and cached.
    /// `canvas` and `presentation`: a further frame's (`DemoBackend.extraFramed`),
    /// in place of the main frame's by `settings`.
    static func framed(
        _ id: String, art: Art, settings: FrameSettings, crops: Crops?,
        canvas: CGSize? = nil, presentation: Presentation? = nil
    ) -> URL? {
        let pres = presentation ?? (art.isPhoto ? settings.photo : settings.art)
        let stem = stem(id)
        let board = switch pres.mat {
        case "picture": art.tint ?? matColor("cream")
        case "picture_dark": art.darkTint ?? deep(art.tint ?? matColor("cream"))
        default: matColor(pres.mat)
        }
        let size = canvas ?? Self.canvas(settings.orientation)
        // "2": a small frame's "Opis" laid out anew on 2026-12-26.
        let key = ["2", settings.orientation, pres.key, art.caption, "\(art.text)", "\(board)", "\(String(describing: crops))", "\(size)", canvas == nil ? "" : "own"]
            .joined(separator: "|")
        let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DemoFrames", isDirectory: true)
        let output = directory.appendingPathComponent("\(stem)-\(settings.orientation)-\(pres.fit)-\(fnv(key)).jpg")
        if FileManager.default.fileExists(atPath: output.path) { return output }
        guard let source = source(id, own: canvas != nil), let image = UIImage(contentsOfFile: source.path), let cgImage = image.cgImage
        else { return nil }
        let white = isDark(board)

        let pixels = CGSize(width: cgImage.width, height: cgImage.height)
        let layout = plan(
            pixels, canvas: size, presentation: pres, caption: pres.label && !art.caption.isEmpty, crops: crops, text: art.text,
            closeUps: canvas == nil
        )
        let letters = lettered(size, closeUps: canvas == nil)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.85) { context in
            board.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            for window in layout.windows {
                if let part = cgImage.cropping(to: window.box.integral) {
                    UIImage(cgImage: part).draw(in: window.rect)
                }
            }
            drawBevels(layout, board: board, mat: pres.mat, in: context.cgContext)
            if let at = layout.captionAt {
                drawCaption(art.caption, in: at, canvas: size, white: white)
            }
            if let card = layout.cardAt {
                let said = layout.fit == "description" ? brief(art.text).line : art.caption
                drawCard(said, corner: card.corner, width: card.width, canvas: layout.fit == "description" ? letters : size, in: context.cgContext)
            }
            for lettering in layout.texts {
                let block = lettering.said(art.text)
                let rect = lettering.rect
                guard lettering.turned else {
                    drawText(block, in: rect, canvas: letters, white: white, caption: lettering.brief)
                    continue
                }
                // A quarter turn: the lines run up the strip, read from the bottom.
                let cg = context.cgContext
                cg.saveGState()
                cg.translateBy(x: rect.minX, y: rect.maxY)
                cg.rotate(by: -.pi / 2)
                drawText(block, in: CGRect(x: 0, y: 0, width: rect.height, height: rect.width), canvas: letters, white: white, caption: lettering.brief)
                cg.restoreGState()
            }
        }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: output, options: .atomic)
        } catch {
            return nil
        }
        return output
    }

    /// 45° bevels cut in the board's colour (a white core on the deep board,
    /// a dark grey one on the black), a little lighter at the bottom and
    /// right, darker at the top and left, and the mat's shadow on the
    /// picture under its top and left edges.
    private static func drawBevels(_ plan: Plan, board: UIColor, mat: String, in context: CGContext) {
        let short = min(plan.canvas.width, plan.canvas.height)
        let b = max(2, (short * 0.006).rounded()), shadow = max(2, (short * 0.006).rounded())
        let lit: UIColor, shaded: UIColor
        switch mat {
        case "picture_dark":
            lit = .white
            shaded = toward(.white, 0, 0.18)
        case "black":  // mat.BLACK_CORE
            lit = toward(board, 1, 0.34)
            shaded = toward(board, 1, 0.22)
        default:
            lit = toward(board, 1, 0.2)
            shaded = toward(board, 0, 0.15)
        }
        for window in plan.windows {
            let r = window.rect
            let open = (
                left: r.minX > 0, top: r.minY > 0,
                right: r.maxX < plan.canvas.width, bottom: r.maxY < plan.canvas.height
            )
            func fill(_ points: [CGPoint], _ color: UIColor) {
                context.beginPath()
                context.addLines(between: points)
                context.closePath()
                context.setFillColor(color.cgColor)
                context.fillPath()
            }
            if open.top {
                fill([CGPoint(x: r.minX - b, y: r.minY - b), CGPoint(x: r.maxX + b, y: r.minY - b), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.minY)], shaded)
            }
            if open.left {
                fill([CGPoint(x: r.minX - b, y: r.minY - b), CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX - b, y: r.maxY + b)], shaded)
            }
            if open.bottom {
                fill([CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.maxX + b, y: r.maxY + b), CGPoint(x: r.minX - b, y: r.maxY + b)], lit)
            }
            if open.right {
                fill([CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX + b, y: r.minY - b), CGPoint(x: r.maxX + b, y: r.maxY + b), CGPoint(x: r.maxX, y: r.maxY)], lit)
            }
            let colors = [UIColor.black.withAlphaComponent(0.22).cgColor, UIColor.black.withAlphaComponent(0).cgColor] as CFArray
            guard let gradient = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 1]) else { continue }
            context.saveGState()
            context.clip(to: r)
            if open.top {
                context.drawLinearGradient(gradient, start: CGPoint(x: r.minX, y: r.minY), end: CGPoint(x: r.minX, y: r.minY + shadow), options: [])
            }
            if open.left {
                context.drawLinearGradient(gradient, start: CGPoint(x: r.minX, y: r.minY), end: CGPoint(x: r.minX + shadow, y: r.minY), options: [])
            }
            context.restoreGState()
        }
    }

    /// "#rrggbb" as a colour.
    static func color(hex: String) -> UIColor? {
        guard hex.hasPrefix("#"), hex.count == 7, let value = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return UIColor(
            red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1
        )
    }

    /// Whether letters on this board should be white (mat.is_dark).
    static func isDark(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b < 0.4
    }

    /// Each sRGB component part of the way to `target` (sRGB is roughly even
    /// to the eye, like the server's cube-root mix).
    private static func toward(_ color: UIColor, _ target: CGFloat, _ amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(
            red: r + (target - r) * amount, green: g + (target - g) * amount,
            blue: b + (target - b) * amount, alpha: 1
        )
    }

    /// The caption on a small white card laid on the picture, with a soft
    /// shadow (caption.card_layout, shade_card; the canvas here is half size).
    /// Always the artist above, the title below (caption.caption_lines).
    private static func drawCard(_ text: String, corner: CGPoint, width: CGFloat, canvas: CGSize, in context: CGContext) {
        let size = (captionSize(canvas) * 0.8).rounded()  // caption.CARD_TEXT, CARD_PADDING
        let pad = CGSize(width: (size * 0.65).rounded(), height: (size * 0.4).rounded())
        let style = NSMutableParagraphStyle()
        style.alignment = .right  // flush right, ragged left
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size),
            .foregroundColor: UIColor(white: 0.1, alpha: 1),
            .paragraphStyle: style,
        ]
        let room = width - 2 * pad.width
        let lines = captionLines(text)
        let leading = (size * 0.25).rounded()
        let sizes = lines.map { ($0 as NSString).size(withAttributes: attributes) }
        let lineHeight = ceil(sizes.map(\.height).max() ?? size)
        let lineWidth = min(ceil(sizes.map(\.width).max() ?? 0), room)
        let textHeight = CGFloat(lines.count) * lineHeight + CGFloat(lines.count - 1) * leading
        let card = CGRect(
            x: corner.x - lineWidth - 2 * pad.width, y: corner.y - textHeight - 2 * pad.height,
            width: lineWidth + 2 * pad.width, height: textHeight + 2 * pad.height
        )
        context.saveGState()
        context.setShadow(offset: CGSize(width: 2, height: 7), blur: 8, color: UIColor.black.withAlphaComponent(0.5).cgColor)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(card)
        context.restoreGState()
        for (i, line) in lines.enumerated() {
            let origin = CGPoint(x: card.minX + pad.width, y: card.minY + pad.height + CGFloat(i) * (lineHeight + leading))
            (line as NSString).draw(in: CGRect(origin: origin, size: CGSize(width: lineWidth, height: lineHeight)), withAttributes: attributes)
        }
    }

    /// Always two lines, split at the first " — " (or " · " for photos),
    /// however short; each still shortened with "…" if it must be.
    static func captionLines(_ text: String) -> [String] {
        for separator in [" — ", " · "] {
            if let range = text.range(of: separator) {
                let head = text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                let tail = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
                if !head.isEmpty && !tail.isEmpty { return [head, tail] }
            }
        }
        return [text]
    }

    /// Right-aligned on the mat, like a museum label.
    private static func drawCaption(_ text: String, in rect: CGRect, canvas: CGSize, white: Bool) {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: captionSize(canvas)),
            .foregroundColor: white ? UIColor.white : UIColor(white: 0.1, alpha: 1),
            .paragraphStyle: style,
        ]
        (text as NSString).draw(in: rect, withAttributes: attributes)
    }

    /// Split after . ! ? when the next word starts with a capital (text.sentences).
    static func sentences(_ text: String) -> [String] {
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var out: [String] = []
        var current: [String] = []
        for word in words {
            let opening = word.drop(while: { "\"“(‘'".contains($0) })
            if let last = current.last, let end = last.last, ".!?".contains(end),
               opening.first?.isUppercase == true {
                out.append(current.joined(separator: " "))
                current = []
            }
            current.append(word)
        }
        if !current.isEmpty { out.append(current.joined(separator: " ")) }
        return out
    }

    /// The title and the credit on one line, no text below (text.brief).
    static func brief(_ block: TextBlock) -> TextBlock {
        let meta = block.meta.filter { !$0.isEmpty }.joined(separator: " · ")
        return TextBlock(title: block.title, meta: meta.isEmpty ? [] : [meta])
    }

    /// How tall `block` is at `width` with room for all of it (text.text_height).
    static func textHeight(_ block: TextBlock, width: CGFloat, canvas: CGSize) -> CGFloat {
        let short = min(canvas.width, canvas.height)
        let measure = min(width, (short * 0.5).rounded())
        func height(_ text: String, _ font: UIFont, leading: CGFloat, lines: Int) -> CGFloat {
            guard !text.isEmpty else { return 0 }
            let style = NSMutableParagraphStyle()
            style.lineHeightMultiple = leading
            let used = (text as NSString).boundingRect(
                with: CGSize(width: measure, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                attributes: [.font: font, .paragraphStyle: style], context: nil
            ).height
            return min(ceil(used), CGFloat(lines) * font.lineHeight * leading)
        }
        let serif = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body).withDesign(.serif)
        let bold = serif?.withSymbolicTraits(.traitBold).map { UIFont(descriptor: $0, size: (short * 0.03).rounded()) }
        var total = height(block.title, bold ?? .boldSystemFont(ofSize: (short * 0.03).rounded()), leading: 1.1, lines: 3)
        total += block.title.isEmpty ? 0 : (short * 0.007).rounded()
        for line in block.meta { total += height(line, .systemFont(ofSize: (short * 0.021).rounded()), leading: 1.25, lines: 1) }
        if !block.body.isEmpty {
            let body = serif.map { UIFont(descriptor: $0, size: (short * 0.015).rounded()) } ?? .systemFont(ofSize: (short * 0.015).rounded())
            total += (short * 0.02).rounded() + height(String(block.body.prefix(900)), body, leading: 1.3, lines: 40)
        }
        return total > 0 ? total + (short * 0.012).rounded() : 0
    }

    /// A museum wall text on the mat (text.py): serif title (up to three
    /// lines), the artist and date, a short rule, then as many whole sentences as fit.
    private static func drawText(_ block: TextBlock, in full: CGRect, canvas: CGSize, white: Bool, caption: Bool = false) {
        let short = min(canvas.width, canvas.height)
        // Lines of about 70 characters at most, like the server (MEASURE);
        // a caption runs the whole width, its title on one line.
        let width = caption ? full.width : min(full.width, (short * 0.5).rounded())
        let rect = CGRect(x: full.minX, y: full.minY, width: width, height: full.height)
        let ink = white ? UIColor.white : UIColor(white: 0.1, alpha: 1)
        let serif = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body).withDesign(.serif)
        func serifFont(_ size: CGFloat, bold: Bool = false) -> UIFont {
            let descriptor = bold ? serif?.withSymbolicTraits(.traitBold) : serif
            return descriptor.map { UIFont(descriptor: $0, size: size) } ?? UIFont.systemFont(ofSize: size)
        }
        let title = serifFont((short * 0.03).rounded(), bold: true)
        let meta = UIFont.systemFont(ofSize: (short * 0.021).rounded())
        let body = serifFont((short * 0.015).rounded())

        var cursor = rect.minY
        func draw(_ text: String, _ font: UIFont, lines: Int, leading: CGFloat) {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byWordWrapping
            style.lineHeightMultiple = leading
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: ink, .paragraphStyle: style]
            let room = CGRect(x: rect.minX, y: cursor, width: rect.width, height: max(0, rect.maxY - cursor))
            // Half a line of slack: laid-out lines run a little taller than
            // lineHeight × multiple, and a box exactly n lines high holds n - 1.
            let limit = (CGFloat(lines) + 0.5) * font.lineHeight * leading
            let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
            let box = CGRect(origin: room.origin, size: CGSize(width: room.width, height: min(room.height, limit)))
            (text as NSString).draw(with: box, options: options, attributes: attributes, context: nil)
            let used = (text as NSString).boundingRect(with: box.size, options: options, attributes: attributes, context: nil)
            cursor += min(box.height, ceil(used.height))
        }
        if !block.title.isEmpty {
            draw(block.title, title, lines: caption ? 1 : 3, leading: 1.1)
            cursor += (short * 0.007).rounded()
        }
        for line in block.meta where !line.isEmpty {
            draw(line, meta, lines: 1, leading: 1.25)
        }
        let rule = max(1, (short * 0.001).rounded())
        guard !block.body.isEmpty, cursor + rule + short * 0.03 < rect.maxY else { return }
        cursor += (short * 0.008).rounded()
        ink.setFill()
        UIRectFill(CGRect(x: rect.minX, y: cursor, width: (rect.width * 0.12).rounded(), height: rule))
        cursor += rule + (short * 0.01).rounded()

        // As many whole sentences as fit; an ellipsis only if not even one does.
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 1.3
        let attributes: [NSAttributedString.Key: Any] = [.font: body, .foregroundColor: ink, .paragraphStyle: style]
        let space = CGSize(width: rect.width, height: max(0, rect.maxY - cursor))
        var chosen: [String] = []
        for sentence in sentences(block.body) {
            let candidate = (chosen + [sentence]).joined(separator: " ") as NSString
            let height = candidate.boundingRect(
                with: CGSize(width: space.width, height: .greatestFiniteMagnitude),
                options: .usesLineFragmentOrigin, attributes: attributes, context: nil
            ).height
            if height > space.height || candidate.length > 900 { break }
            chosen.append(sentence)
        }
        let text = chosen.isEmpty ? block.body : chosen.joined(separator: " ")
        (text as NSString).draw(
            with: CGRect(origin: CGPoint(x: rect.minX, y: cursor), size: space),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes, context: nil
        )
    }

    /// Stable short hash for cache file names.
    private static func fnv(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
