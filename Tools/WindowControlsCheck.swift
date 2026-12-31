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
        // Desktop only tracks regular apps. Accessory apps can keep a
        // restored window off screen even after reporting it as focused.
        app.setActivationPolicy(.regular)
        let delegate = ControlsCheck()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private func check(_ condition: Bool, _ label: String) {
        print(condition ? "PASS" : "FAIL", label)
        if !condition { failures += 1 }
    }

    // AppKit can acknowledge AXMinimized before sibling windows reappear.
    // Let the transition settle before issuing another minimize or restore.
    private func checkVisibility(_ success: Bool, _ label: String, when ready: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(2)
        var consecutive = 0
        repeat {
            try? await Task.sleep(for: .milliseconds(50))
            consecutive = ready() ? consecutive + 1 : 0
        } while consecutive < 4 && ContinuousClock.now < deadline
        check(success && consecutive == 4, label)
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
        indicator.orderOut(nil)

        let rect = CGRect(x: original.minX + 40, y: original.maxY - 112, width: 340, height: 56)
        let banner = NSPanel(contentRect: rect, styleMask: .nonactivatingPanel, backing: .buffered, defer: false)
        banner.isReleasedWhenClosed = false
        first.addChildWindow(banner, ordered: .above)
        banner.orderFront(nil)
        let showingBanner = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let bannerRows) = showingBanner else { exit(2) }
        check(bannerRows.map(\.id) == [window.id], "A nonactivating banner has no taskbar button")
        let confirm = NSButton(title: "Confirm", target: nil, action: nil)
        banner.contentView?.addSubview(confirm)
        banner.defaultButtonCell = confirm.cell as? NSButtonCell
        let prompt = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let promptRows) = prompt else { exit(2) }
        check(promptRows.count == 2, "A short untitled prompt with a default button stays available")
        first.removeChildWindow(banner)
        banner.close()

        let find = FocusableWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        find.title = "Find in page"
        find.isReleasedWhenClosed = false
        first.addChildWindow(find, ordered: .above)
        find.makeKeyAndOrderFront(nil)
        let attached = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let attachedRows) = attached else { exit(2) }
        check(attachedRows.map(\.id) == [window.id], "Focused Find bar has no taskbar button")
        check(attachedRows.first { $0.id == window.id }?.focused == true, "Document stays active during Find")
        let snapped = await probe.snap(.left, in: area, display: nil, window: nil)
        check(
            snapped && first.frame.flipped(primaryTop: display.primaryTop) == area.target(.left, displayID: 1)
                && find.frame.size == rect.size,
            "Keyboard snap during Find moves the document and leaves the control intact")
        first.setFrame(original, display: true)
        find.setFrame(rect, display: true)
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
        first.makeKeyAndOrderFront(nil)
        let inactive = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let inactiveRows) = inactive else { exit(2) }
        check(
            inactiveRows.count == 2 && Set(inactiveRows.map(\.id)) == Set(dialogRows.map(\.id)),
            "An untitled dialog retains its identity when focus returns to the document")
        dialog.title = "Confirm changes"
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
        // The indicator can appear between the last read and a minimize click.
        first.addChildWindow(indicator, ordered: .above)
        indicator.orderFront(nil)
        let hidden = await probe.perform(.minimize, on: window.id)
        await checkVisibility(hidden, "Last window stays out of the Dock with Caps Lock on") {
            NSApp.isHidden && !first.isMiniaturized
        }
        first.removeChildWindow(indicator)
        indicator.close()
        let hiddenOwner = RunningApp(id: pid, name: owner.name, url: nil, hidden: true)
        let state = await probe.read(area: area, owner: hiddenOwner, space: SpaceSnapshot())
        guard case .windows(let rows) = state else { exit(2) }
        check(rows.first?.id == window.id && rows.first?.minimized == true, "OwlGlass retained the minimized window")
        let raised = await probe.perform(.raise, on: window.id)
        await checkVisibility(raised, "Restored single window") { first.isVisible }

        let second = makeWindow("Second test window", x: 480)
        second.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(160))
        let beforeRead = await probe.perform(.minimize, on: window.id)
        await checkVisibility(beforeRead, "Minimize leaves a newly opened sibling visible") {
            second.isVisible && first.isMiniaturized
        }
        let broughtBack = await probe.perform(.raise, on: window.id)
        await checkVisibility(broughtBack, "Restore alongside a newly opened sibling") {
            first.isVisible && second.isVisible
        }
        let created = await probe.read(area: area, owner: owner, space: SpaceSnapshot(), changed: [0])
        guard case .windows(let both) = created else { exit(2) }
        check(
            both.count == 2 && both.contains { $0.id == window.id && !$0.minimized },
            "Unknown notification discovers new windows and keeps the restored window")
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
        await checkVisibility(minimized, "Minimized only the selected window") {
            second.isVisible && first.isMiniaturized
        }
        let restored = await probe.perform(.raise, on: window.id)
        await checkVisibility(restored, "Restored selected window alongside its sibling") {
            second.isVisible && first.isVisible
        }

        // Simulate an app reporting the same window twice on first discovery.
        second.title = first.title
        second.setFrame(first.frame, display: true)
        NSApp.setAccessibilityWindows([first, second, second])
        let fresh = WindowProbe(pid: pid)
        let repeated = await fresh.read(area: area, owner: owner, space: SpaceSnapshot())
        guard case .windows(let unique) = repeated else { exit(2) }
        check(
            unique.count == 2 && Set(unique.map(\.id)).count == 2,
            "Repeated AX elements collapse while matching documents keep distinct buttons")
        second.close()
        first.close()
        exit(failures == 0 ? 0 : 1)
    }
}
