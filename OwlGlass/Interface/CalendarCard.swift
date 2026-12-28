// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import EventKit
import SwiftUI

struct CalendarCard: View {
    let store: AgendaStore
    let revision: Int
    let reveal: (Appointment.ID) -> Void
    @Environment(\.calendar) private var calendar
    @AppStorage("dashboardCalendarExpanded") private var expanded = false
    @State private var day = Date()
    @State private var schedule: CalendarSchedule?
    @State private var access = EKEventStore.authorizationStatus(for: .event)
    @State private var reload = 0
    @State private var refreshing = false
    @State private var openEvent: Appointment.ID?

    private struct Query: Equatable {
        let range: DateInterval
        let revision: Int
        let reload: Int
        let access: EKAuthorizationStatus
    }

    var body: some View {
        let page = CalendarPage(day: day, expanded: expanded, calendar: calendar)
        // Keep the selected day's list in place while switching between week and month.
        let visible = access == .fullAccess && schedule?.includes(page.selected.start) == true ? schedule : nil
        VStack(spacing: 10) {
            CalendarGrid(day: $day, expanded: $expanded, page: page, schedule: visible)
            if access == .fullAccess {
                agenda(visible, on: page.selected)
                QuickAdd(
                    prompt: calendar.isDateInToday(day) ? "Add to today: Lunch 13:00" : "Add event: Lunch 13:00",
                    help:
                        "Add an event on the selected day. Include a time for a one-hour event, or just a title for all day."
                ) { text in
                    let entry = try AgendaEntry(text, on: day, calendar: calendar)
                    try await store.addEvent(entry, calendar: calendar)
                    reload += 1
                }
            } else {
                ConnectButton(kind: .event, store: store, access: $access)
            }
        }
        .task(id: Query(range: page.range, revision: revision, reload: reload, access: access)) {
            await load(page)
        }
        .onChange(of: day) { openEvent = nil }
        .onChange(of: openEvent) { _, id in
            if let id { reveal(id) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if calendar.isDateInYesterday(day) { day = .now }
        }
    }

    private func load(_ page: CalendarPage) async {
        while !Task.isCancelled {
            let status = EKEventStore.authorizationStatus(for: .event)
            guard status == access, status == .fullAccess else {
                access = status
                schedule = nil
                openEvent = nil
                refreshing = false
                return
            }
            let firstLoad = schedule == nil
            if refreshing { await store.refreshSources() }
            let updated = await store.schedule(for: page)
            guard !Task.isCancelled else { return }
            refreshing = false
            schedule = updated
            guard let updated else {
                // Access may have changed while waiting for the store.
                access = EKEventStore.authorizationStatus(for: .event)
                openEvent = nil
                return
            }
            if let openEvent, !updated[calendar.startOfDay(for: day)].contains(where: { $0.id == openEvent }) {
                self.openEvent = nil
            }
            // Show local data first. EventKit notifies us when a source sync brings in changes.
            if firstLoad { await store.refreshSources() }
            // A nonactivating panel may never receive an app activation. Recheck the
            // visible range if a calendar provider misses a change notification.
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
        }
    }

    private func agenda(_ visible: CalendarSchedule?, on interval: DateInterval) -> some View {
        let items = visible?[interval.start] ?? []
        return VStack(spacing: 5) {
            HStack(spacing: 8) {
                Text(day, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.headline).accessibilityAddTraits(.isHeader)
                if !items.isEmpty {
                    Text(items.count, format: .number)
                        .font(.caption.weight(.medium).monospacedDigit())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.primary.opacity(0.09), in: Capsule())
                }
                Spacer()
                Button {
                    refreshing = true
                    reload += 1
                } label: {
                    if refreshing {
                        ProgressView().controlSize(.small).frame(width: 28, height: 24)
                    } else {
                        Image(systemName: "arrow.clockwise").frame(width: 28, height: 24).contentShape(Rectangle())
                    }
                }
                .foregroundStyle(Color.dashboardSecondary).disabled(refreshing)
                .accessibilityLabel("Refresh calendar").help("Refresh calendar")
            }
            .padding(.leading, 5)
            if visible == nil {
                Text("Loading events…").foregroundStyle(Color.dashboardSecondary).frame(height: 32)
            } else if items.isEmpty {
                Label("No events scheduled", systemImage: "calendar")
                    .foregroundStyle(Color.dashboardSecondary).frame(height: 32)
            }
            ForEach(items) { event in
                AppointmentRow(event: event, interval: interval, expanded: openEvent == event.id) {
                    openEvent = openEvent == event.id ? nil : event.id
                }
                .id(event.id)
            }
        }
    }
}

extension EventCalendar {
    fileprivate var tint: Color { color.map { Color(cgColor: $0) } ?? .dashboardAccent }
}

private struct CalendarGrid: View {
    @Binding var day: Date
    @Binding var expanded: Bool
    let page: CalendarPage
    let schedule: CalendarSchedule?
    @Environment(\.calendar) private var calendar
    @State private var hovered: Date?

    var body: some View {
        VStack(spacing: 8) {
            navigation
            Grid(horizontalSpacing: 0, verticalSpacing: 3) {
                GridRow {
                    let labels = calendar.shortStandaloneWeekdaySymbols
                    ForEach(0..<7, id: \.self) { offset in
                        Text(labels[(calendar.firstWeekday - 1 + offset) % 7])
                            .font(.caption.weight(.medium)).lineLimit(1)
                            .foregroundStyle(Color.dashboardSecondary).frame(maxWidth: .infinity)
                    }
                }
                ForEach(0..<(page.days.count / 7), id: \.self) { week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { offset in
                            if let day = page.days[week * 7 + offset] {
                                dayButton(day.start)
                            } else {
                                Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(.primary.opacity(0.06), in: .rect(cornerRadius: 16))
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            Button {
                expanded.toggle()
            } label: {
                HStack(spacing: 7) {
                    Text(day, format: .dateTime.month(.wide).year()).font(.system(size: 15, weight: .semibold))
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.dashboardSecondary)
                }
                .frame(minHeight: 28).contentShape(Rectangle())
            }
            .help(expanded ? "Show week" : "Show month")
            .accessibilityHint(expanded ? "Show week" : "Show month")
            Spacer()
            HStack(spacing: 0) {
                step(-1)
                Button("Today") { day = .now }
                    .font(.callout.weight(.medium)).frame(minWidth: 48)
                    .disabled(calendar.isDateInToday(day))
                step(1)
            }
            .background(.primary.opacity(0.075), in: Capsule())
        }
        .padding(.leading, 4)
    }

    private func step(_ delta: Int) -> some View {
        let title = (delta < 0 ? "Previous " : "Next ") + (expanded ? "month" : "week")
        return Button {
            day = calendar.date(byAdding: expanded ? .month : .weekOfYear, value: delta, to: day) ?? day
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(.callout.weight(.medium)).frame(width: 32, height: 28).contentShape(Rectangle())
        }
        .help(title).accessibilityLabel(title)
    }

    private func dayButton(_ date: Date) -> some View {
        let selected = calendar.isDate(day, inSameDayAs: date)
        let today = calendar.isDateInToday(date)
        let outside = expanded && !calendar.isDate(day, equalTo: date, toGranularity: .month)
        let count = schedule?[date].count ?? 0
        return Button {
            day = date
        } label: {
            VStack(spacing: 2) {
                Text(date, format: .dateTime.day())
                    .font(.system(size: 14, weight: selected || today ? .bold : .medium))
                    .foregroundStyle(
                        selected ? .black : calendar.isDateInWeekend(date) ? Color.dashboardSecondary : .primary
                    )
                    .frame(width: 28, height: 28)
                    .background(
                        selected ? Color.dashboardAccent : .primary.opacity(hovered == date ? 0.1 : 0), in: Circle()
                    )
                    .overlay {
                        if today && !selected { Circle().stroke(Color.dashboardAccent, lineWidth: 1.5) }
                    }
                    .opacity(outside ? 0.5 : 1)
                HStack(spacing: 2) {
                    ForEach(schedule?.markers(on: date) ?? []) { source in
                        Circle().fill(source.tint).frame(width: 5, height: 5)
                            .overlay { Circle().stroke(.primary.opacity(0.18), lineWidth: 0.5) }
                    }
                }
                .frame(height: 5)
            }
            .frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .onHover { inside in
            if inside { hovered = date } else if hovered == date { hovered = nil }
        }
        .accessibilityLabel(Text(date, format: .dateTime.weekday(.wide).month(.wide).day().year()))
        .accessibilityValue(count == 0 ? "" : count == 1 ? "1 event" : "\(count) events")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct AppointmentRow: View {
    let event: Appointment
    let interval: DateInterval
    let expanded: Bool
    let toggle: () -> Void
    @Environment(\.calendar) private var calendar
    @State private var hovered = false
    @State private var failedToOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 10) {
                    Capsule().fill(event.source.tint).frame(width: 4, height: 32)
                    time.frame(width: 65, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(event.title).fontWeight(.semibold).lineLimit(expanded ? nil : 1)
                        Text(
                            [event.source.name, expanded ? nil : event.location].compactMap { $0 }.joined(
                                separator: " · ")
                        )
                        .font(.caption).foregroundStyle(Color.dashboardSecondary).lineLimit(expanded ? nil : 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.medium)).foregroundStyle(Color.dashboardSecondary)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .onHover { hovered = $0 }
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .help(expanded ? "Hide details" : "Show details for \(event.title)")
            if expanded { details }
        }
        .background(event.source.tint.opacity(expanded || hovered ? 0.16 : 0.08))
        .background(.primary.opacity(0.055))
        .clipShape(.rect(cornerRadius: 12))
    }

    private var time: some View {
        VStack(alignment: .leading, spacing: 2) {
            if event.allDay {
                Text("All day")
            } else if event.start < interval.start {
                if event.end >= interval.end {
                    Text("Ongoing")
                } else {
                    Text("Until").font(.caption).foregroundStyle(Color.dashboardSecondary)
                    Text(event.end, format: .dateTime.hour().minute())
                }
            } else {
                Text(event.start, format: .dateTime.hour().minute())
                if event.end > event.start {
                    Group {
                        if event.end > interval.end {
                            Text("Overnight")
                        } else {
                            Text(event.end, format: .dateTime.hour().minute())
                        }
                    }
                    .font(.caption).foregroundStyle(Color.dashboardSecondary)
                }
            }
        }
        .font(.callout.weight(.medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Label {
                if event.allDay {
                    // EventKit's all-day end is the first day the event no longer occupies.
                    let last = max(event.start, event.end.addingTimeInterval(-1))
                    if calendar.isDate(event.start, inSameDayAs: last) {
                        Text(event.start, format: .dateTime.month(.wide).day().year())
                    } else {
                        Text((event.start..<last).formatted(.interval.month(.abbreviated).day().year()))
                    }
                } else {
                    Text(
                        (event.start..<max(event.start, event.end)).formatted(
                            .interval.month(.abbreviated).day().hour().minute()))
                }
            } icon: {
                Image(systemName: "clock")
            }
            if let location = event.location, !location.isEmpty {
                Label(location, systemImage: "mappin.and.ellipse").textSelection(.enabled)
            }
            if let notes = event.notes, !notes.isEmpty {
                Text(notes).textSelection(.enabled).foregroundStyle(Color.dashboardSecondary)
            }
            HStack(spacing: 12) {
                if let url = event.webURL, let host = url.host {
                    Link(destination: url) {
                        Label(host, systemImage: "link").lineLimit(1)
                    }
                    .help(url.absoluteString)
                }
                Spacer(minLength: 0)
                Button("Open in Calendar", systemImage: "arrow.up.right.square") {
                    failedToOpen = !NSWorkspace.shared.open(event.calendarURL)
                }
                .buttonStyle(.bordered).fixedSize()
            }
            if failedToOpen { Text("Couldn’t open this event in Calendar.").foregroundStyle(.red) }
        }
        .font(.callout)
        .padding(.horizontal, 12).padding(.bottom, 10)
    }
}
