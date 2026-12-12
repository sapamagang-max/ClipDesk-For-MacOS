import SwiftUI

enum WorkspaceTab: String, CaseIterable, Identifiable {
    case history = "Riwayat"
    case saved = "Koleksi"
    case tasks = "Tugas"
    var id: Self { self }
}

enum WorkspaceGridDirection {
    case left, right, up, down
}

enum WorkspaceGridNavigation {
    static func columnCount(availableWidth: CGFloat, minimumCardWidth: CGFloat, spacing: CGFloat) -> Int {
        guard availableWidth > minimumCardWidth else { return 1 }
        return max(1, Int(floor((availableWidth + spacing) / (minimumCardWidth + spacing))))
    }

    static func nextIndex(current: Int?, direction: WorkspaceGridDirection, count: Int, columns: Int) -> Int? {
        guard count > 0 else { return nil }
        let cols = max(1, columns)
        guard let current, (0..<count).contains(current) else { return 0 }
        switch direction {
        case .left:
            return max(0, current - 1)
        case .right:
            return min(count - 1, current + 1)
        case .up:
            let target = current - cols
            return target >= 0 ? target : current
        case .down:
            return min(count - 1, current + cols)
        }
    }
}

struct WorkspacePanel: View {
    var coordinator: AppCoordinator
    var tab: WorkspaceTab
    var directPaste: DirectPaste
    var proxy: ProxySwitcher
    var isExpanded = false
    var reviewConsent: () -> Void = {}
    var openProxySettings: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool
    @FocusState private var previewFocused: Bool

    @State private var gridWidth: CGFloat = 0

    @State private var query = ""
    @State private var filter: WorkspaceFilter = .all
    @State private var scope: FolderScope = .all
    @State private var favorites = false
    @State private var alphabetical = false
    @State private var searchExpanded = false
    @State private var folders = [WorkspaceFolder]()
    @State private var saved = [SavedEntry]()
    @State private var history = [HistoryEntry]()
    @State private var selection: UUID?
    @State private var nextOffset: Int?
    @State private var isLoading = false
    @State private var loadingMore: Task<Void, Never>?
    @State private var action: Task<Void, Never>?
    @State private var message: String?
    @State private var change = 0
    @State private var edit: EditorState?
    @State private var pendingDelete: Deletion?
    @State private var pendingFolder: WorkspaceFolder?
    @State private var confirmFolderItems = false
    @State private var preview: String?
    @State private var previewImage: CGImage?
    @State private var detailText: String?
    @State private var detailImage: CGImage?
    @State private var detailLoading = false
    @State private var confirmEditorDiscard = false
    @State private var hoveredID: UUID?

    private enum FolderScope: Hashable {
        case all, general, folder(UUID)
        var folderID: UUID? { if case .folder(let id) = self { id } else { nil } }
    }

    private enum EditorOrigin {
        case new, saved(UUID), history(UUID), clipboard(ClipboardPayload), folder(UUID?)
    }

    private struct EditorState {
        let origin: EditorOrigin
        var original: SavedDraft
        var draft: SavedDraft
        var editable = true
        var dirty: Bool { draft != original }
        var isFolder: Bool { if case .folder = origin { true } else { false } }
    }

    private enum Deletion {
        case saved(UUID), folder(WorkspaceFolder)
    }

    private struct SearchKey: Equatable {
        let tab: WorkspaceTab
        let query: WorkspaceQuery
        let scope: FolderScope
        let favorites: Bool
        let alphabetical: Bool
        let change: Int
        let historyRevision: UUID?
    }

    private struct DetailKey: Equatable {
        let tab: WorkspaceTab
        let id: UUID?
        let change: Int
    }

    private var isSearchActive: Bool {
        searchExpanded || !query.isEmpty || filter != .all
    }

    private var key: SearchKey {
        SearchKey(tab: tab, query: WorkspaceQuery(query, filter: filter), scope: scope, favorites: favorites,
                  alphabetical: alphabetical, change: change, historyRevision: tab == .history ? coordinator.historyRevision : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let edit {
                ScrollView { editor(edit) }
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .move(edge: .trailing)))
            } else if let preview {
                quickPreviewView(preview)
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.985)))
            } else {
                topControlsRow
                if isExpanded {
                    HStack(alignment: .top, spacing: 12) {
                        results
                            .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                        expandedDetailPane
                            .frame(width: 260)
                            .frame(maxHeight: .infinity)
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    results
                }
                footer
            }
            if directPaste.isEnabled, let notice = directPaste.notice, notice != .sent {
                Text(pasteMessage(notice))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.88), value: preview != nil)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.88), value: edit != nil)
        .task(id: key) {
            let request = key
            loadingMore?.cancel()
            loadingMore = nil
            nextOffset = nil
            isLoading = true
            defer { if !Task.isCancelled { isLoading = false } }
            do {
                if !request.query.terms.isEmpty { try await Task.sleep(for: .milliseconds(160)) }
                try Task.checkCancellation()
                guard let repo = coordinator.workspaceRepository else { return }
                if request.tab == .saved {
                    let folderList = try await repo.folders()
                    try Task.checkCancellation()
                    folders = folderList
                }
                try await fetch(request, from: 0, replacing: true)
            } catch {
                if !Task.isCancelled { message = errorMessage(error) }
            }
        }
        .task(id: DetailKey(tab: tab, id: isExpanded ? selection : nil, change: change)) {
            guard isExpanded else { return }
            await loadExpandedDetail(for: selection)
        }
        .onAppear {
            if !isSearchActive && edit == nil && preview == nil {
                focusListSoon()
            }
        }
        .onChange(of: tab) { _, _ in
            query = ""
            filter = .all
            searchExpanded = false
            selection = nil
            preview = nil
            previewImage = nil
            detailText = nil
            detailImage = nil
            focusListSoon()
        }
        .onChange(of: isLoading) { _, loading in
            if !loading && !isSearchActive && edit == nil && preview == nil {
                focusListSoon()
            }
        }
        .onChange(of: filter) { _, _ in
            if !isSearchActive && edit == nil && preview == nil {
                focusListSoon()
            }
        }
        .onChange(of: scope) { _, _ in
            if !isSearchActive && edit == nil && preview == nil {
                focusListSoon()
            }
        }
        .onChange(of: edit?.dirty) { _, dirty in coordinator.workspaceHasUnsavedChanges = dirty == true }
        .onDisappear {
            coordinator.workspaceHasUnsavedChanges = false
            coordinator.workspaceEditorOpen = false
            loadingMore?.cancel()
            action?.cancel()
        }
        .confirmationDialog("Hapus item koleksi?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), titleVisibility: .visible, presenting: pendingDelete) { target in
            switch target {
            case .saved(let id):
                Button("Hapus 1 item", role: .destructive) { perform { try await $0.deleteSaved(id: id) } }
            case .folder(let folder):
                if let id = folder.id {
                    Button("Pindahkan ke Umum dan hapus folder") {
                        perform { try await $0.deleteFolder(id: id, deleteItems: false, expectedCount: folder.count) }
                        scope = .all
                    }
                    if folder.count > 0 {
                        Button("Hapus folder dan \(folder.count) item…", role: .destructive) {
                            pendingFolder = folder
                            confirmFolderItems = true
                        }
                    }
                }
            }
            Button("Batal", role: .cancel) {}
        }
        .alert("Hapus folder beserta item?", isPresented: $confirmFolderItems, presenting: pendingFolder) { folder in
            Button("Hapus \(folder.count) item", role: .destructive) {
                guard let id = folder.id else { return }
                perform { try await $0.deleteFolder(id: id, deleteItems: true, expectedCount: folder.count) }
                scope = .all
            }
            Button("Batal", role: .cancel) {}
        } message: { folder in
            Text("Folder \(folder.name) dan \(folder.count) item akan dihapus.")
        }
    }

    private var topControlsRow: some View {
        HStack(spacing: 6) {
            if !isSearchActive || isExpanded {
                leftBarControls
                    .transition(reduceMotion ? .identity : .opacity.combined(with: .scale(scale: 0.94, anchor: .leading)))
            }

            if !isSearchActive {
                Spacer(minLength: 4)
            }

            if isSearchActive {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    TextField("Cari \(tab.rawValue.lowercased())…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .focused($searchFocused)
                        .onKeyPress(.downArrow) { moveSelection(.down); return .handled }
                        .onKeyPress(.upArrow) { moveSelection(.up); return .handled }
                        .onKeyPress(.escape) { collapseSearchOrClose(); return .handled }
                        .onSubmit { copySelection(pasteWhenEnabled: !isExpanded) }

                    filterMenu

                    Button("Tutup pencarian", systemImage: "xmark.circle.fill") {
                        collapseSearch()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .controlSize(.small)
                    .help("Tutup pencarian")
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
                .transition(reduceMotion ? .identity : .move(edge: .trailing).combined(with: .opacity))
            } else {
                HStack(spacing: 4) {
                    filterMenu
                    Button("Cari", systemImage: "magnifyingglass") {
                        expandSearch()
                    }
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Cari (⌘F)")
                }
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86), value: isSearchActive)
        .background {
            Button("Fokus pencarian") { expandSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .opacity(0)
                .accessibilityHidden(true)
            Button("Simpan pilihan ke koleksi") {
                if tab == .history, let row = history.first(where: { $0.id == selection }) {
                    addHistory(row, favorite: false)
                }
            }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .opacity(0)
                .accessibilityHidden(true)
            Button("Tutup panel") { collapseSearchOrClose() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var leftBarControls: some View {
        if tab == .history {
            if coordinator.consent == .history {
                RecordingControlButton(coordinator: coordinator)
            } else {
                Button("Tinjau persetujuan riwayat", systemImage: "hand.raised", action: reviewConsent)
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Tinjau persetujuan riwayat")
            }
        } else {
            HStack(spacing: 4) {
                Picker("Folder", selection: $scope) {
                    Text("Semua").tag(FolderScope.all)
                    ForEach(folders) { folder in
                        Text(folder.name).tag(folder.id.map(FolderScope.folder) ?? .general)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 130)

                Menu("Pilihan koleksi", systemImage: "ellipsis") {
                    Toggle("Favorit saja", isOn: $favorites)
                    Toggle("Urutkan berdasarkan nama", isOn: $alphabetical)
                    Divider()
                    Button("Folder baru") { begin(.folder(nil)) }
                    if let folder = folders.first(where: { $0.id == scope.folderID }), let id = folder.id {
                        Button("Ubah nama folder") { begin(.folder(id), draft: SavedDraft(title: folder.name)) }
                        Button("Hapus folder…", role: .destructive) { pendingDelete = .folder(folder) }
                    }
                }
                .labelStyle(.iconOnly)
                .menuIndicator(.hidden)
                .controlSize(.small)
                .help("Pilihan koleksi")

                Menu("Tambah", systemImage: "plus") {
                    Button("Teks") { begin(.new) }
                    Button("Tautan") { begin(.new, draft: SavedDraft(mode: .link)) }
                    Button("Template statis") { begin(.new, draft: SavedDraft(mode: .template)) }
                    Button("Gambar dari clipboard") {
                        do {
                            let payload = try coordinator.readClipboardImage()
                            begin(.clipboard(payload), draft: SavedDraft(title: "Gambar"), editable: false)
                        } catch { message = errorMessage(error) }
                    }
                }
                .labelStyle(.iconOnly)
                .menuIndicator(.hidden)
                .menuStyle(.borderedButton)
                .controlSize(.small)
                .tint(.blue)
                .help("Tambah item koleksi")
            }
        }
    }

    private var filterMenu: some View {
        Menu {
            Picker("Jenis", selection: $filter) {
                ForEach(WorkspaceFilter.allCases) { Text($0.label).tag($0) }
            }
        } label: {
            Image(systemName: filter == .all
                  ? "line.3.horizontal.decrease.circle"
                  : "line.3.horizontal.decrease.circle.fill")
                .foregroundStyle(filter == .all ? Color.secondary : Color.accentColor)
        }
        .menuIndicator(.hidden)
        .menuStyle(.borderlessButton)
        .controlSize(.small)
        .fixedSize()
        .help("Filter jenis: \(filter.label)")
        .accessibilityLabel("Filter jenis item")
    }

    private func expandSearch() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
            searchExpanded = true
        }
        Task { @MainActor in
            searchFocused = true
        }
    }

    private func collapseSearch() {
        query = ""
        filter = .all
        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88)) {
            searchExpanded = false
        }
        listFocused = true
    }

    private func collapseSearchOrClose() {
        if isSearchActive {
            collapseSearch()
        } else {
            coordinator.requestPanelClose()
        }
    }

    private var results: some View {
        ScrollViewReader { scrolling in
            ScrollView {
                Group {
                    if visibleIDs.isEmpty {
                        Text(isLoading ? "Mencari…" : (query.isEmpty ? "Belum ada item." : "Tidak ada hasil."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 12)
                    }
                    let minimumCardWidth: CGFloat = isExpanded ? 156 : 126
                    let gridSpacing: CGFloat = isExpanded ? 10 : 7
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: minimumCardWidth), spacing: gridSpacing)],
                              spacing: gridSpacing) {
                        if tab == .history {
                            ForEach(history) { row in
                                resultRow(id: row.id, title: row.isAvailable ? row.preview : "File riwayat tidak tersedia",
                                          subtitle: row.kind, favorite: false, thumbnail: row.hasThumbnail, isImage: row.kind == "Gambar",
                                          available: row.isAvailable) {
                                    Button("Pratinjau") { showPreview(id: row.id) }
                                    Button("Simpan ke koleksi…") { addHistory(row, favorite: false) }
                                    Button("Simpan sebagai favorit…") { addHistory(row, favorite: true) }
                                    Button("Hapus 1 item ini", role: .destructive) { deleteHistoryItem(id: row.id) }
                                }
                                .id(row.id)
                            }
                        } else {
                            ForEach(saved) { row in
                                resultRow(id: row.id, title: row.title,
                                          subtitle: row.isAvailable ? row.folderName + " · " + row.kind : "File koleksi tidak tersedia",
                                          favorite: row.favorite, thumbnail: row.hasThumbnail, isImage: row.kind == "Gambar", available: row.isAvailable) {
                                    Button("Pratinjau") { showPreview(id: row.id) }
                                    Button("Edit atau pindahkan…") { openEditor(id: row.id) }
                                    Button(row.favorite ? "Hapus dari favorit" : "Tandai favorit") {
                                        perform { try await $0.setFavorite(id: row.id, !row.favorite) }
                                    }
                                    Button("Duplikasi") { perform { _ = try await $0.duplicateSaved(id: row.id) } }
                                    Button("Hapus 1 item…", role: .destructive) { pendingDelete = .saved(row.id) }
                                }
                                .id(row.id)
                            }
                        }
                    }
                }
                .padding(2)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            .frame(maxHeight: .infinity)
            .layoutPriority(-1)
            .focusable()
            .focusEffectDisabled()
            .focused($listFocused)
            .onKeyPress(.leftArrow) { moveSelection(.left); return .handled }
            .onKeyPress(.rightArrow) { moveSelection(.right); return .handled }
            .onKeyPress(.upArrow) { moveSelection(.up); return .handled }
            .onKeyPress(.downArrow) { moveSelection(.down); return .handled }
            .onKeyPress(.space) { toggleSpacePreview(); return .handled }
            .onKeyPress(.return) { copySelection(pasteWhenEnabled: !isExpanded); return .handled }
            .onKeyPress(.escape) { collapseSearchOrClose(); return .handled }
            .onChange(of: selection) { _, value in
                guard let value else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    scrolling.scrollTo(value)
                }
            }
        }
    }

    private func resultRow<MenuContent: View>(id: UUID, title: String, subtitle: String, favorite: Bool,
                                              thumbnail: Bool, isImage: Bool, available: Bool,
                                              @ViewBuilder menu: () -> MenuContent) -> some View {
        let shades: [Color] = [.yellow, .teal, .purple, .orange, .blue, .pink]
        let paper = shades[Int(id.uuid.0) % shades.count]
        let isSelected = selection == id
        let isHovered = hoveredID == id
        return ZStack(alignment: .topTrailing) {
            Button {
                selection = id
                if !isExpanded {
                    copyItem(id, pasteWhenEnabled: true)
                }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 4) {
                        Image(systemName: thumbnail ? "photo" : "note.text")
                        if favorite { Image(systemName: "star.fill").accessibilityLabel("Favorit") }
                    }
                    .font(.caption2)
                    HStack(spacing: 5) {
                        if thumbnail { WorkspaceThumbnail(id: id, saved: tab == .saved, coordinator: coordinator) }
                        Text(title)
                            .font(.callout.weight(.medium))
                            .lineLimit(isExpanded ? 3 : 2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: isExpanded ? 92 : 74)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .disabled(!available || action != nil)
            .help(subtitle)
            .accessibilityValue(subtitle)
            .accessibilityHint(isExpanded ? "Pilih item untuk pratinjau" : (directPaste.isEnabled ? "Paste ke aplikasi tujuan" : "Salin ke clipboard"))
            .accessibilityAddTraits(selection == id ? .isSelected : [])
            Menu("Aksi item", systemImage: "ellipsis", content: menu)
                .labelStyle(.iconOnly)
                .menuIndicator(.hidden)
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(4)
                .help("Aksi item")
        }
        .overlay(alignment: .bottomTrailing) {
            if (thumbnail || isImage) && available {
                ImageFileDrag(failed: { message = "Gambar gagal disiapkan. Coba seret lagi." }) {
                    guard let repo = coordinator.workspaceRepository else { return nil }
                    let saved = tab == .saved
                    let coordinator = coordinator
                    return {
                        let data = try await repo.dragImageJPEG(id: id, saved: saved)
                        try await MainActor.run {
                            guard coordinator.sessionBlocks.isEmpty, coordinator.security == .ready,
                                  saved || coordinator.consent == .history else { throw StorageFailure.unavailable }
                        }
                        return data
                    }
                }
                .frame(width: 42, height: 29)
                .padding(.bottom, 3)
                .padding(.trailing, 8)
            }
        }
        .background(paper.opacity(isSelected ? 0.42 : (isHovered ? 0.36 : 0.28)))
        .overlay(alignment: .bottomTrailing) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 12))
                path.addLine(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: 12, y: 0))
                path.closeSubpath()
            }
            .fill(paper.opacity(isSelected ? 0.9 : 0.8))
            .frame(width: 12, height: 12)
            .allowsHitTesting(false)
        }
        .clipShape(.rect(cornerRadius: 5))
        .overlay {
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(isSelected ? Color.accentColor : (isHovered ? paper.opacity(0.65) : .clear),
                              lineWidth: isSelected ? 2 : 1)
                .allowsHitTesting(false)
        }
        .shadow(color: isSelected ? Color.accentColor.opacity(0.18) : (isHovered ? .black.opacity(0.08) : .clear),
                radius: isSelected ? 4 : 2.5, y: 1)
        .scaleEffect(reduceMotion ? 1 : (isSelected ? 1.012 : (isHovered ? 1.006 : 1.0)))
        .onHover { inside in
            hoveredID = inside ? id : (hoveredID == id ? nil : hoveredID)
        }
        .contextMenu(menuItems: menu)
        .animation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.82), value: isSelected)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
    }

    private var expandedDetailPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let selection {
                let subtitle = selectedSubtitle(for: selection)
                HStack {
                    Text(subtitle)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if tab == .history, let row = history.first(where: { $0.id == selection }) {
                        Button("Simpan ke koleksi", systemImage: "bookmark") {
                            addHistory(row, favorite: false)
                        }
                        .labelStyle(.iconOnly)
                        .controlSize(.small)
                        .help("Simpan ke koleksi")
                    } else if tab == .saved {
                        Button("Edit", systemImage: "pencil") {
                            openEditor(id: selection)
                        }
                        .labelStyle(.iconOnly)
                        .controlSize(.small)
                        .help("Edit item")
                    }
                }
                Divider()
                if detailLoading {
                    ProgressView().controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if let detailImage {
                                Image(decorative: detailImage, scale: 1)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity, maxHeight: 220)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                            if let detailText {
                                Text(detailText)
                                    .font(.callout)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            } else {
                ContentUnavailableView("Pilih item", systemImage: "doc.text.magnifyingglass",
                                       description: Text("Klik salah satu item di kiri untuk melihat isi lengkapnya."))
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selection)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: detailLoading)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Button("Salin", systemImage: "doc.on.doc") { copySelection(pasteWhenEnabled: false) }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .help("Salin item terpilih")
                .buttonStyle(.borderedProminent)
                .disabled(selection == nil)

            Button(role: .destructive) { deleteSelectedItem() } label: {
                Label("Hapus item terpilih", systemImage: "trash")
            }
            .labelStyle(.iconOnly)
            .controlSize(.small)
            .buttonStyle(.bordered)
            .tint(.red)
            .help(tab == .history ? "Hapus 1 item riwayat terpilih" : "Hapus 1 item koleksi terpilih")
            .disabled(selection == nil || action != nil)

            if nextOffset != nil {
                Button("Lihat lagi", systemImage: "chevron.down.circle", action: loadMore)
                    .labelStyle(.iconOnly)
                    .controlSize(.small)
                    .buttonStyle(.bordered)
                    .help("Muat lebih banyak item")
                    .disabled(isLoading)
            }

            Spacer(minLength: 4)

            if proxy.enabled {
                WorkModeCompactButton(proxy: proxy, openSettings: openProxySettings)
            }
        }
    }

    private func selectedSubtitle(for id: UUID) -> String {
        if tab == .history {
            return history.first(where: { $0.id == id })?.kind ?? "Riwayat"
        }
        if let entry = saved.first(where: { $0.id == id }) {
            return "\(entry.folderName) · \(entry.kind)"
        }
        return "Koleksi"
    }

    private func loadExpandedDetail(for id: UUID?) async {
        detailText = nil
        detailImage = nil
        guard let id, let repo = coordinator.workspaceRepository else { return }
        detailLoading = true
        defer { if !Task.isCancelled { detailLoading = false } }

        let selectedTab = tab
        let isImage = selectedTab == .history
            ? history.first(where: { $0.id == id })?.kind == "Gambar"
            : saved.first(where: { $0.id == id })?.kind == "Gambar"

        if isImage {
            let image: CGImage?
            if selectedTab == .history {
                image = await coordinator.thumbnail(id: id, size: 256)
            } else {
                image = try? await repo.collectionThumbnail(id: id, size: 256)
            }
            guard !Task.isCancelled else { return }
            detailImage = image
            detailText = image == nil ? "Pratinjau gambar tidak tersedia." : nil
            return
        }

        guard let payload = try? await (selectedTab == .history ? repo.historyPayload(id: id) : repo.collectionPayload(id: id)),
              !Task.isCancelled else { return }
        let strings = payload.items.compactMap { item in
            let textTypes = ["public.utf8-plain-text", "public.utf8-tab-separated-values-text", "public.url"]
            return textTypes.lazy.compactMap { type in item.first { $0.type == type } }.first
                .flatMap { String(data: $0.data, encoding: .utf8) }
        }
        detailText = strings.isEmpty ? payload.kind : strings.joined(separator: "\n\n")
    }

    private func deleteSelectedItem() {
        guard let id = selection else { return }
        if tab == .history {
            deleteHistoryItem(id: id)
        } else {
            pendingDelete = .saved(id)
        }
    }

    private func deleteHistoryItem(id: UUID) {
        let ids = history.map(\.id)
        if let index = ids.firstIndex(of: id) {
            if index + 1 < ids.count {
                selection = ids[index + 1]
            } else if index > 0 {
                selection = ids[index - 1]
            } else {
                selection = nil
            }
        }
        history.removeAll { $0.id == id }
        coordinator.deleteHistory(id: id)
    }

    private func editor(_ state: EditorState) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(state.isFolder ? "Nama folder" : "Item koleksi").font(.headline)
            TextField(state.isFolder ? "Nama" : "Judul", text: draftBinding(\.title))
            if !state.isFolder {
                Picker("Folder", selection: draftBinding(\.folderID)) {
                    ForEach(folders) { Text($0.name).tag($0.id) }
                }
                Toggle("Favorit", isOn: draftBinding(\.favorite))
                if state.editable {
                    Picker("Jenis", selection: draftBinding(\.mode)) {
                        Text("Teks").tag(WorkspaceContent.text)
                        Text("Tautan").tag(WorkspaceContent.link)
                        Text("Template statis").tag(WorkspaceContent.template)
                    }
                    TextEditor(text: draftBinding(\.text))
                        .frame(height: 90)
                        .accessibilityLabel("Isi item")
                }
                TextField("Catatan opsional", text: draftBinding(\.note), axis: .vertical)
                    .lineLimit(1...3)
            }
            if coordinator.workspaceDismissRequested || confirmEditorDiscard {
                Text("Buang perubahan yang belum disimpan?").font(.callout)
                PanelActionRow {
                    Button("Lanjut edit") {
                        coordinator.cancelWorkspaceDismiss()
                        confirmEditorDiscard = false
                    }
                    Button("Buang perubahan", role: .destructive) {
                        let close = coordinator.workspaceDismissRequested
                        endEditor()
                        if close { coordinator.requestPanelClose() }
                    }
                }
            } else {
                HStack {
                    Button("Simpan", systemImage: "checkmark") { saveEditor(state) }
                        .buttonStyle(.borderedProminent)
                        .disabled(action != nil)
                    Button("Batal") {
                        if state.dirty { confirmEditorDiscard = true } else { endEditor() }
                    }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .disabled(action != nil)
    }

    private func draftBinding<Value>(_ path: WritableKeyPath<SavedDraft, Value>) -> Binding<Value> {
        Binding(get: { (edit?.draft ?? SavedDraft())[keyPath: path] },
                set: { value in
                    edit?.draft[keyPath: path] = value
                    coordinator.workspaceHasUnsavedChanges = edit?.dirty == true
                })
    }

    private var visibleIDs: [UUID] { tab == .history ? history.map(\.id) : saved.map(\.id) }

    private func fetch(_ request: SearchKey, from offset: Int, replacing: Bool) async throws {
        guard let repo = coordinator.workspaceRepository else { return }
        if replacing {
            history = []
            saved = []
        }
        var offset: Int? = offset
        var found = 0
        repeat {
            guard let current = offset else { break }
            try Task.checkCancellation()
            if request.tab == .history {
                let page = try await repo.searchHistory(request.query, offset: current)
                try Task.checkCancellation()
                let seen = Set(history.map(\.id))
                let new = page.rows.filter { !seen.contains($0.id) }
                history += new
                found += new.count
                offset = page.nextOffset
            } else {
                let page = try await repo.searchSaved(request.query, offset: current, folderID: request.scope.folderID,
                                                      filterFolder: request.scope != .all, favorites: request.favorites,
                                                      sortByName: request.alphabetical)
                try Task.checkCancellation()
                let seen = Set(saved.map(\.id))
                let new = page.rows.filter { !seen.contains($0.id) }
                saved += new
                found += new.count
                offset = page.nextOffset
            }
            if !visibleIDs.contains(where: { $0 == selection }) { selection = visibleIDs.first }
            await Task.yield()
        } while offset != nil && found < (isExpanded ? 48 : 32)
        try Task.checkCancellation()
        nextOffset = offset
    }

    private func loadMore() {
        guard !isLoading, let offset = nextOffset else { return }
        let request = key
        isLoading = true
        loadingMore = Task {
            do { try await fetch(request, from: offset, replacing: false) }
            catch { if !Task.isCancelled { message = errorMessage(error) } }
            if !Task.isCancelled { isLoading = false }
        }
    }

    private func quickPreviewView(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button("Kembali", systemImage: "chevron.left") {
                    closePreview()
                }
                .focusable(false)
                .controlSize(.small)
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                .help("Kembali ke daftar (Spasi atau Esc)")

                Spacer()

                if selection != nil {
                    Button("Salin", systemImage: "doc.on.doc") {
                        copySelection(pasteWhenEnabled: !isExpanded)
                    }
                    .focusable(false)
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .help("Salin item ini (Enter)")
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let previewImage {
                        Image(decorative: previewImage, scale: 1)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: isExpanded ? 340 : 210)
                            .accessibilityLabel("Pratinjau gambar")
                    }
                    Text(text)
                        .font(.callout)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($previewFocused)
        .onAppear {
            Task { @MainActor in previewFocused = true }
        }
        .onKeyPress(.space) { closePreview(); return .handled }
        .onKeyPress(.escape) { closePreview(); return .handled }
        .onKeyPress(.return) { copySelection(pasteWhenEnabled: !isExpanded); return .handled }
    }

    private func closePreview() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
            preview = nil
            previewImage = nil
        }
        focusListSoon()
    }

    private func toggleSpacePreview() {
        if preview != nil {
            closePreview()
            return
        }
        guard let id = selection else { return }
        showPreview(id: id, forceFullView: true)
    }

    private func focusListSoon() {
        Task { @MainActor in
            listFocused = true
        }
    }

    private var gridColumns: Int {
        let minWidth: CGFloat = isExpanded ? 156 : 126
        let spacing: CGFloat = isExpanded ? 10 : 7
        return WorkspaceGridNavigation.columnCount(availableWidth: max(0, gridWidth - 4),
                                                   minimumCardWidth: minWidth,
                                                   spacing: spacing)
    }

    private func moveSelection(_ direction: WorkspaceGridDirection) {
        let ids = visibleIDs
        guard !ids.isEmpty else { return }
        let currentIndex = selection.flatMap { ids.firstIndex(of: $0) }
        if let next = WorkspaceGridNavigation.nextIndex(current: currentIndex,
                                                      direction: direction,
                                                      count: ids.count,
                                                      columns: gridColumns) {
            selection = ids[next]
        }
        listFocused = true
    }

    private func copySelection(pasteWhenEnabled: Bool) {
        guard let selection else { return }
        copyItem(selection, pasteWhenEnabled: pasteWhenEnabled)
    }

    private func copyItem(_ id: UUID, pasteWhenEnabled: Bool) {
        if tab == .history {
            guard action == nil else { return }
            if let copy = coordinator.copyHistory(id: id, pasteWhenEnabled: pasteWhenEnabled) {
                action = Task { await copy.value; action = nil }
            } else {
                message = "Periksa izin clipboard sebelum menyalin riwayat."
            }
        } else {
            perform(refresh: false, success: "Disalin ke clipboard.") { _ in try await coordinator.copySaved(id: id, pasteWhenEnabled: pasteWhenEnabled) }
        }
    }

    private func addHistory(_ row: HistoryEntry, favorite: Bool) {
        let suggestion = String(row.preview.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        perform(refresh: false) { repo in
            folders = try await repo.folders()
            try Task.checkCancellation()
            begin(.history(row.id), draft: SavedDraft(title: suggestion.isEmpty ? row.kind : suggestion,
                                                     favorite: favorite), editable: false)
        }
    }

    private func begin(_ origin: EditorOrigin, draft: SavedDraft = SavedDraft(), editable: Bool = true) {
        message = nil
        preview = nil
        previewImage = nil
        confirmEditorDiscard = false
        coordinator.workspaceEditorOpen = true
        edit = EditorState(origin: origin, original: draft, draft: draft, editable: editable)
    }

    private func endEditor() {
        edit = nil
        confirmEditorDiscard = false
        coordinator.workspaceEditorOpen = false
        coordinator.workspaceHasUnsavedChanges = false
        coordinator.cancelWorkspaceDismiss()
        listFocused = true
    }

    private func openEditor(id: UUID) {
        perform(refresh: false) { repo in
            let editor = try await repo.editor(id: id)
            try Task.checkCancellation()
            begin(.saved(id), draft: editor.draft, editable: editor.canEditContent)
        }
    }

    private func saveEditor(_ state: EditorState) {
        perform(success: "Perubahan disimpan.") { repo in
            switch state.origin {
            case .new: try await repo.saveDraft(state.draft)
            case .saved(let id): try await repo.saveDraft(state.draft, id: id)
            case .history(let id): _ = try await repo.saveHistory(id: id, draft: state.draft)
            case .clipboard(let payload): try await repo.saveDraft(state.draft, source: payload)
            case .folder(let id): try await repo.saveFolder(name: state.draft.title, id: id)
            }
            try Task.checkCancellation()
            endEditor()
        }
    }

    private func showPreview(id: UUID, forceFullView: Bool = false) {
        if isExpanded && !forceFullView {
            selection = id
            return
        }
        let selectedTab = tab
        perform(refresh: false) { repo in
            let isImage = selectedTab == .history
                ? history.first(where: { $0.id == id })?.kind == "Gambar"
                : saved.first(where: { $0.id == id })?.kind == "Gambar"
            if isImage {
                let image: CGImage?
                if selectedTab == .history {
                    image = await coordinator.thumbnail(id: id, size: 256)
                } else {
                    image = try? await repo.collectionThumbnail(id: id, size: 256)
                }
                try Task.checkCancellation()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
                    previewImage = image
                    preview = image == nil ? "Pratinjau gambar tidak tersedia." : "Gambar"
                }
                return
            }

            let payload = try await (selectedTab == .history ? repo.historyPayload(id: id) : repo.collectionPayload(id: id))
            try Task.checkCancellation()
            let strings = payload.items.compactMap { item in
                let textTypes = ["public.utf8-plain-text", "public.utf8-tab-separated-values-text", "public.url"]
                return textTypes.lazy.compactMap { type in item.first { $0.type == type } }.first
                    .flatMap { String(data: $0.data, encoding: .utf8) }
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
                preview = strings.isEmpty ? payload.kind : strings.joined(separator: "\n\n")
            }
        }
    }

    private func perform(refresh: Bool = true, success: String? = nil,
                         _ work: @escaping @MainActor (LocalRepository) async throws -> Void) {
        guard action == nil, let repo = coordinator.workspaceRepository else { return }
        message = nil
        action = Task {
            defer { if !Task.isCancelled { action = nil } }
            do {
                try await work(repo)
                try Task.checkCancellation()
                message = success
                if refresh { change += 1 }
            } catch {
                if !Task.isCancelled { message = errorMessage(error) }
            }
        }
    }

    private func pasteMessage(_ notice: DirectPaste.Notice) -> LocalizedStringKey {
        switch notice {
        case .permissionMissing: "Izin Aksesibilitas belum tersedia. Item tetap disalin."
        case .secureInput: "Input aman aktif. Item tetap disalin."
        case .unavailableTarget: "Aplikasi tujuan tidak aktif. Item tetap disalin."
        case .clipboardChanged: "Clipboard berubah sebelum paste. Pilih item lagi."
        case .sent: "Perintah paste dikirim."
        }
    }

    private func errorMessage(_ error: Error) -> String {
        switch error {
        case WorkspaceFailure.invalidTitle: "Judul harus berisi 1–120 karakter."
        case WorkspaceFailure.invalidFolder: "Nama folder harus berisi 1–60 karakter."
        case WorkspaceFailure.duplicateFolder: "Nama folder sudah digunakan."
        case WorkspaceFailure.invalidText: "Isi teks kosong atau melebihi batas ukuran."
        case WorkspaceFailure.invalidLink: "Masukkan tautan HTTP atau HTTPS yang valid."
        case WorkspaceFailure.noteTooLong: "Catatan terlalu panjang."
        case WorkspaceFailure.folderChanged: "Jumlah item berubah. Buka ulang konfirmasi."
        case WorkspaceFailure.quota: "Koleksi mencapai kuota. Hapus item yang sudah tidak diperlukan."
        case WorkspaceFailure.protectedClipboard: "Clipboard tidak berisi gambar yang dapat diimpor. Periksa izin di macOS."
        default: "Operasi gagal. Penyimpanan atau item mungkin tidak tersedia."
        }
    }
}

struct RecordingControlButton: View {
    let coordinator: AppCoordinator
    @State private var showingControlPopover = false

    var body: some View {
        Button {
            showingControlPopover.toggle()
        } label: {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(iconColor)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(statusTooltip)
        .accessibilityLabel(statusTooltip)
        .popover(isPresented: $showingControlPopover, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 9) {
                Label(statusTooltip, systemImage: iconName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(iconColor)

                if coordinator.isCapturing {
                    Button("Jeda riwayat", systemImage: "pause") {
                        coordinator.setPaused(true)
                    }
                    .buttonStyle(.bordered)
                    .tint(.orange)
                } else if coordinator.isPaused {
                    Button(coordinator.automaticCapture ? "Lanjutkan perekaman" : "Siapkan kembali riwayat", systemImage: "play") {
                        coordinator.setPaused(false)
                    }
                    .buttonStyle(.borderedProminent)
                } else if coordinator.monitoringReadiness == .ready {
                    Toggle("Simpan gambar", isOn: Binding(get: { coordinator.savesImages },
                                                            set: coordinator.setSavesImages))
                }

                Toggle("Rekam otomatis", isOn: Binding(get: { coordinator.automaticCapture },
                                                       set: coordinator.setAutomaticCapture))
                Text("ClipDesk tidak dapat memastikan aplikasi asal. Perekaman dilanjutkan saat dibuka atau bangun.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Divider()
                HStack {
                    Button("Periksa izin", systemImage: "checkmark.shield") { coordinator.checkPermission() }
                    if coordinator.permission == .requiresUserAction && coordinator.security == .ready {
                        Button("Minta izin") { coordinator.requestClipboardPermission() }
                    }
                    Spacer()
                    Button("Cabut", systemImage: "hand.raised") {
                        showingControlPopover = false
                        coordinator.choose(.collectionsOnly)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(12)
            .frame(width: 270)
        }
    }

    private var iconName: String {
        if coordinator.isCapturing { return "record.circle.fill" }
        switch coordinator.monitoringReadiness {
        case .paused: return "pause.circle.fill"
        case .permissionDenied, .awaitingPermission: return "hand.raised.circle"
        default: return "record.circle"
        }
    }

    private var iconColor: Color {
        if coordinator.isCapturing { return .green }
        switch coordinator.monitoringReadiness {
        case .paused, .awaitingPermission: return .orange
        case .permissionDenied: return .red
        default: return .secondary
        }
    }

    private var statusTooltip: String {
        if coordinator.isCapturing { return "Perekaman aktif" }
        switch coordinator.monitoringReadiness {
        case .paused: return "Perekaman dijeda"
        case .permissionDenied: return "Izin clipboard ditolak"
        case .awaitingPermission: return "Izin clipboard perlu diperiksa"
        case .sessionInactive: return "Sesi macOS tidak aktif"
        case .notConsented: return "Riwayat belum diizinkan"
        case .securityUnavailable: return "Penyimpanan belum siap"
        case .ready: return "Perekaman siap dimulai"
        case .stopped: return "Perekaman berhenti"
        }
    }
}

private struct WorkspaceThumbnail: View {
    var id: UUID
    var saved: Bool
    var coordinator: AppCoordinator
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: 28, height: 28)
        .accessibilityHidden(true)
        .task(id: id) {
            if saved, let repo = coordinator.workspaceRepository {
                let loaded = try? await repo.collectionThumbnail(id: id)
                if !Task.isCancelled { image = loaded }
            } else {
                let loaded = await coordinator.thumbnail(id: id)
                if !Task.isCancelled { image = loaded }
            }
        }
        .onDisappear { image = nil }
    }
}
