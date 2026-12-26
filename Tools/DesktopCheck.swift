// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit

/// A host and two short-lived, separate AppKit processes. Only PIDs created
/// by this test are ever passed to DesktopSession.
@main @MainActor
struct DesktopCheck {
    static func main() {
        let app = NSApplication.shared
        if let n = CommandLine.arguments.dropFirst().first.flatMap(Int.init) {
            app.setActivationPolicy(.regular)
            let rect = CGRect(x: 80 + 340 * n, y: 220, width: 310, height: 190)
            let window = NSWindow(
                contentRect: rect, styleMask: [.titled, .closable, .miniaturizable],
                backing: .buffered, defer: false)
            window.title = "OwlGlass restore check \(n + 1)"
            window.orderFrontRegardless()
            Task {
                try? await Task.sleep(for: .seconds(20))
                exit(0)
            }
            withExtendedLifetime(window) { app.run() }
            return
        }
        app.setActivationPolicy(.accessory)
        Task { exit(await check() ? 0 : 1) }
        app.run()
    }

    private static func onScreen() -> Set<pid_t> {
        let rows =
            CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements],
                kCGNullWindowID) as? [[String: Any]] ?? []
        return Set(
            rows.compactMap { row -> pid_t? in
                guard row[kCGWindowLayer as String] as? Int == 0 else { return nil }
                return row[kCGWindowOwnerPID as String] as? pid_t
            })
    }

    private static func check() async -> Bool {
        var children = [Process]()
        let session = DesktopSession()
        defer {
            session.finish()
            for child in children where child.isRunning { child.terminate() }
        }
        for index in 0..<2 {
            let process = Process()
            process.executableURL = Bundle.main.executableURL
            process.arguments = [String(index)]
            do { try process.run() } catch {
                print(error)
                return false
            }
            children.append(process)
        }
        let pids = children.map(\.processIdentifier)
        let entries = pids.map { pid in
            let app = RunningApp(id: pid, name: "Fixture", url: nil, hidden: false)
            let window = WindowInfo(
                id: UUID(), title: "Test", frame: nil, minimized: false,
                focused: false, canClose: true)
            return Entry(app: app, window: window, active: false)
        }
        func expect(_ label: String, _ visible: [pid_t], showing: Bool = false) async -> Bool {
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(40))
                if !session.busy, session.showing == showing,
                    onScreen().intersection(pids) == Set(visible)
                {
                    print("PASS", label)
                    return true
                }
            }
            print("FAIL", label)
            return false
        }
        guard await expect("Both fixtures visible", pids) else { return false }
        session.toggle(entries)
        guard await expect("Show Desktop", [], showing: true) else { return false }
        session.toggle([])
        guard await expect("Restore with no visible catalog entries", pids) else { return false }
        session.toggle(entries)
        session.toggle([])
        guard await expect("Rapid double click restores both windows", pids) else { return false }
        session.toggle(entries)
        guard await expect("Hide both before reversing restore", [], showing: true) else { return false }
        session.toggle([])
        session.toggle([])
        guard await expect("Rapid double click during restore keeps desktop visible", [], showing: true) else {
            return false
        }
        session.toggle([])
        guard await expect("Restore the same two windows again", pids) else { return false }
        guard let second = NSRunningApplication(processIdentifier: pids[1]) else { return false }
        second.hide()
        guard await expect("Pre-hidden fixture", [pids[0]]) else { return false }
        session.toggle(entries)
        guard await expect("Hide remaining window", [], showing: true) else { return false }
        session.toggle([])
        guard await expect("Pre-hidden app stays hidden", [pids[0]]) else { return false }
        second.unhide()
        guard await expect("Both fixtures ready again", pids) else { return false }
        session.toggle(entries)
        guard await expect("Hide before quit", [], showing: true) else { return false }
        session.finish()
        return await expect("Restore on quit", pids)
    }
}
