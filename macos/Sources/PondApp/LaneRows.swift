// The Timeline's lanes as the parts that come and go as one (docs/timeline-lanes.md): each Pond's heading, and its
// cameras' lanes. What happened is what moves. A Pond's lanes folded away go up into its heading, and come down out of
// it opened; what stays slides to its place as one piece, the panel's height with it. Another Pond shown with the
// rest comes as Live's tiles do: what's there moves to make its room first, then its heading fades in and its lanes
// come down out of it; no longer shown, its lanes go up into its heading, which fades, and then its room closes. One
// Pond's lanes for another's, nothing staying, is one set replaced by another: the first fades where it is and the
// next fades in where it will be, only the panel's edge moving to its new height. Nothing is ever drawn over anything
// else, or in two places: lanes go into their heading at its edge, and never show in less than their room. Each
// part's room, how far it's folded and how much it shows are numbers SwiftUI moves (`LaneMotions`), told where to go
// step by step (`LaneMoves`), and given to every part, to the rows' height and to the panel's from one place, so all
// of them read the same numbers each frame.
import Devices
import PondCore
import SwiftUI

/// The lanes' rows, in the parts that come and go as one: every Pond's, shown or not (those not shown have no room,
/// and are there to come back).
struct LaneRows: Equatable {
    /// A Pond's heading (another Pond's, with every Pond shown), or its cameras' lanes.
    struct Block: Identifiable, Equatable {
        let id: String
        /// Its Pond ("": this Mac's).
        let pond: String
        let rows: [Config.Camera]
        /// Among the rows listed (`TimelineView.lanes`): drawn, though it may have no room (a folded Pond's lanes, ready
        /// to open).
        let listed: Bool
        /// Has its room, and shows.
        let shown: Bool
        /// Its lanes are up in their heading: folded away; or their Pond's not shown, and comes and goes by its heading.
        let tucked: Bool

        /// A Pond's heading, not its lanes.
        var heading: Bool { id.hasPrefix("heading:") }
    }

    var blocks: [Block] = []
    /// How many rows are above each Pond's lanes with every Pond shown and open ("": this Mac's, none): where its
    /// stripes are drawn from, wherever its lanes are now (`TimelineLanes.drawLanes`).
    var homes: [String: Int] = [:]

    init() {}

    /// Every Pond's rows (this Mac's first: its `pond` nil), as they are with these `shown` and these `folded`.
    init(ponds: [(pond: String?, name: String, cameras: [Config.Camera])], shown: ShownPonds, folded: Set<String>) {
        // (Headings only with several Ponds shown: one shown alone has none, and nothing's folded then.)
        let all = shown == .all && ponds.contains { $0.pond != nil }
        var above = 0
        for group in ponds {
            if let pond = group.pond {
                let heading = Config.Camera(id: TimelineLanes.headingPrefix + pond, name: group.name, main: "", sub: "", username: "")
                blocks.append(Block(id: "heading:" + pond, pond: pond, rows: [heading], listed: all, shown: all, tucked: false))
                above += 1
            }
            homes[group.pond ?? ""] = above
            above += group.cameras.count
            guard !group.cameras.isEmpty else { continue }
            let listed = shown.includes(group.pond)
            // (Folded only under its heading: shown alone, a Pond has none to open it by. Not shown, its lanes are up
            // in its heading too: it goes and comes by it.)
            let tucked = group.pond.map { folded.contains($0) && shown != .pond($0) || !listed } ?? false
            blocks.append(Block(id: "lanes:" + (group.pond ?? ""), pond: group.pond ?? "", rows: group.cameras, listed: listed,
                                shown: listed && !tucked, tucked: tucked))
        }
    }

    /// What's wanted of each part (1 all, 0 none): how much it's to show, the room it's to have, how far it's to be
    /// folded away. And of them all: how many rows tall they're to be.
    struct Wanted: Equatable {
        var shows = LaneMotion()
        var rooms = LaneMotion()
        var tucks = LaneMotion()
        var tall = LaneMotion()
    }

    var wanted: Wanted {
        var wanted = Wanted()
        for block in blocks {
            if block.listed { wanted.shows[block.id] = 1 }
            if block.shown { wanted.rooms[block.id] = 1 }
            if block.tucked { wanted.tucks[block.id] = 1 }
        }
        wanted.tall[LaneMotions.rows] = Double(blocks.filter(\.shown).reduce(0) { $0 + $1.rows.count })
        return wanted
    }

    /// Where each part's rows begin, and how tall the rows are in all, with this much of its `room` made for each
    /// (lanes `lane` tall): one under another, each as far down as the room of those above it.
    func laidOut(_ room: LaneMotion, lane: Double) -> (tops: [String: Double], height: Double) {
        var tops: [String: Double] = [:]
        var y = 0.0
        for block in blocks {
            tops[block.id] = y
            // (Never less than none: a spring closing it runs a hair past.)
            y += lane * Double(block.rows.count) * max(0, room[block.id])
        }
        return (tops, y)
    }
}

/// A number for each part of the lanes, by its name (the room it has, or how much it shows): 1 all, 0 none; a part not
/// named has none. A vector, for SwiftUI to move: every number on one curve, and one taken over mid-move carried on
/// from where it is.
struct LaneMotion: VectorArithmetic {
    private var amounts: [String: Double] = [:]

    subscript(part: String) -> Double {
        get { amounts[part] ?? 0 }
        set { amounts[part] = newValue == 0 ? nil : newValue }
    }

    /// The parts with any.
    var parts: Set<String> { Set(amounts.keys) }

    static var zero: LaneMotion { LaneMotion() }

    static func + (a: LaneMotion, b: LaneMotion) -> LaneMotion { a.with(b, +) }
    static func - (a: LaneMotion, b: LaneMotion) -> LaneMotion { a.with(b, -) }

    mutating func scale(by factor: Double) { amounts = amounts.mapValues { $0 * factor } }

    var magnitudeSquared: Double { amounts.values.reduce(0) { $0 + $1 * $1 } }

    private func with(_ other: LaneMotion, _ combine: (Double, Double) -> Double) -> LaneMotion {
        var out = LaneMotion()
        for name in Set(amounts.keys).union(other.amounts.keys) {
            let amount = combine(amounts[name] ?? 0, other.amounts[name] ?? 0)
            if amount != 0 { out.amounts[name] = amount }
        }
        return out
    }
}

/// Where the lanes' parts are at a moment of a move. Four numbers a part, each moved in its own time (`LaneMoves`):
/// how much it shows as it goes (at once, quickly) and as it comes (once its room's made); the room it
/// has; and how far its lanes are folded away, up in their heading. And three for them all: how many rows tall the
/// panel's made for (the parts' rooms together, but for one set of lanes taking another's place: then the parts change
/// at once, unseen, and this goes smoothly from the one's height to the other's); and how many times all the rows have
/// faded out for another set, and how many times they've come back.
struct LaneMotions: Equatable {
    enum Clock: Hashable { case going, room, tuck, coming, tall, out, back }

    /// The name the one number of `tall`, of `out` and of `back` goes by.
    static let rows = "rows"

    var going = LaneMotion()
    var room = LaneMotion()
    var tuck = LaneMotion()
    var coming = LaneMotion()
    var tall = LaneMotion()
    var out = LaneMotion()
    var back = LaneMotion()

    init() {}

    /// At rest, as wanted.
    init(_ wanted: LaneRows.Wanted) {
        going = wanted.shows
        room = wanted.rooms
        tuck = wanted.tucks
        coming = wanted.shows
        tall = wanted.tall
    }

    subscript(clock: Clock) -> LaneMotion {
        get {
            switch clock {
            case .going: going
            case .room: room
            case .tuck: tuck
            case .coming: coming
            case .tall: tall
            case .out: out
            case .back: back
            }
        }
        set {
            switch clock {
            case .going: going = newValue
            case .room: room = newValue
            case .tuck: tuck = newValue
            case .coming: coming = newValue
            case .tall: tall = newValue
            case .out: out = newValue
            case .back: back = newValue
            }
        }
    }

    /// How far a part's lanes are up in their heading (0 down, in their place; 1 all the way).
    func tucked(_ part: String) -> Double { min(max(tuck[part], 0), 1) }

    /// How much of all the rows shows: all, but while one set of lanes takes another's place (faded out once more than
    /// they've come back).
    var all: Double { 1 - min(max(out[Self.rows] - back[Self.rows], 0), 1) }

    /// How much of a part shows: as far as it's come and not yet gone, and as all the rows do; fading into its heading
    /// over the last of its way up; and never, whatever a move taken over by another leaves the numbers saying, with
    /// less room than what's down of it needs (its room all but whole: from 94% of it, when nothing seen of it is cut
    /// off).
    func shows(_ part: String) -> Double {
        let ready = min(max((room[part] + tucked(part) - 0.94) / 0.06, 0), 1)
        let down = min(1, (1 - tucked(part)) / 0.3)
        return min(max(min(going[part], coming[part]), 0), ready * ready * (3 - 2 * ready), all) * down
    }
}

/// A move of the lanes' parts: the steps they're told it by, each in its turn, so what happened is what's seen, and
/// nothing's ever over anything else.
///  - A Pond's lanes folded away go up into its heading, their room closing a moment after them (what's below
///    following); opened, their room's begun a moment before they come down out of it.
///  - A Pond no longer shown goes first: its lanes up into its heading, which fades with the last of them; then the
///    room it had closes, what stays moving there as one piece.
///  - A Pond shown comes last, as Live's tiles do: what's there moves to make its room; then its heading fades in
///    where it belongs, and its lanes come down out of it.
///  - One set of lanes for another, nothing that's seen staying (one Pond's for another's), there's nothing to move:
///    all the rows fade, and come back as the next, where they'll be; and the panel's edge goes to its new height
///    meanwhile (coming down over where the first were, once they've gone; going up to make the next their room,
///    before they come).
/// A move begun while another's under way takes it over where it's got to: from what the parts have been told so far
/// (the steps it hadn't come to are left out) and what's still to be seen of them, each carrying on from where it's
/// drawn. So the steps are taken in their turns (`LaneRowsClock.take`), not put off inside the animations: a spring
/// put off isn't taken over by the next, but plays out under it.
enum LaneMoves {
    /// What's going fades for this long;
    static let fadeOut = 0.12
    /// then the room it had closes, or room's made for what's coming, what stays moving (and the panel's height with
    /// it) on the Timeline's own curve, as its view glides;
    static let spring = Animation.snappy(duration: 0.35)
    /// which has all but got there after this long, when what's coming begins to show,
    static let sprung = 0.2
    /// over this long.
    static let fadeIn = 0.18
    /// A Pond's lanes folded away set off up into its heading this long before their room closes after them; opened,
    /// they come down this long after it begins to be made: so they're seen to go into the heading, and to come out.
    static let lag = 0.08
    /// A Pond no longer shown: its lanes are this long on their way up into its heading when it begins to fade (the
    /// heading going last, with the last of them).
    static let lead = 0.1
    /// And, for the eye, it's still after this long: what's beside the lanes' panel, moved by its height (the kinds'
    /// chips), changes then.
    static let still = 0.3

    /// How a step's told: at once (unseen), as a fade out or in, or sprung.
    enum Pace { case atOnce, fadeOut, fadeIn, spring }

    /// One of a move's steps: a motion told where it's to go, so long after the move begins.
    struct Step: Equatable {
        var after: Double
        var clock: LaneMotions.Clock
        var to: LaneMotion
        var pace: Pace
    }

    /// The steps that take the parts where they're `wanted`, from what they've been `told` so far and where they're
    /// `drawn` (a move still under way: taken over): in their order, those that would change nothing left out.
    static func steps(to wanted: LaneRows.Wanted, told: LaneMotions, drawn: LaneMotions) -> [Step] {
        var steps: [Step]
        if told.room.parts.isDisjoint(with: wanted.rooms.parts) {
            // One set of lanes for another: the parts change the moment the first have gone, unseen.
            var times = told.out
            times[LaneMotions.rows] += 1
            let shorter = wanted.tall[LaneMotions.rows] < told.tall[LaneMotions.rows]
            let taller = wanted.tall[LaneMotions.rows] > told.tall[LaneMotions.rows]
            steps = [
                Step(after: 0, clock: .out, to: times, pace: .fadeOut),
                Step(after: shorter ? fadeOut : 0, clock: .tall, to: wanted.tall, pace: .spring),
                Step(after: fadeOut, clock: .going, to: wanted.shows, pace: .atOnce),
                Step(after: fadeOut, clock: .room, to: wanted.rooms, pace: .atOnce),
                Step(after: fadeOut, clock: .tuck, to: wanted.tucks, pace: .atOnce),
                Step(after: fadeOut, clock: .coming, to: wanted.shows, pace: .atOnce),
                // (More rows than the panel had room for come once it's made theirs, as anything coming does: before,
                // the first of them was cut off under the ruler.)
                Step(after: taller ? max(fadeOut, sprung) : fadeOut, clock: .back, to: times, pace: .fadeIn),
            ]
        } else {
            // What's there: what's come and not been sent away, and what's still to be seen of what has (a move
            // taken over as it went).
            let seen = drawn.going.parts.filter { drawn.shows($0) > 0.01 }
            let there = told.going.parts.intersection(told.coming.parts).union(seen)
            let going = there.subtracting(wanted.shows.parts), coming = wanted.shows.parts.subtracting(there)
            // Lanes seen to go up into their heading, and to come down out of it.
            let folds = !wanted.tucks.parts.subtracting(told.tuck.parts).isDisjoint(with: told.room.parts)
            let opening = told.tuck.parts.subtracting(wanted.tucks.parts).intersection(wanted.rooms.parts)
            // What's going fades: its lanes first on their way up into its heading, if that's how it goes.
            let fades = !going.isEmpty && folds && opening.isEmpty ? lead : 0
            let gone = going.isEmpty ? 0 : fades + fadeOut
            // What's coming, once its room's made.
            let comes = gone + sprung
            // Lanes up into their heading at once; down out of it a moment after their room's begun (unless there's
            // some of it still: they were on their way up), or, their Pond just shown, as its heading comes.
            let waits = opening.contains { drawn.room[$0] > 0 } ? 0 : lag
            let down = opening.isEmpty ? 0 : opening.isDisjoint(with: coming) ? gone + waits : comes + lag / 2
            // (What's coming hasn't come at all, whatever a move taken over left it told.)
            var away = told.coming
            for part in coming { away[part] = 0 }
            steps = [
                Step(after: 0, clock: .coming, to: away, pace: .atOnce),
                // (All the rows, if one set was going for another.)
                Step(after: 0, clock: .back, to: told.out, pace: .fadeIn),
                Step(after: fades, clock: .going, to: wanted.shows, pace: .fadeOut),
                // The rooms, once it's gone (lanes only folded away: a moment after they've set off).
                Step(after: gone + (folds && going.isEmpty ? lag : 0), clock: .room, to: wanted.rooms, pace: .spring),
                Step(after: gone + (folds && going.isEmpty ? lag : 0), clock: .tall, to: wanted.tall, pace: .spring),
                Step(after: comes, clock: .coming, to: wanted.shows, pace: .fadeIn),
                Step(after: down, clock: .tuck, to: wanted.tucks, pace: .spring),
            ]
            if fades > 0 {
                // (What's there and stays, sent away by a move taken over, comes back at once: not after the lead of
                // what's going now.)
                var kept = wanted.shows
                for part in going { kept[part] = told.going[part] }
                steps.append(Step(after: 0, clock: .going, to: kept, pace: .fadeOut))
            }
        }
        // (In their order: by when, then as they're listed here.)
        let ordered = steps.enumerated().sorted { ($0.element.after, $0.offset) < ($1.element.after, $1.offset) }
        var told = told
        return ordered.map(\.element).filter { step in
            defer { told[step.clock] = step.to }
            return told[step.clock] != step.to
        }
    }
}

extension EnvironmentValues {
    /// Where the lanes' parts are at this moment (`LaneMotionSource` moves it).
    @Entry var laneMotions = LaneMotions()
}

/// When the lanes' parts last moved (a frame of their going or coming, of their room's change, or of their folding):
/// their surfaces leave their wide drawings till they're still. And the steps of their move still to come, and when
/// their panel will have the height it gives it.
@MainActor
final class LaneRowsClock {
    private var last: [LaneMotions.Clock: LaneMotion] = [:]
    private var moved: CFTimeInterval = 0
    private var later: Task<Void, Never>?
    private var resized = ContinuousClock.now

    var moving: Bool { CACurrentMediaTime() - moved < 0.1 }

    func note(_ clock: LaneMotions.Clock, _ motion: LaneMotion) {
        // (As first given, nothing's moved.)
        if let was = last[clock], was != motion { moved = CACurrentMediaTime() }
        last[clock] = motion
    }

    /// Where the parts were last drawn: mid-move, where they've got to.
    var drawn: LaneMotions {
        var motions = LaneMotions()
        for (clock, motion) in last { motions[clock] = motion }
        return motions
    }

    /// Takes a move's steps in their turns: each so long `after` now (those after none, at once). Another move's
    /// taken this way, or `leave`, and the steps not yet come to are left out: it's taken over from where it had got.
    func take(_ steps: [(after: Double, step: () -> Void)]) {
        leave()
        for step in steps where step.after <= 0 { step.step() }
        let rest = steps.filter { $0.after > 0 }.sorted { $0.after < $1.after }
        guard !rest.isEmpty else { return }
        let began = ContinuousClock.now
        later = Task {
            var waited = 0.0
            for step in rest {
                // (Steps for the same moment are taken in the same turn: in the same frame.)
                if step.after > waited {
                    try? await Task.sleep(until: began + .seconds(step.after))
                    waited = step.after
                }
                guard !Task.isCancelled else { return }
                step.step()
            }
        }
    }

    func leave() {
        later?.cancel()
        later = nil
    }

    /// The lanes' panel is on its way to a new height: there, for the eye, `after` so long.
    func resizes(after time: Double) { resized = .now + .seconds(time) }

    /// Waits till the panel has the height it's on its way to (at once, if it's there): what's beside it, moved by
    /// its height, changes in a row that's still.
    func still() async {
        while ContinuousClock.now < resized, !Task.isCancelled { try? await Task.sleep(until: resized) }
    }
}

/// One of the lanes' motions (`LaneMotions`), moved by SwiftUI here, once, and given to everything under it at
/// each moment: every part, the rows' height and the panel's read the same numbers each frame. (Each moving its own, a
/// part just made began where it was going, on top of the rest still on their way.)
struct LaneMotionSource: ViewModifier, @MainActor Animatable {
    let clock: LaneMotions.Clock
    var motion: LaneMotion
    let moved: LaneRowsClock

    var animatableData: LaneMotion {
        get { motion }
        set { motion = newValue }
    }

    func body(content: Content) -> some View {
        moved.note(clock, motion)
        return content.transformEnvironment(\.laneMotions) { $0[clock] = motion }
    }
}

/// A part of the lanes (its names, and its lanes beside them) where it is at each moment of a move: its rows as far down
/// as the room of the parts above it, as far up in their heading as they're folded, showing as much as they've come, or
/// not yet gone.
struct LaneBlockPlace: ViewModifier {
    let rows: LaneRows
    let block: LaneRows.Block
    let lane: Double
    /// Moved there (the surface: its lanes are in the part, with its names); or put there at once (the `Canvas` draws
    /// its lanes at once, apart).
    let moves: Bool
    @Environment(\.laneMotions) private var moving

    func body(content: Content) -> some View {
        let motions = moves ? moving : LaneMotions(rows.wanted)
        let shows = motions.shows(block.id)
        let whole = lane * Double(block.rows.count), room = whole * max(0, motions.room[block.id])
        let tucked = motions.tucked(block.id)
        content
            // Folded away, its lanes go up into their heading: cut off at its edge (where their room begins). (And no
            // further down than their room, should that be less than what's down of them: a move taken over by another.)
            .offset(y: -whole * motions.tuck[block.id])
            .frame(height: max(0, min(room, whole * (1 - tucked))), alignment: .top)
            .clipped()
            .opacity(shows)
            .offset(y: rows.laidOut(motions.room, lane: lane).tops[block.id] ?? 0)
            // (Only in place, whole: on its way, or away, its buttons would be clicked where they aren't seen.)
            .allowsHitTesting(shows >= 1 && tucked <= 0 && room >= whole - 0.5)
            .accessibilityHidden(shows <= 0)
    }
}

/// As tall as the lanes' rows are at each moment of a move; and kept to the foot of the panel while that's made for
/// more rows than they have room for (one set of lanes taking another's place, with fewer): they're where they'll be at
/// once, and the panel's edge comes down to them. (Made for fewer rows, the panel cuts off the last of them: they're
/// never up under the ruler.) `over`: what's laid over the rows instead (the playhead's line), which reaches from the
/// ruler down to their foot, whatever room there is between.
struct LaneRowsHeight: ViewModifier {
    let rows: LaneRows
    let lane: Double
    let moves: Bool
    /// The panel's height for so many rows (`TimelineView.lanesHeight`).
    let panel: (_ rows: Double) -> Double
    var over = false
    @Environment(\.laneMotions) private var moving
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        let tall = rows.laidOut(moves ? moving.room : rows.wanted.rooms, lane: lane).height
        // (On whole pixels; and moved, not laid out, there: laid out a hair's breadth on, each frame of any move, the
        // rows were all drawn again.)
        let above = moves ? (max(0, panel(moving.tall[LaneMotions.rows]) - panel(tall / lane)) * scale).rounded() / scale : 0
        if over {
            content.padding(.bottom, -above)
        } else {
            content
                .frame(height: tall, alignment: .top)
                .offset(y: above)
        }
    }
}

/// The lanes' panel as tall as its rows need at each moment of a move (`TimelineView.lanesHeight`, for however many
/// rows it's made for just then: a part of one, mid-move).
struct LanesPanelHeight: ViewModifier {
    let height: (_ rows: Double) -> Double
    @Environment(\.laneMotions) private var moving

    func body(content: Content) -> some View {
        content.frame(height: height(moving.tall[LaneMotions.rows]))
    }
}
