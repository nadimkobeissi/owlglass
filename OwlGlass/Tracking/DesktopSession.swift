// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Observation

/// Keep the running app objects from the original click. A reused PID or a
/// newly launched instance must never inherit another app's restore request.
@MainActor @Observable
final class DesktopSession {
    private struct Target {
        let app: NSRunningApplication
        let focused: Bool
    }

    private var targets: [Target] = []
    private(set) var busy = false
    var showing: Bool { !targets.isEmpty }
    @ObservationIgnored private var queued = false
    @ObservationIgnored private var operation: Task<Void, Never>?

    func toggle(_ entries: [Entry]) {
        if busy {
            queued.toggle()
            return
        }
        let restoring = showing
        if !restoring {
            targets = DesktopSelection.targets(in: entries).compactMap { entry in
                guard let app = NSRunningApplication(processIdentifier: entry.app.id),
                    !app.isTerminated, !app.isHidden
                else { return nil }
                return Target(app: app, focused: entry.active)
            }
        }
        guard !targets.isEmpty else { return }
        busy = true
        // hide() and unhide() report request status, not the resulting
        // window state. Both can return false for a successful change.
        for target in targets where !target.app.isTerminated {
            if restoring { target.app.unhide() } else { target.app.hide() }
        }
        operation = Task { [weak self] in
            for delay in [80, 120, 240, 400] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, let self else { return }
                let pending = targets.filter { !$0.app.isTerminated && $0.app.isHidden == restoring }
                if pending.isEmpty { break }
                if restoring && delay == 120 {
                    for target in pending { target.app.unhide() }
                }
            }
            guard let self, !Task.isCancelled else { return }
            let previous = targets.first { $0.focused && !$0.app.isTerminated && !$0.app.isHidden }
            targets.removeAll { $0.app.isTerminated || !$0.app.isHidden }
            if restoring { previous?.app.activate() }
            busy = false
            if queued {
                queued = false
                // Only reverse a completed transition. A failed hide must
                // never hide a different app on a quick second click.
                if showing != restoring { toggle(entries) }
            }
        }
    }

    func didUnhide(_ pid: pid_t) {
        guard !busy, showing else { return }
        targets.removeAll { $0.app.processIdentifier == pid && !$0.app.isHidden }
    }

    func terminated(_ pid: pid_t) {
        guard showing else { return }
        targets.removeAll { $0.app.processIdentifier == pid }
    }

    func finish() {
        operation?.cancel()
        for target in targets where !target.app.isTerminated {
            if busy || target.app.isHidden { target.app.unhide() }
        }
        targets.removeAll()
        queued = false
        busy = false
    }
}
