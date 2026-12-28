// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Darwin
import Foundation

/// A missing preference is distinct from a preference explicitly set to false
/// or zero. Only take ownership of the session's three keys.
struct DockSettings: Codable, Equatable, Sendable {
    let autoHide: Bool?
    let delay: Double?
    var minimizeToApp: Bool? = nil

    // Keep the system's Dock service available for Spaces and app switching,
    // but move its pointer reveal far beyond a normal interaction.
    static let suppressed = DockSettings(autoHide: true, delay: 31_536_000, minimizeToApp: true)

    /// Keep the handle open until the session restores its backup.
    static func acquireLock(in folder: URL) throws -> FileHandle {
        let fd = open(folder.appending(path: "Dock.lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let lock = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw POSIXError(.EBUSY) }
        return lock
    }

    func restoring(_ original: DockSettings) -> DockSettings {
        // Preserve independent changes made outside OwlGlass.
        DockSettings(
            autoHide: autoHide == Self.suppressed.autoHide ? original.autoHide : autoHide,
            delay: delay == Self.suppressed.delay ? original.delay : delay,
            minimizeToApp: minimizeToApp == Self.suppressed.minimizeToApp ? original.minimizeToApp : minimizeToApp
        )
    }
}
