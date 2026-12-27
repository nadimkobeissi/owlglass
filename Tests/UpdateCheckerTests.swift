// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Testing

@Suite("OwlGlass updates") @MainActor
struct UpdateCheckerTests {
    @Test func stableReleaseTagsCompareNumerically() throws {
        let data = Data(
            #"{"tag_name":"v1.10.0","draft":false,"prerelease":false,"html_url":"https://example.com"}"#.utf8)
        let release = try OwlGlassRelease.decode(data)
        #expect(release.version == "1.10.0")
        #expect(release.page.absoluteString == "https://github.com/nadimkobeissi/owlglass/releases/tag/v1.10.0")
        #expect(release > (try #require(OwlGlassRelease("1.9.99"))))
        #expect(release < (try #require(OwlGlassRelease("2.0.0"))))
        #expect(release < (try #require(OwlGlassRelease("1.10.1"))))
    }

    @Test(arguments: [
        #"{"tag_name":"v2.0.0","draft":true,"prerelease":false}"#,
        #"{"tag_name":"v2.0.0","draft":false,"prerelease":true}"#,
        #"{"tag_name":"v2.0.0-beta.1","draft":false,"prerelease":false}"#,
        #"{"tag_name":"v2.0","draft":false,"prerelease":false}"#,
        #"{"tag_name":"v2.0.01","draft":false,"prerelease":false}"#,
        #"{"tag_name":"v2.0.0/extra","draft":false,"prerelease":false}"#,
        #"{"message":"API rate limit exceeded"}"#,
    ])
    func ignoresUnpublishedOrInvalidReleases(_ json: String) {
        #expect(throws: (any Error).self) { try OwlGlassRelease.decode(Data(json.utf8)) }
    }

    @Test func onlyTheAppLinkedByTheCaskUsesHomebrew() throws {
        let files = FileManager.default
        let prefix = files.temporaryDirectory.appending(path: UUID().uuidString)
        let app = prefix.appending(path: "Applications/OwlGlass.app")
        let copy = prefix.appending(path: "dist/OwlGlass.app")
        let cask = prefix.appending(path: "Caskroom/owlglass/1.2.3")
        try files.createDirectory(at: app, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: prefix) }
        try files.createDirectory(at: copy, withIntermediateDirectories: true)
        try files.createDirectory(at: cask, withIntermediateDirectories: true)
        let installed = try #require(OwlGlassRelease("1.2.3"))
        #expect(!installed.isHomebrewInstall(at: app, prefixes: [prefix.path]))
        try files.createSymbolicLink(at: cask.appending(path: "OwlGlass.app"), withDestinationURL: app)
        #expect(installed.isHomebrewInstall(at: app, prefixes: [prefix.path]))
        #expect(!installed.isHomebrewInstall(at: copy, prefixes: [prefix.path]))
    }

    @Test func checksOnEveryLaunchButAnnouncesEachUpdateOnlyOnce() async throws {
        let suite = "com.nadimkobeissi.owlglass.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let installed = try #require(OwlGlassRelease("1.0.0"))
        let latest = try #require(OwlGlassRelease("1.0.1"))
        let newer = try #require(OwlGlassRelease("1.1.0"))
        var notices: [OwlGlassRelease] = []
        var requests = 0
        let checker = UpdateChecker(defaults: defaults, installed: installed) {
            requests += 1
            return latest
        }
        await checker.start { notices.append($0) }
        #expect(requests == 1)
        #expect(notices == [latest])
        #expect(checker.available == latest)

        let relaunched = UpdateChecker(defaults: defaults, installed: installed) {
            requests += 1
            return requests == 2 ? latest : newer
        }
        #expect(relaunched.available == latest)
        await relaunched.start { notices.append($0) }
        #expect(requests == 2)
        #expect(notices == [latest])
        await relaunched.check(automatically: true)
        #expect(notices == [latest, newer])

        for published in [newer, latest] {
            let upgraded = UpdateChecker(defaults: defaults, installed: newer) { published }
            #expect(upgraded.available == nil)
            await upgraded.start { _ in Issue.record("Unexpected notification") }
            #expect(upgraded.state == .current)
            #expect(upgraded.available == nil)
        }
    }

    @Test func manualChecksWorkWithAutomaticChecksOffAndPreserveUpdatesOnFailure() async throws {
        let suite = "com.nadimkobeissi.owlglass.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let installed = try #require(OwlGlassRelease("1.0.0"))
        let latest = try #require(OwlGlassRelease("1.1.0"))
        var requests = 0
        let checker = UpdateChecker(defaults: defaults, installed: installed) {
            requests += 1
            if requests > 1 { throw URLError(.notConnectedToInternet) }
            return latest
        }
        #expect(checker.automatic)
        checker.automatic = false
        await checker.start { _ in Issue.record("Unexpected notification") }
        #expect(requests == 0)
        await checker.check()
        #expect(checker.available == latest)
        await checker.check()
        #expect(requests == 2)
        #expect(checker.state == .failed)
        #expect(checker.available == latest)
        #expect(!UpdateChecker(defaults: defaults, installed: installed).automatic)
    }
}
