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
        guard !recent.isEmpty else { return entries }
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
        case .folder(let url), .file(let url):
            (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        case .window, .application, .calculation, .command: nil
        }
    }
}

struct FileMatches: Equatable, Sendable {
    var folders: [URL] = []
    var files: [URL] = []
}

/// Parse once per edit. Ranking, highlighting and Spotlight must agree on
/// whether the text is a calculation, a literal path, or a set of search words.
struct LauncherQuery: Equatable {
    let text: String
    let scope: LauncherScope
    let tooLong: Bool
    let path: String?
    let words: [String]
    let calculation: String?
    private let letters: [String]
    private enum Rank: Int, CaseIterable {
        case exact, prefix, contains, initials, subsequence
    }

    var searchesFiles: Bool { scope.searchesFiles && (path != nil || (1...32).contains(words.count)) }

    init(_ text: String, scope: LauncherScope = .all) {
        self.text = text
        self.scope = scope
        tooLong = text.utf8.count > 1024
        let trimmed = tooLong ? "" : text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isPath = trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") || trimmed == "~"
        path = scope.searchesFiles && isPath ? trimmed : nil
        calculation = scope == .all && path == nil && !trimmed.isEmpty ? Calculator.result(for: trimmed) : nil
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
        guard !hits.isEmpty, !words.isEmpty else { return hits }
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
    var query: LauncherQuery
    let entries: [Entry]
    let apps: [ApplicationItem]
    let pins: [TaskbarPin]
    var matches = FileMatches()
    var history = WindowHistory()
    var favorites: [URL] = []
    var showingDesktop = false

    /// Scan standard application locations and their subfolders, skipping bundle contents.
    @concurrent static func discover() async -> [ApplicationItem] {
        let paths = [
            URL(filePath: "/Applications"), URL(filePath: "/System/Applications"),
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications"),
        ]
        let finder = URL(filePath: "/System/Library/CoreServices/Finder.app")
        // macOS exposes Safari through a hidden symlink that the directory scan skips.
        let safari = URL(filePath: "/Applications/Safari.app")
        return scan(paths, including: [finder, safari])
    }

    // DirectoryEnumerator is synchronous, so iterate it off the main actor.
    static func scan(_ paths: [URL], including apps: [URL] = []) -> [ApplicationItem] {
        var found: [ApplicationItem] = []
        var ids: Set<String> = []
        func add(_ url: URL) {
            // Menu bar apps like Docker set LSUIElement and can still be opened by the user.
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                id != Bundle.main.bundleIdentifier,
                bundle.object(forInfoDictionaryKey: "LSBackgroundOnly") as? Bool != true,
                ids.insert(id).inserted
            else { return }
            found.append(ApplicationItem(url: url))
        }
        for app in apps { add(app) }
        for path in paths {
            guard
                let files = FileManager.default.enumerator(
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

    func groups() -> [LauncherGroup] {
        guard !query.tooLong else { return [] }
        let scope = query.scope
        var groups: [LauncherGroup] = []
        func add(_ title: String, _ hits: [SearchHit]) {
            if !hits.isEmpty { groups.append(LauncherGroup(title: title, hits: hits)) }
        }

        if query.path != nil {
            add("Folders", matches.folders.map(SearchHit.folder))
            add("Files", matches.files.map(SearchHit.file))
            return groups
        }

        func addFiles() {
            let found = query.searchesFiles ? matches : FileMatches()
            var paths = Set<String>()
            let folders = (favorites + found.folders).filter { paths.insert($0.path).inserted }
            add(query.words.isEmpty ? "Favorite Folders" : "Folders", query.ranked(folders.map(SearchHit.folder)))
            add("Files", query.ranked(found.files.map(SearchHit.file)))
        }

        if scope == .all && query.words.isEmpty {
            let ordered = history.ordered(entries)
            var shown = Set<Entry.ID>()
            if let previous = ordered.first(where: { !$0.active && history.recent.contains($0.id) }) {
                add("Switch back", [.window(previous)])
                shown.insert(previous.id)
            }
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
            add("Windows", ordered.filter { !shown.contains($0.id) }.map(SearchHit.window))
            addFiles()
            return groups
        }

        if let result = query.calculation { add("Result", [.calculation(result)]) }
        var applications: [SearchHit] {
            var seen = Set<String>()
            return (pins.compactMap(\.application) + apps)
                .filter { seen.insert($0.bundlePath).inserted }.map(SearchHit.application)
        }
        var windows: [SearchHit] { history.ordered(entries).map(SearchHit.window) }
        switch scope {
        case .all:
            // Exact app names win ties. A full window title beats a partial app name.
            add("Apps & Windows", query.ranked(applications + windows))
        case .windows: add("Windows", query.ranked(windows))
        case .apps: add("Applications", query.ranked(applications))
        case .files, .commands: break
        }
        if scope == .commands || scope == .all {
            let commands: [LauncherCommand] = [
                showingDesktop ? .restore : .desktop, .settings, .shortcuts, .folders,
            ]
            add("Commands", query.ranked(commands.map(SearchHit.command)))
        }
        if scope.searchesFiles { addFiles() }
        return groups
    }
}
