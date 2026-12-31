// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import EventKit
import SwiftUI

extension Color {
    static let dashboardSecondary = Color.primary.opacity(0.7)
    static let dashboardAccent = Color(red: 0.58, green: 0.53, blue: 1)
}

struct DashboardPreferences: DynamicProperty {
    @AppStorage("dashboardName") var name = ""
    @AppStorage("dashboardSystemActivity") var systemActivity = true
    @AppStorage("dashboardPlayer") var player = PlayerChoice.automatic
    @AppStorage("dashboardTimers") var timers = true
    @AppStorage("dashboardReminders") var reminders = true
    @AppStorage("dashboardCalendar") var events = true
    static let firstName = NSFullUserName().split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
}

struct DashboardView: View {
    let timer: DashboardTimer
    let presentation: DashboardPresentation
    private let store = AgendaStore()
    let openSettings: () -> Void
    let resize: (CGFloat) -> Void
    private var options = DashboardPreferences()
    @State private var revision = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 10) {
                    header.padding(.bottom, 6)
                    if options.systemActivity { SystemActivityCard(active: presentation.active) }
                    if options.player != .off { PlayerCard(choice: options.$player) }
                    if options.timers { TimerCard(timer: timer) }
                    if options.reminders { ReminderCard(store: store, revision: $revision) }
                    if options.events {
                        CalendarCard(store: store, revision: revision) { reader.scrollTo($0) }
                            .padding(.top, 4)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height.rounded(.up)
                } action: {
                    resize($0)
                }
            }
        }
        // A temporary difference between the window and content heights
        // during a transition must not introduce a scroller and reflow the cards.
        .scrollIndicators(presentation.scrollable ? .automatic : .never)
        .scrollBounceBehavior(.basedOnSize)
        .background {
            let dark = scheme == .dark
            LinearGradient(
                colors: dark
                    ? [Color(red: 0.075, green: 0.065, blue: 0.13), Color(red: 0.07, green: 0.12, blue: 0.22)]
                    : [Color(red: 0.96, green: 0.95, blue: 1), Color(red: 0.87, green: 0.93, blue: 1)],
                startPoint: .top, endPoint: .bottom
            )
            .opacity(reduceTransparency ? 1 : dark ? 0.81 : 0.92)
            .overlay {
                RadialGradient(
                    colors: [.purple.opacity(dark ? 0.16 : 0.09), .clear], center: .trailing,
                    startRadius: 0, endRadius: 350)
            }
        }
        .buttonStyle(.plain)
        .onReceive(
            NotificationCenter.default.publisher(for: .EKEventStoreChanged)
                .throttle(for: .milliseconds(300), scheduler: DispatchQueue.main, latest: true)
        ) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in revision += 1 }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            revision += 1
        }
    }

    private var header: some View {
        HStack(spacing: 9) {
            TimelineView(.everyMinute) { context in
                let now = context.date
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(greeting(now)).font(.system(size: 18, weight: .semibold))
                        Text(now, format: .dateTime.weekday(.wide).month(.wide).day())
                            .foregroundStyle(Color.dashboardSecondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(now, format: .dateTime.hour().minute())
                        .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                        .layoutPriority(1)
                }
            }
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.system(size: 16)).frame(width: 24, height: 28)
                    .foregroundStyle(Color.dashboardSecondary)
            }
            .accessibilityLabel("Dashboard settings")
            .help("Dashboard settings")
        }
        .lineLimit(1).minimumScaleFactor(0.82)
    }

    private func greeting(_ now: Date) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        let greeting = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        let custom = options.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = custom.isEmpty ? DashboardPreferences.firstName : custom
        return display.isEmpty ? greeting : "\(greeting), \(display)"
    }
}

/// A nonactivating popup shouldn't put the insertion point in the first timer or
/// agenda field on open. Create a field only when that entry is selected.
struct DashboardInput: View {
    let prompt: String
    @Binding var text: String
    let submit: () -> Void
    var addButton = false
    @State private var editing = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            if addButton {
                Button {
                    if text.isEmpty {
                        editing = true
                        focused = true
                    } else {
                        submit()
                    }
                } label: {
                    Image(systemName: text.isEmpty ? "plus" : "plus.circle.fill")
                        .font(.system(size: 15))
                        .frame(width: 22, height: 28).contentShape(Rectangle())
                        .foregroundStyle(text.isEmpty ? Color.dashboardSecondary : .primary)
                }.accessibilityLabel("Add")
            }
            if editing || !text.isEmpty {
                TextField(prompt, text: $text)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onAppear { focused = true }
                    .onChange(of: focused) { _, value in editing = value }
                    .onSubmit(submit)
            } else {
                Button {
                    editing = true
                } label: {
                    Text(prompt).foregroundStyle(Color.dashboardSecondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
        }
    }
}
