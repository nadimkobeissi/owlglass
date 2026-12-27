// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

struct SystemActivity: Equatable, Sendable {
    // The kernel reports the same flags as DispatchSource.MemoryPressureEvent.
    enum Pressure: UInt32 {
        case normal = 1
        case warning = 2
        case critical = 4

        static func read() -> Self? {
            var level: UInt32 = 0
            var size = MemoryLayout.size(ofValue: level)
            guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0,
                size == MemoryLayout.size(ofValue: level)
            else { return nil }
            return Self(rawValue: level)
        }
    }

    var cpuPercent: Int?
    var pressure: Pressure?

    // The card owns the task. Each appearance starts with fresh counters, so
    // time spent with the dashboard closed never contributes to the reading.
    @concurrent static func monitor(_ display: @MainActor @Sendable (Self) -> Void) async {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var previous: CPUTicks?
        var last: Self?
        while !Task.isCancelled {
            let ticks = CPUTicks.read(host)
            let percent = previous.flatMap { ticks?.usage(since: $0) }
            let activity = Self(cpuPercent: percent, pressure: Pressure.read())
            if activity != last { await display(activity) }

            // Get the first percentage promptly, then coalesce both reads on
            // one relaxed wakeup, less often in Low Power Mode.
            let interval: Duration = ProcessInfo.processInfo.isLowPowerModeEnabled ? .seconds(4) : .seconds(2)
            let first = last == nil
            previous = ticks
            last = activity
            do {
                try await Task.sleep(
                    for: first ? .milliseconds(400) : interval,
                    tolerance: first ? .milliseconds(50) : .milliseconds(300))
            } catch { return }
        }
    }
}

struct CPUTicks {
    let user, system, idle, nice: UInt32

    func usage(since previous: Self) -> Int? {
        // Each 32-bit counter can wrap independently.
        let busy = UInt64(user &- previous.user) + UInt64(system &- previous.system) + UInt64(nice &- previous.nice)
        let total = busy + UInt64(idle &- previous.idle)
        guard total > 0 else { return nil }
        return Int((busy * 100 + total / 2) / total)
    }

    static func read(_ host: host_t) -> Self? {
        var info = host_cpu_load_info_data_t()
        let capacity = MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, count == capacity else { return nil }
        let (user, system, idle, nice) = info.cpu_ticks
        return Self(user: user, system: system, idle: idle, nice: nice)
    }
}
