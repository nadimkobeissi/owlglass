// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import EventKit
import SwiftUI

struct CalendarCard: View {
    let store: AgendaStore
    let revision: Int
    @Environment(\.calendar) private var calendar
    @State private var day = Date()
    @State private var expanded = false
    @State private var events: [Appointment] = []
    @State private var access = EKEventStore.authorizationStatus(for: .event)

    private struct Query: Equatable {
        let range: DateInterval
        let revision: Int
        let access: EKAuthorizationStatus
    }

    var body: some View {
        let page = CalendarPage(day: day, expanded: expanded, calendar: calendar)
        VStack(spacing: 10) {
            navigation
            grid(page)
            if access == .fullAccess {
                agenda
                QuickAdd(
                    prompt: calendar.isDateInToday(day) ? "Add to today: lunch 13:00" : "Add event: lunch 13:00",
                    help:
                        "Add an event on the selected day. Include a time for a one-hour event, or just a title for all day."
                ) { text in
                    let entry = try AgendaEntry(text, on: day, calendar: calendar)
                    try await store.addEvent(entry, calendar: calendar)
                }
            } else {
                ConnectButton(kind: .event, store: store, access: $access)
            }
        }
        .task(id: Query(range: page.range, revision: revision, access: access)) {
            let status = EKEventStore.authorizationStatus(for: .event)
            guard status == access else {
                access = status
                return
            }
            guard access == .fullAccess else {
                events = []
                return
            }
            let items = await store.events(in: page.range)
            if !Task.isCancelled { events = items }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if calendar.isDateInYesterday(day) { day = .now }
        }
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 12) {
                    Text(day, format: .dateTime.month(.wide).year()).font(.system(size: 14, weight: .semibold))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(
                        Color.dashboardSecondary)
                }.contentShape(Rectangle())
            }
            .help(expanded ? "Show week" : "Show month")
            Spacer()
            if !calendar.isDateInToday(day) {
                Button("Today") { day = .now }.foregroundStyle(.tint)
            }
            step(-1)
            step(1)
        }
    }

    private func step(_ delta: Int) -> some View {
        let title = (delta < 0 ? "Previous " : "Next ") + (expanded ? "month" : "week")
        return Button {
            day = calendar.date(byAdding: expanded ? .month : .weekOfYear, value: delta, to: day) ?? day
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .frame(width: 26, height: 24).contentShape(Rectangle())
        }
        .foregroundStyle(Color.dashboardSecondary).help(title).accessibilityLabel(title)
    }

    private func grid(_ page: CalendarPage) -> some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 4) {
            GridRow {
                ForEach(page.days.prefix(7), id: \.self) { date in
                    Text(date, format: .dateTime.weekday(.abbreviated))
                        .font(.caption).foregroundStyle(Color.dashboardSecondary).lineLimit(1).frame(
                            maxWidth: .infinity)
                }
            }
            ForEach(0..<(page.days.count / 7), id: \.self) { week in
                GridRow {
                    ForEach(0..<7, id: \.self) { offset in
                        dayButton(page.days[week * 7 + offset])
                    }
                }
            }
        }
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        let today = calendar.isDateInToday(date)
        let interval = calendar.dateInterval(of: .day, for: date)!
        let count = events.lazy.filter { $0.overlaps(interval) }.prefix(3).count
        return Button {
            day = date
            expanded = false
        } label: {
            VStack(spacing: 3) {
                Text(date, format: .dateTime.day()).font(.system(size: 14, weight: .semibold))
                HStack(spacing: 2) {
                    ForEach(0..<count, id: \.self) { _ in
                        Circle().frame(width: 3, height: 3)
                    }
                }.frame(height: 3).foregroundStyle(selected ? .black : Color.dashboardAccent)
            }
            .padding(.top, 4)
            .frame(width: 36, height: 36)
            .foregroundStyle(selected ? Color.black : Color.primary)
            .background(selected ? Color.dashboardAccent : .clear, in: .rect(cornerRadius: 12))
            .overlay {
                if today && !selected {
                    RoundedRectangle(cornerRadius: 12).stroke(Color.dashboardAccent, lineWidth: 1.5)
                }
            }
            .opacity(expanded && !calendar.isDate(day, equalTo: date, toGranularity: .month) ? 0.45 : 1)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).month(.wide).day().year()))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var agenda: some View {
        let interval = calendar.dateInterval(of: .day, for: day)!
        let items = events.filter { $0.overlaps(interval) }
        return VStack(spacing: 4) {
            if items.isEmpty {
                Text("No events").foregroundStyle(Color.dashboardSecondary).frame(maxWidth: .infinity, minHeight: 34)
            }
            ForEach(items) { event in
                HStack(spacing: 9) {
                    Capsule().fill(Color.dashboardAccent).frame(width: 3, height: 20)
                    Group {
                        if event.allDay {
                            Text("All day")
                        } else if event.start < interval.start {
                            Text("Ongoing")
                        } else {
                            Text(event.start, format: .dateTime.hour().minute())
                        }
                    }
                    .font(.callout.weight(.medium).monospacedDigit()).foregroundStyle(Color.dashboardSecondary)
                    .frame(width: 64, alignment: .leading)
                    Text(event.title).layoutPriority(1)
                    if let location = event.location {
                        Text(location).font(.callout).foregroundStyle(Color.dashboardSecondary)
                    }
                    Spacer(minLength: 0)
                }
                .lineLimit(1)
                .padding(.horizontal, 8).frame(height: 36)
                .background(.primary.opacity(0.075), in: .rect(cornerRadius: 11))
                .accessibilityElement(children: .combine)
                .help([event.title, event.location].compactMap { $0 }.joined(separator: " · "))
            }
        }
    }
}

struct ReminderCard: View {
    let store: AgendaStore
    let revision: Int
    @Environment(\.calendar) private var calendar
    @State private var access = EKEventStore.authorizationStatus(for: .reminder)
    @State private var filter = ToDo.Filter.today
    @State private var items: [ToDo] = []
    @State private var message: String?
    @State private var showAll = false
    @State private var saving = Set<String>()

    private struct Query: Equatable {
        let revision: Int
        let access: EKAuthorizationStatus
        let filter: ToDo.Filter
    }

    var body: some View {
        VStack(spacing: 8) {
            if access == .fullAccess {
                let today = calendar.dateInterval(of: .day, for: .now)!
                HStack(spacing: 0) {
                    ForEach(ToDo.Filter.allCases, id: \.self) { group in
                        Button {
                            if group != filter {
                                items = []
                                filter = group
                                showAll = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(group.rawValue)
                                if filter == group { Text(items.count, format: .number).monospacedDigit() }
                            }
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .foregroundStyle(filter == group ? .primary : Color.dashboardSecondary)
                            .background(.primary.opacity(filter == group ? 0.16 : 0), in: .rect(cornerRadius: 10))
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(filter == group ? .isSelected : [])
                    }
                }
                .padding(3).background(.primary.opacity(0.075), in: .rect(cornerRadius: 13))
                .accessibilityLabel("Reminders")
                if items.isEmpty {
                    Label("No reminders here", systemImage: "checkmark.circle")
                        .foregroundStyle(Color.dashboardSecondary).frame(height: 30)
                }
                LazyVStack(spacing: 4) {
                    ForEach(items.prefix(showAll ? items.count : 4)) { item in
                        row(item, today: today)
                    }
                }
                if items.count > 4 {
                    Button(showAll ? "Show fewer" : "Show \(items.count - 4) more") { showAll.toggle() }
                        .font(.callout).foregroundStyle(Color.dashboardSecondary)
                }
                if let message { Text(message).font(.callout).foregroundStyle(.red) }
                QuickAdd(
                    prompt: filter == .upcoming
                        ? "Add reminder for tomorrow" : filter == .today ? "Add reminder for today" : "Add reminder",
                    help: "Optionally end with a time like 13:00. All adds an undated reminder unless you enter a time."
                ) { text in
                    let date = filter == .all ? nil : filter == .today ? today.start : today.end
                    let entry = try AgendaEntry(text, on: date, calendar: calendar)
                    try await store.addReminder(entry, calendar: calendar)
                }
            } else {
                ConnectButton(kind: .reminder, store: store, access: $access)
            }
        }
        .task(id: Query(revision: revision, access: access, filter: filter)) {
            let status = EKEventStore.authorizationStatus(for: .reminder)
            if status == access { await load() } else { access = status }
        }
    }

    private func load() async {
        guard access == .fullAccess else {
            items = []
            return
        }
        do {
            let today = calendar.dateInterval(of: .day, for: .now)!
            let updated = try await store.reminders(filter: filter, today: today, calendar: calendar)
            if !Task.isCancelled {
                items = updated
                message = nil
            }
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func row(_ item: ToDo, today: DateInterval) -> some View {
        HStack(spacing: 10) {
            Button {
                saving.insert(item.id)
                Task {
                    defer { saving.remove(item.id) }
                    do {
                        try await store.complete(item.id)
                        items.removeAll { $0.id == item.id }
                    } catch { message = error.localizedDescription }
                }
            } label: {
                Image(systemName: item.writable ? "circle" : "lock")
                    .font(.system(size: 17)).frame(width: 34, height: 34)
                    .background(.primary.opacity(0.095), in: .rect(cornerRadius: 10))
            }
            .accessibilityLabel("Complete \(item.title)").disabled(!item.writable || saving.contains(item.id))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                Text(item.list).font(.caption).foregroundStyle(Color.dashboardSecondary)
            }
            .help(item.title)
            Spacer(minLength: 4)
            if let due = item.due {
                Group {
                    if due >= today.start, due < today.end, item.timed {
                        Text(due, format: .dateTime.hour().minute())
                    } else {
                        Text(due, format: .dateTime.month(.abbreviated).day())
                    }
                }.font(.callout).foregroundStyle(due < today.start ? Color.orange : Color.dashboardSecondary)
            }
        }
        .lineLimit(1).padding(.horizontal, 5).frame(height: 40)
    }
}

private struct ConnectButton: View {
    let kind: EKEntityType
    let store: AgendaStore
    @Binding var access: EKAuthorizationStatus
    @State private var error: String?
    @State private var requesting = false

    var body: some View {
        let calendar = kind == .event
        let name = calendar ? "Calendar" : "Reminders"
        let blocked = access == .denied || access == .restricted
        Button {
            if blocked {
                let pane = calendar ? "Calendars" : "Reminders"
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)") {
                    NSWorkspace.shared.open(url)
                }
            } else {
                requesting = true
                Task {
                    defer { requesting = false }
                    do {
                        try await store.request(kind)
                        access = EKEventStore.authorizationStatus(for: kind)
                    } catch { self.error = error.localizedDescription }
                }
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: calendar ? "calendar" : "list.bullet.circle").font(.title3)
                Text(blocked ? "Review \(name) access in System Settings" : "Connect \(name)")
                Spacer()
                Image(systemName: blocked ? "arrow.up.right" : "plus").foregroundStyle(Color.dashboardSecondary)
            }
            .padding(.horizontal, 14).frame(height: 40)
            .background(.primary.opacity(0.075), in: .rect(cornerRadius: 12))
        }
        .disabled(requesting)
        if let error { Text(error).font(.callout).foregroundStyle(.red) }
    }
}

private struct QuickAdd: View {
    let prompt: String
    let help: String
    let save: (String) async throws -> Void
    @State private var text = ""
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        DashboardInput(prompt: prompt, text: $text, submit: submit, addButton: true)
            .onChange(of: text) { message = nil }
            .help(help).disabled(busy)
            .padding(.horizontal, 10).frame(height: 36)
            .background(.primary.opacity(0.075), in: .rect(cornerRadius: 12))
        if let message { Text(message).font(.callout).foregroundStyle(.red) }
    }

    private func submit() {
        guard !busy, !text.isEmpty else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                try await save(text)
                text = ""
            } catch { message = error.localizedDescription }
        }
    }
}
