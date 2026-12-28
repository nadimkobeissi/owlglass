// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

/// Drive the same notifications as Spotlight without relying on what a CI
/// machine has indexed or asking for access to anyone's folders.
private final class SampleQuery: NSMetadataQuery {
    private final class Item: NSMetadataItem {
        var path = ""
        override func value(forAttribute key: String) -> Any? { key == NSMetadataItemPathKey ? path : nil }
    }

    var onStart: (() -> Void)?
    var paths: [String] = []
    var stops = 0
    var updates = 0
    override var resultCount: Int { paths.count }
    override func result(at index: Int) -> Any {
        let item = Item()
        item.path = paths[index]
        return item
    }
    override func start() -> Bool {
        guard let onStart else { return false }
        onStart()
        return true
    }
    override func stop() { stops += 1 }
    override func disableUpdates() { updates += 1 }
    override func enableUpdates() { updates -= 1 }
}

@Suite("Spotlight queries") @MainActor
struct SpotlightTests {
    @Test func onlyDistinctVisibleNamesCountTowardTheLimit() async {
        let query = SampleQuery()
        query.paths = (0..<120).map { "/Library/Report \($0)" }
        query.paths += ["/Notes/unrelated", "/Notes/.Report", "/Notes/Report", "/Notes/Report"]
        query.paths += (1...130).map { "/Notes/Report \($0)" }
        query.onStart = { [unowned query] in
            NotificationCenter.default.post(name: .NSMetadataQueryGatheringProgress, object: query)
        }
        let results = await SpotlightSearch.collect(query, words: ["report"], folders: true)
        #expect(results.count == 100)
        #expect(results.first?.path == "/Notes/Report")
        #expect(results.last?.path == "/Notes/Report 99")
        #expect(results.allSatisfy { $0.hasDirectoryPath })
        #expect(query.stops == 1 && query.updates == 0)
    }

    @Test func broadSearchBoundsTheNumberOfRowsScanned() async {
        let query = SampleQuery()
        query.paths = Array(repeating: "/System/Report", count: 10_000)
        query.paths.append("/Work/Report")
        query.onStart = { [unowned query] in
            NotificationCenter.default.post(name: .NSMetadataQueryGatheringProgress, object: query)
        }
        let results = await SpotlightSearch.collect(query, words: ["report"], folders: false)
        #expect(results.isEmpty)
        #expect(query.stops == 1 && query.updates == 0)
    }

    @Test func stalledSearchReturnsPartialResultsAndStops() async {
        let query = SampleQuery()
        query.paths = ["/Work/Café Notes.txt", "/Work/Notes.txt"]
        query.onStart = {}
        let results = await SpotlightSearch.collect(query, words: ["notes", "cafe"], folders: false, timeout: .zero)
        #expect(results.map(\.lastPathComponent) == ["Café Notes.txt"])
        #expect(query.stops == 1 && query.updates == 0)
    }

    @Test func cancellationStopsAPendingQueryWithoutPublishingResults() async {
        let query = SampleQuery()
        query.paths = ["/Work/Report"]
        query.onStart = { withUnsafeCurrentTask { $0?.cancel() } }
        let task = Task { await SpotlightSearch.collect(query, words: ["report"], folders: true) }
        let results = await task.value
        #expect(results.isEmpty)
        #expect(query.stops == 1)
    }

    @Test func startFailureAndImmediateCompletionAreHandled() async {
        let query = SampleQuery()
        query.paths = ["/Work/Report.txt"]
        let failed = await SpotlightSearch.collect(query, words: ["report"], folders: false)
        #expect(failed.isEmpty && query.stops == 1)
        query.onStart = { [unowned query] in
            NotificationCenter.default.post(name: .NSMetadataQueryDidFinishGathering, object: query)
            // A queued progress event must not replace the completion.
            NotificationCenter.default.post(name: .NSMetadataQueryGatheringProgress, object: query)
        }
        let success = await SpotlightSearch.collect(query, words: ["report"], folders: false)
        #expect(success.map(\.path) == query.paths)
        #expect(query.stops == 2)
    }

    @Test func folderAccessChecksAnEmptyDirectory() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appending(path: UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        try await SearchFolder.requestAccess(to: folder)
        await #expect(throws: POSIXError(.ENOENT)) {
            try await SearchFolder.requestAccess(to: folder.appending(path: "missing"))
        }
    }
}
