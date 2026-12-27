// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

struct SystemActivityCard: View {
    let active: Bool
    @State private var visible = false
    @State private var activity = SystemActivity()

    var body: some View {
        ActivityReadings(activity: activity)
            .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
            .task(id: active && visible, priority: .utility) {
                guard active && visible else { return }
                await SystemActivity.monitor { reading in
                    if !Task.isCancelled { activity = reading }
                }
            }
    }
}

private struct ActivityReadings: View {
    let activity: SystemActivity
    @Environment(\.colorScheme) private var scheme

    private var cpuColor: Color {
        scheme == .dark ? Color(red: 0.7, green: 0.65, blue: 1) : .indigo
    }

    private var memoryGauge: (label: String?, color: Color, segments: Int) {
        switch activity.pressure {
        case .normal: ("Normal", scheme == .dark ? .mint : Color(red: 0, green: 0.48, blue: 0.39), 1)
        case .warning: ("Warning", scheme == .dark ? .orange : Color(red: 0.72, green: 0.37, blue: 0), 2)
        case .critical: ("Critical", scheme == .dark ? .red : Color(red: 0.8, green: 0.12, blue: 0.17), 3)
        case nil: (nil, .secondary, 0)
        }
    }

    var body: some View {
        let memory = memoryGauge
        HStack(spacing: 18) {
            let percent = activity.cpuPercent.map { $0.formatted(.percent) }
            metric("CPU usage", value: percent, symbol: "cpu", tint: cpuColor) {
                Circle().stroke(cpuColor.opacity(0.18), lineWidth: 4)
                if let usage = activity.cpuPercent, usage > 0 {
                    Circle().trim(from: 0, to: CGFloat(usage) / 100)
                        .stroke(cpuColor.gradient, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .help("CPU usage across all cores")
            Divider().frame(height: 34)
            metric("Memory pressure", value: memory.label, symbol: "memorychip", tint: memory.color) {
                ForEach(0..<3) { index in
                    Circle().trim(from: 0.03, to: 1.0 / 3 - 0.03)
                        .stroke(memory.color.gradient, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .opacity(index < memory.segments ? 1 : 0.18)
                        .rotationEffect(.degrees(90 + 120 * Double(index)))
                }
            }
            .help("Memory pressure reported by macOS")
        }
        .padding(.horizontal, 18)
        .frame(height: 68)
        .background(
            LinearGradient(
                colors: [cpuColor.opacity(0.10), .clear, memory.color.opacity(0.08)],
                startPoint: .leading, endPoint: .trailing),
            in: .rect(cornerRadius: 16)
        )
        .background(.primary.opacity(0.065), in: .rect(cornerRadius: 16))
    }

    private func metric(
        _ title: String, value: String?, symbol: String, tint: Color, @ViewBuilder gauge: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                gauge()
                Image(systemName: symbol).font(.system(size: 17, weight: .medium)).foregroundStyle(tint)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium)).foregroundStyle(Color.dashboardSecondary)
                Text(value ?? "—").font(.system(size: 19, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            .lineLimit(1).minimumScaleFactor(0.82)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value ?? "Unavailable")
    }
}
