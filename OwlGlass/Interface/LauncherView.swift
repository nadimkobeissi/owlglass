// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

@Observable @MainActor
final class LauncherState {
    let app: OwlGlassController
    var query = "" {
        didSet {
            guard query != oldValue else { return }
            selection = nil
            matches = nil
        }
    }
    var selection: SearchHit.ID?
    private var matches: FileMatches?
    @ObservationIgnored private var cache: (index: LauncherIndex, hits: [SearchHit])?

    init(app: OwlGlassController) { self.app = app }

    var tooLong: Bool { query.utf8.count > LauncherQuery.byteLimit }
    var searching: Bool { !tooLong && matches == nil && query.contains { !$0.isWhitespace } }

    func searchFiles() async {
        let text = query
        guard searching else { return }
        do {
            // The broadest searches are also the most likely to be superseded.
            try await Task.sleep(for: .milliseconds(text.utf8.count < 3 ? 230 : 130))
        } catch { return }
        let found = await SpotlightSearch.matches(for: text)
        guard !Task.isCancelled, text == query else { return }
        matches = found
    }

    var results: [SearchHit] {
        // Arrow navigation changes selection without changing the search.
        let index = LauncherIndex(
            query: query, entries: app.desktop.buttons, apps: app.applications, pins: app.preferences.pins,
            matches: matches ?? FileMatches())
        if let cache, cache.index == index { return cache.hits }
        let hits = index.results()
        cache = (index, hits)
        return hits
    }

    // The field editor can retain its submit handler while Spotlight adds
    // matches or the user moves the selection. Resolve the row at Return.
    var current: SearchHit? {
        let hits = results
        return selection.flatMap { id in hits.first { $0.id == id } } ?? hits.first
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
    let open: (SearchHit) -> Void
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var app: OwlGlassController { state.app }

    var body: some View {
        let hits = state.results
        let current = state.current
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.primary.opacity(0.65))
                TextField("Search or calculate", text: $state.query)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search apps, windows, folders and files or calculate")
                    .help("Search apps, windows, folders and files, or enter a calculation")
                    .focused($focused)
                    .onSubmit { if let hit = state.current { open(hit) } }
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

            if state.tooLong {
                ContentUnavailableView("Search text is too long", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hits.isEmpty && state.searching {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Searching folders and files")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hits.isEmpty {
                ContentUnavailableView.search(text: state.query)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(hits.enumerated(), id: \.element.id) { index, hit in
                                VStack(spacing: 0) {
                                    if index == 0 || section(hit) != section(hits[index - 1]) {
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
                    .onChange(of: state.selection) { previous, id in
                        guard let id else { return }
                        // Wrapping should jump straight to the opposite end.
                        // Animating through every row defeats the lazy stack.
                        let from = previous ?? hits.first?.id
                        let wraps =
                            (from == hits.first?.id && id == hits.last?.id)
                            || (from == hits.last?.id && id == hits.first?.id)
                        withAnimation(reduceMotion || wraps ? nil : .smooth(duration: 0.12)) { reader.scrollTo(id) }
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
                Button {
                    app.showSettings(.search)
                } label: {
                    Label("Folder Access…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.plain)
                .padding(.leading, 6)
                .help("Include Documents, Desktop or Downloads in search results")
                Spacer()
                if hits.count > 1 {
                    Image(systemName: "arrow.up.arrow.down")
                    Text("Navigate")
                }
                if let current {
                    Image(systemName: "return").padding(.leading, 7)
                    Text(current.id == .calculation ? "Copy result" : "Open")
                }
            }
            .foregroundStyle(.primary.opacity(0.65))
            .font(.caption)
            .padding(.horizontal, 22)
            .frame(height: 42)
        }
        .task(id: state.query) { await state.searchFiles() }
        .onAppear { focused = true }
        .onExitCommand { app.dismissPopup() }
    }

    private func section(_ hit: SearchHit) -> String {
        switch hit {
        case .window: app.desktop.trusted ? "Windows" : "Running"
        case .application(let item):
            state.query.isEmpty && app.preferences.isPinned(item.url) ? "Pinned" : "Applications"
        case .folder: "Folders"
        case .file: "Files"
        case .calculation: "Result"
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
                    label
                }
                .lineLimit(1)
                .padding(.leading, 9)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            if let url = hit.appURL {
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

    @ViewBuilder private var label: some View {
        let title = Text(hit.name)
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .frame(maxWidth: .infinity, alignment: .leading)
        switch hit {
        case .calculation(let value):
            Image(systemName: "equal.circle.fill").font(.title).foregroundStyle(Color.accentColor).frame(width: 31)
            Text(value).font(.title2.monospacedDigit().weight(.medium))
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "doc.on.doc").foregroundStyle(.secondary).padding(.trailing, 10)
                .accessibilityLabel("Copy result")
        case .folder, .file:
            Image(systemName: isFolder ? "folder.fill" : "doc.text")
                .font(.title2).foregroundStyle(isFolder ? Color.accentColor : .secondary)
                .frame(width: 31).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                title
                if let subtitle = hit.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            .truncationMode(.middle)
            .padding(.trailing, 6)
        case .application, .window:
            AppIcon(url: hit.appURL, size: 31)
            title
            if let subtitle = hit.subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.primary.opacity(0.65)).frame(
                    maxWidth: 105, alignment: .trailing)
            }
        }
    }

    private var isFolder: Bool {
        if case .folder = hit { return true }
        return false
    }
}
