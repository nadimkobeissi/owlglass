// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

enum SearchHit: Equatable, Identifiable {
    case window(Entry)
    case application(ApplicationItem)

    enum ID: Hashable {
        case window(Entry.ID)
        case application(URL)
    }

    var id: ID {
        switch self {
        case .window(let entry): .window(entry.id)
        case .application(let item): .application(item.url)
        }
    }

    var name: String {
        switch self {
        case .window(let entry): entry.title
        case .application(let item): item.name
        }
    }

    var url: URL? {
        switch self {
        case .window(let entry): entry.app.url
        case .application(let item): item.url
        }
    }

    var subtitle: String? {
        switch self {
        case .window(let entry): entry.window == nil ? entry.status : entry.app.name
        case .application: nil
        }
    }
}

struct LauncherIndex: Equatable {
    let query: String
    let entries: [Entry]
    let apps: [ApplicationItem]
    let pins: [ApplicationItem]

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
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var seen: Set<String> = []
        let windows = entries.map(SearchHit.window)
        let applications = (pins + apps).filter { seen.insert($0.url.path).inserted }.map(SearchHit.application)
        let all = windows + applications
        guard !words.isEmpty else { return all }
        let search = words.joined(separator: " ").lowercased()
        var exact: [SearchHit] = []
        var prefix: [SearchHit] = []
        var other: [SearchHit] = []
        for hit in all {
            let text = hit.name + " " + (hit.subtitle ?? "")
            guard words.allSatisfy({ text.localizedStandardContains($0) }) else { continue }
            let name = hit.name.lowercased()
            if name == search {
                exact.append(hit)
            } else if name.hasPrefix(search) {
                prefix.append(hit)
            } else {
                other.append(hit)
            }
        }
        return exact + prefix + other
    }
}
