// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import ServiceManagement
import SwiftUI

struct AccessView: View {
    let desktop: Desktop

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            OwlGlassIcon(size: 48, use: .launcher)
            Text("Keep windows above the bar").font(.title2.bold())
            Text(
                "Turn on OwlGlass in Privacy & Security › Accessibility. macOS requires permission to move and resize other apps’ windows."
            )
            .fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings…") { desktop.requestAccessibility() }
                .controlSize(.large).buttonStyle(.glassProminent)
                .padding(.top, 4)
            Divider()
            Text("If OwlGlass is missing, drag it from Finder into the Accessibility list.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Show OwlGlass in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            }
            .buttonStyle(.link)
        }
        .padding(22)
        .frame(width: 320)
    }
}

struct SettingsView: View {
    private enum Tab: String, CaseIterable {
        case general = "General"
        case shortcuts = "Shortcuts"
        case about = "About"
    }

    let app: OwlGlassController
    @State private var login = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var selection = Tab.general

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings", selection: $selection) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 306)
            .padding(.vertical, 12)
            switch selection {
            case .general: general
            case .shortcuts: ShortcutSettings(app: app)
            case .about: AboutView()
            }
        }
        .frame(width: 510, height: 610)
        .onChange(of: selection) { app.shortcuts.cancel() }
    }

    private var general: some View {
        @Bindable var preferences = app.preferences
        return Form {
            Section {
                HStack(spacing: 14) {
                    OwlGlassIcon(size: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.desktop.trusted ? "Window tracking is on" : "Running apps only")
                            .font(.headline)
                        Text(
                            app.desktop.trusted
                                ? "OwlGlass fits windows above the taskbar."
                                : "Allow Accessibility to fit windows above the bar."
                        )
                        .foregroundStyle(.secondary).font(.callout)
                    }
                    Spacer()
                    if !app.desktop.trusted {
                        Button("Enable…") { app.desktop.requestAccessibility() }
                            .buttonStyle(.glassProminent)
                    } else {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.title2)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("Taskbar") {
                Picker("Size", selection: $preferences.density) {
                    ForEach(Density.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Picker("Appearance", selection: $preferences.appearance) {
                    ForEach(Appearance.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                Picker("Displays", selection: $preferences.mode) {
                    ForEach(DisplayMode.allCases, id: \.self) { Text($0.rawValue) }
                }
                Toggle("Show window titles", isOn: $preferences.titles)
                Toggle("Show clock and dashboard", isOn: $preferences.clock)
                Toggle("Group windows when space is limited", isOn: $preferences.smartGrouping)
                Toggle("Snap windows at screen edges", isOn: $preferences.snapEdges)
                    .disabled(!app.desktop.trusted)
                Toggle("Use OwlGlass for minimize buttons and ⌘M", isOn: $preferences.minimizeButtons)
                    .disabled(!app.desktop.trusted)
                if app.minimizeButtons.unavailable {
                    Text("macOS couldn’t enable yellow button handling. Toggle the setting to retry.")
                        .foregroundStyle(.secondary)
                }
                if app.dock.failed {
                    LabeledContent("Couldn’t hide the Dock") {
                        Button("Retry") { app.dock.start() }
                    }
                } else {
                    LabeledContent("macOS Dock", value: "Hidden until OwlGlass quits")
                }
            }
            Section {
                Toggle(isOn: $preferences.thumbnails) {
                    Text("Show window thumbnails on hover")
                    Text("Uses Screen Recording access for a single preview. Images stay in memory.")
                }
                .disabled(!app.desktop.trusted)
                if preferences.thumbnails && !app.desktop.canCapture {
                    Button("Allow Screen Recording…") { app.desktop.requestCapture() }
                        .disabled(!app.desktop.trusted)
                }
                Toggle(
                    "Open at login",
                    isOn: Binding(
                        get: { login == .enabled || login == .requiresApproval },
                        set: { enabled in changeLogin(enabled) }
                    ))
                if login == .requiresApproval {
                    Button("Review Login Items…") { SMAppService.openSystemSettingsLoginItems() }
                }
                if let loginError { Text(loginError).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .onChange(of: preferences.thumbnails, initial: true) { _, enabled in
            if enabled { app.desktop.checkCaptureAccess() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            login = SMAppService.mainApp.status
            if preferences.thumbnails { app.desktop.checkCaptureAccess() }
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

private struct AboutView: View {
    private static let repository = URL(string: "https://github.com/nadimkobeissi/owlglass")!

    private var version: String {
        let bundle = Bundle.main
        let release = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        guard let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String else {
            return "Version \(release)"
        }
        return "Version \(release) (\(build))"
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            OwlGlassIcon(size: 116)
                .accessibilityHidden(true)
            Text("OwlGlass")
                .font(.system(size: 28, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 21)
            Text(version)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .padding(.top, 4)
            VStack(spacing: 12) {
                HStack {
                    Text("Author").foregroundStyle(.secondary)
                    Spacer()
                    Text("Nadim Kobeissi").textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                Divider()
                HStack {
                    Text("Source").foregroundStyle(.secondary)
                    Spacer()
                    Link(destination: Self.repository) {
                        HStack(spacing: 4) {
                            Text("github.com/nadimkobeissi/owlglass")
                            Image(systemName: "arrow.up.right").font(.caption).accessibilityHidden(true)
                        }
                    }
                    .accessibilityLabel("OwlGlass on GitHub")
                    .help(Self.repository.absoluteString)
                }
            }
            .padding(16)
            .frame(width: 388)
            .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 14))
            .padding(.top, 30)
            Spacer()
        }
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension SnapCommand {
    fileprivate var symbol: String {
        switch self {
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
        Form {
            Section {
                Toggle("Use ⌥1–9 for taskbar items", isOn: $preferences.numberShortcuts)
            } header: {
                Text("Taskbar")
            } footer: {
                Text(
                    "Count from the left, starting with pinned apps on the display under the pointer. Press a group’s shortcut again to cycle through its windows."
                )
            }

            Section {
                ForEach(SnapCommand.allCases, id: \.self) { command in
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
                Text("Move the focused window")
            } footer: {
                Text(
                    shortcuts.recording != nil
                        ? "Press a combination with Control, Option, or Command. Escape cancels. Delete clears the shortcut."
                        : "Click a shortcut to change it. Windows fit above the taskbar on their own display.")
            }
            if !app.desktop.trusted {
                Button("Enable Accessibility for Window Snapping…") { app.desktop.requestAccessibility() }
            }
        }
        .formStyle(.grouped)
        .onDisappear { shortcuts.cancel() }
    }
}
