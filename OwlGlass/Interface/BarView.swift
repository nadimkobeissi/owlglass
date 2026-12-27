// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI
import UniformTypeIdentifiers

struct AppIcon: View {
    private static let cache: NSCache<NSURL, NSImage> = {
        let images = NSCache<NSURL, NSImage>()
        images.countLimit = 200
        return images
    }()
    let url: URL?
    let size: CGFloat

    private var icon: NSImage {
        guard let url else {
            return NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil) ?? NSImage()
        }
        if let cached = Self.cache.object(forKey: url as NSURL) { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.resolvingSymlinksInPath().path)
        Self.cache.setObject(image, forKey: url as NSURL)
        return image
    }

    var body: some View {
        Image(nsImage: icon)
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct PressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
    }
}

private struct TaskbarIconStyle: ButtonStyle {
    let dragging: Bool
    var pinPressed = false
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = !dragging && (configuration.isPressed || pinPressed)
        let highlighted = hovered && !dragging
        let lifted = highlighted && !pressed && !reduceMotion
        return configuration.label
            .opacity(pressed ? 0.72 : 1)
            .scaleEffect(lifted ? 1.06 : pressed && !reduceMotion ? 0.96 : 1)
            .offset(y: lifted ? -1 : 0)
            .background(Color.primary.opacity(pressed ? 0.14 : highlighted ? 0.08 : 0), in: Circle())
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: highlighted)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: pressed)
    }
}

private struct Rollover: ViewModifier {
    @State private var hovered = false
    func body(content: Content) -> some View {
        content
            .contentShape(Capsule())
            .background(.primary.opacity(hovered ? 0.08 : 0), in: Capsule())
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.12), value: hovered)
    }
}

struct BarView: View {
    let bar: BarController
    @State private var showingAccess = false
    @State private var showingMore = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var app: OwlGlassController { bar.app }
    private var layout: BarLayout { bar.layout }
    private var side: CGFloat { layout.density.button }
    private var separator: some View {
        Capsule().fill(.primary.opacity(0.16))
            .frame(width: 1, height: side * 0.5)
            .frame(width: BarLayout.separator)
            .accessibilityHidden(true)
    }

    var body: some View {
        HStack(spacing: 0) {
            launcher
            separator
            if layout.pinCount > 0 || layout.pinOverflow {
                pinned
                separator
            }
            tasks
            Spacer(minLength: 0)
            if layout.accessWidth > 0 || layout.clockWidth > 0 {
                separator
                if layout.accessWidth > 0 { accessButton }
                if layout.clockWidth > 0 { clock }
            }
        }
        .padding(BarLayout.inset)
        .padding(.trailing, BarLayout.desktop)
        .overlay(alignment: .trailing) { desktopButton }
        .buttonStyle(PressStyle())
        .coordinateSpace(name: "taskbar")
        .frame(width: layout.frame.width, height: layout.frame.height)
        .overlay(alignment: .top) {
            Divider().allowsHitTesting(false)
        }
        .overlay(alignment: .leading) { insertionMark.allowsHitTesting(false) }
        .contentShape(Rectangle())
    }

    private var desktopButton: some View {
        let showing = app.desktop.showingDesktop
        let label = showing ? "Restore Windows" : "Show Desktop"
        return Button {
            bar.preview(nil)
            app.dismissPopup()
            app.desktop.toggleDesktop()
        } label: {
            Rectangle()
                .fill(showing ? Color.accentColor.opacity(0.18) : Color.clear)
                .frame(width: BarLayout.desktop, height: layout.frame.height)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(showing ? Color.accentColor : Color.primary.opacity(0.22))
                        .frame(width: showing ? 2 : 1, height: side * 0.74)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(DesktopEdgeStyle())
        .accessibilityLabel(label)
        .help(label)
    }

    @ViewBuilder private var insertionMark: some View {
        if let drag = bar.drag {
            switch drag.drop {
            case .cancel: EmptyView()
            case .pin(let slot, _):
                Capsule().fill(Color.accentColor)
                    .frame(width: 3, height: side - 2)
                    .offset(x: layout.pinX(slot) - 3)
            case .task(let slot):
                if case .pin(.app) = drag.source {
                    EmptyView()
                } else {
                    Capsule().fill(Color.accentColor)
                        .frame(width: 3, height: side - 2)
                        .offset(x: layout.taskX(slot) - 3)
                }
            }
        }
    }

    private var launcher: some View {
        Button {
            app.togglePopup(.launcher, at: bar)
        } label: {
            Group {
                if let drag = bar.drag {
                    Image(systemName: "pin.fill")
                        .foregroundStyle(Color.accentColor)
                        .frame(width: side - 4, height: side - 4)
                        .background(
                            Color.accentColor.opacity(
                                {
                                    if case .pin = drag.drop { return 0.26 }
                                    return 0.11
                                }()), in: Circle())
                } else {
                    OwlGlassIcon(size: side - 6, use: .launcher)
                }
            }
            .frame(width: side, height: side)
        }
        .buttonStyle(TaskbarIconStyle(dragging: bar.drag != nil))
        .accessibilityLabel("Open launcher")
        .help(app.shortcuts.keys.launcher.map { "Open launcher (\($0.description))" } ?? "Open launcher")
    }

    private var pinned: some View {
        let pins = bar.contents.pins
        return HStack(spacing: BarLayout.spacing) {
            ForEach(pins.prefix(layout.pinCount)) { pin in
                Button {
                    bar.activate(.pin(pin.id))
                } label: {
                    AppIcon(url: pin.url, size: layout.density.icon)
                        .opacity(pin.window?.subdued == true ? 0.62 : 1)
                        .frame(width: side, height: side)
                }
                .buttonStyle(TaskbarIconStyle(dragging: bar.drag != nil, pinPressed: bar.pressedPin == pin.id))
                .overlay(alignment: .bottomTrailing) {
                    if let entry = pin.window {
                        Image(systemName: "macwindow")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(2)
                            .background(entry.active ? Color.accentColor : Color.gray, in: Circle())
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .opacity(bar.drag?.source == .pin(pin.id) ? 0.45 : 1)
                .modifier(FileHover { bar.activate(.pin(pin.id), toggle: false) })
                .accessibilityLabel("Pinned \(pin.window == nil ? "app" : "window"), \(pin.title)")
                .help(pin.title)
                .onHover { inside in
                    guard let entry = pin.window, let index = pins.firstIndex(of: pin) else { return }
                    bar.preview(inside ? entry : nil, x: layout.pinX(index) + side / 2)
                }
                .accessibilityAction(named: Text("Unpin")) { app.preferences.pinList.remove(pin.id) }
            }
            if layout.pinOverflow {
                Menu {
                    ForEach(pins.dropFirst(layout.pinCount)) { pin in
                        Menu(pin.title) {
                            Button("Open") { bar.activate(.pin(pin.id)) }
                            Button("Move to Front") {
                                app.preferences.pinList.place(pin.pin, before: pins.first?.id)
                            }
                            Button("Unpin") { app.preferences.pinList.remove(pin.id) }
                        }
                    }
                } label: {
                    Image(systemName: "pin.circle").frame(width: side, height: side)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .frame(width: side, height: side)
                .help("More pins")
            }
        }
    }

    @ViewBuilder private var tasks: some View {
        let split = bar.contents
        HStack(spacing: BarLayout.spacing) {
            if split.groups.isEmpty && split.pins.isEmpty {
                Button {
                    app.togglePopup(.launcher, at: bar)
                } label: {
                    Text("No open windows")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .lineLimit(1)
                        .frame(width: layout.width, height: side)
                        .modifier(Rollover())
                }
            }
            if !split.visible.isEmpty {
                ForEach(split.visible) { group in
                    TaskButton(bar: bar, group: group, layout: layout)
                        .opacity(bar.drag?.source == .task(group.id) ? 0.45 : 1)
                        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.94)))
                }
            }
            if !split.more.isEmpty {
                let extra = split.more.flatMap(\.entries)
                Button {
                    showingMore.toggle()
                } label: {
                    Text("+\(extra.count)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .frame(width: BarLayout.overflow, height: side)
                        .modifier(Rollover())
                }
                .modifier(FileHover { showingMore = true })
                .accessibilityLabel("\(extra.count) more windows")
                .popover(isPresented: $showingMore, arrowEdge: .bottom) {
                    WindowChoices(bar: bar, entries: extra, title: "More Windows", showing: $showingMore)
                }
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: split.visible.map(\.id))
    }

    private var accessButton: some View {
        Button {
            app.dismissPopup()
            showingAccess.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "macwindow.on.rectangle")
                if layout.accessWidth > side { Text("Fit windows…").font(.callout.weight(.medium)) }
            }
            .foregroundStyle(.tint)
            .lineLimit(1)
            .frame(width: layout.accessWidth - 4, height: min(side, layout.accessWidth) - 6)
            .background(Color.accentColor.opacity(0.1), in: Capsule())
            .modifier(Rollover())
            .frame(width: layout.accessWidth, height: side)
        }
        .accessibilityLabel("Enable window placement above the taskbar")
        .help("Allow Accessibility to keep windows from extending behind the taskbar.")
        .popover(isPresented: $showingAccess, arrowEdge: .bottom) {
            AccessView(desktop: app.desktop)
        }
        .onChange(of: showingAccess) { _, value in bar.presenting = value }
        .onDisappear { if showingAccess { bar.presenting = false } }
    }

    private var clock: some View {
        let sizes = layout.density.clockFontSizes
        return Button {
            app.togglePopup(.dashboard, at: bar)
        } label: {
            TimelineView(.everyMinute) { context in
                VStack(spacing: 0) {
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: sizes.time, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(context.date, format: .dateTime.month(.abbreviated).day())
                        .font(.system(size: sizes.date, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.7))
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }
            .frame(width: layout.clockWidth, height: side)
            .modifier(Rollover())
        }
        .overlay(alignment: .topTrailing) {
            if let active = app.timer.countdown {
                Image(systemName: active.state == .finished ? "bell.fill" : "timer")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(active.state == .finished ? Color.orange : .accentColor)
                    .accessibilityLabel(active.state == .finished ? "Timer finished" : active.phase.title)
                    .allowsHitTesting(false)
            }
        }
        .help("Dashboard")
    }
}

private struct TaskButton: View {
    let bar: BarController
    let group: TaskGroup
    // Reading bar.layout here would subscribe every button to the full
    // contents, including title changes in unrelated windows.
    let layout: BarLayout
    private var entry: Entry { group.preferred }
    private var choosing: Binding<Bool> {
        Binding(
            get: { bar.choosing == group.id },
            set: { value in
                if value { bar.choosing = group.id } else if bar.choosing == group.id { bar.choosing = nil }
            })
    }
    @State private var hovered = false
    @State private var centerX: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private var desktop: Desktop { bar.app.desktop }
    private var side: CGFloat { layout.density.button }
    private var compactCount: Bool { group.grouped && (!layout.labels || layout.width < 136) }
    private var indicatorWidth: CGFloat {
        if !entry.active { return 9 }
        if differentiate { return min(34, layout.width) }
        return min(24, (layout.width * 0.7).rounded())
    }
    private var label: String {
        if group.grouped { return "\(entry.app.name), \(group.entries.count) windows" }
        let name = entry.title == entry.app.name ? entry.title : "\(entry.app.name), \(entry.title)"
        return "\(name), \(entry.status)"
    }

    var body: some View {
        Button {
            bar.activate(.task(group.id))
        } label: {
            HStack(spacing: 7) {
                AppIcon(url: entry.app.url, size: layout.density.icon)
                    .opacity(entry.subdued ? 0.64 : 1)
                    .overlay(alignment: .bottomTrailing) {
                        if compactCount {
                            Text(group.entries.count, format: .number)
                                .font(.system(size: 10, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white).padding(.horizontal, 3)
                                .frame(minWidth: 15, minHeight: 15)
                                .background(Color.accentColor, in: Capsule())
                                .offset(x: 4, y: 2)
                        }
                    }
                if layout.labels {
                    Text(group.grouped ? entry.app.name : entry.title)
                        .font(
                            .system(
                                size: layout.density.titleSize,
                                weight: entry.active ? .semibold : .medium)
                        )
                        .foregroundStyle(.primary.opacity(entry.subdued ? 0.6 : 1))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if group.grouped && !compactCount {
                    Text(group.entries.count, format: .number)
                        .font(.caption.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.primary.opacity(0.09), in: Capsule())
                }
            }
            .padding(.leading, layout.labels ? 8 : 0)
            .padding(.trailing, layout.labels ? (compactCount ? 6 : 12) : 0)
            .frame(width: layout.width, height: side)
            .background {
                Capsule().fill(Color.primary.opacity(hovered ? 0.075 : 0))
                if entry.active {
                    Capsule()
                        .fill(.white.opacity(scheme == .dark ? 0.16 : 0.55))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.32), lineWidth: 0.8))
                        .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
                }
            }
            .overlay(alignment: .bottom) {
                if entry.active || entry.subdued {
                    Capsule().fill(entry.active ? Color.accentColor : Color.secondary)
                        .frame(width: indicatorWidth, height: entry.active ? 3 : 2)
                        .padding(.bottom, 1)
                }
            }
            .contentShape(Capsule())
            .animation(.easeInOut(duration: 0.14), value: entry.active)
            .animation(.easeOut(duration: 0.12), value: hovered)
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(entry.active ? .isSelected : [])
        .onGeometryChange(for: CGFloat.self) {
            $0.frame(in: .named("taskbar")).midX
        } action: {
            centerX = $0
        }
        .onHover { inside in
            hovered = inside
            bar.preview(inside && !group.grouped ? entry : nil, x: centerX)
        }
        .modifier(
            FileHover {
                bar.preview(nil)
                if group.grouped { bar.choosing = group.id } else { desktop.select(entry, toggle: false) }
            }
        )
        .popover(isPresented: choosing, arrowEdge: .bottom) {
            WindowChoices(bar: bar, entries: group.entries, title: entry.app.name, showing: choosing)
        }
        .accessibilityActions {
            if let url = entry.app.url { PinButton(preferences: bar.app.preferences, url: url) }
            if !group.grouped, let id = entry.window?.id {
                Button("Pin Window") { bar.app.preferences.toggleWindow(id) }
            }
        }
    }
}

struct TaskbarMenu: View {
    let owner: OwlGlassController
    let pin: VisiblePin?
    let group: TaskGroup?

    @ViewBuilder var body: some View {
        if let item = pin?.pin.application {
            Button("Open \(item.name)") { owner.activatePin(item) }
            PinButton(preferences: owner.preferences, url: item.url)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        } else if let group, group.grouped {
            if let url = group.first.app.url { PinButton(preferences: owner.preferences, url: url) }
            ForEach(group.entries) { member in
                Menu(member.title) { EntryMenu(entry: member, app: owner) }
            }
        } else if let entry = pin?.window ?? group?.first {
            EntryMenu(entry: entry, app: owner)
        } else {
            BarMenu(app: owner)
        }
    }
}

private struct DesktopEdgeStyle: ButtonStyle {
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.18 : hovered ? 0.09 : 0))
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.14), value: hovered)
    }
}

/// Spring-load a destination without reading or accepting the user's file.
/// The drag continues into the app, which owns the final drop operation.
private struct FileHover: ViewModifier {
    let activate: () -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    Capsule().strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $targeted) { _ in false }
            .task(id: targeted) {
                guard targeted else { return }
                try? await Task.sleep(for: .milliseconds(440))
                guard !Task.isCancelled, targeted else { return }
                activate()
            }
    }
}

private struct WindowChoices: View {
    let bar: BarController
    let entries: [Entry]
    let title: String
    @Binding var showing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).padding(.horizontal, 10).padding(.top, 5)
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(entries) { entry in
                        Button {
                            showing = false
                            bar.app.desktop.select(entry)
                        } label: {
                            HStack(spacing: 8) {
                                AppIcon(url: entry.app.url, size: 24)
                                Text(entry.title).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 0)
                                if entry.active { Image(systemName: "checkmark").foregroundStyle(.tint) }
                                if entry.subdued { Image(systemName: "minus.circle").foregroundStyle(.secondary) }
                            }
                            .frame(height: 36).padding(.horizontal, 10).modifier(Rollover())
                        }
                        .buttonStyle(.plain)
                        .modifier(
                            FileHover {
                                showing = false
                                bar.app.desktop.select(entry, toggle: false)
                            }
                        )
                        .contextMenu { EntryMenu(entry: entry, app: bar.app) }
                    }
                }
            }
            .frame(height: min(320, CGFloat(entries.count) * 38))
        }
        .padding(9).frame(width: 302)
        .onAppear {
            bar.presenting = true
            bar.preview(nil)
        }
        .onDisappear { bar.presenting = false }
    }
}

struct PinButton: View {
    let preferences: Preferences
    let url: URL

    var body: some View {
        let pinned = preferences.isPinned(url)
        Button(pinned ? "Unpin App" : "Pin App", systemImage: pinned ? "pin.slash" : "pin") {
            preferences.togglePin(url)
        }
    }
}

struct EntryMenu: View {
    let entry: Entry
    let app: OwlGlassController

    var body: some View {
        Text(entry.app.name)
        if let window = entry.window {
            let pinned = app.preferences.pinList.contains(.window(window.id))
            Button(pinned ? "Unpin Window" : "Pin Window", systemImage: pinned ? "pin.slash" : "pin") {
                app.preferences.toggleWindow(window.id)
            }
            Button(entry.subdued ? "Restore" : "Bring to Front", systemImage: "macwindow") {
                app.desktop.select(entry, toggle: false)
            }
            if !entry.subdued {
                Menu("Move & Resize", systemImage: "rectangle.split.2x1") {
                    ForEach(SnapPosition.allCases, id: \.self) { position in
                        Button(position.rawValue) {
                            app.desktop.snap(position, owner: entry.app.id, window: window.id)
                        }
                    }
                }
                Button("Minimize", systemImage: "minus.circle") {
                    app.desktop.perform(.minimize, entry: entry)
                }
            }
            if window.canClose {
                Button("Close Window", systemImage: "xmark.circle") {
                    app.desktop.perform(.close, entry: entry)
                }
            }
            Divider()
        }
        if let url = entry.app.url {
            PinButton(preferences: app.preferences, url: url)
            Button("Show in Finder", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
        Button(entry.app.hidden ? "Show App" : "Hide App", systemImage: entry.app.hidden ? "eye" : "eye.slash") {
            let running = NSRunningApplication(processIdentifier: entry.app.id)
            if entry.app.hidden { running?.unhide() } else { running?.hide() }
        }
        if entry.app.url?.lastPathComponent != "Finder.app" {
            Button("Quit \(entry.app.name)", systemImage: "power") {
                NSRunningApplication(processIdentifier: entry.app.id)?.terminate()
            }
        }
    }
}
