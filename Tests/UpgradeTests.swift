// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

@Suite("OwlGlass upgrades")
struct UpgradeTests {
    @Test func launcherDefaultAndSavedOverridesSurviveUpgrades() throws {
        let suite = "com.nadimkobeissi.owlglass.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let launcher = try #require(ShortcutBindings().launcher)
        #expect(launcher.description == "⌥Space")
        #expect(ShortcutAction.launcher.position == nil)
        #expect(ShortcutBindings.load(from: defaults).launcher == launcher)
        let custom = try #require(Shortcut.recorded(code: 0, flags: [.control, .option], text: "a"))
        defaults.set(try JSONEncoder().encode(["right": custom]), forKey: "snapShortcuts")
        var keys = ShortcutBindings.load(from: defaults)
        #expect(keys.launcher == launcher)
        #expect(keys.left == nil && keys.right == custom && keys.fill == nil)
        #expect(keys.conflict(for: launcher, command: .left, numbers: true) != nil)
        #expect(keys.conflict(for: custom, command: .launcher, numbers: true) != nil)
        #expect(keys.conflict(for: .number(0), command: .launcher, numbers: true) != nil)
        #expect(keys.conflict(for: launcher, command: .launcher, numbers: true) == nil)

        keys[.launcher] = nil
        keys.save(to: defaults)
        #expect(ShortcutBindings.load(from: defaults) == keys)
        keys[.launcher] = ShortcutBindings().left
        keys.save(to: defaults)
        #expect(ShortcutBindings.load(from: defaults) == keys)
    }

    @Test func existingOptionSpaceBindingWinsOverLauncherDefault() throws {
        let suite = "com.nadimkobeissi.owlglass.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let space = try #require(ShortcutBindings().launcher)
        defaults.set(try JSONEncoder().encode(["fill": space]), forKey: "snapShortcuts")
        let keys = ShortcutBindings.load(from: defaults)
        #expect(keys.launcher == nil)
        #expect(keys.fill == space)
    }

    @Test func addsFillWithoutResettingCustomOrClearedShortcuts() throws {
        let suite = "com.nadimkobeissi.owlglass.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let custom = try #require(Shortcut.recorded(code: 0, flags: [.control, .command], text: "a"))
        defaults.set(try JSONEncoder().encode(["left": custom]), forKey: "halfShortcuts")
        var keys = ShortcutBindings.load(from: defaults)
        #expect(keys.left == custom)
        #expect(keys.right == nil)
        #expect(keys.fill == ShortcutBindings().fill)
        #expect(keys.launcher == ShortcutBindings().launcher)
        keys[.fill] = nil
        keys.save(to: defaults)
        #expect(ShortcutBindings.load(from: defaults) == keys)
        keys[.fill] = ShortcutBindings().right
        keys.save(to: defaults)
        #expect(ShortcutBindings.load(from: defaults) == keys)
    }

    @Test func existingShortcutHasPriorityOverNewDefault() throws {
        let suite = "com.nadimkobeissi.owlglass.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let up = try #require(ShortcutBindings().fill)
        defaults.set(try JSONEncoder().encode(["right": up]), forKey: "halfShortcuts")
        let keys = ShortcutBindings.load(from: defaults)
        #expect(keys.right == up)
        #expect(keys.fill == nil)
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
        let shortcuts = Data([1, 2, 3])
        defaults.setPersistentDomain(
            [
                "pins": pins, "density": "Compact", "appearance": "Light", "clock": false,
                "halfShortcuts": shortcuts, "didRequestWindowPlacement": true, "unrelated": "skip",
            ], forName: legacy)
        defaults.set("Dark", forKey: "appearance")

        LegacyInstallation.migratePreferences(into: defaults, from: legacy)
        #expect(defaults.stringArray(forKey: "pins") == pins)
        #expect(defaults.data(forKey: "halfShortcuts") == shortcuts)
        #expect(defaults.string(forKey: "density") == "Compact")
        #expect(defaults.string(forKey: "appearance") == "Dark")
        #expect(defaults.object(forKey: "clock") as? Bool == false)
        #expect(defaults.object(forKey: "didRequestWindowPlacement") == nil)
        #expect(defaults.object(forKey: "unrelated") == nil)

        defaults.removeObject(forKey: "pins")
        LegacyInstallation.migratePreferences(into: defaults, from: legacy)
        #expect(defaults.object(forKey: "pins") == nil)
        #expect(defaults.persistentDomain(forName: legacy)?["pins"] as? [String] == pins)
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
