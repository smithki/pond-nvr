import Foundation
import Testing
@testable import PondApp

/// Another day (`TimelineModel.show(day:)`): the lanes are out of sight till it's there.
@MainActor
@Suite struct TimelineDayTests {
    func timeline() -> TimelineModel {
        let t = TimelineModel()
        t.camera = "porch"
        return t
    }

    /// Midnight, so many days back.
    func day(_ back: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: -back, to: Calendar.current.startOfDay(for: Date()))!
    }

    @Test func theLanesAreOutTillTheDayIsThere() async {
        let t = timeline()
        var went = false
        await t.show(day: day(3)) {
            went = true
            #expect(t.changingDay)
            #expect(t.day == day(3))
        }
        #expect(went)
        #expect(!t.changingDay)
    }

    @Test func gettingThereIsNoJump() async {
        let t = timeline()
        await t.load(base: "", cameras: ["porch"])
        await t.seek(to: Date().addingTimeInterval(-60))
        let jumps = t.jumps
        await t.show(day: day(3)) { await t.seek(to: day(3).addingTimeInterval(3600)) }
        #expect(t.jumps == jumps)
        #expect(t.playhead == day(3).addingTimeInterval(3600))
        // (As far, by itself, is one.)
        await t.seek(to: day(5))
        #expect(t.jumps == jumps + 1)
    }

    @Test func aDayAskedForOnTheWayTakesOver() async {
        let t = timeline()
        await t.show(day: day(3)) { await t.show(day: day(5)) }
        #expect(t.day == day(5))
        #expect(!t.changingDay)
    }

    @Test func theDayShownAlreadyIsNoChange() async {
        let t = timeline()
        var went = false
        await t.show(day: Date()) {
            went = true
            #expect(!t.changingDay)
        }
        #expect(went)
    }

    @Test func liveFromAnotherDayIsADaysChange() async {
        let t = timeline()
        await t.load(base: "", cameras: ["porch"])
        await t.show(day: day(3))
        t.goLive()
        // (On its way: not live yet, the lanes out.)
        #expect(!t.isLive)
        for _ in 0 ..< 300 where !t.isLive || t.changingDay { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(t.isLive)
        #expect(t.day == day(0))
        #expect(!t.changingDay)
    }

    @Test func aDayReadAlreadyIsShownFromThat() async throws {
        let root = NSTemporaryDirectory() + "pond-day-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: root) }
        // Recorded the day before yesterday, at ten.
        let recorded = day(2).addingTimeInterval(10 * 3600)
        _ = try LiveEdgeTests.write(root, recorded, partial: false, modified: recorded.addingTimeInterval(60))
        let t = timeline()
        // (From midnight: the two days before it are read with today.)
        await t.seek(to: day(0))
        await t.load(base: root, cameras: ["porch"])
        let read = try #require(t.loaded)
        #expect(read.lowerBound == day(2))
        await t.show(day: day(2))
        // At its recording, and nothing read for it first (it's read again later).
        #expect(t.playhead.map { Calendar.current.startOfDay(for: $0) } == day(2))
        #expect(t.loaded == read)
    }
}
