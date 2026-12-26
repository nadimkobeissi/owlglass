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
        transition(restoring: restoring)
    }

    private func transition(restoring: Bool) {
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
            targets.removeAll { $0.app.isTerminated }
            let reverse = queued
            queued = false
            if restoring && reverse && !targets.isEmpty && targets.allSatisfy({ !$0.app.isHidden }) {
                // A restore began with an empty visible catalog. Reuse the
                // original running instances if the user reverses it.
                transition(restoring: false)
                return
            }
            if restoring { targets.first { $0.focused && !$0.app.isHidden }?.app.activate() }
            targets.removeAll { !$0.app.isHidden }
            busy = false
            if !restoring && reverse { transition(restoring: true) }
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
