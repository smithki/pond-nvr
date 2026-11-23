// The Timeline's lanes in the parts that come and go as one (LaneRows): which there are for the Ponds shown and
// folded, where they're laid out for the room each has, how much of each shows through a move, and the steps each
// move's told by (LaneMoves).
import Foundation
import PondCore
import SwiftUI
import Testing
@testable import PondApp

@MainActor
@Suite struct LaneRowsTests {
    func camera(_ id: String) -> Config.Camera { Config.Camera(id: id, name: id, main: "", sub: "", username: "") }

    var ponds: [(pond: String?, name: String, cameras: [Config.Camera])] {
        [(nil, "Home", ["a", "b", "c"].map(camera)), ("lake", "Lake House", ["x@lake", "y@lake"].map(camera))]
    }

    @Test func everyPondsPartsAreThereShownOrNot() {
        let all = LaneRows(ponds: ponds, shown: .all, folded: [])
        #expect(all.blocks.map(\.id) == ["lanes:", "heading:lake", "lanes:lake"])
        #expect(all.blocks.allSatisfy { $0.listed && $0.shown && !$0.tucked })
        // This Mac's alone: the other Pond's parts kept, with no room, to come back.
        let this = LaneRows(ponds: ponds, shown: .this, folded: [])
        #expect(this.blocks.map(\.id) == all.blocks.map(\.id))
        #expect(this.blocks.map(\.shown) == [true, false, false])
        #expect(this.blocks.map(\.listed) == [true, false, false])
        // (Its lanes up in its heading, to come down out of it.)
        #expect(this.blocks.map(\.tucked) == [false, false, true])
        #expect(this.blocks.map(\.pond) == ["", "lake", "lake"])
        #expect(this.blocks.map(\.heading) == [false, true, false])
        // The other alone: no heading, and not folded (it would have nothing to open it by).
        let other = LaneRows(ponds: ponds, shown: .pond("lake"), folded: ["lake"])
        #expect(other.blocks.map(\.shown) == [false, false, true])
        #expect(other.blocks.map(\.tucked) == [false, false, false])
    }

    @Test func onePondAloneHasNoHeadings() {
        let rows = LaneRows(ponds: [ponds[0]], shown: .all, folded: [])
        #expect(rows.blocks.map(\.id) == ["lanes:"])
        #expect(rows.homes == ["": 0])
    }

    @Test func aFoldedPondsLanesAreListedWithNoRoom() {
        let rows = LaneRows(ponds: ponds, shown: .all, folded: ["lake"])
        let lanes = rows.blocks[2]
        #expect(lanes.listed && !lanes.shown && lanes.tucked)
        let wanted = rows.wanted
        #expect(wanted.shows["lanes:lake"] == 1 && wanted.rooms["lanes:lake"] == 0 && wanted.tucks["lanes:lake"] == 1)
        // Its heading stays, with its room.
        #expect(wanted.rooms["heading:lake"] == 1)
        // Not shown, it stays folded: it comes back as it left.
        #expect(LaneRows(ponds: ponds, shown: .this, folded: ["lake"]).blocks[2].tucked)
    }

    @Test func laidOutByTheRoomEachHas() {
        let rows = LaneRows(ponds: ponds, shown: .all, folded: [])
        let whole = rows.laidOut(rows.wanted.rooms, lane: 32)
        #expect(whole.tops == ["lanes:": 0, "heading:lake": 96, "lanes:lake": 128])
        #expect(whole.height == 192)
        // Partway through a move: what's below is as far down as the room of what's above it.
        var room = rows.wanted.rooms
        room["lanes:"] = 0.5
        #expect(rows.laidOut(room, lane: 32).tops["heading:lake"] == 48)
        #expect(rows.laidOut(room, lane: 32).height == 144)
        // (A spring closing a part's room runs a hair past: never less than none.)
        room["lanes:"] = -0.01
        #expect(rows.laidOut(room, lane: 32).tops["heading:lake"] == 0)
    }

    @Test func homesAreWhereEachPondsLanesAreWithEveryPondShown() {
        #expect(LaneRows(ponds: ponds, shown: .this, folded: ["lake"]).homes == ["": 0, "lake": 4])
    }

    @Test func aPartShowsOnlyAsFarAsEverythingSays() {
        var moving = LaneMotions()
        (moving.going["p"], moving.coming["p"], moving.room["p"]) = (1, 1, 1)
        #expect(moving.shows("p") == 1)
        // Going: as far as it's gone.
        moving.going["p"] = 0.25
        #expect(moving.shows("p") == 0.25)
        // Coming: not before its room's all but whole.
        (moving.going["p"], moving.room["p"]) = (1, 0.9)
        #expect(moving.shows("p") == 0)
        // Folded away, it's up in its heading: there to be seen halfway up, with half its room; gone all the way up.
        (moving.room["p"], moving.tuck["p"]) = (0.5, 0.5)
        #expect(moving.shows("p") == 1)
        (moving.room["p"], moving.tuck["p"]) = (0, 1)
        #expect(moving.shows("p") == 0)
        // (And with less room than what's down of it needs, a move taken over by another: not shown.)
        (moving.room["p"], moving.tuck["p"]) = (0.2, 0.5)
        #expect(moving.shows("p") == 0)
    }

    @Test func allTheRowsFadeForAnotherSet() {
        var moving = LaneMotions()
        (moving.going["p"], moving.coming["p"], moving.room["p"]) = (1, 1, 1)
        // Faded out once more than they've come back: gone; halfway back, half.
        (moving.out[LaneMotions.rows], moving.back[LaneMotions.rows]) = (3, 2)
        #expect(moving.all == 0 && moving.shows("p") == 0)
        moving.back[LaneMotions.rows] = 2.5
        #expect(moving.shows("p") == 0.5)
        moving.back[LaneMotions.rows] = 3
        #expect(moving.shows("p") == 1)
        // (Twice over, one set after another before the first came back: no more than gone.)
        (moving.out[LaneMotions.rows], moving.back[LaneMotions.rows]) = (5, 3.5)
        #expect(moving.all == 0)
    }

    func wanted(_ shown: ShownPonds, folded: Set<String> = []) -> LaneRows.Wanted {
        LaneRows(ponds: ponds, shown: shown, folded: folded).wanted
    }

    /// A move's steps from rest, as words: which motion, how, and how many ms after it begins.
    func steps(from: LaneRows.Wanted, to: LaneRows.Wanted) -> [String] {
        said(LaneMoves.steps(to: to, told: LaneMotions(from), drawn: LaneMotions(from)))
    }

    func said(_ steps: [LaneMoves.Step]) -> [String] {
        steps.map { "\($0.clock) \($0.pace) \(Int(($0.after * 1000).rounded()))" }
    }

    @Test func foldedLanesGoUpBeforeTheirRoomClosesAndComeDownAfterItsBegun() {
        #expect(steps(from: wanted(.all), to: wanted(.all, folded: ["lake"])) == ["tuck spring 0", "room spring 80", "tall spring 80"])
        #expect(steps(from: wanted(.all, folded: ["lake"]), to: wanted(.all)) == ["room spring 0", "tall spring 0", "tuck spring 80"])
        #expect(steps(from: wanted(.all), to: wanted(.all)).isEmpty)
    }

    @Test func aPondGoesByItsHeadingBeforeTheRestMovesAndComesAfter() {
        // Its lanes up, its heading fading with the last of them, then the room.
        #expect(steps(from: wanted(.all), to: wanted(.this))
            == ["tuck spring 0", "going fadeOut 100", "room spring 220", "tall spring 220", "coming fadeIn 420"])
        // The room first, then its heading, and its lanes down out of it.
        #expect(steps(from: wanted(.this), to: wanted(.all))
            == ["going fadeOut 0", "room spring 0", "tall spring 0", "coming fadeIn 200", "tuck spring 240"])
        // Folded, only its heading goes and comes.
        #expect(steps(from: wanted(.all, folded: ["lake"]), to: wanted(.this, folded: ["lake"]))
            == ["going fadeOut 0", "room spring 120", "tall spring 120", "coming fadeIn 320"])
        // This Mac's lanes have no heading to go by: they fade, with the other's heading, and the other's lanes stay.
        #expect(steps(from: wanted(.all), to: wanted(.pond("lake")))
            == ["going fadeOut 0", "room spring 120", "tall spring 120", "coming fadeIn 320"])
    }

    @Test func oneSetOfLanesForAnotherChangesUnseen() {
        // Fewer rows: the panel's edge comes down once the first have gone, to the next, there already.
        let swap = ["going atOnce 120", "room atOnce 120", "tuck atOnce 120", "coming atOnce 120"]
        #expect(steps(from: wanted(.this), to: wanted(.pond("lake"))) == ["out fadeOut 0", "tall spring 120"] + swap + ["back fadeIn 120"])
        // More: the panel's edge goes up at once, and the next come when it's made their room (not cut off under the
        // ruler meanwhile).
        #expect(steps(from: wanted(.pond("lake")), to: wanted(.this)) == ["out fadeOut 0", "tall spring 0"] + swap + ["back fadeIn 200"])
        // A folded Pond shown alone: its heading and this Mac's lanes for its own, nothing seen staying.
        #expect(steps(from: wanted(.all, folded: ["lake"]), to: wanted(.pond("lake"), folded: ["lake"]))
            == ["out fadeOut 0", "tall spring 120"] + swap + ["back fadeIn 120"])
    }

    @Test func aMoveTakenOverCarriesOnFromWhereItsDrawn() {
        // Folded, and opened again with its lanes on their way up: they turn round at once, their room still there.
        var drawn = LaneMotions(wanted(.all))
        (drawn.tuck["lanes:lake"], drawn.room["lanes:lake"]) = (0.8, 0.6)
        #expect(said(LaneMoves.steps(to: wanted(.all), told: LaneMotions(wanted(.all, folded: ["lake"])), drawn: drawn))
            == ["room spring 0", "tall spring 0", "tuck spring 0"])
        // A Pond sent away, and wanted back while it's still to be seen: back at once, its room never closed.
        var told = LaneMotions(wanted(.all))
        (told.tuck, told.going) = (wanted(.this).tucks, wanted(.this).shows)
        drawn = LaneMotions(wanted(.all))
        (drawn.going["heading:lake"], drawn.going["lanes:lake"], drawn.tuck["lanes:lake"]) = (0.5, 0.5, 0.7)
        #expect(said(LaneMoves.steps(to: wanted(.all), told: told, drawn: drawn)) == ["going fadeOut 0", "tuck spring 0"])
        // Wanted back once it's gone: it comes as it would have, after the room that had begun to close.
        told.room = wanted(.this).rooms
        told.tall = wanted(.this).tall
        (drawn.going, drawn.tuck) = (told.going, told.tuck)
        drawn.room["lanes:lake"] = 0.4
        #expect(said(LaneMoves.steps(to: wanted(.all), told: told, drawn: drawn))
            == ["coming atOnce 0", "going fadeOut 0", "room spring 0", "tall spring 0", "coming fadeIn 200", "tuck spring 240"])
        // One set fading for another, and every Pond wanted before they changed: the rows come back, and the rest comes.
        told = LaneMotions(wanted(.this))
        told.out[LaneMotions.rows] = 1
        drawn = LaneMotions(wanted(.this))
        drawn.out[LaneMotions.rows] = 0.5
        #expect(said(LaneMoves.steps(to: wanted(.all), told: told, drawn: drawn))
            == ["back fadeIn 0", "going fadeOut 0", "room spring 0", "tall spring 0", "coming fadeIn 200", "tuck spring 240"])
    }

    @Test func aMovesStepsAreTakenInTheirTurnsAndLeftOutOnceTakenOver() async throws {
        final class Taken { var steps: [String] = [] }
        let clock = LaneRowsClock(), taken = Taken()
        clock.take([(0.05, { taken.steps.append("later") }), (0, { taken.steps.append("at once") })])
        #expect(taken.steps == ["at once"])
        try await Task.sleep(for: .seconds(0.2))
        #expect(taken.steps == ["at once", "later"])
        clock.take([(0.05, { taken.steps.append("left out") })])
        clock.take([(0, { taken.steps.append("next") })])
        try await Task.sleep(for: .seconds(0.2))
        #expect(taken.steps == ["at once", "later", "next"])
    }

    @Test func whatsBesideThePanelWaitsForItsHeight() async throws {
        let clock = LaneRowsClock()
        let began = ContinuousClock.now
        await clock.still()
        #expect(ContinuousClock.now - began < .seconds(0.05))
        clock.resizes(after: 0.1)
        await clock.still()
        #expect(ContinuousClock.now - began >= .seconds(0.1))
    }

    @Test func aMidnightsLineIsThereOnceInsideTheView() {
        let midnight = Date(timeIntervalSinceReferenceDate: 86400)
        let line = EdgeLabel(text: Text(verbatim: ""), plate: false, box: CGSize(width: 1.5, height: 0), y: 0, rule: .within(midnight), line: true)
        // Not at the view's very start (half of it showed, a sliver down the lanes' edge); from just inside it, to its end.
        #expect(!line.place(start: 86400, length: 86400, width: 1000).shown)
        #expect(line.place(start: 86400 - 60, length: 86400, width: 1000).shown)
        #expect(line.place(start: 0, length: 86400, width: 1000).shown)
        #expect(line.place(start: 0, length: 86400, width: 1000).x == 1000)
        #expect(!line.place(start: 86400 + 60, length: 86400, width: 1000).shown)
    }

    @Test func thePartsAreDrawnWhereTheirMotionsWereLastGiven() {
        let clock = LaneRowsClock()
        var room = LaneMotion()
        room["p"] = 0.4
        clock.note(.room, room)
        #expect(clock.drawn.room == room && clock.drawn.tuck == .zero)
    }

    @Test func motionsAddAndScaleAsVectors() {
        var a = LaneMotion(), b = LaneMotion()
        a["x"] = 1
        b["y"] = 0.5
        var sum = a + b
        #expect(sum["x"] == 1 && sum["y"] == 0.5)
        sum.scale(by: 2)
        #expect(sum["y"] == 1 && sum["x"] == 2)
        #expect(a - a == .zero)
        #expect((a - b)["y"] == -0.5)
        #expect(a.parts == ["x"])
        #expect(sum.magnitudeSquared == 5)
    }
}
