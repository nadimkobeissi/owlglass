// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Carbon.HIToolbox
import CoreGraphics

/// Keep the order fixed for one Command hold. Focus updates and new
/// windows should never move the user's target out from under them.
struct WindowCycle {
    private(set) var entries: [Entry]
    private(set) var index: Int
    var selected: Entry { entries[index] }

    init?(_ ordered: [Entry], backwards: Bool, pending: Entry.ID? = nil) {
        guard !ordered.isEmpty, ordered.count > 1 || !ordered[0].active else { return nil }
        entries = ordered
        let active = entries.firstIndex(where: \.active)
        if let active { entries.insert(entries.remove(at: active), at: 0) }
        if let pending, let pick = entries.firstIndex(where: { $0.id == pending }) {
            entries.insert(entries.remove(at: pick), at: 0)
        }
        index = backwards ? entries.count - 1 : (active == nil ? 0 : 1)
    }

    mutating func advance(backwards: Bool) {
        index = (index + (backwards ? -1 : 1) + entries.count) % entries.count
    }

    mutating func select(_ id: Entry.ID) {
        if let match = entries.firstIndex(where: { $0.id == id }) { index = match }
    }

    /// Return nil when all the original windows have closed.
    func refreshed(with live: [Entry]) -> Self? {
        let byID = Dictionary(uniqueKeysWithValues: live.map { ($0.id, $0) })
        var next = self
        next.entries = entries.compactMap { byID[$0.id] }
        guard !next.entries.isEmpty else { return nil }
        next.index = next.entries.firstIndex { $0.id == selected.id } ?? min(index, next.entries.count - 1)
        return next
    }

    func page(capacity: Int) -> ArraySlice<Entry> {
        let start = index / capacity * capacity
        return entries[start..<min(start + capacity, entries.count)]
    }

    enum Key: Equatable {
        case cycle(backwards: Bool)
        case accept, cancel

        static func match(_ code: Int, flags: CGEventFlags, switching: Bool) -> Self? {
            guard flags.isDisjoint(with: [.maskAlternate, .maskControl]) else { return nil }
            if switching && code == kVK_Escape { return .cancel }
            guard flags.contains(.maskCommand) else { return nil }
            if code == kVK_Tab { return .cycle(backwards: flags.contains(.maskShift)) }
            guard switching else { return nil }
            switch code {
            case kVK_LeftArrow, kVK_UpArrow: return .cycle(backwards: true)
            case kVK_RightArrow, kVK_DownArrow: return .cycle(backwards: false)
            case kVK_Return, kVK_ANSI_KeypadEnter: return .accept
            default: return nil
            }
        }
    }
}
