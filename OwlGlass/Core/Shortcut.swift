// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable, Sendable {
    let code: UInt32
    let mask: UInt32
    let key: String

    static let digits = [
        kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
        kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9,
    ]
    static let minimize = Self(code: UInt32(kVK_ANSI_M), mask: UInt32(cmdKey), key: "M")

    static func number(_ index: Int) -> Self {
        Self(code: UInt32(digits[index]), mask: UInt32(optionKey), key: String(index + 1))
    }

    var description: String {
        [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { mask & UInt32($0.0) != 0 }.map(\.1).joined() + key
    }

    func matches(_ other: Self) -> Bool { code == other.code && mask == other.mask }

    var usesCommandTab: Bool {
        code == kVK_Tab && (mask == cmdKey || mask == cmdKey | shiftKey)
    }

    static func recorded(code: Int, flags: NSEvent.ModifierFlags, text: String?) -> Self? {
        var mask: UInt32 = 0
        if flags.contains(.control) { mask |= UInt32(controlKey) }
        if flags.contains(.option) { mask |= UInt32(optionKey) }
        if flags.contains(.command) { mask |= UInt32(cmdKey) }
        guard mask != 0 else { return nil }
        if flags.contains(.shift) { mask |= UInt32(shiftKey) }
        let symbols = [
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_DownArrow: "↓",
            kVK_UpArrow: "↑", kVK_Space: "Space", kVK_Tab: "Tab", kVK_Return: "↩",
        ]
        guard let label = symbols[code] ?? text?.uppercased(), !label.isEmpty,
            label.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return Self(code: UInt32(code), mask: mask, key: label)
    }
}

enum ShortcutAction: Int, CaseIterable, Sendable {
    // Hotkey IDs 1–9 select taskbar entries and 12 is reserved for minimize.
    case launcher = 14
    case left = 10
    case right = 11
    case fill = 13

    var position: SnapPosition? {
        switch self {
        case .launcher: nil
        case .left: .left
        case .right: .right
        case .fill: .fill
        }
    }

    var title: String {
        switch self {
        case .launcher: "Open Launcher"
        case .left: SnapPosition.left.rawValue
        case .right: SnapPosition.right.rawValue
        case .fill: "Fill Screen"
        }
    }
}

struct ShortcutBindings: Codable, Equatable {
    private static let defaultsKey = "shortcutBindings"
    var launcher: Shortcut? = Shortcut(code: UInt32(kVK_Space), mask: UInt32(optionKey), key: "Space")
    var left: Shortcut? = Shortcut(code: UInt32(kVK_LeftArrow), mask: UInt32(controlKey | optionKey), key: "←")
    var right: Shortcut? = Shortcut(code: UInt32(kVK_RightArrow), mask: UInt32(controlKey | optionKey), key: "→")
    var fill: Shortcut? = Shortcut(code: UInt32(kVK_UpArrow), mask: UInt32(controlKey | optionKey), key: "↑")

    var usesCommandTab: Bool {
        ShortcutAction.allCases.contains { self[$0]?.usesCommandTab == true }
    }

    subscript(_ command: ShortcutAction) -> Shortcut? {
        get {
            switch command {
            case .launcher: launcher
            case .left: left
            case .right: right
            case .fill: fill
            }
        }
        set {
            switch command {
            case .launcher: launcher = newValue
            case .left: left = newValue
            case .right: right = newValue
            case .fill: fill = newValue
            }
        }
    }

    static func load(from defaults: UserDefaults) -> Self {
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: defaultsKey) {
            return (try? decoder.decode(Self.self, from: data)) ?? Self()
        }
        // Only supply defaults for actions that didn't exist in the old format.
        // Missing bindings for existing actions were deliberately cleared.
        let snap = defaults.data(forKey: "snapShortcuts")
        guard let data = snap ?? defaults.data(forKey: "halfShortcuts"),
            var previous = try? decoder.decode(Self.self, from: data)
        else { return Self() }
        let added: [ShortcutAction] = snap == nil ? [.fill, .launcher] : [.launcher]
        for action in added {
            if let key = Self()[action], previous.conflict(for: key, command: action, numbers: false) == nil {
                previous[action] = key
            }
        }
        previous.save(to: defaults)
        return previous
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }

    func conflict(for proposed: Shortcut, command: ShortcutAction, numbers: Bool) -> String? {
        for other in ShortcutAction.allCases where other != command {
            if let key = self[other], proposed.matches(key) {
                return "\(other.title) already uses this shortcut."
            }
        }
        if numbers && Shortcut.digits.indices.contains(where: { proposed.matches(.number($0)) }) {
            return "Turn off ⌥1–9 first to use that shortcut."
        }
        return nil
    }
}
