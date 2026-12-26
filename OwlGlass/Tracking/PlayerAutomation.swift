// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import AppKit
import Carbon

/// Music and Spotify share the same playback properties in their scripting dictionaries.
/// Address only a running process and bound each request, even if a player is hung.
actor PlayerAutomation {
    private typealias Descriptor = NSAppleEventDescriptor

    func read(_ choice: PlayerChoice, pid: pid_t, prompt: Bool) throws -> Playback? {
        try Task.checkCancellation()
        let target = Descriptor(processIdentifier: pid)
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, prompt)
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        let state = try get("pPlS", from: target).enumCodeValue
        guard state == code("kPSP") || state == code("kPSp") else { return nil }
        let track = try property("pTrk")
        guard let title = try get("pnam", of: track, from: target).stringValue, !title.isEmpty else { return nil }
        let artist = try? get("pArt", of: track, from: target).stringValue
        let duration = (try? get("pDur", of: track, from: target).doubleValue) ?? 0
        let elapsed = (try? get("pPos", from: target).doubleValue) ?? 0
        let timestamp = Date()
        var artwork: Data?
        if choice == .music {
            let first = try object("cArt", form: OSType(formAbsolutePosition), value: Descriptor(int32: 1), of: track)
            artwork = try? get("pRaw", of: first, from: target).data
        }
        return Playback(
            source: choice.rawValue, bundleID: choice.bundleID, title: title, artist: artist ?? "",
            duration: choice == .spotify ? duration / 1000 : duration, elapsed: elapsed,
            timestamp: timestamp, rate: state == code("kPSP") ? 1 : 0, artwork: artwork)
    }

    func send(_ command: PlaybackCommand, player: PlayerChoice, pid: pid_t) throws {
        let target = Descriptor(processIdentifier: pid)
        let suite = player == .music ? "hook" : "spfy"
        switch command {
        case .next: try send(suite, "Next", to: target)
        case .previous: try send(suite, "Prev", to: target)
        case .toggle: try send(suite, "PlPs", to: target)
        case .seek(let seconds):
            try send("core", "setd", to: target, object: property("pPos"), value: Descriptor(double: seconds))
        }
    }

    private func code(_ string: String) -> OSType {
        string.utf8.reduce(0) { ($0 << 8) | OSType($1) }
    }

    private func property(_ name: String, of container: Descriptor = .null()) throws -> Descriptor {
        try object("prop", form: OSType(formPropertyID), value: Descriptor(typeCode: code(name)), of: container)
    }

    private func object(_ type: String, form: OSType, value: Descriptor, of container: Descriptor) throws -> Descriptor
    {
        let record = Descriptor.record()
        record.setDescriptor(Descriptor(typeCode: code(type)), forKeyword: AEKeyword(keyAEDesiredClass))
        record.setDescriptor(Descriptor(enumCode: form), forKeyword: AEKeyword(keyAEKeyForm))
        record.setDescriptor(value, forKeyword: AEKeyword(keyAEKeyData))
        record.setDescriptor(container, forKeyword: AEKeyword(keyAEContainer))
        guard let specifier = record.coerce(toDescriptorType: typeObjectSpecifier) else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(errAECoercionFail))
        }
        return specifier
    }

    private func get(_ name: String, of container: Descriptor = .null(), from target: Descriptor) throws -> Descriptor {
        try send("core", "getd", to: target, object: property(name, of: container))
    }

    @discardableResult
    private func send(
        _ suite: String, _ verb: String, to target: Descriptor, object: Descriptor? = nil, value: Descriptor? = nil
    ) throws -> Descriptor {
        try Task.checkCancellation()
        let event = Descriptor(
            eventClass: code(suite), eventID: code(verb), targetDescriptor: target,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID))
        if let object { event.setParam(object, forKeyword: keyDirectObject) }
        if let value { event.setParam(value, forKeyword: keyAEData) }
        let reply = try event.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1)
        if let error = reply.paramDescriptor(forKeyword: keyErrorNumber), error.int32Value != 0 {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(error.int32Value))
        }
        return reply.paramDescriptor(forKeyword: keyDirectObject) ?? .null()
    }
}
