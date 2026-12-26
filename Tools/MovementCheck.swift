// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit

// Report CPU time for the running release only. The driver and WindowServer
// have separate processes. Don't impose a machine-specific pass threshold.
func cpuSeconds(_ pid: pid_t) throws -> Double {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(filePath: "/bin/ps")
    process.arguments = ["-p", String(pid), "-o", "time="]
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    let fields = String(decoding: data, as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":")
    guard process.terminationStatus == 0, !fields.isEmpty else { throw CocoaError(.fileReadUnknown) }
    return try fields.reduce(0.0) { total, part in
        guard let value = Double(part) else { throw CocoaError(.fileReadCorruptFile) }
        return total * 60 + value
    }
}

let app = NSApplication.shared
let changingTitles = CommandLine.arguments.contains("--titles")
app.setActivationPolicy(.regular)
guard
    let owlGlass = NSRunningApplication.runningApplications(withBundleIdentifier: "com.nadimkobeissi.owlglass")
        .first(where: { $0.activationPolicy == .accessory })
else {
    print("Start OwlGlass before running the movement benchmark.")
    exit(2)
}
let windows = (0..<12).map { i in
    let rect = CGRect(x: 95 + i * 8, y: 170 + i * 7, width: 310, height: 190)
    let window = NSWindow(
        contentRect: rect, styleMask: [.titled, .miniaturizable, .resizable, .closable],
        backing: .buffered, defer: false)
    window.title = "OwlGlass movement check \(i + 1)"
    window.isReleasedWhenClosed = false
    window.orderBack(nil)
    return window
}
Task { @MainActor in
    windows[0].setFrameOrigin(CGPoint(x: 90, y: 1))
    try? await Task.sleep(for: .milliseconds(1300))
    // Mini reserves 38 points, the smallest of the taskbar sizes.
    guard windows[0].frame.minY >= 38 else {
        print("Placement check failed. Verify OwlGlass’s Accessibility permission.")
        exit(2)
    }
    do {
        let before = try cpuSeconds(owlGlass.processIdentifier)
        let start = ContinuousClock.now
        for i in 0..<360 {
            if changingTitles {
                windows[0].title = "Title update \(i)"
            } else {
                windows[0].setFrameOrigin(CGPoint(x: 90 + Double(i % 160), y: 194 + Double(i % 55)))
            }
            try await Task.sleep(until: start + .milliseconds((i + 1) * 1000 / 60), clock: .continuous)
        }
        let elapsed = ContinuousClock.now - start
        let seconds = try cpuSeconds(owlGlass.processIdentifier) - before
        let activity = changingTitles ? "title changes" : "moves"
        print(
            "360 \(activity) with 12 windows in", elapsed,
            String(format: "used %.2f seconds of OwlGlass CPU time.", seconds))
        for window in windows { window.close() }
        exit(0)
    } catch {
        print(error)
        exit(1)
    }
}
app.run()
