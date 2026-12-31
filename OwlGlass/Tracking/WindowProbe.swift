// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import ApplicationServices
import Foundation

private let windowAttributes = [
    kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXMinimizedAttribute,
    kAXPositionAttribute, kAXSizeAttribute, kAXCloseButtonAttribute, kAXMainAttribute, "AXFullScreen",
]
private let windowAttributesWithButton = windowAttributes + [kAXMinimizeButtonAttribute]

extension AXUIElement {
    fileprivate func attribute(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, name as CFString, &result) == .success else { return nil }
        return result
    }

    fileprivate func element(_ name: String) -> AXUIElement? {
        guard let value = attribute(name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    fileprivate func set(_ name: String, _ flag: Bool) -> Bool {
        AXUIElementSetAttributeValue(self, name as CFString, flag ? kCFBooleanTrue : kCFBooleanFalse) == .success
    }

    fileprivate func isReadOnly(_ name: String) -> Bool {
        var writable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(self, name as CFString, &writable) == .success
            && !writable.boolValue
    }

    /// AX setters can report success before a window settles, or the app
    /// can clamp the requested size. Only publish geometry we read back.
    fileprivate func place(_ frame: CGRect, at target: CGRect) -> CGRect? {
        var size = target.size
        if size != frame.size, let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(self, kAXSizeAttribute as CFString, value)
        }
        var origin = target.origin
        if origin != frame.origin, let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(self, kAXPositionAttribute as CFString, value)
        }
        guard let pair = attributes([kAXPositionAttribute, kAXSizeAttribute]) else { return nil }
        return frameOfWindow(position: pair[0], size: pair[1])
    }

    fileprivate func attributes(_ names: [String]) -> [AnyObject]? {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(self, names as CFArray, [], &values) == .success,
            let array = values as? [AnyObject], array.count == names.count
        else { return nil }
        return array
    }

    fileprivate func buttonBounds() -> CGRect? {
        guard let values = attributes([kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute]),
            values[2] as? Bool == true
        else { return nil }
        return frameOfWindow(position: values[0], size: values[1])
    }

    fileprivate var movableFrame: CGRect? {
        guard
            let values = attributes([
                kAXPositionAttribute, kAXSizeAttribute, kAXRoleAttribute, kAXMinimizedAttribute, "AXFullScreen",
            ]), values[2] as? String == kAXWindowRole, values[3] as? Bool != true, values[4] as? Bool != true
        else { return nil }
        return frameOfWindow(position: values[0], size: values[1])
    }
}

private func frameOfWindow(position: AnyObject, size: AnyObject) -> CGRect? {
    guard CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
    var origin = CGPoint.zero
    var dimensions = CGSize.zero
    guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
        AXValueGetValue(size as! AXValue, .cgSize, &dimensions),
        origin.x.isFinite, origin.y.isFinite, dimensions.width.isFinite, dimensions.height.isFinite,
        dimensions.width > 0, dimensions.height > 0
    else { return nil }
    return CGRect(origin: origin, size: dimensions)
}

/// Use the same distinction between real windows and attached controls for
/// the taskbar, keyboard snapping and the last-window minimize shortcut.
private struct WindowProperties {
    enum Kind { case window, control, other }

    let element: AXUIElement
    let role: String
    let subrole: String?
    let title: String
    let minimized: Bool
    let frame: CGRect?
    let hasClose: Bool
    let main: Bool?
    let fullScreen: Bool
    let minimizeButton: AXUIElement?

    init?(_ element: AXUIElement, readButtons: Bool = false) {
        AXUIElementSetMessagingTimeout(element, 0.25)
        let names = readButtons ? windowAttributesWithButton : windowAttributes
        guard let values = element.attributes(names), let role = values[0] as? String else { return nil }
        self.element = element
        self.role = role
        subrole = values[1] as? String
        title = (values[2] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        minimized = values[3] as? Bool ?? false
        frame = frameOfWindow(position: values[4], size: values[5])
        hasClose = CFGetTypeID(values[6]) == AXUIElementGetTypeID()
        main = values[7] as? Bool
        fullScreen = values[8] as? Bool == true
        minimizeButton =
            readButtons && CFGetTypeID(values[9]) == AXUIElementGetTypeID() ? (values[9] as! AXUIElement) : nil
    }

    func kind(focused: Bool) -> Kind {
        guard role == kAXWindowRole else { return .other }
        let dialog = subrole == kAXDialogSubrole || subrole == kAXSystemDialogSubrole
        // Some cross-platform apps publish an unknown subrole.
        let generic =
            (subrole == nil || subrole == kAXUnknownSubrole)
            && (!title.isEmpty || hasClose) && (frame?.height ?? 0) >= 48
        guard subrole == kAXStandardWindowSubrole || dialog || generic else { return .other }

        // A Find bar can take keyboard focus but cannot become main.
        guard !hasClose, !minimized, !fullScreen, main == false else { return .window }
        if dialog {
            // AppKit labels the Caps Lock bubble and wider nonactivating
            // banners as dialogs. A real dialog can have a blank title bar.
            guard !focused, title.isEmpty, let frame, frame.height <= 128,
                let controls = element.attributes([
                    kAXModalAttribute, kAXTitleUIElementAttribute, kAXDefaultButtonAttribute,
                    kAXCancelButtonAttribute, kAXMinimizeButtonAttribute, kAXZoomButtonAttribute,
                ]), controls[0] as? Bool == false,
                !controls.dropFirst().contains(where: { CFGetTypeID($0) == AXUIElementGetTypeID() })
            else { return .window }
        }
        return element.isReadOnly(kAXMainAttribute) ? .control : .window
    }
}

enum WindowCommand {
    case raise, minimize, close
}

/// Hashes only narrow the set of windows to refresh. An unknown hash
/// triggers a full read, and a collision refreshes every matching window.
struct WindowChange: Sendable {
    static let events = AsyncStream.makeStream(of: WindowChange.self, bufferingPolicy: .bufferingNewest(256))

    let pid: pid_t
    let changed: CFHashCode?
    var titleOnly = false
}

private func windowChanged(
    _: AXObserver, _ element: AXUIElement, _ notification: CFString, context: UnsafeMutableRawPointer?
) {
    guard let context else { return }
    let hash: CFHashCode?
    switch notification as String {
    case kAXMovedNotification, kAXWindowMovedNotification, kAXResizedNotification,
        kAXWindowResizedNotification, kAXTitleChangedNotification:
        hash = CFHash(element)
    default: hash = nil
    }
    let change = WindowChange(
        pid: pid_t(Int(bitPattern: context)), changed: hash,
        titleOnly: notification as String == kAXTitleChangedNotification)
    WindowChange.events.continuation.yield(change)
}

/// Each process has its own isolation domain. No AX object crosses between
/// actors and a busy app cannot block the UI or actions on another app.
actor WindowProbe {
    private let pid: pid_t
    private let app: AXUIElement
    private var observer: AXObserver?
    private var corrections: [UUID: (frame: CGRect, target: CGRect, time: ContinuousClock.Instant)] = [:]
    private var tracked: [(element: AXUIElement, info: WindowInfo)] = []
    private var minimizedByHiding: UUID?
    private var changingVisibility = false

    init(pid: pid_t) {
        self.pid = pid
        app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.35)
    }

    isolated deinit {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    private func listen() {
        guard observer == nil else { return }
        var newObserver: AXObserver?
        guard AXObserverCreate(pid, windowChanged, &newObserver) == .success, let newObserver else { return }
        // Observe app-wide changes to discover new windows. Title and destroy
        // notifications are scoped to windows to avoid unrelated UI churn.
        let names = [
            kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
            kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
            kAXWindowMovedNotification, kAXWindowResizedNotification,
        ]
        for name in names {
            let result = AXObserverAddNotification(
                newObserver, app, name as CFString, UnsafeMutableRawPointer(bitPattern: Int(pid))
            )
            if result == .cannotComplete || result == .invalidUIElement { return }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(newObserver), .commonModes)
        observer = newObserver
    }

    private func listen(to window: AXUIElement) {
        guard let observer else { return }
        for name in [
            kAXTitleChangedNotification, kAXUIElementDestroyedNotification, kAXMovedNotification,
            kAXResizedNotification,
        ] {
            AXObserverAddNotification(observer, window, name as CFString, UnsafeMutableRawPointer(bitPattern: Int(pid)))
        }
    }

    func read(
        area: WindowArea, owner: RunningApp, space: SpaceSnapshot, afterRelease: Bool = false,
        changed: Set<CFHashCode>? = nil, trackMinimizeButtons: Bool = true
    ) -> WindowRead {
        if !owner.hidden && !changingVisibility { minimizedByHiding = nil }
        // Move, resize and title notifications name the affected windows.
        // Membership and focus notifications still enumerate the whole app.
        if observer != nil, !afterRelease, let changed, !changed.isEmpty,
            changed.isSubset(of: Set(tracked.map { CFHash($0.element) }))
        {
            return inspect(
                tracked.map(\.element), area: area, owner: owner, space: space,
                selective: changed, afterRelease: false, trackMinimizeButtons: trackMinimizeButtons)
        }
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value)
        switch error {
        case .success: break
        case .attributeUnsupported, .notImplemented: return .unavailable
        case .noValue:
            tracked = []
            corrections.removeAll()
            listen()
            return .windows([])
        default: return .retry
        }
        guard let windows = value as? [AXUIElement] else { return .retry }
        return inspect(
            windows, area: area, owner: owner, space: space, selective: nil,
            afterRelease: afterRelease, trackMinimizeButtons: trackMinimizeButtons)
    }

    private func inspect(
        _ windows: [AXUIElement], area: WindowArea, owner: RunningApp, space: SpaceSnapshot,
        selective: Set<CFHashCode>?, afterRelease: Bool, trackMinimizeButtons: Bool
    ) -> WindowRead {
        let reconnecting = observer == nil
        listen()
        let focused = windows.isEmpty || selective != nil ? nil : app.element(kAXFocusedWindowAttribute)
        let readButtons = trackMinimizeButtons && !owner.hidden
        var next: [(element: AXUIElement, info: WindowInfo)] = []
        var mainIndex: Int?
        var seen = Set<AXUIElement>()
        next.reserveCapacity(windows.count)
        for (index, element) in windows.enumerated() {
            // Deduplicate only by AX identity. Distinct documents can share a title and frame.
            guard selective != nil || seen.insert(element).inserted else { continue }
            let previous =
                tracked.indices.contains(index) && CFEqual(tracked[index].element, element)
                ? tracked[index].info : tracked.first { CFEqual($0.element, element) }?.info
            if let selective, let previous, !selective.contains(CFHash(element)) {
                next.append((element, previous))
                continue
            }
            guard let properties = WindowProperties(element, readButtons: readButtons) else {
                if let previous { next.append((element, previous)) }
                continue
            }
            let isFocused =
                focused.map { CFEqual($0, element) } ?? (selective != nil ? previous?.focused : nil)
                ?? (properties.main == true)
            guard properties.kind(focused: isFocused) == .window else { continue }
            if previous == nil || reconnecting { listen(to: element) }
            if properties.main == true { mainIndex = next.count }
            let frame = properties.frame
            let minimized = properties.minimized
            let fullScreen = properties.fullScreen
            let hiddenHere = owner.hidden && previous != nil && previous?.id == minimizedByHiding
            var info = WindowInfo(
                id: previous?.id ?? UUID(), title: properties.title,
                frame: minimized ? previous?.frame ?? frame : frame ?? previous?.frame,
                minimized: minimized || hiddenHere,
                focused: isFocused,
                canClose: properties.hasClose, fullScreen: fullScreen
            )
            if !minimized, !owner.hidden, !fullScreen,
                let frame, space.contains(info, of: owner), let target = area.fit(frame, previous: previous?.frame)
            {
                // Rate limit refusals only. A successful correction can be
                // overwritten by the next drag event. A new taskbar height
                // also needs an immediate correction at the same position.
                let now = ContinuousClock.now
                let throttled =
                    corrections[info.id].map { last in
                        last.frame == frame && last.target == target && now - last.time < .milliseconds(240)
                    } ?? false
                if afterRelease || !throttled {
                    if let actual = element.place(frame, at: target) {
                        info.frame = actual
                        if area.overlapsBar(actual),
                            let fallback = area.fallback(
                                for: actual, after: target, positionLocked: element.isReadOnly(kAXPositionAttribute))
                        {
                            info.frame = element.place(actual, at: fallback) ?? actual
                        }
                    }
                    if area.overlapsBar(info.frame ?? frame) {
                        if corrections[info.id] == nil { retryAfterSettling(info.id) }
                        corrections[info.id] = (frame, target, now)
                    } else {
                        corrections[info.id] = nil
                    }
                }
            } else {
                corrections[info.id] = nil
            }
            // Read the hit target at its corrected position.
            if !minimized, !fullScreen { info.minimizeButton = properties.minimizeButton?.buttonBounds() }
            next.append((element, info))
        }
        // Keep the document active when an unlisted control owns focus.
        if focused != nil, let mainIndex, !next.contains(where: { $0.info.focused }) {
            next[mainIndex].info.focused = true
        }
        tracked = next
        if !corrections.isEmpty {
            let live = Set(next.map(\.info.id))
            corrections = corrections.filter { live.contains($0.key) }
        }
        return .windows(next.map(\.info))
    }

    /// An app can overwrite both placement attempts during a live resize.
    /// Give an unresolved window one check after the write throttle expires.
    private func retryAfterSettling(_ id: UUID) {
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard corrections[id] != nil, let window = tracked.first(where: { $0.info.id == id }) else { return }
            WindowChange.events.continuation.yield(WindowChange(pid: pid, changed: CFHash(window.element)))
        }
    }

    func currentFrame(of id: UUID) -> CGRect? {
        tracked.first { $0.info.id == id }?.element.movableFrame
    }

    func move(_ id: UUID, to display: Display.ID, in area: WindowArea) -> Bool {
        guard let element = tracked.first(where: { $0.info.id == id })?.element,
            let current = element.movableFrame, let target = area.moved(current, to: display)
        else { return false }
        return place(element, from: current, to: target, in: area)
    }

    // A window can appear between the last notification and a command.
    // Check untracked elements before redirecting a snap or hiding an app.
    private func kind(of element: AXUIElement, focused: Bool? = nil) -> WindowProperties.Kind {
        if tracked.contains(where: { CFEqual($0.element, element) }) { return .window }
        guard let properties = WindowProperties(element) else { return .other }
        let isFocused = focused ?? app.element(kAXFocusedWindowAttribute).map { CFEqual($0, element) } ?? true
        return properties.kind(focused: isFocused)
    }

    func snap(_ position: SnapPosition, in area: WindowArea, display: Display.ID?, window id: UUID?) -> Bool {
        let element: AXUIElement?
        if let id {
            element = tracked.first(where: { $0.info.id == id })?.element
        } else {
            guard let focused = app.element(kAXFocusedWindowAttribute) else { return false }
            switch kind(of: focused, focused: true) {
            case .window: element = focused
            case .control: element = app.element(kAXMainWindowAttribute)
            case .other: return false
            }
        }
        guard let element, let current = element.movableFrame,
            let screen = display ?? Display.bestMatch(current, in: area.displays),
            let target = area.target(position, displayID: screen)
        else { return false }
        return place(element, from: current, to: target, in: area)
    }

    private func place(_ element: AXUIElement, from current: CGRect, to target: CGRect, in area: WindowArea) -> Bool {
        if current == target { return true }
        guard let applied = element.place(current, at: target) else { return false }
        if applied.matches(target, tolerance: 1) { return true }
        // Some apps cap a resize at the edge of the old display. Repeat
        // once after the origin has moved to the destination display.
        let actual = element.place(applied, at: target) ?? applied
        if let safe = area.fit(actual) { _ = element.place(actual, at: safe) }
        return actual.matches(target, tolerance: 2)
    }

    // Count minimized siblings too. Restoring one of those later must not
    // also bring this window back with the whole app. Keep unknowns on AX errors.
    private func isOnlyWindow(_ window: AXUIElement) -> Bool {
        guard let windows = app.attribute(kAXWindowsAttribute) as? [AXUIElement], windows.contains(window)
        else { return false }
        return windows.allSatisfy { CFEqual($0, window) || kind(of: $0) == .control }
    }

    /// The last visible window can leave the screen without ever entering
    /// the Dock. For an individual window with siblings, use the app's own
    /// minimized state while its windows are already off screen. Restore
    /// the app even if the request times out or the window closes.
    private func changeVisibility(_ window: AXUIElement, id: UUID, minimizing: Bool) async -> Bool {
        guard !changingVisibility, let attributes = window.attributes([kAXMinimizedAttribute, "AXFullScreen"]),
            attributes[1] as? Bool != true
        else { return false }
        let wasHidden = app.attribute(kAXHiddenAttribute) as? Bool == true
        let isMinimized = attributes[0] as? Bool == true
        guard isMinimized != minimizing else { return true }
        changingVisibility = true
        defer { changingVisibility = false }

        if minimizing, !wasHidden, isOnlyWindow(window), app.set(kAXHiddenAttribute, true) {
            minimizedByHiding = id
            return true
        }

        guard wasHidden || app.set(kAXHiddenAttribute, true) else { return false }
        defer {
            if !wasHidden { _ = app.set(kAXHiddenAttribute, false) }
        }
        guard window.set(kAXMinimizedAttribute, minimizing) else { return false }
        // AppKit sometimes services AXMinimized on its next run-loop turn.
        for _ in 0..<8 {
            if window.attribute(kAXMinimizedAttribute) as? Bool == minimizing { return true }
            try? await Task.sleep(for: .milliseconds(12))
        }
        return window.attribute(kAXMinimizedAttribute) as? Bool == minimizing
    }

    func perform(_ command: WindowCommand, on id: UUID) async -> Bool {
        guard let target = tracked.first(where: { $0.info.id == id }) else { return false }
        let window = target.element
        switch command {
        case .minimize:
            return await changeVisibility(window, id: id, minimizing: true)
        case .raise:
            if window.attribute(kAXMinimizedAttribute) as? Bool == true {
                guard await changeVisibility(window, id: id, minimizing: false) else { return false }
            }
            minimizedByHiding = nil
            if app.attribute(kAXHiddenAttribute) as? Bool == true { _ = app.set(kAXHiddenAttribute, false) }
            _ = app.set(kAXFrontmostAttribute, true)
            _ = window.set(kAXMainAttribute, true)
            return AXUIElementPerformAction(window, kAXRaiseAction as CFString) == .success
                || window.attribute(kAXMainAttribute) as? Bool == true
        case .close:
            guard let button = window.element(kAXCloseButtonAttribute) else { return false }
            return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
        }
    }
}
