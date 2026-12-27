// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import EventKit
import SwiftUI

struct ReminderCard: View {
    let store: AgendaStore
    @Binding var revision: Int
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
                    revision += 1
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
                        revision += 1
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

struct AgendaAccessSettings: View {
    @State private var store = AgendaStore()
    @State private var events = EKEventStore.authorizationStatus(for: .event)
    @State private var reminders = EKEventStore.authorizationStatus(for: .reminder)

    var body: some View {
        Group {
            ConnectButton(kind: .event, store: store, access: $events, settings: true)
            ConnectButton(kind: .reminder, store: store, access: $reminders, settings: true)
        }
        .onAppear(perform: checkAccess)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            checkAccess()
        }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged).receive(on: DispatchQueue.main)) {
            _ in checkAccess()
        }
    }

    private func checkAccess() {
        events = EKEventStore.authorizationStatus(for: .event)
        reminders = EKEventStore.authorizationStatus(for: .reminder)
    }
}

struct ConnectButton: View {
    let kind: EKEntityType
    let store: AgendaStore
    @Binding var access: EKAuthorizationStatus
    var settings = false
    @State private var error: String?
    @State private var requesting = false
    @State private var triedUpgrade = false

    private var name: String { kind == .event ? "Calendar" : "Reminders" }
    private var symbol: String { kind == .event ? "calendar" : "list.bullet.circle" }
    private var canRequest: Bool { access.canRequestFullAccess && !(access == .writeOnly && triedUpgrade) }

    private var status: String {
        switch access {
        case .fullAccess: "Full access"
        case .writeOnly: "Add only"
        case .denied: "Access denied"
        case .restricted: "Restricted"
        default: "Not connected"
        }
    }

    var body: some View {
        if settings {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if requesting {
                    ProgressView().controlSize(.small)
                } else {
                    Button(canRequest ? "Allow Full Access…" : "System Settings…", action: connect)
                        .buttonStyle(.bordered)
                        .accessibilityLabel(
                            canRequest ? "Allow \(name) access" : "Review \(name) access in System Settings")
                }
            }
        } else {
            Button(action: connect) {
                HStack(spacing: 9) {
                    Image(systemName: symbol).font(.title3)
                    Text(canRequest ? "Connect \(name)" : "Review \(name) access in System Settings")
                    Spacer()
                    Image(systemName: canRequest ? "plus" : "arrow.up.right").foregroundStyle(Color.dashboardSecondary)
                }
                .padding(.horizontal, 14).frame(height: 40)
                .background(.primary.opacity(0.075), in: .rect(cornerRadius: 12))
            }
            .disabled(requesting)
        }
        if let error { Text(error).font(.callout).foregroundStyle(.red) }
    }

    private func connect() {
        error = nil
        access = EKEventStore.authorizationStatus(for: kind)
        guard canRequest else {
            let pane = kind == .event ? "Calendars" : "Reminders"
            let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!
            if !NSWorkspace.shared.open(url) {
                error = "Open System Settings › Privacy & Security › \(pane) to review OwlGlass access."
            }
            return
        }
        requesting = true
        Task {
            defer { requesting = false }
            do {
                try await store.request(kind)
            } catch {
                self.error = error.localizedDescription
            }
            access = EKEventStore.authorizationStatus(for: kind)
            // macOS may keep write-only access after the full-access prompt.
            triedUpgrade = access == .writeOnly
        }
    }
}

struct QuickAdd: View {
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
