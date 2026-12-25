// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import ApplicationServices

// This test uses Accessibility to control its own windows. macOS services
// those calls inline. Only the fixture runs the probe on AppKit's executor.
extension WindowProbe {
    nonisolated var unownedExecutor: UnownedSerialExecutor { MainActor.sharedUnownedExecutor }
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
        _ = await probe.read(area: area, owner: owner, space: SpaceSnapshot())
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
