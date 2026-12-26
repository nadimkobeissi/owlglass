// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import IOKit.hidsystem
import Observation

@MainActor @Observable
final class NowPlaying {
    private(set) var track: Playback?
    private(set) var issue: String?
    @ObservationIgnored private var remote: MediaRemoteStream?
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var choice = PlayerChoice.off
    @ObservationIgnored private var direct: (player: PlayerChoice, pid: pid_t)?
    private let automation = PlayerAutomation()

    isolated deinit {
        listener?.cancel()
        refresh?.cancel()
    }

    func start(_ selection: PlayerChoice) {
        stop()
        choice = selection
        guard selection != .off else { return }
        guard selection == .automatic else {
            refreshPlayers()
            return
        }

        let session = MediaRemoteStream()
        // Fall back even if a future version of the helper starts but never emits anything.
        refreshPlayers(delay: .milliseconds(700))
        listener = Task { [weak self] in
            defer { session.stop() }
            do {
                try Task.checkCancellation()
                let stream = try session.start()
                try await MediaRemoteStream.read(stream) { [weak self] item in
                    guard let self, !Task.isCancelled else { return }
                    refresh?.cancel()
                    direct = nil
                    remote = item == nil ? nil : session
                    track = item
                    issue = nil
                    if item == nil { refreshPlayers() }
                }
            } catch {
                if Task.isCancelled { return }
            }
            guard !Task.isCancelled, let self else { return }
            remote = nil
            track = nil
            refreshPlayers()
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        refresh?.cancel()
        refresh = nil
        direct = nil
        remote = nil
        track = nil
        issue = nil
        choice = .off
    }

    /// Coalesce bursts of player notifications. Automatic mode never asks to automate an app.
    func refreshPlayers(delay: Duration = .milliseconds(120)) {
        guard remote == nil, choice != .off else { return }
        refresh?.cancel()
        refresh = Task { [weak self, choice, automation] in
            do { try await Task.sleep(for: delay) } catch { return }
            let candidates: [PlayerChoice] = choice == .automatic ? [.music, .spotify] : [choice]
            var result: (Playback, PlayerChoice, pid_t)?
            var errorText: String?
            for player in candidates {
                guard let id = player.bundleID,
                    let pid = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?
                        .processIdentifier
                else { continue }
                do {
                    if let item = try await automation.read(player, pid: pid, prompt: choice == player) {
                        if item.playing || result == nil { result = (item, player, pid) }
                        if item.playing { break }
                    }
                } catch {
                    if choice == player { errorText = "Check \(player.rawValue) access in Automation" }
                }
                if Task.isCancelled { return }
            }
            guard let self, !Task.isCancelled else { return }
            direct = result.map { ($0.1, $0.2) }
            track = result?.0
            issue = errorText
        }
    }

    func send(_ command: PlaybackCommand) {
        if let remote {
            do {
                try remote.send(command)
                return
            } catch {
                listener?.cancel()
                self.remote = nil
                track = nil
                refreshPlayers()
            }
        } else if let direct {
            Task { [weak self, automation] in
                do {
                    try await automation.send(command, player: direct.player, pid: direct.pid)
                    guard let self, self.direct?.pid == direct.pid else { return }
                    self.refreshPlayers()
                } catch {
                    guard let self, self.direct?.pid == direct.pid else { return }
                    self.issue = "Couldn’t control \(direct.player.rawValue)"
                }
            }
            return
        }

        // Without metadata, let macOS route ordinary transport keys to the active player.
        guard choice == .automatic else { return }
        guard AXIsProcessTrusted() else {
            issue = "Media keys need Accessibility"
            return
        }
        let key: Int
        switch command {
        case .toggle: key = Int(NX_KEYTYPE_PLAY)
        case .previous: key = Int(NX_KEYTYPE_PREVIOUS)
        case .next: key = Int(NX_KEYTYPE_NEXT)
        case .seek: return
        }
        for state in [0xA00, 0xB00] {
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state)),
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                subtype: 8, data1: (key << 16) | state, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
