// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Observation

struct OwlGlassRelease: Comparable {
    static let repository = URL(string: "https://github.com/nadimkobeissi/owlglass")!
    static let installed = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
        .flatMap(Self.init)

    let version: String
    var page: URL { Self.repository.appending(path: "releases/tag/v\(version)") }

    // Keep the stable X.Y.Z format in sync with Tools/release.py.
    init?(_ version: String) {
        guard version.wholeMatch(of: /(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}/) != nil else { return nil }
        self.version = version
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.version.compare(rhs.version, options: .numeric) == .orderedAscending
    }

    // Homebrew leaves a link to the installed app in the versioned cask directory.
    // A separate build on the same Mac should still offer the GitHub download.
    func isHomebrewInstall(
        at bundle: URL = Bundle.main.bundleURL,
        prefixes: [String] = [
            ProcessInfo.processInfo.environment["HOMEBREW_PREFIX"], "/opt/homebrew", "/usr/local",
        ].compactMap { $0 }
    ) -> Bool {
        let path = bundle.resolvingSymlinksInPath().path
        return prefixes.contains { prefix in
            let link = URL(filePath: prefix).appending(path: "Caskroom/owlglass/\(version)/OwlGlass.app")
            return link.resolvingSymlinksInPath().path == path
        }
    }

    static func latest() async throws -> Self {
        let url = URL(string: "https://api.github.com/repos/nadimkobeissi/owlglass/releases/latest")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("OwlGlass", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> Self {
        struct Release: Decodable {
            let tagName: String
            let draft, prerelease: Bool
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(Release.self, from: data)
        guard !release.draft, !release.prerelease, release.tagName.hasPrefix("v"),
            let version = Self(String(release.tagName.dropFirst()))
        else { throw URLError(.cannotParseResponse) }
        return version
    }
}

@MainActor @Observable
final class UpdateChecker {
    enum State { case idle, checking, current, failed }

    private let defaults: UserDefaults
    private let installed: OwlGlassRelease?
    private let fetch: () async throws -> OwlGlassRelease
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var notify: ((OwlGlassRelease) -> Void)?
    private(set) var state = State.idle
    private(set) var available: OwlGlassRelease?
    let usesHomebrew: Bool
    var automatic: Bool {
        didSet {
            defaults.set(automatic, forKey: "automaticUpdateChecks")
            schedule()
        }
    }

    init(
        defaults: UserDefaults = .standard, installed: OwlGlassRelease? = .installed,
        fetch: @escaping () async throws -> OwlGlassRelease = OwlGlassRelease.latest
    ) {
        self.defaults = defaults
        self.installed = installed
        self.fetch = fetch
        usesHomebrew = installed?.isHomebrewInstall() == true
        automatic = defaults.object(forKey: "automaticUpdateChecks") as? Bool ?? true
        if let installed, let latest = defaults.string(forKey: "latestRelease").flatMap(OwlGlassRelease.init),
            latest > installed
        {
            available = latest
        }
    }

    isolated deinit { scheduled?.cancel() }

    func start(notify: @escaping (OwlGlassRelease) -> Void) async {
        self.notify = notify
        await check(automatically: true)
    }

    private func schedule(after delay: Duration = .zero) {
        scheduled?.cancel()
        scheduled = nil
        guard automatic, installed != nil, notify != nil, state != .checking else { return }
        scheduled = Task { [weak self] in
            if delay > .zero {
                do { try await Task.sleep(for: delay, tolerance: .seconds(60)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.scheduled = nil
            await self?.check(automatically: true)
        }
    }

    func check(automatically: Bool = false) async {
        guard state != .checking, !automatically || automatic else { return }
        guard let installed else {
            state = .failed
            return
        }
        state = .checking
        do {
            let release = try await fetch()
            try Task.checkCancellation()
            let previous = available
            available = release > installed ? release : nil
            state = available == nil ? .current : .idle
            defaults.set(release.version, forKey: "latestRelease")
            if automatically, automatic, let available, available != previous { notify?(available) }
        } catch {
            state = Task.isCancelled ? .idle : .failed
        }
        schedule(after: state == .failed ? .seconds(3600) : .seconds(86_400))
    }
}
