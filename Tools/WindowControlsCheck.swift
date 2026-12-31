// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import ApplicationServices

// This test uses Accessibility to control its own windows. macOS services
// those calls inline. Only the fixture runs the probe on AppKit's executor.
extension WindowProbe {
    nonisolated var unownedExecutor: UnownedSerialExecutor { MainActor.sharedUnownedExecutor }
}

// Like Chrome's Find bar, an attached control can take keyboard focus
// while the document remains the app's main window.
private final class FocusableWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { parent == nil }
}

@main @MainActor
final class ControlsCheck: NSObject, NSApplicationDelegate {
    private var failures = 0

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = ControlsCheck()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private func check(_ condition: Bool, _ label: String) {
        print(condition ? "PASS" : "FAIL", label)
        if !condition { failures += 1 }
    }

    private func makeWindow(_ title: String, x: CGFloat) -> NSWindow {
        let rect = CGRect(x: x, y: 180, width: 420, height: 240)
        let window = NSWindow(
            contentRect: rect, styleMask: [.titled, .miniaturizable, .closable, .resizable],
            backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        return window
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { await runChecks() }
    }

    private func runChecks() async {
        guard let screen = NSScreen.screens.first else { exit(2) }
        let display = Display(id: 1, frame: screen.frame, visible: screen.visibleFrame, primaryTop: screen.frame.maxY)
        let bar = CGRect(x: 0, y: 0, width: display.frame.width, height: Density.compact.height)
        let area = WindowArea(displays: [display], barFrames: [bar])
        let first = makeWindow("OwlGlass window controls check", x: 90)
        let original = first.frame
        first.makeKeyAndOrderFront(nil)
        NSApp.activate()
        try? await Task.sleep(for: .milliseconds(300))
        let pid = ProcessInfo.processInfo.processIdentifier
        let probe = WindowProbe(pid: pid)
        let owner = RunningApp(id: pid, name: "Check", url: nil, hidden: false)
        let read = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let windows) = read, let window = windows.first else { exit(2) }

        let nativeButton = first.standardWindowButton(.miniaturizeButton)
        if let nativeButton, let bounds = window.minimizeButton {
            let frame = first.convertToScreen(nativeButton.convert(nativeButton.bounds, to: nil))
            check(bounds.contains(CGPoint(x: frame.midX, y: display.primaryTop - frame.midY)), "Yellow button bounds")
        } else {
            check(false, "Yellow button exposed to Accessibility")
        }

        let disabled = await probe.read(area: area, owner: owner, space: SpaceSnapshot(), trackMinimizeButtons: false)
        guard case .windows(let disabledRows) = disabled else { exit(2) }
        check(disabledRows.first?.id == window.id && disabledRows.first?.minimizeButton == nil, "Disabled hit testing")

        // AppKit exposes the Caps Lock indicator as an untitled, non-key dialog.
        let bubble = CGRect(x: original.minX + 40, y: original.maxY - 112, width: 84, height: 77)
        let indicator = NSWindow(contentRect: bubble, styleMask: .borderless, backing: .buffered, defer: false)
        indicator.setAccessibilitySubrole(.dialog)
        indicator.isReleasedWhenClosed = false
        first.addChildWindow(indicator, ordered: .above)
        indicator.orderFront(nil)
        let capsLock = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let capsRows) = capsLock else { exit(2) }
        check(
            capsRows.map(\.id) == [window.id] && capsRows.first?.focused == true,
            "Caps Lock keeps just the active document button")
        first.removeChildWindow(indicator)
        indicator.close()

        let rect = CGRect(x: original.minX + 40, y: original.maxY - 112, width: 340, height: 56)
        let find = FocusableWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        find.title = "Find in page"
        find.isReleasedWhenClosed = false
        first.addChildWindow(find, ordered: .above)
        find.makeKeyAndOrderFront(nil)
        let attached = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let attachedRows) = attached else { exit(2) }
        check(attachedRows.map(\.id) == [window.id], "Focused Find bar has no taskbar button")
        check(attachedRows.first { $0.id == window.id }?.focused == true, "Document stays active during Find")
        first.removeChildWindow(find)
        first.makeKeyAndOrderFront(nil)
        let separate = await probe.read(area: area, owner: owner, space: SpaceSnapshot(), trackMinimizeButtons: false)
        guard case .windows(let separateRows) = separate else { exit(2) }
        check(
            separateRows.count == 2 && separateRows.contains { $0.title == find.title && !$0.focused },
            "An independent borderless window keeps its own button")
        find.close()

        let dialog = FocusableWindow(contentRect: bubble, styleMask: .titled, backing: .buffered, defer: false)
        dialog.isReleasedWhenClosed = false
        first.addChildWindow(dialog, ordered: .above)
        dialog.makeKeyAndOrderFront(nil)
        let confirmation = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let dialogRows) = confirmation else { exit(2) }
        check(
            dialogRows.count == 2 && dialogRows.filter(\.focused).map(\.title) == [""],
            "An untitled focused dialog keeps its own active button")
        dialog.title = "Confirm changes"
        first.makeKeyAndOrderFront(nil)
        let background = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let backgroundRows) = background else { exit(2) }
        check(
            backgroundRows.count == 2 && backgroundRows.contains { $0.title == dialog.title && !$0.focused },
            "A titled dialog keeps its button after losing focus")
        first.removeChildWindow(dialog)
        dialog.close()
        first.makeKeyAndOrderFront(nil)

        first.setFrameOrigin(CGPoint(x: original.minX, y: 1))
        let corrected = await probe.read(area: area, owner: owner, space: SpaceSnapshot(), afterRelease: true)
        guard case .windows(let correctedRows) = corrected, let nativeButton else { exit(2) }
        let button = first.convertToScreen(nativeButton.convert(nativeButton.bounds, to: nil))
        let point = CGPoint(x: button.midX, y: display.primaryTop - button.midY)
        check(
            first.frame.minY == bar.height && correctedRows.first?.minimizeButton?.contains(point) == true,
            "Hit target follows a placement correction")

        for position in SnapPosition.allCases {
            // Keyboard commands target the focused window without an explicit window or display.
            let id = position == .right || position == .fill ? nil : window.id
            let success = await probe.snap(position, in: area, display: id == nil ? nil : display.id, window: id)
            try? await Task.sleep(for: .milliseconds(65))
            let rect = first.frame
            let actual = CGRect(x: rect.minX, y: display.primaryTop - rect.maxY, width: rect.width, height: rect.height)
            check(success && actual == area.target(position, displayID: 1), position.rawValue)
        }
        first.setFrame(original, display: true)
        let hidden = await probe.perform(.minimize, on: window.id)
        try? await Task.sleep(for: .milliseconds(160))
        check(hidden && NSApp.isHidden && !first.isMiniaturized, "Single window stayed out of the Dock")
        let hiddenOwner = RunningApp(id: pid, name: owner.name, url: nil, hidden: true)
        let state = await probe.read(area: area, owner: hiddenOwner, space: SpaceSnapshot())
        guard case .windows(let rows) = state else { exit(2) }
        check(rows.first?.id == window.id && rows.first?.minimized == true, "OwlGlass retained the minimized window")
        let raised = await probe.perform(.raise, on: window.id)
        try? await Task.sleep(for: .milliseconds(180))
        check(raised && first.isVisible, "Restored single window")

        let second = makeWindow("Second test window", x: 480)
        second.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(160))
        let created = await probe.read(area: area, owner: owner, space: SpaceSnapshot(), changed: [0])
        guard case .windows(let both) = created else { exit(2) }
        check(both.count == 2 && both.contains { $0.id == window.id }, "Unknown notification discovers new windows")
        var elements: CFTypeRef?
        guard
            AXUIElementCopyAttributeValue(
                AXUIElementCreateApplication(pid), kAXWindowsAttribute as CFString, &elements) == .success,
            let windows = elements as? [AXUIElement]
        else { exit(2) }
        first.title = "Renamed during tracking"
        let refreshed = await probe.read(
            area: area, owner: owner, space: SpaceSnapshot(), changed: Set(windows.map { CFHash($0) }))
        guard case .windows(let renamed) = refreshed else { exit(2) }
        check(
            renamed.count == 2 && renamed.contains { $0.id == window.id && $0.title == first.title },
            "Targeted notification preserves window identity")
        let minimized = await probe.perform(.minimize, on: window.id)
        try? await Task.sleep(for: .milliseconds(360))
        check(minimized && second.isVisible && first.isMiniaturized, "Minimized only the selected window")
        let restored = await probe.perform(.raise, on: window.id)
        try? await Task.sleep(for: .milliseconds(360))
        check(restored && second.isVisible && first.isVisible, "Restored selected window alongside its sibling")
        second.close()
        first.close()
        exit(failures == 0 ? 0 : 1)
    }
}
