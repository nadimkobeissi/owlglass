// SPDX-FileCopyrightText: 2026 Nadim Kobeissi
// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

@Observable @MainActor
final class LauncherState {
    let app: OwlGlassController
    let display: Display.ID?
    struct Row: Identifiable {
        let hit: SearchHit
        let heading: String?
        var id: SearchHit.ID { hit.id }
    }

    private(set) var request = LauncherQuery("") {
        didSet {
            guard request != oldValue else { return }
            selection = nil
            matches = nil
        }
    }
    var scope: LauncherScope {
        get { request.scope }
        set { request = LauncherQuery(query, scope: newValue) }
    }
    var query: String {
        get { request.text }
        set { request = LauncherQuery(newValue, scope: scope) }
    }
    var selection: SearchHit.ID?
    var commandHeld = false
    private var matches: FileMatches?
    @ObservationIgnored private var cache: (index: LauncherIndex, rows: [Row])?

    init(app: OwlGlassController, display: Display.ID? = nil) {
        self.app = app
        self.display = display
    }

    var searching: Bool { request.searchesFiles && matches == nil }
    var canClear: Bool { !query.isEmpty || scope != .all }

    var prompt: String {
        switch scope {
        case .all: "Search or calculate"
        case .files: "Search files and folders"
        default: "Search \(scope.rawValue.lowercased())"
        }
    }

    func escape(editor: NSTextView? = nil) {
        if canClear || editor?.string.isEmpty == false {
            // SwiftUI can coalesce a keystroke and Escape into a single
            // unchanged value, leaving the field editor one edit behind.
            editor?.string = ""
            request = LauncherQuery("")
        } else {
            app.dismissPopup()
        }
    }

    func reveal(_ hit: SearchHit) {
        guard let url = hit.location else { return }
        app.dismissPopup()
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func menu(for hit: SearchHit) -> NSMenu {
        NSHostingMenu(rootView: LauncherActions(state: self, hit: hit))
    }

    func searchFiles() async {
        let pending = request
        guard searching else { return }
        do {
            // The broadest searches are also the most likely to be superseded.
            try await Task.sleep(for: .milliseconds(pending.text.utf8.count < 3 ? 230 : 130))
        } catch { return }
        let found = await SpotlightSearch.matches(for: pending)
        guard !Task.isCancelled, pending == request else { return }
        matches = found
    }

    var results: [Row] {
        // Arrow navigation changes selection without changing the search.
        let index = LauncherIndex(
            query: request, entries: app.desktop.buttons, apps: app.applications, pins: app.preferences.pinList.order,
            matches: matches ?? FileMatches(), history: app.desktop.history,
            favorites: app.preferences.favoriteFolders, showingDesktop: app.desktop.showingDesktop)
        if let cache, cache.index == index { return cache.rows }
        let rows = index.groups().flatMap { group in
            group.hits.enumerated().map { Row(hit: $1, heading: $0 == 0 ? group.title : nil) }
        }
        cache = (index, rows)
        return rows
    }

    // The field editor can retain its submit handler while Spotlight adds
    // matches or the user moves the selection. Resolve the row at Return.
    var current: SearchHit? {
        let hits = results
        return selection.flatMap { id in hits.first { $0.id == id } }?.hit ?? hits.first?.hit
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
                TextField(state.prompt, text: $state.query)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search apps, windows, files and commands or calculate")
                    .help("Search by name, enter a path or calculate")
                    .focused($focused)
                    .onSubmit { if let hit = state.current { open(hit) } }
                if !state.query.isEmpty {
                    Button {
                        state.query = ""
                        focused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary.opacity(0.65))
                    .accessibilityLabel("Clear search")
                }
                Menu {
                    Picker("Search in", selection: $state.scope) {
                        ForEach(LauncherScope.allCases, id: \.self) { scope in
                            Text(scope.rawValue).tag(scope)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } label: {
                    HStack(spacing: 5) {
                        Text(state.scope.rawValue).font(.callout.weight(.medium))
                        Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 27)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Search in \(state.scope.rawValue)")
                .help("Filter by windows, apps, files or commands")
                .onChange(of: state.scope) { focused = true }
            }
            .font(.system(size: 18))
            .padding(.horizontal, 22)
            .frame(height: 60)
            Divider().padding(.horizontal, 16)

            if state.request.tooLong {
                ContentUnavailableView("Search text is too long", systemImage: "magnifyingglass")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hits.isEmpty && state.searching {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Searching folders and files")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if hits.isEmpty {
                ContentUnavailableView {
                    Label(state.query.isEmpty ? "Search by Name" : "No Results", systemImage: "magnifyingglass")
                } description: {
                    if state.scope == .files && state.query.isEmpty {
                        Text("Type a file or folder name, or paste a path.")
                    } else if state.scope.searchesFiles && !state.query.isEmpty {
                        Text("Missing files? Check access to Documents, Desktop and Downloads.")
                    }
                } actions: {
                    if state.scope.searchesFiles && !state.query.isEmpty {
                        Button("Folder Access…") { app.showSettings(.search) }
                    } else if state.scope == .all {
                        Button("Browse Applications") { state.scope = .apps }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(hits) { row in
                                VStack(spacing: 0) {
                                    if let heading = row.heading {
                                        Text(heading)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(.primary.opacity(0.65))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 12)
                                            .padding(.top, row.id == hits.first?.id ? 2 : 10)
                                            .padding(.bottom, 6)
                                    }
                                    LauncherRow(state: state, hit: row.hit, selected: current?.id == row.id) {
                                        open(row.hit)
                                    }
                                }
                                .id(row.id)
                            }
                        }
                        .padding(10)
                    }
                    .onChange(of: state.request) { _, _ in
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
                Spacer()
                if hits.count > 1 {
                    Image(systemName: "arrow.up.arrow.down")
                    Text("Navigate")
                }
                if let current {
                    let reveal = state.commandHeld && current.location != nil
                    Menu {
                        LauncherActions(state: state, hit: current)
                    } label: {
                        Text("Actions ⌘K")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .padding(.leading, 7)
                    HStack(spacing: 2) {
                        if reveal { Image(systemName: "command") }
                        Image(systemName: "return")
                    }
                    .padding(.leading, 7)
                    Text(reveal ? "Show in Finder" : current.action)
                }
            }
            .foregroundStyle(.primary.opacity(0.65))
            .font(.caption)
            .padding(.horizontal, 22)
            .frame(height: 42)
        }
        .task(id: state.request) { await state.searchFiles() }
        .onAppear { focused = true }
        .onExitCommand { state.escape() }
    }
}

private struct LauncherRow: View {
    let state: LauncherState
    let hit: SearchHit
    let selected: Bool
    let open: () -> Void
    @State private var hovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 10) { label }
                    .lineLimit(1)
                    .padding(.leading, 9)
                    .frame(height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            Menu {
                LauncherActions(state: state, hit: hit)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(hovered || selected ? .primary : .secondary)
                    .frame(width: 30, height: 32)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .focusable(false)
            .accessibilityLabel("Actions for \(hit.name)")
            .help("Actions (⌘K)")
        }
        .padding(.trailing, 6)
        .background(
            selected ? Color.accentColor.opacity(0.17) : Color.primary.opacity(hovered ? 0.07 : 0),
            in: .rect(cornerRadius: 13)
        )
        .onHover { hovered = $0 }
        .contextMenu { LauncherActions(state: state, hit: hit) }
    }

    private func highlighted(_ text: String) -> Text {
        var title = AttributedString(text)
        for match in state.request.highlights(in: text) {
            if let range = Range(match, in: title) {
                title[range].foregroundColor = Color.accentColor
                title[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        return Text(title)
    }

    @ViewBuilder private var label: some View {
        let title = highlighted(hit.name)
            .font(.system(size: 13, weight: selected ? .semibold : .medium))
            .frame(maxWidth: .infinity, alignment: .leading)
        switch hit {
        case .calculation(let value):
            Image(systemName: "equal.circle.fill").font(.title).foregroundStyle(Color.accentColor).frame(width: 31)
            Text(value).font(.title2.monospacedDigit().weight(.medium))
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "doc.on.doc").foregroundStyle(.secondary)
                .accessibilityLabel("Copy result")
        case .folder(let url), .file(let url):
            AppIcon(url: url, size: 31)
            VStack(alignment: .leading, spacing: 1) {
                title
                if let subtitle = hit.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
            }
            .truncationMode(.middle)
            if case .folder = hit, state.app.preferences.favoriteFolders.contains(where: { $0.path == url.path }) {
                Image(systemName: "star.fill").foregroundStyle(Color.accentColor).accessibilityLabel("Favorite")
            }
        case .application(let item):
            AppIcon(url: item.url, size: 31)
            title
            if state.app.preferences.pinList.contains(.app(item)) { pin("App") }
        case .window(let entry):
            AppIcon(url: entry.app.url, size: 31)
            VStack(alignment: .leading, spacing: 1) {
                title
                if entry.window != nil && entry.title != entry.app.name {
                    highlighted(entry.app.name).font(.caption).foregroundStyle(.secondary)
                }
            }
            if entry.active || entry.subdued || entry.window == nil {
                Text(entry.status).font(.caption).foregroundStyle(.secondary)
            }
            if let window = entry.window, state.app.preferences.pinList.contains(.window(window.id)) {
                pin("Window")
            }
        case .command(let command):
            Image(systemName: symbol(command)).font(.title2).foregroundStyle(.secondary).frame(width: 31)
            title
        }
    }

    private func pin(_ kind: String) -> some View {
        Label(kind, systemImage: "pin.fill").font(.caption).foregroundStyle(Color.accentColor)
            .accessibilityLabel("Pinned \(kind)")
    }

    private func symbol(_ command: LauncherCommand) -> String {
        switch command {
        case .settings: "gearshape"
        case .shortcuts: "keyboard"
        case .folders: "folder.badge.plus"
        case .desktop, .restore: "desktopwindow"
        }
    }
}
