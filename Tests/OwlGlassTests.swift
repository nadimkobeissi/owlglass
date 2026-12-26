// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

private let editor = RunningApp(id: 42, name: "Editor", url: nil, hidden: false)
private let frame = CGRect(x: 100, y: 120, width: 900, height: 600)

private func window(
    _ title: String = "Untitled", id: UUID = UUID(), minimized: Bool = false, focus: Bool = false
) -> WindowInfo {
    WindowInfo(id: id, title: title, frame: frame, minimized: minimized, focused: focus, canClose: true)
}

@Suite("Window tracking")
struct TrackingTests {
    @Test func unchangedReadsAndTimeoutsDoNotRepublishWindows() {
        var catalog = WindowCatalog()
        func changed(_ read: WindowRead) -> Bool { catalog.update(read, for: editor.id) }
        var item = window()
        #expect(changed(.retry))
        #expect(!changed(.unavailable))
        #expect(changed(.windows([item])))
        #expect(!changed(.retry))
        #expect(!changed(.windows([item])))
        item.frame?.origin.y += 1
        #expect(changed(.windows([item])))
        #expect(changed(.windows([])))
        #expect(!changed(.windows([])))
        #expect(changed(.unavailable))
    }

    @Test func stableIdentityAcrossFocusAndRename() {
        var catalog = WindowCatalog()
        let left = window(focus: true)
        let right = window()
        catalog.update(.windows([left, right]), for: editor.id)
        let before = catalog.entries(apps: [editor], front: editor.id, trusted: true, space: .init())
        catalog.update(.windows([window("Draft", id: right.id, focus: true), window(id: left.id)]), for: editor.id)
        let after = catalog.entries(apps: [editor], front: editor.id, trusted: true, space: .init())
        #expect(before.count == 2)
        #expect(before.map(\.id) == after.map(\.id))
        #expect(after.map(\.title) == ["Untitled", "Draft"])
        #expect(after.map(\.active) == [false, true])
    }

    @Test func focusRequiresForegroundAndVisibleWindow() {
        var catalog = WindowCatalog()
        catalog.update(.windows([window("", focus: true)]), for: editor.id)
        let items = catalog.entries(apps: [editor], front: 99, trusted: true, space: .init())
        #expect(items.first?.active == false)
        #expect(items.first?.title == editor.name)
        catalog.update(.windows([window(minimized: true, focus: true)]), for: editor.id)
        let minimized = catalog.entries(apps: [editor], front: editor.id, trusted: true, space: .init())
        #expect(minimized.first?.active == false)
        #expect(minimized.first?.subdued == true)
    }

    @Test func timeoutPreservesExistingWindowWhileTerminationRemovesIt() {
        var catalog = WindowCatalog()
        let target = window()
        catalog.update(.windows([target]), for: editor.id)
        catalog.update(.retry, for: editor.id)
        let list = catalog.entries(apps: [editor], front: nil, trusted: true, space: .init())
        #expect(list.first?.window == target)
        catalog.remove(editor.id)
        #expect(catalog.entries(apps: [editor], front: nil, trusted: true, space: .init()).isEmpty)
    }

    @Test func duplicateEventsAndClosedWindows() {
        var catalog = WindowCatalog()
        let target = window()
        catalog.update(.windows([target, target]), for: editor.id)
        #expect(catalog.entries(apps: [editor], front: nil, trusted: true, space: .init()).count == 1)
        catalog.update(.windows([]), for: editor.id)
        #expect(catalog.entries(apps: [editor], front: nil, trusted: true, space: .init()).isEmpty)
    }

    @Test func lackOfTrustAndUnsupportedAppsFallBackToAppButtons() {
        var catalog = WindowCatalog()
        catalog.update(.windows([window(), window()]), for: editor.id)
        let denied = catalog.entries(apps: [editor], front: editor.id, trusted: false, space: .init())
        #expect(denied.map(\.id) == [.application(editor.id)])
        catalog.update(.unavailable, for: editor.id)
        let unavailable = catalog.entries(apps: [editor], front: editor.id, trusted: true, space: .init())
        #expect(denied == unavailable)
    }

    @Test func spaceFilteringKeepsHiddenAndMinimizedWindows() {
        var space = SpaceSnapshot()
        space.byApp[editor.id] = [.init(rect: frame.offsetBy(dx: 1, dy: 1), onScreen: false)]
        #expect(!space.contains(window(), of: editor))
        #expect(space.contains(window(minimized: true), of: editor))
        let hidden = RunningApp(id: editor.id, name: editor.name, url: nil, hidden: true)
        #expect(space.contains(window(), of: hidden))
        space.byApp[editor.id]?.append(.init(rect: frame, onScreen: true))
        #expect(space.contains(window(), of: editor))
    }

    @Test func minimizeAndRestoreKeepTheButtonWhileVisibilityReportsDisagree() {
        var catalog = WindowCatalog()
        let target = window(focus: true)
        let sibling = window()
        var space = SpaceSnapshot(byApp: [editor.id: [.init(rect: frame, onScreen: true)]])
        func buttons() -> [Entry] {
            catalog.entries(apps: [editor], front: editor.id, trusted: true, space: space)
        }
        catalog.update(.windows([target, sibling]), for: editor.id)
        #expect(buttons().first?.active == true)

        // WindowServer sees the minimize before AX. Only the clicked window
        // should survive an offscreen match, even with identical bounds.
        catalog.beginVisibilityChange(target.id)
        space.byApp[editor.id] = [.init(rect: frame, onScreen: false)]
        #expect(buttons().map(\.id) == [.window(target.id)])
        catalog.update(.windows([sibling, window(id: target.id, minimized: true)]), for: editor.id)
        #expect(buttons().first?.subdued == true)

        // A fast restore reaches AX before the next WindowServer scan.
        catalog.beginVisibilityChange(target.id)
        catalog.update(.windows([target, sibling]), for: editor.id)
        catalog.endVisibilityChange(target.id)
        #expect(buttons().map(\.id) == [.window(target.id)])
        #expect(buttons().first?.active == true)
        space.uncertainVisibility = catalog.uncertainVisibility(in: buttons())
        #expect(space.uncertainVisibility == [target.id])
        catalog.endVisibilityChange(target.id)
        #expect(buttons().map(\.id) == [.window(target.id)])

        // Even identical geometry is authoritative once sampled after both changes.
        space.uncertainVisibility = catalog.uncertainVisibility(in: buttons())
        #expect(buttons().isEmpty)
    }

    @Test func unhideKeepsTheButtonUntilWindowServerCatchesUp() {
        var catalog = WindowCatalog()
        let target = window()
        catalog.update(.windows([target]), for: editor.id)
        let hidden = RunningApp(id: editor.id, name: editor.name, url: nil, hidden: true)
        let before = catalog.entries(apps: [hidden], front: nil, trusted: true, space: .init())
        let space = SpaceSnapshot(
            byApp: [editor.id: [.init(rect: frame, onScreen: false)]],
            uncertainVisibility: catalog.uncertainVisibility(in: before))
        let after = catalog.entries(apps: [editor], front: nil, trusted: true, space: space)
        #expect(after.map(\.id) == [.window(target.id)])
        #expect(after.first?.subdued == false)
    }

    @Test func closingDuringAVisibilityChangeStillRemovesTheWindow() {
        var catalog = WindowCatalog()
        let target = window()
        catalog.update(.windows([target]), for: editor.id)
        catalog.beginVisibilityChange(target.id)
        catalog.update(.windows([]), for: editor.id)
        #expect(catalog.entries(apps: [editor], front: nil, trusted: true, space: .init()).isEmpty)
        #expect(catalog.knownWindowIDs.isEmpty)
        catalog.endVisibilityChange(target.id)
    }

    @Test func reorderedSubsetPersistsWhenFocusAndWindowListChange() {
        var catalog = WindowCatalog()
        let first = window("First")
        let middle = window("Middle")
        let last = window("Last")
        catalog.update(.windows([first, middle, last]), for: editor.id)
        _ = catalog.entries(apps: [editor], front: editor.id, trusted: true, space: .init())
        catalog.reorder([.window(last.id), .window(first.id)])
        catalog.update(.windows([middle, first, last, window("New")]), for: editor.id)
        let items = catalog.entries(apps: [editor], front: nil, trusted: true, space: .init())
        #expect(items.map(\.title) == ["Last", "Middle", "First", "New"])
    }

    @Test func initialTimeoutFallsBackAndCanRecover() {
        var catalog = WindowCatalog()
        catalog.update(.retry, for: editor.id)
        let fallback = catalog.entries(apps: [editor], front: nil, trusted: true, space: .init())
        #expect(fallback.map(\.id) == [.application(editor.id)])
        let target = window()
        catalog.update(.windows([target]), for: editor.id)
        let recovered = catalog.entries(apps: [editor], front: nil, trusted: true, space: .init())
        #expect(recovered.map(\.id) == [.window(target.id)])
    }

    @Test func greatestOverlapAcrossVerticalAndNegativeScreens() {
        let screens = [
            CGRect(x: 0, y: 0, width: 1440, height: 900),
            CGRect(x: -1600, y: 0, width: 1600, height: 1000),
            CGRect(x: 0, y: 900, width: 1440, height: 900),
        ].enumerated().map { Display(id: UInt32($0.offset), frame: $0.element, visible: $0.element, primaryTop: 900) }
        #expect(Display.bestMatch(CGRect(x: -500, y: 100, width: 700, height: 300), in: screens) == 1)
        #expect(Display.bestMatch(CGRect(x: 40, y: -640, width: 450, height: 700), in: screens) == 2)
        #expect(Display.bestMatch(nil, in: screens) == 0)
        #expect(Display.bestMatch(frame.offsetBy(dx: 8000, dy: 0), in: screens) == 0)
    }
}

@Suite("Taskbar layout")
struct LayoutTests {
    @Test func sizesRunFromLargeToMini() {
        let sizes = Density.allCases
        #expect(sizes.map(\.rawValue) == ["Large", "Regular", "Compact", "Mini"])
        #expect(sizes.map(\.height) == [66, 58, 46, 38])
        for (larger, smaller) in zip(sizes, sizes.dropFirst()) {
            #expect(larger.icon > smaller.icon)
            #expect(larger.itemWidth > smaller.itemWidth)
            #expect(larger.titleSize > smaller.titleSize)
        }
    }

    @Test(arguments: [320, 400, 408, 420, 800, 1440, 2560, 5120])
    func occupiesEntirePhysicalBottomEdge(width: Int) {
        let screen = CGRect(x: -900, y: 85, width: width, height: 800)
        for count in [0, 1, 4, 20, 200] {
            for density in Density.allCases {
                for labels in [false, true] {
                    let layout = BarLayout(
                        screen: screen, density: density, titles: labels,
                        clock: true, needsAccess: true, items: count, pins: 30)
                    #expect(layout.frame.minX == screen.minX)
                    #expect(layout.frame.maxX == screen.maxX)
                    #expect(layout.frame.minY == screen.minY)
                    #expect(layout.frame.height == density.height)
                    #expect(layout.count <= count)
                    #expect(layout.width >= density.button)
                    #expect(layout.overflow == (layout.count < count))
                }
            }
        }
    }

    @Test func overflowKeepsAllWindowsReachableAndActiveVisible() {
        let items = (0..<18).map { Entry(app: editor, window: window("File \($0)"), active: $0 == 16) }
        let bar = BarLayout(
            screen: frame, density: .standard, titles: true, clock: false,
            needsAccess: false, items: items.count, pins: 4)
        let result = bar.split(items)
        #expect(result.visible.map(\.active).contains(true))
        #expect(result.more.count > 0)
        #expect(Set((result.visible + result.more).map(\.id)) == Set(items.map(\.id)))
        #expect(result.visible.count + result.more.count == items.count)
    }
}

@Suite("Launcher")
struct SearchTests {
    private let preview = ApplicationItem(url: URL(filePath: "/System/Applications/Preview.app"), name: "Preview")

    @Test func multiWordSearchAcrossWindowTitleAndApp() {
        let item = Entry(app: editor, window: window("Café plan"), active: false)
        let results = LauncherIndex(query: "  edit CAFE ", entries: [item], apps: [preview], pins: []).results()
        #expect(results == [.window(item)])
    }

    @Test func exactMatchFirstAndPinsAreUnique() {
        let item = Entry(app: editor, window: window("Document preview"), active: false)
        let results = LauncherIndex(query: "Preview", entries: [item], apps: [preview], pins: [preview]).results()
        #expect(results == [.application(preview), .window(item)])
    }
}

@Suite("Reserved desktop area")
struct WindowAreaTests {
    private let main = Display(
        id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
        visible: CGRect(x: 0, y: 0, width: 1440, height: 870), primaryTop: 900)
    private let mainBar = CGRect(x: 0, y: 0, width: 1440, height: 58)
    private var area: WindowArea { WindowArea(displays: [main], barFrames: [mainBar]) }

    @Test func fillStopsAtTopOfBar() throws {
        let fill = CGRect(x: 0, y: 30, width: 1440, height: 870)
        let result = try #require(area.fit(fill))
        #expect(result == CGRect(x: 0, y: 30, width: 1440, height: 812))
        #expect(area.fit(result) == nil)
        #expect(area.fit(frame) == nil)
    }

    @Test func owlGlassWindowsUseAppKitCoordinates() throws {
        let start = CGRect(x: 350, y: 8, width: 500, height: 596)
        let result = try #require(area.fitAppKit(start))
        #expect(result == start.offsetBy(dx: 0, dy: 50))
        #expect(area.fitAppKit(result) == nil)
    }

    @Test func dragKeepsSizeAndResizeKeepsTop() throws {
        let rect = CGRect(x: 380, y: 560, width: 420, height: 320)
        let moved = try #require(area.fit(rect, previous: rect.offsetBy(dx: 10, dy: -75)))
        #expect(moved.size == rect.size)
        #expect(moved.minX == rect.minX)
        #expect(moved.maxY == 842)
        let resized = try #require(area.fit(rect, previous: CGRect(x: 380, y: 560, width: 420, height: 100)))
        #expect(resized.origin == rect.origin)
        #expect(resized.maxY == 842)
    }

    @Test func compactBarClearsMovedResizedAndFilledWindows() throws {
        let screen = CGRect(x: 0, y: 0, width: 2560, height: 1440)
        let visible = CGRect(x: 0, y: 0, width: 2560, height: 1410)
        let display = Display(id: 1, frame: screen, visible: visible, primaryTop: 1440)
        let bar = CGRect(x: 0, y: 0, width: screen.width, height: Density.compact.height)
        let area = WindowArea(displays: [display], barFrames: [bar])
        let move = CGRect(x: 150, y: 8, width: 540, height: 240)
        #expect(area.fitAppKit(move) == CGRect(x: 150, y: 46, width: 540, height: 240))
        #expect(area.fitAppKit(visible) == CGRect(x: 0, y: 46, width: 2560, height: 1364))
        let old = CGRect(x: 100, y: 1000, width: 460, height: 260)
        let bottomLeft = CGRect(x: 10, y: 1000, width: 550, height: 440)
        let result = try #require(area.fit(bottomLeft, previous: old))
        #expect(result == CGRect(x: 10, y: 1000, width: 550, height: 394))
        #expect(!area.overlapsBar(result))
        #expect(area.overlapsBar(result.offsetBy(dx: 0, dy: 0.5)))
        #expect(area.fit(result) == nil)
    }

    @Test func rejectedOrRoundedResizeCanMoveUp() throws {
        let previous = CGRect(x: 10, y: 600, width: 520, height: 210)
        let original = CGRect(x: 10, y: 600, width: 520, height: 280)
        let target = try #require(area.fit(original, previous: previous))
        #expect(target.height == 242)
        for height: CGFloat in [243, 250, 280] {
            let actual = CGRect(x: 10, y: 600, width: 520, height: height)
            let moved = try #require(area.fallback(for: actual, after: target, positionLocked: false))
            #expect(moved.height == height)
            #expect(moved.maxY == 842)
            #expect(area.fallback(for: moved, after: target, positionLocked: false) == nil)
        }
    }

    @Test func overwrittenMoveRetriesWithoutChangingHeight() throws {
        let drag = CGRect(x: 150, y: 652, width: 540, height: 240)
        let target = try #require(area.fit(drag))
        let retry = try #require(area.fallback(for: drag, after: target, positionLocked: false))
        #expect(retry == target)
        #expect(retry.size == drag.size)
    }

    @Test func lockedWindowCanShrinkInPlace() throws {
        let original = CGRect(x: 40, y: 600, width: 600, height: 300)
        let target = try #require(area.fit(original))
        let shorter = try #require(area.fallback(for: original, after: target, positionLocked: true))
        #expect(shorter.origin == original.origin)
        #expect(shorter.maxY == 842)
        #expect(area.fallback(for: target, after: target, positionLocked: true) == nil)
    }

    @Test func checksVisibleOverlapsAfterReleaseAndLimitsRetries() {
        let rect = CGRect(x: 10, y: 600, width: 520, height: 280)
        let safe = rect.offsetBy(dx: 0, dy: -100)
        let snapshot = SpaceSnapshot(byApp: [
            1: [.init(rect: rect, onScreen: true), .init(rect: safe, onScreen: true)],
            2: [.init(rect: safe, onScreen: true)], 3: [.init(rect: rect, onScreen: false)],
        ])
        let overlaps = snapshot.overlaps(in: area)
        #expect(overlaps == [1: [rect]])
        var checks = PlacementChecks()
        let start = ContinuousClock.now
        #expect(checks.due(overlaps, now: start) == [1])
        #expect(checks.needsRetry)
        #expect(checks.due(overlaps, now: start + .milliseconds(80)).isEmpty)
        #expect(checks.due(overlaps, afterRelease: true, now: start + .milliseconds(90)) == [1])
        #expect(checks.due(overlaps, now: start + .milliseconds(360)).isEmpty)
        #expect(checks.due(overlaps, now: start + .milliseconds(410)) == [1])
        #expect(!checks.needsRetry)
        #expect(checks.due(overlaps, now: start + .seconds(2)).isEmpty)
        #expect(checks.due([:], now: start + .seconds(3)).isEmpty)
        #expect(checks.due(overlaps, now: start + .seconds(4)) == [1])
    }

    @Test func displayWithoutBarAndSpanningWindow() throws {
        let leftRect = CGRect(x: -1440, y: 0, width: 1440, height: 900)
        let left = Display(id: 2, frame: leftRect, visible: leftRect, primaryTop: 900)
        let area = WindowArea(displays: [main, left], barFrames: [mainBar])
        #expect(area.fit(leftRect) == nil)
        let straddling = CGRect(x: -500, y: 700, width: 750, height: 180)
        let fit = try #require(area.fit(straddling))
        #expect(fit.maxY == 842)
        #expect(fit.width == straddling.width)
        #expect(area.fit(fit) == nil)
    }

    @Test func stackedScreensUseQuartzCoordinates() throws {
        let upperRect = CGRect(x: 0, y: 900, width: 1440, height: 900)
        let upper = Display(id: 2, frame: upperRect, visible: upperRect, primaryTop: 900)
        let upperBar = mainBar.offsetBy(dx: 0, dy: 900)
        let area = WindowArea(displays: [main, upper], barFrames: [mainBar, upperBar])
        let fit = try #require(area.fit(CGRect(x: 50, y: -240, width: 400, height: 220)))
        #expect(fit.maxY == -58)
        #expect(area.fit(fit) == nil)
        let below = try #require(area.fit(CGRect(x: 50, y: -28, width: 500, height: 700)))
        #expect(below.minY == 30)
    }
}

@Suite("Dock preferences")
struct DockTests {
    @Test func restoresAbsentAndCustomValues() throws {
        for original in [
            DockSettings(autoHide: nil, delay: nil), DockSettings(autoHide: false, delay: 0.125),
            DockSettings(autoHide: true, delay: 0),
        ] {
            let backup = try PropertyListEncoder().encode(original)
            let saved = try PropertyListDecoder().decode(DockSettings.self, from: backup)
            #expect(DockSettings.suppressed.restoring(saved) == original)
        }
    }

    @Test func leavesIndependentChangesIntact() {
        let original = DockSettings(autoHide: nil, delay: 0.1)
        let changed = DockSettings(autoHide: true, delay: 0.5)
        #expect(changed.restoring(original) == DockSettings(autoHide: nil, delay: 0.5))
    }
}

@Suite("Snapping")
struct SnapTests {
    private let main = Display(
        id: 1, frame: CGRect(x: 0, y: 0, width: 1441, height: 900),
        visible: CGRect(x: 0, y: 0, width: 1441, height: 869), primaryTop: 900)
    private var area: WindowArea {
        WindowArea(displays: [main], barFrames: [CGRect(x: 0, y: 0, width: 1441, height: 46)])
    }

    @Test func halvesPartitionOddWorkArea() throws {
        let left = try #require(area.target(.left, displayID: 1))
        let right = try #require(area.target(.right, displayID: 1))
        #expect(left == CGRect(x: 0, y: 31, width: 720, height: 823))
        #expect(right == CGRect(x: 720, y: 31, width: 721, height: 823))
        #expect(left.union(right) == area.target(.fill, displayID: 1))
        for zone in SnapPosition.allCases {
            let frame = try #require(area.target(zone, displayID: 1))
            #expect(area.fit(frame) == nil)
        }
    }

    @Test func fillScreenShortcutUsesAvailableDisplayArea() throws {
        let keys = SnapShortcuts()
        let fill = try #require(keys[.fill])
        #expect(fill.description == "⌃⌥↑")
        #expect(SnapCommand(rawValue: SnapCommand.fill.rawValue)?.position == .fill)
        #expect(SnapCommand(rawValue: GlobalShortcuts.minimizeID) == nil)
        #expect(SnapCommand.allCases.allSatisfy { $0.rawValue > Shortcut.digits.count })
        let target = try #require(area.target(SnapCommand.fill.position, displayID: 1))
        #expect(target == CGRect(x: 0, y: 31, width: 1441, height: 823))
        #expect(keys.conflict(for: fill, command: .left, numbers: true) != nil)
        #expect(keys.conflict(for: fill, command: .right, numbers: true) != nil)
        #expect(keys.conflict(for: fill, command: .fill, numbers: true) == nil)
        let left = try #require(keys[.left])
        #expect(keys.conflict(for: left, command: .fill, numbers: true) != nil)
    }

    @Test func quartersPartitionSecondaryDisplay() throws {
        let rect = CGRect(x: -1600, y: 400, width: 1600, height: 1000)
        let other = Display(id: 2, frame: rect, visible: rect.insetBy(dx: 0, dy: 20), primaryTop: 900)
        let area = WindowArea(
            displays: [main, other],
            barFrames: [CGRect(x: -1600, y: 400, width: 1600, height: 58)])
        let a = try #require(area.target(.topLeft, displayID: 2))
        let b = try #require(area.target(.bottomRight, displayID: 2))
        #expect(a.minX == -1600 && a.minY == -480)
        #expect(b.maxX == 0 && b.maxY == 442)
        #expect(a.maxX == b.minX && a.maxY == b.minY)
        #expect(area.target(.left, displayID: 3) == nil)
        #expect(area.zone(at: CGPoint(x: -1, y: 10))?.position == .right)
    }

    @Test func edgesCornersAndNeutralArea() {
        #expect(area.zone(at: CGPoint(x: 1, y: 450))?.position == .left)
        #expect(area.zone(at: CGPoint(x: 1440, y: 450))?.position == .right)
        #expect(area.zone(at: CGPoint(x: 5, y: 40))?.position == .topLeft)
        #expect(area.zone(at: CGPoint(x: 1439, y: 853))?.position == .bottomRight)
        #expect(area.zone(at: CGPoint(x: 500, y: 4))?.position == .fill)
        #expect(area.zone(at: CGPoint(x: 500, y: 895)) == nil)
        #expect(area.zone(at: CGPoint(x: 500, y: 300)) == nil)
    }

    @Test func resizeAndStationaryFileDragCannotSnap() {
        let start = CGRect(x: 100, y: 120, width: 520, height: 240)
        let drag = DragCandidate(owner: 2, id: UUID(), initial: start, start: CGPoint(x: 140, y: 135))
        let edge = CGPoint(x: 0, y: 260)
        #expect(!drag.follows(start, pointer: edge, area: area))
        #expect(!drag.follows(CGRect(x: 0, y: 245, width: 620, height: 240), pointer: edge, area: area))
        #expect(drag.follows(start.offsetBy(dx: -140, dy: 125), pointer: edge, area: area))
    }
}

@Suite("Taskbar interactions")
struct InteractionTests {
    let second = RunningApp(id: 43, name: "Reader", url: nil, hidden: false)

    @Test func groupOnlyEnoughWindowsToFit() {
        let a = Entry(app: editor, window: window("One"), active: false)
        let b = Entry(app: second, window: window("Two"), active: false)
        let c = Entry(app: editor, window: window("Three"), active: true)
        let d = Entry(app: second, window: window("Four"), active: false)
        let e = Entry(app: editor, window: window("Five"), active: false)
        let all = [a, b, c, d, e]
        #expect(TaskGroup.make(all, capacity: 5, enabled: true).count == 5)
        #expect(TaskGroup.make(all, capacity: 2, enabled: false).count == 5)
        let groups = TaskGroup.make(all, capacity: 3, enabled: true)
        #expect(groups.map(\.entries) == [[a, c, e], [b], [d]])
        #expect(groups.first?.preferred == c)
        #expect(groups.first?.keyboardTarget == e)
        let crowded = TaskGroup.make(all, capacity: 1, enabled: true)
        #expect(crowded.map(\.entries) == [[a, c, e], [b, d]])
    }

    @Test func desktopSkipsPreviouslyHiddenMinimizedAndFullScreen() {
        let a = Entry(app: editor, window: window(), active: false)
        let b = Entry(app: editor, window: window(), active: true)
        let c = Entry(app: second, window: window(minimized: true), active: false)
        var full = window()
        full.fullScreen = true
        let d = Entry(app: second, window: full, active: false)
        let hidden = RunningApp(id: 99, name: "Hidden", url: nil, hidden: true)
        let e = Entry(app: hidden, window: window(), active: false)
        #expect(DesktopSelection.targets(in: [a, b, c, d, e]) == [b])
    }

    @Test func shortcutsPersistAndRejectCollisions() throws {
        var settings = SnapShortcuts()
        let proposed = try #require(settings.right)
        #expect(settings.conflict(for: proposed, command: .left, numbers: true) != nil)
        #expect(settings.conflict(for: .number(0), command: .left, numbers: true) != nil)
        #expect(settings.conflict(for: .number(0), command: .left, numbers: false) == nil)
        #expect(settings.conflict(for: .minimize, command: .left, numbers: false) != nil)
        #expect(Shortcut.recorded(code: 0, flags: [.shift], text: "A") == nil)
        settings.left = nil
        settings.right = Shortcut.recorded(code: 0, flags: [.control, .command], text: "a")
        #expect(settings.right?.description == "⌃⌘A")
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(SnapShortcuts.self, from: data) == settings)
    }

    @Test func restoresDockMinimizeDestination() {
        for original in [true, false, nil] as [Bool?] {
            let previous = DockSettings(autoHide: true, delay: nil, minimizeToApp: original)
            #expect(DockSettings.suppressed.restoring(previous) == previous)
        }
    }
}

@Suite("Drag and pin")
struct PinTests {
    private func sample(_ name: String, active: Bool = false) -> Entry {
        Entry(app: editor, window: window(name, focus: active), active: active)
    }

    private func contents(_ tasks: [Entry], _ pins: PinList = PinList(), width: CGFloat = 1100) -> BarContents {
        BarContents(
            screen: CGRect(x: -100, y: 120, width: width, height: 900),
            density: .compact, titles: true, clock: true, needsAccess: false,
            grouping: false, tasks: tasks, pinList: pins)
    }

    @Test func targetingAndReorderBothDirections() throws {
        let a = sample("A")
        let b = sample("B")
        let c = sample("C")
        let bar = contents([a, b, c])
        let layout = bar.layout
        for (i, entry) in [a, b, c].enumerated() {
            let start = layout.taskX(i)
            #expect(bar.hit(CGPoint(x: start + 10, y: 22)) == .task(entry.id))
            #expect(layout.destination(CGPoint(x: start + 10, y: 22), asApp: false) == .task(i))
            #expect(layout.destination(CGPoint(x: start + layout.width - 3, y: 22), asApp: false) == .task(i + 1))
        }
        #expect(bar.reordered(.task(c.id), to: 0) == [c, a, b])
        #expect(bar.reordered(.task(a.id), to: 3) == [b, c, a])
        #expect(bar.reordered(.task(c.id), to: 6) == nil)
        #expect(bar.reordered(.task(.window(UUID())), to: 0) == nil)
        #expect(layout.destination(CGPoint(x: 16, y: 10), asApp: false) == .pin(0, asApp: false))
        #expect(layout.destination(CGPoint(x: 16, y: 10), asApp: true) == .pin(0, asApp: true))
        #expect(layout.destination(CGPoint(x: 500, y: -50), asApp: false) == .cancel)
        #expect(layout.destination(CGPoint(x: 1090, y: 12), asApp: false) == .cancel)
    }

    @Test func pinFollowsOnlyTheExactWindow() throws {
        let a = sample("Same")
        let b = sample("Same")
        let id = try #require(a.window?.id)
        var list = PinList()
        list.place(.window(id), before: nil)
        let renamed = Entry(app: editor, window: window("Renamed", id: id), active: true)
        let model = contents([b, renamed], list)
        #expect(model.pins.map(\.title) == ["Renamed"])
        #expect(model.visible.map(\.first) == [b])
        #expect(model.reordered(.pin(.window(id)), to: 1) == [b, renamed])
        #expect(contents([b], list).pins.isEmpty)
        #expect(list.applications.isEmpty)
        list.retainWindows([])
        #expect(list.order.isEmpty)
    }

    @Test func persistentOrderExcludesWindowPinsAndDeduplicatesApps() {
        let first = ApplicationItem(url: URL(filePath: "/Tmp/One.app"), name: "One")
        let last = ApplicationItem(url: URL(filePath: "/Tmp/Two.app"), name: "Two")
        let id = UUID()
        var list = PinList(applications: [first, first, last])
        list.place(.window(id), before: .app(last.url))
        list.place(.app(last), before: .app(first.url))
        #expect(list.applications == [last, first])
        #expect(list.order.map(\.id) == [.app(last.url), .app(first.url), .window(id)])
        list.place(.window(id), before: .window(id))
        #expect(list.order.count == 3)
        #expect(PinList(applications: list.applications).windowIDs.isEmpty)
    }

    @Test func overflowAndVisibleButtonsDoNotLosePinsOrWindows() {
        let items = (0..<40).map { sample("File \($0)", active: $0 == 39) }
        var list = PinList()
        for item in items.prefix(15) {
            if let id = item.window?.id { list.place(.window(id), before: nil) }
        }
        let model = contents(items, list, width: 800)
        #expect(model.layout.pinOverflow)
        #expect(model.pins.count == 15)
        #expect(model.layout.pinCount < model.pins.count)
        #expect(model.visible.contains { $0.active })
        let all = model.pins.compactMap(\.window) + (model.visible + model.more).flatMap(\.entries)
        #expect(Set(all.map(\.id)) == Set(items.map(\.id)))
        #expect(all.count == items.count)
    }

    @Test func spaceChangesKeepPinsUntilWindowReallyCloses() {
        let info = window()
        var model = WindowCatalog()
        model.update(.windows([info]), for: editor.id)
        let space = SpaceSnapshot(byApp: [editor.id: [.init(rect: frame, onScreen: false)]])
        #expect(model.entries(apps: [editor], front: nil, trusted: true, space: space).isEmpty)
        #expect(model.knownWindowIDs == [info.id])
        model.update(.retry, for: editor.id)
        #expect(model.knownWindowIDs == [info.id])
        model.update(.windows([]), for: editor.id)
        #expect(model.knownWindowIDs.isEmpty)
    }

    @Test func movementOnlyChangesTheButtonWhenCrossingDisplays() {
        let a = CGRect(x: 0, y: 0, width: 1280, height: 900)
        let b = a.offsetBy(dx: 1280, dy: 0)
        let screens = [
            Display(id: 1, frame: a, visible: a, primaryTop: 900),
            Display(id: 2, frame: b, visible: b, primaryTop: 900),
        ]
        let original = window()
        let current = Entry(app: editor, window: original, active: false)
        var moved = original
        moved.frame = frame.offsetBy(dx: 17, dy: 32)
        #expect(current.sameButton(as: Entry(app: editor, window: moved, active: false), displays: screens))
        #expect(!current.sameButton(as: Entry(app: editor, window: moved, active: true), displays: screens))
        moved.frame = frame.offsetBy(dx: 1280, dy: 0)
        #expect(!current.sameButton(as: Entry(app: editor, window: moved, active: false), displays: screens))
    }
}
