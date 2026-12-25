// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Darwin

/// A child of the UI process owns the temporary Dock preferences. Its input
/// pipe reaches EOF on normal quit, SIGTERM, and even a crash of the UI.
@MainActor @Observable
final class DockSession {
    private var process: Process?
    private var input: FileHandle?
    private(set) var failed = false

    func start() {
        guard process == nil, let executable = Bundle.main.executableURL else { return }
        failed = false
        let child = Process()
        let pipe = Pipe()
        child.executableURL = executable
        child.arguments = ["--dock-session"]
        child.standardInput = pipe
        child.terminationHandler = { [weak self] task in
            Task { @MainActor in
                guard let self, self.process === task else { return }
                self.failed = true
                self.input = nil
                self.process = nil
            }
        }
        do {
            try child.run()
            process = child
            input = pipe.fileHandleForWriting
            try pipe.fileHandleForWriting.write(contentsOf: Data("start\n".utf8))
        } catch {
            failed = true
            stop()
        }
    }

    func stop() {
        try? input?.close()
        input = nil
        let child = process
        process = nil
        child?.waitUntilExit()
    }

    static func runChild() -> Int32 {
        guard readLine() == "start" else { return 1 }
        do {
            let folder = URL.applicationSupportDirectory.appending(path: "OwlGlass", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let lock = open(folder.appending(path: "Dock.lock").path, O_RDWR | O_CREAT, 0o600)
            guard lock >= 0 else { return 1 }
            defer { close(lock) }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { return 1 }

            // Keep the original values across a power loss or a killed helper.
            let backup = folder.appending(path: "Dock.plist")
            let previousLock = try LegacyInstallation.takeDockLock(
                in: .applicationSupportDirectory, migratingTo: backup)
            defer { try? previousLock?.close() }
            let original: DockSettings
            if FileManager.default.fileExists(atPath: backup.path) {
                original = try PropertyListDecoder().decode(DockSettings.self, from: Data(contentsOf: backup))
            } else {
                original = readDock()
                try PropertyListEncoder().encode(original).write(to: backup, options: .atomic)
            }

            var success = apply(.suppressed)
            if success {
                // A keyboard shortcut or a Dock relaunch can undo auto-hide.
                // Recheck sparingly, stopping on failure instead of retrying a
                // preference that may be managed by the system.
                var pipe = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
                while true {
                    let result = poll(&pipe, 1, 4_000)
                    if result > 0 { break }
                    if result < 0 {
                        if errno == EINTR { continue }
                        success = false
                        break
                    }
                    if !apply(.suppressed) {
                        success = false
                        break
                    }
                }
            }

            if apply(readDock().restoring(original)) {
                try FileManager.default.removeItem(at: backup)
            } else {
                return 1
            }
            return success ? 0 : 1
        } catch {
            NSLog("OwlGlass could not manage Dock preferences: %@", error.localizedDescription)
            return 1
        }
    }

    private static let domain = "com.apple.dock" as CFString

    private static func readDock() -> DockSettings {
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        func value(_ key: String) -> NSNumber? {
            CFPreferencesCopyValue(key as CFString, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
                as? NSNumber
        }
        return DockSettings(
            autoHide: value("autohide")?.boolValue, delay: value("autohide-delay")?.doubleValue,
            minimizeToApp: value("minimize-to-application")?.boolValue)
    }

    private static func apply(_ desired: DockSettings) -> Bool {
        let current = readDock()
        guard current != desired else { return true }
        func write(_ key: String, _ value: NSNumber?) {
            CFPreferencesSetValue(key as CFString, value, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        }
        if current.autoHide != desired.autoHide { write("autohide", desired.autoHide.map(NSNumber.init(value:))) }
        if current.delay != desired.delay { write("autohide-delay", desired.delay.map(NSNumber.init(value:))) }
        if current.minimizeToApp != desired.minimizeToApp {
            write("minimize-to-application", desired.minimizeToApp.map(NSNumber.init(value:)))
        }
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost),
            readDock() == desired
        else { return false }

        // Reload only the logged-in user's system Dock, never unload its service.
        for dock in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock")
        where dock.bundleURL?.path == "/System/Library/CoreServices/Dock.app" && dock.processIdentifier > 1 {
            if kill(dock.processIdentifier, SIGTERM) != 0 && errno != ESRCH { return false }
        }
        return true
    }
}
