// The Timeline's lanes as an image moved by Core Animation (docs/timeline-lanes.md): drawn once (the same drawing as the
// `Canvas`, `TimelineLanes.drawLanes`) over the stretch in view and as much again either side, and moved as the view
// glides, zooms, follows playing, or is panned, as SwiftUI moved the view (its time range sprung). Drawn again only when
// what it shows changes, or, while something in it moves with the clock (today's recording growing, zoomed in; a kind of
// event fading; other Ponds' lanes waiting), 30 times a second as the `Canvas` was. The playhead, and the words placed
// by the view's edges, are layers of their own.
//
// There's a surface for the ruler, one for each part of the lanes that moves as one (`LaneRows.Block`: a Pond's
// heading, its cameras' lanes), drawing those rows alone, and one for the playhead's line over them all. A part's
// surface sits in a row with its names, and SwiftUI places the row: so a Pond's lanes folded away, or other Ponds
// chosen, move with their names, and nothing's drawn for it (a folded Pond's lanes are drawn already, ready to open;
// rows leaving keep the drawing they had). Rows that arrive, or hear from their Pond, are all that is.
import AppKit
import SwiftUI

/// A word in the lanes placed by the view's edges, as `drawLanes` places it: drawn by the surface as a layer of its own,
/// where it'd be in the view at each moment (the surface's drawing is wider than the view).
struct EdgeLabel {
    enum Rule {
        /// At the start of its stretch's part in view (a bar's "Private", "Not recorded"), inset by `inset` round the
        /// bar; there if it fits.
        case cling(Date, Date, inset: Double)
        /// Just before its line (a camera's "… added"), if there's room before it.
        case before(Date)
        /// Beside its line ("Recording starts"): before it if there's room, else after.
        case beside(Date)
        /// At its moment (a midnight's line): there once it's inside the view. (At the view's very start half of it
        /// showed, a sliver down the lanes' edge.)
        case within(Date)
    }

    let text: Text
    /// On a plate (as "Private" is, over its stripes).
    let plate: Bool
    let box: CGSize
    var y: Double
    let rule: Rule
    /// A line, not words: as wide as its box, and as tall (with no height, as its surface's rows).
    var line = false

    /// Its middle across, and whether it's shown, for a view of `start`, `length` (seconds) across `width`.
    func place(start: Double, length: Double, width: Double) -> (x: Double, shown: Bool) {
        func x(_ d: Date) -> Double { (d.timeIntervalSinceReferenceDate - start) / length * width }
        switch rule {
        case let .cling(from, to, inset):
            let x0 = TimelineLanes.snap(max(0, x(from))) + inset, x1 = TimelineLanes.snap(min(width, x(to))) - inset
            let room = max(3, x1 - x0)
            if plate { return (x0 + 6 + (box.width + 8) / 2, box.width + 16 < room) }
            return (x0 + 8 + box.width / 2, box.width + 16 < room)
        case let .before(line):
            let px = x(line), mid = px - box.width / 2 - 6
            return (mid, px >= 0 && px <= width && mid - box.width / 2 >= 2)
        case let .beside(line):
            let px = min(width, x(line))
            return (TimelineLanes.startLabelX(line: px, width: box.width), x(line) >= 0 && x(line) <= width)
        case let .within(moment):
            let px = x(moment)
            return (px, px > 0.01 && px <= width + 1)
        }
    }
}

final class EdgeLabels { var list: [EdgeLabel] = [] }

/// A Pond's heading's surface, drawn with as much of its "Recording starts" as its lanes show at each moment of a move
/// (in tenths: each is a drawing of the one row): it goes into the heading with them, and comes out with them.
struct HeadingSurface: View {
    let lanes: TimelineLanes
    let block: LaneRows.Block
    let clock: LaneRowsClock?
    @Environment(\.laneMotions) private var moving

    var body: some View {
        LanesSurface(lanes: lanes.marked((moving.shows("lanes:" + block.pond) * 10).rounded() / 10), part: .lanes, block: block,
                     clock: clock)
    }
}

struct LanesSurface: NSViewRepresentable {
    /// The lanes as they are now (where the view ends up: on the surface, SwiftUI doesn't move them frame by frame).
    let lanes: TimelineLanes
    let part: LanesSurfaceView.Part
    /// The lanes' part it draws (`part` the lanes'), and when the lanes' rows last moved.
    var block: LaneRows.Block?
    var clock: LaneRowsClock?

    func makeNSView(context: Context) -> LanesSurfaceView { LanesSurfaceView(part: part) }

    func updateNSView(_ view: LanesSurfaceView, context: Context) {
        let t = context.transaction
        view.block = block
        view.clock = clock
        view.update(lanes, animated: t.animation != nil && !t.disablesAnimations)
    }
}

final class LanesSurfaceView: NSView {
    /// The ruler over the lanes; a part of the lanes (`block`'s rows); or the playhead's line over all of the lanes.
    /// Each a surface, all moved by the same code from the same changes, so the ruler's ticks and the playhead's knob
    /// on it move with the lanes and the playhead's line over them, together (the ruler moved by SwiftUI's own
    /// animation drifted from the lanes when a move was taken over by another).
    enum Part { case ruler, lanes, head }
    let part: Part
    /// The lanes' part drawn: its rows, and whether they're among those listed (else they're on their way out, and
    /// stay as they were last drawn).
    var block: LaneRows.Block?
    /// When the lanes' rows last moved to their places.
    var clock: LaneRowsClock?
    /// The drawing, and the playhead over it.
    private let content = CALayer()
    private let head = CALayer()
    /// The playhead's knob, at the ruler's top.
    private let knob = CALayer()
    /// The words placed by the view's edges (`EdgeLabel`), each a layer, over the drawing.
    private let words = CALayer()
    /// A zoom being drawn frame by frame: from and to where, since when.
    private var zoom: (from: (start: Double, length: Double), began: CFTimeInterval)?
    private var zoomLink: CADisplayLink?
    /// Where the zoom under way was going (for one begun over it).
    private var zoomTo: (start: Double, length: Double)?
    /// The words, each with how far down the whole lanes this surface's rows begin (a word's place is in all of them).
    private var labels: [(label: EdgeLabel, layer: CALayer, top: Double)] = []

    private var lanes: TimelineLanes?
    /// The playhead's time and the view's as last drawn (for its move from there).
    private var headWas: (time: Double, start: Double, length: Double)?
    /// Where the view is (its start and length, seconds since the reference date), as last told.
    private var start = 0.0, length = 0.0
    /// What's drawn: its stretch, at which length and size, with what it was given.
    private struct Drawn: Equatable {
        var from: Double, to: Double
        var length: Double
        var size: CGSize
        var given: Given
        /// The image's own size, in pixels.
        var pixels: CGSize
    }

    /// What a drawing is made with: what it's given, and what its rows show of the model. Compared, to draw it again
    /// when any of it changes: what the model has is read only as it's drawn (what moves with the clock is drawn with
    /// the clock).
    struct Given: Equatable {
        var rows: [String]
        var shows: [TimelineLanes.RowShows]
        var highlighted: String?
        var highlightedGroup: Set<String>
        var clock: Date
        var appearance: String
        /// The accent colour it's drawn in (the Mac's, changed in System Settings, draws it again).
        var accent: String
        /// The lanes': there are events (recordings are drawn quieter under them); it's live (the future's dimmed from
        /// the playhead).
        var events: Bool
        var live: Bool
        /// The ruler's: where recording starts.
        var begins: Date?
        /// The lanes': how many rows are above its Pond's with every Pond shown and open (where its stripes are drawn
        /// from: a camera added above moves them).
        var home: Int?
    }

    private var drawn: Drawn?
    /// Out of sight while the view's on its way to another day (`TimelineModel.changingDay`): faded out as it was drawn
    /// and left so (the day whole and no playhead, as the model has it while the day's read, isn't drawn), then drawn
    /// at the day and faded in.
    private var out = false
    /// The view's stretch alone, as it's drawn now (no wide drawing): where the view was, at what size, with what it
    /// was given.
    private var framed: (start: Double, length: Double, size: CGSize, given: Given)?
    /// The move under way (a glide): from where, to where, since when; so one begun over it starts from where the view's
    /// drawn now, not where the last was going (playing, the view follows the playhead with a glide five times a second).
    private var gliding: (from: (start: Double, length: Double), to: (start: Double, length: Double), began: CFTimeInterval)?
    /// The playhead's move under way, the same way; `carries` when the drawing's is one drawn frame by frame (a zoom,
    /// or a glide further than the drawing reaches), which the next small step carries on rather than begins again.
    private var headGliding: (from: (time: Double, start: Double, length: Double), to: (time: Double, start: Double, length: Double),
                              began: CFTimeInterval, carries: Bool)?
    /// Drawing with the clock (`TimelineLanes.animating`), 30 times a second, while nothing moves.
    private var ticking: Timer?
    private var widening: UUID?
    private var forgetting: UUID?
    /// When a surface last made its wide drawing, things being still.
    private static var widened: CFTimeInterval = 0

    /// The words' images, kept: the same few words are placed over and over (a "Not recorded" for every gap of every
    /// lane), and making each one anew took most of a wide drawing's time.
    private static var wordImages: [(text: Text, plate: Bool, look: String, scale: CGFloat, image: CGImage)] = []
    private static var lineImages: [(scheme: ColorScheme, scale: CGFloat, image: CGImage)] = []

    init(part: Part) {
        self.part = part
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        content.anchorPoint = .zero
        content.contentsGravity = .resize
        layer?.addSublayer(content)
        words.anchorPoint = .zero
        layer?.addSublayer(words)
        // (A part of the lanes has no playhead of its own: its line is over them all.)
        guard part != .lanes else { return }
        head.backgroundColor = NSColor.systemRed.cgColor
        head.anchorPoint = CGPoint(x: 0.5, y: 0)
        layer?.addSublayer(head)
        if part == .ruler {
            // (As `drawRuler` drew it: a dot 8 points across at the top, the line from 4 points down.)
            knob.backgroundColor = NSColor.systemRed.cgColor
            knob.cornerRadius = 4
            knob.bounds = CGRect(x: 0, y: 0, width: 8, height: 8)
            knob.anchorPoint = CGPoint(x: 0.5, y: 0)
            layer?.addSublayer(knob)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    // (The lanes' SwiftUI over it takes the pointer: hover, scrubbing.)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard let lanes else { return }
        update(lanes, animated: false)
    }

    // (Off the window, its clocks stopped: drawing with the clock, a zoom.)
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window == nil else { return }
        tick(false)
        endZoom()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        guard let lanes else { return }
        update(lanes, animated: false)
    }

    // MARK: Told where the view is

    func update(_ new: TimelineLanes, animated: Bool) {
        lanes = new
        var animated = animated
        if new.timeline.changingDay != out {
            out = new.timeline.changingDay
            fade(animated: animated)
            if out {
                // (Its clocks stopped: nothing's drawn while it's out.)
                tick(false)
                endZoom()
                widening = nil
            } else {
                // (Back: drawn where the view is now, not moved there from the day before.)
                animated = false
            }
        }
        guard !out else { return }
        let size = bounds.size
        guard size.width > 0, size.height > 0, new.length > 0 else { return }
        let last = (start: start, length: length)
        start = new.start
        length = new.length
        let changed = abs(last.start - start) > 1e-9 || abs(last.length - length) > 1e-9
        // From where it's drawn now (partway through a move, if one's under way).
        let was = changed ? presented(last) : last
        // (Something drawn to move from: between the frames drawn with the clock, there's no wide drawing kept, and a
        // zoom out from 15 minutes on today, needing one, jumped.)
        let glide = animated && (part == .head || content.contents != nil) && was.length > 0 && !(window?.inLiveResize ?? false)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // The playhead's line alone: nothing's drawn.
        if part == .head {
            if changed, !glide { stopMoves() }
            placeHead(new, animated: glide)
            return
        }
        // The drawing glides only when the view's moved. (Something else animated, the view where it was: the rows on
        // their way to their places, an event's outline as its card comes. Nothing to glide, then, and no call for the
        // wide drawing at once.)
        let slide = glide && changed
        // A zoom being drawn, and this no new move: it carries on to where the view is now. So does one followed by a
        // step too small to be a move of its own (live's, five times a second): begun again from standstill at each, the
        // drawing slowed, and the playhead's line, begun again at other moments, parted from it on a long glide back.
        if zoom != nil, abs(was.length - length) < 1e-6,
           !(slide && new.animating) || abs(start - (zoomTo?.start ?? start)) < Self.step * length {
            placeHead(new, animated: glide)
            tick(moves(new))
            return
        }
        // Moved without an animation (a pan's step, the window resized): what was moving stops where it's going, as
        // SwiftUI's did.
        if changed, !glide { stopMoves() }
        // (Gliding, what's drawn must reach from where the view was to where it goes.)
        let reach = slide ? (min(start, was.start), max(start + length, was.start + was.length)) : (start, start + length)
        // A glide further than the drawing reaches (a few views): drawn frame by frame, as a zoom.
        let far = slide && reach.1 - reach.0 > 5 * length
        // Rows away stay as they were last drawn while they fade (slid with the rest while what's drawn of them
        // reaches), and are let go of after.
        var given = away ? drawn?.given ?? framed?.given ?? given(new) : given(new)
        forget(away && content.contents != nil)
        // (The clock's step waits while the lanes' rows move to their places: the present's edge half a pixel on isn't
        // worth a drawing in the middle of that.)
        if clock?.moving == true, let has = drawn?.given ?? framed?.given { given.clock = has.clock }
        if let drawn, drawn.length == length, drawn.size.height == size.height, drawn.given == given,
           drawn.from <= reach.0, reach.1 <= drawn.to, abs(drawn.size.width - size.width) < 0.5 {
            // Still within what's drawn: slid there.
            place(animated: slide, from: was)
        } else if away {
            // (Left as it is.)
        } else if slide {
            // (So is a glide while the lanes move with the clock: they're being drawn every frame already.)
            if abs(was.length - length) > 1e-6 || new.animating || far {
                // A zoom: drawn frame by frame at each moment's stretch, as the `Canvas` was (a picture scaled from
                // one length to another isn't the drawing at the lengths between: its marks stretched, its words with
                // them), for as long as it moves; then drawn as usual where it ends.
                beginZoom(from: was)
            } else {
                endZoom()
                draw(given: given, size: size, keeping: was)
                place(animated: true, from: was)
            }
        } else if let framed, framed.start == start, framed.length == length, framed.size == size, framed.given == given {
            // The view's stretch, drawn as it is, and nothing new to show: left (till the wide drawing, or the clock's
            // next).
        } else {
            // Nothing to slide: the view's stretch alone, now (cheap, as the `Canvas` drew it), and the wide drawing
            // a moment later, once it's still (a new day, opened; an event outlined as the pointer passes over it;
            // rows that have heard from their Pond; what moves with the clock, 30 times a second).
            endZoom()
            drawFrame(start: start, length: length, given: given)
            widenLater()
        }
        placeHead(new, animated: glide)
        tick(moves(new))
    }

    /// Out of sight, or back: faded there in its own time (as the lanes' rows fade for another Pond's), from wherever it
    /// had got to.
    private func fade(animated: Bool) {
        let shown: Float = out ? 0 : 1
        let from = layer?.presentation()?.opacity ?? Float(alphaValue)
        alphaValue = CGFloat(shown)
        layer?.removeAnimation(forKey: "day")
        guard animated, from != shown else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = shown
        fade.duration = out ? LaneMoves.fadeOut : LaneMoves.fadeIn
        fade.timingFunction = CAMediaTimingFunction(name: out ? .easeOut : .easeIn)
        layer?.add(fade, forKey: "day")
    }

    /// Its rows are away (their Pond not shown): going, they're left as they were last drawn (what they showed may be gone
    /// from the model by now); gone, nothing's drawn of them till they're back.
    private var away: Bool { part == .lanes && block?.listed == false }

    /// What's drawn of rows gone away is let go once they've had time to fade (unless they're back by then).
    private func forget(_ gone: Bool) {
        guard gone else { return forgetting = nil }
        guard forgetting == nil else { return }
        let id = UUID()
        forgetting = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.forgetting == id else { return }
            self.forgetting = nil
            self.content.contents = nil
            for (_, layer, _) in self.labels { layer.removeFromSuperlayer() }
            self.labels = []
            self.drawn = nil
            self.framed = nil
        }
    }

    /// Where the view's drawn now: partway through a move under way, else where it was last placed.
    private func presented(_ last: (start: Double, length: Double)) -> (start: Double, length: Double) {
        if let zoom, let to = zoomTo {
            let p = Self.progress(CACurrentMediaTime() - zoom.began)
            return (zoom.from.start + (to.start - zoom.from.start) * p, zoom.from.length + (to.length - zoom.from.length) * p)
        }
        guard let g = gliding else { return last }
        let t = CACurrentMediaTime() - g.began
        guard t < Self.springLength else { return last }
        let p = Self.progress(t)
        return (g.from.start + (g.to.start - g.from.start) * p, g.from.length + (g.to.length - g.from.length) * p)
    }

    /// Whether what this draws moves with the clock now: the ruler, with the lanes (so it moves as they do); a part of
    /// the lanes, by its own rows (one Pond's waiting isn't another's).
    private func moves(_ lanes: TimelineLanes) -> Bool {
        switch part {
        case .ruler: lanes.animating
        case .lanes: block.map { $0.shown && lanes.animating($0.rows) } ?? false
        case .head: false
        }
    }

    /// While something in the lanes moves with the clock, drawn again 30 times a second (the view's stretch alone, as
    /// the `Canvas` drew it), unless the view's moving (then the move's drawing is slid, and drawn again after).
    private func tick(_ on: Bool) {
        if on, ticking == nil {
            ticking = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let lanes = self.lanes, self.window != nil else { return }
                    guard self.content.animation(forKey: "move") == nil else { return }
                    guard self.zoom == nil, !self.away else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    if self.moves(lanes) {
                        // (The view's stretch, its words in it, as the `Canvas` drew it.)
                        self.drawFrame(start: self.start, length: self.length, given: self.given(lanes))
                    } else if self.clock?.moving == true {
                        // Done, the lanes' rows still on their way to their places: the view's stretch once more, and
                        // the wide drawing when they're there.
                        self.drawFrame(start: self.start, length: self.length, given: self.given(lanes))
                        self.widenLater()
                        self.tick(false)
                    } else {
                        // Done: the wide drawing again, to move.
                        self.draw(given: self.given(lanes), size: self.bounds.size, keeping: nil)
                        self.place(animated: false, from: (self.start, self.length))
                        self.tick(false)
                    }
                    CATransaction.commit()
                }
            }
        } else if !on, let timer = ticking {
            timer.invalidate()
            ticking = nil
        }
    }

    private func given(_ new: TimelineLanes) -> Given {
        // (The clock as far as it shows: the present's edge moved half a pixel. Each second, at a day's length, it was
        // drawn again for a hundredth of a pixel, a stutter every second while today was in view.)
        let step = max(1, new.length / max(bounds.width, 1) / 2)
        let clock = new.timeline.isToday
            ? Date(timeIntervalSinceReferenceDate: (new.clockNow.timeIntervalSinceReferenceDate / step).rounded(.down) * step) : .distantPast
        let rows = block?.rows ?? []
        // (An event's outline only where it is: among this surface's rows.)
        let outlined = part == .lanes && rows.contains { $0.id == new.highlightedCamera }
        return Given(rows: rows.map(\.id), shows: rows.map(new.shows), highlighted: outlined ? new.highlighted : nil,
                     highlightedGroup: outlined ? new.highlightedGroup : [], clock: clock,
                     appearance: effectiveAppearance.name.rawValue, accent: "\(TimelineLanes.accent)\(NSColor.controlAccentColor)",
                     events: part == .lanes && !new.timeline.events.isEmpty, live: part == .lanes && new.timeline.isLive,
                     begins: part == .ruler ? new.rulerStart : nil,
                     home: part == .lanes ? new.laneRows.homes[block?.pond ?? ""] : nil)
    }

    /// The drawing where the view's start puts it; moved there from where the view was, on the view's curve.
    private func place(animated: Bool, from was: (start: Double, length: Double)) {
        guard let drawn else { return }
        let width = bounds.width
        // (On whole pixels, at the drawing's own size: placed between pixels, or scaled a hair, it was softened.)
        let scale = window?.backingScaleFactor ?? 2
        let x = ((drawn.from - start) / length * width * scale).rounded() / scale
        let frame = CGRect(x: x, y: 0, width: drawn.pixels.width / scale, height: drawn.pixels.height / scale)
        content.frame = frame
        words.frame = bounds
        for (label, layer, top) in labels {
            let at = label.place(start: start, length: length, width: width)
            layer.position = CGPoint(x: at.x, y: label.y - top)
            layer.opacity = at.shown ? 1 : 0
        }
        guard animated, was.length > 0, abs(was.length - length) > 1e-6 || abs(was.start - start) / length * width > 0.25 else { return }
        // The words where they'd be at each moment of the move (clinging to the view's edge, hidden without room).
        for (label, layer, _) in labels {
            var xs: [NSNumber] = [], alphas: [NSNumber] = []
            for p in Self.springTimes {
                let at = label.place(start: was.start + (start - was.start) * p, length: was.length + (length - was.length) * p,
                                     width: width)
                xs.append(NSNumber(value: at.x))
                alphas.append(NSNumber(value: at.shown ? 1 : 0))
            }
            layer.add(Self.keyframes("position.x", xs), forKey: "move")
            layer.add(Self.keyframes("opacity", alphas), forKey: "shown")
        }
        // As SwiftUI moved the view: its start and length sprung from where they were to where they go (a spring in
        // the view's time, not the picture's scale: a zoom of a day from 15 minutes, its scale sprung, was squeezed far
        // past where it ends up), drawn at each moment by scaling and sliding the drawing made for where it ends up.
        let final = (start: start, length: length)
        let transforms = Self.springTimes.map { p -> NSValue in
            let s = was.start + (final.start - was.start) * p, l = was.length + (final.length - was.length) * p
            // Where its times are drawn at that moment, as x' = a·x + b of where they're drawn at the end.
            let a = final.length / l
            let b = (final.start - s) / l * width
            // (About the layer's origin: x' = position + a·local + tx.)
            let tx = a * frame.minX + b - frame.minX
            return NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(tx, 0, 0), a, 1, 1))
        }
        content.add(Self.keyframes("transform", transforms), forKey: "move")
        gliding = (was, final, CACurrentMediaTime())
    }

    /// The moves under way stopped where they're going (the drawing, its words, the playhead).
    private func stopMoves() {
        content.removeAnimation(forKey: "move")
        for (_, layer, _) in labels {
            layer.removeAnimation(forKey: "move")
            layer.removeAnimation(forKey: "shown")
        }
        for layer in [head, knob] {
            layer.removeAnimation(forKey: "move")
            layer.removeAnimation(forKey: "shown")
        }
        gliding = nil
        headGliding = nil
    }

    /// A zoom from `was` to where the view is now: drawn at each frame's stretch till it's done.
    private func beginZoom(from was: (start: Double, length: Double)) {
        content.removeAnimation(forKey: "move")
        // (From where a zoom under way has got to, if one is.)
        var from = was
        if let zoom, let to = zoomTo {
            let p = Self.progress(CACurrentMediaTime() - zoom.began)
            from = (zoom.from.start + (to.start - zoom.from.start) * p, zoom.from.length + (to.length - zoom.from.length) * p)
        }
        zoom = (from, CACurrentMediaTime())
        zoomTo = (start, length)
        if zoomLink == nil {
            let link = displayLink(target: self, selector: #selector(zoomFrame))
            link.add(to: .main, forMode: .common)
            zoomLink = link
        }
        zoomFrame()
    }

    @objc private func zoomFrame() {
        guard let zoom, let lanes, !away else { return endZoom() }
        // (At the moment this frame's shown, not now: the playhead's line, sprung by Core Animation, is where it is at
        // the moment it's shown, and a drawing of now was a frame behind it at a glide's fastest.)
        // (Its first frame, drawn as the move begins, isn't the link's: now, then.)
        let now = CACurrentMediaTime()
        let shown = zoomLink.map(\.targetTimestamp).flatMap { $0 > now && $0 < now + 0.1 ? $0 : nil } ?? now
        let t = max(0, shown - zoom.began)
        guard t < Self.springLength else {
            endZoom()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            draw(given: given(lanes), size: bounds.size, keeping: nil)
            place(animated: false, from: (start, length))
            CATransaction.commit()
            return
        }
        let p = Self.progress(t)
        let s = zoom.from.start + (start - zoom.from.start) * p, l = zoom.from.length + (length - zoom.from.length) * p
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        drawFrame(start: s, length: l, given: given(lanes))
        CATransaction.commit()
    }

    private func endZoom() {
        zoomLink?.invalidate()
        zoomLink = nil
        zoom = nil
    }

    /// The spring's progress at `t` seconds (`springTimes`' curve).
    static func progress(_ t: Double) -> Double {
        let duration = 0.35, bounce = 0.15
        let omega = 2 * Double.pi / duration, zeta = 1 - bounce
        let damped = omega * (1 - zeta * zeta).squareRoot()
        return 1 - exp(-zeta * omega * t) * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
    }

    /// SwiftUI's `.snappy(duration: 0.35)` (a spring, bounce 0.15), sampled: its progress at each of its moments, from 0
    /// to (all but) 1, as long as it takes to settle.
    static let springTimes: [Double] = {
        let duration = 0.35, bounce = 0.15
        let omega = 2 * Double.pi / duration, zeta = 1 - bounce
        let damped = omega * (1 - zeta * zeta).squareRoot()
        let n = Int(springLength * 120)
        return (0 ... n).map { i in
            let t = springLength * Double(i) / Double(n)
            return i == n ? 1 : 1 - exp(-zeta * omega * t) * (cos(damped * t) + zeta * omega / damped * sin(damped * t))
        }
    }()
    /// Till it's within a thousandth of where it ends.
    /// A change of the view smaller than this (of its length) while a move's drawn frame by frame is a step the move
    /// carries on to (live's following the present), not a move of its own.
    static let step = 0.01

    static let springLength: Double = 6.9 / ((1 - 0.15) * 2 * Double.pi / 0.35)

    static func keyframes(_ key: String, _ values: [Any]) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values
        a.duration = springLength
        a.calculationMode = .linear
        a.fillMode = .backwards
        return a
    }

    private func placeHead(_ lanes: TimelineLanes, animated: Bool) {
        guard part != .lanes else { return }
        guard let time = lanes.headTime else {
            head.isHidden = true
            knob.opacity = 0
            return
        }
        let width = bounds.width
        func inView(_ x: Double) -> Bool { x >= -2 && x <= width + 2 }
        let x = (time.timeIntervalSinceReferenceDate - start) / length * width
        let target = (time: time.timeIntervalSinceReferenceDate, start: start, length: length)
        // From where it's drawn now (partway through its move, if one's under way).
        var from = headWas
        var began = CACurrentMediaTime()
        var carries = false
        if let g = headGliding {
            let t = CACurrentMediaTime() - g.began
            if t < Self.springLength {
                let p = Self.progress(t)
                from = (g.from.time + (g.to.time - g.from.time) * p, g.from.start + (g.to.start - g.from.start) * p,
                        g.from.length + (g.to.length - g.from.length) * p)
                // The drawing's move carries on to where the view is now (`update`'s "a zoom being drawn"): so does the
                // playhead's, on the same spring from the same start. (Begun again, from standstill, at each of live's
                // steps five times a second, the line fell behind the lanes on a long glide back, then caught up.)
                if g.carries, abs(g.to.length - target.length) < 1e-6,
                   !lanes.animating || abs(target.start - g.to.start) < Self.step * length {
                    from = g.from
                    began = g.began
                    carries = true
                }
            }
        }
        if !carries, let from {
            // (As the drawing decides to draw a move frame by frame: a zoom, the clock's rows moving, or further than the
            // drawing reaches.)
            let reach = max(start + length, from.start + from.length) - min(start, from.start)
            carries = abs(from.length - length) > 1e-6 || lanes.animating || reach > 5 * length
        }
        headWas = target
        let top: CGFloat = part == .ruler ? 4 : 0
        head.bounds = CGRect(x: 0, y: 0, width: 2, height: max(0, bounds.height - top))
        head.position = CGPoint(x: x, y: top)
        knob.position = CGPoint(x: x, y: 0)
        head.opacity = inView(x) ? 1 : 0
        knob.opacity = head.opacity
        head.isHidden = false
        guard animated, let from, from.length > 0,
              abs(from.time - target.time) > 1e-6 || abs(from.start - target.start) > 1e-6 || abs(from.length - target.length) > 1e-6
        else { return }
        // Its time, and the view's, sprung together (as SwiftUI did): where it's drawn at each moment; shown while it's
        // in view (on its way in or out of view, not hidden the whole way).
        var xs: [NSNumber] = [], alphas: [NSNumber] = []
        for p in Self.springTimes {
            let h = from.time + (target.time - from.time) * p
            let s = from.start + (target.start - from.start) * p, l = from.length + (target.length - from.length) * p
            let at = (h - s) / l * width
            xs.append(NSNumber(value: at))
            alphas.append(NSNumber(value: inView(at) ? 1 : 0))
        }
        for layer in [head, knob] {
            let move = Self.keyframes("position.x", xs), shown = Self.keyframes("opacity", alphas)
            // (Carried on: partway through already.)
            move.beginTime = layer.convertTime(began, from: nil)
            shown.beginTime = move.beginTime
            layer.add(move, forKey: "move")
            layer.add(shown, forKey: "shown")
        }
        headGliding = (from, target, began, carries)
    }

    // MARK: Drawn

    /// The drawing of the stretch `from` to `to` (of a view `length` long), `width` across: the ruler; or the lanes'
    /// part, its rows alone out of the whole lanes' drawing (every row at its full height: `TimelineLanes.spreadOut`).
    /// With `collected`, its words by the view's edges are put there, not drawn. Also how far down the whole lanes its
    /// rows begin.
    private func image(from: Double, to: Double, length: Double, width: Double,
                       collected: EdgeLabels?) -> (image: CGImage?, scale: CGFloat, top: Double) {
        guard let lanes else { return (nil, 1, 0) }
        var first = 0
        if part == .lanes {
            guard let row = block?.rows.first, let index = lanes.cameras.firstIndex(where: { $0.id == row.id }) else { return (nil, 1, 0) }
            first = index
        }
        var copy = lanes.spreadOut(only: first ..< first + (block?.rows.count ?? 0))
        copy.hidesHead = true
        copy.edgeLabels = collected
        copy.start = from
        copy.length = length
        let top = Double(first) * lanes.laneHeight, all = Double(lanes.cameras.count) * lanes.laneHeight
        let visible = Date(timeIntervalSinceReferenceDate: from) ... Date(timeIntervalSinceReferenceDate: to)
        let part = self.part
        let scheme: ColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        let canvas = Canvas { context, canvasSize in
            switch part {
            case .ruler: copy.drawRuler(context, size: canvasSize, visible: visible)
            case .lanes:
                // (At the present, as the `Canvas` was: what's going on now ends there; a kind being faded, as far as it's
                // got; drawn again with the clock while those move.)
                var context = context
                context.translateBy(x: 0, y: -top)
                copy.drawLanes(context, size: CGSize(width: canvasSize.width, height: all), visible: visible, now: copy.clockNow,
                               frame: Date())
            case .head: break
            }
        }
        .frame(width: width, height: bounds.height)
        .environment(\.colorScheme, scheme)
        // (Drawn apart from the window, it'd have the system's blue, not the app's accent.)
        .tint(TimelineLanes.accent)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = window?.backingScaleFactor ?? 2
        return (renderer.cgImage, renderer.scale, top)
    }

    /// The view's stretch at `start`, `length`, drawn as the `Canvas` drew it (its words in it, by its edges).
    private func drawFrame(start s: Double, length l: Double, given: Given) {
        guard bounds.width > 0 else { return }
        let made = image(from: s, to: s + l, length: l, width: bounds.width, collected: nil)
        content.contents = made.image
        content.contentsScale = made.scale
        content.transform = CATransform3DIdentity
        content.frame = bounds
        words.opacity = 0
        drawn = nil
        framed = s == start && l == length ? (s, l, bounds.size, given) : nil
    }

    /// The wide drawing, made once things are still (nothing moving with the clock, no move or zoom under way, the
    /// lanes' rows in their places).
    private func widenLater(after wait: Double = 0.3) {
        let id = UUID()
        widening = id
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self, self.widening == id, let lanes = self.lanes else { return }
            guard self.clock?.moving != true else { return self.widenLater() }
            guard self.drawn == nil, self.zoom == nil, !self.moves(lanes), !self.away,
                  self.content.animation(forKey: "move") == nil else { return }
            // (One surface's a frame: all the lanes' parts at once was more than a frame's work.)
            guard CACurrentMediaTime() - Self.widened > 0.03 else { return self.widenLater(after: 0.03) }
            Self.widened = CACurrentMediaTime()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.draw(given: self.given(lanes), size: self.bounds.size, keeping: nil)
            self.place(animated: false, from: (self.start, self.length))
            CATransaction.commit()
        }
    }

    /// The drawing made again: the view's stretch, and its length again either side (and, gliding, wherever the view
    /// was, so the glide's whole way is drawn).
    private func draw(given: Given, size: CGSize, keeping was: (start: Double, length: Double)?) {
        var from = start - length, to = start + 2 * length
        if let was, was.length == length {
            from = min(from, was.start - length / 4)
            to = max(to, was.start + was.length + length / 4)
        }
        // (No wider than a few views: a far jump is crossfaded, not slid, by the lanes' own transition.)
        from = max(from, start - 4 * length)
        to = min(to, start + 5 * length)
        let collected = EdgeLabels()
        let made = image(from: from, to: to, length: length, width: (to - from) / length * size.width, collected: collected)
        content.contents = made.image
        content.contentsScale = made.scale
        makeLabels(collected.list, top: made.top, scale: made.scale)
        words.opacity = 1
        framed = nil
        drawn = Drawn(from: from, to: to, length: length, size: size, given: given,
                      pixels: CGSize(width: made.image?.width ?? 0, height: made.image?.height ?? 0))
    }

    /// The words' layers, made for what was collected (each a small image of its word, on its plate if it has one):
    /// those among this surface's rows (which begin `top` down the whole lanes). And the lines' (a midnight's, through
    /// all its rows), under the words.
    private func makeLabels(_ list: [EdgeLabel], top: Double, scale: CGFloat) {
        for (_, layer, _) in labels { layer.removeFromSuperlayer() }
        labels = list.filter { $0.line && $0.box.height == 0 || $0.y >= top && $0.y < top + bounds.height }.map { label in
            let layer = CALayer()
            guard label.line else {
                let image = wordImage(label, scale: scale)
                layer.contents = image
                layer.contentsScale = scale
                layer.bounds = CGRect(x: 0, y: 0, width: CGFloat(image?.width ?? 0) / scale, height: CGFloat(image?.height ?? 0) / scale)
                words.addSublayer(layer)
                return (label, layer, top)
            }
            var label = label
            let height = label.box.height > 0 ? label.box.height : bounds.height
            if label.box.height == 0 { label.y = top + height / 2 }
            layer.contents = lineImage(scale: scale)
            layer.contentsGravity = .resize
            layer.bounds = CGRect(x: 0, y: 0, width: label.box.width, height: height)
            layer.zPosition = -1
            words.addSublayer(layer)
            return (label, layer, top)
        }
    }

    /// A line's colour, as the drawing strokes it (a midnight's), a few pixels of it to stretch: made once for each look
    /// (light or dark) and scale.
    private func lineImage(scale: CGFloat) -> CGImage? {
        let scheme: ColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        if let kept = Self.lineImages.first(where: { $0.scheme == scheme && $0.scale == scale }) { return kept.image }
        let view = Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .style(TimelineLanes.midnightLine))
        }
        .frame(width: 2, height: 2)
        .environment(\.colorScheme, scheme)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        Self.lineImages.append((scheme, scale, image))
        return image
    }

    /// A word's image: made once for each word, look (light or dark, the accent) and scale.
    private func wordImage(_ label: EdgeLabel, scale: CGFloat) -> CGImage? {
        let scheme: ColorScheme = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        let look = "\(scheme)\(TimelineLanes.accent)\(NSColor.controlAccentColor)"
        if let kept = Self.wordImages.first(where: { $0.text == label.text && $0.plate == label.plate && $0.look == look && $0.scale == scale }) {
            return kept.image
        }
        let view = Group {
            if label.plate {
                label.text.frame(width: label.box.width + 8, height: label.box.height + 2)
                    .background(.background.opacity(0.85), in: RoundedRectangle(cornerRadius: 4))
            } else {
                label.text.fixedSize()
            }
        }
        .environment(\.colorScheme, scheme)
        .tint(TimelineLanes.accent)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        // (A few words in all; those of looks left behind, the Mac's appearance or accent changed, are let go.)
        if Self.wordImages.count > 64 { Self.wordImages.removeAll() }
        Self.wordImages.append((label.text, label.plate, look, scale, image))
        return image
    }
}
