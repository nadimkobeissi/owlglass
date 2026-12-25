// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Carbon.HIToolbox
import Observation

private let owlGlassSignature: OSType = 0x4F57_4C47  // OWLG

private func receiveHotKey(_: EventHandlerCallRef?, _ event: EventRef?, _: UnsafeMutableRawPointer?) -> OSStatus {
    guard let event else { return OSStatus(eventNotHandledErr) }
    var key = EventHotKeyID()
    let status = GetEventParameter(
        event, EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID), nil,
        MemoryLayout<EventHotKeyID>.size, nil, &key)
    guard status == noErr, key.signature == owlGlassSignature else { return OSStatus(eventNotHandledErr) }
    let id = Int(key.id)
    Task { @MainActor in GlobalShortcuts.current?.invoke(id) }
    return noErr
}

/// Register only the assigned combinations with the system. The recorder
/// listens for keys locally, and only while a recording button is active.
@Observable @MainActor
final class GlobalShortcuts {
    fileprivate static weak var current: GlobalShortcuts?
    nonisolated static let minimizeID = 12
    private(set) var keys: SnapShortcuts
    private(set) var recording: SnapCommand?
    private(set) var message: String?
    @ObservationIgnored var invoke: (Int) -> Void = { _ in }
    @ObservationIgnored private var installed: EventHandlerRef?
    @ObservationIgnored private var registrations: [EventHotKeyRef] = []
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var slots = 0
    @ObservationIgnored private var numbers = false
    @ObservationIgnored private var trusted = false
    @ObservationIgnored private var minimize = false

    init() {
        keys = SnapShortcuts.load(from: .standard)
    }

    func start() {
        Self.current = self
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), receiveHotKey, 1, &type, nil, &installed)
        if status != noErr { message = "Couldn’t install the global shortcut handler." }
    }

    func stop() {
        stopRecording()
        unregister()
        if let installed { RemoveEventHandler(installed) }
        installed = nil
        Self.current = nil
    }

    func configure(slots: Int, numbers: Bool, trusted: Bool, minimize: Bool) {
        let count = min(slots, Shortcut.digits.count)
        guard self.slots != count || self.numbers != numbers || self.trusted != trusted || self.minimize != minimize
        else { return }
        self.minimize = minimize
        self.slots = count
        self.numbers = numbers
        self.trusted = trusted
        refresh()
    }

    func record(_ command: SnapCommand) {
        if recording == command {
            cancel()
            return
        }
        stopRecording()
        unregister()
        recording = command
        message = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.accept(event) }
            return nil
        }
    }

    func cancel() {
        guard recording != nil else { return }
        stopRecording()
        refresh()
    }

    func clear(_ command: SnapCommand) {
        stopRecording()
        keys[command] = nil
        save()
    }

    func reset() {
        stopRecording()
        keys = SnapShortcuts()
        save()
    }

    private func accept(_ event: NSEvent) {
        guard let command = recording, !event.isARepeat else { return }
        let code = Int(event.keyCode)
        if code == kVK_Escape {
            cancel()
            return
        }
        if code == kVK_Delete || code == kVK_ForwardDelete {
            clear(command)
            return
        }
        guard
            let key = Shortcut.recorded(code: code, flags: event.modifierFlags, text: event.charactersIgnoringModifiers)
        else {
            message = "Include Control, Option, or Command."
            return
        }
        if let conflict = keys.conflict(for: key, command: command, numbers: numbers) {
            message = conflict
            return
        }
        // Check for system conflicts before discarding the user's old key.
        guard register(key, id: command.rawValue) else {
            message = "\(key.description) is unavailable. Try another combination."
            return
        }
        stopRecording()
        keys[command] = key
        save()
    }

    private func save() {
        keys.save(to: .standard)
        refresh()
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
    }

    private func register(_ key: Shortcut, id: Int) -> Bool {
        var handle: EventHotKeyRef?
        let hotKey = EventHotKeyID(signature: owlGlassSignature, id: UInt32(id))
        let status = RegisterEventHotKey(
            key.code, key.mask, hotKey, GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &handle)
        guard status == noErr, let handle else { return false }
        registrations.append(handle)
        return true
    }

    private func unregister() {
        for handle in registrations { UnregisterEventHotKey(handle) }
        registrations.removeAll()
    }

    private func refresh() {
        guard recording == nil, installed != nil else { return }
        unregister()
        var conflicts: [String] = []
        if trusted {
            if minimize && !register(.minimize, id: Self.minimizeID) { conflicts.append("⌘M") }
            for command in SnapCommand.allCases {
                if let key = keys[command], !register(key, id: command.rawValue) { conflicts.append(key.description) }
            }
        }
        if numbers {
            for index in 0..<slots {
                let key = Shortcut.number(index)
                if !register(key, id: index + 1) { conflicts.append(key.description) }
            }
        }
        message = conflicts.isEmpty ? nil : "Unavailable shortcuts — " + conflicts.joined(separator: ", ")
    }
}
