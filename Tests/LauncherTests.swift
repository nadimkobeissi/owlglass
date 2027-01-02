// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

extension LauncherIndex {
    func results() -> [SearchHit] { groups().flatMap(\.hits) }
}

@Suite("Launcher navigation and actions")
struct LauncherTests {
    private let app = RunningApp(id: 12, name: "Safari", url: nil, hidden: false)
    private let preview = ApplicationItem(url: URL(filePath: "/Applications/Preview.app"), name: "Preview")

    private func entry(_ title: String, id: UUID = UUID(), active: Bool = false, minimized: Bool = false) -> Entry {
        let window = WindowInfo(
            id: id, title: title, frame: nil, minimized: minimized, focused: active, canClose: true)
        return Entry(app: app, window: window, active: active)
    }

    @Test func switchBackTracksFocusAcrossRenamesAndDeduplicatesPins() {
        let a = UUID()
        let b = UUID()
        let c = UUID()
        let known: Set = [a, b, c]
        var history = WindowHistory()
        for id in [a, b, c, c] {
            history.update([entry("Earlier", id: id, active: true)], known: known)
        }
        let first = entry("One", id: a)
        let previous = entry("New title", id: b, minimized: true)
        let active = entry("Three", id: c, active: true)
        let index = LauncherIndex(
            query: .init(""), entries: [first, active, previous], apps: [preview],
            pins: [.window(b), .app(preview), .window(a)], history: history)
        #expect(index.groups().map(\.title) == ["Switch back", "Pinned", "Windows"])
        #expect(index.results() == [.window(previous), .application(preview), .window(first), .window(active)])
        #expect(index.results().first?.action == "Restore")
        #expect(history.ordered(index.entries) == [active, previous, first])
        history.update([first, active], known: known)
        #expect(history.recent == [active.id, previous.id, first.id])
        history.update([first, active], known: [a, c])
        #expect(history.recent == [active.id, first.id])
    }

    @Test func noSwitchBackBeforeASecondFocus() {
        var history = WindowHistory()
        let running = Entry(app: app, window: nil, active: true)
        history.update([running], known: [])
        let index = LauncherIndex(
            query: .init("  "), entries: [running], apps: [preview], pins: [], history: history)
        #expect(index.groups().map(\.title) == ["Windows"])
        #expect(index.results() == [.window(running)])
        history.update([], known: [])
        #expect(history.recent.isEmpty)
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: "/Applications/Safari.app")))
    func discoversSafariWithoutPinsOrWindows() async {
        let safari = ApplicationItem(url: URL(filePath: "/Applications/Safari.app"))
        let apps = await LauncherIndex.discover()
        for scope in [LauncherScope.all, .apps] {
            let index = LauncherIndex(query: .init("safari", scope: scope), entries: [], apps: apps, pins: [])
            #expect(index.results().filter { $0 == .application(safari) }.count == 1)
        }
    }

    @Test func discoversMenuBarAppsButSkipsBackgroundOnlyApps() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        for (name, flag) in [("Docker", "LSUIElement"), ("Helper", "LSBackgroundOnly")] {
            let contents = root.appending(path: "\(name).app/Contents")
            try files.createDirectory(at: contents, withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundleIdentifier": "test.\(name)", "CFBundlePackageType": "APPL", flag: true]
            let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try data.write(to: contents.appending(path: "Info.plist"))
        }

        let apps = LauncherIndex.scan([root])
        #expect(apps.map(\.name) == ["Docker"])
        let docker = try #require(apps.first)
        for scope in [LauncherScope.all, .apps] {
            let index = LauncherIndex(query: .init("docker", scope: scope), entries: [], apps: apps, pins: [])
            #expect(index.results() == [.application(docker)])
        }
    }

    @Test func literalNamesBeatAbbreviationsAndExactAppNamesWinTies() {
        let view = entry("View")
        let same = entry("Preview")
        let code = ApplicationItem(url: URL(filePath: "/Apps/Code.app"), name: "Visual Studio Code")
        let safari = ApplicationItem(url: URL(filePath: "/Apps/Safari.app"), name: "Safari")
        func search(_ text: String) -> [SearchHit] {
            LauncherIndex(query: .init(text), entries: [view, same], apps: [preview, code, safari], pins: []).results()
        }
        #expect(search("view").first == .window(view))
        #expect(search("preview").first == .application(preview))
        #expect(search("vsc").first == .application(code))
        #expect(search("sfr").first == .application(safari))
        #expect(search("sf").isEmpty)
        let ranges = LauncherQuery("vsc").highlights(in: code.name)
        #expect(ranges.map { String(code.name[$0]) } == ["V", "S", "C"])
        let title = "Café plan"
        #expect(LauncherQuery("plan cafe").highlights(in: title).map { String(title[$0]) } == ["plan", "Café"])
    }

    @Test func scopesKeepUnrelatedResultsOutAndDeduplicateFavorites() {
        let window = entry("Preview")
        let folder = URL(filePath: "/Work/Preview", directoryHint: .isDirectory)
        let file = folder.appending(path: "Preview.pdf")
        var index = LauncherIndex(
            query: .init("preview"), entries: [window], apps: [preview], pins: [],
            matches: FileMatches(folders: [folder], files: [file]), favorites: [folder])
        index.query = LauncherQuery("preview", scope: .apps)
        #expect(index.results() == [.application(preview)])
        index.query = LauncherQuery("preview", scope: .windows)
        #expect(index.results() == [.window(window)])
        index.query = LauncherQuery("preview", scope: .files)
        #expect(index.results() == [.folder(folder), .file(file)])
        #expect(index.results().map(\.location) == [folder, file])
        index.favorites.append(folder)
        index.query = LauncherQuery("  ", scope: .files)
        #expect(index.results() == [.folder(folder)])
        index.query = LauncherQuery("")
        #expect(index.results() == [.window(window), .folder(folder)])
        index.query = LauncherQuery("preview", scope: .commands)
        #expect(index.results().isEmpty)
        let commands = LauncherIndex(
            query: .init("", scope: .commands), entries: [], apps: [], pins: [], showingDesktop: true)
        #expect(commands.results().first == .command(.restore))
        #expect(commands.results().first?.action == "Run")
        let search = LauncherIndex(query: .init("1+1", scope: .files), entries: [], apps: [], pins: [])
        #expect(search.results().isEmpty)
    }

    @Test func spotlightWordLimitStillAllowsMatchingFavorites() {
        let text = Array(repeating: "abc", count: 33).joined(separator: " ")
        let folder = URL(filePath: "/Work/\(text)", directoryHint: .isDirectory)
        let index = LauncherIndex(query: .init(text), entries: [], apps: [], pins: [], favorites: [folder])
        #expect(!index.query.searchesFiles)
        #expect(index.results() == [.folder(folder)])
    }

    @Test func absoluteAndHomePathsResolveWithoutSpotlight() async throws {
        let manager = FileManager.default
        let dir = manager.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: dir) }
        let file = dir.appending(path: "Two words.txt")
        try Data().write(to: file)
        let match = await SpotlightSearch.matches(for: .init(file.path))
        #expect(match.files.map(\.path) == [file.path])
        let index = LauncherIndex(query: .init(file.path), entries: [], apps: [], pins: [], matches: match)
        #expect(index.results() == [.file(file)])
        #expect(await SpotlightSearch.matches(for: .init(dir.path)).folders.map(\.path) == [dir.path])
        #expect(
            await SpotlightSearch.matches(for: .init("~/")).folders.map(\.path) == [
                manager.homeDirectoryForCurrentUser.path
            ])
        #expect(await SpotlightSearch.matches(for: .init(file.path + ".missing")) == FileMatches())
    }

    @Test func moveHereKeepsSizeAndFitsSmallerWorkspace() {
        let a = CGRect(x: 0, y: 0, width: 1200, height: 900)
        let b = CGRect(x: -800, y: 0, width: 800, height: 600)
        let area = WindowArea(
            displays: [
                Display(id: 1, frame: a, visible: a, primaryTop: 900),
                Display(id: 2, frame: b, visible: b, primaryTop: 900),
            ], barFrames: [CGRect(x: -800, y: 0, width: 800, height: 50)])
        #expect(
            area.moved(CGRect(x: 40, y: 30, width: 500, height: 400), to: 2)
                == CGRect(x: -760, y: 330, width: 500, height: 400))
        #expect(area.moved(a, to: 2) == CGRect(x: -800, y: 300, width: 800, height: 550))
        #expect(area.moved(a, to: 3) == nil)
    }

    @Test func dateDifferencesIgnoreSkippedMidnightAndRespectLocalToday() throws {
        let zone = try #require(TimeZone(identifier: "America/Santiago"))
        // 02:00 UTC on Monday is still Sunday evening in Santiago.
        let now = try Date("2024-09-09T02:00:00Z", strategy: .iso8601)
        #expect(Calculator.dateResult("2024-09-09 - today", now: now, timeZone: zone) == "1 day")
        #expect(Calculator.dateResult("today - 2024-09-09", now: now, timeZone: zone) == "-1 day")
        #expect(Calculator.dateResult("today + 1 day", now: now, timeZone: zone) == "2024-09-09")
    }

    @Test func conversionsPercentagesAndCalendarArithmetic() {
        let locale = Locale(identifier: "en_US")
        for (text, expected) in [
            ("10 km to m", "10000 m"), ("1 in in cm", "2.54 cm"), ("0 °C to F", "32 °F"),
            ("32 F to C", "0 °C"), ("12.5% of 20", "2.5"), ("5 is what % of 20", "25%"),
            ("−40°F to °C", "-40 °C"), ("1 km\tto\tm", "1000 m"), ("1e−3 + 1", "1.001"),
            ("−2% of 10", "-0.2"), ("1\u{A0}hour\u{A0}in\u{A0}minutes", "60 min"),
            ("1 hour in minutes", "60 min"), ("1 kilometre to metres", "1000 m"),
            ("2 h in min", "120 min"), ("15% of 80", "12"), ("12 as % of 80", "15%"),
            ("2024-01-31 + 1 month", "2024-02-29"), ("2026-03-30 - 2026-03-28", "2 days"),
            ("2026-03-28 − 2026-03-29", "-1 day"),
        ] {
            #expect(Calculator.result(for: text, locale: locale) == expected)
        }
        #expect(Calculator.result(for: "1,5 km to m", locale: Locale(identifier: "fr_FR")) == "1500 m")
        let day = Date(timeIntervalSince1970: 0)
        #expect(Calculator.dateResult("today + 2 weeks", now: day, timeZone: .gmt) == "1970-01-15")
        for invalid in ["4 kg to ft", "10m", "15% of draft", "20 as % of 0", "2026-02-29 + 1 day", "2026-01-01"] {
            #expect(Calculator.result(for: invalid) == nil)
        }
    }
}
