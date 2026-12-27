// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import EventKit

extension EKAuthorizationStatus {
    var canRequestFullAccess: Bool { self == .notDetermined || self == .writeOnly }
}

/// Keep EventKit objects and synchronous database calls away from the UI.
actor AgendaStore {
    private lazy var store = EKEventStore()

    enum Issue: LocalizedError {
        case unavailable, noCalendar, noList, changed

        var errorDescription: String? {
            switch self {
            case .unavailable: "Couldn't load reminders. Check access in System Settings."
            case .noCalendar: "Choose a writable default calendar in Calendar."
            case .noList: "Choose a writable default list in Reminders."
            case .changed: "This reminder is no longer available for editing."
            }
        }
    }

    func request(_ kind: EKEntityType) async throws {
        if kind == .event {
            _ = try await store.requestFullAccessToEvents()
        } else {
            _ = try await store.requestFullAccessToReminders()
        }
    }

    func refreshSources() {
        guard !Task.isCancelled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return }
        store.refreshSourcesIfNecessary()
    }

    func schedule(for page: CalendarPage, calendar: Calendar) -> CalendarSchedule? {
        guard !Task.isCancelled, EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return nil }
        let predicate = store.predicateForEvents(withStart: page.range.start, end: page.range.end, calendars: nil)
        var sources: [String: EventCalendar] = [:]
        let events = store.events(matching: predicate).compactMap { event -> Appointment? in
            guard !Task.isCancelled, event.status != .canceled, let start = event.startDate, let end = event.endDate,
                let source = event.calendar
            else { return nil }
            let id = source.calendarIdentifier
            let info = sources[id] ?? EventCalendar(id: id, name: source.title, color: source.cgColor)
            sources[id] = info
            return Appointment(
                identifier: event.calendarItemIdentifier, source: info,
                title: event.title ?? "Untitled", location: event.location, start: start, end: end,
                allDay: event.isAllDay, notes: event.notes, url: event.url)
        }
        guard !Task.isCancelled else { return nil }
        return CalendarSchedule(page: page, events: events, calendar: calendar)
    }

    func reminders(filter: ToDo.Filter, today: DateInterval, calendar: Calendar) async throws -> [ToDo] {
        try Task.checkCancellation()
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: filter == .upcoming ? today.end : nil,
            ending: filter == .today ? today.end : nil, calendars: nil)
        // Cancellation must also end the wait. EventKit doesn't invoke its completion
        // handler when a request is cancelled.
        let (results, continuation) = AsyncStream<[ToDo]?>.makeStream()
        let request = store.fetchReminders(matching: predicate) { reminders in
            let items = reminders?.compactMap { reminder -> ToDo? in
                guard let list = reminder.calendar else { return nil }
                let due = reminder.dueDateComponents
                return ToDo(
                    id: reminder.calendarItemIdentifier, title: reminder.title ?? "Untitled",
                    list: list.title, due: due.flatMap { calendar.date(from: $0) },
                    timed: due?.hour != nil, writable: list.allowsContentModifications)
            }
            continuation.yield(items)
            continuation.finish()
        }
        for await result in results {
            try Task.checkCancellation()
            guard let result else { throw Issue.unavailable }
            return result.filter { filter.includes($0, today: today) }
                .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        }
        store.cancelFetchRequest(request)
        throw CancellationError()
    }

    func addEvent(_ entry: AgendaEntry, calendar: Calendar) throws {
        guard let target = store.defaultCalendarForNewEvents, target.allowsContentModifications,
            let start = entry.date
        else { throw Issue.noCalendar }
        let event = EKEvent(eventStore: store)
        event.calendar = target
        event.title = entry.title
        event.isAllDay = !entry.timed
        event.startDate = start
        event.endDate = calendar.date(byAdding: entry.timed ? .hour : .day, value: 1, to: start)
        try store.save(event, span: .thisEvent)
    }

    func addReminder(_ entry: AgendaEntry, calendar: Calendar) throws {
        guard let target = store.defaultCalendarForNewReminders(), target.allowsContentModifications else {
            throw Issue.noList
        }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = target
        reminder.title = entry.title
        if let date = entry.date {
            var fields: Set<Calendar.Component> = [.calendar, .year, .month, .day]
            if entry.timed { fields.formUnion([.hour, .minute, .timeZone]) }
            reminder.dueDateComponents = calendar.dateComponents(fields, from: date)
        }
        try store.save(reminder, commit: true)
    }

    func complete(_ id: String) throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder,
            reminder.calendar?.allowsContentModifications == true
        else { throw Issue.changed }
        guard !reminder.isCompleted else { return }
        reminder.isCompleted = true
        do {
            try store.save(reminder, commit: true)
        } catch {
            reminder.rollback()
            throw error
        }
    }
}
