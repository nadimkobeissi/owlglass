// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import ServiceManagement
import SwiftUI

struct SettingsView: View {
    enum Tab: String, CaseIterable {
        case taskbar = "Taskbar"
        case windows = "Windows"
        case dashboard = "Dashboard"
        case search = "Search"
        case shortcuts = "Shortcuts"
        case about = "About"

        var symbol: String {
            switch self {
            case .taskbar: "dock.rectangle"
            case .windows: "macwindow.on.rectangle"
            case .dashboard: "clock"
            case .search: "magnifyingglass"
            case .shortcuts: "keyboard"
            case .about: "info.circle"
            }
        }
    }

    @Bindable var app: OwlGlassController
    @State private var login = SMAppService.mainApp.status
    @State private var loginError: String?
    // Keep explicit folder checks across sections. Opening Settings must never trigger a request.
    @State private var checking: SearchFolder?
    @State private var allowed: Set<SearchFolder> = []
    @State private var errors: [SearchFolder: String] = [:]

    var body: some View {
        HStack(spacing: 0) {
            List(Tab.allCases, id: \.self, selection: $app.settingsTab) { tab in
                Label(tab.rawValue, systemImage: tab.symbol)
                    .padding(.vertical, 4)
            }
            .listStyle(.sidebar)
            .accessibilityLabel("Settings sections")
            .frame(width: 174)
            Divider()
            Form {
                switch app.settingsTab {
                case .taskbar: taskbar
                case .windows: windows
                case .dashboard: DashboardSettings(app: app)
                case .search: search
                case .shortcuts: ShortcutSettings(app: app)
                case .about: AboutView(updates: app.updates)
                }
            }
            .formStyle(.grouped)
            .toggleStyle(.switch)
            .id(app.settingsTab)
        }
        .frame(width: 710, height: 552)
        .onChange(of: app.settingsTab) { app.shortcuts.cancel() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = SMAppService.mainApp.status
            if app.preferences.thumbnails { app.desktop.checkCaptureAccess() }
        }
    }

    @ViewBuilder private var taskbar: some View {
        @Bindable var preferences = app.preferences
        Section("Appearance") {
            Picker("Theme", selection: $preferences.appearance) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
            Picker("Size", selection: $preferences.density) {
                ForEach(Density.allCases.reversed(), id: \.self) { Text($0.rawValue) }
            }
            .pickerStyle(.segmented)
        }
        Section("Layout") {
            Picker("Displays", selection: $preferences.mode) {
                ForEach(DisplayMode.allCases, id: \.self) { Text($0.rawValue) }
            }
            Toggle("Show window titles", isOn: $preferences.titles)
            Toggle("Group windows when space is limited", isOn: $preferences.smartGrouping)
        }
        Section("Startup") {
            Toggle(
                "Open at login",
                isOn: Binding(
                    get: { login == .enabled || login == .requiresApproval },
                    set: changeLogin
                ))
            if login == .requiresApproval {
                Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
            }
            if let loginError { Text(loginError).foregroundStyle(.secondary) }
            if app.dock.failed {
                LabeledContent("Couldn’t hide the Dock") {
                    Button("Retry") { app.dock.start() }
                }
            } else {
                LabeledContent("macOS Dock", value: "Hidden until OwlGlass quits")
            }
        }
    }

    @ViewBuilder private var windows: some View {
        @Bindable var preferences = app.preferences
        Section {
            Toggle("Use ⌘Tab to switch between windows", isOn: $preferences.commandTab)
        } header: {
            Text("Window switcher")
        } footer: {
            if preferences.commandTab && app.shortcuts.keys.usesCommandTab {
                Text("Clear the ⌘Tab or ⇧⌘Tab binding in Shortcuts to use the window switcher.")
            } else if app.switcher.unavailable {
                Text("macOS is handling ⌘Tab. Turn this setting off and on to retry.")
            } else if preferences.commandTab {
                Text("Hold ⌘ after pressing Tab. Hover to preview a window. Click or release ⌘ to switch. Esc cancels.")
            } else {
                Text("⌘Tab opens the macOS app switcher.")
            }
        }
        Section {
            Toggle("Show window thumbnails", isOn: $preferences.thumbnails)
                .onChange(of: preferences.thumbnails, initial: true) { _, enabled in
                    if enabled { app.desktop.checkCaptureAccess() }
                }
            if preferences.thumbnails && !app.desktop.canCapture {
                Button("Allow Screen Recording…") { app.desktop.requestCapture() }
            }
        } header: {
            Text("Previews")
        } footer: {
            Text("Taskbar and switcher previews use Screen Recording. Images stay in memory.")
        }
        Section("Window controls") {
            Toggle("Snap windows at screen edges", isOn: $preferences.snapEdges)
            Toggle("Use OwlGlass for minimize buttons and ⌘M", isOn: $preferences.minimizeButtons)
            if app.minimizeButtons.unavailable {
                Text("Couldn’t enable the yellow minimize buttons. Turn this setting off and on to retry.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func changeLogin(_ enabled: Bool) {
        loginError = nil
        Task {
            do {
                if enabled { try SMAppService.mainApp.register() } else { try await SMAppService.mainApp.unregister() }
            } catch {
                loginError = error.localizedDescription
            }
            login = SMAppService.mainApp.status
        }
    }
}

extension SettingsView {
    @ViewBuilder private var search: some View {
        Section {
            Text(
                "The launcher uses Spotlight to find files and folders by name. If a folder is missing, check its access below."
            )
        } header: {
            Text("Launcher search")
        }
        Section("Folder access") {
            ForEach(SearchFolder.allCases, id: \.self) { folder in
                LabeledContent {
                    if checking == folder {
                        ProgressView().controlSize(.small)
                    } else {
                        if allowed.contains(folder) {
                            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        Button(allowed.contains(folder) || errors[folder] != nil ? "Check Again" : "Allow Access…") {
                            request(folder)
                        }
                        .disabled(checking != nil)
                        .accessibilityLabel("Check access to \(folder.rawValue)")
                    }
                } label: {
                    Label(folder.rawValue, systemImage: "folder")
                    if let error = errors[folder] { Text(error).foregroundStyle(.secondary) }
                }
            }
        }
        Section {
            Button("Open Files & Folders Settings…") {
                NSWorkspace.shared.openPrivacySettings("FilesAndFolders")
            }
        } footer: {
            Text(
                "If you declined a request, enable the folder under OwlGlass in System Settings, then search again."
            )
        }
    }

    private func request(_ folder: SearchFolder) {
        guard checking == nil else { return }
        checking = folder
        allowed.remove(folder)
        errors[folder] = nil
        Task {
            defer { checking = nil }
            do {
                try await SearchFolder.requestAccess(to: folder.url)
                allowed.insert(folder)
            } catch let error as POSIXError where error.code == .EPERM || error.code == .EACCES {
                errors[folder] = "Access denied. Check System Settings."
            } catch {
                errors[folder] = error.localizedDescription
            }
        }
    }
}

private struct DashboardSettings: View {
    let app: OwlGlassController
    private var options = DashboardPreferences()

    var body: some View {
        @Bindable var preferences = app.preferences
        Section("Clock") {
            Toggle("Show clock and dashboard", isOn: $preferences.clock)
            LabeledContent("Greeting name") {
                TextField("Greeting name", text: options.$name, prompt: Text(DashboardPreferences.firstName))
                    .labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 180)
            }
        }
        Section("Dashboard cards") {
            Picker("Media player", selection: options.$player) {
                ForEach(PlayerChoice.allCases, id: \.self) { Text($0.rawValue) }
            }
            .help("Automatic follows Now Playing. Music and Spotify use Automation for direct control.")
            Toggle("CPU usage and memory pressure", isOn: options.$systemActivity)
            Toggle("Timers and Pomodoro", isOn: options.$timers)
                .disabled(app.timer.countdown != nil)
            Toggle("Reminders", isOn: options.$reminders)
            Toggle("Calendar", isOn: options.$events)
        }
        Section("Calendar and reminder access") {
            AgendaAccessSettings()
        }
    }
}

private struct AboutView: View {
    @Bindable var updates: UpdateChecker
    private let repository = OwlGlassRelease.repository
    private let command = "brew upgrade --cask owlglass"

    private var version: String {
        let bundle = Bundle.main
        let release = OwlGlassRelease.installed?.version ?? "—"
        guard let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
            return "Version \(release)"
        }
        return "Version \(release) (\(build))"
    }

    var body: some View {
        Section {
            HStack(spacing: 16) {
                OwlGlassIcon(size: 72).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("OwlGlass").font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Text(version).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .padding(.vertical, 6)
            LabeledContent("Author", value: "Nadim Kobeissi").textSelection(.enabled)
            LabeledContent("Source") {
                Link("github.com/nadimkobeissi/owlglass", destination: repository)
                    .accessibilityLabel("OwlGlass on GitHub")
            }
        }
        Section("Updates") {
            Toggle("Check automatically", isOn: $updates.automatic)
                .help("Check GitHub at every launch and daily while OwlGlass is running.")
            HStack {
                switch updates.state {
                case .idle: EmptyView()
                case .checking: Text("Checking GitHub…").foregroundStyle(.secondary)
                case .current: Label("OwlGlass is up to date.", systemImage: "checkmark.circle")
                case .failed: Text("Couldn’t check GitHub. Try again later.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check for Updates") { Task { await updates.check() } }
                    .disabled(updates.state == .checking)
            }
            if let release = updates.available { instructions(for: release) }
        }
    }

    private func instructions(for release: OwlGlassRelease) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("OwlGlass \(release.version) is available").font(.headline)
                Spacer()
                Link(updates.usesHomebrew ? "Release Notes" : "Download on GitHub", destination: release.page)
            }
            if updates.usesHomebrew {
                Text("Quit OwlGlass to restore the Dock, then run this command in Terminal.")
                HStack {
                    Text(command).monospaced().textSelection(.enabled)
                    Spacer()
                    Button("Copy Command", systemImage: "doc.on.doc") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(command, forType: .string)
                    }
                    .labelStyle(.iconOnly)
                    .help("Copy Homebrew command")
                }
            } else {
                Text(
                    "Unzip the download. Quit OwlGlass to restore the Dock before replacing the app in Applications."
                )
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

extension ShortcutAction {
    fileprivate var symbol: String {
        switch self {
        case .launcher: "magnifyingglass"
        case .left: "rectangle.lefthalf.filled"
        case .right: "rectangle.righthalf.filled"
        case .fill: "rectangle.inset.filled"
        }
    }
}

private struct ShortcutSettings: View {
    let app: OwlGlassController
    private var shortcuts: GlobalShortcuts { app.shortcuts }

    var body: some View {
        @Bindable var preferences = app.preferences
        Section {
            Toggle("Use ⌥1–9 for taskbar items", isOn: $preferences.numberShortcuts)
        } header: {
            Text("Taskbar")
        } footer: {
            Text(
                "Count from the left on the display under the pointer. Repeat to cycle through a group."
            )
        }

        Section {
            ForEach(ShortcutAction.allCases, id: \.self) { command in
                HStack {
                    Label(command.title, systemImage: command.symbol)
                    Spacer()
                    Button {
                        shortcuts.record(command)
                    } label: {
                        Text(
                            shortcuts.recording == command
                                ? "Press keys…" : shortcuts.keys[command]?.description ?? "Record…"
                        )
                        .monospaced().frame(minWidth: 100)
                    }
                    .buttonStyle(.bordered)
                    .tint(shortcuts.recording == command ? .accentColor : nil)
                    .accessibilityLabel("Record shortcut for \(command.title)")
                    .accessibilityValue(shortcuts.keys[command]?.description ?? "Unassigned")
                    Button("Clear", systemImage: "xmark.circle.fill") { shortcuts.clear(command) }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .disabled(shortcuts.keys[command] == nil)
                        .accessibilityLabel("Clear shortcut for \(command.title)")
                        .help("Clear shortcut for \(command.title)")
                }
            }
            Button("Restore Default Shortcuts") { shortcuts.reset() }
            if let message = shortcuts.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Launcher and window shortcuts")
        } footer: {
            Text(
                shortcuts.recording != nil
                    ? "Press a combination with Control, Option, or Command. Escape cancels. Delete clears the shortcut."
                    : "Click a shortcut to change it. Configure ⌘Tab and ⌘M in Windows.")
        }
    }
}
