// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

struct WindowInfo: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    var frame: CGRect?
    let minimized: Bool
    var focused: Bool
    let canClose: Bool
    var fullScreen = false
    var minimizeButton: CGRect?
}

struct RunningApp: Identifiable, Equatable, Sendable {
    let id: pid_t
    let name: String
    let item: ApplicationItem?
    let hidden: Bool
    var url: URL? { item?.url }

    init(id: pid_t, name: String, url: URL?, hidden: Bool) {
        self.id = id
        self.name = name
        self.hidden = hidden
        item = url.map { ApplicationItem(url: $0, name: name) }
    }
}

struct Entry: Identifiable, Equatable, Sendable {
    enum ID: Hashable {
        case window(UUID)
        case application(pid_t)
    }

    let app: RunningApp
    let window: WindowInfo?
    let active: Bool

    var id: ID { window.map { .window($0.id) } ?? .application(app.id) }
    var title: String { window?.title.nonEmpty ?? app.name }
    var hasFilenameTitle: Bool {
        guard let title = window?.title, title != app.name else { return false }
        let suffix = (title as NSString).pathExtension
        return suffix.contains(where: \.isLetter) && suffix.allSatisfy { $0.isLetter || $0.isNumber }
    }
    var subdued: Bool { app.hidden || window?.minimized == true }
    func sameButton(as other: Entry, displays: [Display]) -> Bool {
        guard app == other.app, active == other.active, id == other.id else { return false }
        guard let a = window, let b = other.window else { return true }
        guard a.title == b.title, a.minimized == b.minimized, a.canClose == b.canClose,
            a.focused == b.focused, a.fullScreen == b.fullScreen,
            (a.minimizeButton == nil) == (b.minimizeButton == nil)
        else { return false }
        return displays.count <= 1 || a.frame == b.frame
            || Display.bestMatch(a.frame, in: displays) == Display.bestMatch(b.frame, in: displays)
    }
    var status: String {
        if window?.minimized == true { return "Minimized" }
        if app.hidden { return "Hidden" }
        if active { return "Active" }
        return window == nil ? "Running" : "Open"
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

extension CGRect {
    /// Convert in either direction between AppKit and the top-left origin used by AX and Quartz.
    func flipped(primaryTop: CGFloat) -> CGRect {
        CGRect(x: minX, y: primaryTop - maxY, width: width, height: height)
    }
}

struct Display: Identifiable, Equatable, Sendable {
    let id: UInt32
    let frame: CGRect
    let visible: CGRect
    let primaryTop: CGFloat

    var quartz: CGRect { frame.flipped(primaryTop: primaryTop) }

    static func bestMatch(_ rect: CGRect?, in displays: [Display]) -> UInt32? {
        guard displays.count > 1, let rect else { return displays.first?.id }
        func overlap(_ display: Display) -> CGFloat {
            let area = display.quartz.intersection(rect)
            return area.isNull ? 0 : area.width * area.height
        }
        return displays.max { overlap($0) < overlap($1) }?.id
    }
}

enum DisplayMode: String, CaseIterable {
    case separate = "Windows on each display"
    case mirror = "All windows on every display"
    case primary = "Main display only"

    func rows(on screens: [Display], buttons: [Entry]) -> [(Display, [Entry])] {
        if self == .primary { return screens.prefix(1).map { ($0, buttons) } }
        guard self == .separate, screens.count > 1 else { return screens.map { ($0, buttons) } }
        // Assign each window once and preserve the taskbar order within each display.
        let byDisplay = Dictionary(grouping: buttons) { Display.bestMatch($0.window?.frame, in: screens) }
        return screens.map { ($0, byDisplay[$0.id] ?? []) }
    }
}

enum Density: String, CaseIterable {
    case large = "Large"
    case standard = "Regular"
    case compact = "Compact"
    case mini = "Mini"

    var height: CGFloat {
        switch self {
        case .large: 66
        case .standard: 58
        case .compact: 46
        case .mini: 38
        }
    }

    private var step: CGFloat {
        switch self {
        case .large: 1
        case .standard: 0
        case .compact: -1
        case .mini: -2
        }
    }

    var button: CGFloat { height - 2 * BarLayout.inset }
    var icon: CGFloat { 32 + 6 * step }
    var titleSize: CGFloat { 13 + step }
    var itemWidth: CGFloat { 182 + 28 * step }
    var minimumItemWidth: CGFloat { max(84, 108 + 14 * step) }
    var clockWidth: CGFloat { 82 + 6 * step }
    var clockFontSizes: (time: CGFloat, date: CGFloat) {
        switch self {
        case .large: (15, 13)
        case .standard, .compact: (13, 11)
        case .mini: (11, 10)
        }
    }
}

enum Appearance: String, CaseIterable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
}

struct ApplicationItem: Equatable, Sendable {
    let url: URL
    let name: String
    let bundlePath: String

    init(url: URL, name: String? = nil) {
        self.url = url
        // A pin can use a symlink while the running process reports its target.
        // Resolve once, outside layout and menu rendering.
        bundlePath = url.resolvingSymlinksInPath().standardizedFileURL.path
        if let name {
            self.name = name
            return
        }
        let label = FileManager.default.displayName(atPath: url.path)
        self.name = label.hasSuffix(".app") ? String(label.dropLast(4)) : label
    }
}
