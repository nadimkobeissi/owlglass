// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Carbon.HIToolbox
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
    @Test func timeoutsPreserveTheLastKnownWindow() {
        var catalog = WindowCatalog()
        func buttons() -> [Entry.ID] {
            catalog.entries(apps: [editor], front: nil, space: .init()).map(\.id)
        }
        let target = window()
        catalog.update(.retry, for: editor.id)
        #expect(buttons() == [.application(editor.id)])
        catalog.update(.windows([target, target]), for: editor.id)
        #expect(buttons() == [.window(target.id)])
        let changed = catalog.update(.retry, for: editor.id)
        #expect(!changed)
        #expect(buttons() == [.window(target.id)])
        catalog.remove(editor.id)
        #expect(buttons().isEmpty)
    }

    @Test func stableIdentityAcrossFocusAndRename() {
        var catalog = WindowCatalog()
        let left = window(focus: true)
        let right = window()
        catalog.update(.windows([left, right]), for: editor.id)
        let before = catalog.entries(apps: [editor], front: editor.id, space: .init())
        catalog.update(.windows([window("Draft", id: right.id, focus: true), window(id: left.id)]), for: editor.id)
        let after = catalog.entries(apps: [editor], front: editor.id, space: .init())
        #expect(before.count == 2)
        #expect(before.map(\.id) == after.map(\.id))
        #expect(after.map(\.title) == ["Untitled", "Draft"])
        #expect(after.map(\.active) == [false, true])
    }

    @Test func focusRequiresForegroundAndVisibleWindow() {
        var catalog = WindowCatalog()
        catalog.update(.windows([window("", focus: true)]), for: editor.id)
        let items = catalog.entries(apps: [editor], front: 99, space: .init())
        #expect(items.first?.active == false)
        #expect(items.first?.title == editor.name)
        catalog.update(.windows([window(minimized: true, focus: true)]), for: editor.id)
        let minimized = catalog.entries(apps: [editor], front: editor.id, space: .init())
        #expect(minimized.first?.active == false)
        #expect(minimized.first?.subdued == true)
    }

    @Test func unsupportedAppsFallBackToAppButtons() {
        var catalog = WindowCatalog()
        catalog.update(.windows([window(), window()]), for: editor.id)
        catalog.update(.unavailable, for: editor.id)
        let unavailable = catalog.entries(apps: [editor], front: editor.id, space: .init())
        #expect(unavailable.map(\.id) == [.application(editor.id)])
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
            catalog.entries(apps: [editor], front: editor.id, space: space)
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
        let before = catalog.entries(apps: [hidden], front: nil, space: .init())
        let space = SpaceSnapshot(
            byApp: [editor.id: [.init(rect: frame, onScreen: false)]],
            uncertainVisibility: catalog.uncertainVisibility(in: before))
        let after = catalog.entries(apps: [editor], front: nil, space: space)
        #expect(after.map(\.id) == [.window(target.id)])
        #expect(after.first?.subdued == false)
    }

    @Test func closingDuringAVisibilityChangeStillRemovesTheWindow() {
        var catalog = WindowCatalog()
        let target = window()
        catalog.update(.windows([target]), for: editor.id)
        catalog.beginVisibilityChange(target.id)
        catalog.update(.windows([]), for: editor.id)
        #expect(catalog.entries(apps: [editor], front: nil, space: .init()).isEmpty)
        #expect(catalog.knownWindowIDs.isEmpty)
        catalog.endVisibilityChange(target.id)
    }

    @Test func reorderedSubsetPersistsWhenFocusAndWindowListChange() {
        var catalog = WindowCatalog()
        let first = window("First")
        let middle = window("Middle")
        let last = window("Last")
        catalog.update(.windows([first, middle, last]), for: editor.id)
        _ = catalog.entries(apps: [editor], front: editor.id, space: .init())
        catalog.reorder([.window(last.id), .window(first.id)])
        catalog.update(.windows([middle, first, last, window("New")]), for: editor.id)
        let items = catalog.entries(apps: [editor], front: nil, space: .init())
        #expect(items.map(\.title) == ["Last", "Middle", "First", "New"])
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
    @Test func documentTitlesKeepTheirExtensionVisible() {
        func filename(_ title: String) -> Bool {
            Entry(app: editor, window: window(title), active: false).hasFilenameTitle
        }
        #expect(filename("Quarterly Report 2026.pdf"))
        #expect(filename("Final draft.v3.DOCX"))
        #expect(filename("Photos.7z"))
        #expect(!filename("Swift 6.4"))
        #expect(!filename("A long title. Another sentence"))
        #expect(!filename("Inbox"))
        #expect(!filename(""))
    }

    @Test func displayModesPreserveOrderAndKeepEmptyTaskbars() {
        let screens = (0..<3).map { index in
            let rect = CGRect(x: index * 1200, y: 0, width: 1200, height: 900)
            return Display(id: UInt32(index), frame: rect, visible: rect, primaryTop: 900)
        }
        var moved = window()
        moved.frame = frame.offsetBy(dx: 1200, dy: 0)
        let first = Entry(app: editor, window: window(), active: false)
        let other = Entry(app: editor, window: moved, active: true)
        let last = Entry(app: editor, window: window(), active: false)
        let all = [first, other, last]
        func rows(_ mode: DisplayMode) -> [[Entry]] {
            mode.rows(on: screens, buttons: all).map(\.1)
        }
        #expect(rows(.separate) == [[first, last], [other], []])
        #expect(rows(.mirror) == [all, all, all])
        #expect(rows(.primary) == [all])
    }

    @Test(arguments: [320, 400, 800, 1440])
    func spansTheDisplayEvenWhenCrowded(width: Int) {
        let screen = CGRect(x: -900, y: 85, width: width, height: 800)
        for density in Density.allCases {
            let layout = BarLayout(
                screen: screen, density: density, titles: true, clock: true,
                items: 200, pins: 30)
            #expect(
                layout.frame == CGRect(origin: screen.origin, size: CGSize(width: screen.width, height: density.height))
            )
            #expect(layout.count >= 1)
            #expect(layout.width >= density.button)
        }
    }
}

@Suite("Launcher")
struct SearchTests {
    private let preview = ApplicationItem(url: URL(filePath: "/System/Applications/Preview.app"), name: "Preview")

    @Test func multiWordSearchAcrossWindowTitleAndApp() {
        let item = Entry(app: editor, window: window("Café plan"), active: false)
        let results = LauncherIndex(query: .init("  edit CAFE "), entries: [item], apps: [preview], pins: []).results()
        #expect(results == [.window(item)])
    }

    @Test func appsPrecedeFoldersAndFilesRegardlessOfMatchQuality() {
        let folder = URL(filePath: "/Items/Other views")
        let prefix = URL(filePath: "/Items/Views")
        let file = URL(filePath: "/Items/View")
        let second = URL(filePath: "/Downloads/View")
        let matches = FileMatches(folders: [folder, prefix], files: [file, second])
        let index = LauncherIndex(
            query: .init("view"), entries: [], apps: [preview], pins: [.app(preview)], matches: matches)
        let hits = index.results()
        #expect(hits == [.application(preview), .folder(prefix), .folder(folder), .file(file), .file(second)])
        #expect(Set(hits.map(\.id)).count == 5)
        #expect(hits.last?.subtitle == "/Downloads")
    }

    @Test func fileMatchesStayOutOfEmptyAndUnrelatedSearches() {
        let file = URL(filePath: "/Preview/Café plan.pdf")
        let matches = FileMatches(files: [file])
        let item = Entry(app: editor, window: window("Plan"), active: true)
        func search(_ text: String) -> [SearchHit] {
            LauncherIndex(query: .init(text), entries: [item], apps: [preview], pins: [], matches: matches).results()
        }
        #expect(search("  ") == [.window(item)])
        #expect(search("Preview") == [.application(preview)])
        #expect(search("  PDF cafe ") == [.file(file)])
    }

    @Test @MainActor func spotlightSkipsHiddenAndInternalFilesButIncludesCloudDocuments() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(SpotlightSearch.isVisible("\(home)/Documents/Report.pdf"))
        #expect(SpotlightSearch.isVisible("\(home)/Library/CloudStorage/Work/Report.pdf"))
        #expect(SpotlightSearch.isVisible("\(home)/Library/Mobile Documents/com~apple~CloudDocs/Report.pdf"))
        #expect(!SpotlightSearch.isVisible("\(home)/Library/Mobile Documents/Example/Documents"))
        #expect(SpotlightSearch.isVisible("\(home)/Library/Mobile Documents/Example/Documents/Report.pdf"))
        #expect(!SpotlightSearch.isVisible("\(home)/Library/Caches/Report.pdf"))
        #expect(!SpotlightSearch.isVisible("\(home)/.hidden/Report.pdf"))
        #expect(!SpotlightSearch.isVisible("/Applications/Preview.app"))
        #expect(!SpotlightSearch.isVisible("/Applications/Preview.app/Contents/Info.plist"))
    }

    @Test func calculationLeadsMatchingNames() {
        let file = URL(filePath: "/Items/1+1.pdf")
        let index = LauncherIndex(
            query: .init("1+1"), entries: [], apps: [], pins: [], matches: FileMatches(files: [file]))
        #expect(index.results() == [.calculation("2"), .file(file)])
        #expect(LauncherQuery(" 1 + 1 ").words == ["1 + 1"])
    }

    @Test func calculationPrecedenceAndPrecision() {
        let english = Locale(identifier: "en_US")
        for (text, expected) in [
            ("3 + 4 * 5", "23"), ("(3 + 4) × −5 ÷ 7", "-5"), ("12.5% * 80", "10"),
            ("0.1 + .2", "0.3"), ("1.25E3 + 1", "1251"), ("1/3*3", "1"),
            ("-2^2", "-4"), ("(-2)^2", "4"), ("2^-3^2", "0.001953125"),
            ("999999999999999999+0.5", "999999999999999999.5"), ("1e-127/2", "5E-128"),
            ("2^128", "3.402823669209385E38"), ("7^-128", "6.721262825025122E-109"),
        ] {
            #expect(Calculator.result(for: text, locale: english) == expected)
        }
        #expect(Calculator.result(for: "1,5 / 2", locale: Locale(identifier: "fr_FR")) == "0,75")
    }

    @Test func repeatingFractionsCancelWithoutLosingSmallResults() {
        let english = Locale(identifier: "en_US")
        for expression in ["1/3*3-1", "1/6+1/3-1/2", "(3/7)^2*49-9", "(1/3)%*300-1", "3^-1*3-1"] {
            #expect(Calculator.result(for: expression, locale: english) == "0")
        }
        #expect(Calculator.result(for: "1/3*3-1+1e-40", locale: english) == "1E-40")
        #expect(Calculator.result(for: "1/7^128", locale: english) == "6.721262825025122E-109")
        #expect(Calculator.result(for: "1234567890/111111111111", locale: english) == "0.01111111101001111")
        #expect(Calculator.result(for: "2.9E-59/-5E-125*-7.3E-68", locale: english) == "0.04234")
    }

    @Test func invalidOrUnrepresentableExpressionsStaySearchable() {
        for text in [
            "2026", "-3", "1+", "7/0", "1+1.pdf", "1 2+3", "(2+3", "2..3+4", "2^99999",
            "1+()", "(2+3)4", "3**4", "2%%", "1e-100*1e-100", "1e-128/2", "1e-128%",
            "3e-80^2", "1e127*10", "(1e100*1e100)^0", "0^-1", "4^0.5",
        ] {
            #expect(Calculator.result(for: text) == nil)
        }
    }

    @Test func calculatorRejectsSilentLossOfAnOperand() {
        let digits = String(repeating: "1", count: 40)
        #expect(Calculator.result(for: "\(digits)2-\(digits)1") == nil)
        #expect(Calculator.result(for: "1e100+1-1e100") == nil)
        #expect(Calculator.result(for: "1-1e-100-1") == nil)
        #expect(Calculator.result(for: "0+42-0") == "42")
    }

    @Test func deepExpressionsAndLargePastesAreBounded() async {
        let nested = String(repeating: "(", count: 126) + "1+1" + String(repeating: ")", count: 126)
        #expect(Calculator.result(for: nested) == "2")
        #expect(Calculator.result(for: String(repeating: "1+", count: 1000) + "1") == nil)
        let oversized = String(repeating: "a ", count: 100_000)
        let index = LauncherIndex(query: .init(oversized), entries: [], apps: [preview], pins: [])
        #expect(index.results().isEmpty)
        for text in [oversized, String(repeating: "one ", count: 33), "  \t\n"] {
            let matches = await SpotlightSearch.matches(for: .init(text))
            #expect(matches == FileMatches())
        }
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

    @Test func borderlessPlaybackLeavesOnlyTheCoveredDisplayAlone() {
        let upperFrame = CGRect(x: -80, y: 900, width: 1280, height: 720)
        let upper = Display(id: 2, frame: upperFrame, visible: upperFrame, primaryTop: 900)
        let upperBar = CGRect(x: -80, y: 900, width: 1280, height: 58)
        var area = WindowArea(displays: [main, upper], barFrames: [mainBar, upperBar])
        let video = CGRect(x: -80, y: -720, width: 1280, height: 720)
        let maximized = main.visible.flipped(primaryTop: main.primaryTop)
        let snapshot = SpaceSnapshot(byApp: [
            1: [
                .init(rect: video, onScreen: true), .init(rect: maximized, onScreen: true),
                .init(rect: main.quartz, onScreen: false),
            ],
            2: [.init(rect: main.quartz, onScreen: true)],
        ])
        #expect(snapshot.fullScreenDisplays(for: 1, on: area.displays) == [upper.id])
        #expect(snapshot.fullScreenDisplays(for: 2, on: area.displays) == [main.id])
        #expect(area.fit(video) != nil)

        area.preservesFullScreenFrames = true
        #expect(area.fit(video) == nil)
        #expect(area.fit(maximized)?.maxY == 842)
        #expect(area.fit(video.offsetBy(dx: 30, dy: 0)) != nil)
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
        let resized = try #require(area.fit(rect, previous: CGRect(x: 430, y: 560, width: 370, height: 100)))
        #expect(resized.origin == rect.origin)
        #expect(resized.maxY == 842)
        #expect(!area.overlapsBar(resized))
        #expect(area.overlapsBar(resized.offsetBy(dx: 0, dy: 0.5)))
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

    @Test func spanningWindowKeepsTheSideWithMoreRoomOnUnevenDisplays() throws {
        let frame = CGRect(x: 1440, y: 300, width: 1440, height: 600)
        let right = Display(id: 2, frame: frame, visible: frame, primaryTop: 900)
        let area = WindowArea(displays: [main, right], barFrames: [mainBar, mainBar.offsetBy(dx: 1440, dy: 300)])
        let above = try #require(area.fit(CGRect(x: 1200, y: 450, width: 400, height: 130)))
        let below = try #require(area.fit(CGRect(x: 1200, y: 495, width: 400, height: 240)))
        #expect(above.maxY == 542)
        #expect(below.minY == 600)
        #expect(area.fit(above) == nil && area.fit(below) == nil)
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
            DockSettings(autoHide: nil, delay: nil),
            DockSettings(autoHide: false, delay: 0.125, minimizeToApp: false),
            DockSettings(autoHide: true, delay: 0, minimizeToApp: true),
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

    @Test func shortcutsRejectCollisionsAndUnmodifiedKeys() throws {
        let keys = ShortcutBindings()
        let launcher = try #require(keys.launcher)
        #expect(keys.conflict(for: launcher, command: .left, numbers: true) != nil)
        #expect(keys.conflict(for: launcher, command: .launcher, numbers: true) == nil)
        #expect(keys.conflict(for: .number(0), command: .left, numbers: true) != nil)
        #expect(keys.conflict(for: .number(0), command: .left, numbers: false) == nil)
        #expect(Shortcut.recorded(code: 0, flags: [.shift], text: "A") == nil)
        #expect(Shortcut.recorded(code: kVK_Space, flags: [.option], text: " ") == launcher)
        #expect(Shortcut.recorded(code: kVK_ANSI_M, flags: [.command], text: "m") == .minimize)
    }
}

@Suite("Drag and pin")
struct PinTests {
    private func sample(_ name: String, active: Bool = false) -> Entry {
        Entry(app: editor, window: window(name, focus: active), active: active)
    }

    private let a = ApplicationItem(url: URL(filePath: "/Apps/One.app"), name: "One")
    private let b = ApplicationItem(url: URL(filePath: "/Apps/Two.app"), name: "Two")
    private let c = ApplicationItem(url: URL(filePath: "/Apps/Three.app"), name: "Three")

    private func entry(_ item: ApplicationItem, pid: pid_t, title: String, active: Bool = false) -> Entry {
        let app = RunningApp(id: pid, name: item.name, url: item.url, hidden: false)
        return Entry(app: app, window: window(title, focus: active), active: active)
    }

    private func contents(
        _ tasks: [Entry], _ pins: PinList = PinList(), width: CGFloat = 1100, grouping: Bool = false
    ) -> BarContents {
        BarContents(
            screen: CGRect(x: -100, y: 120, width: width, height: 900),
            density: .compact, titles: true, clock: true,
            grouping: grouping, tasks: tasks, pinList: pins)
    }

    @Test func groupOnlyEnoughWindowsToFit() {
        let second = RunningApp(id: 43, name: "Reader", url: nil, hidden: false)
        let a = Entry(app: editor, window: window("One"), active: false)
        let b = Entry(app: second, window: window("Two"), active: false)
        let c = Entry(app: editor, window: window("Three"), active: true)
        let d = Entry(app: second, window: window("Four"), active: false)
        let e = Entry(app: editor, window: window("Five"), active: false)
        let all = [a, b, c, d, e]
        #expect(contents(all, grouping: true).items.count == 5)
        #expect(contents(all, width: 400).items.count == 5)
        let groups = contents(all, width: 500, grouping: true).items.compactMap(\.group)
        #expect(groups.map(\.entries) == [[a, c, e], [b], [d]])
        #expect(groups.first?.preferred == c)
        #expect(groups.first?.keyboardTarget == e)
        let crowded = contents(all, width: 320, grouping: true).items.compactMap(\.group)
        #expect(crowded.map(\.entries) == [[a, c, e], [b, d]])
    }

    @Test func targetingAndReorderBothDirections() throws {
        let a = sample("A")
        let b = sample("B")
        let c = sample("C")
        let bar = contents([a, b, c])
        let layout = bar.layout
        for (i, entry) in [a, b, c].enumerated() {
            let start = bar.taskX(i)
            #expect(bar.hit(CGPoint(x: start + 10, y: 22)) == .task(entry.id))
            #expect(bar.destination(CGPoint(x: start + 10, y: 22), asApp: false) == .task(i))
            #expect(bar.destination(CGPoint(x: start + layout.width - 3, y: 22), asApp: false) == .task(i + 1))
        }
        #expect(bar.reordered(.task(c.id), to: 0) == [c, a, b])
        #expect(bar.reordered(.task(a.id), to: 3) == [b, c, a])
        #expect(bar.reordered(.task(c.id), to: 6) == nil)
        #expect(bar.reordered(.task(.window(UUID())), to: 0) == nil)
        #expect(bar.destination(CGPoint(x: 16, y: 10), asApp: false) == .pin(0, asApp: false))
        #expect(bar.destination(CGPoint(x: 16, y: 10), asApp: true) == .pin(0, asApp: true))
        #expect(bar.destination(CGPoint(x: 500, y: -50), asApp: false) == .cancel)
        #expect(bar.destination(CGPoint(x: 1090, y: 12), asApp: false) == .cancel)
    }

    @Test func openAndClosedAppsSharePinOrderAcrossLaunches() {
        let pins = PinList(applications: [a, b, c])
        let first = entry(a, pid: 1, title: "First")
        let second = entry(a, pid: 1, title: "Second", active: true)
        let third = entry(c, pid: 3, title: "Third")
        let other = sample("Other")
        let last = sample("Last")
        let bar = contents([other, third, first, last, second], pins)
        #expect(
            bar.visible.map(\.id) == [
                .task(first.id), .task(second.id), .pin(.app(b)), .task(third.id), .task(other.id), .task(last.id),
            ])
        #expect(bar.pins.compactMap { $0.pin?.application } == [a, a, b, c])
        #expect(bar.unpinned.flatMap(\.entries) == [other, last])
        #expect(bar.layout.pinCount == 1)
        #expect(bar.layout.count == 5)
        #expect(
            contents([third, second], pins).visible.map(\.id) == [
                .task(second.id), .pin(.app(b)), .task(third.id),
            ])
        let closed = contents([other, third], pins)
        #expect(closed.visible.map(\.id) == [.pin(.app(a)), .pin(.app(b)), .task(third.id), .task(other.id)])
        let reopened = entry(a, pid: 4, title: "New")
        let restored = contents([other, third, reopened], PinList(applications: pins.applications))
        #expect(
            restored.visible.map(\.id) == [.task(reopened.id), .pin(.app(b)), .task(third.id), .task(other.id)])
    }

    @Test func matchesBundlePathIncludingAppFallbackButNeverJustName() {
        let url = URL(filePath: "/Apps/Folder/../One.app/", directoryHint: .isDirectory)
        let launch = ApplicationItem(url: url, name: "Renamed")
        let pins = PinList(applications: [a, launch])
        #expect(pins.applications == [a])
        let running = RunningApp(id: 1, name: launch.name, url: url, hidden: true)
        let fallback = Entry(app: running, window: nil, active: false)
        let other = entry(ApplicationItem(url: URL(filePath: "/Other/One.app"), name: a.name), pid: 2, title: "Copy")
        let bar = contents([other, fallback], pins)
        #expect(bar.pins.map(\.id) == [.task(fallback.id)])
        #expect(bar.visible.flatMap(\.entries) == [fallback, other])
        let minimized = Entry(app: running, window: window(minimized: true), active: false)
        #expect(contents([minimized], pins).pins.flatMap(\.entries) == [minimized])
        #expect(contents([other], pins).pins.map(\.id) == [.pin(.app(a))])
    }

    @Test func symlinkedLauncherMatchesTheRunningBundleWithoutChangingTheSavedURL() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        let target = root.appending(path: "Actual.app")
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let link = root.appending(path: "Shortcut.app")
        try files.createSymbolicLink(at: link, withDestinationURL: target)
        let shortcut = ApplicationItem(url: link, name: "Shortcut")
        let actual = ApplicationItem(url: target, name: "Actual")
        let running = entry(actual, pid: 1, title: "Document")
        var pins = PinList(applications: [shortcut, actual])
        #expect(pins.applications.map(\.url) == [link])
        #expect(contents([running], pins).visible.map(\.id) == [.task(running.id)])
        let search = LauncherIndex(query: .init(""), entries: [], apps: [actual], pins: pins.order)
        #expect(search.results() == [.application(shortcut)])
        #expect(pins.contains(.app(actual)))
        pins.toggle(.app(actual))
        #expect(pins.order.isEmpty)
    }

    @Test func exactPinAndAppPinNeverDuplicateAWindowOrItsLauncher() throws {
        let one = entry(a, pid: 1, title: "One")
        let two = entry(a, pid: 1, title: "Two")
        let id = try #require(one.window?.id)
        var pins = PinList(applications: [a, b])
        pins.place(.window(id), before: nil)
        #expect(contents([one, two], pins).visible.map(\.id) == [.task(two.id), .pin(.app(b)), .pin(.window(id))])
        #expect(contents([one], pins).visible.map(\.id) == [.pin(.app(b)), .pin(.window(id))])
        #expect(contents([], pins).visible.map(\.id) == [.pin(.app(a)), .pin(.app(b))])
    }

    @Test func mixedPinsHitTestAndMoveAsOneApp() {
        let one = entry(a, pid: 1, title: "One")
        let two = entry(a, pid: 1, title: "Two")
        let left = sample("Left")
        let right = sample("Right")
        let bar = contents([left, one, right, two], PinList(applications: [b, a, c]))
        for (index, item) in bar.pins.enumerated() {
            let start = bar.pinX(index)
            let width = item.group == nil ? bar.layout.density.button : bar.layout.width
            #expect(bar.hit(CGPoint(x: start + 1, y: 20)) == item.id)
            #expect(bar.hit(CGPoint(x: start + width - 1, y: 20)) == item.id)
            #expect(bar.hit(CGPoint(x: start + width + 1, y: 20)) == nil)
        }
        #expect(bar.hit(CGPoint(x: bar.taskX(0) + 2, y: 20)) == .task(left.id))
        #expect(bar.destination(CGPoint(x: bar.pinX(1) + 5, y: 20), asApp: true) == .pin(1, asApp: true))
        #expect(bar.destination(CGPoint(x: bar.pinX(2) + 5, y: 20), asApp: true) == .pin(3, asApp: true))
        #expect(bar.reordered(.task(right.id), to: 0) == [right, left])
        #expect(bar.reordered(.task(two.id), to: 1) == [left, one, two, right])
    }

    @Test func runningPinsUseWindowGroupingAndOverflow() throws {
        let pins = PinList(applications: [a, b, c])
        let active = entry(a, pid: 1, title: "Active", active: true)
        let other = entry(c, pid: 3, title: "Other")
        let siblings = (1...7).map { entry(a, pid: 1, title: "File \($0)") }
        let plain = sample("Plain")
        let entries = [plain, other] + siblings + [active]
        let grouped = contents(entries, pins, width: 580, grouping: true)
        let group = try #require(grouped.pins.first?.group)
        #expect(group.entries == siblings + [active])
        #expect(group.preferred == active)
        #expect(group.keyboardTarget == siblings.first)
        #expect(grouped.visible.map(\.id) == [.task(group.id), .pin(.app(b)), .task(other.id), .task(plain.id)])
        #expect(grouped.more.isEmpty)
        let crowded = contents(entries, pins, width: 580)
        #expect(!crowded.more.isEmpty)
        #expect(crowded.pins.contains { $0.group?.active == true })
        let all = crowded.visible.flatMap(\.entries) + crowded.more.flatMap(\.entries)
        #expect(Set(all.map(\.id)) == Set(entries.map(\.id)))
        #expect(all.count == entries.count)
        #expect(crowded.reordered(.task(active.id), to: 0) == siblings + [active, plain])
    }

    @Test func overflowingLaunchersKeepRunningPinsInOrderAndReachable() {
        let idle = (0..<12).map { ApplicationItem(url: URL(filePath: "/Apps/Idle\($0).app"), name: "Idle \($0)") }
        let pins = PinList(applications: [a] + idle + [b, c])
        let first = entry(a, pid: 1, title: "First")
        let second = entry(b, pid: 2, title: "Second")
        let last = sample("Last", active: true)
        let bar = contents([last, second, first], pins, width: 800)
        #expect(bar.layout.pinOverflow)
        #expect(bar.pins.flatMap(\.entries) == [first, second])
        #expect(bar.unpinned.flatMap(\.entries) == [last])
        #expect(bar.pinAnchor(at: bar.pins.count) == .app(c))
        #expect(bar.morePins.last?.id == .app(c))
        #expect(bar.hit(CGPoint(x: bar.pinX(bar.pins.count) + 10, y: 20)) == nil)
        #expect(bar.hit(CGPoint(x: bar.taskX(0) + 10, y: 20)) == .task(last.id))
    }

    @Test func expandedPinsLeaveRoomForTheTrailingDividerAndClock() {
        let windows = (0..<4).map { entry(a, pid: 1, title: "File \($0)") }
        let bar = contents(windows, PinList(applications: [a]), width: 640)
        #expect(bar.visible.flatMap(\.entries) == windows)
        #expect(bar.unpinned.isEmpty)
        let clockStart = bar.layout.frame.width - BarLayout.inset - BarLayout.desktop - bar.layout.clockWidth
        #expect(bar.taskX(0) + BarLayout.separator <= clockStart)
    }

    @Test func mixedRowFitsWithAndWithoutTitles() {
        let pins = PinList(applications: [a, b, c])
        let tasks = (1...10).map { entry(a, pid: 1, title: "File \($0)") } + [sample("Other", active: true)]
        for width in [320, 400, 800, 1440] {
            for density in Density.allCases {
                for titles in [true, false] {
                    let screen = CGRect(x: 0, y: 0, width: width, height: 900)
                    let bar = BarContents(
                        screen: screen, density: density, titles: titles, clock: true,
                        grouping: false, tasks: tasks, pinList: pins)
                    let layout = bar.layout
                    #expect(layout.width >= density.button)
                    #expect(bar.visible.last?.group?.active == true)
                    let extra = bar.more.isEmpty ? -BarLayout.spacing : BarLayout.overflow
                    let end = bar.taskX(bar.unpinned.count) + extra
                    let controls = layout.clockWidth > 0 ? BarLayout.separator + layout.clockWidth : 0
                    #expect(end + controls + BarLayout.desktop + BarLayout.inset <= screen.width + 0.001)
                    let all = bar.visible.flatMap(\.entries) + bar.more.flatMap(\.entries)
                    #expect(Set(all.map(\.id)) == Set(tasks.map(\.id)))
                }
            }
        }
    }

    @Test func pinFollowsOnlyTheExactWindow() throws {
        let a = sample("Same")
        let b = sample("Same")
        let id = try #require(a.window?.id)
        var list = PinList()
        list.place(.window(id), before: nil)
        let renamed = Entry(app: editor, window: window("Renamed", id: id), active: true)
        let model = contents([b, renamed], list)
        #expect(model.pins.flatMap(\.entries).map(\.title) == ["Renamed"])
        #expect(model.unpinned.flatMap(\.entries) == [b])
        #expect(model.reordered(.pin(.window(id)), to: 1) == [b, renamed])
        #expect(contents([b], list).pins.isEmpty)
        #expect(list.applications.isEmpty)
        list.retainWindows([])
        #expect(list.order.isEmpty)
    }

    @Test func persistentOrderExcludesWindowPinsAndDeduplicatesApps() {
        let id = UUID()
        var list = PinList(applications: [a, a, b])
        list.toggle(.window(id))
        #expect(list.order == [.window(id), .app(a), .app(b)])
        list.place(.window(id), before: .app(b))
        list.place(.app(b), before: .app(a))
        #expect(list.applications == [b, a])
        #expect(list.order.map(\.id) == [.app(b), .app(a), .window(id)])
        list.place(.window(id), before: .window(id))
        #expect(list.order.count == 3)
        #expect(PinList(applications: list.applications).windowIDs.isEmpty)
        list.toggle(.window(id))
        #expect(list.order == [.app(b), .app(a)])
    }

    @Test func overflowAndVisibleButtonsDoNotLosePinsOrWindows() {
        let items = (0..<40).map { sample("File \($0)", active: $0 == 39) }
        var list = PinList()
        for item in items.prefix(15) {
            if let id = item.window?.id { list.place(.window(id), before: nil) }
        }
        let model = contents(items, list, width: 800)
        #expect(model.layout.pinOverflow)
        #expect(model.pins.count + model.morePins.count == 15)
        #expect(!model.morePins.isEmpty)
        #expect(model.visible.contains { $0.group?.active == true })
        let all = model.visible.flatMap(\.entries) + model.morePins.compactMap(\.window) + model.more.flatMap(\.entries)
        #expect(Set(all.map(\.id)) == Set(items.map(\.id)))
        #expect(all.count == items.count)
    }

    @Test func spaceChangesKeepPinsUntilWindowReallyCloses() {
        let info = window()
        var model = WindowCatalog()
        model.update(.windows([info]), for: editor.id)
        let space = SpaceSnapshot(byApp: [editor.id: [.init(rect: frame, onScreen: false)]])
        #expect(model.entries(apps: [editor], front: nil, space: space).isEmpty)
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
