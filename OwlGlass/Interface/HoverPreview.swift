// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import ScreenCaptureKit
import SwiftUI

@MainActor
final class HoverPreview {
    private var task: Task<Void, Never>?
    private var target: Entry.ID?
    private let panel: GlassPanel

    init(joinsFullScreen: Bool = false) {
        panel = GlassPanel(joinsFullScreen: joinsFullScreen)
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.glass.cornerRadius = 20
    }

    func dismiss() {
        task?.cancel()
        target = nil
        panel.orderOut(nil)
        panel.glass.contentView = nil
    }

    func leave(_ id: Entry.ID) {
        guard target == id else { return }
        task?.cancel()
        target = nil
        guard panel.isVisible else { return }
        // Keep the card across the small gaps between buttons. A new hover
        // cancels this dismissal and reuses the visible panel.
        task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func show(_ entry: Entry, x: CGFloat, bar: BarController) {
        task?.cancel()
        target = entry.id
        let delay: Duration = panel.isVisible ? .milliseconds(60) : .milliseconds(430)
        task = Task { [weak self, weak bar] in
            try? await Task.sleep(for: delay)
            guard let self, let bar, !Task.isCancelled else { return }
            let position = { (size: CGSize) in bar.popupFrame(size: size, center: x) }
            present(entry, image: nil, appearance: bar.app.preferences.appearance, position: position)
            guard bar.app.preferences.thumbnails,
                let image = await WindowThumbnails.capture([entry])[entry.id],
                !Task.isCancelled, bar.app.preferences.thumbnails
            else { return }
            present(entry, image: image, appearance: bar.app.preferences.appearance, position: position)
        }
    }

    func present(_ entry: Entry, image: CGImage?, appearance: Appearance, position: (CGSize) -> CGRect) {
        let content = HoverCard(entry: entry, image: image)
        let size = NSHostingView(rootView: content).fittingSize
        panel.appearance = appearance.native
        panel.setFrame(position(size), display: false)
        panel.host(content)
        panel.orderFrontRegardless()
    }
}

enum WindowThumbnails {
    // Enumerate once per visible page. Never request permission on a shortcut.
    @concurrent static func capture(_ entries: [Entry]) async -> [Entry.ID: CGImage] {
        let visible = entries.filter { !$0.subdued && $0.window?.frame != nil }
        guard !visible.isEmpty, !Task.isCancelled, CGPreflightScreenCaptureAccess(),
            let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        else { return [:] }
        var images = [Entry.ID: CGImage]()
        for entry in visible {
            guard !Task.isCancelled else { return [:] }
            guard let window = entry.window, let frame = window.frame else { continue }
            images[entry.id] = try? await capture(content, pid: entry.app.id, title: window.title, frame: frame)
        }
        return images
    }

    private static func capture(
        _ content: SCShareableContent, pid: pid_t, title: String, frame: CGRect
    ) async throws -> CGImage? {
        let matches = content.windows.filter {
            $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.matches(frame)
        }
        let candidates = matches.filter { title.isEmpty || $0.title?.nonEmpty == nil || $0.title == title }
        guard !Task.isCancelled, candidates.count == 1, let window = candidates.first else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCScreenshotConfiguration()
        let ratio = min(536 / max(1, frame.width), 328 / max(1, frame.height))
        config.width = max(1, Int(frame.width * ratio))
        config.height = max(1, Int(frame.height * ratio))
        config.showsCursor = false
        config.ignoreShadows = true
        config.includeChildWindows = false
        return try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: config).sdrImage
    }
}

private struct HoverCard: View {
    let entry: Entry
    let image: CGImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let image {
                Image(decorative: image, scale: 2)
                    .resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 164)
                    .clipShape(.rect(cornerRadius: 10))
            }
            HStack(spacing: 10) {
                AppIcon(url: entry.app.url, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.system(size: 13, weight: .semibold)).lineLimit(3)
                    Text(entry.title == entry.app.name ? entry.status : "\(entry.app.name) · \(entry.status)")
                        .font(.callout).foregroundStyle(.primary.opacity(0.7)).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(width: 292)
        .fixedSize(horizontal: false, vertical: true)
    }
}
