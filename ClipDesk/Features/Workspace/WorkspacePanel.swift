import SwiftUI

enum WorkspaceTab: String, CaseIterable, Identifiable {
    case history = "Riwayat"
    case saved = "Koleksi"
    case tasks = "Tugas"
    var id: Self { self }
}

struct WorkspacePanel: View {
    var coordinator: AppCoordinator
    var tab: WorkspaceTab
    var directPaste: DirectPaste
    var clearHistory: () -> Void
    @FocusState private var searchFocused: Bool
    @FocusState private var listFocused: Bool

    @State private var query = ""
    @State private var filter: WorkspaceFilter = .all
    @State private var scope: FolderScope = .all
    @State private var favorites = false
    @State private var alphabetical = false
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
    @State private var confirmEditorDiscard = false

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

    private var key: SearchKey {
        SearchKey(tab: tab, query: WorkspaceQuery(query, filter: filter), scope: scope, favorites: favorites,
                  alphabetical: alphabetical, change: change, historyRevision: tab == .history ? coordinator.historyRevision : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let edit {
                ScrollView { editor(edit) }
            } else if let preview {
                VStack(alignment: .leading, spacing: 8) {
                    Button("Kembali ke daftar", systemImage: "chevron.left") {
                        self.preview = nil
                        previewImage = nil
                        searchFocused = true
                    }
                        .keyboardShortcut(.cancelAction)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if let previewImage {
                                Image(decorative: previewImage, scale: 1)
                                    .resizable().scaledToFit().frame(maxHeight: 172)
                                    .accessibilityLabel("Pratinjau gambar")
                            }
                            Text(preview).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(height: 205)
                }
            } else {
                searchBar
                if tab == .saved { collectionActions }
                results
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
        .onAppear { searchFocused = true }
        .onChange(of: tab) { _, _ in
            query = ""
            filter = .all
            selection = nil
            preview = nil
            previewImage = nil
            searchFocused = edit == nil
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
                Button("Hapus item", role: .destructive) { perform { try await $0.deleteSaved(id: id) } }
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

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Cari \(tab.rawValue.lowercased())", text: $query)
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onKeyPress(.downArrow) { moveSelection(1); return .handled }
                .onKeyPress(.upArrow) { moveSelection(-1); return .handled }
                .onKeyPress(.escape) { coordinator.requestPanelClose(); return .handled }
                .onSubmit { copySelection(pasteWhenEnabled: true) }
            Picker("Jenis", selection: $filter) {
                ForEach(WorkspaceFilter.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
        .padding(6)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        .background {
            Button("Fokus pencarian") { searchFocused = true }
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
            Button("Tutup panel") { coordinator.requestPanelClose() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    private var collectionActions: some View {
        HStack(spacing: 8) {
            Picker("Folder", selection: $scope) {
                Text("Semua folder").tag(FolderScope.all)
                ForEach(folders) { folder in
                    Text(folder.name).tag(folder.id.map(FolderScope.folder) ?? .general)
                }
            }
            .labelsHidden()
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
            .tint(.blue)
            .help("Tambah item koleksi")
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
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8)], spacing: 8) {
                        if tab == .history {
                            ForEach(history) { row in
                                resultRow(id: row.id, title: row.isAvailable ? row.preview : "File riwayat tidak tersedia",
                                          subtitle: row.kind, favorite: false, thumbnail: row.hasThumbnail, isImage: row.kind == "Gambar",
                                          available: row.isAvailable) {
                                    Button("Pratinjau") { showPreview(id: row.id) }
                                    Button("Simpan ke koleksi…") { addHistory(row, favorite: false) }
                                    Button("Simpan sebagai favorit…") { addHistory(row, favorite: true) }
                                    Button("Hapus dari riwayat", role: .destructive) { coordinator.deleteHistory(id: row.id); change += 1 }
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
                                    Button("Hapus…", role: .destructive) { pendingDelete = .saved(row.id) }
                                }
                                .id(row.id)
                            }
                        }
                    }
                }
                .padding(2)
            }
            .frame(maxHeight: .infinity)
            .layoutPriority(-1)
            .focusable()
            .focused($listFocused)
            .onKeyPress(.upArrow) { moveSelection(-1); return .handled }
            .onKeyPress(.downArrow) { moveSelection(1); return .handled }
            .onKeyPress(.return) { copySelection(pasteWhenEnabled: true); return .handled }
            .onKeyPress(.escape) { coordinator.requestPanelClose(); return .handled }
            .onChange(of: selection) { _, value in if let value { scrolling.scrollTo(value) } }
        }
    }

    private func resultRow<MenuContent: View>(id: UUID, title: String, subtitle: String, favorite: Bool,
                                              thumbnail: Bool, isImage: Bool, available: Bool,
                                              @ViewBuilder menu: () -> MenuContent) -> some View {
        let shades: [Color] = [.yellow, .teal, .purple, .orange, .blue, .pink]
        let paper = shades[Int(id.uuid.0) % shades.count]
        return ZStack(alignment: .topTrailing) {
            Button {
                selection = id
                copyItem(id, pasteWhenEnabled: true)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: thumbnail ? "photo" : "note.text")
                        if favorite { Image(systemName: "star.fill").accessibilityLabel("Favorit") }
                    }
                    .font(.caption)
                    HStack(spacing: 5) {
                        if thumbnail { WorkspaceThumbnail(id: id, saved: tab == .saved, coordinator: coordinator) }
                        Text(title).font(.callout.weight(.medium)).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 82)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!available || action != nil)
            .help(subtitle)
            .accessibilityValue(subtitle)
            .accessibilityHint(directPaste.isEnabled ? "Paste ke aplikasi tujuan" : "Salin ke clipboard")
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
        .background(paper.opacity(0.30))
        .overlay(alignment: .bottomTrailing) {
            Path { path in
                path.move(to: CGPoint(x: 0, y: 12))
                path.addLine(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: 12, y: 0))
                path.closeSubpath()
            }
            .fill(paper.opacity(0.8))
            .frame(width: 12, height: 12)
            .allowsHitTesting(false)
        }
        .clipShape(.rect(cornerRadius: 5))
        .overlay {
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(selection == id ? Color.accentColor : .clear, lineWidth: 2)
                .allowsHitTesting(false)
        }
    }

    private var footer: some View {
        PanelActionRow {
            Button("Salin", systemImage: "doc.on.doc") { copySelection(pasteWhenEnabled: false) }
                .labelStyle(.iconOnly)
                .help("Salin pilihan")
                .buttonStyle(.borderedProminent)
                .disabled(selection == nil)
            if nextOffset != nil {
                Button("Lihat lagi", action: loadMore).disabled(isLoading)
            }
            Spacer(minLength: 0).frame(maxHeight: 0)
            if tab == .history {
                Button(role: .destructive, action: clearHistory) {
                    Label("Hapus riwayat…", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .labelStyle(.iconOnly)
                .help("Hapus riwayat…")
            }
        }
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
        } while offset != nil && found < 32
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

    private func moveSelection(_ direction: Int) {
        let ids = visibleIDs
        guard !ids.isEmpty else { return }
        let position = selection.flatMap { ids.firstIndex(of: $0) }
        selection = ids[min(ids.count - 1, max(0, position.map { $0 + direction } ?? 0))]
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
        searchFocused = true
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

    private func showPreview(id: UUID) {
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
                previewImage = image
                preview = image == nil ? "Pratinjau gambar tidak tersedia." : "Gambar"
                return
            }

            let payload = try await (selectedTab == .history ? repo.historyPayload(id: id) : repo.collectionPayload(id: id))
            try Task.checkCancellation()
            let strings = payload.items.compactMap { item in
                let textTypes = ["public.utf8-plain-text", "public.utf8-tab-separated-values-text", "public.url"]
                return textTypes.lazy.compactMap { type in item.first { $0.type == type } }.first
                    .flatMap { String(data: $0.data, encoding: .utf8) }
            }
            preview = strings.isEmpty ? payload.kind : strings.joined(separator: "\n\n")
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
        .frame(width: 30, height: 30)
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
