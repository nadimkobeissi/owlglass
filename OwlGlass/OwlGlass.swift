// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import ServiceManagement
import SwiftUI

@main @MainActor
final class OwlGlassApp: NSObject, NSApplicationDelegate {
    private let controller = OwlGlassController()
    private var statusItem: NSStatusItem?

    static func main() {
        if CommandLine.arguments.dropFirst().first == "--dock-session" {
            exit(DockSession.runChild())
        }
        let application = NSApplication.shared
        if let previous = NSRunningApplication.runningApplications(withBundleIdentifier: LegacyInstallation.bundleID)
            .first(where: { !$0.isTerminated })
        {
            let alert = NSAlert()
            alert.messageText = "Quit \(previous.localizedName ?? "the previous taskbar") before starting OwlGlass."
            alert.informativeText = "Open OwlGlass again after the old taskbar closes so it can restore the Dock first."
            alert.runModal()
            return
        }
        application.setActivationPolicy(.accessory)
        guard Desktop.hasWindowAccess else {
            explainWindowAccess()
            return
        }
        // The controller reads saved pins and shortcuts during initialization.
        LegacyInstallation.migratePreferences(into: .standard)
        let delegate = OwlGlassApp()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    private static func explainWindowAccess() {
        let alert = NSAlert()
        alert.messageText = "OwlGlass needs access to all apps"
        let instructions: String
        if #available(macOS 27.3, *) {
            instructions = """
                In Privacy & Security › System & App Protection Override, select OwlGlass or add it with +. \
                Choose Override System Protections, allow access to all apps, then reopen OwlGlass.
                """
        } else {
            instructions = """
                In Privacy & Security › Accessibility, turn on OwlGlass, then reopen it. \
                If it’s missing, use the + button to add it.
                """
        }
        alert.informativeText = "OwlGlass uses this access to track, switch and resize windows.\n\n" + instructions
        alert.addButton(withTitle: "Open System Settings…")
        alert.addButton(withTitle: "Quit").keyEquivalent = "\u{1b}"
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.openPrivacySettings("Accessibility")
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let mark = ImageRenderer(content: OwlGlassIcon(size: 19, use: .status))
        mark.scale = 3
        let icon = mark.nsImage
        icon?.isTemplate = true
        item.button?.image = icon
        item.button?.toolTip = "OwlGlass"
        item.button?.setAccessibilityLabel("OwlGlass")
        item.menu = NSHostingMenu(rootView: BarMenu(app: controller))
        statusItem = item
        controller.start()
        if CommandLine.arguments.contains("--search-settings") { controller.showSettings(.search) }
        if CommandLine.arguments.contains("--restore-login-item") { restoreLoginItem() }
    }

    /// Registration belongs to the new signed bundle. Leave user approval to System Settings.
    private func restoreLoginItem() {
        let service = SMAppService.mainApp
        let status = service.status
        guard status == .notRegistered || status == .notFound else { return }
        do {
            try service.register()
        } catch {
            NSLog("OwlGlass could not restore Open at Login: %@", error.localizedDescription)
            controller.showSettings()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        controller.dismissPopup()
        controller.desktop.desktopSession.finish()
        controller.switcher.stop()
        controller.shortcuts.stop()
        controller.minimizeButtons.stop()
        controller.dock.stop()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        controller.showSettings()
        return true
    }
}
