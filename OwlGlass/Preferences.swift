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
    var commandTab: Bool { didSet { defaults.set(commandTab, forKey: "commandTab") } }
    var pinList: PinList {
        didSet {
            let paths = pinList.applications.map(\.url.path)
            if oldValue.applications.map(\.url.path) != paths { defaults.set(paths, forKey: "pins") }
        }
    }
    var favoriteFolders: [URL] {
        didSet { defaults.set(favoriteFolders.map(\.path), forKey: "favoriteFolders") }
    }

    init() {
        favoriteFolders = (defaults.stringArray(forKey: "favoriteFolders") ?? []).map {
            URL(filePath: $0, directoryHint: .isDirectory)
        }
        mode = DisplayMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .separate
        density = Density(rawValue: defaults.string(forKey: "density") ?? "") ?? .standard
        appearance = Appearance(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        titles = defaults.object(forKey: "titles") as? Bool ?? true
        clock = defaults.object(forKey: "clock") as? Bool ?? true
        thumbnails = defaults.bool(forKey: "thumbnails")
        snapEdges = defaults.object(forKey: "snapEdges") as? Bool ?? true
        smartGrouping = defaults.object(forKey: "smartGrouping") as? Bool ?? true
        minimizeButtons = defaults.object(forKey: "minimizeButtons") as? Bool ?? true
        numberShortcuts = defaults.object(forKey: "numberShortcuts") as? Bool ?? true
        commandTab = defaults.object(forKey: "commandTab") as? Bool ?? true
        pinList = PinList(
            applications: (defaults.stringArray(forKey: "pins") ?? []).map {
                ApplicationItem(url: URL(filePath: $0))
            })
    }
}
