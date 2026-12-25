// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import ScreenCaptureKit
import SwiftUI

@MainActor
final class HoverPreview {
    private var task: Task<Void, Never>?
    private let panel = GlassPanel()

    func dismiss() {
        task?.cancel()
        panel.orderOut(nil)
        panel.glass.contentView = nil
    }

    func show(_ entry: Entry, x: CGFloat, bar: BarController) {
        task = Task { [weak self, weak bar] in
            try? await Task.sleep(for: .milliseconds(430))
            guard let self, let bar, !Task.isCancelled else { return }
            present(entry, x: x, bar: bar, image: nil)
            guard bar.app.preferences.thumbnails, !entry.subdued, CGPreflightScreenCaptureAccess(),
                let window = entry.window, let frame = window.frame,
                let image = try? await Self.capture(pid: entry.app.id, title: window.title, frame: frame),
                !Task.isCancelled, bar.app.preferences.thumbnails
            else { return }
            present(entry, x: x, bar: bar, image: image)
        }
    }

    private func present(_ entry: Entry, x: CGFloat, bar: BarController, image: CGImage?) {
        let content = HoverCard(entry: entry, image: image)
        let size = NSHostingView(rootView: content).fittingSize
        panel.level = .popUpMenu
        panel.ignoresMouseEvents = true
        panel.appearance = bar.app.preferences.appearance.native
        panel.glass.cornerRadius = 20
        panel.setFrame(bar.popupFrame(size: size, center: x), display: false)
        panel.host(content)
        panel.orderFrontRegardless()
    }

    @concurrent private static func capture(pid: pid_t, title: String, frame: CGRect) async throws -> CGImage? {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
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
