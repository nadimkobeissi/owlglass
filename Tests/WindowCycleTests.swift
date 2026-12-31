// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing

@Suite("Command-Tab")
struct WindowCycleTests {
    private let app = RunningApp(id: 1, name: "Editor", url: nil, hidden: false)

    private func entry(_ title: String, active: Bool = false, id: UUID = UUID()) -> Entry {
        let window = WindowInfo(
            id: id, title: title, frame: nil, minimized: false, focused: active, canClose: true)
        return Entry(app: app, window: window, active: active)
    }

    @Test func recentWindowsStayDistinctAndWrap() throws {
        let a = entry("Draft")
        let b = entry("Draft")
        let c = entry("Current", active: true)
        var history = WindowHistory()
        let known = Set([a, b, c].compactMap { $0.window?.id })
        for window in [b, c] {
            history.update([Entry(app: app, window: window.window, active: true)], known: known)
        }
        let ordered = history.ordered([a, b, c])
        var cycle = try #require(WindowCycle(ordered, backwards: false))
        #expect(cycle.entries == [c, b, a])
        #expect(cycle.selected == b)
        cycle.advance(backwards: false)
        #expect(cycle.selected == a)
        #expect(Array(cycle.page(capacity: 2)) == [a])
        cycle.advance(backwards: false)
        #expect(cycle.selected == c)
        cycle.advance(backwards: true)
        #expect(cycle.selected == a)
        #expect(WindowCycle(ordered, backwards: true)?.selected == a)
    }

    @Test func noActiveWindowAndOneWindow() {
        let a = entry("One")
        let b = entry("Two")
        #expect(WindowCycle([], backwards: false) == nil)
        #expect(WindowCycle([entry("Only", active: true)], backwards: false) == nil)
        #expect(WindowCycle([a], backwards: false)?.selected == a)
        #expect(WindowCycle([a, b], backwards: false)?.selected == a)
        #expect(WindowCycle([a, b], backwards: true)?.selected == b)
    }

    @Test func hoveringSelectsAnExactWindowAndContinuesFromThere() throws {
        let current = entry("Current", active: true)
        let first = entry("Draft")
        let second = entry("Draft")
        var cycle = try #require(WindowCycle([current, first, second], backwards: false))
        cycle.select(second.id)
        #expect(cycle.selected == second)
        cycle.select(entry("Closed").id)
        #expect(cycle.selected == second)
        cycle.advance(backwards: false)
        #expect(cycle.selected == current)
    }

    @Test func selectionFollowsIdentityWhileHoldingCommand() throws {
        let a = entry("One", active: true)
        let id = UUID()
        let b = entry("Two", id: id)
        let c = entry("Three")
        let renamed = entry("Renamed", id: id)
        let start = try #require(WindowCycle([a, b, c], backwards: false))
        let moved = try #require(start.refreshed(with: [entry("New"), c, renamed]))
        #expect(moved.entries == [renamed, c])
        #expect(moved.selected == renamed)
        #expect(moved.refreshed(with: [c])?.selected == c)
        #expect(moved.refreshed(with: [a]) == nil)
    }

    @Test func allSpacesAndWindowlessAppsStayReachable() throws {
        var catalog = WindowCatalog()
        let active = try #require(entry("Here", active: true).window)
        var away = try #require(entry("Other Space").window)
        away.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        let hidden = RunningApp(id: 2, name: "Notes", url: nil, hidden: true)
        let minimized = WindowInfo(
            id: UUID(), title: "Reminder", frame: nil, minimized: true, focused: false, canClose: true)
        let finder = RunningApp(id: 3, name: "Finder", url: nil, hidden: false)
        let apps = [app, hidden, finder]
        catalog.update(.windows([active, away]), for: app.id)
        catalog.update(.windows([minimized]), for: hidden.id)
        catalog.update(.windows([]), for: finder.id)
        let space = SpaceSnapshot(byApp: [app.id: [.init(rect: try #require(away.frame), onScreen: false)]])
        let bar = catalog.entries(apps: apps, front: app.id, space: space)
        let all = catalog.switcherEntries(apps: apps, front: app.id)
        #expect(all.map(\.title) == ["Here", "Other Space", "Reminder", "Finder"])
        #expect(all[2].subdued)
        #expect(bar.map(\.title) == ["Here", "Reminder"])
        #expect(catalog.entries(apps: apps, front: app.id, space: space) == bar)
    }

    @Test func onlyCommandTabStartsASwitch() {
        typealias Key = WindowCycle.Key
        #expect(
            Key.match(kVK_Tab, flags: [.maskCommand, .maskAlphaShift], switching: false) == .cycle(backwards: false))
        #expect(Key.match(kVK_Tab, flags: [.maskCommand, .maskShift], switching: false) == .cycle(backwards: true))
        for flags: CGEventFlags in [[], .maskAlternate, .maskControl, [.maskCommand, .maskAlternate]] {
            #expect(Key.match(kVK_Tab, flags: flags, switching: false) == nil)
        }
        for code in [kVK_LeftArrow, kVK_RightArrow, kVK_Escape, kVK_Return] {
            #expect(Key.match(code, flags: .maskCommand, switching: false) == nil)
            #expect(Key.match(code, flags: .maskCommand, switching: true) != nil)
        }
        #expect(Key.match(kVK_ANSI_C, flags: .maskCommand, switching: true) == nil)
    }

    @Test func customShortcutsTakePriority() {
        var keys = ShortcutBindings()
        #expect(!keys.usesCommandTab)
        keys.launcher = Shortcut.recorded(code: kVK_Tab, flags: .command, text: nil)
        #expect(keys.usesCommandTab)
        keys.launcher = Shortcut.recorded(code: kVK_Tab, flags: [.shift, .command], text: nil)
        #expect(keys.usesCommandTab)
        keys.launcher = Shortcut.recorded(code: kVK_Tab, flags: .option, text: nil)
        #expect(!keys.usesCommandTab)
    }
}
