// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Carbon.HIToolbox
import Observation

/// Exercise the production panel with AppKit events delivered only to the
/// test window. No global input, other apps, or real user pins are needed.
@main @MainActor
final class TaskbarCheck: NSObject, NSApplicationDelegate {
    private let controller = OwlGlassController()
    private let names = ["TextEdit", "Preview", "Maps", "Books"]
    private var catalog = WindowCatalog()
    private var failures = 0

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = TaskbarCheck()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await run() }
    }

    private func check(_ label: String, _ ok: Bool) {
        print(ok ? "PASS" : "FAIL", label)
        if !ok { failures += 1 }
    }

    // Field-editor and SwiftUI updates can land on different run-loop turns.
    private func wait(until ready: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while !ready() {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(16))
        }
        return true
    }

    private func run() async {
        checkIconAppearance()
        let screen = Display(
            id: 1, frame: CGRect(x: 80, y: 180, width: 900, height: 480),
            visible: CGRect(x: 80, y: 180, width: 900, height: 480), primaryTop: 900)
        let apps = names.enumerated().map { index, name in
            RunningApp(
                id: pid_t(900000 + index), name: name,
                url: URL(filePath: "/System/Applications/\(name).app"), hidden: false)
        }
        let preferences = controller.preferences
        preferences.pinList = PinList()
        let windows = apps.map {
            WindowInfo(
                id: UUID(), title: $0.name, frame: nil, minimized: false,
                focused: false, canClose: true)
        }
        for (app, window) in zip(apps, windows) {
            catalog.update(.windows([window]), for: app.id)
        }
        await checkSwitcher(apps: apps, windows: windows)
        @MainActor func model() -> BarContents {
            let entries = catalog.entries(apps: apps, front: nil, space: SpaceSnapshot())
            return BarContents(
                screen: screen.frame, density: .compact, titles: true, clock: true,
                grouping: true, tasks: entries, pinList: preferences.pinList)
        }
        let bar = BarController(app: controller, screen: screen, contents: model()) { [weak self] items in
            self?.catalog.reorder(items.map(\.id))
        }
        try? await Task.sleep(for: .milliseconds(260))
        guard let window = NSApp.windows.first(where: { $0.title == "OwlGlass Taskbar" }) else { exit(2) }
        check(
            "Taskbar follows desktops and stays out of full-screen Spaces",
            window.collectionBehavior.contains([.canJoinAllSpaces, .stationary, .fullScreenNone])
                && window.collectionBehavior.isDisjoint(with: [.canJoinAllApplications, .fullScreenAuxiliary]))
        bar.update(screen: screen, contents: model(), covered: true)
        bar.update(screen: screen, contents: model(), covered: true)
        check("Taskbar stays hidden through updates during borderless playback", !window.isVisible)
        bar.update(screen: screen, contents: model())
        check("Taskbar returns after playback", window.isVisible)
        await checkTaskPreviews(at: bar)

        @MainActor func mouse(_ type: NSEvent.EventType, at x: CGFloat, y: CGFloat = 23, option: Bool = false) {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: y), modifierFlags: option ? [.option] : [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { exit(2) }
            window.sendEvent(event)
        }
        @MainActor func drag(_ start: CGFloat, _ end: CGFloat, option: Bool = false, cancel: Bool = false) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                let down = type == .leftMouseDown
                mouse(type, at: down ? start : end, y: down || !cancel ? 23 : -80, option: option)
                try? await Task.sleep(for: .milliseconds(50))
            }
            bar.update(screen: screen, contents: model())
            try? await Task.sleep(for: .milliseconds(120))
        }
        @MainActor func menu(_ x: CGFloat) -> [String] {
            let menu = bar.contextMenu(at: CGPoint(x: x, y: 23))
            menu.update()
            return menu.items.map(\.title)
        }
        @MainActor func task(_ i: Int) -> CGFloat { bar.contents.taskX(i) + 15 }
        @MainActor func pin(_ i: Int) -> CGFloat { bar.contents.pinX(i) + 15 }

        check("Task menu offers both pins", menu(task(0)).contains("Pin Window") && menu(task(0)).contains("Pin App"))
        await drag(task(2), task(0))
        check(
            "Reorder via the window catalog",
            bar.contents.visible.flatMap(\.entries).map(\.title) == ["Maps", "TextEdit", "Preview", "Books"])
        await drag(task(1), 15)
        check(
            "Drag to pin a specific window",
            bar.contents.pins.first?.id == .pin(.window(windows[0].id)) && bar.contents.unpinned.count == 3)
        await drag(task(1), 15, option: true)
        check(
            "Option-drag replaces the launcher with a regular task in the pin's position",
            bar.contents.pins.first?.id == .task(.window(windows[1].id))
                && bar.contents.visible.count == 4 && bar.contents.unpinned.count == 2)
        check(
            "Open pin offers window controls",
            menu(pin(0)).contains("Close Window") && menu(pin(0)).contains("Unpin App"))

        catalog.update(.windows([]), for: apps[1].id)
        bar.update(screen: screen, contents: model())
        let appPin = preferences.pinList.order.first?.id
        check(
            "Closing the last window restores the launcher", bar.contents.pins.first?.id == appPin.map(BarItem.ID.pin))
        check("Idle pin offers launch", menu(pin(0)).contains("Open Preview") && !menu(pin(0)).contains("Close Window"))

        var pressChanged = false
        withObservationTracking {
            _ = bar.pressedPin
        } onChange: {
            MainActor.assumeIsolated { pressChanged = true }
        }
        mouse(.leftMouseDown, at: pin(0))
        check("Pressing an app pin notifies the view", pressChanged && bar.pressedPin == appPin)
        mouse(.leftMouseDragged, at: pin(0) + 2)
        check("Small movements keep the app pin pressed", bar.pressedPin != nil && bar.drag == nil)
        mouse(.leftMouseUp, at: pin(1))
        check("Releasing outside the pin clears the press", bar.pressedPin == nil)
        mouse(.leftMouseDown, at: pin(1))
        check("Window pins also show a press", bar.pressedPin == .window(windows[0].id))
        mouse(.leftMouseUp, at: pin(1))
        check("Clicking a pin clears its pressed state", bar.pressedPin == nil)
        mouse(.leftMouseDown, at: pin(1))
        mouse(.leftMouseDragged, at: pin(0))
        check("Starting a drag clears the press", bar.drag != nil && bar.pressedPin == nil)
        mouse(.leftMouseUp, at: pin(0), y: -80)

        catalog.update(.windows([windows[1]]), for: apps[1].id)
        bar.update(screen: screen, contents: model())
        check("Reopening restores the task in place", bar.contents.pins.first?.id == .task(.window(windows[1].id)))
        await drag(pin(1), pin(0) - 7)
        check("Reorder mixed pins", bar.contents.pins.first?.id == .pin(.window(windows[0].id)))
        check("Pin-specific menus", menu(pin(0)).contains("Unpin Window") && menu(pin(1)).contains("Unpin App"))
        await drag(pin(0), task(1))
        check(
            "Return pinned window to a specific slot",
            bar.contents.pins.count == 1
                && bar.contents.visible.flatMap(\.entries).map(\.title) == ["Preview", "Maps", "TextEdit", "Books"])
        await drag(pin(0), task(1), cancel: true)
        check("Cancel by dragging away", bar.contents.pins.count == 1)
        await drag(pin(0), task(3))
        check(
            "Unpin app back into the requested slot",
            bar.contents.pins.isEmpty
                && bar.contents.visible.flatMap(\.entries).map(\.title) == ["Maps", "TextEdit", "Books", "Preview"])

        await drag(task(0), 15, option: true)
        await drag(task(2), 15, option: true)
        await drag(pin(1), pin(0))
        check(
            "Dragging a running app persists its pin order",
            Preferences().pinList.applications.map(\.url.path) == [apps[2], apps[1]].compactMap { $0.url?.path }
                && bar.contents.visible.flatMap(\.entries).map(\.title) == ["Maps", "Preview", "TextEdit", "Books"])
        preferences.pinList = PinList()
        bar.update(screen: screen, contents: model())
        await checkLauncherLifecycle(at: bar)
        bar.close()
        await checkPopup()
        await checkDashboardTransition()
        await checkLauncher()
        await checkSettings()
        exit(failures == 0 ? 0 : 1)
    }

    private func checkSettings() async {
        controller.openResult(.command(.folders))
        guard let window = NSApp.windows.first(where: { $0.title == "OwlGlass Settings" }) else { exit(2) }
        defer { window.close() }
        check("Folder Access opens Search settings", window.isVisible && controller.settingsTab == .search)
        controller.openResult(.command(.shortcuts))
        check("Keyboard Shortcuts opens the recorder section", controller.settingsTab == .shortcuts)
        let size = window.frame.size
        for tab in SettingsView.Tab.allCases {
            controller.showSettings(tab)
            try? await Task.sleep(for: .milliseconds(50))
            check(
                "\(tab.rawValue) opens in the same settings window",
                controller.settingsTab == tab && window.isVisible && window.frame.size == size
                    && NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil) != nil)
        }
    }

    private var preview: NSWindow? {
        NSApp.windows.first { $0 is GlassPanel && $0.isVisible && $0.ignoresMouseEvents }
    }

    private func checkTaskPreviews(at bar: BarController) async {
        let entries = bar.contents.visible.flatMap(\.entries)
        defer { bar.dismissPreview() }
        bar.preview(entries[0], x: 200, hovering: true)
        try? await Task.sleep(for: .milliseconds(180))
        check("First task preview waits for a deliberate hover", preview == nil)
        guard await wait(until: { preview != nil }), let card = preview else {
            check("Task preview opens", false)
            return
        }
        bar.preview(entries[0], x: 200, hovering: false)
        try? await Task.sleep(for: .milliseconds(25))
        check("Preview bridges the gap between buttons", preview === card)
        bar.preview(entries[1], x: 420, hovering: true)
        bar.preview(entries[0], x: 200, hovering: false)
        try? await Task.sleep(for: .milliseconds(200))
        check(
            "The same panel moves promptly to the next task despite a late exit",
            preview === card && card.frame.midX == bar.layout.frame.minX + 420)
        bar.preview(entries[1], x: 420, hovering: false)
        check("Leaving the taskbar dismisses the preview", await wait { preview == nil })
        bar.preview(entries[0], x: 200, hovering: true)
        try? await Task.sleep(for: .milliseconds(180))
        check("Returning to the bar restores the initial delay", preview == nil)
        bar.preview(entries[0], x: 200, hovering: false)
        try? await Task.sleep(for: .milliseconds(310))
        check("A cancelled hover never opens a card", preview == nil)
    }

    private func checkSwitcher(apps: [RunningApp], windows: [WindowInfo]) async {
        let switcher = WindowSwitcher()
        defer { switcher.stop() }
        var live = zip(apps, windows).map { Entry(app: $0, window: $1, active: $0 == apps[0]) }
        let long = WindowInfo(
            id: windows[2].id, title: String(repeating: "A long document title ", count: 8),
            frame: nil, minimized: false, focused: false, canClose: true)
        live[2] = Entry(app: apps[2], window: long, active: false)
        var picks = [Entry.ID]()
        switcher.entries = { live }
        switcher.activate = { picks.append($0.id) }

        @discardableResult
        func key(_ code: Int, _ flags: CGEventFlags = .maskCommand) -> Bool {
            let down = switcher.handle(.keyDown, code: code, flags: flags)
            let up = switcher.handle(.keyUp, code: code, flags: flags)
            return down && up
        }
        func release() {
            _ = switcher.handle(.flagsChanged, code: kVK_Command, flags: [])
        }
        func mouse(_ type: NSEvent.EventType, in panel: NSPanel, at point: CGPoint) {
            guard
                let event = NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { exit(2) }
            panel.sendEvent(event)
        }

        check("Option-Tab passes through", !key(kVK_Tab, .maskAlternate) && switcher.cycle == nil)
        check("Command-Tab selects the previous window immediately", key(kVK_Tab) && switcher.cycle?.index == 1)
        release()
        key(kVK_Tab)
        release()
        check("Rapid taps alternate before AX catches up", await wait { picks == [live[1].id, live[0].id] })
        try? await Task.sleep(for: .milliseconds(160))
        check("Quick taps never show the switcher", switcher.panel == nil)

        key(kVK_Tab, [.maskCommand, .maskShift])
        _ = switcher.handle(.flagsChanged, code: kVK_Shift, flags: .maskCommand)
        check("Releasing Shift keeps the reverse selection", switcher.cycle?.selected.id == live.last?.id)
        check("Holding Command shows the switcher", await wait { switcher.panel?.isVisible == true })
        guard let panel = switcher.panel else { return }
        check(
            "Switcher stays nonactivating and can cover full-screen apps",
            !panel.canBecomeKey && panel.collectionBehavior.contains([.canJoinAllApplications, .fullScreenAuxiliary]))
        mouse(.mouseMoved, in: panel, at: CGPoint(x: 200, y: 80))
        try? await Task.sleep(for: .milliseconds(260))
        check("A complete switcher footer needs no card", switcher.hovered == live[1].id && preview == nil)
        mouse(.mouseMoved, in: panel, at: CGPoint(x: panel.frame.width / 2 + 64, y: 80))
        check("Hover selects without activating", switcher.cycle?.selected.id == live[2].id && picks.count == 2)
        check("A truncated switcher title still gets a hover card", await wait { preview != nil })
        key(kVK_RightArrow)
        try? await Task.sleep(for: .milliseconds(50))
        check("Keyboard continues from hovered window", switcher.cycle?.index == 3 && preview == nil)
        key(kVK_RightArrow)
        check("Arrow keys wrap around", switcher.cycle?.index == 0)
        mouse(.mouseMoved, in: panel, at: CGPoint(x: 200, y: 80))
        key(kVK_Escape)
        release()
        check("Escape cancels a hover without switching", await wait { !panel.isVisible && picks.count == 2 })

        key(kVK_Tab)
        key(kVK_Return)
        release()
        check("Return commits only once", await wait { picks.count == 3 && picks.last == live[1].id })
        switcher.stop()
        key(kVK_Tab)
        guard await wait(until: { switcher.panel?.isVisible == true }), let strip = switcher.panel else { exit(2) }
        let point = CGPoint(x: strip.frame.width - 72, y: strip.frame.height / 2)
        mouse(.mouseMoved, in: strip, at: point)
        check("Pointer selects the last tile", switcher.cycle?.selected.id == live[3].id)
        mouse(.leftMouseDown, in: strip, at: point)
        mouse(.leftMouseUp, in: strip, at: point)
        check("Click confirms before releasing Command", await wait { picks.count == 4 && switcher.cycle == nil })
        release()
        check("Clicking a tile picks that window only once", picks.count == 4 && picks.last == live[3].id)
        switcher.stop()
        if CGPreflightScreenCaptureAccess() {
            // The test has no capturable windows. Exercise the thumbnail layout's icon fallback.
            switcher.thumbnails = true
            key(kVK_Tab)
            guard await wait(until: { switcher.panel?.isVisible == true }), let strip = switcher.panel else { exit(2) }
            mouse(.mouseMoved, in: strip, at: CGPoint(x: 100, y: 80))
            check("Thumbnail mode keeps the hover card for short titles", await wait { preview != nil })
            switcher.stop()
            switcher.thumbnails = false
        }
        key(kVK_Tab)
        live.remove(at: 1)
        release()
        await Task.yield()
        check("A closed window cannot redirect a pending switch", picks.count == 4)
        key(kVK_Tab)
        switcher.stop()
        release()
        check("Disabling the switcher cancels a held shortcut", picks.count == 4 && switcher.cycle == nil)
    }

    private func checkIconAppearance() {
        let panel = GlassPanel()
        defer { panel.close() }
        panel.setContentSize(NSSize(width: 32, height: 32))
        let icon = AppIcon(url: URL(filePath: "/System/Applications/Notes.app"), size: 32)

        func snapshot(_ appearance: NSAppearance.Name) -> Data? {
            panel.appearance = NSAppearance(named: appearance)
            panel.glass.layoutSubtreeIfNeeded()
            guard let view = panel.glass.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { return nil }
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return bitmap.representation(using: .png, properties: [:])
        }

        // Compare with a fresh view so this also works with a fixed macOS icon style.
        panel.host(icon)
        let light = snapshot(.aqua)
        let dark = snapshot(.darkAqua)
        panel.host(icon)
        check("Icon switches to dark appearance", dark != nil && dark == snapshot(.darkAqua))
        check("Icon switches to light appearance", light != nil && light == snapshot(.aqua))
    }

    private func checkLauncherLifecycle(at bar: BarController) async {
        func launcher() -> TaskbarPopup? {
            NSApp.windows.compactMap { $0 as? TaskbarPopup }.first(where: \.isVisible)
        }
        controller.togglePopup(.launcher, at: bar)
        defer { controller.dismissPopup() }
        guard await wait(until: { launcher()?.firstResponder is NSTextView }), let panel = launcher(),
            let editor = panel.firstResponder as? NSTextView
        else {
            check("Controller presents a focused launcher", false)
            return
        }
        check(
            "Launcher can open over a full-screen window",
            panel.collectionBehavior.contains([.canJoinAllApplications, .fullScreenAuxiliary]))
        editor.insertText("1+1", replacementRange: editor.selectedRange())
        check("Launcher receives typed text", await wait { panel.launcher?.query == "1+1" })
        press(kVK_Escape, "\u{1B}", in: panel)
        check(
            "Escape clears a pending search",
            await wait {
                panel.isVisible && bar.presenting && panel.launcher?.canClear == false && editor.string.isEmpty
            })
        press(kVK_Escape, "\u{1B}", in: panel)
        check("Escape dismisses an empty launcher", await wait { !panel.isVisible && !bar.presenting })
        controller.togglePopup(.launcher, at: bar)
        check(
            "Reopening starts with an empty search",
            await wait {
                (launcher()?.firstResponder as? NSTextView)?.string == ""
            })
        let current = launcher()
        controller.togglePopup(.launcher, at: bar)
        check("A second invocation closes the launcher", current?.isVisible == false && !bar.presenting)
    }

    private func keyEvent(
        _ code: Int, _ characters: String, in panel: TaskbarPopup, modifiers: NSEvent.ModifierFlags = [],
        type: NSEvent.EventType = .keyDown
    ) -> NSEvent {
        guard
            let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: UInt16(code))
        else { exit(2) }
        return event
    }

    private func press(_ code: Int, _ characters: String, in panel: TaskbarPopup) {
        panel.sendEvent(keyEvent(code, characters, in: panel))
    }

    private func checkLauncher() async {
        let panel = TaskbarPopup(.launcher)
        let state = LauncherState(app: controller)
        var submitted: SearchHit?
        panel.launcher = state
        panel.place(at: CGRect(x: 120, y: 180, width: 440, height: 508))
        panel.host(LauncherView(state: state) { submitted = $0 })
        panel.present()
        defer { panel.close() }
        guard await wait(until: { panel.firstResponder is NSTextView }),
            let editor = panel.firstResponder as? NSTextView
        else {
            check("Launcher focuses search on open", false)
            return
        }

        editor.insertText("1+1", replacementRange: editor.selectedRange())
        check("Launcher calculates as you type", await wait { state.current == .calculation("2") })
        let selectAll = keyEvent(kVK_ANSI_A, "a", in: panel, modifiers: [.command, .capsLock])
        check(
            "Command-A selects the search text with Caps Lock on",
            panel.performKeyEquivalent(with: selectAll) && editor.selectedRange() == NSRange(location: 0, length: 3))

        // Simulate a result arriving after the field has installed its submit handler.
        let item = ApplicationItem(url: URL(filePath: "/System/Applications/Preview.app"), name: "1+1")
        controller.preferences.pinList = PinList(applications: [item])
        defer { controller.preferences.pinList = PinList() }
        check(
            "New results arrive without a query edit",
            await wait {
                state.results.contains { $0.hit == .application(item) }
            })
        press(kVK_DownArrow, "\u{F701}", in: panel)
        check("Down arrow selects the new result", state.current == .application(item))
        func flags(_ modifiers: NSEvent.ModifierFlags) {
            panel.sendEvent(keyEvent(kVK_Command, "", in: panel, modifiers: modifiers, type: .flagsChanged))
        }
        flags([.command, .capsLock])
        check("Command activates the Finder hint with Caps Lock on", state.commandHeld)
        flags([.command, .shift])
        check("Additional shortcut modifiers suppress the Finder hint", !state.commandHeld)
        flags(.command)
        flags([])
        check(
            "Releasing Command restores the default action",
            !state.commandHeld && state.current == .application(item))
        press(kVK_Return, "\r", in: panel)
        check("Return submits the highlighted result", await wait { submitted == .application(item) })
        press(kVK_DownArrow, "\u{F701}", in: panel)
        check("Down wraps to the first result", state.current == .calculation("2"))
        press(kVK_UpArrow, "\u{F700}", in: panel)
        check("Up wraps to the last result", state.current == .application(item))
        editor.selectAll(nil)
        editor.insertText("15% * 80", replacementRange: editor.selectedRange())
        check(
            "An edit clears the prior selection",
            await wait {
                state.current == .calculation("12") && state.selection == nil
            })
        press(kVK_Return, "\r", in: panel)
        check("Return submits the latest calculation", await wait { submitted == .calculation("12") })
        checkLauncherActions(state, item: item)
        state.scope = .apps
        state.query = "1+1"
        check("Apps scope skips calculations and Spotlight", state.current == .application(item) && !state.searching)
        state.scope = .commands
        state.query = "shortcuts"
        check("Commands scope finds settings", state.current == .command(.shortcuts))
        press(kVK_Escape, "\u{1B}", in: panel)
        check("Escape resets the scope and query", !state.canClear && state.scope == .all && state.query.isEmpty)
    }

    private func checkLauncherActions(_ state: LauncherState, item: ApplicationItem) {
        func actions(_ hit: SearchHit) -> Set<String> {
            let menu = state.menu(for: hit)
            menu.update()
            return Set(menu.items.map(\.title))
        }
        let window = WindowInfo(
            id: UUID(), title: "Sample", frame: nil, minimized: false, focused: false, canClose: true)
        let app = RunningApp(id: 900001, name: "Preview", url: item.url, hidden: false)
        let entry = Entry(app: app, window: window, active: false)
        check(
            "Launcher distinguishes window and app pins",
            actions(.window(entry)).isSuperset(of: ["Pin Window", "Unpin App", "Move & Resize", "Close Window"]))
        check(
            "Application actions", actions(.application(item)).isSuperset(of: ["Unpin App", "Open", "Show in Finder"]))
        let file = URL(filePath: #filePath)
        check(
            "File actions",
            actions(.file(file)).isSuperset(of: ["Quick Look", "Open With", "Show in Finder", "Copy Path"]))
        check(
            "Folder actions",
            actions(.folder(file.deletingLastPathComponent())).isSuperset(of: ["Open in Terminal", "Add to Favorites"]))
        check(
            "Calculation actions", actions(.calculation("12")).isSuperset(of: ["Copy Expression", "Copy Result"]))
    }

    private func checkDashboardTransition() async {
        let panel = TaskbarPopup(.dashboard)
        let available = CGRect(x: 120, y: 180, width: 456, height: 420)
        let measured = CGRect(x: 120, y: 180, width: 456, height: 300)
        panel.place(at: available)
        panel.glass.contentView = NSView(frame: panel.glass.bounds)
        panel.present()
        panel.contentHeight = 250
        panel.place(at: CGRect(x: 120, y: 180, width: 456, height: 250))
        panel.contentHeight = measured.height
        panel.place(at: measured)
        check("Dashboard measures while transparent", panel.alphaValue == 0 && !panel.dashboard.active)

        try? await Task.sleep(for: .milliseconds(150))
        check(
            "Dashboard reveals at its measured size without a temporary scrollbar",
            panel.dashboard.active && panel.frame == measured && !panel.dashboard.scrollable)
        panel.contentHeight = 500
        panel.place(at: available)
        check("Late content does not resize the reveal", panel.frame == measured && !panel.dashboard.scrollable)
        try? await Task.sleep(for: .milliseconds(420))
        check("Overflow can scroll after the reveal", panel.frame == available && panel.dashboard.scrollable)
        panel.dismissPanel()
        check("Dismissal stops monitoring and input immediately", !panel.dashboard.active && panel.ignoresMouseEvents)

        let next = TaskbarPopup(.dashboard)
        next.place(at: available)
        next.present()
        next.dismissPanel()
        try? await Task.sleep(for: .milliseconds(250))
        check("Dashboard releases its views after fading out", !panel.isVisible && panel.glass.contentView == nil)
        check("A cancelled opening stays closed", !next.isVisible && !next.dashboard.active)
    }

    private func checkPopup() async {
        let panel = TaskbarPopup(.dashboard)
        defer { panel.close() }
        let initial = CGRect(x: 120, y: 180, width: 240, height: 110)
        let expanded = CGRect(x: 120, y: 180, width: 240, height: 200)
        panel.place(at: initial)
        panel.orderFrontRegardless()
        let layer = panel.glass.layer
        check(
            "Popup clips the glass to its rounded outline",
            layer?.masksToBounds == true && layer?.cornerRadius == panel.glass.cornerRadius
                && layer?.cornerCurve == .continuous)

        panel.place(at: expanded)
        panel.place(at: initial)
        try? await Task.sleep(for: .milliseconds(300))
        check("Immediate resize reversal keeps the latest height", panel.frame == initial)

        panel.place(at: expanded)
        try? await Task.sleep(for: .milliseconds(50))
        let moved = expanded.offsetBy(dx: 80, dy: 20)
        panel.place(at: moved)
        try? await Task.sleep(for: .milliseconds(300))
        check("Moving the popup supersedes an in-flight resize", panel.frame == moved)
    }
}
