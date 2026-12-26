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
    let source: String
    let bundleID: String?
    let title: String
    let artist: String
    let duration: TimeInterval
    let elapsed: TimeInterval
    let timestamp: Date
    let rate: Double
    let artwork: Data?
    var playing: Bool { rate != 0 }

    init(
        source: String, bundleID: String?, title: String, artist: String, duration: TimeInterval,
        elapsed: TimeInterval, timestamp: Date, rate: Double, artwork: Data?
    ) {
        self.source = source
        self.bundleID = bundleID
        self.title = title
        self.artist = artist
        // A live stream may report an indefinite length. Keep values outside
        // the microsecond timebase out of the slider and Duration formatter.
        let limit = Double(Int64.max) / 1e6
        self.duration = (0...limit).contains(duration) ? duration : 0
        self.elapsed = (0...limit).contains(elapsed) ? elapsed : 0
        self.timestamp = timestamp
        self.rate = rate.isFinite ? rate : 0
        self.artwork = artwork
    }

    func position(at date: Date) -> TimeInterval {
        max(0, min(duration, elapsed + max(0, date.timeIntervalSince(timestamp)) * rate))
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
            elapsed: (item.elapsedTimeMicros ?? 0) / 1e6,
            timestamp: item.timestampEpochMicros.map { Date(timeIntervalSince1970: $0 / 1e6) } ?? now,
            rate: item.isPlaying ? (item.playbackRate ?? 1) : 0,
            artwork: item.artworkDataBase64.flatMap { Data(base64Encoded: $0) })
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
