// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// App pins have a durable URL. Window pins use the lifetime of the exact
/// Accessibility window, independent of title, position, focus and Space.
enum TaskbarPin: Equatable, Identifiable {
    case app(ApplicationItem)
    case window(UUID)

    enum ID: Hashable {
        case app(URL)
        case window(UUID)
    }

    var id: ID {
        switch self {
        case .app(let item): .app(item.url)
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
        var seen = Set<URL>()
        order = applications.filter { seen.insert($0.url).inserted }.map(TaskbarPin.app)
    }

    var applications: [ApplicationItem] { order.compactMap(\.application) }
    var windowIDs: Set<UUID> {
        Set(order.compactMap { if case .window(let id) = $0 { id } else { nil } })
    }

    func contains(_ id: TaskbarPin.ID) -> Bool { order.contains { $0.id == id } }

    mutating func remove(_ id: TaskbarPin.ID) { order.removeAll { $0.id == id } }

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

struct BarContents: Equatable {
    let layout: BarLayout
    let pins: [VisiblePin]
    let groups: [TaskGroup]
    let visible: [TaskGroup]
    let more: [TaskGroup]

    init(
        screen: CGRect, density: Density, titles: Bool, clock: Bool, needsAccess: Bool,
        grouping: Bool, tasks: [Entry], pinList: PinList
    ) {
        let pinned = pinList.windowIDs
        var members: [UUID: Entry] = [:]
        let normal = tasks.filter { entry in
            guard let id = entry.window?.id, pinned.contains(id) else { return true }
            members[id] = entry
            return false
        }
        let buttons = pinList.order.compactMap { pin -> VisiblePin? in
            switch pin {
            case .app: return VisiblePin(pin: pin, window: nil)
            case .window(let id):
                guard let entry = members[id] else { return nil }
                return VisiblePin(pin: pin, window: entry)
            }
        }
        pins = buttons
        func measure(_ items: Int) -> BarLayout {
            BarLayout(
                screen: screen, density: density, titles: titles, clock: clock,
                needsAccess: needsAccess, items: items, pins: buttons.count)
        }
        let initial = measure(normal.count)
        groups = TaskGroup.make(normal, capacity: initial.capacity, enabled: grouping)
        layout = groups.count == normal.count ? initial : measure(groups.count)
        (visible, more) = layout.split(groups)
    }
}

enum BarItemID: Equatable {
    case pin(TaskbarPin.ID)
    case task(Entry.ID)
}

enum BarDrop: Equatable {
    case pin(Int, asApp: Bool)
    case task(Int)
    case cancel
}

extension BarLayout {
    var pinStart: CGFloat { Self.inset + density.button + Self.separator }
    var taskStart: CGFloat {
        let slots = pinCount + (pinOverflow ? 1 : 0)
        return pinStart
            + (slots > 0 ? CGFloat(slots) * (density.button + Self.spacing) - Self.spacing + Self.separator : 0)
    }

    func pinX(_ index: Int) -> CGFloat { pinStart + CGFloat(index) * (density.button + Self.spacing) }
    func taskX(_ index: Int) -> CGFloat { taskStart + CGFloat(index) * (width + Self.spacing) }

    func destination(_ point: CGPoint, asApp: Bool) -> BarDrop {
        guard point.y >= -12, point.y <= frame.height + 12, point.x >= 0,
            point.x < frame.width - Self.desktop - accessWidth - clockWidth
        else { return .cancel }
        if point.x < taskStart - Self.separator / 2 {
            let slot = (point.x - pinStart + density.button / 2 + Self.spacing) / (density.button + Self.spacing)
            return .pin(max(0, min(pinCount, Int(slot))), asApp: asApp)
        }
        let slot = (point.x - taskStart + width / 2 + Self.spacing) / (width + Self.spacing)
        return .task(max(0, min(count, Int(slot))))
    }
}

extension BarContents {
    func hit(_ point: CGPoint) -> BarItemID? {
        guard point.y >= BarLayout.inset, point.y < layout.frame.height - BarLayout.inset else { return nil }
        for index in 0..<layout.pinCount {
            let x = layout.pinX(index)
            if (x..<(x + layout.density.button)).contains(point.x) { return .pin(pins[index].id) }
        }
        for index in visible.indices {
            let x = layout.taskX(index)
            if (x..<(x + layout.width)).contains(point.x) { return .task(visible[index].id) }
        }
        return nil
    }

    func reordered(_ id: BarItemID, to slot: Int) -> [Entry]? {
        guard (0...visible.count).contains(slot) else { return nil }
        var result = visible
        switch id {
        case .pin(let pin):
            guard let entry = pins.first(where: { $0.id == pin })?.window else { return nil }
            result.insert(TaskGroup(entries: [entry]), at: slot)
        case .task(let task):
            guard let from = result.firstIndex(where: { $0.id == task }) else { return nil }
            let moved = result.remove(at: from)
            result.insert(moved, at: slot > from ? slot - 1 : slot)
        }
        return (result + more).flatMap(\.entries)
    }
}
