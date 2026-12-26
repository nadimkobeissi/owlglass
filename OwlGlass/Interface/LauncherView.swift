// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

@Observable @MainActor
final class LauncherState {
    let app: OwlGlassController
    var query = "" { didSet { selection = nil } }
    var selection: SearchHit.ID?
    @ObservationIgnored private var cache: (index: LauncherIndex, hits: [SearchHit])?

    init(app: OwlGlassController) { self.app = app }

    var results: [SearchHit] {
        // Arrow navigation changes selection without changing the search.
        let index = LauncherIndex(
            query: query, entries: app.desktop.buttons, apps: app.applications, pins: app.preferences.pins)
        if let cache, cache.index == index { return cache.hits }
        let hits = index.results()
        cache = (index, hits)
        return hits
    }

    func move(_ step: Int) {
        let hits = results
        guard !hits.isEmpty else { return }
        let index = hits.firstIndex { $0.id == selection } ?? 0
        selection = hits[(index + step + hits.count) % hits.count].id
    }
}

struct LauncherView: View {
    @Bindable var state: LauncherState
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var app: OwlGlassController { state.app }

    var body: some View {
        let hits = state.results
        let current = state.selection.flatMap { id in hits.first { $0.id == id } } ?? hits.first
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.primary.opacity(0.65))
                TextField("Search windows and apps", text: $state.query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit { if let current { open(current) } }
                if !state.query.isEmpty {
                    Button {
                        state.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary.opacity(0.65))
                    .accessibilityLabel("Clear search")
                }
            }
            .font(.system(size: 18))
            .padding(.horizontal, 22)
            .frame(height: 60)
            Divider().padding(.horizontal, 16)

            if hits.isEmpty {
                ContentUnavailableView.search(text: state.query)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(hits.enumerated(), id: \.element.id) { index, hit in
                                VStack(spacing: 0) {
                                    if state.query.isEmpty, index == 0 || section(hit) != section(hits[index - 1]) {
                                        Text(section(hit))
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.primary.opacity(0.65))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 12)
                                            .padding(.top, index == 0 ? 2 : 10)
                                            .padding(.bottom, 6)
                                    }
                                    LauncherRow(app: app, hit: hit, selected: current?.id == hit.id) { open(hit) }
                                }
                                .id(hit.id)
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: state.query) { _, _ in
                        if let first = hits.first { reader.scrollTo(first.id, anchor: .top) }
                    }
                    .onChange(of: state.selection) { _, id in
                        if let id {
                            withAnimation(reduceMotion ? nil : .smooth(duration: 0.12)) { reader.scrollTo(id) }
                        }
                    }
                }
            }
            Divider().padding(.horizontal, 16)
            HStack(spacing: 8) {
                Button {
                    app.showSettings()
                } label: {
                    Label("Settings", systemImage: "gearshape").font(.callout)
                }
                .buttonStyle(.plain)
                Spacer()
                Image(systemName: "arrow.up.arrow.down")
                Text("Navigate")
                Image(systemName: "return").padding(.leading, 7)
                Text("Open")
            }
            .foregroundStyle(.primary.opacity(0.65))
            .font(.caption)
            .padding(.horizontal, 22)
            .frame(height: 42)
        }
        .onAppear { focused = true }
        .onExitCommand { app.dismissPopup() }
    }

    private func section(_ hit: SearchHit) -> String {
        switch hit {
        case .window: app.desktop.trusted ? "Windows" : "Running"
        case .application(let item): app.preferences.isPinned(item.url) ? "Pinned" : "Applications"
        }
    }

    private func open(_ hit: SearchHit) {
        app.dismissPopup()
        switch hit {
        case .window(let entry): app.desktop.select(entry, toggle: false)
        case .application(let item): app.desktop.launch(item.url)
        }
    }
}

private struct LauncherRow: View {
    let app: OwlGlassController
    let hit: SearchHit
    let selected: Bool
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 10) {
                    AppIcon(url: hit.url, size: 31)
                    Text(hit.name)
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let subtitle = hit.subtitle {
                        Text(subtitle).font(.callout).foregroundStyle(.primary.opacity(0.65)).frame(
                            maxWidth: 105, alignment: .trailing)
                    }
                }
                .lineLimit(1)
                .padding(.leading, 9)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            if let url = hit.url {
                let pinned = app.preferences.isPinned(url)
                Button {
                    app.preferences.togglePin(url)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.callout)
                        .foregroundStyle(pinned ? Color.accentColor : .secondary)
                        .frame(width: 30, height: 32)
                        .contentShape(Rectangle())
                }
                .opacity(hovered || pinned || selected ? 1 : 0)
                .accessibilityLabel(pinned ? "Unpin \(hit.name)" : "Pin \(hit.name)")
                .help(pinned ? "Unpin" : "Pin to taskbar")
            }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .padding(.trailing, 6)
        .background(
            selected ? Color.accentColor.opacity(0.17) : Color.primary.opacity(hovered ? 0.07 : 0),
            in: .rect(cornerRadius: 13)
        )
        .onHover { hovered = $0 }
    }
}
