// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

@Observable @MainActor
final class OwlGlassController: NSObject, NSWindowDelegate {
    let preferences = Preferences()
    let desktop = Desktop()
    let timer = DashboardTimer()
    let dock = DockSession()
    let shortcuts = GlobalShortcuts()
    let switcher = WindowSwitcher()
    let minimizeButtons = MinimizeButtons()
    let updates = UpdateChecker()
    var settingsTab = SettingsView.Tab.taskbar
    @ObservationIgnored private var snapper: DragSnapper?
    private(set) var applications: [ApplicationItem] = []
    @ObservationIgnored private var bars: [Display.ID: BarController] = [:]
    @ObservationIgnored private var settings: NSWindow?
    @ObservationIgnored var preview: NSPanel?
    @ObservationIgnored private var popup: TaskbarPopup?
    @ObservationIgnored private weak var presentingBar: BarController?
    @ObservationIgnored private var discovery: Task<Void, Never>?
    @ObservationIgnored private var lastDiscovery: ContinuousClock.Instant?

    func start() {
        switcher.entries = { [weak self] in self?.desktop.switcherEntries ?? [] }
        switcher.visibleEntries = { [weak self] in self?.desktop.entries ?? [] }
        switcher.activate = { [weak self] entry in
            self?.dismissPopup()
            self?.desktop.select(entry, toggle: false)
        }
        shortcuts.invoke = { [weak self] in self?.handleShortcut($0) }
        shortcuts.start()
        snapper = DragSnapper(desktop: desktop, preferences: preferences)
        snapper?.start()
        desktop.start()
        update()
        dock.start()
        Task { [weak self] in
            await self?.updates.start { release in
                guard let id = self?.desktop.displays.first?.id, let bar = self?.bars[id] else { return }
                UpdateNotice.show(release, above: bar)
            }
        }
    }

    /// Recompute geometry once per observable change. Never resize on every
    /// polling tick or rebuild a panel just because a window title changed.
    private func update() {
        let live = desktop.knownWindowIDs
        if !preferences.pinList.windowIDs.isSubset(of: live) { preferences.pinList.retainWindows(live) }
        let active = withObservationTracking {
            let rows = preferences.mode.rows(on: desktop.displays, buttons: desktop.buttons)
            _ = preferences.appearance
            _ = preferences.numberShortcuts
            _ = preferences.commandTab
            _ = preferences.thumbnails
            _ = shortcuts.recording
            _ = shortcuts.keys
            _ = preferences.minimizeButtons
            _ = desktop.knownWindowIDs
            return rows.map { screen, tasks in
                let contents = BarContents(
                    screen: screen.frame, density: preferences.density,
                    titles: preferences.titles, clock: preferences.clock,
                    grouping: preferences.smartGrouping, tasks: tasks, pinList: preferences.pinList)
                return (screen, contents, desktop.fullScreenDisplays.contains(screen.id))
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }

        let slots = active.map { $0.1.visible.count }.max() ?? 0
        switcher.appearance = preferences.appearance
        switcher.thumbnails = preferences.thumbnails
        switcher.configure(
            enabled: preferences.commandTab && shortcuts.recording == nil
                && !shortcuts.keys.usesCommandTab)
        minimizeButtons.configure(desktop, enabled: preferences.minimizeButtons)
        shortcuts.configure(
            slots: slots, numbers: preferences.numberShortcuts,
            minimize: preferences.minimizeButtons && minimizeTarget != nil)
        desktop.reserve(active.map { $0.1.layout.frame }, trackMinimizeButtons: preferences.minimizeButtons)
        fitSettings()
        for (id, bar) in bars where !active.contains(where: { $0.0.id == id }) {
            if bar === presentingBar { dismissPopup() }
            bar.close()
            bars.removeValue(forKey: id)
        }
        for (screen, contents, covered) in active {
            if let bar = bars[screen.id] {
                bar.update(screen: screen, contents: contents, covered: covered)
                if presentingBar === bar, let popup {
                    if popup.kind == .dashboard && bar.layout.clockWidth == 0 {
                        dismissPopup()
                    } else {
                        position(popup, at: bar)
                    }
                }
            } else {
                bars[screen.id] = BarController(
                    app: self, screen: screen, contents: contents, covered: covered, reorder: desktop.reorder)
            }
        }
    }

    private var minimizeTarget: Entry? {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return desktop.entries.first {
            $0.app.id == front && $0.active && !$0.subdued && $0.window?.minimizeButton != nil
        }
    }

    private func handleShortcut(_ id: Int) {
        if id == GlobalShortcuts.minimizeID {
            if let target = minimizeTarget { desktop.perform(.minimize, entry: target) }
            return
        }
        if id == ShortcutAction.launcher.rawValue {
            openLauncher()
            return
        }
        if let position = ShortcutAction(rawValue: id)?.position {
            desktop.snap(position)
            return
        }
        guard id >= 1, let bar = barUnderPointer, bar.contents.visible.indices.contains(id - 1)
        else { return }
        bar.activate(bar.contents.visible[id - 1], toggle: false)
    }

    private var barUnderPointer: BarController? {
        let point = NSEvent.mouseLocation
        return bars.values.first { $0.screen.frame.contains(point) } ?? desktop.displays.first.flatMap { bars[$0.id] }
    }

    func activatePin(_ pin: ApplicationItem) {
        let matches = desktop.entries.filter { $0.app.item?.bundlePath == pin.bundlePath }
        if let match = matches.first(where: { $0.active }) ?? matches.first(where: { !$0.subdued }) ?? matches.first {
            desktop.select(match, toggle: false)
        } else {
            desktop.launch(pin.url)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        shortcuts.cancel()
    }

    func openLauncher() {
        if let bar = barUnderPointer { togglePopup(.launcher, at: bar) }
    }

    func togglePopup(_ kind: TaskbarPopup.Kind, at bar: BarController) {
        let closing = popup?.kind == kind && presentingBar === bar
        dismissPopup()
        guard !closing else { return }
        bar.dismissPreview()
        bar.presenting = true
        presentingBar = bar
        let panel = TaskbarPopup(kind)
        popup = panel
        panel.dismiss = { [weak self] in self?.dismissPopup() }
        position(panel, at: bar)
        switch kind {
        case .launcher:
            let state = LauncherState(app: self, display: bar.screen.id)
            panel.launcher = state
            panel.host(LauncherView(state: state, open: openResult))
            discoverApplications()
        case .dashboard:
            timer.finishIfDue()
            panel.host(
                DashboardView(
                    timer: timer, presentation: panel.dashboard,
                    openSettings: { [weak self] in self?.showSettings(.dashboard) }
                ) { [weak self, weak panel, weak bar] height in
                    guard let self, let panel, let bar, panel === self.popup, height > 0 else { return }
                    panel.contentHeight = height
                    self.position(panel, at: bar)
                })
        }
        panel.present()
    }

    func openResult(_ hit: SearchHit) {
        switch hit {
        case .window(let entry):
            dismissPopup()
            desktop.select(entry, toggle: false)
        case .application(let item):
            dismissPopup()
            desktop.launch(item.url)
        case .folder(let url), .file(let url): open(url)
        case .calculation(let value): copyResult(value)
        case .command(let command):
            switch command {
            case .settings: showSettings(.taskbar)
            case .folders: showSettings(.search)
            case .shortcuts: showSettings(.shortcuts)
            case .desktop, .restore:
                dismissPopup()
                if desktop.showingDesktop == (command == .restore) { desktop.toggleDesktop() }
            }
        }
    }

    func copyResult(_ value: String) {
        dismissPopup()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }

    private func discoverApplications() {
        if let lastDiscovery, ContinuousClock.now - lastDiscovery < .seconds(30) { return }
        discovery = Task {
            let items = await LauncherIndex.discover()
            guard !Task.isCancelled else { return }
            lastDiscovery = .now
            if applications != items { applications = items }
        }
    }

    private func position(_ panel: TaskbarPopup, at bar: BarController) {
        let visible = bar.screen.visible
        let dashboard = panel.kind == .dashboard
        let availableHeight = max(1, visible.maxY - bar.layout.frame.maxY - 18)
        let height = panel.contentHeight ?? availableHeight
        let size = CGSize(
            width: min(dashboard ? 456 : 440, visible.width - 20),
            height: min(height, availableHeight))
        let center = dashboard ? visible.maxX : visible.minX + size.width / 2
        let frame = bar.popupFrame(size: size, center: center)
        if panel.appearance?.name != preferences.appearance.native?.name {
            panel.appearance = preferences.appearance.native
        }
        panel.place(at: frame)
    }

    func dismissPopup() {
        discovery?.cancel()
        let panel = popup
        popup = nil
        panel?.dismiss = nil
        panel?.launcher = nil
        panel?.dismissPanel()
        presentingBar?.presenting = false
        presentingBar = nil
    }

    func windowDidMove(_ notification: Notification) {
        fitSettings()
    }

    func windowDidResize(_ notification: Notification) {
        fitSettings()
    }

    private func fitSettings() {
        // Our process is excluded from external AX tracking.
        guard let settings, settings.isVisible, !settings.isMiniaturized,
            let destination = desktop.area.fitAppKit(settings.frame),
            destination.origin != settings.frame.origin
        else { return }
        settings.setFrameOrigin(destination.origin)
    }

    func showSettings(_ tab: SettingsView.Tab? = nil) {
        dismissPopup()
        if let tab { settingsTab = tab }
        if settings == nil {
            let controller = NSHostingController(rootView: SettingsView(app: self))
            let window = NSWindow(contentViewController: controller)
            window.title = "OwlGlass Settings"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.collectionBehavior = .moveToActiveSpace
            window.setContentSize(controller.view.fittingSize)
            window.delegate = self
            window.center()
            settings = window
        }
        guard let settings else { return }
        if settings.isMiniaturized { settings.deminiaturize(nil) }
        settings.makeKeyAndOrderFront(nil)
        NSApp.activate()
        fitSettings()
        // Let AppKit finish dismissing the menu or restoring the window before raising it.
        // OwlGlass may still be inactive when opened from a nonactivating panel.
        Task { @MainActor in
            guard settings.isVisible, !settings.isMiniaturized else { return }
            settings.orderFrontRegardless()
        }
    }
}

struct BarMenu: View {
    let app: OwlGlassController

    var body: some View {
        if app.dock.failed {
            Button("Retry Hiding the Dock", systemImage: "arrow.clockwise") { app.dock.start() }
        }
        Button("Open Launcher…", systemImage: "magnifyingglass") { app.openLauncher() }
        Button(app.desktop.showingDesktop ? "Restore Windows" : "Show Desktop", systemImage: "desktopwindow") {
            app.dismissPopup()
            app.desktop.toggleDesktop()
        }
        let hidden = app.desktop.apps.filter(\.hidden)
        if !hidden.isEmpty {
            Menu("Hidden Apps", systemImage: "eye.slash") {
                ForEach(hidden) { item in
                    Button(item.name) {
                        let running = NSRunningApplication(processIdentifier: item.id)
                        running?.unhide()
                        running?.activate()
                    }
                }
                Divider()
                Button("Show All Hidden Apps") {
                    for item in hidden { NSRunningApplication(processIdentifier: item.id)?.unhide() }
                }
            }
        }
        Divider()
        Button("Settings…", systemImage: "gearshape") { app.showSettings() }
            .keyboardShortcut(",")
        if let release = app.updates.available {
            Button("OwlGlass \(release.version) Available…", systemImage: "arrow.down.circle.fill") {
                app.showSettings(.about)
            }
        } else {
            Button("Check for Updates…", systemImage: "arrow.triangle.2.circlepath") {
                app.showSettings(.about)
                Task { await app.updates.check() }
            }
        }
        Divider()
        Button("Quit OwlGlass") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
