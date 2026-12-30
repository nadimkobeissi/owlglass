// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import ApplicationServices
import Observation

extension NSWorkspace {
    @discardableResult
    func openPrivacySettings(_ pane: String) -> Bool {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")
        else { return false }
        return open(url)
    }
}

extension SpaceSnapshot {
    @concurrent static func current(visibleOnly: Bool = false, owners: Set<pid_t>) async -> SpaceSnapshot {
        var result = SpaceSnapshot()
        var options: CGWindowListOption = .excludeDesktopElements
        if visibleOnly { options.insert(.optionOnScreenOnly) }
        guard
            let rows = CGWindowListCopyWindowInfo(options, kCGNullWindowID)
                as? [[String: Any]]
        else { return result }
        for row in rows {
            guard let pid = row[kCGWindowOwnerPID as String] as? pid_t,
                owners.contains(pid),
                let layer = row[kCGWindowLayer as String] as? Int,
                layer == 0 || (visibleOnly && layer > 0),
                let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                let frame = CGRect(dictionaryRepresentation: bounds)
            else { continue }
            let onScreen = visibleOnly || row[kCGWindowIsOnscreen as String] as? Bool == true
            result.byApp[pid, default: []].append(Frame(rect: frame, onScreen: onScreen))
        }
        return result
    }
}

@Observable @MainActor
final class Desktop {
    private(set) var trusted = AXIsProcessTrusted()
    private(set) var entries: [Entry] = []
    // Keep the high-frequency AX frames out of the SwiftUI view graph.
    // Hover capture and snapping always consult the latest entries.
    private(set) var buttons: [Entry] = []
    private(set) var history = WindowHistory()
    private(set) var knownWindowIDs = Set<UUID>()
    private(set) var displays: [Display] = []
    private(set) var fullScreenDisplays = Set<Display.ID>()
    private(set) var apps: [RunningApp] = []
    private(set) var canCapture = false
    let desktopSession = DesktopSession()
    var showingDesktop: Bool { desktopSession.showing }

    @ObservationIgnored private var catalog = WindowCatalog()
    @ObservationIgnored private var space = SpaceSnapshot()
    @ObservationIgnored private(set) var area = WindowArea()
    @ObservationIgnored private var probes: [pid_t: WindowProbe] = [:]
    @ObservationIgnored private var reading: Set<pid_t> = []
    @ObservationIgnored private var pending: Set<pid_t> = []
    @ObservationIgnored private var changes: [pid_t: Set<CFHashCode>] = [:]
    @ObservationIgnored private var batch: Task<Void, Never>?
    @ObservationIgnored private var batchingTitles = false
    @ObservationIgnored private var scan: Task<Void, Never>?
    @ObservationIgnored private var publication: Task<Void, Never>?
    @ObservationIgnored private var listeners: [Task<Void, Never>] = []
    @ObservationIgnored private var trackMinimizeButtons = true
    @ObservationIgnored private var releaseCheck: Task<Void, Never>?
    @ObservationIgnored private var finalReads: Set<pid_t> = []
    @ObservationIgnored private var checks = PlacementChecks()
    @ObservationIgnored private var reconcile = false
    @ObservationIgnored private var workspaceChanged = false
    @ObservationIgnored private var tokens: [NotificationCenter.ObservationToken] = []
    @ObservationIgnored private var front: pid_t?
    @ObservationIgnored private var presentationObserver: NSKeyValueObservation?
    @ObservationIgnored private var presentationCheck: Task<Void, Never>?

    isolated deinit {
        for listener in listeners { listener.cancel() }
        batch?.cancel()
        scan?.cancel()
        publication?.cancel()
        releaseCheck?.cancel()
        presentationCheck?.cancel()
    }

    func start() {
        presentationObserver = NSApplication.shared.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            Task { @MainActor in self?.checkPresentation() }
        }
        let center = NSWorkspace.shared.notificationCenter
        tokens = [
            center.addObserver(for: NSWorkspace.DidActivateApplicationMessage.self) { [weak self] event in
                self?.schedule(event.application.processIdentifier)
            },
            center.addObserver(for: NSWorkspace.DidLaunchApplicationMessage.self) { [weak self] event in
                self?.schedule(event.application.processIdentifier)
            },
            center.addObserver(for: NSWorkspace.DidTerminateApplicationMessage.self) { [weak self] event in
                let pid = event.application.processIdentifier
                guard let self, apps.contains(where: { $0.id == pid }) else { return }
                remove(pid)
                workspaceChanged = true
                flushSoon()
            },
            center.addObserver(for: NSWorkspace.DidHideApplicationMessage.self) { [weak self] event in
                self?.schedule(event.application.processIdentifier)
            },
            center.addObserver(for: NSWorkspace.DidUnhideApplicationMessage.self) { [weak self] event in
                self?.desktopSession.didUnhide(event.application.processIdentifier)
                self?.schedule(event.application.processIdentifier)
            },
            center.addObserver(for: NSWorkspace.DidWakeMessage.self) { [weak self] _ in
                self?.schedule()
            },
            center.addObserver(for: NSWorkspace.ActiveSpaceDidChangeMessage.self) { [weak self] _ in
                await self?.spaceChanged()
            },
        ]
        if #available(macOS 27, *) {
            tokens.append(
                NotificationCenter.default.addObserver(
                    for: NSApplication.DidChangeScreenParametersMessage.self
                ) { [weak self] _ in self?.schedule() })
        } else {
            let screens = Task { [weak self] in
                for await _ in NotificationCenter.default.notifications(
                    named: NSApplication.didChangeScreenParametersNotification)
                {
                    self?.schedule()
                }
            }
            listeners.append(screens)
        }
        let events = Task { [weak self] in
            for await event in WindowChange.events.stream {
                self?.schedule(event)
            }
        }
        let reconciliation = Task { [weak self] in
            // Some apps omit AX events. Reconcile periodically, but while
            // waiting for access only check the permission between refreshes.
            var lastRefresh = ContinuousClock.now
            while let trusted = self?.trusted {
                try? await Task.sleep(for: .seconds(trusted ? 5 : 2), tolerance: .milliseconds(300))
                guard !Task.isCancelled else { return }
                if trusted || AXIsProcessTrusted() || ContinuousClock.now - lastRefresh >= .seconds(30) {
                    self?.schedule()
                    lastRefresh = .now
                }
            }
        }
        listeners += [events, reconciliation]
        // The controller needs displays synchronously to reserve the bars.
        // Coalesce the first AX reads with that reservation.
        readWorkspace()
        schedule()
    }

    func checkAfterDrag() {
        guard trusted, !area.bars.isEmpty else { return }
        releaseCheck?.cancel()
        releaseCheck = Task { [weak self] in
            // Let the other app commit its last drag or live resize.
            try? await Task.sleep(for: .milliseconds(55))
            await self?.checkPlacement(afterRelease: true)
            guard self?.checks.needsRetry == true, !Task.isCancelled else { return }
            try? await Task.sleep(for: .milliseconds(320))
            await self?.checkPlacement()
        }
    }

    /// Also catches background windows moved with Command and apps which
    /// omit AX move/resize events. Only read AX for affected processes.
    private func checkPlacement(afterRelease: Bool = false) async {
        guard trusted, !area.bars.isEmpty, !Task.isCancelled else { return }
        let visible = await SpaceSnapshot.current(visibleOnly: true, owners: Set(probes.keys))
        guard trusted, !Task.isCancelled else { return }
        let affected = checks.due(visible.overlaps(in: area), afterRelease: afterRelease)
        for pid in affected where probes[pid] != nil {
            // Replace stale visibility hints for the recheck, retaining
            // off-Space entries from the last complete WindowServer scan.
            let offSpace = space.byApp[pid]?.filter { !$0.onScreen } ?? []
            let updated = offSpace + (visible.byApp[pid] ?? [])
            if space.byApp[pid] != updated {
                space.byApp[pid] = updated
                queuePublication()
            }
            if afterRelease { finalReads.insert(pid) }
            changes[pid] = nil
            if reading.contains(pid) { pending.insert(pid) } else { read(pid) }
        }
    }

    private func spaceChanged() async {
        schedule()
        // Mission Control may send its notification before the transition ends.
        try? await Task.sleep(for: .milliseconds(450))
        schedule()
    }

    private func schedule(_ pid: pid_t? = nil) {
        workspaceChanged = true
        if let pid {
            schedule(WindowChange(pid: pid, changed: nil))
        } else {
            reconcile = true
            flushSoon()
        }
    }

    private func schedule(_ event: WindowChange) {
        let pid = event.pid
        if let changed = event.changed {
            // An outstanding full read always wins over a partial one.
            if !pending.contains(pid) || changes[pid] != nil { changes[pid, default: []].insert(changed) }
        } else {
            changes[pid] = nil
        }
        pending.insert(pid)
        flushSoon(titleOnly: event.titleOnly)
    }

    private func flushSoon(titleOnly: Bool = false) {
        // Some players update the window title every frame. Batch these at
        // 5 Hz, promoting the batch immediately on a move or focus change.
        if batch != nil {
            guard batchingTitles && !titleOnly else { return }
            batch?.cancel()
        }
        batchingTitles = titleOnly
        batch = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(titleOnly ? 200 : 32))
            guard let self, !Task.isCancelled else { return }
            batch = nil
            let all = reconcile
            let updateWorkspace = workspaceChanged
            reconcile = false
            workspaceChanged = false
            refresh(all: all, updateWorkspace: updateWorkspace)
        }
    }

    private func remove(_ pid: pid_t) {
        probes.removeValue(forKey: pid)
        reading.remove(pid)
        pending.remove(pid)
        changes[pid] = nil
        finalReads.remove(pid)
        desktopSession.terminated(pid)
        catalog.remove(pid)
    }

    private func readWorkspace() {
        let workspace = NSWorkspace.shared
        let previous = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
        let running = workspace.runningApplications.compactMap { app -> RunningApp? in
            let id = app.processIdentifier
            guard app.activationPolicy == .regular, id > 0, id != ProcessInfo.processInfo.processIdentifier,
                !app.isTerminated, let name = app.localizedName
            else { return nil }
            let url = app.bundleURL
            let hidden = app.isHidden
            if let last = previous[id], last.name == name, last.url == url, last.hidden == hidden { return last }
            return RunningApp(id: id, name: name, url: url, hidden: hidden)
        }
        if apps != running { apps = running }
        let foreground = workspace.frontmostApplication?.processIdentifier
        if let foreground, foreground != front { pending.insert(foreground) }
        front = foreground
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        let screens = NSScreen.screens.compactMap { screen -> Display? in
            guard let id = screen.cgDirectDisplayID else { return nil }
            return Display(id: id, frame: screen.frame, visible: screen.visibleFrame, primaryTop: primaryTop)
        }
        if displays != screens {
            displays = screens
            buttons = entries
        }
        checkPresentation()
    }

    private var isPresenting: Bool {
        let options = NSApplication.shared.currentSystemPresentationOptions
        return !options.isDisjoint(with: [.hideMenuBar, .autoHideMenuBar, .fullScreen])
    }

    // A borderless player can stay on the desktop. Only yield the display
    // it actually covers, even when Accessibility is unavailable.
    private func checkPresentation() {
        presentationCheck?.cancel()
        guard let pid = front, isPresenting else {
            if !fullScreenDisplays.isEmpty { fullScreenDisplays = [] }
            return
        }
        presentationCheck = Task { [weak self] in
            // The presentation options can change before the player finishes resizing.
            for delay in [Duration.zero, .milliseconds(450)] {
                do { try await Task.sleep(for: delay) } catch { return }
                let visible = await SpaceSnapshot.current(visibleOnly: true, owners: [pid])
                guard !Task.isCancelled, let self else { return }
                let covered = visible.fullScreenDisplays(for: pid, on: displays)
                if fullScreenDisplays != covered { fullScreenDisplays = covered }
                if !covered.isEmpty { return }
            }
        }
    }

    private func refresh(all: Bool, updateWorkspace: Bool) {
        if all {
            let permission = AXIsProcessTrusted()
            if permission != trusted {
                trusted = permission
                scan?.cancel()
                scan = nil
                space = SpaceSnapshot()
                releaseCheck?.cancel()
                finalReads.removeAll()
                checks = PlacementChecks()
                probes.removeAll()
                reading.removeAll()
                catalog = WindowCatalog()
            }
        }
        // A live resize can emit many events. Avoid synchronous Launch
        // Services queries for every running background process on each.
        if updateWorkspace { readWorkspace() }

        if trusted, !updateWorkspace, !all,
            pending.allSatisfy({ changes[$0] != nil && probes[$0] != nil })
        {
            for pid in pending.subtracting(reading) { read(pid) }
            return
        }
        let live = Set(apps.map(\.id))
        for pid in probes.keys where !live.contains(pid) { remove(pid) }
        guard trusted else {
            pending.removeAll()
            changes.removeAll()
            publish()
            return
        }
        for pid in live where probes[pid] == nil {
            probes[pid] = WindowProbe(pid: pid)
            pending.insert(pid)
        }
        if all {
            pending = live
            changes.removeAll(keepingCapacity: true)
        } else {
            pending.formIntersection(live)
            changes = changes.filter { live.contains($0.key) }
        }
        for pid in pending.subtracting(reading) { read(pid) }
        if all { publish() } else { queuePublication() }
        // WindowServer enumeration is relatively expensive. Read once per
        // burst even when several apps continuously change their titles.
        guard scan == nil else { return }
        scan = Task { [weak self] in
            if !all { try? await Task.sleep(for: .milliseconds(120)) }
            guard !Task.isCancelled, let self else { return }
            let uncertain = catalog.uncertainVisibility(in: entries)
            var snapshot = await SpaceSnapshot.current(owners: Set(probes.keys))
            guard !Task.isCancelled else { return }
            scan = nil
            snapshot.uncertainVisibility = uncertain
            guard space != snapshot else { return }
            space = snapshot
            queuePublication()
        }
    }

    private func read(_ pid: pid_t) {
        guard let probe = probes[pid] else { return }
        pending.remove(pid)
        reading.insert(pid)
        let afterRelease = finalReads.remove(pid) != nil
        let changed = changes.removeValue(forKey: pid)
        Task { [weak self] in
            guard let self, probes[pid] === probe, let app = apps.first(where: { $0.id == pid }) else { return }
            var area = self.area
            area.preservesFullScreenFrames = pid == front && isPresenting
            let result = await probe.read(
                area: area, owner: app, space: space, afterRelease: afterRelease,
                changed: changed, trackMinimizeButtons: trackMinimizeButtons)
            guard probes[pid] === probe else { return }
            reading.remove(pid)
            if catalog.update(result, for: pid) { queuePublication() }
            if pending.contains(pid) { flushSoon() }
        }
    }

    private func queuePublication() {
        guard publication == nil else { return }
        publication = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(16))
            self?.publication = nil
            self?.publish()
        }
    }

    private func publish() {
        let known = catalog.knownWindowIDs
        let changed = knownWindowIDs != known
        if changed { knownWindowIDs = known }
        let list = catalog.entries(apps: apps, front: front, trusted: trusted, space: space)
        let updated = list != entries
        if changed || updated {
            var next = history
            next.update(list, known: known)
            if next != history { history = next }
        }
        guard updated else { return }
        entries = list
        if !list.elementsEqual(buttons, by: { $0.sameButton(as: $1, displays: displays) }) { buttons = list }
    }

    func reserve(_ barFrames: [CGRect], trackMinimizeButtons: Bool) {
        let next = WindowArea(displays: displays, barFrames: barFrames)
        guard next != area || self.trackMinimizeButtons != trackMinimizeButtons else { return }
        area = next
        self.trackMinimizeButtons = trackMinimizeButtons
        checks = PlacementChecks()
        if trusted { schedule() }
    }

    func reorder(_ items: [Entry]) {
        catalog.reorder(items.map(\.id))
        publish()
    }

    func movedWindow(_ candidates: [DragCandidate], to point: CGPoint) async -> DragCandidate? {
        guard !Task.isCancelled, candidates.contains(where: { $0.hasTravelled(to: point) }) else { return nil }
        let visible = await SpaceSnapshot.current(visibleOnly: true, owners: Set(candidates.map(\.owner)))
        // A process can own multiple overlapping windows of exactly the
        // same size. Verify the moved window's AX identity before snapping.
        for candidate in candidates {
            guard !Task.isCancelled, trusted else { return nil }
            guard
                visible.byApp[candidate.owner]?.contains(where: {
                    candidate.follows($0.rect, pointer: point, area: area)
                }) == true, let actual = await probes[candidate.owner]?.currentFrame(of: candidate.id),
                candidate.follows(actual, pointer: point, area: area)
            else { continue }
            return candidate
        }
        return nil
    }

    func snap(_ position: SnapPosition, owner: pid_t? = nil, window: UUID? = nil, display: Display.ID? = nil) {
        guard trusted else {
            requestAccessibility()
            return
        }
        guard let pid = owner ?? NSWorkspace.shared.frontmostApplication?.processIdentifier,
            let probe = probes[pid]
        else {
            NSSound.beep()
            return
        }
        Task {
            let success = await probe.snap(position, in: area, display: display, window: window)
            if !success && window == nil { NSSound.beep() }
            schedule(WindowChange(pid: pid, changed: nil))
        }
    }

    func move(_ entry: Entry, to display: Display.ID) {
        let pid = entry.app.id
        guard let window = entry.window, let probe = probes[pid], trusted else { return }
        Task {
            let moved = await probe.move(window.id, to: display, in: area)
            if moved { select(entry, toggle: false) } else { NSSound.beep() }
            schedule(pid)
        }
    }

    func toggleDesktop() {
        guard trusted || showingDesktop else {
            requestAccessibility()
            return
        }
        desktopSession.toggle(entries)
        schedule()
    }

    func promptForPlacementIfNeeded() {
        let defaults = UserDefaults.standard
        let key = "didRequestWindowPlacement"
        guard !trusted, !defaults.bool(forKey: key) else { return }
        defaults.set(true, forKey: key)
        promptForAccessibility()
    }

    private func promptForAccessibility() {
        // The SDK declares kAXTrustedCheckOptionPrompt as a mutable global.
        let options = ["AXTrustedCheckOptionPrompt": true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func requestAccessibility() {
        promptForAccessibility()
        NSWorkspace.shared.openPrivacySettings("Accessibility")
    }

    func checkCaptureAccess() {
        canCapture = CGPreflightScreenCaptureAccess()
    }

    func requestCapture() {
        if !CGRequestScreenCaptureAccess() { NSWorkspace.shared.openPrivacySettings("ScreenCapture") }
        checkCaptureAccess()
    }

    func select(_ entry: Entry, toggle: Bool = true) {
        let current = entries.first { $0.id == entry.id } ?? entry
        let minimize =
            toggle && current.active && NSWorkspace.shared.frontmostApplication?.processIdentifier == current.app.id
        if current.window != nil {
            perform(minimize ? .minimize : .raise, entry: current)
        } else if let app = NSRunningApplication(processIdentifier: current.app.id) {
            if minimize {
                app.hide()
            } else {
                if app.isHidden { app.unhide() }
                if NSApp.isActive { NSApp.yieldActivation(to: app) }
                if !app.activate(), let url = current.app.url { launch(url) }
            }
        }
    }

    func perform(_ command: WindowCommand, entry: Entry) {
        let pid = entry.app.id
        guard let id = entry.window?.id, let probe = probes[pid],
            let app = NSRunningApplication(processIdentifier: pid)
        else { return }
        let changesVisibility = command == .minimize || (command == .raise && entry.subdued)
        if changesVisibility { catalog.beginVisibilityChange(id) }
        if command == .raise, NSApp.isActive { NSApp.yieldActivation(to: app) }
        Task {
            let success = await probe.perform(command, on: id)
            if command == .raise {
                if app.isHidden { app.unhide() }
                app.activate()
            }
            if !success { NSSound.beep() }
            schedule(pid)
            try? await Task.sleep(for: .milliseconds(320))
            if changesVisibility { catalog.endVisibilityChange(id) }
            schedule(pid)
        }
    }

    func launch(_ url: URL) {
        Task {
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            } catch {
                NSApp.presentError(error)
            }
        }
    }
}
