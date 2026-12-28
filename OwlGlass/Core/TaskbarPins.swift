// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// App pins have a durable URL. Window pins use the lifetime of the exact
/// Accessibility window, independent of title, position, focus and Space.
enum TaskbarPin: Equatable, Identifiable {
    case app(ApplicationItem)
    case window(UUID)

    enum ID: Hashable {
        case application(String)
        case window(UUID)

        static func app(_ item: ApplicationItem) -> Self { .application(item.bundlePath) }
    }

    var id: ID {
        switch self {
        case .app(let item): .app(item)
        case .window(let id): .window(id)
        }
    }

    var application: ApplicationItem? {
        if case .app(let item) = self { return item }
        return nil
    }
}

struct PinList: Equatable {
    private(set) var order: [TaskbarPin] = []

    init(applications: [ApplicationItem] = []) {
        var seen = Set<String>()
        order = applications.filter { seen.insert($0.bundlePath).inserted }.map(TaskbarPin.app)
    }

    var applications: [ApplicationItem] { order.compactMap(\.application) }
    var windowIDs: Set<UUID> {
        Set(order.compactMap { if case .window(let id) = $0 { id } else { nil } })
    }

    func contains(_ id: TaskbarPin.ID) -> Bool { order.contains { $0.id == id } }

    mutating func remove(_ id: TaskbarPin.ID) { order.removeAll { $0.id == id } }

    mutating func toggle(_ pin: TaskbarPin) {
        if let index = order.firstIndex(where: { $0.id == pin.id }) {
            order.remove(at: index)
        } else {
            order.insert(pin, at: 0)
        }
    }

    /// The anchor may be in a display-specific projection. Resolving it
    /// against the full list keeps pins from other displays in their order.
    mutating func place(_ pin: TaskbarPin, before anchor: TaskbarPin.ID?) {
        guard pin.id != anchor else { return }
        remove(pin.id)
        let index = order.firstIndex { $0.id == anchor } ?? order.endIndex
        order.insert(pin, at: index)
    }

    mutating func retainWindows(_ live: Set<UUID>) {
        order.removeAll { if case .window(let id) = $0 { !live.contains(id) } else { false } }
    }
}

struct VisiblePin: Identifiable, Equatable {
    let pin: TaskbarPin
    let window: Entry?

    var id: TaskbarPin.ID { pin.id }
    var title: String { window?.title ?? pin.application?.name ?? "" }
    var url: URL? { window?.app.url ?? pin.application?.url }
}

/// A running pin can own several ordinary task buttons. Each still targets
/// its own window, while dragging the pin moves the whole application.
enum BarItem: Identifiable, Equatable {
    case pin(VisiblePin)
    case task(TaskGroup, pinned: ApplicationItem? = nil)

    enum ID: Hashable {
        case pin(TaskbarPin.ID)
        case task(Entry.ID)
    }

    var id: ID {
        switch self {
        case .pin(let pin): .pin(pin.id)
        case .task(let group, _): .task(group.id)
        }
    }

    var pin: TaskbarPin? {
        switch self {
        case .pin(let pin): pin.pin
        case .task(_, let app): app.map(TaskbarPin.app)
        }
    }

    var group: TaskGroup? {
        if case .task(let group, _) = self { return group }
        return nil
    }

    var entries: [Entry] {
        switch self {
        case .pin(let pin): pin.window.map { [$0] } ?? []
        case .task(let group, _): group.entries
        }
    }
}

extension PinList {
    /// Resolve pins against this display only. Each entry belongs to its
    /// exact window pin, its app pin, or the unpinned row, in that order.
    fileprivate func buttons(for tasks: [Entry]) -> [BarItem] {
        guard !order.isEmpty else { return tasks.map { .task(TaskGroup(entries: [$0])) } }
        let ids = Set(order.map(\.id))
        var members: [TaskbarPin.ID: [Entry]] = [:]
        var represented = Set<TaskbarPin.ID>()
        var unpinned: [BarItem] = []
        for entry in tasks {
            let app = entry.app.item.map(TaskbarPin.ID.app)
            if let window = entry.window, ids.contains(.window(window.id)) {
                members[.window(window.id)] = [entry]
                if let app { represented.insert(app) }
            } else if let app, ids.contains(app) {
                members[app, default: []].append(entry)
            } else {
                unpinned.append(.task(TaskGroup(entries: [entry])))
            }
        }

        var row: [BarItem] = []
        for pin in order {
            let id = pin.id
            switch pin {
            case .app(let app):
                if let windows = members[id] {
                    row += windows.map { .task(TaskGroup(entries: [$0]), pinned: app) }
                } else if !represented.contains(id) {
                    row.append(.pin(VisiblePin(pin: pin, window: nil)))
                }
            case .window:
                if let window = members[id]?.first {
                    row.append(.pin(VisiblePin(pin: pin, window: window)))
                }
            }
        }
        return row + unpinned
    }
}

struct BarContents: Equatable {
    let layout: BarLayout
    let items: [BarItem]
    let visible: [BarItem]
    let morePins: [VisiblePin]
    let more: [TaskGroup]
    private let pinOffsets: [CGFloat]
    var pinnedCount: Int { pinOffsets.count - 1 }
    var pins: ArraySlice<BarItem> { visible.prefix(pinnedCount) }
    var unpinned: ArraySlice<BarItem> { visible.dropFirst(pinnedCount) }

    init(
        screen: CGRect, density: Density, titles: Bool, clock: Bool, needsAccess: Bool,
        grouping: Bool, tasks: [Entry], pinList: PinList
    ) {
        let row = pinList.buttons(for: tasks)
        let icons = row.compactMap { if case .pin(let pin) = $0 { pin } else { nil } }

        // Every live task shares the same width, grouping and overflow
        // budget. Only launchers and explicit window pins take icon slots.
        func measure(_ buttons: [BarItem]) -> BarLayout {
            let pinned = buttons.prefix { $0.pin != nil }.count
            return BarLayout(
                screen: screen, density: density, titles: titles, clock: clock,
                needsAccess: needsAccess, items: buttons.count - icons.count, pins: icons.count,
                pinnedTasks: pinned - icons.count)
        }
        let initial = measure(row)
        let excess = row.count - icons.count - initial.capacity
        if grouping && excess > 0 {
            items = Self.grouped(row, removing: excess)
            layout = measure(items)
        } else {
            items = row
            layout = initial
        }
        more = items.count - icons.count > layout.count ? layout.overflowGroups(items.compactMap(\.group)) : []
        morePins = Array(icons.dropFirst(layout.pinCount))
        let hidden = Set(morePins.map { BarItem.ID.pin($0.id) } + more.map { .task($0.id) })
        visible = hidden.isEmpty ? items : items.filter { !hidden.contains($0.id) }

        // Include the trailing insertion point so drops use the same
        // variable widths as hit testing, even with no visible pins.
        var x = BarLayout.inset + density.button + BarLayout.separator
        var offsets = [x]
        for item in visible.prefix(while: { $0.pin != nil }) {
            x += (item.group == nil ? density.button : layout.width) + BarLayout.spacing
            offsets.append(x)
        }
        pinOffsets = offsets
    }

    /// Collapse the largest sets first, breaking ties in taskbar order.
    /// Replace the first button for each chosen app and keep its pin in place.
    private static func grouped(_ row: [BarItem], removing excess: Int) -> [BarItem] {
        let entries = row.compactMap { $0.group?.first }
        let byApp = Dictionary(grouping: entries, by: \.app.id)
        let candidates = entries.compactMap { entry -> [Entry]? in
            guard let members = byApp[entry.app.id], members.count > 1, members.first?.id == entry.id
            else { return nil }
            return members
        }.sorted { $0.count > $1.count }
        var groups: [pid_t: TaskGroup] = [:]
        var remaining = excess
        for members in candidates {
            groups[members[0].app.id] = TaskGroup(entries: members)
            remaining -= members.count - 1
            if remaining <= 0 { break }
        }
        return row.compactMap { item in
            guard case .task(let task, let pin) = item, let group = groups[task.first.app.id] else { return item }
            return task.id == group.first.id ? .task(group, pinned: pin) : nil
        }
    }
}

enum BarDrop: Equatable {
    case pin(Int, asApp: Bool)
    case task(Int)
    case cancel
}

extension BarContents {
    var hasPins: Bool { pinnedCount > 0 || layout.pinOverflow }

    func item(_ id: BarItem.ID) -> BarItem? { visible.first { $0.id == id } }

    func pinX(_ index: Int) -> CGFloat { pinOffsets[index] }

    /// Hidden launchers may precede a visible running app. At the end of
    /// the pin area, insert after that app, including its overflow windows.
    func pinAnchor(at slot: Int) -> TaskbarPin.ID? {
        guard slot > 0 else { return items.first?.pin?.id }
        if slot < pinnedCount { return pins[slot].pin?.id }
        guard let last = pins.last?.pin, let index = items.lastIndex(where: { $0.pin == last }) else { return nil }
        return items.dropFirst(index + 1).first?.pin?.id
    }

    func taskX(_ index: Int) -> CGFloat {
        let start = pinX(pinnedCount) + (layout.pinOverflow ? layout.density.button + BarLayout.spacing : 0)
        let divider = hasPins ? BarLayout.separator - BarLayout.spacing : 0
        return start + divider + CGFloat(index) * (layout.width + BarLayout.spacing)
    }

    func hit(_ point: CGPoint) -> BarItem.ID? {
        guard point.y >= BarLayout.inset, point.y < layout.frame.height - BarLayout.inset else { return nil }
        for index in pins.indices {
            if (pinX(index)..<(pinX(index + 1) - BarLayout.spacing)).contains(point.x) { return visible[index].id }
        }
        for (index, item) in unpinned.enumerated() {
            if (taskX(index)..<(taskX(index) + layout.width)).contains(point.x) { return item.id }
        }
        return nil
    }

    func destination(_ point: CGPoint, asApp: Bool) -> BarDrop {
        guard point.y >= -12, point.y <= layout.frame.height + 12, point.x >= 0,
            point.x < layout.frame.width - BarLayout.desktop - layout.accessWidth - layout.clockWidth
        else { return .cancel }
        if point.x < taskX(0) - BarLayout.separator / 2 {
            // A drop between windows of one app cannot split its pin.
            var start = 0
            while start < pinnedCount {
                var end = start + 1
                while end < pinnedCount, visible[end].pin == visible[start].pin { end += 1 }
                let midpoint = (pinX(start) + pinX(end) - BarLayout.spacing) / 2
                if point.x < midpoint { return .pin(start, asApp: asApp) }
                start = end
            }
            return .pin(pinnedCount, asApp: asApp)
        }
        let slot = (point.x - taskX(0) + layout.width / 2 + BarLayout.spacing) / (layout.width + BarLayout.spacing)
        return .task(max(0, min(unpinned.count, Int(slot))))
    }

    func reordered(_ id: BarItem.ID, to slot: Int) -> [Entry]? {
        guard (0...unpinned.count).contains(slot), let source = item(id), !source.entries.isEmpty else { return nil }
        var result = items.filter { $0.pin == nil }
        // Insert immediately after the preceding visible item. In particular,
        // slot zero stays before the overflow even if all tasks are hidden.
        var index = 0
        if slot > 0 {
            let previous = unpinned[pinnedCount + slot - 1]
            guard let before = result.firstIndex(where: { $0.id == previous.id }) else { return nil }
            index = before + 1
        }
        if let pin = source.pin {
            result.insert(contentsOf: items.filter { $0.pin == pin }, at: index)
        } else if let from = result.firstIndex(where: { $0.id == id }) {
            result.remove(at: from)
            result.insert(source, at: index > from ? index - 1 : index)
        }
        return result.flatMap(\.entries)
    }
}
