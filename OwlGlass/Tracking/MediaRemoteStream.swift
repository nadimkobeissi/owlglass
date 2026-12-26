// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A single, bidirectional connection while the dashboard is visible.
/// Nothing in the application or its Dock helper links against MediaRemote.
@MainActor
final class MediaRemoteStream {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    func start(bundle: Bundle = .main) throws -> AsyncStream<Data> {
        guard let script = bundle.url(forResource: "run", withExtension: "pl"),
            let framework = bundle.privateFrameworksURL?.appending(
                path: "MediaRemoteAdapter.framework/MediaRemoteAdapter")
        else { throw CocoaError(.fileNoSuchFile) }
        process.executableURL = URL(filePath: "/usr/bin/perl")
        process.arguments = [script.path, framework.path, "loop"]
        process.environment = ["PATH": "/usr/bin:/bin"]
        process.standardOutput = output
        process.standardInput = input
        process.standardError = FileHandle.nullDevice
        // A player can disappear between a click and the write. Keep SIGPIPE local to this pipe.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        output.fileHandleForReading.readabilityHandler = { handle in
            let bytes = handle.availableData
            if bytes.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
            } else {
                continuation.yield(bytes)
            }
        }
        do {
            try process.run()
        } catch {
            stop()
            throw error
        }
        return stream
    }

    @concurrent static func read(
        _ stream: AsyncStream<Data>, receive: @MainActor @Sendable (Playback?) -> Void
    ) async throws {
        var buffer = PlaybackBuffer()
        for await bytes in stream {
            var received = false
            var latest: Playback?
            buffer.append(bytes) {
                received = true
                latest = $0
            }
            if received {
                try Task.checkCancellation()
                await receive(latest)
            }
        }
    }

    func send(_ command: PlaybackCommand) throws {
        try input.fileHandleForWriting.write(contentsOf: Data((command.message + "\n").utf8))
    }

    func requestSnapshot() throws {
        try input.fileHandleForWriting.write(contentsOf: Data("refresh\n".utf8))
    }

    func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
}
