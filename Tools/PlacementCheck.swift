// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit

// An independent app that never moves any windows except its own. Read
// the actual bar from WindowServer, without using OwlGlass's layout code.
@MainActor
func taskbarTop(on screen: NSScreen) -> CGFloat? {
    let pids = Set(
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.nadimkobeissi.owlglass")
            .map(\.processIdentifier))
    guard
        let rows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]]
    else { return nil }
    for row in rows {
        guard let pid = row[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
            let bounds = row[kCGWindowBounds as String] as? NSDictionary,
            let frame = CGRect(dictionaryRepresentation: bounds),
            frame.minX == screen.frame.minX, frame.width == screen.frame.width,
            frame.maxY == screen.frame.height, frame.height > 0
        else { continue }
        return screen.frame.maxY - frame.minY
    }
    return nil
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
guard let screen = NSScreen.screens.first, let edge = taskbarTop(on: screen) else {
    print("OwlGlass must be running with a full-width taskbar at the bottom of the main display.")
    exit(2)
}

let window = NSWindow(
    contentRect: .zero, styleMask: [.titled, .miniaturizable, .closable, .resizable],
    backing: .buffered, defer: false)
window.title = "OwlGlass placement check"
window.isReleasedWhenClosed = false
let safe = CGRect(x: 10, y: 180, width: 550, height: 260)
window.setFrame(safe, display: true)
window.makeKeyAndOrderFront(nil)

Task { @MainActor in
    try? await Task.sleep(for: .milliseconds(700))
    var failures = 0
    print("Taskbar top is \(edge) points above the bottom of the screen.")
    @MainActor func check(_ name: String, _ request: CGRect, _ expected: CGRect) async {
        window.setFrame(request, display: true)
        // Check the final placement even if the first AX request succeeded
        // and the app then moved its window back.
        try? await Task.sleep(for: .milliseconds(950))
        let actual = window.frame
        let ok = actual.minY >= edge && actual == expected
        if !ok { failures += 1 }
        print(ok ? "PASS" : "FAIL", name, "actual", actual, "expected", expected)
    }

    let move = CGRect(x: 150, y: 8, width: 540, height: 240)
    let moved = CGRect(x: 150, y: edge, width: 540, height: 240)
    await check("move", move, moved)
    await check("already clear", safe, safe)
    let resize = CGRect(x: safe.minX, y: 0, width: safe.width, height: safe.maxY)
    let resized = CGRect(x: safe.minX, y: edge, width: safe.width, height: safe.maxY - edge)
    await check("resize", resize, resized)
    let wider = CGRect(x: 0, y: 0, width: safe.maxX, height: safe.maxY)
    let anchored = CGRect(x: 0, y: edge, width: safe.maxX, height: safe.maxY - edge)
    await check("bottom-left resize", wider, anchored)
    let visible = screen.visibleFrame
    let filled = CGRect(x: visible.minX, y: edge, width: visible.width, height: visible.maxY - edge)
    await check("fill", visible, filled)
    window.level = .floating
    await check("floating window", move, moved)
    window.level = .statusBar
    await check("status-level window", move, moved)
    window.level = .normal
    for _ in 0..<8 {
        window.setFrame(move, display: true)
        try? await Task.sleep(for: .milliseconds(25))
    }
    await check("repeated moves", move, moved)
    // Overwrite a correction between its AX write and read-back. Even a
    // transient refusal must preserve the height of a movable window.
    for burst in 1...3 {
        window.setFrame(safe, display: true)
        try? await Task.sleep(for: .milliseconds(100))
        for _ in 0..<24 {
            window.setFrame(move, display: true)
            try? await Task.sleep(for: .milliseconds(2 + burst))
        }
        await check("rapid moves \(burst)", move, moved)
    }
    window.close()
    if failures > 0 { print("Check OwlGlass’s Accessibility permission and the measured window frames.") }
    exit(failures == 0 ? 0 : 1)
}
app.run()
