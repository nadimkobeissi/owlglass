// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import QuickLookUI
import SwiftUI
import UniformTypeIdentifiers

/// The row menu, right click and the keyboard shortcut all use the same commands.
struct LauncherActions: View {
    let state: LauncherState
    let hit: SearchHit
    private var app: OwlGlassController { state.app }

    var body: some View {
        switch hit {
        case .window(let entry):
            EntryMenu(entry: entry, app: app, destination: state.display)
        case .application(let item):
            open
            PinButton(preferences: app.preferences, pin: .app(item))
            reveal
            if let running = app.desktop.apps.first(where: { $0.item?.bundlePath == item.bundlePath }),
                running.url?.lastPathComponent != "Finder.app"
            {
                Divider()
                Button("Quit \(item.name)", systemImage: "power") {
                    app.dismissPopup()
                    NSRunningApplication(processIdentifier: running.id)?.terminate()
                }
            }
        case .file(let url):
            open
            Button("Quick Look", systemImage: "eye") { app.quickLook(url) }
            Menu("Open With", systemImage: "square.and.arrow.up") { OpenWithMenu(app: app, url: url) }
            Divider()
            reveal
            copyPath(url)
        case .folder(let url):
            open
            reveal
            copyPath(url)
            if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                Button("Open in Terminal", systemImage: "terminal") { app.open(url, with: terminal) }
            }
            Divider()
            let favorite = app.preferences.favoriteFolders.contains { $0.path == url.path }
            let label = favorite ? "Remove from Favorites" : "Add to Favorites"
            Button(label, systemImage: favorite ? "star.slash" : "star") {
                if favorite {
                    app.preferences.favoriteFolders.removeAll { $0.path == url.path }
                } else {
                    app.preferences.favoriteFolders.append(url)
                }
            }
        case .calculation(let result):
            Button("Copy Result", systemImage: "doc.on.doc") { app.copyResult(result) }
            Button("Copy Expression", systemImage: "function") { app.copyResult(state.query) }
        case .command(let command):
            Button(command.rawValue) { app.openResult(hit) }
        }
    }

    private var open: some View {
        Button("Open", systemImage: "arrow.up.forward.app") { app.openResult(hit) }
    }

    private var reveal: some View {
        Button("Show in Finder", systemImage: "folder") { state.reveal(hit) }
    }

    private func copyPath(_ url: URL) -> some View {
        Button("Copy Path", systemImage: "doc.on.doc") { app.copyResult(url.path) }
    }
}

private struct OpenWithMenu: View {
    let app: OwlGlassController
    let url: URL

    var body: some View {
        let handlers = NSWorkspace.shared.urlsForApplications(toOpen: url)
        ForEach(handlers, id: \.self) { handler in
            Button(handler.deletingPathExtension().lastPathComponent) { app.open(url, with: handler) }
        }
        Divider()
        Button("Other…") {
            app.dismissPopup()
            let picker = NSOpenPanel()
            picker.allowedContentTypes = [.applicationBundle]
            picker.directoryURL = URL(filePath: "/Applications")
            picker.prompt = "Open"
            NSApp.activate()
            picker.begin { response in
                if response == .OK, let handler = picker.url { app.open(url, with: handler) }
            }
        }
    }
}

extension OwlGlassController {
    func open(_ url: URL, with handler: URL? = nil) {
        dismissPopup()
        Task {
            do {
                if let handler {
                    _ = try await NSWorkspace.shared.open([url], withApplicationAt: handler, configuration: .init())
                } else {
                    _ = try await NSWorkspace.shared.open(url, configuration: .init())
                }
            } catch {
                NSApp.presentError(error)
            }
        }
    }

    func quickLook(_ url: URL) {
        dismissPopup()
        preview?.close()
        let panel = NSPanel(
            contentRect: CGRect(x: 0, y: 0, width: 680, height: 480),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        guard let view = QLPreviewView(frame: panel.contentLayoutRect, style: .normal) else { return }
        panel.contentView = view
        view.previewItem = url as NSURL
        panel.title = url.lastPathComponent
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        preview = panel
        panel.center()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === preview {
            preview = nil
        }
    }
}
