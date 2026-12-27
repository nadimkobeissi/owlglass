// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// The entire bottom edge is the panel. Keep task widths independent of its
/// length so the clock stays at the far right even with one window.
struct BarLayout: Equatable {
    static let inset: CGFloat = 6
    static let separator: CGFloat = 17
    static let spacing: CGFloat = 3
    static let overflow: CGFloat = 48
    static let desktop: CGFloat = 16

    let frame: CGRect
    let density: Density
    let count: Int
    let capacity: Int
    let pinCount: Int
    let pinOverflow: Bool
    let width: CGFloat
    let clockWidth: CGFloat
    let accessWidth: CGFloat
    let labels: Bool

    init(
        screen: CGRect, density: Density, titles: Bool, clock: Bool,
        needsAccess: Bool, items: Int, pins: Int, pinnedTasks: Int = 0
    ) {
        self.density = density
        let available = screen.width
        let side = density.button
        let gap = Self.spacing
        let divider = Self.separator
        let basic = 2 * Self.inset + side + divider + Self.desktop
        // A running app uses a task slot. Reserve the separator even if
        // every launcher has expanded and there are no compact icons left.
        let pinDivider = pins > 0 || pinnedTasks > 0 ? divider - gap : 0
        let minimumPins = pinDivider + (pins > 0 ? side + gap : 0)
        let trailingRoom = available - basic - minimumPins - side - gap - Self.overflow - divider
        let minimumAccess: CGFloat = needsAccess ? 28 : 0
        clockWidth =
            clock && available >= 400 && trailingRoom >= density.clockWidth + minimumAccess
            ? density.clockWidth : 0
        let accessButton = min(side, max(minimumAccess, trailingRoom - clockWidth))
        accessWidth = needsAccess ? (available >= 620 ? 134 : accessButton) : 0
        let trailing = clockWidth + accessWidth
        let fixed = basic + (trailing > 0 ? divider + trailing : 0)
        let remaining = max(0, available - fixed)
        let pinCapacity = max(1, Int((remaining * 0.32 - divider + gap) / (side + gap)))
        pinOverflow = pins > pinCapacity
        let pinSlots = min(pins, pinCapacity)
        pinCount = pinSlots - (pinOverflow ? 1 : 0)
        let room = remaining - CGFloat(pinSlots) * (side + gap) - pinDivider
        let minimum = titles ? density.minimumItemWidth : side
        let preferred = titles ? density.itemWidth : side
        // Between two tasks the divider replaces a gap. At the end of
        // the row it needs its full width, unless overflow follows it.
        let inlineRoom = room - (pinnedTasks > 0 && pinnedTasks == items ? gap : 0)
        capacity = max(1, Int((inlineRoom + gap) / (minimum + gap)))
        let taskRoom = items > capacity ? room - Self.overflow - gap : inlineRoom
        count = min(items, max(1, Int((taskRoom + gap) / (minimum + gap))))
        let slots = CGFloat(max(1, count))
        width = max(0, min(items == 0 ? 144 : preferred, (taskRoom + gap) / slots - gap))
        labels = titles && width >= 84
        frame = CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: density.height)
    }

    func split(_ groups: [TaskGroup]) -> (visible: [TaskGroup], more: [TaskGroup]) {
        var visible = Array(groups.prefix(count))
        var more = Array(groups.dropFirst(count))
        if let index = more.firstIndex(where: \.active), let last = visible.popLast() {
            visible.append(more.remove(at: index))
            more.insert(last, at: 0)
        }
        return (visible, more)
    }
}

struct TaskGroup: Identifiable, Equatable {
    let entries: [Entry]
    var id: Entry.ID { grouped ? .application(first.app.id) : first.id }
    var grouped: Bool { entries.count > 1 }
    var active: Bool { entries.contains(where: \.active) }
    var first: Entry { entries[0] }
    var preferred: Entry { entries.first(where: \.active) ?? entries.first { !$0.subdued } ?? first }

    var keyboardTarget: Entry {
        guard let index = entries.firstIndex(where: \.active) else { return preferred }
        return entries[(index + 1) % entries.count]
    }

    /// Collapse the largest sets first, breaking ties in taskbar order.
    /// Keep a group's members and the rest of the buttons in their original order.
    static func make(_ entries: [Entry], capacity: Int, enabled: Bool) -> [Self] {
        guard enabled, entries.count > capacity else { return entries.map { Self(entries: [$0]) } }
        let byApp = Dictionary(grouping: entries, by: \.app.id)
        var seen = Set<pid_t>()
        let candidates = entries.map(\.app.id).filter {
            seen.insert($0).inserted && byApp[$0, default: []].count > 1
        }.sorted { byApp[$0, default: []].count > byApp[$1, default: []].count }
        var grouping = Set<pid_t>()
        var count = entries.count
        for pid in candidates where count > capacity {
            grouping.insert(pid)
            count -= byApp[pid, default: []].count - 1
        }
        seen.removeAll()
        return entries.compactMap { entry in
            let pid = entry.app.id
            guard grouping.contains(pid), let members = byApp[pid] else { return Self(entries: [entry]) }
            return seen.insert(pid).inserted ? Self(entries: members) : nil
        }
    }
}
