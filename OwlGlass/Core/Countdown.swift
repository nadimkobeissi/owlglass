// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A running timer owns a deadline, never a counter that needs a background tick.
struct Countdown: Equatable {
    enum Phase: Equatable {
        case timer(minutes: Int)
        case focus(round: Int)
        case rest(after: Int)

        var title: String {
            switch self {
            case .timer: "Timer"
            case .focus(let round): "Focus \(round)/4"
            case .rest(4): "Long break"
            case .rest: "Break"
            }
        }

        var minutes: Int {
            switch self {
            case .timer(let minutes): minutes
            case .focus: 25
            case .rest(4): 15
            case .rest: 5
            }
        }

        var next: Phase? {
            switch self {
            case .timer: nil
            case .focus(let round): .rest(after: round)
            case .rest(let round): .focus(round: round % 4 + 1)
            }
        }
    }

    enum State: Equatable {
        case running(until: Date)
        case paused(remaining: TimeInterval)
        case finished
    }

    let phase: Phase
    let duration: TimeInterval
    private(set) var state: State

    init(phase: Phase, now: Date) {
        self.phase = phase
        duration = TimeInterval(phase.minutes) * 60
        state = .running(until: now.addingTimeInterval(duration))
    }

    func remaining(at now: Date) -> TimeInterval {
        switch state {
        case .running(let end): max(0, min(duration, end.timeIntervalSince(now)))
        case .paused(let remaining): remaining
        case .finished: 0
        }
    }

    mutating func togglePause(at now: Date) {
        switch state {
        case .running:
            state = .paused(remaining: remaining(at: now))
        case .paused(let remaining):
            state = .running(until: now.addingTimeInterval(remaining))
        case .finished: break
        }
    }

    mutating func finishIfDue(at now: Date) -> Bool {
        guard case .running(let deadline) = state, now >= deadline else { return false }
        state = .finished
        return true
    }

    static func minutes(from input: String) -> Int? {
        let text = input.lowercased().trimmingCharacters(in: .whitespaces)
        guard let match = text.wholeMatch(of: /(?:([0-9]{1,2})\s*h\s*)?(?:([0-9]{1,4})\s*m?)?/) else { return nil }
        let minutes = (match.1.flatMap { Int($0) } ?? 0) * 60 + (match.2.flatMap { Int($0) } ?? 0)
        return (1...1440).contains(minutes) ? minutes : nil
    }
}
