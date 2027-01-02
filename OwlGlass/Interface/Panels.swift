// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

extension Appearance {
    var native: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }
}

/// A nonactivating panel preserves the front app when the user clicks a task.
@MainActor
class GlassPanel: NSPanel {
    let glass = NSGlassEffectView()
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(stationary: Bool = false, joinsFullScreen: Bool = false) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isMovable = false
        isExcludedFromWindowsMenu = true
        animationBehavior = .none
        level = .floating
        // Follow ordinary desktops, but leave full-screen Spaces to their apps.
        collectionBehavior = [
            .canJoinAllSpaces, .ignoresCycle, stationary ? .stationary : .transient,
            joinsFullScreen ? [.canJoinAllApplications, .fullScreenAuxiliary] : .fullScreenNone,
        ]
        acceptsMouseMovedEvents = true
        glass.style = .regular
        contentView = glass
    }

    func host(_ view: some View) {
        let host = ClickHostingView(rootView: view)
        host.sizingOptions = []
        host.frame = glass.bounds
        host.autoresizingMask = [.width, .height]
        glass.contentView = host
    }
}

private final class ClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor @Observable
final class DashboardPresentation {
    var active = false
    var scrollable = false
}

final class TaskbarPopup: GlassPanel {
    enum Kind { case launcher, dashboard }

    let kind: Kind
    var contentHeight: CGFloat?
    private(set) lazy var dashboard = DashboardPresentation()
    private var targetFrame: CGRect?
    private enum Phase { case measuring, revealing, ready, closing }
    private var phase = Phase.ready
    private var preparation: Task<Void, Never>?

    init(_ kind: Kind) {
        self.kind = kind
        contentHeight = kind == .launcher ? 508 : nil
        // The global launcher shortcut also works in a full-screen app.
        super.init(joinsFullScreen: kind == .launcher)
        title = kind == .launcher ? "OwlGlass" : "OwlGlass Dashboard"
        glass.cornerRadius = 28
        // Key-window glass can draw outside its rounded outline. Clip that
        // layer so the window shadow follows the same continuous corners.
        glass.wantsLayer = true
        glass.layer?.cornerRadius = glass.cornerRadius
        glass.layer?.cornerCurve = .continuous
        glass.layer?.masksToBounds = true
        level = .popUpMenu
    }

    override var canBecomeKey: Bool { true }
    var dismiss: (() -> Void)?
    var launcher: LauncherState?
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func present() {
        alphaValue = 0
        launcher?.commandHeld = commandOnly(NSEvent.modifierFlags)
        if kind == .dashboard { phase = .measuring }
        makeKeyAndOrderFront(nil)
        guard kind == .dashboard else {
            reveal(duration: 0.18)
            return
        }

        // Measure once at the available height. Give initial agenda and player
        // results a bounded window to arrive without resizing on every result.
        preparation = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            guard let self, isVisible, phase == .measuring else { return }
            if let targetFrame {
                updateScrolling(for: targetFrame)
                if frame != targetFrame { setFrame(targetFrame, display: false) }
            }
            glass.layoutSubtreeIfNeeded()
            phase = .revealing
            dashboard.active = true
            reveal(duration: 0.21)
        }
    }

    private func reveal(duration: TimeInterval) {
        if !reduceMotion {
            scale(from: foldedTransform, to: CATransform3DIdentity, duration: kind == .dashboard ? duration : 0.22)
        }
        animate(for: reduceMotion ? 0.1 : duration) {
            animator().alphaValue = 1
        } completion: { [weak self] in
            guard let self, phase == .revealing, let targetFrame else { return }
            phase = .ready
            // A late result should cause at most one resize after the reveal.
            updateScrolling(for: targetFrame)
            if frame != targetFrame { resize(to: targetFrame) }
        }
    }

    func dismissPanel() {
        guard phase != .closing else { return }
        preparation?.cancel()
        phase = .closing
        ignoresMouseEvents = true
        if kind == .dashboard { dashboard.active = false }
        guard kind == .dashboard, isVisible, alphaValue > 0 else {
            finishDismissal()
            return
        }
        let duration = reduceMotion ? 0.09 : 0.14
        if !reduceMotion {
            let current = glass.layer?.presentation()?.transform ?? CATransform3DIdentity
            scale(from: current, to: foldedTransform, duration: duration)
        }
        animate(for: duration) {
            animator().alphaValue = 0
        } completion: { [self] in
            finishDismissal()
        }
    }

    private func finishDismissal() {
        orderOut(nil)
        glass.contentView = nil
    }

    // Pivot the glass at the taskbar corner, leaving the scroll view at
    // its actual size throughout the transition.
    private var foldedTransform: CATransform3D {
        let anchor = glass.layer?.anchorPoint ?? .zero
        let scale: CGFloat = kind == .dashboard ? 0.978 : 0.96
        let edge: CGFloat = kind == .dashboard ? 1 : 0
        let transform = CGAffineTransform(
            translationX: (edge - anchor.x) * glass.bounds.width * (1 - scale),
            y: -anchor.y * glass.bounds.height * (1 - scale)
        ).scaledBy(x: scale, y: scale)
        return CATransform3DMakeAffineTransform(transform)
    }

    private func scale(from: CATransform3D, to: CATransform3D, duration: TimeInterval) {
        let animation = CABasicAnimation(keyPath: "transform")
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = kind == .launcher ? CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1) : timing
        if phase == .closing {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }
        glass.layer?.add(animation, forKey: "reveal")
    }

    func place(at target: CGRect) {
        guard phase != .closing else { return }
        if phase == .ready { updateScrolling(for: target) }
        guard target != targetFrame else { return }
        targetFrame = target
        guard phase == .ready else { return }
        if isVisible {
            resize(to: target)
        } else {
            setFrame(target, display: false)
        }
    }

    private func updateScrolling(for target: CGRect) {
        if kind == .dashboard, let contentHeight {
            dashboard.scrollable = contentHeight > target.height
        }
    }

    private func resize(to target: CGRect) {
        // Only animate content height. A move must supersede any pending resize.
        let resize = frame.origin == target.origin && frame.width == target.width
        animate(for: resize && !reduceMotion ? 0.18 : 0) { animator().setFrame(target, display: true) }
    }

    private var timing: CAMediaTimingFunction {
        switch phase {
        case .revealing: CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1)
        case .closing: CAMediaTimingFunction(controlPoints: 0.35, 0, 0.75, 0.65)
        default: CAMediaTimingFunction(name: .easeOut)
        }
    }

    private func animate(
        for duration: TimeInterval, _ changes: () -> Void,
        completion: (@MainActor @Sendable () -> Void)? = nil
    ) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = timing
            if let completion {
                context.completionHandler = { MainActor.assumeIsolated { completion() } }
            }
            changes()
        }
    }

    // The field editor consumes arrow keys before SwiftUI's move commands.
    // Leave them alone while an input method is composing text.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .flagsChanged { launcher?.commandHeld = commandOnly(event.modifierFlags) }
        if event.type == .keyDown, launcherShortcut(event) { return }
        if event.type == .keyDown, let launcher,
            event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
            (firstResponder as? NSTextView)?.hasMarkedText() != true
        {
            if event.charactersIgnoringModifiers == "\u{1B}" {
                cancelOperation(nil)
                return
            }
            switch event.specialKey {
            case .downArrow:
                launcher.move(1)
                return
            case .upArrow:
                launcher.move(-1)
                return
            default: break
            }
        }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        dismiss?()
    }

    override func cancelOperation(_ sender: Any?) {
        guard let launcher else {
            dismiss?()
            return
        }
        let editor = firstResponder as? NSTextView
        if editor?.hasMarkedText() != true { launcher.escape(editor: editor) }
    }

    private func commandOnly(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.intersection([.command, .option, .control, .shift]) == .command
    }

    private func launcherShortcut(_ event: NSEvent) -> Bool {
        guard let launcher, commandOnly(event.modifierFlags),
            (firstResponder as? NSTextView)?.hasMarkedText() != true, let hit = launcher.current
        else { return false }
        if event.charactersIgnoringModifiers == "k" {
            let menu = launcher.menu(for: hit)
            menu.popUp(positioning: nil, at: CGPoint(x: glass.bounds.midX, y: 44), in: glass)
            return true
        }
        if event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == "\u{3}" {
            if hit.location != nil { launcher.reveal(hit) } else { NSSound.beep() }
            return true
        }
        return false
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if launcherShortcut(event) { return true }
        if event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
            let key = event.charactersIgnoringModifiers,
            let action = [
                "a": #selector(NSText.selectAll(_:)), "x": #selector(NSText.cut(_:)),
                "v": #selector(NSText.paste(_:)), "c": #selector(NSText.copy(_:)),
            ][key],
            NSApp.sendAction(action, to: firstResponder, from: self)
        {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

/// Handle internal reordering without taking ownership of Finder file drags.
private final class TaskbarPanel: GlassPanel {
    weak var owner: BarController?
    override func sendEvent(_ event: NSEvent) {
        if owner?.handle(event) == true { return }
        super.sendEvent(event)
    }
}

@Observable @MainActor
final class BarController {
    private(set) var contents: BarContents
    var layout: BarLayout { contents.layout }
    var choosing: Entry.ID?
    private(set) var drag: BarDrag?
    private var press: (source: BarItem.ID, point: CGPoint)?
    @ObservationIgnored private var hint: GlassPanel?
    private let panel = TaskbarPanel(stationary: true)
    private let reorder: ([Entry]) -> Void
    private let hover = HoverPreview()
    var presenting = false
    let app: OwlGlassController
    var screen: Display

    // The panel handles pin clicks for reordering, bypassing SwiftUI's pressed state.
    var pressedPin: TaskbarPin.ID? {
        guard case .pin(let id) = press?.source, drag == nil else { return nil }
        return id
    }

    init(
        app: OwlGlassController, screen: Display, contents: BarContents, covered: Bool = false,
        reorder: @escaping ([Entry]) -> Void
    ) {
        self.app = app
        self.screen = screen
        self.contents = contents
        self.reorder = reorder
        panel.owner = self
        panel.title = "OwlGlass Taskbar"
        panel.hasShadow = false
        panel.canHide = false
        panel.glass.cornerRadius = 0
        // Above normal windows, floating tools, the Dock, and status panels.
        // Leave system menus and protected system UI accessible.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        position()
        panel.host(BarView(bar: self))
        updateVisibility(covered: covered)
    }

    func update(screen: Display, contents: BarContents, covered: Bool = false) {
        let moved = layout != contents.layout || self.screen != screen
        if moved || self.contents != contents { hover.dismiss() }
        // A launcher and a full-width task can trade places without
        // changing the total space used. Discard stale insertion points.
        if moved || (press != nil && self.contents.pins.map(\.id) != contents.pins.map(\.id)) { endDrag() }
        if let choosing, contents.item(.task(choosing))?.group?.grouped != true { self.choosing = nil }
        if self.screen != screen { self.screen = screen }
        if self.contents != contents { self.contents = contents }
        if moved || panel.appearance?.name != app.preferences.appearance.native?.name { position() }
        updateVisibility(covered: covered)
    }

    private func updateVisibility(covered: Bool) {
        if covered {
            guard panel.isVisible else { return }
            endDrag()
            hover.dismiss()
            panel.orderOut(nil)
        } else if !panel.isVisible {
            panel.orderFrontRegardless()
        }
    }

    func close() {
        endDrag()
        hover.dismiss()
        panel.glass.contentView = nil
        panel.close()
    }

    private func position() {
        let frame = layout.frame
        let appearance = app.preferences.appearance.native
        let changingStyle = panel.appearance?.name != appearance?.name
        // Avoid crossfading a stale snapshot when the user changes both
        // density and appearance together. Keep the existing panel and level.
        let replaceContent = changingStyle && panel.frame.size != frame.size && panel.isVisible
        if replaceContent { panel.glass.contentView = nil }
        if changingStyle { panel.appearance = appearance }
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
        }
        if replaceContent { panel.host(BarView(bar: self)) }
    }

    func dismissPreview() {
        hover.dismiss()
    }

    func preview(_ entry: Entry, x: CGFloat, hovering: Bool) {
        guard hovering else {
            hover.leave(entry.id)
            return
        }
        guard !presenting, drag == nil else { return }
        let current = app.desktop.entries.first { $0.id == entry.id } ?? entry
        hover.show(current, x: layout.frame.minX + x, bar: self)
    }

    func popupFrame(size: CGSize, center: CGFloat) -> CGRect {
        let visible = screen.visible.insetBy(dx: 10, dy: 10)
        let x = min(max(center - size.width / 2, visible.minX), visible.maxX - size.width)
        let y = layout.frame.maxY + 8
        return CGRect(x: x.rounded(), y: y, width: size.width, height: size.height)
    }
}

struct BarDrag: Equatable {
    let source: BarItem.ID
    let drop: BarDrop
    let label: String
}

extension BarController {
    fileprivate func handle(_ event: NSEvent) -> Bool {
        if event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            endDrag()
            hover.dismiss()
            guard let view = panel.contentView else { return false }
            // Create one menu for this click. Avoid retaining a responder
            // and its menu delegate for every transient taskbar button.
            let menu = contextMenu(at: event.locationInWindow)
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return true
        }
        guard event.type == .leftMouseDown || event.type == .leftMouseDragged || event.type == .leftMouseUp
        else { return false }
        let point = event.locationInWindow
        if event.type == .leftMouseDown {
            endDrag()
            guard !event.modifierFlags.contains(.control), let item = contents.hit(point) else { return false }
            press = (item, point)
            return true
        }
        guard let press else { return false }
        let source = press.source
        let destination = contents.destination(point, asApp: event.modifierFlags.contains(.option))
        if event.type == .leftMouseDragged {
            if drag == nil {
                guard hypot(point.x - press.point.x, point.y - press.point.y) >= 5 else { return true }
                hover.dismiss()
                app.dismissPopup()
                choosing = nil
            }
            updateDrag(source, destination, x: point.x)
        } else {
            let moved = drag != nil
            endDrag()
            guard let item = contents.item(source) else { return true }
            if moved { drop(item, at: destination) } else if contents.hit(point) == source { activate(item) }
        }
        return true
    }

    func contextMenu(at point: CGPoint) -> NSMenu {
        let item = contents.hit(point).flatMap(contents.item)
        return NSHostingMenu(rootView: TaskbarMenu(owner: app, item: item))
    }

    private func endDrag() {
        if press != nil { press = nil }
        if drag != nil { drag = nil }
        hint?.orderOut(nil)
    }

    private func updateDrag(_ source: BarItem.ID, _ destination: BarDrop, x: CGFloat) {
        guard let item = contents.item(source) else { return }
        let label: String
        switch (item.pin, destination) {
        case (_, .cancel): label = "Release to cancel"
        case (.app, .task): label = "Unpin app"
        case (.window, .task): label = "Unpin and move window"
        case (.some, .pin): label = "Move pin"
        case (nil, .pin(_, let asApp)):
            let window = item.group?.grouped == false && item.group?.first.window != nil
            label = window && !asApp ? "Pin window   ·   ⌥ Pin app" : "Pin app"
        case (nil, .task): label = "Move   ·   Drag left to pin"
        }
        let next = BarDrag(source: source, drop: destination, label: label)
        if hint == nil {
            let panel = GlassPanel()
            panel.ignoresMouseEvents = true
            panel.glass.cornerRadius = 16
            panel.level = .popUpMenu
            hint = panel
        }
        guard let hint else { return }
        hint.setFrame(popupFrame(size: CGSize(width: 212, height: 36), center: layout.frame.minX + x), display: false)
        if drag?.label != label {
            hint.appearance = panel.appearance
            hint.host(Text(label).font(.callout.weight(.medium)).frame(maxWidth: .infinity, maxHeight: .infinity))
        }
        if drag != next { drag = next }
        if !hint.isVisible { hint.orderFrontRegardless() }
    }

    func activate(_ item: BarItem, toggle: Bool = true) {
        hover.dismiss()
        app.dismissPopup()
        switch item {
        case .pin(let pin):
            if let entry = pin.window {
                app.desktop.select(entry, toggle: toggle)
            } else if let appPin = pin.pin.application {
                app.activatePin(appPin)
            }
        case .task(let group, _):
            if group.grouped && toggle {
                choosing = choosing == group.id ? nil : group.id
            } else {
                app.desktop.select(group.keyboardTarget, toggle: toggle)
            }
        }
    }

    private func drop(_ source: BarItem, at destination: BarDrop) {
        let preferences = app.preferences
        switch destination {
        case .cancel: return
        case .pin(let slot, let asApp):
            let target: TaskbarPin
            if let pin = source.pin {
                target = pin
            } else if let group = source.group, !asApp, !group.grouped, let window = group.first.window {
                target = .window(window.id)
            } else if let item = source.group?.first.app.item {
                target = .app(item)
            } else {
                return
            }
            preferences.pinList.place(target, before: contents.pinAnchor(at: slot))
        case .task(let index):
            if let reordered = contents.reordered(source.id, to: index) {
                reorder(reordered)
            }
            if let pin = source.pin { preferences.pinList.remove(pin.id) }
        }
    }
}
