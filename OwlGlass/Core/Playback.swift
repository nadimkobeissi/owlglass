// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

enum PlayerChoice: String, CaseIterable {
    case automatic = "Automatic"
    case music = "Music"
    case spotify = "Spotify"
    case off = "Off"

    var bundleID: String? {
        switch self {
        case .music: "com.apple.Music"
        case .spotify: "com.spotify.client"
        case .automatic, .off: nil
        }
    }
}

enum PlaybackCommand: Sendable {
    case previous, toggle, next
    case seek(TimeInterval)

    var message: String {
        switch self {
        case .previous: "previous_track"
        case .toggle: "toggle_play_pause"
        case .next: "next_track"
        case .seek(let seconds): "set_time \(seconds)"
        }
    }
}

struct Playback: Sendable {
    // Keep values within the player's microsecond timebase.
    private static let limit = Double(Int64.max) / 1e6

    struct ID: Hashable {
        let player: String
        let title: String
        let artist: String
    }

    let source: String
    let bundleID: String?
    let title: String
    let artist: String
    fileprivate(set) var duration: TimeInterval
    fileprivate(set) var elapsed: TimeInterval?
    fileprivate(set) var timestamp: Date
    fileprivate(set) var rate: Double
    fileprivate(set) var artwork: Data?
    var id: ID { ID(player: bundleID ?? source, title: title, artist: artist) }
    var playing: Bool { rate != 0 }

    init(
        source: String, bundleID: String?, title: String, artist: String, duration: TimeInterval,
        elapsed: TimeInterval?, timestamp: Date, rate: Double, artwork: Data?
    ) {
        self.source = source
        self.bundleID = bundleID
        self.title = title
        self.artist = artist
        self.duration = (0...Self.limit).contains(duration) ? duration : 0
        self.elapsed = elapsed.flatMap { (0...Self.limit).contains($0) ? $0 : nil }
        self.timestamp = timestamp
        self.rate = rate.isFinite ? rate : 0
        self.artwork = artwork
    }

    func position(at date: Date) -> TimeInterval {
        duration > 0 ? playhead(at: date) : 0
    }

    // The player can publish elapsed time before the slider has a duration.
    fileprivate func playhead(at date: Date) -> TimeInterval {
        let projected = (elapsed ?? 0) + max(0, date.timeIntervalSince(timestamp)) * rate
        return max(0, min(duration > 0 ? duration : Self.limit, projected))
    }

    /// The adapter sends one complete snapshot per line. All times are in microseconds.
    static func decode(_ data: Data, now: Date = .now) throws -> Playback? {
        if data.elementsEqual("NIL".utf8) { return nil }

        struct Update: Decodable {
            struct Payload: Decodable {
                let title: String
                let artist, applicationName, bundleIdentifier: String?
                let durationMicros, elapsedTimeMicros, timestampEpochMicros, playbackRate: Double?
                let isPlaying: Bool
                let artworkDataBase64: String?
            }
            let payload: Payload
        }

        let item = try JSONDecoder().decode(Update.self, from: data).payload
        guard !item.title.isEmpty else { return nil }
        return Playback(
            source: item.applicationName ?? "Now Playing", bundleID: item.bundleIdentifier,
            title: item.title, artist: item.artist ?? "", duration: (item.durationMicros ?? 0) / 1e6,
            elapsed: item.elapsedTimeMicros.map { $0 / 1e6 },
            timestamp: item.timestampEpochMicros.map { Date(timeIntervalSince1970: $0 / 1e6) } ?? now,
            rate: item.isPlaying ? (item.playbackRate == 0 ? 1 : item.playbackRate ?? 1) : 0,
            artwork: item.artworkDataBase64.flatMap { Data(base64Encoded: $0) })
    }
}

/// Keep the playhead anchored to the user's last action until the player
/// confirms it. A seek and a toggle can be in flight at the same time.
struct PlaybackState {
    private(set) var track: Playback?
    private(set) var pending = false
    private var reported: Playback?
    private var measurement: (timestamp: Date, elapsed: TimeInterval)?
    private var resumeRate = 1.0

    mutating func receive(_ item: Playback?, at now: Date = .now) {
        guard var update = item else {
            self = PlaybackState()
            return
        }
        // A late response can even belong to the previous song. Timebases
        // are comparable within a player, but not across different players.
        if track?.id.player == update.id.player, let measurement, update.elapsed != nil,
            update.timestamp < min(measurement.timestamp, now)
        {
            return
        }
        if let current = track, let previous = reported, current.id == update.id {
            if let elapsed = update.elapsed, let measurement, (update.timestamp, elapsed) == measurement {
                update.elapsed = nil
            }
            if update.duration == 0 { update.duration = current.duration }
            if update.artwork == nil { update.artwork = current.artwork }
            if let elapsed = update.elapsed {
                measurement = (update.timestamp, elapsed)
            } else {
                // A rate change can arrive with an old or missing timebase.
                // Advance from the last real report, never a speculative seek.
                update.elapsed = previous.playhead(at: now)
                update.timestamp = now
            }
            reported = update
            let position = current.playhead(at: now)
            let drift = abs(update.playhead(at: now) - position)
            if pending && (update.playing != current.playing || drift > 1) { return }
            if drift < 0.35 && current.playing == update.playing {
                // Don't let rounding in successive reports move the thumb backwards.
                update.elapsed = position
                update.timestamp = now
            }
        } else {
            measurement = update.elapsed.map { (update.timestamp, $0) }
            reported = update
            resumeRate = 1
        }
        pending = false
        if update.playing { resumeRate = update.rate }
        track = update
    }

    mutating func apply(_ command: PlaybackCommand, at now: Date = .now) -> Bool {
        guard var current = track else { return false }
        switch command {
        case .toggle:
            current.elapsed = current.playhead(at: now)
            current.rate = current.playing ? 0 : resumeRate
        case .seek(let seconds):
            guard seconds.isFinite, current.duration > 0 else { return false }
            current.elapsed = min(current.duration, max(0, seconds))
        case .previous, .next: return false
        }
        current.timestamp = now
        track = current
        pending = true
        return true
    }

    mutating func revert() {
        guard pending else { return }
        track = reported
        pending = false
    }
}

/// Pipe reads can split an artwork payload or contain multiple complete updates.
struct PlaybackBuffer {
    private var partial = Data()
    private var discarding = false
    private let limit: Int

    init(limit: Int = 16 * 1024 * 1024) {
        self.limit = limit
    }

    mutating func append(_ bytes: Data, receive: (Playback?) -> Void) {
        var remaining = bytes
        while !remaining.isEmpty {
            let end = remaining.firstIndex(of: 10) ?? remaining.endIndex
            let part = remaining[..<end]
            if partial.count + part.count > limit {
                partial = Data()
                discarding = true
            }
            if !discarding { partial.append(part) }
            guard end != remaining.endIndex else { return }
            // Each line is a complete snapshot. Clear stale state on bad
            // input, then resume at the next line without restarting the helper.
            if discarding || !partial.isEmpty {
                receive(discarding ? nil : try? Playback.decode(partial))
            }
            partial = Data()
            discarding = false
            remaining = remaining[(end + 1)...]
        }
    }
}
