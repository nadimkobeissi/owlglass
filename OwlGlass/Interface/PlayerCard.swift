// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import ImageIO
import SwiftUI

struct PlayerCard: View {
    @Binding var choice: PlayerChoice
    @State private var player = NowPlaying()
    @State private var artwork: CGImage?
    private let distributed = DistributedNotificationCenter.default()
    private let workspace = NSWorkspace.shared.notificationCenter

    var body: some View {
        VStack(spacing: 0) {
            if let track = player.track {
                HStack(spacing: 14) {
                    cover
                    VStack(spacing: 3) {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.title).font(.system(size: 15, weight: .semibold)).help(track.title)
                                Text(player.issue ?? (track.artist.isEmpty ? track.source : track.artist))
                                    .foregroundStyle(Color.dashboardSecondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            sourceMenu
                        }
                        Transport(track: track, send: player.send)
                            .id(track.title)
                    }
                }
                .padding(12)
                .background(alignment: .leading) {
                    if let artwork {
                        Image(decorative: artwork, scale: 1)
                            .resizable().scaledToFill().blur(radius: 36, opaque: true)
                            .opacity(0.28)
                            .mask(
                                LinearGradient(
                                    colors: [.white, .white.opacity(0.15)], startPoint: .leading, endPoint: .trailing))
                    }
                }
            } else {
                HStack(spacing: 10) {
                    sourceMenu
                    Text(player.issue ?? (choice == .automatic ? "Nothing playing" : "\(choice.rawValue) is idle"))
                        .foregroundStyle(Color.dashboardSecondary).frame(maxWidth: .infinity, alignment: .leading)
                    if choice == .automatic {
                        PlaybackButtons(playing: false, send: player.send)
                    } else if let id = choice.bundleID,
                        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
                    {
                        Button("Open \(choice.rawValue)") { NSWorkspace.shared.open(url) }
                    }
                }
                .padding(.horizontal, 12).frame(height: 52)
            }
        }
        .lineLimit(1)
        .background(.primary.opacity(0.075))
        .clipShape(.rect(cornerRadius: 18))
        .task(id: player.track?.artwork) {
            guard let data = player.track?.artwork else {
                artwork = nil
                return
            }
            let image = await Self.thumbnail(data)
            if !Task.isCancelled { artwork = image }
        }
        .onChange(of: choice, initial: true) { _, value in player.start(value) }
        .onDisappear { player.stop() }
        .onReceive(distributed.publisher(for: .init("com.apple.Music.playerInfo"))) { _ in player.refreshPlayers() }
        .onReceive(distributed.publisher(for: .init("com.spotify.client.PlaybackStateChanged"))) { _ in
            player.refreshPlayers()
        }
        .onReceive(workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { event in
            if let id = (event.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
                .bundleIdentifier,
                id == player.track?.bundleID
            {
                player.start(choice)
            }
        }
    }

    private var sourceMenu: some View {
        Menu {
            Picker("Player", selection: $choice) {
                ForEach(PlayerChoice.allCases.filter { $0 != .off }, id: \.self) { Text($0.rawValue) }
            }
        } label: {
            Image(systemName: "airplayaudio").frame(width: 24, height: 24)
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Choose media player")
        .help(player.track?.source ?? "Choose media player")
    }

    private var cover: some View {
        ZStack {
            if let artwork {
                Image(decorative: artwork, scale: 2).resizable().scaledToFill()
            } else {
                LinearGradient(
                    colors: [.indigo.opacity(0.65), .purple.opacity(0.35)], startPoint: .topLeading,
                    endPoint: .bottomTrailing)
                Image(systemName: "music.note").font(.largeTitle).foregroundStyle(.white)
            }
        }
        .frame(width: 92, height: 92).clipShape(.rect(cornerRadius: 13))
        .accessibilityHidden(true)
    }

    @concurrent private static func thumbnail(_ data: Data) async -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: 220,
            ] as CFDictionary)
    }
}

private struct PlaybackButtons: View {
    @Environment(\.colorScheme) private var scheme
    let playing: Bool
    let send: (PlaybackCommand) -> Void

    var body: some View {
        HStack(spacing: 13) {
            button("Previous", "backward.end.fill", command: .previous)
            button(playing ? "Pause" : "Play", playing ? "pause.fill" : "play.fill", command: .toggle)
                .foregroundStyle(scheme == .dark ? .black : .white)
                .background(scheme == .dark ? Color.white : .black, in: Circle())
            button("Next", "forward.end.fill", command: .next)
        }
    }

    private func button(_ title: String, _ symbol: String, command: PlaybackCommand) -> some View {
        Button {
            send(command)
        } label: {
            Image(systemName: symbol).frame(width: 32, height: 32).contentShape(Rectangle())
        }
        .accessibilityLabel(title).help(title)
    }
}

private struct Transport: View {
    let track: Playback
    let send: (PlaybackCommand) -> Void
    @State private var scrub: TimeInterval?

    var body: some View {
        if track.duration <= 0 {
            PlaybackButtons(playing: track.playing, send: send)
        } else if track.playing {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                progress(at: context.date)
            }
        } else {
            progress(at: .now)
        }
    }

    private func progress(at date: Date) -> some View {
        let position = scrub ?? track.position(at: date)
        return VStack(spacing: 0) {
            Slider(
                value: Binding(get: { position }, set: { scrub = $0 }),
                in: 0...track.duration,
                onEditingChanged: { editing in
                    if !editing, let scrub {
                        send(.seek(scrub))
                        self.scrub = nil
                    }
                }
            )
            .controlSize(.mini).tint(.orange).accessibilityLabel("Playback position")
            PlaybackButtons(playing: track.playing, send: send)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) { time(position) }
                .overlay(alignment: .trailing) { time(track.duration) }
        }
    }

    private func time(_ seconds: TimeInterval) -> some View {
        Text(Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond)))
            .font(.caption.monospacedDigit()).foregroundStyle(Color.dashboardSecondary)
    }
}
