// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

@Suite("OwlGlass upgrades")
struct UpgradeTests {
    @Test(arguments: ["halfShortcuts", "snapShortcuts"])
    func keepsCustomizedAndClearedShortcuts(key: String) throws {
        let suite = "com.nadimkobeissi.owlglass.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Only add defaults for new actions, and never steal a customized shortcut.
        let original = ShortcutBindings()
        let custom = try #require(original.launcher)
        defaults.set(try JSONEncoder().encode(["right": custom]), forKey: key)
        var keys = ShortcutBindings.load(from: defaults)
        #expect(keys.right == custom)
        #expect(keys.left == nil)
        #expect(keys.launcher == nil)
        #expect(keys.fill == (key == "halfShortcuts" ? original.fill : nil))

        keys.right = nil
        keys.launcher = original.left
        keys.save(to: defaults)
        #expect(ShortcutBindings.load(from: defaults) == keys)
    }

    @Test func importsOnlyAppPreferencesAndOnlyOnce() throws {
        let suite = "com.nadimkobeissi.owlglass.tests.\(UUID().uuidString)"
        let legacy = suite + ".previous"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: legacy)
            defaults.removePersistentDomain(forName: suite)
        }
        let pins = ["/Applications/Mail.app", "/Applications/Notes.app"]
        defaults.setPersistentDomain(
            [
                "pins": pins, "appearance": "Light", "clock": false, "didRequestWindowPlacement": true,
            ], forName: legacy)
        defaults.set("Dark", forKey: "appearance")

        LegacyInstallation.migratePreferences(into: defaults, from: legacy)
        #expect(defaults.stringArray(forKey: "pins") == pins)
        #expect(defaults.string(forKey: "appearance") == "Dark")
        #expect(defaults.object(forKey: "clock") as? Bool == false)
        #expect(defaults.object(forKey: "didRequestWindowPlacement") == nil)

        defaults.removeObject(forKey: "pins")
        LegacyInstallation.migratePreferences(into: defaults, from: legacy)
        #expect(defaults.object(forKey: "pins") == nil)
        #expect(defaults.persistentDomain(forName: legacy)?["pins"] as? [String] == pins)
    }

    @Test func refusesRedirectedDockLock() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        let target = folder.appending(path: "other")
        try files.createSymbolicLink(at: folder.appending(path: "Dock.lock"), withDestinationURL: target)
        #expect(throws: POSIXError.self) { _ = try DockSettings.acquireLock(in: folder) }
        #expect(!files.fileExists(atPath: target.path))
    }

    @Test func recoversInterruptedDockSessionAndRespectsExclusiveOwner() throws {
        let files = FileManager.default
        let support = files.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        let old = support.appending(path: LegacyInstallation.folderName, directoryHint: .isDirectory)
        let backup = support.appending(path: "Dock.plist")
        let previous = old.appending(path: "Dock.plist")
        try files.createDirectory(at: support, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: support) }

        #expect(try LegacyInstallation.takeDockLock(in: support, migratingTo: backup) == nil)
        #expect(!files.fileExists(atPath: old.path))
        try files.createDirectory(at: old, withIntermediateDirectories: false)
        let owner = try #require(try LegacyInstallation.takeDockLock(in: support, migratingTo: backup))
        let settings = DockSettings(autoHide: false, delay: nil, minimizeToApp: true)
        let data = try PropertyListEncoder().encode(settings)
        try data.write(to: previous)
        #expect(throws: POSIXError.self) {
            _ = try LegacyInstallation.takeDockLock(in: support, migratingTo: backup)
        }
        #expect(try Data(contentsOf: previous) == data)
        #expect(!files.fileExists(atPath: backup.path))
        try owner.close()

        let acquired = try #require(try LegacyInstallation.takeDockLock(in: support, migratingTo: backup))
        defer { try? acquired.close() }
        #expect(try Data(contentsOf: backup) == data)
        #expect(!files.fileExists(atPath: previous.path))
    }
}
