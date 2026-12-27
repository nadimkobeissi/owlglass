// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import CoreGraphics
import EventKit
import Foundation
import Testing

@Suite("Dashboard system activity")
struct SystemActivityTests {
    private let baseline = CPUTicks(user: 400, system: 50, idle: 20, nice: 10)

    @Test func cpuUsesOnlyTheIntervalAndIncludesNiceTime() {
        let next = CPUTicks(user: 410, system: 55, idle: 100, nice: 15)
        #expect(next.usage(since: baseline) == 20)
        #expect(CPUTicks(user: 401, system: 50, idle: 22, nice: 10).usage(since: baseline) == 33)
        #expect(CPUTicks(user: 402, system: 50, idle: 21, nice: 10).usage(since: baseline) == 67)
    }

    @Test func idleBusyAndMissingTicks() {
        #expect(CPUTicks(user: 400, system: 50, idle: 120, nice: 10).usage(since: baseline) == 0)
        #expect(CPUTicks(user: 420, system: 80, idle: 20, nice: 10).usage(since: baseline) == 100)
        #expect(baseline.usage(since: baseline) == nil)
    }

    @Test func countersWrapIndependently() {
        let previous = CPUTicks(user: .max - 1, system: 10, idle: .max - 4, nice: 0)
        let current = CPUTicks(user: 1, system: 11, idle: 1, nice: 0)
        #expect(current.usage(since: previous) == 40)
    }

    @Test func pressureMatchesDispatchLevels() {
        typealias Pressure = SystemActivity.Pressure
        #expect(Pressure(rawValue: UInt32(DispatchSource.MemoryPressureEvent.normal.rawValue)) == .normal)
        #expect(Pressure(rawValue: UInt32(DispatchSource.MemoryPressureEvent.warning.rawValue)) == .warning)
        #expect(Pressure(rawValue: UInt32(DispatchSource.MemoryPressureEvent.critical.rawValue)) == .critical)
        #expect(Pressure(rawValue: 0) == nil)
        #expect(Pressure(rawValue: 3) == nil)
    }

    @Test @MainActor func cancellingAfterTheBaselineStopsSampling() async {
        let (readings, continuation) = AsyncStream<SystemActivity>.makeStream()
        let sampler = Task {
            await SystemActivity.monitor { continuation.yield($0) }
            continuation.finish()
        }
        var received = 0
        for await reading in readings {
            sampler.cancel()
            received += 1
            #expect(reading.cpuPercent == nil)
        }
        #expect(received == 1)
    }
}

@Suite("Dashboard agenda")
struct AgendaTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Paris")!
        c.firstWeekday = 2
        return c
    }

    private func day(_ day: Int, month: Int = 3) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day))!
    }

    private func appointment(
        _ id: String, from start: Date, to end: Date, allDay: Bool = false,
        source: EventCalendar = EventCalendar(id: "home", name: "Home", color: nil), url: URL? = nil
    ) -> Appointment {
        Appointment(
            identifier: id, source: source, title: id, location: nil, start: start, end: end,
            allDay: allDay, notes: nil, url: url)
    }

    @Test func permissionActionsRespectPreviousDecisions() {
        #expect(EKAuthorizationStatus.notDetermined.canRequestFullAccess)
        #expect(EKAuthorizationStatus.writeOnly.canRequestFullAccess)
        #expect(!EKAuthorizationStatus.fullAccess.canRequestFullAccess)
        #expect(!EKAuthorizationStatus.denied.canRequestFullAccess)
        #expect(!EKAuthorizationStatus.restricted.canRequestFullAccess)
    }

    @Test func localeWeeksAndDST() {
        let week = CalendarPage(day: day(29), expanded: false, calendar: calendar)
        #expect(week.days.count == 7)
        #expect(week.range.start == day(23))
        #expect(week.range.end == day(30))
        #expect(week.range.duration == 167 * 3600)
        var sunday = calendar
        sunday.firstWeekday = 1
        let month = CalendarPage(day: day(25, month: 5), expanded: true, calendar: sunday)
        #expect(month.days.count == 42)
        #expect(month.range.start == day(26, month: 4))
        #expect(month.range.end == day(7, month: 6))
    }

    @Test func overnightAndMidnightBoundaries() {
        let event = appointment("overnight", from: day(27).addingTimeInterval(400), to: day(29))
        #expect(event.overlaps(DateInterval(start: day(27), end: day(28))))
        #expect(event.overlaps(DateInterval(start: day(28), end: day(29))))
        #expect(!event.overlaps(DateInterval(start: day(29), end: day(30))))
    }

    @Test func scheduleIncludesOverlapsAndOrdersAllDayFirst() {
        let page = CalendarPage(day: day(29), expanded: false, calendar: calendar)
        let events = [
            appointment("Late", from: day(29).addingTimeInterval(5000), to: day(30)),
            appointment("Trip", from: day(20), to: day(30), allDay: true),
            appointment("Overnight", from: day(28), to: day(29).addingTimeInterval(900)),
            appointment("Holiday", from: day(29), to: day(30), allDay: true),
            appointment("At midnight", from: day(29), to: day(29)),
            appointment("Next week", from: day(30), to: day(31)),
        ]
        let schedule = CalendarSchedule(page: page, events: events, calendar: calendar)
        #expect(schedule.includes(day(23)))
        #expect(schedule.includes(day(30).addingTimeInterval(-1)))
        #expect(!schedule.includes(day(30)))
        #expect(schedule[day(23)].map(\.title) == ["Trip"])
        #expect(schedule[day(28)].map(\.title) == ["Trip", "Overnight"])
        #expect(schedule[day(29)].map(\.title) == ["Trip", "Holiday", "Overnight", "At midnight", "Late"])
        #expect(schedule[day(30)].isEmpty)
    }

    @Test func calendarMarkersUseDistinctSourcesAndKeepTheirColors() {
        let page = CalendarPage(day: day(29), expanded: true, calendar: calendar)
        let coral = CGColor(red: 1, green: 0.3, blue: 0.2, alpha: 1)
        let blue = CGColor(red: 0.2, green: 0.3, blue: 1, alpha: 1)
        let work = EventCalendar(id: "1", name: "Work", color: coral)
        let other = EventCalendar(id: "2", name: "Work", color: blue)
        let fourth = EventCalendar(id: "4", name: "Other", color: nil)
        let events = [
            appointment("A", from: day(29), to: day(30), source: work),
            appointment("B", from: day(29), to: day(30), source: work),
            appointment("C", from: day(29), to: day(30), source: other),
            appointment("D", from: day(29), to: day(30)),
            appointment("E", from: day(29), to: day(30), source: fourth),
        ]
        let schedule = CalendarSchedule(page: page, events: events, calendar: calendar)
        let markers = schedule.markers(on: day(29))
        #expect(markers.map(\.id) == ["1", "2", "home"])
        #expect(markers.map(\.color) == [coral, blue, nil])
        #expect(schedule[day(29)].count == 5)
        #expect(schedule.markers(on: day(30)).isEmpty)
    }

    @Test func calendarLinksAddressIndividualOccurrences() {
        let first = appointment("meeting/session", from: day(29), to: day(30))
        let second = appointment("meeting/session", from: day(30), to: day(31))
        #expect(first.id != second.id)
        #expect(
            first.calendarURL.absoluteString
                == "ical://ekevent/20260328T230000Z/meeting%2Fsession?method=show&options=more")
        #expect(second.calendarURL.absoluteString.contains("/20260329T220000Z/"))
    }

    @Test func onlyWebLinksAreOfferedFromEventData() {
        let url = URL(string: "https://example.com/meet")
        #expect(appointment("A", from: day(1), to: day(2), url: url).webURL == url)
        let file = URL(filePath: "/tmp/example")
        #expect(appointment("B", from: day(1), to: day(2), url: file).webURL == nil)
    }

    @Test func quickEntry() throws {
        let entry = try AgendaEntry("  Lunch   13:05  ", on: day(29), calendar: calendar)
        #expect(entry.timed)
        #expect(entry.title == "Lunch")
        #expect(entry.date == calendar.date(bySettingHour: 13, minute: 5, second: 0, of: day(29)))
        let allDay = try AgendaEntry(" Trip ", on: day(29), calendar: calendar)
        #expect(!allDay.timed)
        #expect(allDay.date == day(29))
        let undated = try AgendaEntry("Get bread", on: nil, calendar: calendar)
        #expect(undated.date == nil)
        let timed = try AgendaEntry("Coffee 9:15", on: nil, calendar: calendar, now: day(21))
        #expect(timed.date == day(21).addingTimeInterval(9 * 3600 + 15 * 60))
    }

    @Test(arguments: ["", "  ", "12:00", "Lunch 24:00", "Lunch 12:70", "Trip 02:15"])
    func invalidAndSkippedTimes(text: String) {
        #expect(throws: AgendaEntry.Issue.self) {
            try AgendaEntry(text, on: day(29), calendar: calendar)
        }
    }

    @Test func overdueAndUndated() {
        let today = DateInterval(start: day(20), end: day(21))
        let items = [day(18), day(20), day(21), nil].map {
            ToDo(id: "test", title: "Item", list: "Home", due: $0, timed: false, writable: true)
        }
        #expect(items.filter { ToDo.Filter.today.includes($0, today: today) }.count == 2)
        #expect(items.filter { ToDo.Filter.upcoming.includes($0, today: today) }.count == 1)
        #expect(items.allSatisfy { ToDo.Filter.all.includes($0, today: today) })
    }
}

@Suite("Timers")
struct CountdownTests {
    @Test func durations() {
        #expect(Countdown.minutes(from: "5") == 5)
        #expect(Countdown.minutes(from: " 1H 30m ") == 90)
        #expect(Countdown.minutes(from: "24h") == 1440)
        for text in ["", "x", "0m", "-20", "12:45", "999h", "24h 1m"] {
            #expect(Countdown.minutes(from: text) == nil)
        }
    }

    @Test func pauseSleepResumeAndFinishOnlyOnce() {
        let start = Date(timeIntervalSince1970: 100)
        var timer = Countdown(phase: .timer(minutes: 5), now: start)
        timer.togglePause(at: start.addingTimeInterval(105))
        let later = start.addingTimeInterval(3600)
        #expect(timer.remaining(at: later) == 195)
        let whilePaused = timer.finishIfDue(at: later)
        #expect(!whilePaused)
        timer.togglePause(at: later)
        let beforeDeadline = timer.finishIfDue(at: later.addingTimeInterval(194))
        #expect(!beforeDeadline)
        let atDeadline = timer.finishIfDue(at: later.addingTimeInterval(195))
        #expect(atDeadline)
        let afterDeadline = timer.finishIfDue(at: later.addingTimeInterval(500))
        #expect(!afterDeadline)
        #expect(timer.state == .finished)
    }

    @Test func pomodoroCycle() throws {
        var phase = Countdown.Phase.focus(round: 1)
        for round in 1...4 {
            #expect(phase == .focus(round: round))
            #expect(phase.minutes == 25)
            phase = try #require(phase.next)
            #expect(phase == .rest(after: round))
            #expect(phase.minutes == (round == 4 ? 15 : 5))
            phase = try #require(phase.next)
        }
        #expect(phase == .focus(round: 1))
        #expect(Countdown.Phase.timer(minutes: 5).next == nil)
    }
}

@Suite("Now Playing")
struct PlaybackTests {
    private let sample = """
        {"payload":{"title":"🎧","artist":"Artist","isPlaying":true,"durationMicros":90000000,\
        "elapsedTimeMicros":4000000,"playbackRate":1.5,"timestampEpochMicros":10000000,"artworkDataBase64":"YWJj"}}
        """

    @Test func metadataAndTimebase() throws {
        let track = try #require(try Playback.decode(Data(sample.utf8)))
        #expect(track.duration == 90)
        #expect(track.position(at: Date(timeIntervalSince1970: 12)) == 7)
        #expect(track.position(at: Date(timeIntervalSince1970: 120)) == 90)
        #expect(track.artwork == Data("abc".utf8))
        let paused = try #require(
            try Playback.decode(Data(sample.replacingOccurrences(of: "true", with: "false").utf8)))
        #expect(paused.position(at: .now) == 4)
    }

    private let start = Date(timeIntervalSince1970: 1000)

    private func snapshot(
        _ position: Double, rate: Double = 1, after seconds: Double = 0, player: String = "Sample",
        title: String = "Test", duration: Double = 200, artwork: Data? = nil
    ) -> Playback {
        Playback(
            source: player, bundleID: player, title: title, artist: "Artist",
            duration: duration, elapsed: position, timestamp: start.addingTimeInterval(seconds), rate: rate,
            artwork: artwork)
    }

    @Test func seekDoesNotBounceBackWhileThePlayerCatchesUp() {
        var state = PlaybackState()
        state.receive(snapshot(10), at: start)
        _ = state.apply(.seek(120), at: start)
        #expect(state.track?.position(at: start) == 120)
        state.receive(snapshot(10.25, after: 0.25), at: start.addingTimeInterval(0.25))
        #expect(state.pending)
        #expect(state.track?.position(at: start.addingTimeInterval(0.5)) == 120.5)
        state.receive(snapshot(120.4, after: 0.5), at: start.addingTimeInterval(0.5))
        #expect(!state.pending)
        state.receive(snapshot(10.1, after: 0.1), at: start.addingTimeInterval(0.6))
        #expect(state.track?.position(at: start.addingTimeInterval(1)) == 121)
    }

    @Test func pauseResumeKeepsPositionAndPlaybackSpeed() {
        var state = PlaybackState()
        state.receive(snapshot(10, rate: 1.5), at: start)
        _ = state.apply(.toggle, at: start.addingTimeInterval(2))
        #expect(state.track?.playing == false)
        #expect(state.track?.position(at: start.addingTimeInterval(4)) == 13)
        state.receive(snapshot(13, rate: 0, after: 2), at: start.addingTimeInterval(3))
        #expect(!state.pending)
        _ = state.apply(.toggle, at: start.addingTimeInterval(5))
        #expect(state.track?.playing == true)
        #expect(state.track?.position(at: start.addingTimeInterval(7)) == 16)
    }

    @Test func overlappingControlsKeepTheLastSeekAndPlayState() {
        var state = PlaybackState()
        state.receive(snapshot(10), at: start)
        _ = state.apply(.seek(80), at: start)
        _ = state.apply(.toggle, at: start.addingTimeInterval(0.25))
        _ = state.apply(.seek(45), at: start.addingTimeInterval(0.5))
        let now = start.addingTimeInterval(1)
        state.receive(snapshot(80, after: 0.25), at: now)
        state.receive(snapshot(80.25, rate: 0, after: 0.5), at: now)
        #expect(state.track?.position(at: now) == 45 && state.track?.playing == false)
        #expect(state.pending)
        state.receive(snapshot(45, rate: 0, after: 0.75), at: now)
        #expect(!state.pending)
        state.revert()
        #expect(state.track?.position(at: now) == 45)
    }

    @Test func ignoredCommandsAndSourceChangesReconcile() {
        var state = PlaybackState()
        state.receive(snapshot(30, rate: 0), at: start)
        _ = state.apply(.seek(320), at: start)
        #expect(state.track?.elapsed == 200)
        state.revert()
        #expect(state.track?.elapsed == 30)
        _ = state.apply(.toggle, at: start)
        state.receive(snapshot(17, rate: 0, player: "Other"), at: start)
        #expect(!state.pending)
        #expect(state.track?.elapsed == 17 && state.track?.playing == false)
        state.receive(nil)
        #expect(state.track == nil)
        let toggled = state.apply(.toggle)
        #expect(!toggled)
    }

    @Test func transientMetadataGapsKeepTheCardStable() {
        var state = PlaybackState()
        let artwork = Data([1, 2, 3])
        state.receive(snapshot(5, artwork: artwork), at: start)
        state.receive(snapshot(5, rate: 0, duration: 0), at: start.addingTimeInterval(9))
        #expect(state.track?.position(at: start.addingTimeInterval(10)) == 14)
        #expect(state.track?.artwork == artwork)
        #expect(state.track?.duration == 200)
        state.receive(snapshot(0, player: "Live", duration: 0), at: start)
        #expect(state.track?.duration == 0 && state.track?.artwork == nil)
        let sought = state.apply(.seek(5))
        #expect(!sought)
    }

    @Test func repeatedTimestampsAndMissingPositionsPreserveProgress() throws {
        var state = PlaybackState()
        state.receive(snapshot(5), at: start)
        state.receive(snapshot(5, rate: 0), at: start.addingTimeInterval(10))
        state.receive(snapshot(5, rate: 0), at: start.addingTimeInterval(11))
        #expect(state.track?.elapsed == 15)
        state.receive(snapshot(5), at: start.addingTimeInterval(20))
        let now = start.addingTimeInterval(22)
        let data = Data(
            #"{"payload":{"title":"Test","artist":"Artist","bundleIdentifier":"Sample","isPlaying":true,"playbackRate":0}}"#
                .utf8)
        state.receive(try Playback.decode(data, now: now), at: now)
        #expect(state.track?.playing == true)
        #expect(state.track?.position(at: now) == 17)
        #expect(state.track?.duration == 200)
    }

    @Test func pauseAloneDoesNotConfirmAnIgnoredSeek() {
        var state = PlaybackState()
        state.receive(snapshot(30), at: start)
        let now = start.addingTimeInterval(2)
        _ = state.apply(.seek(100), at: now)
        _ = state.apply(.toggle, at: now)
        state.receive(snapshot(30, rate: 0), at: now)
        #expect(state.pending)
        #expect(state.track?.elapsed == 100)
        state.revert()
        #expect(state.track?.elapsed == 32)
        #expect(state.track?.playing == false)
    }

    @Test func lateReportAfterSkipCannotRestorePreviousTrack() {
        var state = PlaybackState()
        state.receive(snapshot(42), at: start)
        let now = start.addingTimeInterval(1)
        state.receive(snapshot(0, after: 1, title: "Next"), at: now)
        state.receive(snapshot(42), at: now)
        #expect(state.track?.title == "Next")
        state.receive(snapshot(5, player: "Other", title: "New source"), at: now)
        #expect(state.track?.title == "New source")
    }

    @Test func arbitraryPipeBoundariesAndClear() {
        let data = Data("\(sample)\nNIL\n\(sample)\n".utf8)
        for width in [1, 7, 64, data.count] {
            var buffer = PlaybackBuffer()
            var titles: [String?] = []
            for start in stride(from: 0, to: data.count, by: width) {
                buffer.append(data[start..<min(start + width, data.count)]) { titles.append($0?.title) }
            }
            #expect(titles == ["🎧", nil, "🎧"])
        }
    }

    @Test func malformedAndOversizedMessagesDoNotBreakFutureUpdates() {
        var buffer = PlaybackBuffer(limit: sample.utf8.count)
        var titles: [String?] = []
        for bytes in [sample, "extra bytes", sample, "\ninvalid\n\(sample)\n"] {
            buffer.append(Data(bytes.utf8)) { titles.append($0?.title) }
        }
        #expect(titles == [nil, nil, "🎧"])
    }

    @Test func invalidArtworkOrDurationStillAllowsTransport() throws {
        let payload = sample.replacingOccurrences(of: "YWJj", with: "?")
            .replacingOccurrences(of: "90000000", with: "1e90")
        let live = try #require(try Playback.decode(Data(payload.utf8)))
        #expect(live.artwork == nil)
        #expect(live.playing)
        #expect(live.duration == 0)
        #expect(live.position(at: .now) == 0)
    }

    @Test @MainActor func theLastMessageInABurstCanClearPlayback() async throws {
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        continuation.yield(Data("\(sample)\n".utf8))
        continuation.yield(Data("\n\(sample)\nNIL\n".utf8))
        continuation.finish()
        var titles: [String?] = []
        try await MediaRemoteStream.read(stream) { titles.append($0?.title) }
        #expect(titles == ["🎧", nil])
    }

    @Test func transportMatchesTheAdapterProtocol() {
        #expect(PlaybackCommand.previous.message == "previous_track")
        #expect(PlaybackCommand.toggle.message == "toggle_play_pause")
        #expect(PlaybackCommand.next.message == "next_track")
        #expect(PlaybackCommand.seek(12.5).message == "set_time 12.5")
    }

    @Test func silentAndUnsupportedSessions() throws {
        #expect(try Playback.decode(Data("NIL".utf8)) == nil)
        let live = try #require(try Playback.decode(Data(#"{"payload":{"title":"Live","isPlaying":true}}"#.utf8)))
        #expect(live.duration == 0)
        #expect(throws: DecodingError.self) { try Playback.decode(Data("invalid".utf8)) }
    }
}
