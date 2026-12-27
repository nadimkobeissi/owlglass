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

    private func run() async {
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
        @MainActor func model() -> BarContents {
            let entries = catalog.entries(apps: apps, front: nil, trusted: true, space: SpaceSnapshot())
            return BarContents(
                screen: screen.frame, density: .compact, titles: true, clock: true,
                needsAccess: false, grouping: true, tasks: entries, pinList: preferences.pinList)
        }
        let bar = BarController(app: controller, screen: screen, contents: model()) { [weak self] items in
            self?.catalog.reorder(items.map(\.id))
        }
        try? await Task.sleep(for: .milliseconds(260))
        guard let window = NSApp.windows.first(where: { $0.title == "OwlGlass Taskbar" }) else { exit(2) }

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
        @MainActor func task(_ i: Int) -> CGFloat { bar.layout.taskX(i) + 15 }
        @MainActor func pin(_ i: Int) -> CGFloat { bar.layout.pinX(i) + 15 }

        check("Task menu offers both pins", menu(task(0)).contains("Pin Window") && menu(task(0)).contains("Pin App"))
        await drag(task(2), task(0))
        check(
            "Reorder via the window catalog",
            bar.contents.visible.map(\.first.title) == ["Maps", "TextEdit", "Preview", "Books"])
        await drag(task(1), 15)
        check(
            "Drag to pin a specific window",
            bar.contents.pins.first?.window?.window?.id == windows[0].id && bar.contents.visible.count == 3)
        await drag(task(1), 15, option: true)
        check(
            "Option-drag to pin an app", bar.contents.pins.first?.url == apps[1].url && bar.contents.visible.count == 3)

        var pressChanged = false
        withObservationTracking {
            _ = bar.pressedPin
        } onChange: {
            MainActor.assumeIsolated { pressChanged = true }
        }
        mouse(.leftMouseDown, at: pin(0))
        check("Pressing an app pin notifies the view", pressChanged && bar.pressedPin == bar.contents.pins.first?.id)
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

        await drag(pin(1), pin(0) - 7)
        check("Reorder mixed pins", bar.contents.pins.first?.id == .window(windows[0].id))
        check("Pin-specific menus", menu(pin(0)).contains("Unpin Window") && menu(pin(1)).contains("Unpin App"))
        await drag(pin(0), task(1))
        check(
            "Return pinned window to a specific slot",
            bar.contents.pins.count == 1
                && bar.contents.visible.map(\.first.title) == ["Maps", "TextEdit", "Preview", "Books"])
        await drag(pin(0), task(1), cancel: true)
        check("Cancel by dragging away", bar.contents.pins.count == 1)
        await drag(pin(0), task(3))
        check("Unpin app", bar.contents.pins.isEmpty)
        await checkLauncherLifecycle(at: bar)
        bar.close()
        await checkPopup()
        await checkDashboardTransition()
        await checkLauncher()
        exit(failures == 0 ? 0 : 1)
    }

    private func checkLauncherLifecycle(at bar: BarController) async {
        controller.togglePopup(.launcher, at: bar)
        defer { controller.dismissPopup() }
        try? await Task.sleep(for: .milliseconds(260))
        guard let panel = NSApp.windows.compactMap({ $0 as? TaskbarPopup }).first(where: \.isVisible),
            let editor = panel.firstResponder as? NSTextView
        else {
            check("Controller presents a focused launcher", false)
            return
        }
        editor.insertText("1+1", replacementRange: editor.selectedRange())
        try? await Task.sleep(for: .milliseconds(40))
        press(kVK_Escape, "\u{1B}", in: panel)
        try? await Task.sleep(for: .milliseconds(80))
        check("Escape dismisses with a pending search", !panel.isVisible && !bar.presenting)
        controller.dismissPopup()
        controller.togglePopup(.launcher, at: bar)
        try? await Task.sleep(for: .milliseconds(160))
        let current = NSApp.windows.compactMap { $0 as? TaskbarPopup }.first(where: \.isVisible)
        check("Reopening starts with an empty search", (current?.firstResponder as? NSTextView)?.string == "")
        controller.togglePopup(.launcher, at: bar)
        check("A second invocation closes the launcher", current?.isVisible == false && !bar.presenting)
    }

    private func press(_ code: Int, _ characters: String, in panel: TaskbarPopup) {
        guard
            let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: false, keyCode: UInt16(code))
        else { exit(2) }
        panel.sendEvent(event)
    }

    private func checkLauncher() async {
        let panel = TaskbarPopup(.launcher)
        let state = LauncherState(app: controller)
        var submitted: SearchHit?
        panel.navigate = state.move
        panel.place(at: CGRect(x: 120, y: 180, width: 440, height: 508))
        panel.host(LauncherView(state: state) { submitted = $0 })
        panel.present()
        defer { panel.close() }
        try? await Task.sleep(for: .milliseconds(260))
        guard let editor = panel.firstResponder as? NSTextView else {
            check("Launcher focuses search on open", false)
            return
        }

        editor.insertText("1+1", replacementRange: editor.selectedRange())
        try? await Task.sleep(for: .milliseconds(60))
        check("Launcher calculates as you type", state.current == .calculation("2"))

        // Simulate a result arriving after the field has installed its submit handler.
        let item = ApplicationItem(url: URL(filePath: "/System/Applications/Preview.app"), name: "1+1")
        controller.preferences.pinList = PinList(applications: [item])
        defer { controller.preferences.pinList = PinList() }
        try? await Task.sleep(for: .milliseconds(100))
        press(kVK_DownArrow, "\u{F701}", in: panel)
        check("Down arrow selects the new result", state.current == .application(item))
        press(kVK_Return, "\r", in: panel)
        try? await Task.sleep(for: .milliseconds(60))
        check("Return submits the highlighted result", submitted == .application(item))
        press(kVK_DownArrow, "\u{F701}", in: panel)
        check("Down wraps to the first result", state.current == .calculation("2"))
        press(kVK_UpArrow, "\u{F700}", in: panel)
        check("Up wraps to the last result", state.current == .application(item))
        editor.selectAll(nil)
        editor.insertText("15% * 80", replacementRange: editor.selectedRange())
        try? await Task.sleep(for: .milliseconds(40))
        check("An edit clears the prior selection", state.current == .calculation("12") && state.selection == nil)
        press(kVK_Return, "\r", in: panel)
        try? await Task.sleep(for: .milliseconds(60))
        check("Return submits the latest calculation", submitted == .calculation("12"))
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
