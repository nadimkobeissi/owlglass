// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

enum SnapPosition: String, CaseIterable, Sendable {
    case left = "Left Half"
    case right = "Right Half"
    case topLeft = "Top Left"
    case topRight = "Top Right"
    case bottomLeft = "Bottom Left"
    case bottomRight = "Bottom Right"
    case fill = "Fill"

    func frame(in space: CGRect) -> CGRect {
        guard self != .fill else { return space }
        let left = self == .left || self == .topLeft || self == .bottomLeft
        let x = space.minX + floor(space.width / 2)
        let y = space.minY + floor(space.height / 2)
        let top = self == .topLeft || self == .topRight
        let bottom = self == .bottomLeft || self == .bottomRight
        return CGRect(
            x: left ? space.minX : x, y: bottom ? y : space.minY,
            width: left ? x - space.minX : space.maxX - x,
            height: top ? y - space.minY : bottom ? space.maxY - y : space.height)
    }

    /// Trigger only at the physical boundary. The corner zones extend up
    /// above the taskbar to keep bottom quarters easy to reach.
    static func at(_ point: CGPoint, screen: CGRect, space: CGRect) -> Self? {
        guard screen.contains(point) else { return nil }
        let left = point.x - screen.minX
        let right = screen.maxX - point.x
        let top = point.y - screen.minY
        let bottom = screen.maxY - point.y
        let corner = min(90, min(space.width, space.height) / 5)
        let side = min(left, right) <= 12
        if side || (min(top, bottom) <= 12 && min(left, right) <= corner) {
            if point.y <= space.minY + corner { return left < right ? .topLeft : .topRight }
            if point.y >= space.maxY - corner { return left < right ? .bottomLeft : .bottomRight }
            return left < right ? .left : .right
        }
        return top <= 12 ? .fill : nil
    }
}

extension WindowArea {
    /// AX coordinates, including displays to the left or above the primary.
    func workspace(on display: Display) -> CGRect {
        var visible = display.visible.flipped(primaryTop: display.primaryTop)
        let screen = display.quartz
        for bar in bars where !screen.intersection(bar).isEmpty && bar.maxY == screen.maxY {
            visible.size.height = max(0, min(visible.maxY, bar.minY) - visible.minY)
        }
        return visible
    }

    func target(_ position: SnapPosition, displayID: Display.ID) -> CGRect? {
        guard let display = displays.first(where: { $0.id == displayID }) else { return nil }
        let space = workspace(on: display)
        return space.isEmpty ? nil : position.frame(in: space)
    }

    /// Keep the window's size and offset where possible, including on
    /// displays above the primary screen or with a different taskbar height.
    func moved(_ frame: CGRect, to id: Display.ID) -> CGRect? {
        guard let sourceID = Display.bestMatch(frame, in: displays),
            let source = displays.first(where: { $0.id == sourceID }),
            let destination = displays.first(where: { $0.id == id })
        else { return nil }
        let from = workspace(on: source)
        let to = workspace(on: destination)
        guard !to.isEmpty, !frame.isEmpty else { return nil }
        let width = min(frame.width, to.width)
        let height = min(frame.height, to.height)
        return CGRect(
            x: min(to.maxX - width, to.minX + max(0, frame.minX - from.minX)),
            y: min(to.maxY - height, to.minY + max(0, frame.minY - from.minY)),
            width: width, height: height)
    }

    func zone(at point: CGPoint) -> (position: SnapPosition, display: Display)? {
        guard let display = displays.first(where: { $0.quartz.contains(point) }),
            let position = SnapPosition.at(point, screen: display.quartz, space: workspace(on: display))
        else { return nil }
        return (position, display)
    }
}

/// A pointer crossing an edge is insufficient. Confirm that the window
/// under the original click translated with it, without a live resize.
struct DragCandidate: Sendable {
    let owner: pid_t
    let id: UUID
    let initial: CGRect
    let start: CGPoint

    func hasTravelled(to point: CGPoint) -> Bool {
        max(abs(point.x - start.x), abs(point.y - start.y)) >= 8
    }

    func follows(_ rect: CGRect, pointer: CGPoint, area: WindowArea) -> Bool {
        let dx = pointer.x - start.x
        let dy = pointer.y - start.y
        guard hasTravelled(to: pointer),
            max(abs(rect.minX - initial.minX), abs(rect.minY - initial.minY)) >= 4,
            rect.size == initial.size
        else { return false }
        let expected = initial.offsetBy(dx: dx, dy: dy)
        if rect.matches(expected, tolerance: 24) { return true }
        if let clamped = area.fit(expected), rect.matches(clamped, tolerance: 24) { return true }
        // AppKit can stop the title bar at the menu bar as the mouse
        // continues towards the top edge.
        return area.displays.contains { screen in
            let work = area.workspace(on: screen)
            return screen.quartz.contains(pointer) && abs(rect.minX - expected.minX) <= 24
                && expected.minY <= work.minY && abs(rect.minY - work.minY) <= 24
        }
    }
}
