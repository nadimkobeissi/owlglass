// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// The previous release used a different defaults domain and Dock recovery directory.
enum LegacyInstallation {
    static let bundleID = "com.nadim.owlkey"
    static let folderName = "Owlkey"

    // Permission prompts and macOS-managed settings belong to the new signed app.
    private static let preferenceKeys = [
        "mode", "density", "appearance", "titles", "clock", "thumbnails", "snapEdges",
        "smartGrouping", "minimizeButtons", "numberShortcuts", "pins", "halfShortcuts",
    ]

    static func migratePreferences(into defaults: UserDefaults, from domain: String = bundleID) {
        let completed = "didImportPreviousPreferences"
        guard !defaults.bool(forKey: completed) else { return }
        if let previous = defaults.persistentDomain(forName: domain) {
            for key in preferenceKeys where defaults.object(forKey: key) == nil {
                if let value = previous[key] { defaults.set(value, forKey: key) }
            }
        }
        defaults.set(true, forKey: completed)
    }

    /// Keep the previous helper's lock for the whole session on upgraded Macs.
    /// Only an unclean shutdown leaves a recovery file to move.
    static func takeDockLock(in support: URL, migratingTo backup: URL) throws -> FileHandle? {
        let folder = support.appending(path: folderName, directoryHint: .isDirectory)
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return nil }
        let lock = try DockSettings.acquireLock(in: folder)
        let previous = folder.appending(path: "Dock.plist")
        if files.fileExists(atPath: previous.path), !files.fileExists(atPath: backup.path) {
            try files.moveItem(at: previous, to: backup)
        }
        return lock
    }
}
