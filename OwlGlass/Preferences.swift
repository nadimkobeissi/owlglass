// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Observation

@MainActor @Observable
final class Preferences {
    private let defaults = UserDefaults.standard

    var mode: DisplayMode { didSet { defaults.set(mode.rawValue, forKey: "mode") } }
    var density: Density { didSet { defaults.set(density.rawValue, forKey: "density") } }
    var appearance: Appearance { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    var titles: Bool { didSet { defaults.set(titles, forKey: "titles") } }
    var clock: Bool { didSet { defaults.set(clock, forKey: "clock") } }
    var thumbnails: Bool { didSet { defaults.set(thumbnails, forKey: "thumbnails") } }
    var snapEdges: Bool { didSet { defaults.set(snapEdges, forKey: "snapEdges") } }
    var smartGrouping: Bool { didSet { defaults.set(smartGrouping, forKey: "smartGrouping") } }
    var minimizeButtons: Bool { didSet { defaults.set(minimizeButtons, forKey: "minimizeButtons") } }
    var numberShortcuts: Bool { didSet { defaults.set(numberShortcuts, forKey: "numberShortcuts") } }
    var pinList: PinList {
        didSet {
            let paths = pinList.applications.map { $0.url.path }
            if oldValue.applications.map({ $0.url.path }) != paths { defaults.set(paths, forKey: "pins") }
        }
    }
    var pins: [ApplicationItem] { pinList.applications }
    var favoriteFolders: [URL] {
        didSet { defaults.set(favoriteFolders.map(\.path), forKey: "favoriteFolders") }
    }

    init() {
        let saved = UserDefaults.standard
        favoriteFolders = (saved.stringArray(forKey: "favoriteFolders") ?? []).map {
            URL(filePath: $0, directoryHint: .isDirectory)
        }
        mode = DisplayMode(rawValue: saved.string(forKey: "mode") ?? "") ?? .separate
        density = Density(rawValue: saved.string(forKey: "density") ?? "") ?? .standard
        appearance = Appearance(rawValue: saved.string(forKey: "appearance") ?? "") ?? .system
        titles = saved.object(forKey: "titles") as? Bool ?? true
        clock = saved.object(forKey: "clock") as? Bool ?? true
        thumbnails = saved.bool(forKey: "thumbnails")
        snapEdges = saved.object(forKey: "snapEdges") as? Bool ?? true
        smartGrouping = saved.object(forKey: "smartGrouping") as? Bool ?? true
        minimizeButtons = saved.object(forKey: "minimizeButtons") as? Bool ?? true
        numberShortcuts = saved.object(forKey: "numberShortcuts") as? Bool ?? true
        pinList = PinList(
            applications: (saved.stringArray(forKey: "pins") ?? []).map {
                ApplicationItem(url: URL(filePath: $0))
            })
    }

    func isPinned(_ url: URL) -> Bool { pinList.contains(.app(url)) }

    func togglePin(_ url: URL) {
        if isPinned(url) {
            pinList.remove(.app(url))
        } else {
            pinList.place(.app(ApplicationItem(url: url)), before: pinList.order.first?.id)
        }
    }

    func toggleWindow(_ id: UUID) {
        if pinList.contains(.window(id)) {
            pinList.remove(.window(id))
        } else {
            pinList.place(.window(id), before: pinList.order.first?.id)
        }
    }
}
