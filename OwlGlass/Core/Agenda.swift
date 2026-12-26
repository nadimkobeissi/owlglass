// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

struct CalendarPage: Equatable {
    let range: DateInterval
    let days: [Date]

    init(day: Date, expanded: Bool, calendar: Calendar) {
        // Use calendar boundaries throughout. A local day can be 23 or 25 hours.
        let period = calendar.dateInterval(of: expanded ? .month : .weekOfYear, for: day)!
        let start = calendar.dateInterval(of: .weekOfYear, for: period.start)!.start
        let end = calendar.dateInterval(of: .weekOfYear, for: period.end.addingTimeInterval(-1))!.end
        range = DateInterval(start: start, end: end)
        let count = calendar.dateComponents([.day], from: start, to: end).day ?? 7
        days = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }
}

struct Appointment: Identifiable, Sendable {
    let id: String
    let title: String
    let location: String?
    let start: Date
    let end: Date
    let allDay: Bool

    func overlaps(_ interval: DateInterval) -> Bool {
        start < interval.end && (end > interval.start || start >= interval.start)
    }
}

struct ToDo: Identifiable, Sendable {
    let id: String
    let title: String
    let list: String
    let due: Date?
    let timed: Bool
    let writable: Bool

    enum Filter: String, CaseIterable {
        case today = "Today"
        case upcoming = "Upcoming"
        case all = "All"

        func includes(_ item: ToDo, today: DateInterval) -> Bool {
            switch self {
            case .today: item.due.map { $0 < today.end } ?? false
            case .upcoming: item.due.map { $0 >= today.end } ?? false
            case .all: true
            }
        }
    }
}

/// A trailing 24-hour time is optional. Only explicit times make timed events.
struct AgendaEntry: Equatable, Sendable {
    let title: String
    let date: Date?
    let timed: Bool

    enum Issue: LocalizedError {
        case title, time

        var errorDescription: String? {
            switch self {
            case .title: "Enter a title."
            case .time: "Use a valid local time, such as 13:00."
            }
        }
    }

    init(_ input: String, on day: Date?, calendar: Calendar, now: Date = .now) throws {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = text.firstMatch(of: /(?:^|\s+)([0-9]{1,2}):([0-9]{1,2})$/) {
            guard match.2.count == 2, let hour = Int(match.1), let minute = Int(match.2),
                hour < 24, minute < 60,
                let start = calendar.date(
                    bySettingHour: hour, minute: minute, second: 0, of: day ?? now, matchingPolicy: .strict),
                calendar.isDate(start, inSameDayAs: day ?? now)
            else { throw Issue.time }
            date = start
            timed = true
            title = String(text[..<match.range.lowerBound])
        } else {
            date = day.map { calendar.startOfDay(for: $0) }
            timed = false
            title = text
        }
        guard !title.isEmpty else { throw Issue.title }
    }
}
