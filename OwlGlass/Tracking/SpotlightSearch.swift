// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Darwin
import Foundation
import UniformTypeIdentifiers

enum SearchFolder: String, CaseIterable, Sendable {
    case documents = "Documents"
    case desktop = "Desktop"
    case downloads = "Downloads"

    var url: URL {
        switch self {
        case .documents: .documentsDirectory
        case .desktop: .desktopDirectory
        case .downloads: .downloadsDirectory
        }
    }

    /// Spotlight silently omits protected locations. Only try to list a
    /// directory when the user explicitly asks macOS for access to it.
    @concurrent static func requestAccess(to url: URL) async throws {
        guard let directory = opendir(url.path) else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { closedir(directory) }
        errno = 0
        if readdir(directory) == nil, errno != 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

@MainActor
enum SpotlightSearch {
    static func matches(for text: String, calculate: Bool = true) async -> FileMatches {
        guard !Task.isCancelled, text.utf8.count <= LauncherQuery.byteLimit else { return FileMatches() }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if LauncherQuery.isPath(trimmed) { return await directPath(trimmed) }
        let words = LauncherQuery(trimmed, calculate: calculate).words
        guard !words.isEmpty, words.count <= 32 else { return FileMatches() }

        // Give each kind its own budget. A common filename can otherwise
        // exhaust the entire first batch before Spotlight finds any folders.
        async let folders = search(words, folders: true)
        async let files = search(words, folders: false)
        let matches = await FileMatches(folders: folders, files: files)
        return Task.isCancelled ? FileMatches() : matches
    }

    /// Resolve only the requested item. No shell expansion or directory enumeration.
    @concurrent private static func directPath(_ text: String) async -> FileMatches {
        let path = (text as NSString).expandingTildeInPath
        var directory: ObjCBool = false
        guard !text.utf8.contains(0), FileManager.default.fileExists(atPath: path, isDirectory: &directory)
        else { return FileMatches() }
        let url = URL(filePath: path, directoryHint: directory.boolValue ? .isDirectory : .notDirectory)
        if directory.boolValue && (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != true {
            return FileMatches(folders: [url])
        }
        return FileMatches(files: [url])
    }

    private static func search(_ words: [String], folders: Bool) async -> [URL] {
        let query = NSMetadataQuery()
        var predicates = words.map { word in
            // Spotlight can miss partial words with punctuation (O'Brien,
            // 75%) in FSName. Only consult the display name for these terms.
            if word.contains(where: { !$0.isLetter && !$0.isNumber }) {
                return NSPredicate(
                    format: "%K CONTAINS[cd] %@ OR %K CONTAINS[cd] %@",
                    NSMetadataItemFSNameKey, word, NSMetadataItemDisplayNameKey, word)
            }
            return NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, word)
        }
        let types = NSMetadataItemContentTypeTreeKey
        predicates.append(NSPredicate(format: folders ? "%K == %@" : "%K != %@", types, UTType.folder.identifier))
        predicates.append(NSPredicate(format: "%K != %@", types, UTType.applicationBundle.identifier))
        query.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: predicates)
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.sortDescriptors = [NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)]
        query.notificationBatchingInterval = 0.05
        return await collect(query, words: words, folders: folders)
    }

    static func collect(
        _ query: NSMetadataQuery, words: [String], folders: Bool, timeout: Duration = .seconds(4)
    ) async -> [URL] {
        let center = NotificationCenter.default
        let (batches, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingNewest(1))
        let progress = center.addObserver(forName: .NSMetadataQueryGatheringProgress, object: query, queue: nil) { _ in
            continuation.yield(false)
        }
        let finish = center.addObserver(forName: .NSMetadataQueryDidFinishGathering, object: query, queue: nil) { _ in
            continuation.yield(true)
        }
        // A stalled index must not hide the other kind's completed results.
        // Publish any rows gathered so far and release the query.
        let deadline = Task {
            do {
                try await Task.sleep(for: timeout)
            } catch { return }
            continuation.yield(true)
            continuation.finish()
        }
        defer {
            deadline.cancel()
            center.removeObserver(progress)
            center.removeObserver(finish)
            query.stop()
        }
        guard !Task.isCancelled, query.start() else { return [] }
        // Count visible matches, not raw Spotlight rows. A batch can consist
        // almost entirely of system files. Bound the work on broad queries.
        let limit = 100
        let scanLimit = 1024
        var nextBatch = limit
        for await finished in batches where finished || query.resultCount >= nextBatch {
            guard !Task.isCancelled else { return [] }
            query.disableUpdates()
            defer { query.enableUpdates() }
            let count = min(query.resultCount, scanLimit)
            var homeItems: [URL] = []
            var others: [URL] = []
            var seen: Set<String> = []
            for index in 0..<count {
                if index > 0 && index.isMultiple(of: 32) {
                    await Task.yield()
                    guard !Task.isCancelled else { return [] }
                }
                guard let item = query.result(at: index) as? NSMetadataItem,
                    let path = item.value(forAttribute: NSMetadataItemPathKey) as? String,
                    isVisible(path), let slash = path.lastIndex(of: "/")
                else { continue }
                // Verify actual filenames before counting toward the limit.
                let name = String(path[path.index(after: slash)...])
                guard words.allSatisfy({ name.localizedStandardContains($0) }), seen.insert(path).inserted else {
                    continue
                }
                let url = URL(filePath: path, directoryHint: folders ? .isDirectory : .notDirectory)
                if path[..<slash] == home {
                    homeItems.append(url)
                } else {
                    others.append(url)
                }
                if homeItems.count + others.count == limit { return homeItems + others }
            }
            if finished || count == scanLimit { return homeItems + others }
            // New results can change the sort order. Revisit the list only
            // when it has grown substantially or the query finishes.
            nextBatch = min(scanLimit, count * 2)
        }
        return []
    }

    private static let home = FileManager.default.homeDirectoryForCurrentUser.path
    private static let library = home + "/Library/"
    private static let iCloud = library + "Mobile Documents/"

    static func isVisible(_ path: String) -> Bool {
        guard !path.hasPrefix("/System/"), !path.hasPrefix("/Library/"), !path.contains("/."),
            !path.localizedCaseInsensitiveContains(".app/"), path.suffix(4).lowercased() != ".app"
        else { return false }
        guard path.hasPrefix(library) else { return true }
        // Every iCloud app can have a private "Documents" container. Show
        // its contents without listing dozens of identical container roots.
        if path.hasPrefix(iCloud) {
            let parts = path.dropFirst(iCloud.count).split(separator: "/", maxSplits: 2)
            return parts.count > 2 || (parts.count == 2 && parts.first == "com~apple~CloudDocs")
        }
        return path.hasPrefix(library + "CloudStorage/")
    }
}
