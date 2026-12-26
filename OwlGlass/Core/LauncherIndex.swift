// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

enum SearchHit: Equatable, Identifiable {
    case window(Entry)
    case application(ApplicationItem)
    case folder(URL)
    case file(URL)
    case calculation(String)

    enum ID: Hashable {
        case window(Entry.ID)
        case application(URL)
        case location(URL)
        case calculation
    }

    var id: ID {
        switch self {
        case .window(let entry): .window(entry.id)
        case .application(let item): .application(item.url)
        case .folder(let url), .file(let url): .location(url)
        case .calculation: .calculation
        }
    }

    var name: String {
        switch self {
        case .window(let entry): entry.title
        case .application(let item): item.name
        case .folder(let url), .file(let url): url.lastPathComponent
        case .calculation(let result): result
        }
    }

    var appURL: URL? {
        switch self {
        case .window(let entry): entry.app.url
        case .application(let item): item.url
        case .folder, .file, .calculation: nil
        }
    }

    var subtitle: String? {
        switch self {
        case .window(let entry): entry.window == nil ? entry.status : entry.app.name
        case .folder(let url), .file(let url):
            (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        case .application, .calculation: nil
        }
    }
}

struct FileMatches: Equatable, Sendable {
    var folders: [URL] = []
    var files: [URL] = []
}

struct LauncherQuery: Equatable, Sendable {
    static let byteLimit = 1024
    let words: [String]
    let calculation: String?

    init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        calculation = Calculator.result(for: trimmed)
        // Keep literal name matches for expressions such as dates, without
        // matching every file that happens to contain the individual operands.
        words = calculation == nil ? trimmed.split(whereSeparator: \.isWhitespace).map(String.init) : [trimmed]
    }

    /// Keep the original order within each rank (pins, recent files, etc.).
    func ranked(_ hits: [SearchHit]) -> [SearchHit] {
        let phrase = words.joined(separator: " ")
        var exact: [SearchHit] = []
        var prefix: [SearchHit] = []
        var other: [SearchHit] = []
        for hit in hits {
            let name = hit.name
            if let range = name.localizedStandardRange(of: phrase) {
                if range.lowerBound != name.startIndex {
                    other.append(hit)
                } else if range.upperBound == name.endIndex {
                    exact.append(hit)
                } else {
                    prefix.append(hit)
                }
                continue
            }
            // Only windows and out-of-order words need another comparison.
            if case .window = hit, let subtitle = hit.subtitle {
                let text = name + " " + subtitle
                if words.allSatisfy({ text.localizedStandardContains($0) }) { other.append(hit) }
            } else if words.count > 1 && words.allSatisfy({ name.localizedStandardContains($0) }) {
                other.append(hit)
            }
        }
        return exact + prefix + other
    }
}

struct LauncherIndex: Equatable {
    let query: String
    let entries: [Entry]
    let apps: [ApplicationItem]
    let pins: [ApplicationItem]
    var matches = FileMatches()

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

    func results() -> [SearchHit] {
        guard query.utf8.count <= LauncherQuery.byteLimit else { return [] }
        let input = LauncherQuery(query)
        var seen: Set<String> = []
        let windows = entries.map(SearchHit.window)
        let applications = (pins + apps).filter { seen.insert($0.url.path).inserted }.map(SearchHit.application)
        guard !input.words.isEmpty else { return windows + applications }

        // Rank within each kind so even an exact filename can't displace an app.
        var hits: [SearchHit] = []
        if let result = input.calculation { hits.append(.calculation(result)) }
        hits += input.ranked(applications)
        hits += input.ranked(windows)
        hits += input.ranked(matches.folders.map(SearchHit.folder))
        hits += input.ranked(matches.files.map(SearchHit.file))
        return hits
    }
}
