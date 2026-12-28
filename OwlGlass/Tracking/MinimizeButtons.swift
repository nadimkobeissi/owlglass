// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import ApplicationServices
import Observation

private func routeButtonEvent(
    _: CGEventTapProxy, type: CGEventType, event: CGEvent,
    _: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // The source is installed exclusively on the main run loop.
    let mouse = type == .leftMouseDown || type == .leftMouseUp
    let point = mouse ? event.location : .zero
    let modified = mouse && !event.flags.intersection([.maskCommand, .maskAlternate, .maskShift, .maskControl]).isEmpty
    let consumed = MainActor.assumeIsolated {
        MinimizeButtons.current?.process(type, point: point, modified: modified) == true
    }
    return consumed ? nil : .passUnretained(event)
}

/// Only intercept a plain click on a known, enabled AX minimize button.
/// Verify the actual hit so overlapping windows and sheets keep their clicks.
@MainActor @Observable
final class MinimizeButtons {
    fileprivate static weak var current: MinimizeButtons?
    @ObservationIgnored private weak var desktop: Desktop?
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var pressed: Entry?
    private let system = AXUIElementCreateSystemWide()
    private(set) var unavailable = false

    func configure(_ desktop: Desktop, enabled: Bool) {
        self.desktop = desktop
        guard enabled && desktop.trusted else {
            stop()
            return
        }
        guard tap == nil && !unavailable else { return }
        let mask: CGEventMask = (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap,
                options: .defaultTap, eventsOfInterest: mask,
                callback: routeButtonEvent, userInfo: nil),
            let loopSource = CFMachPortCreateRunLoopSource(nil, port, 0)
        else {
            unavailable = true
            return
        }
        AXUIElementSetMessagingTimeout(system, 0.045)
        Self.current = self
        tap = port
        source = loopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), loopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        pressed = nil
        tap = nil
        source = nil
        unavailable = false
        Self.current = nil
    }

    fileprivate func process(_ type: CGEventType, point: CGPoint, modified: Bool) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            pressed = nil
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return false
        }
        guard let desktop, desktop.trusted else { return false }
        if type == .leftMouseUp {
            guard let target = pressed else { return false }
            pressed = nil
            if target.window?.minimizeButton?.contains(point) == true {
                Task { @MainActor in desktop.perform(.minimize, entry: target) }
            }
            return true
        }
        pressed = nil
        guard type == .leftMouseDown, !modified else { return false }
        let matches = desktop.entries.lazy.filter { !$0.subdued && $0.window?.minimizeButton?.contains(point) == true }
        guard !matches.isEmpty else { return false }
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &element) == .success,
            let element
        else { return false }
        AXUIElementSetMessagingTimeout(element, 0.045)
        var pid: pid_t = 0
        var subrole: CFTypeRef?
        guard AXUIElementGetPid(element, &pid) == .success,
            AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole) == .success,
            subrole as? String == kAXMinimizeButtonSubrole
        else { return false }
        // Two windows from the same app may have identical button bounds.
        // In that case leave the click to AppKit rather than guessing by focus.
        var owned = matches.filter { $0.app.id == pid }.makeIterator()
        guard let target = owned.next(), owned.next() == nil else { return false }
        pressed = target
        return true
    }
}
