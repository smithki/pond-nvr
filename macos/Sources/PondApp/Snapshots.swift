// For development and the docs: with POND_SNAPSHOTS=<folder> set, the app saves a picture of each view of
// the main window, of each page of the Settings window, and of a camera's settings panel, then quits. The app draws its own windows, so no
// screen-recording permission is needed (though translucent glass comes out flatter than on screen). With
// POND_SNAPSHOTS_ONLY=<names> as well (comma separated: "cameras-settings,events"), only the pictures whose names
// begin with one of them are taken, and the rest (their waits too) skipped: for checking one change quickly.
import AppKit
import QuartzCore
import PondCore
import SwiftUI

@MainActor
enum Snapshots {
    /// The pictures asked for (POND_SNAPSHOTS_ONLY), or nil for all.
    static let only: [String]? = ProcessInfo.processInfo.environment["POND_SNAPSHOTS_ONLY"]?
        .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

    /// Whether any of these pictures (or reports) is to be taken.
    static func wants(_ names: String...) -> Bool {
        guard let only else { return true }
        return names.contains { name in only.contains { name.hasPrefix($0) } }
    }

    static func take(into dir: String, model: AppModel) async {
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try? await Task.sleep(for: .seconds(1))
        // With --zones ID: just that camera's zone editor, in a window of its own.
        if let at = CommandLine.arguments.firstIndex(of: "--zones"), at + 1 < CommandLine.arguments.count,
           let camera = model.config?.cameras.first(where: { $0.id == CommandLine.arguments[at + 1] }) {
            let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = NSHostingView(rootView: ZoneEditorSheet(camera: camera, zones: .constant(camera.zones.isEmpty ? Self.sampleZones : camera.zones)).environment(model))
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(4))
            if let view = window.contentView { window.setContentSize(view.fittingSize) }
            try? await Task.sleep(for: .seconds(0.5))
            save(window, to: "\(dir)/zones.png")
            NSApp.terminate(nil)
            return
        }
        // With --add-camera: just Add Camera, once the cameras on the network are in.
        if model.addingCamera {
            try? await Task.sleep(for: .seconds(6))
            save(NSApp.windows.first { $0.isVisible && $0.sheetParent != nil }, to: "\(dir)/add-camera.png")
            NSApp.terminate(nil)
            return
        }
        // The timed checks: not napped (macOS slows an app whose window is hidden, its timers and the main queue
        // late; a check run behind other windows then timed its own naps, stalls of up to half a second with
        // nothing going on).
        let timing = wants("panels", "transitions", "live", "timeline", "timeline-loop", "tlponds", "evchips", "tlback", "tldays")
            ? ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled],
                                                    reason: "Timing the Events view's transitions")
            : nil
        defer { if let timing { ProcessInfo.processInfo.endActivity(timing) } }
        /// Changes made one after another, for watching (recorded) and timing: each written with when it was made (ms,
        /// on the clock a recording's frames are timed by) and the main thread's late answers in the 0.8 s after (or
        /// `over` so long: each over 8 ms, with how long after the change).
        @MainActor final class Changes {
            var report: String

            init(_ title: String) { report = title + "\n" }

            func change(_ name: String, then: Double = 1.6, over: Double = 0.8, _ action: () async -> Void) async {
                let at = CACurrentMediaTime()
                FrameTiming.shared.begin()
                await action()
                try? await Task.sleep(for: .seconds(over))
                let lates = FrameTiming.shared.end()
                // (Each answer is asked 4 ms after the last came: when each was asked, from how late those before were.)
                var asked = 0.0, stalls: [String] = []
                for late in lates {
                    if late > 0.008 { stalls.append(String(format: "%.0f ms at %.0f", late * 1000, asked * 1000)) }
                    asked += 0.004 + late
                }
                report += String(format: "%@ @%.0f: slowest %.0f ms, over 16 ms: %d (%d answers)%@\n", name, at * 1000,
                                 (lates.max() ?? 0) * 1000, lates.count { $0 > 0.016 }, lates.count,
                                 stalls.isEmpty ? "" : "; " + stalls.joined(separator: ", "))
                try? await Task.sleep(for: .seconds(max(0, then - over)))
            }
        }
        // Live's moves, timed (as `panels`: while things move, the half second after each, and after): cameras added
        // and taken off (one at a time; and two in quick succession, calmly), every camera at once, one grown to fill
        // the stage, one camera for another, one not on the stage arriving as the rest recede, the rail, the dock.
        // Each kind's frames written to live.txt.
        if wants("live") {
            model.mode = .live
            // (On screen, whole, at one size: recordings of it framed alike, run to run.)
            if let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            }
            try? await Task.sleep(for: .seconds(6))
            var moving: [String: [Double]] = [:], after: [String: [Double]] = [:]
            func timed(_ name: String, _ action: LiveDrive.Action, settle: Double = 0.9) async {
                FrameTiming.shared.begin()
                model.liveDrive = LiveDrive(action: action)
                try? await Task.sleep(for: .seconds(0.6))
                moving[name, default: []] += FrameTiming.shared.end()
                FrameTiming.shared.begin()
                try? await Task.sleep(for: .seconds(settle))
                after[name, default: []] += FrameTiming.shared.end()
            }
            let count = model.liveCameras.count
            for _ in 0 ..< 3 {
                await timed("show all", .showAll, settle: 1.4)
                await timed("remove one", .toggle(count - 1))
                await timed("add one", .toggle(count - 1))
                // Two in quick succession: calm.
                FrameTiming.shared.begin()
                model.liveDrive = LiveDrive(action: .toggle(count - 1))
                try? await Task.sleep(for: .seconds(0.2))
                model.liveDrive = LiveDrive(action: .toggle(count - 2))
                try? await Task.sleep(for: .seconds(0.6))
                moving["quick changes", default: []] += FrameTiming.shared.end()
                try? await Task.sleep(for: .seconds(1))
                await timed("show all", .showAll, settle: 1.4)
                await timed("focus (grow one)", .solo(0))
                await timed("dock open", .controls(true))
                await timed("dock close", .controls(false))
                await timed("swap (one for another)", .solo(1))
                await timed("show all", .showAll, settle: 1.4)
                await timed("remove one", .toggle(count - 1))
                await timed("crossfade (one not shown)", .solo(count - 1))
                await timed("show all", .showAll, settle: 1.4)
                await timed("rail hide", .rail(false))
                await timed("rail show", .rail(true))
            }
            func line(_ name: String, _ lates: [Double]) -> String {
                let ms = lates.map { $0 * 1000 }.sorted()
                return String(format: "%@: slowest %.0f ms, 95th %.0f ms, over 16 ms: %d, over 33 ms: %d (%d answers)\n", name,
                              ms.last ?? 0, ms.isEmpty ? 0 : ms[Int(Double(ms.count - 1) * 0.95)],
                              ms.count { $0 > 16 }, ms.count { $0 > 33 }, ms.count)
            }
            var report = "While moving (the 0.6 s after each), then after; \(count) cameras\n"
            for name in moving.keys.sorted() { report += line(name + ", moving", moving[name]!) }
            for name in after.keys.sorted() { report += line(name + ", after", after[name]!) }
            try? report.write(toFile: "\(dir)/live.txt", atomically: true, encoding: .utf8)
        }
        // The window resized through the Events view's size classes with a card open far down (wide, the rail and
        // the panel beside the cards; medium, the rail gone for the panel; narrow, the panel over the cards), for
        // watching (recorded) that nothing jumps: the cards kept where they are, crossfading where their rows change.
        // Live: a camera added, and another a moment later, before the first has arrived, moving it up a row (5 to 7
        // cameras, 2 columns to 3; 1 to 3), for watching (recorded) that it carries on from where it's drawn.
        if wants("quickadd"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .live
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            try? await Task.sleep(for: .seconds(5))
            func drive(_ action: LiveDrive.Action, wait: Double) async {
                model.liveDrive = LiveDrive(action: action)
                try? await Task.sleep(for: .seconds(wait))
            }
            for _ in 0 ..< 2 {
                await drive(.solo(0), wait: 1)
                for n in 1 ... 4 { await drive(.toggle(n), wait: 0.8) }
                await drive(.toggle(5), wait: 0.25)
                await drive(.toggle(6), wait: 1.5)
            }
            for _ in 0 ..< 2 {
                await drive(.solo(0), wait: 1.2)
                await drive(.toggle(1), wait: 0.25)
                await drive(.toggle(2), wait: 1.5)
            }
            try? "done".write(toFile: "\(dir)/quickadd.txt", atomically: true, encoding: .utf8)
        }
        // The Timeline, timed (as `live`): playing, a seek's glide, zooming, a two-finger pan, another day, another
        // camera, a kind of event hidden and shown; written to timeline.txt.
        if wants("timeline"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .timeline
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            try? await Task.sleep(for: .seconds(6))
            let timeline = model.timeline
            var moving: [String: [Double]] = [:]
            func timed(_ name: String, for seconds: Double = 0.6, _ action: () async -> Void) async {
                FrameTiming.shared.begin()
                await action()
                try? await Task.sleep(for: .seconds(seconds))
                moving[name, default: []] += FrameTiming.shared.end()
                try? await Task.sleep(for: .seconds(0.5))
            }
            let cameras = model.liveCameras.map(\.id)
            for round in 0 ..< 3 {
                if let at = timeline.playhead {
                    await timed("seek (glide)") { await timeline.seek(to: at.addingTimeInterval(round % 2 == 0 ? -1800 : 1800)) }
                }
                await timed("play", for: 3) { timeline.play() }
                timeline.pause()
                for zoom in [TimelineModel.Zoom.hour, .quarter, .sixHours, .day] {
                    await timed("zoom") { timeline.zoom = zoom }
                }
                await timed("pan (two fingers)", for: 0.1) {
                    for _ in 0 ..< 60 {
                        timeline.pan(by: -120)
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                }
                timeline.followPlayhead()
                try? await Task.sleep(for: .seconds(0.6))
                await timed("another day", for: 1) { await timeline.show(day: timeline.day.addingTimeInterval(-86400)) }
                await timed("back a day", for: 1) { await timeline.show(day: timeline.day.addingTimeInterval(86400)) }
                if cameras.count > 1 {
                    await timed("another camera", for: 1) { await timeline.select(camera: cameras[(round + 1) % cameras.count]) }
                }
                if let kind = timeline.dayKinds.first {
                    await timed("kind hidden") { withAnimation(.smooth(duration: 0.25)) { _ = timeline.shownKinds.remove(kind) } }
                    await timed("kind shown") { withAnimation(.smooth(duration: 0.25)) { _ = timeline.shownKinds.insert(kind) } }
                }
            }
            func line(_ name: String, _ lates: [Double]) -> String {
                let ms = lates.map { $0 * 1000 }.sorted()
                return String(format: "%@: slowest %.0f ms, 95th %.0f ms, over 16 ms: %d, over 33 ms: %d (%d answers)\n", name,
                              ms.last ?? 0, ms.isEmpty ? 0 : ms[Int(Double(ms.count - 1) * 0.95)],
                              ms.count { $0 > 16 }, ms.count { $0 > 33 }, ms.count)
            }
            var report = "Timeline, \(cameras.count) cameras; while moving\n"
            for name in moving.keys.sorted() { report += line(name, moving[name]!) }
            try? report.write(toFile: "\(dir)/timeline.txt", atomically: true, encoding: .utf8)
        }
        // The Timeline doing one thing over and over (POND_TIMELINE_LOOP: zoom or seek) for 20 s, for a profiler to see
        // that alone.
        if wants("timeline-loop"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .timeline
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            try? await Task.sleep(for: .seconds(6))
            let timeline = model.timeline
            let what = ProcessInfo.processInfo.environment["POND_TIMELINE_LOOP"] ?? "zoom"
            let end = Date().addingTimeInterval(20)
            var n = 0
            FrameTiming.shared.begin()
            while Date() < end {
                n += 1
                if what == "seek", let at = timeline.playhead {
                    await timeline.seek(to: at.addingTimeInterval(n % 2 == 0 ? -1800 : 1800))
                } else {
                    timeline.zoom = n % 2 == 0 ? .hour : .sixHours
                }
                try? await Task.sleep(for: .seconds(0.5))
            }
            let ms = FrameTiming.shared.end().map { $0 * 1000 }.sorted()
            let report = String(format: "%@: slowest %.0f ms, 95th %.0f ms, median %.0f ms, over 16 ms: %d, over 33 ms: %d (%d answers)\n", what,
                                ms.last ?? 0, ms.isEmpty ? 0 : ms[Int(Double(ms.count - 1) * 0.95)], ms.isEmpty ? 0 : ms[ms.count / 2],
                                ms.count { $0 > 16 }, ms.count { $0 > 33 }, ms.count)
            try? report.write(toFile: "\(dir)/timeline-loop.txt", atomically: true, encoding: .utf8)
        }
        // A camera made private for a moment and public again (a recording, a private stretch, a recording), then the
        // Timeline zoomed in on it at 15 minutes, for looking at where they meet (timeline-privacy.png).
        if wants("tlprivacy"), let window = mainWindow(), let camera = model.config?.cameras.first {
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            model.mode = .timeline
            await model.setPrivacy(camera.id, true)
            try? await Task.sleep(for: .seconds(40))
            await model.setPrivacy(camera.id, false)
            try? await Task.sleep(for: .seconds(20))
            await model.timeline.select(camera: camera.id)
            model.timeline.zoom = .quarter
            try? await Task.sleep(for: .seconds(4))
            try? "done".write(toFile: "\(dir)/tlprivacy.txt", atomically: true, encoding: .utf8)
            try? await Task.sleep(for: .seconds(6))
        }
        // Privacy switched off and on quickly (as when someone toggles it), then the Timeline at 1 hour on it, for looking
        // at how the short stretches are drawn (tlflicker.txt when it's ready).
        if wants("tlflicker"), let window = mainWindow(), let camera = model.config?.cameras.first {
            let visible = (window.screen ?? NSScreen.main)?.visibleFrame ?? .zero
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            model.mode = .timeline
            for (on, wait) in [(true, 20.0), (false, 1), (true, 1), (false, 1), (true, 1), (false, 13), (true, 20), (false, 6)] {
                await model.setPrivacy(camera.id, on)
                try? await Task.sleep(for: .seconds(wait))
            }
            await model.timeline.select(camera: camera.id)
            model.timeline.zoom = .hour
            try? await Task.sleep(for: .seconds(4))
            try? "done".write(toFile: "\(dir)/tlflicker.txt", atomically: true, encoding: .utf8)
            try? await Task.sleep(for: .seconds(6))
        }
        // The Timeline with several Ponds, timed (as `timeline`) and for watching (recorded): the other Pond's lanes folded
        // and opened, this Pond alone, all of them, the other alone, each to each; then changes made over ones still
        // moving, and a folded Pond hidden and shown. Written to tlponds.txt: each change with when it was made (ms, on
        // the clock a recording's frames are timed by), and the main thread's late answers in the 0.8 s after (each
        // over 8 ms, with how long after the change). POND_TIMELINE_ZOOM (day, 6h, hour, quarter) chooses how much of
        // the day shows: at an hour or less, on today, the lanes are drawn with the clock.
        if wants("tlponds"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .timeline
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            let timeline = model.timeline
            let zoomWas = timeline.zoom
            let zooms: [String: TimelineModel.Zoom] = ["day": .day, "6h": .sixHours, "hour": .hour, "quarter": .quarter]
            let zoom = ProcessInfo.processInfo.environment["POND_TIMELINE_ZOOM"].flatMap { zooms[$0] } ?? .day
            let other = model.remotePonds.first?.id ?? ""
            func fold(_ folded: Bool) { AppDefaults.store.set(folded ? other : "", forKey: "timelineFoldedPonds") }
            model.shownPonds = .all
            fold(false)
            try? await Task.sleep(for: .seconds(5))
            timeline.zoom = zoom
            try? await Task.sleep(for: .seconds(2))
            let log = Changes("Timeline's Ponds, \(zoom.title), \(model.liveCameras.count) cameras")
            func change(_ name: String, _ action: () async -> Void) async { await log.change(name, action) }
            func soon(_ action: () -> Void) async {
                try? await Task.sleep(for: .seconds(0.15))
                action()
            }
            await change("fold") { fold(true) }
            await change("unfold") { fold(false) }
            await change("all to this") { model.shownPonds = .this }
            await change("this to all") { model.shownPonds = .all }
            await change("all to other") { model.shownPonds = .pond(other) }
            await change("other to all") { model.shownPonds = .all }
            await change("all to this (2)") { model.shownPonds = .this }
            await change("this to other") { model.shownPonds = .pond(other) }
            await change("other to this") { model.shownPonds = .this }
            await change("this to all (2)") { model.shownPonds = .all }
            await change("fold, opened 0.15 s on") {
                fold(true)
                await soon { fold(false) }
            }
            await change("this, all 0.15 s on") {
                model.shownPonds = .this
                await soon { model.shownPonds = .all }
            }
            await change("other, this 0.15 s on") {
                model.shownPonds = .pond(other)
                await soon { model.shownPonds = .this }
            }
            await change("other, all 0.15 s on") {
                model.shownPonds = .pond(other)
                await soon { model.shownPonds = .all }
            }
            await change("fold (2)") { fold(true) }
            await change("folded, all to this") { model.shownPonds = .this }
            await change("folded, this to all") { model.shownPonds = .all }
            await change("folded, all to other") { model.shownPonds = .pond(other) }
            await change("folded, other to all") { model.shownPonds = .all }
            await change("unfold (2)") { fold(false) }
            timeline.zoom = zoomWas
            try? log.report.write(toFile: "\(dir)/tlponds.txt", atomically: true, encoding: .utf8)
        }
        // "Back to the playhead" (the button over the lanes once the playhead's panned out of view), live and
        // paused, near and far, from either side: watched for the playhead's line and knob keeping with the lanes and
        // ruler as they glide back. Changes written to tlback.txt.
        if wants("tlback"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .timeline
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            let timeline = model.timeline
            let zoomWas = timeline.zoom
            try? await Task.sleep(for: .seconds(5))
            let log = Changes("Back to the playhead, \(model.liveCameras.count) cameras")
            for zoom in [TimelineModel.Zoom.day, .hour] {
                timeline.zoom = zoom
                try? await Task.sleep(for: .seconds(1.5))
                for live in [true, false] {
                    if live { timeline.goLive() } else { timeline.pause() }
                    try? await Task.sleep(for: .seconds(1))
                    for (name, views) in [("near", -0.7), ("far", -8.0), ("ahead", 0.7)] {
                        // (Ahead of the playhead only while it's not live: live, there's nothing later to pan to.)
                        if live && views > 0 { continue }
                        timeline.pan(by: zoom.rawValue * views)
                        try? await Task.sleep(for: .seconds(1))
                        await log.change("\(zoom.title) \(live ? "live" : "paused") \(name)") {
                            withAnimation(.snappy(duration: 0.35)) { timeline.followPlayhead() }
                        }
                    }
                }
            }
            timeline.zoom = zoomWas
            try? log.report.write(toFile: "\(dir)/tlback.txt", atomically: true, encoding: .utf8)
        }
        // The Timeline on the day another Pond began recording, for watching (recorded) its heading's "Recording starts"
        // go and come with its lanes: folded away and opened, the Pond hidden and shown. Written to tlstart.txt: when it
        // began, and each change with when it was made (ms, as `tlponds`).
        if wants("tlstart"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .timeline
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            let timeline = model.timeline
            let other = model.remotePonds.first?.id ?? ""
            func fold(_ folded: Bool) { AppDefaults.store.set(folded ? other : "", forKey: "timelineFoldedPonds") }
            model.shownPonds = .all
            fold(false)
            try? await Task.sleep(for: .seconds(5))
            var report = "no start known for another Pond\n"
            if let began = timeline.cameraStarts.filter({ AppModel.pond(of: $0.key) == other }).values.min() {
                let day = timeline.day, zoom = timeline.zoom
                await timeline.show(day: Calendar.current.startOfDay(for: began))
                timeline.zoom = .day
                try? await Task.sleep(for: .seconds(2))
                let log = Changes("Another Pond's recording starts \(began.formatted(.iso8601))")
                await log.change("fold") { fold(true) }
                await log.change("unfold") { fold(false) }
                await log.change("all to this") { model.shownPonds = .this }
                await log.change("this to all") { model.shownPonds = .all }
                report = log.report
                timeline.zoom = zoom
                await timeline.show(day: day)
            }
            try? report.write(toFile: "\(dir)/tlstart.txt", atomically: true, encoding: .utf8)
        }
        // The Timeline's days, for watching (recorded) and timing: back a day and forward, two days back, back twice in
        // quick succession, and to today, at a day's zoom; then at an hour's, paused and playing; then from live, and
        // live again from the day before. Written to tldays.txt as `tlponds` writes its changes (each timed for two
        // seconds: a day shown from what was read already is read again a second after).
        if wants("tldays"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .timeline
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            let timeline = model.timeline
            let zoomWas = timeline.zoom
            model.shownPonds = .all
            try? await Task.sleep(for: .seconds(5))
            timeline.zoom = .day
            try? await Task.sleep(for: .seconds(2))
            let log = Changes("Timeline's days")
            func to(_ name: String, _ go: () async -> Void) async { await log.change(name, then: 2.4, over: 2.2, go) }
            func day(_ name: String, _ days: Int) async {
                await to(name) { await timeline.show(day: timeline.day.addingTimeInterval(Double(days) * 86400)) }
            }
            await day("back a day", -1)
            await day("forward a day", 1)
            await day("two days back", -2)
            await to("back twice, quickly") {
                Task { await timeline.show(day: timeline.day.addingTimeInterval(-86400)) }
                try? await Task.sleep(for: .milliseconds(70))
                await timeline.show(day: timeline.day.addingTimeInterval(-86400))
            }
            await to("today") { await timeline.show(day: Date()) }
            timeline.zoom = .hour
            try? await Task.sleep(for: .seconds(2))
            await day("back a day, 1 h", -1)
            timeline.play()
            try? await Task.sleep(for: .seconds(1.5))
            await to("today, 1 h, playing") { await timeline.show(day: Date()) }
            timeline.goLive()
            try? await Task.sleep(for: .seconds(2))
            await day("back a day, from live", -1)
            await to("live from yesterday") { timeline.goLive() }
            timeline.zoom = zoomWas
            try? log.report.write(toFile: "\(dir)/tldays.txt", atomically: true, encoding: .utf8)
        }
        // The Events page's chips, for watching (recorded) and timing: one camera's events alone and every camera's (a
        // kind's chip goes and comes), other Ponds shown and not, then what's new counted to 9, 10, 11, 10, 9 and none
        // (the New chip's count rolling to two digits, the chips after it following; and back down each time, a moment
        // later, as the grid shows them and they're seen). Written to evchips.txt as `tlponds` writes its changes.
        // Leaves every event seen.
        if wants("evchips"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .events
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1240, height: 780), display: true)
            model.shownPonds = .this
            model.eventsState.camera = nil
            try? await Task.sleep(for: .seconds(6))
            let log = Changes("Events' chips")
            for camera in (model.config?.cameras ?? []).prefix(3) {
                await log.change("\(camera.name) alone") { model.eventsState.camera = camera.id }
                await log.change("every camera after \(camera.name)") { model.eventsState.camera = nil }
            }
            let other = model.remotePonds.first?.id ?? ""
            await log.change("this to all") { model.shownPonds = .all }
            await log.change("all to other") { model.shownPonds = .pond(other) }
            await log.change("other to this") { model.shownPonds = .this }
            // What's new: all seen up to the one before the nth newest. (Once this Mac's events alone have been read
            // again.)
            try? await Task.sleep(for: .seconds(1.5))
            if let source = EventSource(config: model.config) {
                let recent = await Task.detached {
                    source.events(from: Date().addingTimeInterval(-3 * 86400), to: Date().addingTimeInterval(60))
                }.value.filter { $0.kind != .privacy && $0.quieted == nil }.sorted { $0.start > $1.start }
                for new in [9, 10, 11, 10, 9] where recent.count > new {
                    await log.change("\(new) new", then: 1.2) { model.seenEvents.sawAll(at: recent[new].start) }
                }
                await log.change("none new", then: 1.2) { model.seenEvents.sawAll() }
            }
            model.shownPonds = .all
            try? log.report.write(toFile: "\(dir)/evchips.txt", atomically: true, encoding: .utf8)
        }
        // Live's tiles found under the pointer as hover finds them (the frontmost view at each tile's middle is it), for
        // checking hover isn't lost to what's around them nor taken through what's over them.
        if wants("hovertest"), let window = mainWindow() {
            model.mode = .live
            try? await Task.sleep(for: .seconds(4))
            func tiles(_ view: NSView) -> [StageTileView] { (view as? StageTileView).map { [$0] } ?? view.subviews.flatMap(tiles) }
            var report = ""
            for tile in tiles(window.contentView?.superview ?? window.contentView!) {
                let middle = tile.convert(CGPoint(x: tile.bounds.midX, y: tile.bounds.midY), to: nil)
                let top = (window.contentView?.superview ?? window.contentView)?.hitTest(middle)
                let found = top.map { $0 === tile || $0.isDescendant(of: tile) } ?? false
                report += "\(tile.state.camera.name): \(found ? "found" : "not found (\(top.map { String(describing: type(of: $0)) } ?? "nil"))")\n"
            }
            try? report.write(toFile: "\(dir)/hovertest.txt", atomically: true, encoding: .utf8)
        }
        // Events with an event open, to Live and back, for watching (recorded) that the panel's there open at once, made.
        if wants("eventsback") {
            model.mode = .events
            try? await Task.sleep(for: .seconds(4))
            model.eventsDrive = EventsDrive(action: .open(3))
            try? await Task.sleep(for: .seconds(2))
            model.mode = .live
            try? await Task.sleep(for: .seconds(2))
            model.mode = .events
            try? await Task.sleep(for: .seconds(3))
            try? "done".write(toFile: "\(dir)/eventsback.txt", atomically: true, encoding: .utf8)
        }
        // Live just opened, then something asked for at once (a camera taken off 0.8 s in), for watching (recorded) that
        // what arrives by itself as it opens is drawn in place and the change asked for still animates.
        if wants("liveopen") {
            model.mode = .live
            try? await Task.sleep(for: .seconds(0.8))
            let count = model.liveCameras.count
            model.liveDrive = LiveDrive(action: .toggle(count - 1))
            try? await Task.sleep(for: .seconds(1.5))
            model.liveDrive = LiveDrive(action: .toggle(count - 1))
            try? await Task.sleep(for: .seconds(1.5))
            try? "done".write(toFile: "\(dir)/liveopen.txt", atomically: true, encoding: .utf8)
        }
        // Live's rail resized by its handle as a drag does (a step each frame, out and back), for watching (recorded) that
        // the rail and the tiles move together, the rail never under them.
        if wants("railresize"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .live
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1500, height: 780), display: true)
            try? await Task.sleep(for: .seconds(5))
            model.liveDrive = LiveDrive(action: .showAll)
            try? await Task.sleep(for: .seconds(2))
            func find(_ view: NSView) -> RailHandle? {
                if let handle = view as? RailHandle { return handle }
                for sub in view.subviews { if let found = find(sub) { return found } }
                return nil
            }
            if let handle = window.contentView.flatMap(find) {
                for target in [240.0, -240, 240, -240] {
                    handle.began()
                    for step in 0 ... 60 {
                        handle.moved(target * Double(step) / 60)
                        try? await Task.sleep(for: .milliseconds(16))
                    }
                    handle.ended()
                    try? await Task.sleep(for: .seconds(0.8))
                }
            }
            try? "done".write(toFile: "\(dir)/railresize.txt", atomically: true, encoding: .utf8)
        }
        // Live's dock with its adjustments moving to the sidebar and back (a wide window), for watching (recorded) that the
        // dock slides over with its column, not jumps.
        if wants("dockside"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .live
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1500, height: 780), display: true)
            try? await Task.sleep(for: .seconds(5))
            model.liveDrive = LiveDrive(action: .adjustments(false))
            model.liveDrive = LiveDrive(action: .solo(0))
            try? await Task.sleep(for: .seconds(1))
            model.liveDrive = LiveDrive(action: .controls(true))
            try? await Task.sleep(for: .seconds(2))
            for _ in 0 ..< 2 {
                model.liveDrive = LiveDrive(action: .adjustments(true))
                try? await Task.sleep(for: .seconds(1.5))
                model.liveDrive = LiveDrive(action: .adjustments(false))
                try? await Task.sleep(for: .seconds(1.5))
            }
            try? "done".write(toFile: "\(dir)/dockside.txt", atomically: true, encoding: .utf8)
        }
        // Live's tiles reflowing as the stage's size changes their columns (2 cameras: one column with the rail, two
        // without; and the window resized past that size), for watching (recorded) that they move, not snap.
        if wants("reflow"), let window = mainWindow(), let screen = window.screen ?? NSScreen.main {
            model.mode = .live
            let visible = screen.visibleFrame
            window.setFrame(NSRect(x: visible.minX + 40, y: visible.maxY - 40 - 780, width: 1500, height: 780), display: true)
            try? await Task.sleep(for: .seconds(5))
            model.liveDrive = LiveDrive(action: .solo(0))
            try? await Task.sleep(for: .seconds(1))
            model.liveDrive = LiveDrive(action: .toggle(1))
            try? await Task.sleep(for: .seconds(1.5))
            for _ in 0 ..< 2 {
                model.liveDrive = LiveDrive(action: .rail(false))
                try? await Task.sleep(for: .seconds(1.2))
                model.liveDrive = LiveDrive(action: .rail(true))
                try? await Task.sleep(for: .seconds(1.2))
            }
            let start = window.frame
            for width in [1800.0, 1300, 1800, 1500] {
                var frame = window.frame
                frame.size.width = width
                window.setFrame(frame, display: true, animate: true)
                try? await Task.sleep(for: .seconds(1.2))
            }
            window.setFrame(start, display: true, animate: false)
            try? "done".write(toFile: "\(dir)/reflow.txt", atomically: true, encoding: .utf8)
        }
        if wants("resizes"), let window = mainWindow() {
            model.mode = .events
            try? await Task.sleep(for: .seconds(5))
            // No card open first: across the rail's size (it goes, and comes back).
            let first = window.frame
            for width in [900.0, 700, 900] {
                var frame = window.frame
                frame.size.width = width
                window.setFrame(frame, display: true, animate: false)
                try? await Task.sleep(for: .seconds(1.2))
            }
            window.setFrame(first, display: true, animate: false)
            try? await Task.sleep(for: .seconds(1))
            model.eventsDrive = EventsDrive(action: .centre(400))
            try? await Task.sleep(for: .seconds(1.5))
            model.eventsDrive = EventsDrive(action: .open(400))
            try? await Task.sleep(for: .seconds(1.2))
            let start = window.frame
            for width in [1300.0, 1000, 820, 700, 820, 1000, 1300] {
                var frame = window.frame
                frame.size.width = width
                window.setFrame(frame, display: true, animate: false)
                try? await Task.sleep(for: .seconds(1.2))
            }
            window.setFrame(start, display: true, animate: false)
            try? "done".write(toFile: "\(dir)/resizes.txt", atomically: true, encoding: .utf8)
        }
        // The panel alone, opened and closed over and over (near the top, then far down), for `sample` to see what
        // its moves cost: little else going on, most of the main thread's busy time is theirs. Writes panels.txt.
        if wants("panels") {
            model.mode = .events
            try? await Task.sleep(for: .seconds(5))
            // Timed apart: while things move (the half second after each open or close), and after (what's made
            // once it's still: a stall then holds nothing up that's seen moving).
            var moving: [Double] = [], after: [Double] = []
            func timed(_ action: EventsDrive.Action) async {
                FrameTiming.shared.begin()
                model.eventsDrive = EventsDrive(action: action)
                try? await Task.sleep(for: .seconds(0.5))
                moving += FrameTiming.shared.end()
                FrameTiming.shared.begin()
                try? await Task.sleep(for: .seconds(0.7))
                after += FrameTiming.shared.end()
            }
            for round in 0 ..< 20 {
                let n = round % 2 == 0 ? 12 + round : 3000 + round * 100
                if round == 1 || round % 2 == 0 {
                    model.eventsDrive = EventsDrive(action: .centre(n))
                    try? await Task.sleep(for: .seconds(1.5))
                }
                await timed(.open(n))
                await timed(.close)
            }
            func line(_ name: String, _ lates: [Double]) -> String {
                let ms = lates.map { $0 * 1000 }.sorted()
                return String(format: "%@: slowest %.0f ms, 95th %.0f ms, over 16 ms: %d, over 33 ms: %d (%d answers)\n", name,
                              ms.last ?? 0, ms.isEmpty ? 0 : ms[Int(Double(ms.count - 1) * 0.95)],
                              ms.count { $0 > 16 }, ms.count { $0 > 33 }, ms.count)
            }
            let report = line("panel open and close, moving", moving) + line("panel open and close, after", after)
            try? report.write(toFile: "\(dir)/panels.txt", atomically: true, encoding: .utf8)
        }
        // The Events view's transitions, timed (run on a large library: POND_DEMO_EVENTS): each kind's slowest frame,
        // and how many missed one (16 ms at 60 Hz) or two, written to transitions.txt.
        if wants("transitions") {
            model.mode = .events
            try? await Task.sleep(for: .seconds(5))
            var timings: [String: [Double]] = [:]
            func measure(_ name: String, _ action: EventsDrive.Action, settle: Double = 1.4) async {
                FrameTiming.shared.begin()
                model.eventsDrive = EventsDrive(action: action)
                try? await Task.sleep(for: .seconds(settle))
                timings[name, default: []] += FrameTiming.shared.end()
            }
            for round in 0 ..< 3 {
                let deep = 3000 + round * 4000
                await measure("far jump", .centre(deep))
                await measure("panel open", .open(deep))
                for _ in 0 ..< 4 { await measure("arrow step", .step(later: false), settle: 1.0) }
                await measure("panel close (far)", .close, settle: 2.2)
                await measure("far jump", .centre(10 + round))
                await measure("panel open", .open(12 + round))
                await measure("panel close (near)", .close)
            }
            var report = "Slowest frame, frames over 16 ms and over 33 ms (main thread answers every 4 ms)\n"
            for (name, lates) in timings.sorted(by: { $0.key < $1.key }) {
                let ms = lates.map { $0 * 1000 }.sorted()
                let p95 = ms.isEmpty ? 0 : ms[Int(Double(ms.count - 1) * 0.95)]
                report += String(format: "%@: slowest %.0f ms, 95th %.0f ms, over 16 ms: %d, over 33 ms: %d (%d answers)\n",
                                 name, ms.last ?? 0, p95, ms.count { $0 > 16 }, ms.count { $0 > 33 }, ms.count)
            }
            try? report.write(toFile: "\(dir)/transitions.txt", atomically: true, encoding: .utf8)
        }
        for mode in Mode.allCases where wants(mode.rawValue) {
            model.mode = mode
            try? await Task.sleep(for: .seconds(2.5))
            save(mainWindow(), to: "\(dir)/\(mode.rawValue).png")
        }
        model.mode = .live
        // The Settings window, each kind of page: this Pond's settings, the recorder, every camera, the first camera's
        // doctor and settings, and another Pond's camera.
        for (page, name) in [(SettingsPage.general, "general"), (.storage, "storage"), (.remote, "remote"), (.advanced, "advanced")]
        where wants("settings-\(name)") {
            model.showSettings(page)
            try? await Task.sleep(for: .seconds(1.5))
            save(settingsWindow(), to: "\(dir)/settings-\(name).png")
        }
        // HomeKit, made up (the demo serves nothing to it): one camera in the Home app and recording to Secure Video,
        // one being watched, a doorbell that won't ring, one waiting to be added; the rest not in it.
        if wants("settings-homekit"), let cameras = model.config?.cameras, cameras.count >= 4 {
            var status = HomeKitStatus()
            var recording = HomeKitStatus.Recording()
            recording.on = true
            recording.chosen = true
            recording.lastClip = .init(at: Date().addingTimeInterval(-25 * 60), seconds: 18, bytes: 4_200_000)
            var first = HomeKitStatus.Camera(running: true, paired: true)
            first.recording = recording
            status.cameras[cameras[0].id] = first
            status.cameras[cameras[1].id] = HomeKitStatus.Camera(running: true, paired: true, viewers: 1)
            status.cameras[cameras[2].id] = HomeKitStatus.Camera(running: true, paired: true, doorbell: .unknownModel)
            status.cameras[cameras[3].id] = HomeKitStatus.Camera(running: true, paired: false,
                                                                 setup: .init(code: "123-45-678", uri: "X-HM://0023ISYWY1234"))
            model.pretendHomeKit(Set(cameras.prefix(4).map(\.id)), status: status)
            model.showSettings(.homeKit)
            try? await Task.sleep(for: .seconds(1.5))
            save(settingsWindow(), to: "\(dir)/settings-homekit.png")
        }
        if wants("cameras.png", "sidebar") {
            model.showSettings(.cameras)
            try? await Task.sleep(for: .seconds(2))
            if wants("cameras.png") { save(settingsWindow(), to: "\(dir)/cameras.png") }
        }
        // The sidebar as AppKit has it (SidebarBounds): its bounds, kept after changing pages, and held to as its
        // divider is moved past each end; and, closed, opened again.
        if wants("sidebar"), let view = settingsWindow()?.contentView?.superview, let split = firstSplitView(in: view),
           let item = sidebarItem(in: view) {
            let frame = settingsWindow()?.frame ?? .zero
            var report = "window \(Int(frame.width)) x \(Int(frame.height))"
            if let window = settingsWindow() {
                report += ", least \(Int(window.minSize.width)) x \(Int(window.minSize.height)), most width \(Int(window.maxSize.width))"
            }
            report += "\n"
            report += "canCollapse \(item.canCollapse) min \(item.minimumThickness) max \(item.maximumThickness)\n"
            for (position, name) in [(100.0, "dragged to 100"), (500.0, "dragged to 500"), (SettingsWindow.sidebarWidth.ideal, "back")] {
                split.setPosition(position, ofDividerAt: 0)
                try? await Task.sleep(for: .seconds(0.8))
                report += "\(name): \(Int(item.viewController.view.frame.width)) pt\n"
            }
            item.animator().isCollapsed = true
            try? await Task.sleep(for: .seconds(1.5))
            report += "closed, 1.5 s later: collapsed \(item.isCollapsed)\n"
            // Both layers' first rows at the same place (the Cameras layer's back button stands in its heading's).
            model.showSettings(.general)
            try? await Task.sleep(for: .seconds(1.5))
            let settingsTop = SidebarProbe.top["settings"]
            model.showSettings(.cameras)
            try? await Task.sleep(for: .seconds(1.5))
            let camerasTop = SidebarProbe.top["cameras"]
            // In to a camera, then back (⌘[): the first layer, at the page of it last shown.
            if let window = settingsWindow(), let first = model.config?.cameras.first {
                model.showSettings(.camera(first.id))
                try? await Task.sleep(for: .seconds(1.5))
                for type in [NSEvent.EventType.keyDown, .keyUp] {
                    if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: .command, timestamp: 0,
                                                    windowNumber: window.windowNumber, context: nil, characters: "[",
                                                    charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33) {
                        NSApp.postEvent(event, atStart: false)
                    }
                }
                try? await Task.sleep(for: .seconds(1.5))
                report += "back with ⌘[: first layer \(!SidebarProbe.camerasShown), at \(model.settingsPage)\n"
            }
            report += "first row: settings layer \(settingsTop.map { String(format: "%.1f", $0) } ?? "?"), cameras layer \(camerasTop.map { String(format: "%.1f", $0) } ?? "?")\n"
            try? report.write(toFile: "\(dir)/sidebar.txt", atomically: true, encoding: .utf8)
        }
        if wants("cameras-recorder.png") {
            model.showSettings(.recorder)
            try? await Task.sleep(for: .seconds(1.5))
            save(settingsWindow(), to: "\(dir)/cameras-recorder.png")
        }
        // How long pages take to lay out and draw as the window and the sidebar are resized: 20 steps of each, every
        // step laid out and drawn at once (as a live resize does, frame by frame); each step's time listed.
        if wants("resize-timing", "cameras-recorder-least", "log-", "scrolling"),
           let window = settingsWindow(), let root = window.contentView?.superview, let split = firstSplitView(in: root) {
            func step(_ change: () -> Void) -> Double {
                let start = CACurrentMediaTime()
                change()
                window.layoutIfNeeded()
                window.displayIfNeeded()
                return (CACurrentMediaTime() - start) * 1000
            }
            func words(_ times: [Double]) -> String {
                let sorted = times.sorted()
                return String(format: "median %.1f ms, slowest %.1f ms, all %.0f ms  [", sorted[sorted.count / 2], sorted.last ?? 0, times.reduce(0, +))
                    + times.map { String(format: "%.0f", $0) }.joined(separator: " ") + "]"
            }
            var report = ""
            var pages: [(SettingsPage, String)] = [(.general, "general"), (.recorder, "recorder")]
            if let first = model.config?.cameras.first { pages.insert((.camera(first.id), "doctor"), at: 1) }
            for (page, name) in pages {
                model.cameraTab = .doctor
                model.showSettings(page)
                try? await Task.sleep(for: .seconds(1.5))
                let frame = window.frame
                // From its least width to its most (wider is past what it can be made).
                let widths = (0..<20).map { SettingsWindow.least.width + (SettingsWindow.mostWidth - SettingsWindow.least.width) * Double($0) / 19 }
                let windowTimes = widths.map { width in step { window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: width, height: frame.height), display: false) } }
                window.setFrame(frame, display: true)
                try? await Task.sleep(for: .seconds(0.5))
                let positions = (0..<20).map { SettingsWindow.sidebarWidth.least + Double($0) * 6 }
                let sidebarTimes = positions.map { position in step { split.setPosition(position, ofDividerAt: 0) } }
                split.setPosition(SettingsWindow.sidebarWidth.ideal, ofDividerAt: 0)
                try? await Task.sleep(for: .seconds(0.5))
                report += "\(name) window: \(words(windowTimes))\n\(name) sidebar: \(words(sidebarTimes))\n"
            }
            model.showSettings(.recorder)
            try? report.write(toFile: "\(dir)/resize-timing.txt", atomically: true, encoding: .utf8)
            // A log card on a page (LogPage), at the window's least size: on the recorder's page and a camera's, the scroll views on the page (none with a scroll bar but the page's) and how far the page
            // scrolls; then the whole log, in its sheet.
            let frame = window.frame
            window.setFrame(NSRect(x: frame.minX, y: frame.maxY - window.minSize.height, width: window.minSize.width,
                                   height: window.minSize.height), display: true)
            try? await Task.sleep(for: .seconds(1.5))
            save(window, to: "\(dir)/cameras-recorder-least.png")
            var scrolling = "window \(Int(window.frame.width)) x \(Int(window.frame.height))\n"
            var logPages: [(SettingsPage, FullLog, String)] = [(.recorder, .recorder, "recorder")]
            // The camera with the most to show in What happened (its problems, as the card opens).
            if let busiest = model.config?.cameras.max(by: {
                IncidentList(incidents: model.doctor.incidents(of: $0.id), everything: false).shown.count
                    < IncidentList(incidents: model.doctor.incidents(of: $1.id), everything: false).shown.count
            }) { logPages.append((.camera(busiest.id), .camera(busiest.id), "doctor")) }
            for (page, full, name) in logPages {
                model.cameraTab = .doctor
                model.showSettings(page)
                try? await Task.sleep(for: .seconds(1.5))
                save(window, to: "\(dir)/log-\(name).png")
                scrolling += "\(name):\n"
                func scrolls(in view: NSView, depth: Int) {
                    if let scroll = view as? NSScrollView {
                        let f = scroll.convert(scroll.bounds, to: nil)
                        scrolling += String(repeating: "  ", count: depth) + "· \(type(of: scroll)) at \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width)) x \(Int(f.height)), scroll bar \(scroll.hasVerticalScroller)\n"
                    }
                    for sub in view.subviews { scrolls(in: sub, depth: depth + (view is NSScrollView ? 1 : 0)) }
                }
                if let root = window.contentView { scrolls(in: root, depth: 1) }
                // How far the page scrolls (at most a little: its card is the newest lines, not the whole log).
                if let page = window.contentView.flatMap({ first(NSScrollView.self, in: $0) }) {
                    let room = (page.documentView?.frame.height ?? 0) + page.contentView.contentInsets.bottom
                        - page.contentView.bounds.height + page.contentView.contentInsets.top
                    scrolling += "  the page scrolls \(max(0, Int(room))) pt\n"
                }
                model.fullLog = full
                try? await Task.sleep(for: .seconds(2))
                save(window.attachedSheet, to: "\(dir)/log-\(name)-all.png")
                model.fullLog = nil
                try? await Task.sleep(for: .seconds(1))
            }
            try? scrolling.write(toFile: "\(dir)/scrolling.txt", atomically: true, encoding: .utf8)
            model.showSettings(.recorder)
            window.setFrame(frame, display: true)
        }
        if let first = model.config?.cameras.first {
            if wants("cameras-doctor") {
                model.showCamera(first.id, tab: .doctor)
                try? await Task.sleep(for: .seconds(1.5))
                save(settingsWindow(), to: "\(dir)/cameras-doctor.png")
            }
            if wants("cameras-settings.png") {
                model.showCamera(first.id, tab: .settings)
                try? await Task.sleep(for: .seconds(1.5))
                save(settingsWindow(), to: "\(dir)/cameras-settings.png")
            }
        }
        // A private camera's page too (its toolbar's Private on).
        if wants("cameras-settings-private"), let shy = model.config?.cameras.first(where: { model.isPrivate($0.id) }) {
            model.showCamera(shy.id, tab: .settings)
            try? await Task.sleep(for: .seconds(1.5))
            save(settingsWindow(), to: "\(dir)/cameras-settings-private.png")
        }
        if wants("cameras-remote"), let remote = model.remotePonds.lazy.compactMap({ $0.cameras?.first }).first {
            model.showSettings(.camera(remote.id))
            try? await Task.sleep(for: .seconds(1.5))
            save(settingsWindow(), to: "\(dir)/cameras-remote.png")
        }
        // A camera's settings panel, over the main window.
        if wants("camera-panel"), let first = model.config?.cameras.first {
            mainWindow()?.makeKeyAndOrderFront(nil)
            model.editCameraSettings(first.id)
            try? await Task.sleep(for: .seconds(2))
            save(NSApp.windows.first { $0.isVisible && $0.sheetParent != nil }, to: "\(dir)/camera-panel.png")
            // Closed again: an open sheet keeps the app from quitting.
            model.cameraSettingsPanel = nil
            try? await Task.sleep(for: .seconds(1))
        }
        NSApp.terminate(nil)
    }

    /// For a camera without zones, to show what they look like.
    static let sampleZones = [
        Config.Zone(id: "path", name: "Path", points: [[0.25, 0.55], [0.6, 0.5], [0.75, 0.95], [0.2, 0.95]], categories: ["person", "package"]),
        Config.Zone(id: "street", name: "Street", points: [[0, 0.2], [1, 0.15], [1, 0.35], [0, 0.4]], kind: .ignore),
    ]

    static func mainWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.sheetParent == nil && $0.identifier?.rawValue.contains("main") == true }
            ?? NSApp.windows.first { $0.isVisible && $0.sheetParent == nil && $0.frame.width > 700 }
    }

    static func first<View: NSView>(_ kind: View.Type, in view: NSView) -> View? {
        if let found = view as? View { return found }
        for sub in view.subviews { if let found = first(kind, in: sub) { return found } }
        return nil
    }

    static func firstSplitView(in view: NSView) -> NSSplitView? {
        if let split = view as? NSSplitView { return split }
        for sub in view.subviews { if let split = firstSplitView(in: sub) { return split } }
        return nil
    }

    /// The first split view controller's first item under a view (the Settings window's sidebar).
    static func sidebarItem(in view: NSView) -> NSSplitViewItem? {
        if let split = view as? NSSplitView, let controller = split.delegate as? NSSplitViewController {
            return controller.splitViewItems.first
        }
        for sub in view.subviews { if let item = sidebarItem(in: sub) { return item } }
        return nil
    }

    /// The Settings window (not necessarily key: another app may be in front).
    static func settingsWindow() -> NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.sheetParent == nil && $0.identifier?.rawValue.contains(SettingsWindow.id) == true }
    }

    static func save(_ window: NSWindow?, to path: String) {
        guard let view = window?.contentView?.superview ?? window?.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
