// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A snapshot of WindowServer geometry. No window names or screen pixels are read.
struct SpaceSnapshot: Equatable, Sendable {
    struct Frame: Equatable, Sendable {
        let rect: CGRect
        let onScreen: Bool
    }
    var byApp: [pid_t: [Frame]] = [:]
    // Only the taskbar can disregard these hints. Placement still needs
    // the original geometry to avoid moving windows on another Space.
    var uncertainVisibility: Set<UUID> = []

    func overlaps(in area: WindowArea) -> [pid_t: [CGRect]] {
        byApp.compactMapValues { frames in
            let visible = frames.compactMap { $0.onScreen && area.overlapsBar($0.rect) ? $0.rect : nil }
            return visible.isEmpty ? nil : visible
        }
    }

    func fullScreenDisplays(for pid: pid_t, on displays: [Display]) -> Set<Display.ID> {
        guard let frames = byApp[pid] else { return [] }
        return Set(
            displays.compactMap { display in
                frames.contains { $0.onScreen && $0.rect.matches(display.quartz) } ? display.id : nil
            })
    }

    // AX doesn't publish a WindowServer ID. Geometry is only a visibility hint:
    // keep unknowns and ambiguous matches, and never use it to target an action.
    func contains(_ window: WindowInfo, of app: RunningApp) -> Bool {
        guard !app.hidden, !window.minimized, let rect = window.frame, let frames = byApp[app.id]
        else { return true }
        var found = false
        for frame in frames where frame.rect.matches(rect) {
            if frame.onScreen { return true }
            found = true
        }
        return !found
    }
}

/// AX notifications can arrive early, or be omitted by an app. Recheck a
/// changed obstruction immediately and once after settling. An unchanged
/// full-screen or fixed-size window must not cause continuous AX writes.
struct PlacementChecks {
    private var last: [pid_t: [CGRect]] = [:]
    private var retries: [pid_t: ContinuousClock.Instant] = [:]

    var needsRetry: Bool { !retries.isEmpty }

    mutating func due(
        _ overlaps: [pid_t: [CGRect]], afterRelease: Bool = false, now: ContinuousClock.Instant = .now
    ) -> Set<pid_t> {
        var result: Set<pid_t> = []
        retries = retries.filter { overlaps[$0.key] != nil }
        for (pid, frames) in overlaps {
            if afterRelease || last[pid] != frames {
                result.insert(pid)
                retries[pid] = now + .milliseconds(300)
            } else if let deadline = retries[pid], deadline <= now {
                result.insert(pid)
                retries[pid] = nil
            }
        }
        last = overlaps
        return result
    }
}

extension CGRect {
    func matches(_ other: CGRect, tolerance: CGFloat = 2) -> Bool {
        abs(minX - other.minX) <= tolerance && abs(minY - other.minY) <= tolerance
            && abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
    }
}

enum WindowRead: Sendable {
    case windows([WindowInfo])
    case unavailable
    case retry
}

struct WindowCatalog {
    private var windows: [pid_t: [WindowInfo]] = [:]
    private var unsupported: Set<pid_t> = []
    private var order: [Entry.ID] = []
    private var visibilityChanges: [UUID: Int] = [:]
    // Include windows on other Spaces so changing Spaces never expires a pin.
    var knownWindowIDs: Set<UUID> { Set(windows.values.lazy.flatMap { $0 }.map(\.id)) }

    // A window can be offscreen before AX reports it minimized, or still
    // look offscreen in the last WindowServer snapshot after a restore.
    // Rapid clicks can overlap, so wait for the last change to settle.
    mutating func beginVisibilityChange(_ id: UUID) {
        visibilityChanges[id, default: 0] += 1
    }

    mutating func endVisibilityChange(_ id: UUID) {
        guard let count = visibilityChanges[id] else { return }
        visibilityChanges[id] = count > 1 ? count - 1 : nil
    }

    // An offscreen match sampled while a window was hidden, minimized or
    // changing visibility says nothing about its Space after a restore.
    func uncertainVisibility(in entries: [Entry]) -> Set<UUID> {
        var ids = Set(visibilityChanges.keys)
        for entry in entries where entry.subdued {
            if let id = entry.window?.id { ids.insert(id) }
        }
        return ids
    }

    @discardableResult
    mutating func update(_ read: WindowRead, for pid: pid_t) -> Bool {
        switch read {
        case .windows(let list):
            guard windows[pid] != list else { return false }
            windows[pid] = list
            unsupported.remove(pid)
            return true
        case .unavailable:
            windows.removeValue(forKey: pid)
            return unsupported.insert(pid).inserted
        case .retry:
            // A short AX timeout shouldn't remove a working button.
            return windows[pid] == nil && unsupported.insert(pid).inserted
        }
    }

    /// Reorder this display's buttons without moving windows on other displays.
    mutating func reorder(_ ids: [Entry.ID]) {
        let moving = Set(ids)
        let indices = order.indices.filter { moving.contains(order[$0]) }
        guard moving.count == ids.count, indices.count == ids.count else { return }
        for (index, id) in zip(indices, ids) { order[index] = id }
    }

    mutating func remove(_ pid: pid_t) {
        windows.removeValue(forKey: pid)
        unsupported.remove(pid)
    }

    // Include other Spaces and keep running apps without a window reachable.
    // A switch must never change the taskbar's user-defined order.
    func switcherEntries(apps: [RunningApp], front: pid_t?) -> [Entry] {
        var snapshot = self
        let all = snapshot.entries(apps: apps, front: front, space: SpaceSnapshot())
        let represented = Set(all.map(\.app.id))
        return all
            + apps.compactMap { app in
                guard !represented.contains(app.id) else { return nil }
                return Entry(app: app, window: nil, active: front == app.id && !app.hidden)
            }
    }

    mutating func entries(
        apps: [RunningApp], front: pid_t?, space: SpaceSnapshot
    ) -> [Entry] {
        // AX returns the frontmost window first. Append new buttons in discovery
        // order and keep existing buttons in place through focus and Space changes.
        var known = Set(order)
        var byID: [Entry.ID: Entry] = [:]
        func add(_ entry: Entry) {
            guard byID[entry.id] == nil else { return }
            byID[entry.id] = entry
            if known.insert(entry.id).inserted { order.append(entry.id) }
        }
        for app in apps {
            let foreground = front == app.id && !app.hidden
            if unsupported.contains(app.id) {
                add(Entry(app: app, window: nil, active: foreground))
                continue
            }
            for window in windows[app.id] ?? [] {
                add(Entry(app: app, window: window, active: foreground && window.focused && !window.minimized))
            }
        }
        order.removeAll { byID[$0] == nil }
        return order.compactMap { byID[$0] }.filter { entry in
            guard let window = entry.window else { return true }
            return space.contains(window, of: entry.app) || visibilityChanges[window.id] != nil
                || space.uncertainVisibility.contains(window.id)
        }
    }
}

enum DesktopSelection {
    static func targets(in entries: [Entry]) -> [Entry] {
        let eligible = entries.filter { !$0.subdued && $0.window?.fullScreen == false }
        var seen = Set<pid_t>()
        // Keep the focused window for its app, and hide that app last.
        return (eligible.filter(\.active) + eligible.filter { !$0.active })
            .filter { seen.insert($0.app.id).inserted }.reversed()
    }
}
