// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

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
        let event = Appointment(
            id: "overnight", title: "Trip", location: nil, start: day(27).addingTimeInterval(400),
            end: day(29), allDay: false)
        #expect(event.overlaps(DateInterval(start: day(27), end: day(28))))
        #expect(event.overlaps(DateInterval(start: day(28), end: day(29))))
        #expect(!event.overlaps(DateInterval(start: day(29), end: day(30))))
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
