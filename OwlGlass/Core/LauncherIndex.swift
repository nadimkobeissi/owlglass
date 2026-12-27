// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

enum LauncherScope: String, CaseIterable {
    case all = "All"
    case windows = "Windows"
    case apps = "Apps"
    case files = "Files"
    case commands = "Commands"

    var searchesFiles: Bool { self == .all || self == .files }
}

enum LauncherCommand: String {
    case settings = "OwlGlass Settings"
    case shortcuts = "Keyboard Shortcuts"
    case folders = "Folder Access"
    case desktop = "Show Desktop"
    case restore = "Restore Windows"
}

/// Keep focus order separate from the user's taskbar order. Store only IDs,
/// retaining windows on other Spaces until they actually close.
struct WindowHistory: Equatable {
    private(set) var recent: [Entry.ID] = []

    mutating func update(_ entries: [Entry], known: Set<UUID>) {
        recent.removeAll { id in
            switch id {
            case .window(let window): !known.contains(window)
            case .application: !entries.contains { $0.id == id }
            }
        }
        guard let id = entries.first(where: \.active)?.id, recent.first != id else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
    }

    func ordered(_ entries: [Entry]) -> [Entry] {
        var remaining = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        let visited = recent.compactMap { remaining.removeValue(forKey: $0) }
        return visited + entries.filter { remaining[$0.id] != nil }
    }
}

enum SearchHit: Equatable, Identifiable {
    case window(Entry)
    case application(ApplicationItem)
    case folder(URL)
    case file(URL)
    case calculation(String)
    case command(LauncherCommand)

    enum ID: Hashable {
        case window(Entry.ID)
        case application(URL)
        case location(URL)
        case calculation
        case command(LauncherCommand)
    }

    var id: ID {
        switch self {
        case .window(let entry): .window(entry.id)
        case .application(let item): .application(item.url)
        case .folder(let url), .file(let url): .location(url)
        case .calculation: .calculation
        case .command(let command): .command(command)
        }
    }

    var name: String {
        switch self {
        case .window(let entry): entry.title
        case .application(let item): item.name
        case .folder(let url), .file(let url): url.lastPathComponent
        case .calculation(let result): result
        case .command(let command): command.rawValue
        }
    }

    var appURL: URL? {
        switch self {
        case .window(let entry): entry.app.url
        case .application(let item): item.url
        case .folder, .file, .calculation, .command: nil
        }
    }

    var location: URL? {
        switch self {
        case .folder(let url), .file(let url): url
        case .application(let item): item.url
        default: nil
        }
    }

    var action: String {
        switch self {
        case .window(let entry): entry.subdued ? "Restore" : "Switch"
        case .calculation: "Copy"
        case .command: "Run"
        default: "Open"
        }
    }

    var subtitle: String? {
        switch self {
        case .window(let entry): entry.window == nil ? entry.status : entry.app.name
        case .folder(let url), .file(let url):
            (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        case .application, .calculation, .command: nil
        }
    }
}

struct FileMatches: Equatable, Sendable {
    var folders: [URL] = []
    var files: [URL] = []
}

struct LauncherQuery {
    static let byteLimit = 1024
    let words: [String]
    let calculation: String?
    private let letters: [String]
    private enum Rank: Int, CaseIterable {
        case exact, prefix, contains, initials, subsequence
    }

    static func isPath(_ text: String) -> Bool {
        text.hasPrefix("/") || text.hasPrefix("~/") || text == "~"
    }

    init(_ text: String, calculate: Bool = true) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        calculation = calculate ? Calculator.result(for: trimmed) : nil
        // Keep literal name matches for expressions such as dates, without
        // matching every file that happens to contain the individual operands.
        words = calculation == nil ? trimmed.split(whereSeparator: \.isWhitespace).map(String.init) : [trimmed]
        if words.count == 1, let word = words.first, (3...32).contains(word.count), word.allSatisfy(\.isLetter) {
            letters = word.map { $0.lowercased() }
        } else {
            letters = []
        }
    }

    /// Match abbreviations such as "vsc" and "sfr" without fuzzy matching
    /// short or punctuation-heavy queries against every long window title.
    private func abbreviation(in text: String) -> (rank: Rank, ranges: [Range<String.Index>])? {
        guard !letters.isEmpty else { return nil }
        // Prefer word initials to the first possible subsequence (the S in
        // Studio, rather than the s in Visual, for "vsc").
        var initials: [Range<String.Index>] = []
        var matches: [Range<String.Index>] = []
        for i in text.indices {
            let char = text[i]
            let boundary = i == text.startIndex || char.isUppercase || !text[text.index(before: i)].isLetter
            let lower = char.lowercased()
            func matchesLetter(_ letter: String) -> Bool {
                lower == letter || (!char.isASCII && lower.localizedStandardContains(letter))
            }
            let range = i..<text.index(after: i)
            if boundary && matchesLetter(letters[initials.count]) {
                initials.append(range)
                if initials.count == letters.count { return (.initials, initials) }
            }
            if matches.count < letters.count && matchesLetter(letters[matches.count]) {
                matches.append(range)
            }
        }
        return matches.count == letters.count ? (.subsequence, matches) : nil
    }

    func highlights(in text: String) -> [Range<String.Index>] {
        let ranges = words.compactMap { text.localizedStandardRange(of: $0) }
        return ranges.isEmpty ? abbreviation(in: text)?.ranges ?? [] : ranges
    }

    private func rank(_ hit: SearchHit, phrase: String) -> Rank? {
        let name = hit.name
        if let match = name.localizedStandardRange(of: phrase) {
            if match.lowerBound != name.startIndex { return .contains }
            return match.upperBound == name.endIndex ? .exact : .prefix
        }
        if case .window(let entry) = hit {
            if words.allSatisfy({ name.localizedStandardContains($0) || entry.app.name.localizedStandardContains($0) })
            {
                return .contains
            }
        } else if words.count > 1 && words.allSatisfy({ name.localizedStandardContains($0) }) {
            return .contains
        }
        switch hit {
        case .file, .folder, .calculation: return nil
        default: break
        }
        if let rank = abbreviation(in: name)?.rank { return rank }
        if case .window(let entry) = hit { return abbreviation(in: entry.app.name)?.rank }
        return nil
    }

    /// Keep the original order within each rank (pins, recent windows, etc.).
    func ranked(_ hits: [SearchHit]) -> [SearchHit] {
        guard !words.isEmpty else { return hits }
        let phrase = words.joined(separator: " ")
        var buckets = Array(repeating: [SearchHit](), count: Rank.allCases.count)
        for hit in hits {
            if let rank = rank(hit, phrase: phrase) { buckets[rank.rawValue].append(hit) }
        }
        return buckets.flatMap { $0 }
    }
}

struct LauncherGroup {
    let title: String
    let hits: [SearchHit]
}

struct LauncherIndex: Equatable {
    let query: String
    let entries: [Entry]
    let apps: [ApplicationItem]
    let pins: [TaskbarPin]
    var matches = FileMatches()
    var scope: LauncherScope = .all
    var history = WindowHistory()
    var favorites: [URL] = []
    var showingDesktop = false
    var trusted = true

    /// Scan standard application locations and their subfolders, skipping bundle contents.
    @concurrent static func discover() async -> [ApplicationItem] { scan() }

    private static func scan() -> [ApplicationItem] {
        let manager = FileManager.default
        let paths = [
            URL(filePath: "/Applications"), URL(filePath: "/System/Applications"),
            manager.homeDirectoryForCurrentUser.appending(path: "Applications"),
        ]
        var found: [ApplicationItem] = []
        var ids: Set<String> = []
        func add(_ url: URL) {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                id != Bundle.main.bundleIdentifier,
                bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true,
                bundle.object(forInfoDictionaryKey: "LSUIElement") as? Bool != true,
                ids.insert(id).inserted
            else { return }
            found.append(ApplicationItem(url: url))
        }
        add(URL(filePath: "/System/Library/CoreServices/Finder.app"))
        for path in paths {
            guard
                let files = manager.enumerator(
                    at: path, includingPropertiesForKeys: [],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants])
            else { continue }
            for case let file as URL in files {
                if Task.isCancelled { return [] }
                if file.pathExtension.lowercased() == "app" {
                    files.skipDescendants()
                    add(file)
                } else if files.level >= 3 {
                    files.skipDescendants()
                }
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func results() -> [SearchHit] { groups().flatMap(\.hits) }

    func groups() -> [LauncherGroup] {
        guard query.utf8.count <= LauncherQuery.byteLimit else { return [] }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let input = LauncherQuery(text, calculate: scope == .all)
        var groups: [LauncherGroup] = []
        func add(_ title: String, _ hits: [SearchHit]) {
            if !hits.isEmpty { groups.append(LauncherGroup(title: title, hits: hits)) }
        }

        if LauncherQuery.isPath(text), scope.searchesFiles {
            add("Folders", matches.folders.map(SearchHit.folder))
            add("Files", matches.files.map(SearchHit.file))
            return groups
        }

        let ordered = history.ordered(entries)
        let windows = ordered.map(SearchHit.window)
        let windowTitle = trusted ? "Windows" : "Running"
        if scope == .all && text.isEmpty {
            let previous = ordered.first { !$0.active && history.recent.contains($0.id) }
            if let previous { add("Switch back", [.window(previous)]) }
            var shown = Set<Entry.ID>()
            if let previous { shown.insert(previous.id) }
            let pinned = pins.compactMap { pin -> SearchHit? in
                switch pin {
                case .app(let item): return .application(item)
                case .window(let id):
                    guard let entry = entries.first(where: { $0.id == .window(id) }),
                        shown.insert(entry.id).inserted
                    else { return nil }
                    return .window(entry)
                }
            }
            add("Pinned", pinned)
            add(windowTitle, ordered.filter { !shown.contains($0.id) }.map(SearchHit.window))
            add("Favorite Folders", favorites.map(SearchHit.folder))
            return groups
        }

        if let result = input.calculation { add("Result", [.calculation(result)]) }
        var seen = Set<String>()
        let applications = (pins.compactMap(\.application) + apps)
            .filter { seen.insert($0.bundlePath).inserted }.map(SearchHit.application)
        switch scope {
        case .all:
            // Exact app names win ties. A full window title beats a partial app name.
            add(trusted ? "Apps & Windows" : "Applications", input.ranked(applications + windows))
        case .windows: add(windowTitle, input.ranked(windows))
        case .apps: add("Applications", input.ranked(applications))
        case .files, .commands: break
        }
        if scope == .commands || scope == .all {
            let commands: [LauncherCommand] = [
                showingDesktop ? .restore : .desktop, .settings, .shortcuts, .folders,
            ]
            add("Commands", input.ranked(commands.map(SearchHit.command)))
        }
        if scope.searchesFiles {
            var paths: Set<String> = []
            let folders = (favorites + matches.folders).filter { paths.insert($0.path).inserted }
            add(text.isEmpty ? "Favorite Folders" : "Folders", input.ranked(folders.map(SearchHit.folder)))
            add("Files", input.ranked(matches.files.map(SearchHit.file)))
        }
        return groups
    }
}
