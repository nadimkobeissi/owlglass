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

    init() {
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
        collectionBehavior = [
            .canJoinAllSpaces, .canJoinAllApplications, .transient, .ignoresCycle, .fullScreenAuxiliary,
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

final class TaskbarPopup: GlassPanel {
    enum Kind { case launcher, dashboard }

    let kind: Kind
    var contentHeight: CGFloat
    private var targetFrame: CGRect?

    init(_ kind: Kind) {
        self.kind = kind
        contentHeight = kind == .launcher ? 508 : 410
        super.init()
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
    var navigate: ((Int) -> Void)?
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func present() {
        alphaValue = 0
        makeKeyAndOrderFront(nil)

        // Animate the glass independently of layout, pivoting around the
        // bottom corner above the button that opened the panel.
        if !reduceMotion, let layer = glass.layer {
            let scale: CGFloat = 0.96
            let edge: CGFloat = kind == .launcher ? 0 : 1
            let start = CGAffineTransform(
                translationX: (edge - layer.anchorPoint.x) * layer.bounds.width * (1 - scale),
                y: -layer.anchorPoint.y * layer.bounds.height * (1 - scale)
            ).scaledBy(x: scale, y: scale)
            let reveal = CABasicAnimation(keyPath: "transform")
            reveal.fromValue = CATransform3DMakeAffineTransform(start)
            reveal.toValue = CATransform3DIdentity
            reveal.duration = 0.22
            reveal.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.3, 1)
            layer.add(reveal, forKey: "reveal")
        }
        animate(for: reduceMotion ? 0.1 : 0.18) { animator().alphaValue = 1 }
    }

    func place(at target: CGRect) {
        // During a resize, frame is an intermediate value. Compare destinations
        // so unrelated taskbar refreshes don't restart the animation.
        guard target != targetFrame else { return }
        targetFrame = target
        guard isVisible else {
            setFrame(target, display: true)
            return
        }
        // Only animate content height. A move must supersede any pending resize.
        let resize = frame.origin == target.origin && frame.width == target.width
        animate(for: resize && !reduceMotion ? 0.18 : 0) { animator().setFrame(target, display: true) }
    }

    private func animate(for duration: TimeInterval, _ changes: () -> Void) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            changes()
        }
    }

    // The field editor consumes arrow keys before SwiftUI's move commands.
    // Leave them alone while an input method is composing text.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let navigate,
            event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
            (firstResponder as? NSTextView)?.hasMarkedText() != true
        {
            switch event.specialKey {
            case .downArrow:
                navigate(1)
                return
            case .upArrow:
                navigate(-1)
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

    override func cancelOperation(_ sender: Any?) { dismiss?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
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
    @ObservationIgnored private var press: (source: BarItemID, point: CGPoint)?
    @ObservationIgnored private var hint: GlassPanel?
    private let panel = TaskbarPanel()
    private let reorder: ([Entry]) -> Void
    private let hover = HoverPreview()
    var presenting = false
    let app: OwlGlassController
    var screen: Display

    init(app: OwlGlassController, screen: Display, contents: BarContents, reorder: @escaping ([Entry]) -> Void) {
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
        panel.collectionBehavior = [
            .canJoinAllSpaces, .canJoinAllApplications, .stationary,
            .ignoresCycle, .fullScreenAuxiliary,
        ]
        position()
        panel.host(BarView(bar: self))
        panel.orderFrontRegardless()
    }

    func update(screen: Display, contents: BarContents) {
        let moved = layout != contents.layout || self.screen != screen
        if moved || self.contents != contents { hover.dismiss() }
        if moved { endDrag() }
        if self.screen != screen { self.screen = screen }
        if self.contents != contents { self.contents = contents }
        if moved || panel.appearance?.name != app.preferences.appearance.native?.name { position() }
        if !panel.isVisible { panel.orderFrontRegardless() }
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

    func preview(_ entry: Entry?, x: CGFloat = 0) {
        hover.dismiss()
        if let entry, !presenting, drag == nil {
            let current = app.desktop.entries.first { $0.id == entry.id } ?? entry
            hover.show(current, x: layout.frame.minX + x, bar: self)
        }
    }

    func popupFrame(size: CGSize, center: CGFloat) -> CGRect {
        let visible = screen.visible.insetBy(dx: 10, dy: 10)
        let x = min(max(center - size.width / 2, visible.minX), visible.maxX - size.width)
        let y = layout.frame.maxY + 8
        return CGRect(x: x.rounded(), y: y, width: size.width, height: size.height)
    }
}

struct BarDrag: Equatable {
    let source: BarItemID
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
        let destination = layout.destination(point, asApp: event.modifierFlags.contains(.option))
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
            if moved { drop(source, at: destination) } else if contents.hit(point) == source { activate(source) }
        }
        return true
    }

    func contextMenu(at point: CGPoint) -> NSMenu {
        var pin: VisiblePin?
        var group: TaskGroup?
        switch contents.hit(point) {
        case .pin(let id): pin = contents.pins.first { $0.id == id }
        case .task(let id): group = contents.visible.first { $0.id == id }
        case nil: break
        }
        return NSHostingMenu(rootView: TaskbarMenu(owner: app, pin: pin, group: group))
    }

    private func endDrag() {
        press = nil
        if drag != nil { drag = nil }
        hint?.orderOut(nil)
    }

    private func updateDrag(_ source: BarItemID, _ destination: BarDrop, x: CGFloat) {
        let label: String
        switch (source, destination) {
        case (_, .cancel): label = "Release to cancel"
        case (.pin(.app), .task): label = "Unpin app"
        case (.pin(.window), .task): label = "Unpin and move window"
        case (.pin, .pin): label = "Move pin"
        case (.task(let id), .pin(_, let asApp)):
            let group = contents.visible.first { $0.id == id }
            let window = group?.grouped == false && group?.first.window != nil
            label = window && !asApp ? "Pin window   ·   ⌥ Pin app" : "Pin app"
        case (.task, .task): label = "Move   ·   Drag left to pin"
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

    func activate(_ item: BarItemID, toggle: Bool = true) {
        hover.dismiss()
        app.dismissPopup()
        switch item {
        case .pin(let id):
            guard let pin = contents.pins.first(where: { $0.id == id }) else { return }
            if let entry = pin.window {
                app.desktop.select(entry, toggle: toggle)
            } else if let item = pin.pin.application {
                app.activatePin(item)
            }
        case .task(let id):
            guard let group = contents.visible.first(where: { $0.id == id }) else { return }
            if group.grouped {
                choosing = choosing == id ? nil : id
            } else {
                app.desktop.select(group.first, toggle: toggle)
            }
        }
    }

    func drop(_ source: BarItemID, at destination: BarDrop) {
        let preferences = app.preferences
        switch destination {
        case .cancel: return
        case .pin(let slot, let asApp):
            let target: TaskbarPin
            switch source {
            case .pin(let id):
                guard let original = contents.pins.first(where: { $0.id == id }) else { return }
                target = original.pin
            case .task(let id):
                guard let group = contents.visible.first(where: { $0.id == id }) else { return }
                if !asApp, !group.grouped, let window = group.first.window {
                    target = .window(window.id)
                } else if let url = group.first.app.url {
                    target = .app(ApplicationItem(url: url, name: group.first.app.name))
                } else {
                    return
                }
            }
            let anchor = contents.pins.indices.contains(slot) ? contents.pins[slot].id : nil
            preferences.pinList.place(target, before: anchor)
        case .task(let index):
            if let reordered = contents.reordered(source, to: index) {
                reorder(reordered)
            }
            if case .pin(let id) = source { preferences.pinList.remove(id) }
        }
    }
}
