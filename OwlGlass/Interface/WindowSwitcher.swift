// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

private func switcherEvent(
    _: CGEventTapProxy, type: CGEventType, event: CGEvent, _: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    // The tap runs on the main run loop. Ignore ordinary typing before reading a key code.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { WindowSwitcher.current?.recover() }
        return .passUnretained(event)
    }
    let flags = event.flags
    let keyboard = type == .keyDown || type == .keyUp
    if keyboard, !flags.contains(.maskCommand),
        MainActor.assumeIsolated({ WindowSwitcher.current?.pressed.isEmpty != false })
    {
        return .passUnretained(event)
    }
    let code = keyboard ? Int(event.getIntegerValueField(.keyboardEventKeycode)) : 0
    let repeating = keyboard && event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    let consume = MainActor.assumeIsolated {
        guard let switcher = WindowSwitcher.current else { return false }
        switch type {
        case .leftMouseDown, .rightMouseDown:
            switcher.cancelOutsideClick()
        case .flagsChanged, .keyDown, .keyUp:
            return switcher.handle(type, code: code, flags: flags, repeating: repeating)
        default: break
        }
        return false
    }
    return consume ? nil : .passUnretained(event)
}

@MainActor @Observable
final class WindowSwitcher {
    fileprivate static weak var current: WindowSwitcher?
    private(set) var unavailable = false
    private(set) var cycle: WindowCycle?
    private(set) var hovered: Entry.ID?
    @ObservationIgnored private var preview: HoverPreview?
    @ObservationIgnored fileprivate var pressed = Set<Int>()
    @ObservationIgnored private var tap: CFMachPort?
    @ObservationIgnored private var source: CFRunLoopSource?
    @ObservationIgnored private var reveal: Task<Void, Never>?
    @ObservationIgnored private var pending: (from: Entry.ID?, to: Entry.ID, until: ContinuousClock.Instant)?
    @ObservationIgnored private(set) var panel: SwitcherPanel?
    @ObservationIgnored var entries: () -> [Entry] = { [] }
    @ObservationIgnored var visibleEntries: () -> [Entry] = { [] }
    @ObservationIgnored var activate: (Entry) -> Void = { _ in }
    @ObservationIgnored var appearance = Appearance.system
    @ObservationIgnored var thumbnails = false

    func configure(enabled: Bool) {
        guard enabled else {
            stop()
            return
        }
        if let cycle {
            self.cycle = cycle.refreshed(with: entries())
            if let hovered, hovered != self.cycle?.selected.id { endHover() }
            if self.cycle == nil { dismiss() }
        }
        guard tap == nil, !unavailable else { return }
        let mask: CGEventMask = [
            CGEventType.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
        ].reduce(0) { $0 | (1 << $1.rawValue) }
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: switcherEvent, userInfo: nil),
            let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        else {
            unavailable = true
            return
        }
        Self.current = self
        tap = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    func stop() {
        dismiss()
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        source = nil
        tap = nil
        pending = nil
        pressed.removeAll()
        unavailable = false
        if Self.current === self { Self.current = nil }
    }

    fileprivate func recover() {
        dismiss()
        pressed.removeAll()
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    fileprivate func cancelOutsideClick() {
        guard cycle != nil, panel?.frame.contains(NSEvent.mouseLocation) != true else { return }
        dismiss()
    }

    func handle(_ type: CGEventType, code: Int, flags: CGEventFlags, repeating: Bool = false) -> Bool {
        if type == .flagsChanged {
            if !flags.contains(.maskCommand) { accept() }
            return false
        }
        if type == .keyUp { return pressed.remove(code) != nil }
        if repeating && cycle == nil { return pressed.contains(code) }
        guard let key = WindowCycle.Key.match(code, flags: flags, switching: cycle != nil) else {
            pressed.remove(code)
            if cycle != nil { dismiss() }
            return false
        }
        switch key {
        case .cycle(let backwards):
            if cycle != nil {
                endHover()
                cycle?.advance(backwards: backwards)
            } else {
                // A second quick tap can beat the first AX focus notification.
                let live = entries()
                let active = live.first(where: \.active)?.id
                let pick = pending.flatMap { $0.until > .now && $0.from == active ? $0.to : nil }
                guard let start = WindowCycle(live, backwards: backwards, pending: pick) else { return false }
                cycle = start
                // A quick tap commits immediately without flashing the panel or capturing windows.
                reveal = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                    self?.show()
                }
            }
        case .accept: accept()
        case .cancel: dismiss()
        }
        pressed.insert(code)
        return true
    }

    fileprivate func hover(_ id: Entry.ID?) {
        guard hovered != id else { return }
        endHover()
        guard let id else { return }
        cycle?.select(id)
        guard cycle?.selected.id == id else { return }
        hovered = id
    }

    fileprivate func endHover() {
        guard hovered != nil else { return }
        hovered = nil
        hidePreview()
    }

    fileprivate func hidePreview() { preview?.dismiss() }

    fileprivate func showPreview(_ entry: Entry, image: CGImage?) {
        guard let panel, hovered == entry.id, let tile = panel.tiles[entry.id], let area = panel.screen?.visibleFrame
        else { return }
        if preview == nil { preview = HoverPreview(joinsFullScreen: true) }
        preview?.present(entry, image: image, appearance: appearance) { size in
            let x = panel.frame.minX + tile.midX - size.width / 2
            let y = min(panel.frame.maxY + 8, area.maxY - size.height - 8)
            return CGRect(
                x: max(area.minX + 8, min(x, area.maxX - size.width - 8)), y: y,
                width: size.width, height: size.height)
        }
    }

    func accept(_ id: Entry.ID? = nil) {
        guard let cycle else { return }
        let target = id ?? cycle.selected.id
        pending = (cycle.entries.first(where: \.active)?.id, target, .now + .milliseconds(450))
        dismiss()
        // Resolve the exact window again after the input callback has returned.
        Task { [weak self] in
            guard let self, let entry = entries().first(where: { $0.id == target }) else { return }
            activate(entry)
        }
    }

    private func dismiss() {
        reveal?.cancel()
        reveal = nil
        endHover()
        cycle = nil
        if let panel {
            panel.switcher = nil
            self.panel = nil
            Task { panel.orderOut(nil) }
        }
    }

    private func show() {
        let pointer = NSEvent.mouseLocation
        guard let cycle, let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
        else { return }
        let area = screen.visibleFrame
        let previews = thumbnails && CGPreflightScreenCaptureAccess()
        let width: CGFloat = previews ? 186 : 128
        // Balance pages so an extra window doesn't leave a nearly empty strip.
        let limit = min(max(1, Int((area.width - 80) / width)), previews ? 6 : 8)
        let pages = (cycle.entries.count + limit - 1) / limit
        let capacity = (cycle.entries.count + pages - 1) / pages
        let size = CGSize(width: width * CGFloat(capacity) + 24, height: previews ? 204 : 156)
        let panel = SwitcherPanel(joinsFullScreen: true)
        panel.switcher = self
        panel.glass.addTrackingArea(
            NSTrackingArea(
                rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited],
                owner: panel, userInfo: nil))
        panel.level = .popUpMenu
        panel.appearance = appearance.native
        panel.glass.cornerRadius = 26
        let origin = CGPoint(x: area.midX - size.width / 2, y: area.midY - size.height / 2)
        panel.setFrame(CGRect(origin: origin, size: size).integral, display: false)
        self.panel = panel
        panel.host(SwitcherStrip(switcher: self, panel: panel, capacity: capacity, width: width, previews: previews))
        panel.orderFrontRegardless()
    }
}

// Only mouse movement inside this non-key panel takes over from the keyboard.
// Opening the strip or changing pages under a resting pointer leaves selection alone.
final class SwitcherPanel: GlassPanel {
    fileprivate weak var switcher: WindowSwitcher?
    fileprivate var tiles: [Entry.ID: CGRect] = [:]

    override func sendEvent(_ event: NSEvent) {
        if event.type == .mouseMoved {
            let point = event.locationInWindow
            let location = CGPoint(x: point.x, y: frame.height - point.y)
            switcher?.hover(tiles.first { $0.value.contains(location) }?.key)
        }
        super.sendEvent(event)
    }

    override func mouseExited(with event: NSEvent) {
        switcher?.endHover()
    }
}

private struct SwitcherStrip: View {
    private struct Preview: Equatable {
        let entry: Entry
        let image: CGImage?
    }

    let switcher: WindowSwitcher
    weak var panel: SwitcherPanel?
    let capacity: Int
    let width: CGFloat
    let previews: Bool
    @State private var images: [Entry.ID: CGImage] = [:]

    var body: some View {
        if let cycle = switcher.cycle {
            let page = cycle.page(capacity: capacity)
            let selected = cycle.selected
            let preview =
                switcher.hovered == selected.id
                ? Preview(entry: selected, image: selected.subdued ? nil : images[selected.id]) : nil
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    ForEach(page) { entry in
                        tile(entry, selected: entry.id == selected.id)
                    }
                }
                // In icon mode the footer can often show the entire hover card.
                // Let SwiftUI measure the text, including the page counter.
                ViewThatFits(in: .horizontal) {
                    if !previews && !selected.title.contains(where: \.isNewline) { footer(cycle) }
                    footer(cycle)
                        .task(id: preview) {
                            guard let preview else { return }
                            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                            switcher.showPreview(preview.entry, image: preview.image)
                        }
                        .onDisappear { switcher.hidePreview() }
                }
            }
            .padding(12)
            .task(id: page.map(\.id)) {
                guard previews else { return }
                let ids = Set(page.map(\.id))
                let results = await WindowThumbnails.capture(switcher.visibleEntries().filter { ids.contains($0.id) })
                if !Task.isCancelled { images = results }
            }
        }
    }

    private func footer(_ cycle: WindowCycle) -> some View {
        let selected = cycle.selected
        return HStack(spacing: 8) {
            Text(selected.app.name).fontWeight(.semibold)
            if selected.title != selected.app.name {
                Text(selected.title).opacity(0.82).truncationMode(.middle)
            }
            if selected.subdued || (!previews && switcher.hovered == selected.id) {
                Text(selected.status).foregroundStyle(.secondary)
            }
            if cycle.entries.count > capacity {
                Spacer(minLength: 4)
                Text("\(cycle.index + 1) / \(cycle.entries.count)")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).font(.system(size: 13)).padding(.horizontal, 12)
    }

    private func tile(_ entry: Entry, selected: Bool) -> some View {
        Button {
            switcher.accept(entry.id)
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    if let image = images[entry.id], !entry.subdued {
                        Image(decorative: image, scale: 2)
                            .resizable().scaledToFit().clipShape(.rect(cornerRadius: 6))
                            .overlay(alignment: .bottomLeading) {
                                AppIcon(url: entry.app.url, size: 32).offset(x: -6, y: 4)
                            }
                    } else {
                        AppIcon(url: entry.app.url, size: 64)
                            .opacity(entry.subdued ? 0.6 : 1)
                    }
                }
                .frame(width: width - 32, height: previews ? 112 : 64)
                HStack(spacing: 4) {
                    if entry.subdued { Image(systemName: entry.app.hidden ? "eye.slash" : "minus.circle") }
                    Text(entry.title).lineLimit(1).truncationMode(.middle)
                }
                .font(.system(size: 12, weight: .medium))
            }
            .frame(width: width - 18, height: previews ? 146 : 98)
            .padding(.horizontal, 6)
            .background(selected ? Color.accentColor.opacity(0.2) : .clear, in: .rect(cornerRadius: 16))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 16).strokeBorder(Color.accentColor, lineWidth: 2) }
            }
            .frame(width: width)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onGeometryChange(for: CGRect.self) {
            $0.frame(in: .global)
        } action: {
            panel?.tiles[entry.id] = $0
        }
        .onDisappear { panel?.tiles[entry.id] = nil }
        .accessibilityLabel("\(entry.app.name), \(entry.title), \(entry.status)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
