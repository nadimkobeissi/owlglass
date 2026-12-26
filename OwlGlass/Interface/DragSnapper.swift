// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

@MainActor
final class DragSnapper {
    private let desktop: Desktop
    private let preferences: Preferences
    private var monitor: Any?
    private var tracking: Task<Void, Never>?
    private var commit: Task<Void, Never>?
    private var mouseDown: CGPoint?
    private var candidates: [DragCandidate] = []
    private var moving: DragCandidate?
    private var preview: NSPanel?

    init(desktop: Desktop, preferences: Preferences) {
        self.desktop = desktop
        self.preferences = preferences
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) {
            [weak self] event in
            // AppKit always delivers global event monitors on the main thread.
            MainActor.assumeIsolated { self?.receive(event.type) }
        }
    }

    isolated deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        tracking?.cancel()
        commit?.cancel()
        preview?.orderOut(nil)
    }

    private var pointer: CGPoint {
        let location = NSEvent.mouseLocation
        return CGPoint(x: location.x, y: (desktop.displays.first?.primaryTop ?? 0) - location.y)
    }

    private func receive(_ type: NSEvent.EventType) {
        if type == .leftMouseDown {
            cancel()
            commit?.cancel()
            mouseDown = pointer
        } else if type == .leftMouseUp {
            finish(at: pointer)
            return
        }
        guard preferences.snapEdges, desktop.trusted else { return }
        guard tracking == nil else { return }
        let start = mouseDown ?? pointer
        mouseDown = start
        candidates = desktop.entries.compactMap { entry in
            guard !entry.subdued, let window = entry.window, !window.fullScreen,
                let rect = window.frame, rect.contains(start)
            else { return nil }
            return DragCandidate(owner: entry.app.id, id: window.id, initial: rect, start: start)
        }
        guard !candidates.isEmpty else { return }
        // WindowServer may consume the drag loop. Follow the button state
        // through mouse-up even if no more global events are delivered.
        tracking = Task { [weak self] in
            var lastSample: CGPoint?
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(32))
                guard let self, !Task.isCancelled else { return }
                if !preferences.snapEdges || !desktop.trusted {
                    cancel()
                    return
                }
                let point = pointer
                if NSEvent.pressedMouseButtons & 1 == 0 {
                    finish(at: point)
                    return
                }
                guard let zone = desktop.area.zone(at: point) else {
                    lastSample = nil
                    hidePreview()
                    continue
                }
                if moving == nil {
                    guard lastSample != point else { continue }
                    lastSample = point
                    let match = await desktop.movedWindow(candidates, to: point)
                    guard !Task.isCancelled else { return }
                    moving = match
                }
                if moving != nil, let frame = desktop.area.target(zone.position, displayID: zone.display.id) {
                    showPreview(frame, top: zone.display.primaryTop)
                }
            }
        }
    }

    private func finish(at point: CGPoint) {
        // Share the global mouse monitor with placement, even when snapping
        // is off. Ordinary clicks don't need a WindowServer enumeration.
        if let mouseDown, point != mouseDown { desktop.checkAfterDrag() }
        mouseDown = nil
        let possibilities = candidates
        let confirmed = moving
        cancel()
        guard !possibilities.isEmpty, preferences.snapEdges, desktop.trusted,
            let zone = desktop.area.zone(at: point)
        else { return }
        commit = Task { [weak self] in
            guard let self else { return }
            // Short flicks can finish between two samples.
            let target: DragCandidate?
            if let confirmed {
                target = confirmed
            } else {
                target = await desktop.movedWindow(possibilities, to: point)
            }
            guard let target else { return }
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled, preferences.snapEdges, desktop.trusted,
                NSEvent.pressedMouseButtons & 1 == 0
            else { return }
            desktop.snap(zone.position, owner: target.owner, window: target.id, display: zone.display.id)
        }
    }

    private func cancel() {
        tracking?.cancel()
        tracking = nil
        candidates.removeAll()
        moving = nil
        hidePreview()
    }

    private func hidePreview() {
        if preview?.isVisible == true { preview?.orderOut(nil) }
    }

    private func showPreview(_ target: CGRect, top: CGFloat) {
        let frame = CGRect(x: target.minX, y: top - target.maxY, width: target.width, height: target.height)
        if preview == nil {
            let panel = NSPanel(
                contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered, defer: false)
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.animationBehavior = .none
            panel.level = .statusBar
            panel.collectionBehavior = [.transient, .canJoinAllSpaces, .ignoresCycle]
            let content = NSHostingView(
                rootView:
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.accentColor.opacity(0.13))
                    .strokeBorder(Color.accentColor.opacity(0.8), lineWidth: 2)
                    .padding(5).accessibilityHidden(true))
            content.sizingOptions = []
            panel.contentView = content
            preview = panel
        }
        if preview?.frame != frame { preview?.setFrame(frame, display: true) }
        if preview?.isVisible == false { preview?.orderFrontRegardless() }
    }
}
