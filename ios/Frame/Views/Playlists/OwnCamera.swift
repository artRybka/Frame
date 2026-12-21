import AVFoundation
import CoreMotion
import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import Vision

/// What the camera gives the steps after it: the first photograph, those
/// taken from either side of the work (the scan, for the glare), and
/// the LiDAR's depth for the size (Mateusz 2026-11-16 chose "Wymiar + skan
/// z 3 zdjęć + 48 MP").
struct OwnShots {
    var first: UIImage
    var sides: [UIImage] = []
    /// From how far to the side each side photograph was taken (degrees;
    /// negative: from the work's left), as the phone counted it.
    var angles: [Double] = []
    /// What the camera noted of the scan as it went (seconds after the
    /// first photograph its marks came, how fast the phone turned at each
    /// side one…): it goes to the server with the scan, for the tuning.
    var trace: [String: Double] = [:]
    var depth: OwnDepth? = nil
    /// The photographs' own files, the first's and then the sides': every
    /// pixel as the camera wrote them (48 MP), which is what the server is
    /// sent (Mateusz 2026-11-16: "zdecydowanie wyższą jakość niż 4000px").
    /// The pictures above are small copies for the screen. Empty for the
    /// demo's photographs.
    var files: [Data] = []
    /// The rectangle the camera followed when the first photograph was
    /// taken (its corners 0–1 across and down the photograph, from the top
    /// left round by the right): where the work is when the server's
    /// model has no answer. Most often the frame's outer edge.
    var outline: [[Double]]? = nil
    /// The first photograph as the sensor took it (Apple ProRAW, a DNG),
    /// where the camera can give it: a colour chart beside the work is
    /// read in that light on the phone (`PhoneChart`). `files[0]` is the
    /// phone's own picture of the same moment.
    var raw: Data? = nil
    /// Where the camera saw a colour chart's patches as the first
    /// photograph was taken (`OwnChartSeen`; their corners as `outline`'s
    /// are): kept out of the wall the room's light is first read by
    /// (`OwnAhead.light`), and said in the scan's note, where a chart
    /// seen and not read in the sensor's light shows.
    var chart: [[Double]]? = nil
    /// The room tracking's picture of the work from where the first was
    /// taken (`OwnArSession.same`), as a side photograph's file is: the
    /// side photographs' colours are brought to the first's by it.
    var same: Data? = nil
    /// The work in the phone's lamp's light where a side had
    /// its photograph (`OwnLamp`): kept with what the scan was made of,
    /// and nothing of the scan is made by them yet.
    var lamps: [OwnLampShot] = []
    /// The work from the last side as the sensor took it, without the
    /// lamp and with it (`OwnPair`): kept with what the scan was made of.
    var pair: OwnPairShot? = nil

    /// The file of the `index`-th photograph (0, the first), if it has one.
    func file(_ index: Int) -> Data? {
        files.count == sides.count + 1 && files.indices.contains(index) ? files[index] : nil
    }

    /// From how far to the side the `index`-th side photograph was taken,
    /// when the phone said.
    func angle(_ index: Int) -> Double? {
        angles.count == sides.count && angles.indices.contains(index) ? angles[index] : nil
    }
}

/// "Dodaj własne dzieło" opening straight on the camera (Mateusz
/// 2026-11-15: "Po wybraniu „Dodaj własne dzieło” najlepiej byłoby od
/// razu pokazać aparat ale z dodatkową krótką instrukcją"): the picture
/// as it will be taken (3 : 4, nothing cut off), the work's outline as the
/// camera finds it, a word of advice, and Photos beside it. The first
/// photograph is taken from the front, by itself once the work is whole
/// in the picture, large enough and still; then he walks round the work
/// in one arc, to the left and to the right in whichever order, and one
/// from each side takes itself where the phone slows some 30° off
/// (`OwnScanArc`; Mateusz 2026-11-16: "pierwsze zdjęcie na wprost, a
/// kolejne pod większym kątem"; no shutter, "skoro zdjęcie robi się
/// samo", but when the work's edges are not found; 2026-11-18, the one
/// arc: "może da się to zbudować jeszcze lepiej, intuicyjniej i
/// szybciej"). The simulator has no camera: the demo shows its wall
/// photograph and a shutter.
struct OwnCamera: View {
    /// Leaves the steps (the back arrow at the top left).
    let close: () -> Void
    /// The photographs taken, or the one picked.
    let took: (OwnShots) -> Void
    /// A scan's photographs so far, when one is taken and more are to
    /// come (nil: the scan is begun anew): they can be on their way to the
    /// server while he walks to the side.
    var early: ((OwnShots?) -> Void)? = nil
    /// The wall about the work told the room's light in the scan's first
    /// photograph (`OwnAhead.light`) and the pair with the phone's
    /// flash, which is for where no wall and no mount tells it, is left
    /// out (`OwnPair.spared`; Mateusz 2026-12-06 18:25 UTC: "na pewno 5
    /// jeżeli zadziała").
    var walled = false
    /// What is scanned is a further frame's chart of inks
    /// (`OwnWorkFlow.Mode.chart`): the camera says so over its picture,
    /// promises no evening of the light (none is done of a chart) and
    /// takes no photograph out of Photos. And its one photograph is the
    /// scan (Mateusz 2026-12-20 22:33 UTC: "Trzeba zostawić zdjęcie na
    /// wprost lub pod lekkim kątem. bez składania z bocznymi."): none
    /// from the sides, nothing made one, the frame's glass seen a little
    /// from the side where it shines from the front (`OwnScanView.slight`),
    /// and the shutter his from the start.
    var inks = false
    /// The server is looking at the photograph: it stays, frozen, under a word.
    var finding: UIImage? = nil
    var findingText = "Szukam dzieła na zdjęciu…"

    @Environment(AppModel.self) private var model
    @State private var camera = OwnCameraSession()
    @State private var access = OwnCameraSession.Access.none
    @State private var shooting = false
    @State private var library = false
    @State private var picked: PhotosPickerItem?
    @State private var flash = false
    /// How far the buttons' icons turn to stay upright: the screen stays
    /// upright (the app is portrait), the phone may be held sideways for a
    /// wide work (Mateusz 2026-11-16: "działa tylko w pionie").
    @State private var tilt: Double = 0
    /// The scan under way: the first photograph taken, the sides to come.
    @State private var scan: OwnShots?
    /// The side photographs so far: which sides are done.
    @State private var arc = OwnScanArc()
    /// What the hand feels on the way to a side and when it is done.
    @State private var haptics = OwnScanHaptics()
    /// When the first photograph was taken, and what the scan has noted
    /// of itself since (`OwnShots.trace`).
    @State private var began: Date?
    @State private var trace: [String: Double] = [:]
    /// No photographs in passing: one could not be taken, or the server
    /// is one from before it took them (`OwnScanArc.extras`).
    @State private var plain = false
    /// One is being taken in passing: nothing shows of it.
    @State private var quiet = false
    /// The photograph being taken, in its parts: the ring fills by them.
    @State private var taking: OwnShotTaking?
    /// The phone moved while the first photograph was being taken: it is
    /// given up once the camera is done with it (`slip`), and how many
    /// times that has been since the scan was begun.
    @State private var slipped = false
    @State private var slips = 0
    /// More works than one are in the picture and he has pointed at none.
    @State private var several = false
    /// Where he last pointed at a work (0–1 on the screen's picture).
    @State private var pointed: OwnAim?
    /// A colour chart beside the work, as the camera sees it now.
    @State private var chart: [CGPoint]?
    @State private var guide = OwnScanGuide()
    /// The work's outline as the camera sees it now (0–1 on the screen's
    /// picture).
    @State private var outline: [CGPoint]?
    /// That outline as it is drawn before the first photograph: steadied.
    @State private var shown = OwnOutlineShown()
    /// The chart's patches as their line is drawn: steadied the same way.
    @State private var charted = OwnOutlineShown()
    /// Since when no outline has been seen.
    @State private var lostSince: Date? = .now
    /// The outline at the first photograph, as the world stands.
    @State private var front: [CGPoint]?
    /// Since when all has been as the next photograph needs it.
    @State private var holdSince: Date?
    /// The shutter is out: the work's edges were not found for a while,
    /// or found and the photograph not taken (`stuck`).
    @State private var manual = false
    /// For how long the work has been seen before the first photograph
    /// with that photograph not taken.
    @State private var stuck = OwnScanStuck()
    /// Since when he has stood where a side photograph is taken with the
    /// work's corners not found.
    @State private var blindSince: Date?
    /// The camera has little light.
    @State private var dim = false
    /// The room's light falls on the work unevenly, by the wall about its
    /// outline in the running picture (`OwnEven.said`).
    @State private var uneven = false
    /// How far the work is while he aims (metres, where the LiDAR says)
    /// and the least distance the lens focuses at (`OwnReach`).
    @State private var metres: Double?
    @State private var least: Double?
    /// What is drawn over the picture and said under it.
    @State private var look = OwnScanLook()
    /// What the helper says, held until something else has been true a moment.
    @State private var steady = OwnScanSteady()
    /// Where the phone stands: the gyroscope and the work's outline as one.
    @State private var stands = OwnScanAngle()
    /// How the phone was held at the first photograph (`quarter`).
    @State private var heldAs = 0
    /// The phone's AR session, which pins the work in the room after the
    /// first photograph and takes the side ones (`OwnArSession`).
    @State private var ar = OwnArSession()
    /// The side photographs go through the AR session: the picture is its.
    @State private var pinning = false
    /// The AR session's picture has come (the camera changes hands after
    /// the first photograph and is dark for a moment: until then the
    /// photograph just taken stays).
    @State private var arLive = false
    /// The pinned work as the AR session sees it now; nil until it is pinned.
    @State private var sight: OwnArSight?

    /// Without an outline for this long, he takes the photograph himself.
    private static let patience: TimeInterval = 5
    /// Standing where a side photograph is taken without the work's
    /// corners for this long, the same.
    private static let blind: TimeInterval = 3
    /// One more photograph is taken in passing only while the phone
    /// turns slower than this (radians a second).
    private static let passing = 0.6

    private var demo: UIImage? { access == .ready ? nil : (model.demoMode ? DemoOwn.photo() : nil) }

    /// Which step of the scan this is (1: the first photograph; 2: the
    /// ones from the sides).
    private var number: Int { scan == nil ? 1 : 2 }

    // MARK: What the camera sees

    /// How the phone is held: 0 upright, 1 its top to the left, -1 to the right.
    private var quarter: Int { tilt > 45 ? 1 : tilt < -45 ? -1 : 0 }
    /// The picture as the world stands: tall, or wide with the phone on its side.
    private var aspect: Double { quarter == 0 ? 0.75 : 4.0 / 3 }
    private var focal: Double { quarter == 0 ? camera.focal : camera.focal * 0.75 }
    /// Where the phone stands by the gyroscope since the first photograph
    /// (degrees; negative: to the left of the work, aiming at it).
    private var turned: Double { guide.turned * 180 / .pi }

    /// The outline as the world stands.
    private var upright: [CGPoint]? {
        outline.map { corners in OwnScanView.ordered(corners.map { OwnScanView.upright($0, quarter: quarter) }) }
    }

    /// What the camera and the gyroscope say now. The angle is the
    /// gyroscope's count drawn towards the outline's (`stands`), so the
    /// dot on the plan goes evenly and stays true. `fresh`: the camera
    /// has just looked at its picture.
    private func reading(fresh: Bool = false) -> OwnScanLook {
        var look = OwnScanLook(number: number)
        look.manual = manual
        look.dim = dim
        look.uneven = uneven && !inks
        look.inks = inks
        look.quarter = quarter
        guard scan != nil else {
            look.several = several
            look.live = outline == nil ? nil : shown.corners ?? outline
            look.chart = chart == nil ? nil : charted.corners ?? chart
            look.down = OwnScanView.down(guide.lean)
            look.advice = OwnScanView.first(
                upright, aspect: aspect, lean: guide.lean, metres: metres, least: least,
                askew: inks ? OwnScanView.slight : OwnScanView.askew
            )
            // (A frame's chart with the colour chart beside it need not
            // fill the picture: its fields are read from their middles.)
            if inks, look.advice == .nearer { look.advice = .hold }
            return look
        }
        look.left = arc.done(left: true)
        look.right = arc.done(left: false)
        look.shots = arc.taken
        look.filled = [arc.filled(left: true), arc.filled(left: false)]
        let angle: Double
        var away = 1.0
        // The work's outline as the world stands, when it is seen.
        let work: [CGPoint]?
        let seen: Bool
        var stray = 0.0
        if pinning, let sight {
            // The work is pinned in the room: where the phone stands and
            // where the work's corners are on the picture are known,
            // whatever the camera makes of the picture.
            angle = sight.angle
            away = sight.away
            work = upright
            seen = work != nil
            look.live = outline
        } else {
            // Until then (and without an AR session): the gyroscope's
            // count, drawn towards what the work's outline says.
            var outlines: Double?
            if let upright, let front, let shape = OwnScanView.shape(of: front, aspect: aspect),
               let now = OwnScanView.turn(of: upright, shape: shape, aspect: aspect, focal: focal),
               let then = OwnScanView.turn(of: front, shape: shape, aspect: aspect, focal: focal),
               let far = OwnScanView.away(upright, front: front, aspect: aspect) {
                outlines = now - then
                away = far
            }
            let fused = stands.fuse(gyro: guide.available ? turned : nil, seen: outlines, fresh: fresh)
            guard let counted = fused.angle else {
                look.advice = .lost
                return look
            }
            angle = counted
            // How far away, whether it is whole: only of an outline that is the work's.
            work = fused.seen ? upright : nil
            if work == nil { away = 1 }
            look.live = fused.seen ? outline : nil
            // Its corners are waited for where the camera found them at
            // the first photograph.
            seen = work != nil || front == nil
            stray = fused.stray
        }
        look.angle = angle
        let fits = work.map(OwnScanView.fits) ?? true
        if let target = arc.target(at: angle) {
            look.advice = OwnScanView.side(
                target: target, angle: angle, away: away, fits: fits,
                // The whole work in the picture is enough: its middle
                // need not be in the picture's (the one arc, 2026-11-18).
                aim: fits ? 0 : work.map { OwnScanView.offAim($0, aspect: aspect) } ?? 0,
                seen: seen, held: steady.said == .hold, stray: stray
            )
        } else {
            // In front of the work with the first photograph taken: round
            // it now, either way.
            look.advice = fits ? .either : .farther
        }
        // All are taken with the phone held one way.
        if quarter != heldAs { look.advice = .rolled }
        return look
    }

    /// The camera's and the gyroscope's news onto the screen: the word
    /// only once it has been true a moment, the rest at once.
    private func refresh(fresh: Bool = false) {
        guard finding == nil else { return }
        var next = reading(fresh: fresh)
        // (One taken in passing stops nothing: he walks on.)
        let busy = shooting && !quiet
        if !busy { next.advice = steady.take(next.advice) } else { next.advice = look.advice }
        if next.advice == .corners {
            // Standing right and the corners not found for a while (a dark
            // frame on a dark wall): he takes the photograph himself.
            let since = blindSince ?? .now
            blindSince = since
            // (Not with the work pinned: it is known to be out of the picture.)
            if !manual, sight == nil, Date.now.timeIntervalSince(since) > Self.blind {
                withAnimation(.easeInOut(duration: 0.25)) { manual = true }
                next.manual = true
            }
        } else if blindSince != nil {
            blindSince = nil
        }
        if scan == nil, !busy, !manual, access == .ready,
           stuck.take(next.advice, lost: lostSince.map { Date.now.timeIntervalSince($0) }) {
            // Seen for a while and not taken (a work that is no rectangle
            // is never seen from the front by its outline): his to take.
            withAnimation(.easeInOut(duration: 0.25)) { manual = true }
            next.manual = true
        }
        if scan != nil, !busy, let angle = next.angle {
            // The way to the side's photograph ticks, faster and faster.
            haptics.walked(to: angle, target: arc.target(at: angle))
            // And the plan's way fills up to where he has been.
            var walked = arc
            walked.walked(to: angle)
            if walked != arc {
                arc = walked
                next.filled = [arc.filled(left: true), arc.filled(left: false)]
            }
        }
        if next != look { look = next }
        watch()
    }

    /// What the photograph is that the phone is held for now: the first,
    /// one from a side, or the last of those with the pair after it.
    private var coming: OwnShotTaking.Kind {
        guard scan != nil else { return .front }
        var after = arc
        after.took(look.angle ?? arc.next)
        return after.finished && pairing ? .last : .side
    }

    /// The scan's pair is taken after its last side photograph.
    private var pairing: Bool { pinning && OwnPair.takes && !walled }

    /// The shutter shows: no camera (the demo), or the work is not found.
    private var byHand: Bool { manual || access != .ready || inks }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                top
                Spacer(minLength: 12)
                viewfinder
                caption
                    .padding(.horizontal, Theme.gutter)
                    .padding(.top, 14)
                Spacer(minLength: 12)
                bottom
            }
        }
        .environment(\.colorScheme, .dark)  // the camera's own, the steps after it keep his
        .photosPicker(isPresented: $library, selection: $picked, matching: .images)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let image = OwnPicture.shown(data) ?? UIImage(data: data)
                else {
                    model.notices.warn("Nie udało się wczytać zdjęcia")
                    return
                }
                // As it is in Photos when the server reads such files, else drawn anew.
                took(OwnShots(first: image, files: OwnPicture.sendable(data) ? [data] : []))
            }
        }
        .onChange(of: guide.turned) { _, _ in
            // Between the camera's looks (and without them) the gyroscope keeps the watch.
            if scan != nil { refresh() }
        }
        .onChange(of: quarter) { _, now in
            guide.quarter = now
            refresh()
        }
        .onChange(of: guide.slipped) { _, now in
            if now { slip() }
        }
        .onChange(of: finding == nil) { _, free in
            // A frame's chart of inks was not read from its photograph:
            // another is taken as the first was, with the camera that
            // one began with.
            guard free, inks, scan == nil, access == .ready else { return }
            camera.afresh()
            rest()
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: look.matched) { _, now in now }
        .task {
            // Screenshots of the later steps take the demo's photograph at once.
            guard !["own-cut", "own-balance", "own-bright", "own-describe", "own-card"].contains(LaunchRoute.screen) else { return }
            camera.turned = { angle in
                withAnimation(.easeInOut(duration: 0.3)) { tilt = OwnCameraSession.tilt(angle) }
            }
            camera.seen = { found, dark in
                if dark != dim { dim = dark }
                see(found)
            }
            camera.lit = { spread in
                let now = OwnEven.said(spread, was: uneven)
                if now != uneven { uneven = now }
            }
            camera.charted = { found in
                // Before the first photograph only: it is shown found there.
                let now = scan == nil ? found : nil
                guard now != chart else { return }
                chart = now
                charted.see(now, held: holdSince != nil)
                if scan == nil, !shooting { refresh() }
            }
            camera.step = { taking?.next() }
            camera.crowded = { many in
                guard many != several else { return }
                several = many
                if scan == nil, !shooting { refresh() }
            }
            camera.away = { far, limit in
                // To the centimetre: the LiDAR's numbers tremble.
                let now = far.map { ($0 * 100).rounded() / 100 }
                if now != metres { metres = now }
                if limit != least { least = limit }
            }
            access = await camera.start()
            // No pictures to look for the work in: he presses the shutter.
            if access == .ready, !camera.sees { manual = true }
            guide.start()
        }
        .onDisappear {
            camera.stop()
            ar.stop()
            guide.stop()
            // What the two tell is let go of with the camera: each word of
            // theirs holds this view's state, which holds them, and so a
            // scan's photographs and pictures stayed in memory after it
            // (half a gigabyte a scan: his third and fourth of 2026-12-06
            // had 1615 and 1119 MB to spare and were not merged; Mateusz
            // 09:15 UTC: "Potem zamknąłem apkę i otworzyłem ponownie.
            // Kolejny skan tramwaju usunął odbicia.").
            camera.turned = nil
            camera.seen = nil
            camera.lit = nil
            camera.charted = nil
            camera.step = nil
            camera.crowded = nil
            camera.away = nil
            ar.began = nil
            ar.seen = nil
            ar.failed = nil
            ar.same = nil
        }
    }

    private var top: some View {
        HStack {
            Button(action: scan == nil ? close : startAgain) {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.glass)
            .buttonBorderShape(.circle)
            .accessibilityLabel(scan == nil ? "Zamknij" : "Od nowa")
            Spacer()
            if finding == nil, access == .ready || scan != nil || inks {
                Text(bound: inks ? "Plansza barw" : "Krok \(number) z 2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .glassEffect()
                Spacer()
                if scan != nil {
                    // Enough: the photographs taken so far.
                    Button("Pomiń") { finish() }
                        .buttonStyle(.glass)
                        .disabled(shooting)
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 4)
    }

    /// The picture as it will be taken, with the work's outline and the
    /// way round it over it.
    private var viewfinder: some View {
        ZStack {
            if let finding {
                // A wide photograph (the phone held on its side) whole, not cut to the tall frame.
                Image(uiImage: finding).resizable()
                    .aspectRatio(contentMode: finding.size.width > finding.size.height ? .fit : .fill)
            } else if access == .ready, pinning {
                OwnArPreview(session: ar.tracking)
                if !arLive, let first = scan?.first {
                    OwnStill(image: first, quarter: heldAs).transition(.opacity)
                }
            } else if access == .ready {
                OwnCameraPreview(session: camera.session)
            } else if let demo {
                Image(uiImage: demo).resizable().scaledToFill()
            } else {
                Color(white: 0.08)
                if access == .denied {
                    VStack(spacing: 10) {
                        Text("Aplikacja nie ma dostępu do aparatu.")
                            .font(.subheadline)
                            .foregroundStyle(.white)
                        Button("Otwórz Ustawienia") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        .buttonStyle(.glass)
                    }
                    .padding(24)
                }
            }
            if finding == nil, access == .ready {
                OwnScanOverlay(
                    look: look, holding: shooting ? nil : holdSince, taking: quiet ? nil : taking, coming: coming
                )
            } else if finding == nil, demo != nil, !inks {
                // Without a camera (the demo): where they are taken from.
                OwnScanPlan(
                    front: scan != nil, left: arc.done(left: true), right: arc.done(left: false),
                    shots: arc.taken, filled: [arc.filled(left: true), arc.filled(left: false)],
                    angle: nil, matched: false
                )
                    .frame(height: 64)
                    .frame(maxWidth: 340)
                    .padding(.horizontal, 30)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 18)
            }
            if finding == nil, access == .ready, scan == nil {
                // Which of the works in the picture is meant: he points at it.
                GeometryReader { geo in
                    ZStack {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { at in
                                choose(CGPoint(x: at.x / max(geo.size.width, 1), y: at.y / max(geo.size.height, 1)))
                            }
                        if let pointed {
                            OwnAimRing()
                                .id(pointed.id)
                                .position(x: pointed.at.x * geo.size.width, y: pointed.at.y * geo.size.height)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
            if finding != nil {
                ProgressView().tint(.white).controlSize(.large)
            }
            if flash { Color.white.transition(.opacity) }
        }
        .aspectRatio(3 / 4, contentMode: .fit)
        // Across the whole screen, square (Mateusz 2026-11-16 16:44 UTC:
        // "Na pełną szerokość ekranu? Może bez wyoblonych narożników?").
        .clipped()
        .animation(.easeOut(duration: 0.25), value: finding == nil)
    }

    @ViewBuilder
    private var caption: some View {
        if finding != nil {
            line(findingText)
        } else if access == .ready {
            OwnScanCaption(look: look, taking: quiet ? nil : taking?.kind)
        } else if scan != nil {
            line(arc.done(left: true) ? "Zdjęcie z prawej strony dzieła" : "Zdjęcie z lewej strony dzieła")
        } else {
            line(inks ? "Umieść cały ekran ramki z planszą w kadrze" : "Umieść całe dzieło w kadrze")
        }
    }

    private func line(_ text: String) -> some View {
        Text(bound: text)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.white.opacity(0.85))
            .multilineTextAlignment(.center)
    }

    // MARK: The watch

    /// What the camera found in its latest picture: the work's outline, or none.
    private func see(_ found: [CGPoint]?) {
        guard finding == nil, !shooting || quiet else { return }
        if let found {
            if let old = outline, OwnScanView.off(found, frame: old) < 0.1 {
                // Its corners tremble from picture to picture.
                outline = zip(old, found).map { CGPoint(x: $0.x + ($1.x - $0.x) * 0.6, y: $0.y + ($1.y - $0.y) * 0.6) }
            } else {
                outline = found
            }
            lostSince = nil
            note("outline")
        } else {
            let since = lostSince ?? .now
            lostSince = since
            let gone = Date.now.timeIntervalSince(since)
            if gone > 0.6 { outline = nil }
            if gone > Self.patience, !manual, look.advice == .lost {
                withAnimation(.easeInOut(duration: 0.25)) { manual = true }
            }
        }
        shown.see(outline, held: holdSince != nil)
        refresh(fresh: found != nil)
    }

    /// He points at a work in the picture (Mateusz 2026-12-07 08:34 UTC:
    /// "Gdy w kadrze jest kilka dzieł - to czy możemy jakoś wybrać to
    /// które chcemy skanować?"): the camera follows the one about that
    /// point from its next look on.
    private func choose(_ point: CGPoint) {
        guard !shooting, scan == nil else { return }
        pointed = OwnAim(at: point)
        camera.choose(point)
        // (The ring's time starts anew with the work he means.)
        if holdSince != nil { withAnimation(.easeOut(duration: 0.2)) { holdSince = nil } }
    }

    /// The phone moved while the first photograph was being taken
    /// (`OwnShotStill`; Mateusz 2026-12-07 08:34 UTC: "gdy przy pierwszym
    /// zdjęciu w trakcie licznika ruszę telefonem, to przerwij proces
    /// robienia skanu"): the ring goes and he is told at once; what the
    /// camera still makes of that photograph is let go of when it comes
    /// (`shoot`), and the first photograph is taken anew.
    private func slip() {
        guard shooting, scan == nil, !slipped else { return }
        slipped = true
        slips += 1
        withAnimation(.easeOut(duration: 0.2)) { taking = nil }
        steady.say(.moved)
        look.advice = .moved
        haptics.failed()
    }

    /// All as the next photograph needs it: the ring fills (`OwnShotRing`),
    /// and once it is full and the phone still, the photograph is taken.
    /// A side one is taken as soon as the phone is still where it is
    /// meant from (he slows there and walks on), or, as it always was,
    /// held there a moment and steady enough.
    private func watch() {
        // All taken (and sent, or failing to be): nothing more to take.
        guard finding == nil, !shooting, access == .ready, !arc.finished else { return }
        if scan != nil, !plain, case .go = look.advice, let angle = look.angle, arc.early(at: angle),
           look.live.map(OwnScanView.fits) == true, guide.available, guide.rate < Self.passing {
            // On the way out to a side: one more, in passing.
            shoot(passing: true)
            return
        }
        guard look.advice == .hold else {
            if holdSince != nil { withAnimation(.easeOut(duration: 0.2)) { holdSince = nil } }
            return
        }
        guard let since = holdSince else {
            withAnimation(.easeOut(duration: 0.2)) { holdSince = .now }
            return
        }
        let held = Date.now.timeIntervalSince(since) >= OwnShotRing.time && (guide.steady || !guide.available)
        if held || (scan != nil && guide.calm) { shoot() }
    }

    /// Before the next photograph: nothing held over from the last.
    private func rest() {
        holdSince = nil
        lostSince = .now
        blindSince = nil
        stuck = OwnScanStuck()
        manual = access == .ready && !camera.sees
        steady = OwnScanSteady()
        // The phone's turns away from the work are counted from here.
        stands.rest(gyro: turned)
        look = reading()
    }

    private func startAgain() {
        unpin()
        camera.hold(false)
        front = nil
        stands = OwnScanAngle()
        arc = OwnScanArc()
        haptics.rest()
        began = nil
        trace = [:]
        slips = 0
        plain = false
        withAnimation(.easeInOut(duration: 0.25)) { scan = nil }
        early?(nil)
        rest()
    }

    /// The photographs taken so far go on.
    private func finish() {
        guard var done = scan else { return }
        done.trace = trace
        took(done)
    }

    /// The scan notes when something first came, in seconds after its
    /// first photograph.
    private func note(_ what: String) {
        guard let began, trace[what] == nil else { return }
        trace[what] = (Date.now.timeIntervalSince(began) * 100).rounded() / 100
    }

    // MARK: The work pinned in the room

    /// After the first photograph: the camera goes to the phone's AR
    /// session, which looks for the work once more and pins it in the
    /// room (Mateusz 2026-11-18 08:22 UTC: "znaczniki… naniesione na
    /// ścianę lub przyklejone do jego ramy"). Its corners then stay on it
    /// and the angle is the phone's place in the room. He is not kept
    /// waiting for that: the session only finds its place in the room
    /// once the phone moves (13:35 UTC: "znaczniki co prawda nie
    /// pojawiają się od razu, ale dopiero gdy stanę pod kątem"), so the
    /// corners are drawn at once from what its camera sees and the angle
    /// is the gyroscope's count, as without it, until the work is pinned.
    private func pin() {
        sight = nil
        outline = nil
        dim = false
        uneven = false
        arLive = false
        let held = heldAs
        ar.began = { tinted in
            guard pinning else { return }
            note("ar_picture")
            trace["white_held"] = tinted ? 1 : 0
            withAnimation(.easeOut(duration: 0.15)) { arLive = true }
        }
        ar.seen = { now in
            guard pinning else { return }
            if now.tracking { note("ar_tracking") }
            if let pinned = now.sight {
                note("pinned")
                sight = pinned
                outline = pinned.outline
                refresh(fresh: true)
            } else if sight == nil {
                see(now.found)
            }
        }
        ar.failed = { unpin() }
        ar.same = { file in
            guard pinning, scan != nil else { return }
            scan?.same = file
        }
        withAnimation(.easeInOut(duration: 0.2)) { pinning = true }
        // Where the work was in the picture at the first photograph: of
        // several works the session looks for that one.
        let near = outline
        // The side photographs in the first one's white balance: the
        // session's camera is given what the camera has now.
        camera.leave { white in
            // (Unless he has begun anew meanwhile.)
            guard pinning else { return }
            note("ar_start")
            if let white, white.count == 3, white[1] > 0 {
                trace["white_red"] = Double((white[0] / white[1] * 1000).rounded() / 1000)
                trace["white_blue"] = Double((white[2] / white[1] * 1000).rounded() / 1000)
            }
            ar.start(quarter: held, white: white, near: near)
        }
    }

    /// Back to the camera's own session: the scan is begun anew, or the
    /// AR session cannot go on.
    private func unpin() {
        guard pinning else { return }
        ar.stop()
        pinning = false
        arLive = false
        sight = nil
        outline = nil
        Task { access = await camera.start() }
    }

    // MARK: The bottom

    /// Photos before the first photograph, and the shutter when the
    /// photograph does not take itself. (The three photographs' small
    /// pictures were here, Mateusz 2026-11-16 15:02 UTC: "nie pokazujmy
    /// miniaturki 3 miejsc na zdjęcia - niewiele wnosi, a dezorientuje";
    /// the plan of where to stand is over the picture now.)
    private var bottom: some View {
        ZStack {
            HStack {
                if scan == nil, !inks {
                    Button { library = true } label: {
                        Image(systemName: "photo.on.rectangle")
                            .font(.title3)
                            .rotationEffect(.degrees(tilt))
                            .frame(width: 52, height: 52)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("Wybierz ze Zdjęć")
                }
                Spacer()
            }
            if byHand {
                OwnShutter { shoot() }
            }
        }
        .frame(height: 82)
        .disabled(shooting || finding != nil)
        // Nothing to press while the photographs are sent and made one
        // (Mateusz 2026-11-16 16:55 UTC: "na tym etapie na pewno nie
        // powinno być guzika robienia zdjęcia").
        .opacity(finding == nil ? 1 : 0)
        .padding(.horizontal, 32)
        .padding(.bottom, 12)
    }

    /// The next photograph. `passing`: one more on the way out to a side,
    /// taken without a word.
    private func shoot(passing: Bool = false) {
        guard !shooting else { return }
        if let scan, arc.finished {
            // They could not be sent a moment ago: once more.
            took(scan)
            return
        }
        if access != .ready {
            guard let demo else {
                library = true
                return
            }
            if var shots = scan {
                shots.sides.append(demo)
                shots.angles.append(arc.next)
                arc.took(arc.next)
                if arc.finished {
                    took(shots)
                } else {
                    scan = shots
                    early?(shots)
                }
            } else {
                took(OwnShots(first: demo))
            }
            return
        }
        // The ring turns until the camera has written the photograph.
        shooting = true
        quiet = passing
        // (Before the hold is let go of: what it was held for.)
        taking = passing ? nil : OwnShotTaking(kind: coming)
        holdSince = nil
        if var shots = scan {
            // From where: the phone's count, or (he pressed the shutter
            // with none) the side that is next.
            let at = look.angle ?? arc.next
            let rate = guide.rate, pinned = sight != nil
            let taken: (UIImage?, Data?) -> Void = { image, file in
                shooting = false
                taking = nil
                // (A photograph with no file is none: the scan is made of
                // the files, and one short would leave it unmerged.)
                guard let image, file != nil || shots.files.isEmpty else {
                    if passing { plain = true } else { model.notices.warn("Nie udało się zrobić zdjęcia") }
                    return
                }
                let had = [arc.done(left: true), arc.done(left: false)]
                // (The picture from the first's place may have come since
                // the shutter was pressed.)
                if shots.same == nil { shots.same = scan?.same }
                shots.sides.append(image)
                shots.angles.append(at)
                if let file { shots.files.append(file) }
                arc.took(at)
                let name = "side\(shots.sides.count)"
                note(name)
                trace[name + "_rate"] = (rate * 100).rounded() / 100
                trace[name + "_pinned"] = pinned ? 1 : 0
                shots.trace = trace
                let sided = had != [arc.done(left: true), arc.done(left: false)]
                let told = {
                    if sided {
                        // The side is done (14:03 UTC: "potwierdzenie
                        // wykonania danej strony").
                        blink()
                        haptics.done()
                    } else if !passing {
                        blink()
                    }
                }
                // The last of them: from where he stands the work is
                // taken once more without the lamp and with it, and only
                // then is he told the side is done.
                let pairs = arc.finished && pairing
                // (The wall told the light: no pair, and the scan says so.)
                if arc.finished, pinning, OwnPair.takes, walled { note("pair_spared") }
                if !pairs { told() }
                if arc.finished {
                    scan = shots
                    rest()
                    // All are taken: the AR session rests, its last picture stays.
                    if pinning { ar.stop() }
                    guard pairs else {
                        finish()
                        return
                    }
                    shooting = true
                    // The side's photograph is the first part of the last.
                    taking = OwnShotTaking(kind: .last, part: 1)
                    camera.lampPair(angle: at) { pair in
                        shooting = false
                        taking = nil
                        told()
                        if let pair, var now = scan {
                            now.pair = pair
                            scan = now
                            note("pair")
                        }
                        finish()
                    }
                } else {
                    withAnimation(.easeInOut(duration: 0.25)) { scan = shots }
                    early?(shots)
                    // (One taken in passing: he walks on as he was.)
                    if !passing { rest() }
                }
            }
            if pinning {
                // Where this photograph is a side's own, the work is
                // pictured in the lamp's light before he walks on: the
                // side is told done only after it.
                var after = arc
                after.took(at)
                let sides = [after.done(left: true), after.done(left: false)] != [arc.done(left: true), arc.done(left: false)]
                let held = heldAs
                ar.shoot(quarter: held) { image, file in
                    guard image != nil, OwnLamp.measures, !passing, pinned, sides, shots.lamps.count < OwnLamp.most else {
                        taken(image, file)
                        return
                    }
                    ar.lamp(quarter: held, angle: at) { lamp in
                        if let lamp {
                            shots.lamps.append(lamp)
                            note("lamp\(shots.lamps.count)")
                        }
                        taken(image, file)
                    }
                }
            } else {
                camera.shoot { image, file, _ in taken(image, file) }
            }
            return
        }
        // The work as it is seen from the front, and the angles counted from here.
        let seen = upright
        guide.zero()
        stands = OwnScanAngle()
        heldAs = quarter
        let asked = Date.now
        slipped = false
        guide.watch()
        camera.shootFirst { image, file, depth, raw in
            shooting = false
            taking = nil
            guide.rested()
            if slipped {
                // The phone moved meanwhile: this photograph is not the
                // scan's first, and the next one is taken as the first was.
                slipped = false
                holdSince = nil
                stuck = OwnScanStuck()
                camera.afresh()
                refresh()
                return
            }
            guard let image else {
                model.notices.warn("Nie udało się zrobić zdjęcia")
                return
            }
            blink()
            front = seen
            arc = OwnScanArc()
            haptics.rest()
            began = .now
            // How near the work was and how its focus rested (`OwnReach`).
            trace = camera.focused
            // And how long the first photograph took (the ring's time).
            trace["first_took"] = (Date.now.timeIntervalSince(asked) * 100).rounded() / 100
            // And how often it was given up for the phone's moving, with
            // what the phone said the last time (`OwnShotStill`).
            if slips > 0 {
                trace["first_slipped"] = Double(slips)
                if let slip = guide.slip {
                    trace["slip_turned"] = (slip.turned * 10).rounded() / 10
                    trace["slip_pushed"] = (slip.pushed * 1000).rounded() / 1000
                }
                slips = 0
            }
            plain = !OwnScanArc.extras(server: model.serverUpdate?.version)
            let shots = OwnShots(
                first: image, depth: depth, files: file.map { [$0] } ?? [],
                outline: seen.map { $0.map { [Double($0.x), Double($0.y)] } }, raw: file != nil ? raw : nil,
                chart: chart.map { $0.map { [Double($0.x), Double($0.y)] } }
            )
            if inks {
                // A frame's chart of inks: this photograph is the scan.
                var only = shots
                only.trace = trace
                began = nil
                rest()
                took(only)
                return
            }
            withAnimation(.easeInOut(duration: 0.25)) { scan = shots }
            if OwnArSession.supported {
                pin()
            } else {
                // The side photographs in the first one's light, so that only the reflections differ.
                camera.hold(true)
            }
            early?(shots)
            rest()
        }
    }

    /// The photograph is taken: the picture blinks white.
    private func blink() {
        withAnimation(.easeOut(duration: 0.08)) { flash = true }
        Task {
            try? await Task.sleep(for: .milliseconds(90))
            withAnimation(.easeIn(duration: 0.2)) { flash = false }
        }
    }
}

/// How far the phone has turned about the picture's upright since the
/// first photograph of the three (gyroscope). Walking to the left while
/// aiming at the work turns it to the right: the angle between the two
/// views. Before a wall the picture's upright is the gravity's line, so
/// held upright or on its side alike; over a work lying on a table (the
/// phone looking down) it is the phone's own upright as it is held, which
/// the gravity's line says nothing of (his folder on the desk,
/// 2026-11-16). It keeps the count between the camera's looks at the
/// work's outline, and says when the phone is still.
@Observable
final class OwnScanGuide {
    /// Radians to the left (negative: to the right).
    var turned = 0.0
    /// Not turning just now (the photograph will not blur).
    var steady = false
    /// The phone has moved since it was last asked to say (`watch`,
    /// `OwnShotStill`).
    var slipped = false
    /// Watched since the first photograph was asked for; nil when not.
    @ObservationIgnored private var still: OwnShotStill?
    /// How far it had turned (degrees) and how hard it was pushed (g)
    /// when it last moved while watched.
    @ObservationIgnored private(set) var slip: (turned: Double, pushed: Double)?
    /// How the phone is held: 0 upright, 1 its top to the left, -1 to the right.
    @ObservationIgnored var quarter = 0
    /// How fast the phone turns now, about any line (radians a second).
    @ObservationIgnored private(set) var rate = 0.0
    /// How far the phone leans back (or, negative, forth) off upright
    /// now, in degrees (`leaning`); nil before it has said.
    @ObservationIgnored private(set) var lean: Double?
    /// Since when (the gyroscope's clock) it has turned slower than
    /// `quiet`, and that clock now.
    @ObservationIgnored private var quietSince: TimeInterval?
    @ObservationIgnored private var clock: TimeInterval = 0

    /// Slower than this (radians a second) for `quietTime`, the phone is
    /// still: a side photograph is taken at once, with no holding it
    /// there (the one arc, 2026-11-18).
    static let quiet = 0.12
    static let quietTime: TimeInterval = 0.15

    /// How long the phone has been still, by its samples' clock.
    static func still(since: TimeInterval?, now: TimeInterval) -> Bool {
        since.map { now - $0 >= quietTime } ?? false
    }

    /// Still, and has been for a moment.
    var calm: Bool { Self.still(since: quietSince, now: clock) }

    /// How fast the phone turns to the left about the picture's upright
    /// (radians a second). `gravity` and `rate` as the phone has them: x
    /// to its right, y to its top, z out of its screen.
    static func turning(rate r: (x: Double, y: Double, z: Double), gravity g: (x: Double, y: Double, z: Double), quarter: Int) -> Double? {
        let length = (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot()
        guard length > 0.5 else { return nil }
        if abs(g.z) / length > 0.75 {
            // Looking down (or up): about the phone's own upright as it is held.
            return quarter == 0 ? r.y : quarter == 1 ? r.x : -r.x
        }
        // Before a wall: about the upright, against gravity.
        return -(r.x * g.x + r.y * g.y + r.z * g.z) / length
    }

    /// How far the phone leans back off upright (degrees; negative:
    /// forth), held upright or on its side alike: 0 with its screen
    /// plumb, as it is before a work on the wall seen from its own
    /// height; 90 lying on its back. `gravity` as the phone has it (x to
    /// its right, y to its top, z out of its screen).
    static func leaning(gravity g: (x: Double, y: Double, z: Double)) -> Double? {
        let length = (g.x * g.x + g.y * g.y + g.z * g.z).squareRoot()
        guard length > 0.5 else { return nil }
        return asin(max(-1, min(1, -g.z / length))) * 180 / .pi
    }

    /// One for the app, as Apple asks (the view's state is made anew often).
    private static let motion = CMMotionManager()
    @ObservationIgnored private var last: TimeInterval?
    private var motion: CMMotionManager { Self.motion }

    var available: Bool { motion.isDeviceMotionAvailable }

    func start() {
        turned = 0
        last = nil
        rate = 0
        lean = nil
        quietSince = nil
        guard available else { return }
        motion.stopDeviceMotionUpdates()
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let self, let data else { return }
            let g = data.gravity, r = data.rotationRate
            lean = Self.leaning(gravity: (g.x, g.y, g.z))
            if var watched = still {
                let a = data.userAcceleration
                if watched.moved(rate: (r.x, r.y, r.z), push: (a.x, a.y, a.z), at: data.timestamp) {
                    still = nil
                    slip = (watched.turned, watched.pushed)
                    slipped = true
                } else {
                    still = watched
                }
            }
            guard let about = Self.turning(rate: (r.x, r.y, r.z), gravity: (g.x, g.y, g.z), quarter: quarter) else { return }
            if let last { turned += about * (data.timestamp - last) }
            last = data.timestamp
            let all = (r.x * r.x + r.y * r.y + r.z * r.z).squareRoot()
            rate = all
            clock = data.timestamp
            if all < Self.quiet { quietSince = quietSince ?? data.timestamp } else { quietSince = nil }
            let still = all < 0.25
            if still != steady { steady = still }
        }
    }

    /// From here: the first photograph is taken.
    func zero() {
        turned = 0
    }

    /// The first photograph is being taken: from now the phone says once
    /// (`slipped`) when it has moved.
    func watch() {
        slipped = false
        still = OwnShotStill()
    }

    /// That photograph is taken, or given up.
    func rested() {
        still = nil
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
    }
}

/// The back camera, for photographs (`AVCapturePhotoOutput`) at the most
/// pixels it has (48 MP on recent iPhones), upright as the phone is held:
/// on its side for a wide work, a wide photograph. On an iPhone Pro the
/// first photograph comes with the LiDAR's depth, for the work's size; when
/// the LiDAR's photographs have fewer pixels, it is taken once more at once
/// with the sharper camera, which takes the rest.
final class OwnCameraSession: NSObject, AVCapturePhotoCaptureDelegate, AVCaptureVideoDataOutputSampleBufferDelegate,
    AVCaptureDepthDataOutputDelegate,
    @unchecked Sendable {
    enum Access { case none, ready, denied }

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "own-camera")
    /// The camera's running picture, in which the work's outline is looked for.
    private let frames = AVCaptureVideoDataOutput()
    private let looking = DispatchQueue(label: "own-camera-looking")
    /// The work's outline in the latest picture looked at (0–1 across and
    /// down the upright screen's picture: top left, top right, bottom
    /// right, bottom left), or none, and whether the camera has little
    /// light (on the main thread).
    var seen: (([CGPoint]?, Bool) -> Void)?
    /// How many times the room's light differs across the work in the
    /// running picture, by the wall about its outline (`OwnEven.spread`;
    /// nil where no wall tells), every `lightPace` (on the main thread).
    var lit: ((Double?) -> Void)?
    /// Where a colour chart beside the work lies in the latest picture
    /// looked at (the corners of its patches, as `seen`'s outline), or
    /// none (on the main thread).
    var charted: (([CGPoint]?) -> Void)?
    /// More works than one are in the camera's picture and he has pointed
    /// at none (`several`), when that changes (on the main thread).
    var crowded: ((Bool) -> Void)?
    /// A part of the photograph being taken is taken (`OwnShotTaking`:
    /// the first's two photographs and its focus between them, a pair's
    /// start and each of its two), on the main thread.
    var step: (() -> Void)?
    /// The LiDAR's running depth, for how far the work is while he aims
    /// (`OwnReach`); in the session only with the LiDAR's camera.
    private let depths = AVCaptureDepthDataOutput()
    /// How far what the camera's middle looks at is (metres; nil where
    /// the LiDAR does not say), and the least distance the camera that
    /// takes the first photograph focuses at (metres; nil where it does
    /// not say), every `pace` (on the main thread).
    var away: ((Double?, Double?) -> Void)?
    /// On the looking queue: when the depth was last looked at, and what
    /// it said.
    private var measured = Date.distantPast
    private var metres: Double?
    /// The least distance the first photograph's camera focuses at.
    private var least: Double?
    /// What the first photograph's focus was like (`shootFirst`), for the
    /// scan's note: set on the camera's queue before the photograph is
    /// told of.
    private(set) var focused: [String: Double] = [:]
    /// Whether a camera of this scan was found holding a white balance
    /// (`freed`), on the camera's queue.
    private var whiteHeld = false
    /// On the looking queue: when the light was last looked at.
    private var lightLooked = Date.distantPast
    private static let lightPace: TimeInterval = 0.7
    /// The running picture is looked at (else there is no outline, ever).
    private(set) var sees = false
    /// The camera's focal length in half-widths of the upright screen's picture.
    private(set) var focal = OwnScanView.focal
    /// On the looking queue: when the last picture was looked at, and the
    /// outline found in it.
    private var looked = Date.distantPast
    private var last: [CGPoint]?
    /// On the looking queue: where he has pointed at a work, until a
    /// look has found the work there or `pointing` looks have not; that
    /// the one followed is the one he pointed at; and when more works
    /// than one were last seen, and whether that is said now.
    private var picked: CGPoint?
    private var pickedLooks = 0
    private var chosen = false
    private var crowdSeen = Date.distantPast
    private var crowd = false
    /// Looks in a row in which the work was not found and a part of it was.
    private var missed = 0
    /// On the looking queue: a colour chart beside the work, not to be
    /// taken for it.
    private let charts = OwnChartSeen()
    /// The photograph being taken, on the camera's queue.
    private var pending: ((AVCapturePhoto?) -> Void)?
    /// A photograph and its sensor's light on their way (`captureRaw`).
    private var pair: ((AVCapturePhoto?, Data?) -> Void)?
    private var paired: [AVCapturePhoto] = []
    /// A pair without the lamp and with it under way (`lampPair`): whom
    /// to tell, once; and how many there have been.
    private var pairDone: ((OwnPairShot?) -> Void)?
    private var pairs = 0
    /// How the phone is held, by the horizon (also lying flat over a work
    /// on the table: the last way it was held).
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var watching: NSKeyValueObservation?
    /// The photograph's turn changed (on the main thread).
    var turned: ((CGFloat) -> Void)?
    /// The LiDAR camera (iPhone Pro), for the depth; nil without one.
    private var lidar: AVCaptureDevice?
    /// The camera with more pixels than the LiDAR's photographs, taking all
    /// but the depth; nil when the LiDAR's are as sharp (or there is none).
    private var sharper: AVCaptureDevice?
    private var current: AVCaptureDevice?

    /// The capture's turn as the icons' counter-turn: 90° is the phone
    /// upright, 0° on its left side (top to the left), 180° on its right.
    static func tilt(_ angle: CGFloat) -> Double {
        let turn = Double(90 - angle)
        return turn > 180 ? turn - 360 : turn < -180 ? turn + 360 : turn
    }

    func start() async -> Access {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return .denied }
        default: return .denied
        }
        let lidar = AVCaptureDevice.default(.builtInLiDARDepthCamera, for: .video, position: .back)
        let wide = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        guard let first = lidar ?? wide else { return .none }
        await MainActor.run { follow(first) }
        return await withCheckedContinuation { (done: CheckedContinuation<Access, Never>) in
            queue.async { [self] in
                whiteHeld = false
                if current == nil {
                    self.lidar = lidar
                    use(first, depth: lidar != nil)
                    if let lidar, let wide, lidar == current,
                       Self.pixels(Self.sharpest(wide)?.size) > Self.pixels(output.maxPhotoDimensions) * 3 / 2 {
                        sharper = wide
                    }
                    least = OwnReach.least(millimetres: (sharper ?? first).minimumFocusDistance)
                }
                // Every scan in the white balance the camera finds for
                // it: the camera in the session, and the wide one the
                // room's tracking held (the LiDAR's own lens).
                for device in [current, wide] {
                    if let device, freed(device) { whiteHeld = true }
                }
                if !session.isRunning { session.startRunning() }
                done.resume(returning: session.isRunning ? .ready : .none)
            }
        }
    }

    /// The camera in the session, at its most pixels; with the depth when asked and it can.
    private func use(_ device: AVCaptureDevice, depth: Bool) {
        guard let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.inputs.forEach { session.removeInput($0) }
        session.sessionPreset = .photo
        guard session.canAddInput(input) else { return }
        session.addInput(input)
        // Every scan in the white balance the camera finds for it.
        if freed(device) { whiteHeld = true }
        if session.outputs.isEmpty, session.canAddOutput(output) { session.addOutput(output) }
        if !session.outputs.contains(frames), session.canAddOutput(frames) {
            // Small pictures, the newest only: the outline is all they are for.
            frames.alwaysDiscardsLateVideoFrames = true
            frames.automaticallyConfiguresOutputBufferDimensions = false
            frames.deliversPreviewSizedOutputBuffers = true
            frames.setSampleBufferDelegate(self, queue: looking)
            session.addOutput(frames)
            sees = true
        }
        // The photo preset may give a format with fewer pixels than the camera has.
        if let best = Self.sharpest(device, depth: depth),
           Self.pixels(best.size) > Self.pixels(Self.largest(device.activeFormat)),
           (try? device.lockForConfiguration()) != nil {
            device.activeFormat = best.format
            device.unlockForConfiguration()
        }
        if let largest = Self.largest(device.activeFormat) { output.maxPhotoDimensions = largest }
        output.maxPhotoQualityPrioritization = .quality
        output.isDepthDataDeliveryEnabled = depth && output.isDepthDataDeliverySupported
        // How far the work is, all the while (`OwnReach`): as the LiDAR
        // gives it, its holes left holes.
        if depth, !session.outputs.contains(depths), session.canAddOutput(depths) {
            depths.alwaysDiscardsLateDepthData = true
            depths.isFilteringEnabled = false
            depths.setDelegate(self, callbackQueue: looking)
            session.addOutput(depths)
        } else if !depth, session.outputs.contains(depths) {
            session.removeOutput(depths)
        }
        // The sensor's light of the first photograph, where the camera
        // gives it: a colour chart beside the work is read in it.
        output.isAppleProRAWEnabled = output.isAppleProRAWSupported
        current = device
        // Across the sensor's long side, which stands upright on the screen.
        let view = Double(device.activeFormat.videoFieldOfView)
        if view > 20, view < 150 { focal = 4.0 / 3 / tan(view * .pi / 360) }
    }

    /// On the camera's queue: `device` follows the room's white balance by
    /// itself again, and whether it was found holding one. The room
    /// tracking's camera is given the first photograph's white balance and
    /// holds it (`OwnArSession.tint`), and it is the camera the first
    /// photograph is taken with: from 1.145.558 on (the pair with the
    /// flash starts this camera again as the tracking stops) it was still
    /// holding it at the next scan. His scans of 2026-12-06 and 07 had the
    /// same white balance to the fourth digit four and five times in a
    /// row, the night's into the morning (1.671 and 2.916 of the green),
    /// and his Girl with a Pearl of 07:35 UTC came out in other colours
    /// than she has ("zmieniło kolorystykę i temperaturę barwową").
    @discardableResult
    private func freed(_ device: AVCaptureDevice) -> Bool {
        let held = device.whiteBalanceMode == .locked
        guard device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance),
              (try? device.lockForConfiguration()) != nil
        else { return held }
        device.whiteBalanceMode = .continuousAutoWhiteBalance
        device.unlockForConfiguration()
        return held
    }

    /// He points at a work in the camera's picture (0–1 across and down
    /// the screen's picture): the work about that point is the one
    /// followed, whatever else is in the picture.
    func choose(_ point: CGPoint) {
        looking.async { [self] in
            picked = point
            pickedLooks = 0
        }
    }

    /// The first photograph is to be taken anew (it was given up): the
    /// camera it begins with is in the session again, where the sharper
    /// one had taken its place.
    func afresh() {
        queue.async { [self] in
            if let lidar, current != lidar { use(lidar, depth: true) }
        }
    }

    /// The side photographs in the first one's light and colour (so that
    /// only the reflections differ between them), or the camera's own
    /// again.
    func hold(_ locked: Bool) {
        queue.async { [self] in
            guard let device = current, (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let exposure: AVCaptureDevice.ExposureMode = locked ? .locked : .continuousAutoExposure
            if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
            let white: AVCaptureDevice.WhiteBalanceMode = locked ? .locked : .continuousAutoWhiteBalance
            if device.isWhiteBalanceModeSupported(white) { device.whiteBalanceMode = white }
        }
    }

    // MARK: The work's outline

    /// Whether the camera has too little light for a work's fine detail:
    /// a long exposure blurs in the hand and a high gain is smoothed by
    /// the phone, the grain of the paint with it. His forest of
    /// 2026-12-05 was taken at 1/25 s and ISO 500 with nothing said (the
    /// warning came at 1/20 s or ISO 1600 then) and held, away from its
    /// middle, no more detail than a quarter of its pixels. The two
    /// together count: 1/30 s at ISO 250 is as little light as 1/60 s at
    /// ISO 500.
    static func dim(seconds: Double, iso: Double) -> Bool {
        seconds >= 0.05 || iso >= 1600 || seconds * iso >= dimLight
    }

    /// Seconds × ISO from which the light is little (`dim`).
    static let dimLight = 8.0

    /// How often the running picture is looked at.
    private static let pace: TimeInterval = 0.11

    func depthDataOutput(
        _ output: AVCaptureDepthDataOutput, didOutput depthData: AVDepthData, timestamp: CMTime,
        connection: AVCaptureConnection
    ) {
        guard Date.now.timeIntervalSince(measured) >= Self.pace else { return }
        measured = .now
        let far = Self.middle(of: depthData)
        metres = far
        let limit = self.least
        DispatchQueue.main.async { [weak self] in self?.away?(far, limit) }
    }

    /// How far what the middle of the LiDAR's picture shows is (metres).
    private static func middle(of depth: AVDepthData) -> Double? {
        var data = depth
        if data.depthDataType != kCVPixelFormatType_DepthFloat32 {
            data = data.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        }
        let map = data.depthDataMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let width = CVPixelBufferGetWidth(map), height = CVPixelBufferGetHeight(map)
        let row = CVPixelBufferGetBytesPerRow(map)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        var values = [Float](repeating: 0, count: width * height)
        for y in 0 ..< height {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
            for x in 0 ..< width { values[y * width + x] = line[x] }
        }
        return OwnReach.middle(values, width: width, height: height)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard Date.now.timeIntervalSince(looked) >= Self.pace, let picture = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        looked = .now
        let chart = charts.look(at: picture)
        let (found, paper) = Self.looked(at: picture)
        var follow = last
        if let point = picked {
            // He has pointed at a work: the one about that point is the
            // work from here on.
            let (among, sheet) = Self.pointed(found, paper: paper, at: point)
            if let pick = Self.work(among: among, paper: sheet, last: nil, chart: chart) {
                follow = pick
                missed = 0
                chosen = true
                picked = nil
            } else {
                pickedLooks += 1
                if pickedLooks >= Self.pointing { picked = nil }
            }
        }
        let (outline, slipped) = Self.kept(
            Self.work(among: found, paper: paper, last: follow, chart: chart, held: chosen),
            was: follow, missed: missed, chosen: chosen
        )
        // (The one he pointed at is gone, and another is the work.)
        if chosen, let follow, outline.map({ Self.apart($0, follow) }) ?? true { chosen = false }
        last = outline
        missed = slipped
        // More works than one, and none pointed at: he is told he can.
        let now = Date.now
        if Self.several(OwnChartSeen.without(found, patches: chart)) { crowdSeen = now }
        let many = !chosen && picked == nil && now.timeIntervalSince(crowdSeen) < Self.crowdStays
        if many != crowd {
            crowd = many
            DispatchQueue.main.async { [weak self] in self?.crowded?(many) }
        }
        // A long exposure or a high gain: the photograph will be blurred or grainy.
        let device = (connection.inputPorts.first?.input as? AVCaptureDeviceInput)?.device
        let dark = device.map { Self.dim(seconds: $0.exposureDuration.seconds, iso: Double($0.iso)) } ?? false
        DispatchQueue.main.async { [weak self] in
            self?.seen?(outline, dark)
            self?.charted?(chart)
        }
        // How evenly the room lights the work, now and then.
        if lit != nil, Date.now.timeIntervalSince(lightLooked) >= Self.lightPace {
            lightLooked = .now
            let spread = outline.flatMap { OwnEven.spread(in: picture, outline: $0) }
            DispatchQueue.main.async { [weak self] in self?.lit?(spread) }
        }
    }

    /// The rectangles in one of the camera's pictures and what Vision
    /// takes for a sheet lying before it (0–1 across and down the upright
    /// screen's picture, each from the top left round by the right).
    static func looked(at picture: CVPixelBuffer) -> (found: [[CGPoint]], paper: [CGPoint]?) {
        let request = VNDetectRectanglesRequest()
        request.maximumObservations = 8
        request.minimumConfidence = 0.5
        request.minimumSize = 0.2
        request.minimumAspectRatio = 0.2
        // A work hung high and photographed from below: its corners are
        // well off square (30 lost his painting of bottles in most looks).
        request.quadratureTolerance = 40
        // A canvas with no frame about it: its edge against the wall is
        // soft and the painting's own lines are not, so the rectangles are
        // parts of the painting or none (Mateusz 2026-11-18, his landscape
        // with a bridge: "ani z jednego ani drugiego kąta dzieło nie
        // zostało wykryte automatycznie"). What Vision takes for a sheet
        // lying before the camera is the canvas then.
        let sheet = VNDetectDocumentSegmentationRequest()
        // The sensor's picture lies on its side when the phone (and the screen) is upright.
        let handler = VNImageRequestHandler(cvPixelBuffer: picture, orientation: .right, options: [:])
        try? handler.perform([request])
        try? handler.perform([sheet])
        // Vision counts up from the bottom.
        func corners(_ box: VNRectangleObservation) -> [CGPoint] {
            [box.topLeft, box.topRight, box.bottomRight, box.bottomLeft].map { CGPoint(x: $0.x, y: 1 - $0.y) }
        }
        return ((request.results ?? []).map(corners), sheet.results?.first.map(corners))
    }

    /// Which of the rectangles in the picture is the work: the one that
    /// was it a moment ago, else the largest that is wholly in the picture.
    ///
    /// The one followed gives way in two cases (Mateusz 2026-11-16 16:44
    /// UTC, his painting of bottles photographed from below, "bywa że
    /// przy robieniu pierwszego zdjęcia program nie łapie kształtu
    /// obrazu"): it lies within a clearly larger one (it was the blue
    /// rectangle painted in the middle of the work), or it runs out of the
    /// picture while another does not (it was the wall about the work with
    /// its shadow).
    ///
    /// With more works than one in the picture (Mateusz 2026-12-07 08:34
    /// UTC: "Gdy w kadrze jest kilka dzieł - to czy możemy jakoś wybrać
    /// to które chcemy skanować? Teraz ramka skacze między dziełami"):
    /// of the whole ones, one about the picture's middle comes before a
    /// larger one beside it (he aims at the work); and one he has
    /// pointed at (`held`) gives way to no other that lies elsewhere
    /// (`apart`), whole or not.
    static func work(among found: [[CGPoint]], last: [CGPoint]?, held: Bool = false) -> [CGPoint]? {
        let seen = found.filter(whole)
        let aimed = seen.filter { holds($0, CGPoint(x: 0.5, y: 0.5)) }
        let largest = (aimed.isEmpty ? (seen.isEmpty ? found : seen) : aimed).max { area($0) < area($1) }
        guard let last, let same = found.min(by: { OwnScanView.off($0, frame: last) < OwnScanView.off($1, frame: last) }),
              OwnScanView.off(same, frame: last) < 0.12
        else { return largest }
        guard let largest, whole(largest) else { return same }
        if held, apart(same, largest) { return same }
        if !whole(same) || part(same, of: largest) { return largest }
        return same
    }

    /// `point` lies within the outline `q` (its corners in order round it).
    static func holds(_ q: [CGPoint], _ point: CGPoint) -> Bool {
        guard q.count == 4 else { return false }
        let turns = q.indices.map { index -> CGFloat in
            let a = q[index], b = q[(index + 1) % q.count]
            return (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
        }
        return turns.allSatisfy { $0 >= 0 } || turns.allSatisfy { $0 <= 0 }
    }

    /// Two outlines lie in different places: neither holds the other's
    /// middle. (A work and its frame, a work and a part of it do not.)
    static func apart(_ a: [CGPoint], _ b: [CGPoint]) -> Bool {
        !holds(a, OwnScanView.middle(b)) && !holds(b, OwnScanView.middle(a))
    }

    /// More works than one are among the rectangles: two whole ones that
    /// lie apart.
    static func several(_ found: [[CGPoint]]) -> Bool {
        let seen = found.filter(whole)
        return seen.indices.contains { one in
            seen.indices.contains { other in other > one && apart(seen[one], seen[other]) }
        }
    }

    /// What of the rectangles and the sheet he pointed at: those about
    /// `point` (0–1 across and down the screen's picture).
    static func pointed(_ found: [[CGPoint]], paper: [CGPoint]?, at point: CGPoint) -> (found: [[CGPoint]], paper: [CGPoint]?) {
        (found.filter { holds($0, point) }, paper.flatMap { holds($0, point) ? $0 : nil })
    }

    /// For so many looks a point he pointed at is looked for a work about.
    static let pointing = 10
    /// So long after two works were last seen in one picture the camera
    /// still says there are several (a rectangle slips a look now and then).
    static let crowdStays: TimeInterval = 2

    /// The work among the rectangles and what Vision takes for a sheet
    /// lying before the camera (`paper`). The rectangles come first, as
    /// they did: about a framed work the sheet is now the frame, now the
    /// picture in it, now the frame with the one hanging beside it. The
    /// sheet is the work where the rectangles find nothing (his canvas
    /// with no frame, 2026-11-18: none in most looks from the front and
    /// from either side, the sheet in every one) or only a part of it
    /// (the upper half of a relief, down to the glasses on it). Of his 27
    /// kept scans' photographs, looked at in four sizes, it changed 23
    /// looks of 324, each for the better.
    static func work(among found: [[CGPoint]], paper: [CGPoint]?, last: [CGPoint]?, held: Bool = false) -> [CGPoint]? {
        let seen = work(among: found, last: last, held: held)
        guard let paper, paper.count == 4, whole(paper), large(paper) else { return seen }
        guard let seen else { return paper }
        return part(seen, of: paper) ? paper : seen
    }

    /// The same with a colour chart known to lie at `chart`
    /// (`OwnChartSeen`): the chart is no work, as a rectangle, as the
    /// sheet, or as the one followed a moment ago. With nothing else
    /// found there is no outline, and he takes the photograph himself.
    static func work(
        among found: [[CGPoint]], paper: [CGPoint]?, last: [CGPoint]?, chart: [CGPoint]?, held: Bool = false
    ) -> [CGPoint]? {
        guard let chart else { return work(among: found, paper: paper, last: last, held: held) }
        func kept(_ outline: [CGPoint]?) -> [CGPoint]? {
            outline.flatMap { OwnChartSeen.isChart($0, patches: chart) ? nil : $0 }
        }
        return work(among: OwnChartSeen.without(found, patches: chart), paper: kept(paper), last: kept(last), held: held)
    }

    /// As large as a rectangle is looked for (`minimumSize`): across and down.
    static func large(_ q: [CGPoint]) -> Bool {
        let xs = q.map(\.x), ys = q.map(\.y)
        guard let left = xs.min(), let right = xs.max(), let top = ys.min(), let bottom = ys.max() else { return false }
        return right - left >= 0.2 && bottom - top >= 0.2
    }

    /// Nearer the picture's edge than this (of its side), a corner is
    /// taken to lie beyond it.
    static let edge: CGFloat = 0.015
    /// So many times the area of the one followed, a rectangle about it
    /// is the work and the one followed a part of it. (A frame about its
    /// canvas is less: the outline does not jump between the two.)
    static let outgrown = 1.5

    /// All of the outline is in the picture.
    static func whole(_ q: [CGPoint]) -> Bool {
        q.allSatisfy { min($0.x, $0.y, 1 - $0.x, 1 - $0.y) > edge }
    }

    /// `inner` lies within `outer` and is clearly smaller.
    static func part(_ inner: [CGPoint], of outer: [CGPoint]) -> Bool {
        guard outer.count == 4, area(outer) > area(inner) * outgrown else { return false }
        // A little more about its middle: the two are seen a few pixels apart.
        let m = OwnScanView.middle(outer)
        let wide = outer.map { CGPoint(x: m.x + ($0.x - m.x) * 1.04, y: m.y + ($0.y - m.y) * 1.04) }
        return inner.allSatisfy { point in
            let turns = wide.indices.map { index -> CGFloat in
                let a = wide[index], b = wide[(index + 1) % wide.count]
                return (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
            }
            return turns.allSatisfy { $0 >= 0 } || turns.allSatisfy { $0 <= 0 }
        }
    }

    /// The outline to show after a look that found `now`, when `was` was
    /// shown before it: the work itself slips a look now and then (seen
    /// from below, its corners are far from square) while a part of it is
    /// still found, and for `patience` looks the work stays.
    ///
    /// Nor does the outline go to another work at once when the one
    /// followed slips a look (it jumped between two works on one wall):
    /// for `away` looks the work stays where something found lies
    /// elsewhere altogether (`apart`), and one he pointed at (`chosen`)
    /// for `stays` looks, also with nothing found.
    static func kept(
        _ now: [CGPoint]?, was: [CGPoint]?, missed: Int, chosen: Bool = false
    ) -> (outline: [CGPoint]?, missed: Int) {
        guard let was else { return (now, 0) }
        if let now, missed < patience, part(now, of: was) { return (was, missed + 1) }
        if missed < (chosen ? stays : away), now.map({ apart($0, was) }) ?? chosen { return (was, missed + 1) }
        return (now, 0)
    }

    /// Looks (of `pace`) the work is kept for when only a part of it is found.
    static let patience = 4
    /// Looks the work is kept for when what is found is another work.
    static let away = 6
    /// Looks the work he pointed at is kept for when it is not found.
    static let stays = 12

    /// The area within an outline (the shoelace's).
    static func area(_ q: [CGPoint]) -> Double {
        guard q.count > 2 else { return 0 }
        var sum = 0.0
        for index in q.indices {
            let a = q[index], b = q[(index + 1) % q.count]
            sum += Double(a.x * b.y - b.x * a.y)
        }
        return abs(sum) / 2
    }

    private static func pixels(_ size: CMVideoDimensions?) -> Int {
        size.map { Int($0.width) * Int($0.height) } ?? 0
    }

    private static func largest(_ format: AVCaptureDevice.Format) -> CMVideoDimensions? {
        format.supportedMaxPhotoDimensions.max { pixels($0) < pixels($1) }
    }

    /// The camera's 4 : 3 format with the most photograph pixels (with
    /// depth, when asked); of those, the one with the most video pixels.
    private static func sharpest(_ device: AVCaptureDevice, depth: Bool = false) -> (format: AVCaptureDevice.Format, size: CMVideoDimensions)? {
        var found: (format: AVCaptureDevice.Format, size: CMVideoDimensions, video: Int)?
        for format in device.formats {
            if depth, format.supportedDepthDataFormats.isEmpty { continue }
            let video = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            guard video.height > 0, abs(Double(video.width) / Double(video.height) - 4.0 / 3.0) < 0.01,
                  let size = largest(format)
            else { continue }
            let better = found.map { pixels(size) > pixels($0.size) || (pixels(size) == pixels($0.size) && pixels(video) > $0.video) } ?? true
            if better { found = (format, size, pixels(video)) }
        }
        return found.map { ($0.format, $0.size) }
    }

    @MainActor
    private func follow(_ device: AVCaptureDevice) {
        guard rotation == nil else { return }
        let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        self.rotation = rotation
        watching = rotation.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            DispatchQueue.main.async { self?.turned?(angle) }
        }
        turned?(rotation.videoRotationAngleForHorizonLevelCapture)
    }

    /// `then` (on the main thread): the camera is free for another session.
    func stop(then: (() -> Void)? = nil) {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
            if let then { DispatchQueue.main.async(execute: then) }
        }
    }

    /// The camera stopped for another session to have it, which is told
    /// (`then`, on the main thread) the white balance this one had at the
    /// last: its gains for red, green and blue, nil when it has no camera.
    func leave(then: @escaping ([Float]?) -> Void) {
        queue.async { [self] in
            let gains = session.isRunning ? current?.deviceWhiteBalanceGains : nil
            let white = gains.map { [$0.redGain, $0.greenGain, $0.blueGain] }
            if session.isRunning { session.stopRunning() }
            DispatchQueue.main.async { then(white) }
        }
    }

    /// The first photograph, with the depth when there is a LiDAR, and
    /// then the same view again at once without it when the photograph
    /// with the depth has fewer pixels than the camera can give: the
    /// first photographs of his scans of 2026-11-16 were 12 MP beside side
    /// ones of 48 MP (a photograph with depth is never the full 48 MP),
    /// and every detail of the scan is the first photograph's. With the
    /// sharper camera, when the LiDAR's own has fewer pixels.
    func shootFirst(_ took: @escaping (UIImage?, Data?, OwnDepth?, Data?) -> Void) {
        let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
        queue.async { [self] in
            let measuring = lidar != nil && current == lidar && output.isDepthDataDeliveryEnabled
            let view = current?.activeFormat.videoFieldOfView
            // What the scan notes of how near the work was (`OwnReach`).
            var noted: [String: Double] = [:]
            if let far = looking.sync(execute: { metres }) { noted["metres"] = (far * 1000).rounded() / 1000 }
            if let least { noted["least"] = least }
            focused = noted
            capture(angle, depth: measuring) { [self] photo in
                let file = photo?.fileDataRepresentation()
                let image = file.flatMap(Self.picture)
                let depth = photo.flatMap { Self.depth(of: $0, angle: angle, fieldOfView: view, image: image) }
                guard let photo, image != nil else {
                    DispatchQueue.main.async { took(image, file, depth, nil) }
                    return
                }
                stepped()
                if let sharper { use(sharper, depth: false) }
                // (What the scan notes: whether this camera was found
                // holding the white balance of a scan before.)
                focused["white_locked"] = whiteHeld ? 1 : 0
                // The sensor's light as well, for a colour chart beside the
                // work to be read in (`PhoneChart`): a photograph of its own.
                let raw = output.isAppleProRAWEnabled
                guard raw || sharper != nil
                    || Self.pixels(photo.resolvedSettings.photoDimensions) * 3 < Self.pixels(output.maxPhotoDimensions) * 2
                else {
                    DispatchQueue.main.async { took(image, file, depth, nil) }
                    return
                }
                // Another camera needs a moment for its focus and light:
                // until its focus rests, which near a small work is longer,
                // and its white balance.
                rested(sharper) { [self] waited in
                    if let device = current {
                        focused["focus"] = (waited * 100).rounded() / 100
                        focused["focus_moving"] = device.isAdjustingFocus ? 1 : 0
                        focused["white_moving"] = device.isAdjustingWhiteBalance ? 1 : 0
                        focused["focus_lens"] = Double((device.lensPosition * 1000).rounded() / 1000)
                    }
                    stepped()
                    shootSharp(angle, raw: raw, image: image, file: file, depth: depth, took)
                }
            }
        }
    }

    /// A part of the photograph being taken is taken (`step`).
    private func stepped() {
        DispatchQueue.main.async { [weak self] in self?.step?() }
    }

    /// On the camera's queue: `then` once the focus and the white balance
    /// of a camera just put in the session (`fresh`; none: the camera that
    /// was there) rest:
    /// after `OwnReach.settles` at the least, and at the most. `then` is
    /// told how long it waited.
    private func rested(_ fresh: AVCaptureDevice?, since began: Date = .now, _ then: @escaping (TimeInterval) -> Void) {
        guard let fresh else {
            queue.asyncAfter(deadline: .now() + 0.05) { then(0.05) }
            return
        }
        let waited = Date.now.timeIntervalSince(began)
        let moving = fresh.isAdjustingFocus || fresh.isAdjustingWhiteBalance
        if waited >= OwnReach.settles.upperBound || (waited >= OwnReach.settles.lowerBound && !moving) {
            then(waited)
            return
        }
        let next = waited < OwnReach.settles.lowerBound ? OwnReach.settles.lowerBound - waited : OwnReach.look
        queue.asyncAfter(deadline: .now() + next) { [self] in rested(fresh, since: began, then) }
    }

    /// On the camera's queue: the first photograph again, at the camera's
    /// most pixels and with the sensor's light (`shootFirst`).
    private func shootSharp(
        _ angle: CGFloat, raw: Bool, image: UIImage?, file: Data?, depth: OwnDepth?,
        _ took: @escaping (UIImage?, Data?, OwnDepth?, Data?) -> Void
    ) {
        again(angle, after: 0, tries: 3, raw: raw) { sharp, dng in
            let sharpFile = sharp?.fileDataRepresentation()
            if let sharpFile, let picture = Self.picture(sharpFile) {
                DispatchQueue.main.async { took(picture, sharpFile, depth, dng) }
            } else {
                DispatchQueue.main.async { took(image, file, depth, nil) }
            }
        }
    }

    /// On the camera's queue: a photograph without depth, asked for again
    /// while the camera is not ready to give one.
    /// `raw`: with the sensor's light beside it (Apple ProRAW), where the
    /// camera gives it.
    private func again(
        _ angle: CGFloat, after wait: TimeInterval, tries: Int, raw: Bool = false,
        _ done: @escaping (AVCapturePhoto?, Data?) -> Void
    ) {
        queue.asyncAfter(deadline: .now() + wait) { [self] in
            let then: (AVCapturePhoto?, Data?) -> Void = { [self] photo, dng in
                if photo != nil || tries <= 1 {
                    done(photo, dng)
                } else {
                    again(angle, after: 0.5, tries: tries - 1, raw: raw, done)
                }
            }
            if raw, captureRaw(angle, then) { return }
            capture(angle, depth: false) { then($0, nil) }
        }
    }

    /// The photograph for the screen: upright, far smaller than its file.
    private static func picture(_ file: Data) -> UIImage? {
        OwnPicture.shown(file) ?? UIImage(data: file)
    }

    /// A photograph, upright as the phone is held: tall held upright,
    /// wide held on its side.
    func shoot(_ took: @escaping (UIImage?, Data?, OwnDepth?) -> Void) {
        let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
        queue.async { [self] in
            capture(angle, depth: false) { photo in
                let file = photo?.fileDataRepresentation()
                let image = file.flatMap(Self.picture)
                DispatchQueue.main.async { took(image, file, nil) }
            }
        }
    }

    // MARK: The work without the lamp and with it

    /// The photograph sizes this camera has that are enough for a pair,
    /// the least of them; the most it gives where none is.
    private var modest: CMVideoDimensions {
        let most = output.maxPhotoDimensions
        let enough = (current?.activeFormat.supportedMaxPhotoDimensions ?? []).filter {
            Self.pixels($0) >= OwnPair.pixels && Self.pixels($0) <= Self.pixels(most)
        }
        return enough.min { Self.pixels($0) < Self.pixels($1) } ?? most
    }

    /// The work as the sensor takes it from where the phone is, without
    /// the lamp and with it (`OwnPair`): the camera is started again
    /// (the room's tracking had it), its light and focus are held as
    /// they settle, and the photographs are taken one after the other,
    /// those with the lamp with less light let in. Then the camera rests.
    /// `done` on the main thread: nil where the camera gives no ProRAW or
    /// its light cannot be set by hand, or nothing was taken.
    func lampPair(angle: Double, _ done: @escaping (OwnPairShot?) -> Void) {
        let turn = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
        queue.async { [self] in
            guard pairDone == nil else {
                DispatchQueue.main.async { done(nil) }
                return
            }
            pairDone = done
            pairs += 1
            let mine = pairs
            guard let device = current, output.isAppleProRAWEnabled, device.isExposureModeSupported(.custom) else {
                pairEnded(nil, nil)
                return
            }
            if !session.isRunning { session.startRunning() }
            guard session.isRunning else {
                pairEnded(nil, nil)
                return
            }
            // (The room's tracking held this camera's white balance.)
            freed(device)
            // Whatever the camera does, the scan goes on.
            queue.asyncAfter(deadline: .now() + OwnPair.patience) { [self] in
                if pairs == mine { pairEnded(device, nil) }
            }
            queue.asyncAfter(deadline: .now() + OwnPair.settles) { [self] in
                let was = (seconds: CMTimeGetSeconds(device.exposureDuration), iso: Double(device.iso))
                if (try? device.lockForConfiguration()) != nil {
                    if device.isFocusModeSupported(.locked) { device.focusMode = .locked }
                    device.unlockForConfiguration()
                }
                var shot = OwnPairShot()
                shot.angle = angle
                pairNext(device, turn: turn, was: was, left: OwnPair.names, shot: shot)
            }
        }
    }

    /// On the camera's queue: a pair ends, once, with what it has: the
    /// lamp is out, the camera's light, focus and white balance are its
    /// own again and it rests.
    private func pairEnded(_ device: AVCaptureDevice?, _ shot: OwnPairShot?) {
        guard let done = pairDone else { return }
        pairDone = nil
        pair = nil
        paired = []
        if let device {
            pairLamp(device, false)
            if (try? device.lockForConfiguration()) != nil {
                if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
                if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
                device.unlockForConfiguration()
            }
            freed(device)
        }
        if session.isRunning { session.stopRunning() }
        DispatchQueue.main.async { done(shot) }
    }

    /// On the camera's queue: the next of a pair's photographs, then the
    /// rest of them, and the pair's end after the last.
    private func pairNext(
        _ device: AVCaptureDevice, turn: CGFloat, was: (seconds: Double, iso: Double),
        left: [String], shot: OwnPairShot
    ) {
        // (It was given up meanwhile.)
        guard pairDone != nil else { return }
        guard let name = left.first, was.seconds > 0, was.iso > 0 else {
            pairEnded(device, shot.frames.isEmpty ? nil : shot)
            return
        }
        let rest = Array(left.dropFirst())
        // (The camera is started, or the photograph before this is taken.)
        stepped()
        let lamp = name != OwnPair.names[0]
        let format = device.activeFormat
        let asked = lamp
            ? OwnLamp.lower(
                seconds: was.seconds, iso: was.iso, by: OwnPair.less,
                isoLeast: Double(format.minISO), secondsLeast: CMTimeGetSeconds(format.minExposureDuration)
            )
            : was
        var wait = OwnPair.exposes
        if (try? device.lockForConfiguration()) != nil {
            let seconds = min(
                max(asked.seconds, CMTimeGetSeconds(format.minExposureDuration)), CMTimeGetSeconds(format.maxExposureDuration)
            )
            let iso = min(max(Float(asked.iso), format.minISO), format.maxISO)
            if seconds.isFinite, iso.isFinite {
                device.setExposureModeCustom(
                    duration: CMTime(seconds: seconds, preferredTimescale: 1_000_000), iso: iso, completionHandler: nil
                )
            }
            device.unlockForConfiguration()
        }
        // The torch for its own photograph alone: a flash lights by itself.
        let torch = name == "torch"
        if pairLamp(device, torch), torch { wait = max(wait, OwnPair.lights) }
        queue.asyncAfter(deadline: .now() + wait) { [self] in
            let took: (AVCapturePhoto?, Data?) -> Void = { [self] photo, dng in
                var shot = shot
                if let dng {
                    var one = OwnPairShot.Frame(name: name, file: dng)
                    one.told["asked_seconds"] = asked.seconds
                    one.told["asked_iso"] = asked.iso
                    let exif = photo?.metadata[kCGImagePropertyExifDictionary as String] as? [String: Any]
                    if let seconds = exif?[kCGImagePropertyExifExposureTime as String] as? Double { one.told["seconds"] = seconds }
                    if let gains = exif?[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber], let iso = gains.first {
                        one.told["iso"] = iso.doubleValue
                    }
                    if let flash = exif?[kCGImagePropertyExifFlash as String] as? NSNumber { one.told["flash"] = flash.doubleValue }
                    one.told["torch"] = device.torchMode == .on ? 1 : 0
                    shot.frames.append(one)
                }
                pairNext(device, turn: turn, was: was, left: rest, shot: shot)
            }
            if !captureRaw(turn, modest: true, flash: name == "flash", took) { took(nil, nil) }
        }
    }

    /// On the camera's queue: the phone's lamp on as a torch, as bright
    /// as it goes, or off; whether it is on.
    @discardableResult
    private func pairLamp(_ device: AVCaptureDevice, _ on: Bool) -> Bool {
        guard device.hasTorch, (try? device.lockForConfiguration()) != nil else { return false }
        defer { device.unlockForConfiguration() }
        guard on else {
            if device.torchMode != .off { device.torchMode = .off }
            return false
        }
        guard device.isTorchAvailable else { return false }
        return (try? device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)) != nil
    }

    /// On the camera's queue.
    private func capture(_ angle: CGFloat, depth: Bool, _ done: @escaping (AVCapturePhoto?) -> Void) {
        pending = done
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        let settings = AVCapturePhotoSettings()
        settings.photoQualityPrioritization = .quality
        settings.maxPhotoDimensions = output.maxPhotoDimensions
        if depth, output.isDepthDataDeliveryEnabled {
            settings.isDepthDataDeliveryEnabled = true
            settings.isDepthDataFiltered = true
            settings.embedsDepthDataInPhoto = false
        }
        output.capturePhoto(with: settings, delegate: self)
    }

    /// On the camera's queue: a photograph and the sensor's light of the
    /// same moment (Apple ProRAW, its DNG). False, and nothing taken, where
    /// the camera gives no ProRAW.
    /// `modest`: with the least pixels a pair is taken with (`OwnPair`).
    /// `flash`: the lamp lit as a flash, where the camera has one.
    private func captureRaw(
        _ angle: CGFloat, modest: Bool = false, flash: Bool = false,
        _ done: @escaping (AVCapturePhoto?, Data?) -> Void
    ) -> Bool {
        guard output.isAppleProRAWEnabled,
              let format = output.availableRawPhotoPixelFormatTypes.first(where: {
                  AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
              })
        else { return false }
        if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        // The picture as the camera's own photograph is (HEIF where it can).
        let codec: AVVideoCodecType = output.availablePhotoCodecTypes.contains(.hevc) ? .hevc : .jpeg
        let settings = AVCapturePhotoSettings(rawPixelFormatType: format, processedFormat: [AVVideoCodecKey: codec])
        settings.photoQualityPrioritization = .quality
        settings.maxPhotoDimensions = modest ? self.modest : output.maxPhotoDimensions
        if flash, output.supportedFlashModes.contains(.on) { settings.flashMode = .on }
        pair = done
        paired = []
        output.capturePhoto(with: settings, delegate: self)
        return true
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        queue.async { [self] in
            guard let done = pair else { return }
            pair = nil
            let photos = paired
            paired = []
            let picture = photos.first { !$0.isRawPhoto }
            done(picture, picture != nil ? photos.first { $0.isRawPhoto }?.fileDataRepresentation() : nil)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        queue.async { [self] in
            // One of a photograph and its sensor's light: both come first.
            if pair != nil {
                if error == nil { paired.append(photo) }
                return
            }
            let done = pending
            pending = nil
            done?(error == nil ? photo : nil)
        }
    }

    /// The LiDAR's depth of the photograph, with its lens and turn.
    private static func depth(of photo: AVCapturePhoto, angle: CGFloat, fieldOfView: Float?, image: UIImage?) -> OwnDepth? {
        guard var data = photo.depthData else { return nil }
        if data.depthDataType != kCVPixelFormatType_DepthFloat32 {
            data = data.converting(toDepthDataType: kCVPixelFormatType_DepthFloat32)
        }
        let map = data.depthDataMap
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let width = CVPixelBufferGetWidth(map), height = CVPixelBufferGetHeight(map)
        let row = CVPixelBufferGetBytesPerRow(map)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(map) else { return nil }
        var values = [Float](repeating: 0, count: width * height)
        for y in 0 ..< height {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: Float32.self)
            for x in 0 ..< width { values[y * width + x] = line[x] }
        }

        let fx, fy, cx, cy: Double
        // What the camera says of how its lens bent this photograph.
        var bend: (table: Data, centre: CGPoint, reference: CGSize)?
        if let calibration = data.cameraCalibrationData {
            let m = calibration.intrinsicMatrix
            let reference = calibration.intrinsicMatrixReferenceDimensions
            guard reference.width > 0, reference.height > 0 else { return nil }
            if let table = calibration.lensDistortionLookupTable {
                bend = (table, calibration.lensDistortionCenter, reference)
            }
            let sx = Double(width) / Double(reference.width), sy = Double(height) / Double(reference.height)
            fx = Double(m.columns.0.x) * sx
            fy = Double(m.columns.1.y) * sy
            cx = Double(m.columns.2.x) * sx
            cy = Double(m.columns.2.y) * sy
        } else if let fieldOfView, fieldOfView > 1 {
            // The lens from the format's field of view, across the sensor's long side.
            fx = Double(width) / 2 / tan(Double(fieldOfView) * .pi / 360)
            fy = fx
            cx = Double(width) / 2
            cy = Double(height) / 2
        } else {
            return nil
        }

        // The photograph's own turn; if it was turned in its pixels (no
        // turn in its metadata, but standing otherwise than the map), the
        // capture's.
        let written = (photo.metadata[kCGImagePropertyOrientation as String] as? NSNumber)
            .flatMap { CGImagePropertyOrientation(rawValue: $0.uint32Value) } ?? .up
        var orientation = written
        if written == .up, let image, (image.size.width > image.size.height) != (width > height) {
            orientation = Self.orientation(angle)
        }
        let lens = bend.flatMap {
            OwnLens(table: $0.table, centre: $0.centre, reference: $0.reference, orientation: orientation)
        }
        return OwnDepth(
            width: width, height: height, values: values, fx: fx, fy: fy, cx: cx, cy: cy, orientation: orientation,
            lens: lens
        )
    }

    /// The capture's turn as the photograph's metadata says it.
    static func orientation(_ angle: CGFloat) -> CGImagePropertyOrientation {
        switch (Int(angle.rounded()) % 360 + 360) % 360 {
        case 90: .right
        case 180: .down
        case 270: .left
        default: .up
        }
    }
}

/// What the back camera sees, filling a 3 : 4 frame as the photograph will.
private struct OwnCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        // swiftlint:disable:next force_cast
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

        override func layoutSubviews() {
            super.layoutSubviews()
            if let connection = preview.connection, connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
    }
}

/// The photograph just taken, standing as the camera's picture did, until
/// the AR session's picture comes: the camera changes hands after the
/// first photograph and is dark for a moment.
private struct OwnStill: View {
    let image: UIImage
    /// How the phone was held when it was taken.
    let quarter: Int

    var body: some View {
        GeometryReader { geo in
            let turned = quarter != 0
            Image(uiImage: image).resizable().scaledToFill()
                .frame(width: turned ? geo.size.height : geo.size.width, height: turned ? geo.size.width : geo.size.height)
                .clipped()
                // As the world stands, on a screen that stays upright.
                .rotationEffect(.degrees(Double(quarter) * 90))
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// What the hand feels while the scan's side photographs are taken
/// (Mateusz 2026-11-18 14:03 UTC: "dodaj haptykę - coraz szybsze tykanie i
/// potwierdzenie wykonania danej strony. Zaczyna tykać gdy zaczyna się
/// ruch w porządanym kierunku. (jak przy szukaniu airtaga)"): a tick at
/// each place along the way to a side (`OwnScanTicks`), stronger the
/// nearer, and the system's "done" when the side has its photograph.
@MainActor
final class OwnScanHaptics {
    private let tick = UIImpactFeedbackGenerator(style: .rigid)
    private let finished = UINotificationFeedbackGenerator()
    private var ticks = OwnScanTicks()

    /// The phone stands at `angle` on its way to the side whose
    /// photograph is meant from `target` (nil: none just now).
    func walked(to angle: Double, target: Double?) {
        guard let strength = ticks.walked(to: angle, target: target) else { return }
        tick.impactOccurred(intensity: strength)
        tick.prepare()
    }

    /// A side has its photograph.
    func done() {
        finished.notificationOccurred(.success)
        tick.prepare()
    }

    /// The photograph being taken is given up: the phone moved.
    func failed() {
        finished.notificationOccurred(.warning)
        tick.prepare()
    }

    /// The scan is begun (anew): the way starts in front of the work.
    func rest() {
        ticks = OwnScanTicks()
        tick.prepare()
    }
}
