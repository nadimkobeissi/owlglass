// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import EventKit
import SwiftUI

extension Color {
    static let dashboardSecondary = Color.primary.opacity(0.7)
    static let dashboardAccent = Color(red: 0.58, green: 0.53, blue: 1)
}

struct DashboardView: View {
    let timer: DashboardTimer
    let presentation: DashboardPresentation
    let resize: (CGFloat) -> Void
    private let store = AgendaStore()
    @AppStorage("dashboardName") private var name = ""
    @AppStorage("dashboardSystemActivity") private var systemActivity = true
    @AppStorage("dashboardPlayer") private var player = PlayerChoice.automatic
    @AppStorage("dashboardTimers") private var timers = true
    @AppStorage("dashboardReminders") private var reminders = true
    @AppStorage("dashboardCalendar") private var events = true
    @State private var editing = false
    @State private var revision = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private static let firstName = NSFullUserName().split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 10) {
                    header.padding(.bottom, 6)
                    if editing {
                        options
                    } else {
                        if systemActivity { SystemActivityCard(active: presentation.active) }
                        if player != .off { PlayerCard(choice: $player) }
                        if timers { TimerCard(timer: timer) }
                        if reminders { ReminderCard(store: store, revision: $revision) }
                        if events {
                            CalendarCard(store: store, revision: revision) { reader.scrollTo($0) }
                                .padding(.top, 4)
                        }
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
            Button {
                editing.toggle()
            } label: {
                Image(systemName: editing ? "checkmark.circle.fill" : "gearshape")
                    .font(.system(size: 16)).frame(width: 24, height: 28)
                    .foregroundStyle(editing ? Color.dashboardAccent : Color.dashboardSecondary)
            }
            .accessibilityLabel(editing ? "Done" : "Dashboard settings")
            .help(editing ? "Done" : "Dashboard settings")
        }
        .lineLimit(1).minimumScaleFactor(0.82)
    }

    private func greeting(_ now: Date) -> String {
        let hour = Calendar.current.component(.hour, from: now)
        let greeting = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        let custom = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let display = custom.isEmpty ? Self.firstName : custom
        return display.isEmpty ? greeting : "\(greeting), \(display)"
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Dashboard settings").font(.headline)
            LabeledContent("Greeting name") {
                TextField(Self.firstName, text: $name)
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 180).accessibilityLabel("Greeting name")
            }
            Picker("Media player", selection: $player) {
                ForEach(PlayerChoice.allCases, id: \.self) { Text($0.rawValue) }
            }
            Text(
                "Automatic follows macOS Now Playing while this panel is open. Choose Music or Spotify for direct control using Automation."
            )
            .font(.callout).foregroundStyle(Color.dashboardSecondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            sectionToggle("CPU usage and memory pressure", isOn: $systemActivity)
            sectionToggle("Timers and Pomodoro", isOn: $timers).disabled(timer.countdown != nil)
            sectionToggle("Reminders", isOn: $reminders)
            sectionToggle("Calendar", isOn: $events)
            Divider()
            Text("Dashboard access").font(.headline)
            AgendaAccessSettings()
            Button("Done") { editing = false }.buttonStyle(.glassProminent).frame(
                maxWidth: .infinity, alignment: .trailing)
        }
        .toggleStyle(.switch).padding(16).background(.primary.opacity(0.07), in: .rect(cornerRadius: 16))
    }

    private func sectionToggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
        }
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
