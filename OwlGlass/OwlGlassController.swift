// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

@Observable @MainActor
final class OwlGlassController: NSObject, NSWindowDelegate {
    let preferences = Preferences()
    let desktop = Desktop()
    let dock = DockSession()
    let shortcuts = GlobalShortcuts()
    let minimizeButtons = MinimizeButtons()
    @ObservationIgnored private var snapper: DragSnapper?
    private(set) var applications: [ApplicationItem] = []
    @ObservationIgnored private var bars: [Display.ID: BarController] = [:]
    @ObservationIgnored private var settings: NSWindow?
    @ObservationIgnored private var launcher: SearchPanel?
    @ObservationIgnored private weak var presentingBar: BarController?
    @ObservationIgnored private var discovery: Task<Void, Never>?
    @ObservationIgnored private var lastDiscovery: ContinuousClock.Instant?

    func start() {
        shortcuts.invoke = { [weak self] in self?.handleShortcut($0) }
        shortcuts.start()
        snapper = DragSnapper(desktop: desktop, preferences: preferences)
        snapper?.start()
        desktop.start()
        update()
        dock.start()
        desktop.promptForPlacementIfNeeded()
    }

    /// Recompute geometry once per observable change. Never resize on every
    /// polling tick or rebuild a panel just because a window title changed.
    private func update() {
        let live = desktop.knownWindowIDs
        if !preferences.pinList.windowIDs.isSubset(of: live) { preferences.pinList.retainWindows(live) }
        let active = withObservationTracking {
            let screens = desktop.displays
            let visible = preferences.mode == .primary ? Array(screens.prefix(1)) : screens
            _ = preferences.appearance
            _ = preferences.numberShortcuts
            _ = preferences.minimizeButtons
            _ = desktop.knownWindowIDs
            return visible.map { screen in
                let tasks = desktop.buttons.filter { item in
                    preferences.mode != .separate || !desktop.trusted
                        || Display.bestMatch(item.window?.frame, in: screens) == screen.id
                }
                let contents = BarContents(
                    screen: screen.frame, density: preferences.density,
                    titles: preferences.titles, clock: preferences.clock, needsAccess: !desktop.trusted,
                    grouping: preferences.smartGrouping, tasks: tasks, pinList: preferences.pinList)
                return (screen, contents)
            }
        } onChange: { [weak self] in
            Task { @MainActor in self?.update() }
        }

        let slots = active.map { $0.1.layout.pinCount + $0.1.layout.count }.max() ?? 0
        minimizeButtons.configure(desktop, enabled: preferences.minimizeButtons)
        shortcuts.configure(
            slots: slots, numbers: preferences.numberShortcuts, trusted: desktop.trusted,
            minimize: preferences.minimizeButtons && minimizeTarget != nil)
        desktop.reserve(active.map { $0.1.layout.frame })
        fitSettings()
        for (id, bar) in bars where !active.contains(where: { $0.0.id == id }) {
            if bar === presentingBar { dismissLauncher() }
            bar.close()
            bars.removeValue(forKey: id)
        }
        for (screen, contents) in active {
            if let bar = bars[screen.id] {
                bar.update(screen: screen, contents: contents)
                if presentingBar === bar, let launcher { position(launcher, at: bar) }
            } else {
                bars[screen.id] = BarController(app: self, screen: screen, contents: contents, reorder: desktop.reorder)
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
        if let command = SnapCommand(rawValue: id) {
            desktop.snap(command.position)
            return
        }
        guard id >= 1,
            let bar = bars.values.first(where: { $0.screen.frame.contains(NSEvent.mouseLocation) })
                ?? desktop.displays.first.flatMap({ bars[$0.id] })
        else { return }
        dismissLauncher()
        if id <= bar.layout.pinCount {
            bar.activate(.pin(bar.contents.pins[id - 1].id), toggle: false)
        } else {
            let index = id - bar.layout.pinCount - 1
            let visible = bar.contents.visible
            guard visible.indices.contains(index) else { return }
            desktop.select(visible[index].keyboardTarget, toggle: false)
        }
    }

    func activatePin(_ pin: ApplicationItem) {
        let matches = desktop.entries.filter { $0.app.url?.standardizedFileURL == pin.url.standardizedFileURL }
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
        if let bar = bars.values.first(where: { $0.screen.frame.contains(NSEvent.mouseLocation) }) ?? bars.values.first
        {
            toggleLauncher(at: bar)
        }
    }

    func toggleLauncher(at bar: BarController) {
        if launcher != nil {
            dismissLauncher()
            return
        }
        bar.presenting = true
        presentingBar = bar
        let panel = SearchPanel()
        panel.title = "OwlGlass"
        panel.glass.cornerRadius = 28
        panel.level = .popUpMenu
        position(panel, at: bar)
        let state = LauncherState(app: self)
        panel.navigate = state.move
        panel.host(LauncherView(state: state))
        panel.dismiss = { [weak self] in self?.dismissLauncher() }
        launcher = panel
        panel.makeKeyAndOrderFront(nil)
        if let lastDiscovery, ContinuousClock.now - lastDiscovery < .seconds(30) { return }
        discovery = Task {
            let items = await LauncherIndex.discover()
            guard !Task.isCancelled else { return }
            lastDiscovery = .now
            if applications != items { applications = items }
        }
    }

    private func position(_ panel: SearchPanel, at bar: BarController) {
        let size = CGSize(
            width: min(440, bar.screen.visible.width - 20),
            height: min(508, bar.screen.visible.height - bar.layout.frame.height - 44))
        panel.appearance = preferences.appearance.native
        panel.setFrame(bar.popupFrame(size: size, center: bar.layout.frame.minX + size.width / 2), display: true)
    }

    func dismissLauncher() {
        discovery?.cancel()
        let panel = launcher
        launcher = nil
        panel?.dismiss = nil
        panel?.navigate = nil
        panel?.orderOut(nil)
        panel?.glass.contentView = nil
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

    func showSettings() {
        dismissLauncher()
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
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
        fitSettings()
    }
}

struct BarMenu: View {
    let app: OwlGlassController

    var body: some View {
        if app.dock.failed {
            Button("Retry Hiding the Dock", systemImage: "arrow.clockwise") { app.dock.start() }
        }
        Button("Search Windows and Apps…", systemImage: "magnifyingglass") { app.openLauncher() }
        Button(app.desktop.showingDesktop ? "Restore Windows" : "Show Desktop", systemImage: "desktopwindow") {
            app.dismissLauncher()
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
        Divider()
        Button("Quit OwlGlass") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
