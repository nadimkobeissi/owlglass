// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

@Observable @MainActor
final class DashboardTimer {
    private(set) var countdown: Countdown?
    @ObservationIgnored private var alarm: Task<Void, Never>?

    isolated deinit { alarm?.cancel() }

    func start(_ phase: Countdown.Phase) {
        countdown = Countdown(phase: phase, now: .now)
        schedule()
    }

    func stop() {
        countdown = nil
        schedule()
    }

    func togglePause() {
        if !finishIfDue() { countdown?.togglePause(at: .now) }
        schedule()
    }

    private func schedule() {
        alarm?.cancel()
        alarm = nil
        guard case .running(let end) = countdown?.state else { return }
        // A continuous clock includes time asleep. No background tick is needed.
        alarm = Task { [weak self] in
            do {
                try await Task.sleep(
                    for: .seconds(max(0, end.timeIntervalSinceNow)), tolerance: .milliseconds(100), clock: .continuous)
            } catch { return }
            guard !Task.isCancelled, let self else { return }
            if !finishIfDue() { schedule() }
        }
    }

    @discardableResult
    func finishIfDue() -> Bool {
        guard countdown?.finishIfDue(at: .now) == true else { return false }
        alarm?.cancel()
        alarm = nil
        NSSound(named: "Glass")?.play()
        return true
    }
}

struct TimerCard: View {
    let timer: DashboardTimer
    @State private var input = ""
    @State private var invalid = false

    var body: some View {
        Group {
            if let countdown = timer.countdown {
                HStack(spacing: 8) {
                    Image(systemName: countdown.state == .finished ? "bell.fill" : "timer")
                        .foregroundStyle(Color.dashboardAccent)
                    Text(countdown.phase.title).fontWeight(.medium)
                    Spacer(minLength: 0)
                    switch countdown.state {
                    case .finished:
                        if let next = countdown.phase.next {
                            action("\(next.title) · \(next.minutes)m", highlighted: true) { timer.start(next) }
                        } else {
                            action("Repeat") { timer.start(countdown.phase) }
                        }
                    case .running(let end):
                        Text(timerInterval: end.addingTimeInterval(-countdown.duration)...end, countsDown: true)
                            .monospacedDigit().font(.headline).fixedSize()
                        playback("Pause", image: "pause.fill", action: timer.togglePause)
                    case .paused(let remaining):
                        Text(Duration.seconds(remaining.rounded(.up)).formatted(.time(pattern: .minuteSecond)))
                            .monospacedDigit().font(.headline)
                        playback("Resume", image: "play.fill", action: timer.togglePause)
                    }
                    playback(countdown.state == .finished ? "Dismiss" : "Cancel", image: "xmark", action: timer.stop)
                }
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "timer").foregroundStyle(invalid ? .red : Color.dashboardSecondary)
                    DashboardInput(prompt: "Timer: 1h 30m", text: $input, submit: submit)
                        .accessibilityLabel("Timer duration")
                        .onChange(of: input) { invalid = false }
                        .help("Enter minutes or a duration like 1h 30m, up to 24 hours")
                    if input.isEmpty {
                        action("5 min") { timer.start(.timer(minutes: 5)) }
                        action("15 min") { timer.start(.timer(minutes: 15)) }
                        action("Focus 25", image: "target", highlighted: true) { timer.start(.focus(round: 1)) }
                    } else {
                        if invalid { Text("Try 25m").foregroundStyle(Color.dashboardSecondary) }
                        action("Start", highlighted: true, perform: submit)
                    }
                }
            }
        }
        .lineLimit(1).minimumScaleFactor(0.84)
        .padding(.horizontal, 12).frame(height: 52)
        .background(.primary.opacity(0.075), in: .rect(cornerRadius: 16))
    }

    private func submit() {
        guard let minutes = Countdown.minutes(from: input) else {
            invalid = true
            return
        }
        input = ""
        timer.start(.timer(minutes: minutes))
    }

    private func playback(_ title: String, image: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: image).frame(width: 32, height: 32)
                .background(.primary.opacity(0.11), in: Circle()).contentShape(Circle())
        }
        .accessibilityLabel(title).help(title)
    }

    private func action(
        _ title: String, image: String? = nil, highlighted: Bool = false, perform: @escaping () -> Void
    ) -> some View {
        Button(action: perform) {
            HStack(spacing: 5) {
                if let image { Image(systemName: image) }
                Text(title)
            }
            .fontWeight(.semibold)
            .padding(.horizontal, highlighted ? 14 : 11).frame(height: 34)
            .foregroundStyle(highlighted ? Color.black : Color.primary)
            .background(highlighted ? Color.dashboardAccent : .primary.opacity(0.12), in: .rect(cornerRadius: 13))
        }
    }
}
