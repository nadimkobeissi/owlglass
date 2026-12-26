// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit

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

        @MainActor func drag(_ start: CGFloat, _ end: CGFloat, option: Bool = false, cancel: Bool = false) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                let point = CGPoint(
                    x: type == .leftMouseDown ? start : end, y: type == .leftMouseDown || !cancel ? 23 : -80)
                guard
                    let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: option ? [.option] : [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
                else { exit(2) }
                window.sendEvent(event)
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
        bar.close()
        await checkPopup()
        exit(failures == 0 ? 0 : 1)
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
