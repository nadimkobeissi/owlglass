// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit

/// Exercise the real Spotlight index using only uniquely named fixtures.
/// Run from a directory that Spotlight indexes, outside the hidden build tree.
@main @MainActor
struct LauncherCheck {
    static func main() async {
        do {
            let passed = try await run()
            if !passed { exit(1) }
        } catch {
            print("Could not run launcher check.", error.localizedDescription)
            exit(1)
        }
    }

    private static func run() async throws -> Bool {
        _ = NSApplication.shared
        let files = FileManager.default
        let key = "owltest" + UUID().uuidString.prefix(8).lowercased()
        let root = URL.currentDirectory().appending(path: "SearchCheck-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }

        let folders = ["\(key) Résumé", "Copy \(key)"]
        for folder in folders + [".hidden", "Sample.app"] {
            try files.createDirectory(at: root.appending(path: folder), withIntermediateDirectories: false)
        }
        let sample = "\(key) résumé.txt"
        let paths =
            [
                sample, "\(folders[1])/\(sample)", "\(key) O'Brien 75%.txt", "\(key) 💡 report 12.txt",
                "\(key) [1] literal*Q?.txt", "\(key) 1+1.txt", "\(key.uppercased()) CAFÉ.txt",
            ] + (1...24).map { "\(key) item \($0).txt" }
        for path in paths + [".hidden/\(sample)", "Sample.app/\(sample)", ".\(sample)"] {
            try Data("Launcher sample".utf8).write(to: root.appending(path: path))
        }

        let importer = Process()
        importer.executableURL = URL(filePath: "/usr/bin/mdimport")
        importer.arguments = [root.path]
        try importer.run()
        importer.waitUntilExit()

        // Indexing is asynchronous. Wait for the complete batch before
        // checking more specific queries against it.
        let deadline = ContinuousClock.now + .seconds(12)
        var matches = await SpotlightSearch.matches(for: key)
        while matches.files.count < paths.count || matches.folders.count < folders.count {
            if ContinuousClock.now >= deadline { break }
            try await Task.sleep(for: .milliseconds(300))
            matches = await SpotlightSearch.matches(for: key)
        }

        let expectedFolders = Set(folders.map { root.appending(path: $0).path })
        let expectedFiles = Set(paths.map { root.appending(path: $0).path })
        var failures = 0
        func check(_ label: String, _ ok: Bool) {
            print(ok ? "PASS" : "FAIL", label)
            if !ok { failures += 1 }
        }
        check("All folders", Set(matches.folders.map(\.path)) == expectedFolders)
        check("All files, excluding hidden and bundled items", Set(matches.files.map(\.path)) == expectedFiles)
        check("Distinct paths", matches.files.count == expectedFiles.count)
        if matches.files.isEmpty {
            print("Check that Spotlight indexes this directory and the test host has access.")
        } else {
            let app = ApplicationItem(url: root.appending(path: "Sample.app"), name: key)
            let hits = LauncherIndex(query: key, entries: [], apps: [app], pins: [app], matches: matches).results()
            let ranked = folders.map { SearchHit.folder(root.appending(path: $0, directoryHint: .isDirectory)) }
            check(
                "Application, folders, then files",
                hits == [.application(app)] + ranked + matches.files.map(SearchHit.file))

            for (term, total) in [
                ("resume", 3), ("12 report", 1), ("O'Brien", 1), ("75%", 1), ("Q?", 1), ("[1]", 1),
                ("💡", 1), ("1+1", 1), ("cafe", 1), ("unrelated", 0),
            ] {
                let query = key + " " + term
                let found = await SpotlightSearch.matches(for: query)
                let rows = LauncherIndex(query: query, entries: [], apps: [], pins: [], matches: found).results()
                check("Filename match for \(term)", rows.count == total)
            }
        }
        return failures == 0
    }
}
