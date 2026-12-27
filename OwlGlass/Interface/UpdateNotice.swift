// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

struct UpdateNotice: View {
    let release: OwlGlassRelease
    let app: OwlGlassController
    let dismiss: () -> Void

    // Keep the front app and its keyboard focus while the notice is visible.
    static func show(_ release: OwlGlassRelease, above bar: BarController) {
        let panel = GlassPanel()
        panel.title = "OwlGlass Update"
        panel.glass.cornerRadius = 20
        panel.appearance = bar.app.preferences.appearance.native
        let size = CGSize(width: min(336, bar.screen.visible.width - 20), height: 76)
        panel.setFrame(bar.popupFrame(size: size, center: bar.screen.visible.maxX), display: false)
        panel.host(UpdateNotice(release: release, app: bar.app) { [weak panel] in panel?.close() })
        panel.orderFrontRegardless()
        Task {
            try? await Task.sleep(for: .seconds(15))
            if panel.isVisible { panel.close() }
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Button {
                dismiss()
                app.showSettings(.about)
            } label: {
                HStack(spacing: 12) {
                    OwlGlassIcon(size: 40).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("OwlGlass \(release.version) is available").font(.headline)
                        Text(app.updates.usesHomebrew ? "Update with Homebrew…" : "Download from GitHub…")
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            Button("Dismiss", systemImage: "xmark.circle.fill", action: dismiss)
                .labelStyle(.iconOnly).font(.title2).foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }
}
