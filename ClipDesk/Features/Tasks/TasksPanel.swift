import SwiftUI

struct TasksPanel: View {
    let coordinator: AppCoordinator

    @State private var tasks: [WorkTask] = []
    @State private var todayOnly = true
    @State private var statusFilter: WorkTask.Status?
    @State private var draft = WorkTask()
    @State private var original = WorkTask()
    @State private var creating = false
    @State private var editing = false
    @State private var loading = true
    @State private var operation: Task<Void, Never>?
    @State private var message: String?
    @State private var pendingDeletion: WorkTask?
    @State private var confirmDiscard = false

    private var dayTasks: [WorkTask] {
        todayOnly ? tasks.filter { Calendar.current.isDateInToday($0.date) } : tasks
    }

    private var visibleTasks: [WorkTask] {
        dayTasks.filter { statusFilter == nil || $0.status == statusFilter }.sorted {
            if $0.status.isClosed != $1.status.isClosed { return !$0.status.isClosed }
            if $0.priority != $1.priority { return $0.priority.rawValue < $1.priority.rawValue }
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if editing {
                editor
            } else {
                toolbar
                if loading {
                    ProgressView().controlSize(.small)
                } else if message != nil && tasks.isEmpty {
                    Button("Muat ulang", systemImage: "arrow.clockwise") { perform(apply: { tasks = $0 }) { try await $0.workTasks() } }
                } else if visibleTasks.isEmpty {
                    ContentUnavailableView("Belum ada tugas", systemImage: "checklist")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(visibleTasks) { row($0) }
                        }
                    }
                }
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task {
            guard let repo = coordinator.workspaceRepository else { return }
            defer { loading = false }
            do { tasks = try await repo.workTasks() }
            catch where Task.isCancelled {}
            catch { message = errorText(error) }
        }
        .onChange(of: draft) { _, value in
            if editing { coordinator.workspaceHasUnsavedChanges = value != original }
        }
        .onChange(of: coordinator.workspaceDismissRequested) { _, requested in
            if editing && requested { confirmDiscard = true }
        }
        .onDisappear {
            operation?.cancel()
            coordinator.workspaceEditorOpen = false
            coordinator.workspaceHasUnsavedChanges = false
            coordinator.cancelWorkspaceDismiss()
        }
        .confirmationDialog("Buang perubahan tugas?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Buang perubahan", role: .destructive) {
                let close = coordinator.workspaceDismissRequested
                closeEditor()
                if close { coordinator.requestPanelClose() }
            }
            Button("Lanjut edit", role: .cancel) { coordinator.cancelWorkspaceDismiss() }
        }
        .alert("Hapus tugas?", isPresented: Binding(get: { pendingDeletion != nil }, set: {
            if !$0 { pendingDeletion = nil }
        }), presenting: pendingDeletion) { task in
            Button("Hapus", role: .destructive) {
                perform(apply: { tasks.removeAll { $0.id == task.id } }) { repo in
                    try await repo.deleteWorkTask(id: task.id)
                }
            }
            Button("Batal", role: .cancel) {}
        } message: { task in
            Text(task.title)
        }
    }

    private var toolbar: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Picker("Tanggal", selection: $todayOnly) {
                    Text("Hari ini").tag(true)
                    Text("Semua").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Spacer(minLength: 4)
                Button("Tambah tugas", systemImage: "plus") { openEditor(nil) }
                    .labelStyle(.iconOnly)
                    .help("Tambah tugas")
                    .buttonStyle(.borderedProminent)
                    .disabled(loading || operation != nil)
            }
            HStack {
                let done = dayTasks.count { $0.status == .done }
                Label("\(done)/\(dayTasks.count) selesai", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Picker("Filter status", selection: $statusFilter) {
                    Text("Semua status").tag(nil as WorkTask.Status?)
                    ForEach(WorkTask.Status.allCases) { Text($0.label).tag(Optional($0)) }
                }
                .labelsHidden()
                .fixedSize()
            }
        }
    }

    private func row(_ task: WorkTask) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Button(task.status == .done ? "Buka kembali tugas" : "Tandai selesai", systemImage: task.status.icon) {
                changeStatus(task, to: task.status == .done ? .todo : .done)
            }
            .labelStyle(.iconOnly)
            .help(task.status == .done ? "Buka kembali tugas" : "Tandai selesai")
            .buttonStyle(.borderless)
            .foregroundStyle(task.status == .done ? Color.green : .secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.callout.weight(.semibold))
                    .strikethrough(task.status == .done)
                if !task.note.isEmpty {
                    Text(task.note).font(.caption).lineLimit(2)
                }
                Text("\(task.status.label) · \(task.priority.label) · \(task.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu("Aksi tugas", systemImage: "ellipsis") {
                Picker("Status", selection: Binding(get: { task.status }, set: { changeStatus(task, to: $0) })) {
                    ForEach(WorkTask.Status.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                }
                Button("Edit tugas", systemImage: "pencil") { openEditor(task) }
                Button("Hapus tugas…", systemImage: "trash", role: .destructive) { pendingDeletion = task }
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Aksi tugas")
        }
        .padding(9)
        .background(color(for: task).opacity(0.19), in: RoundedRectangle(cornerRadius: 8))
        .disabled(operation != nil)
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 9) {
                Text(creating ? "Tugas baru" : "Edit tugas").font(.headline)
                TextField("Judul tugas", text: $draft.title)
                TextField("Catatan singkat", text: $draft.note, axis: .vertical).lineLimit(2...4)
                DatePicker("Tanggal", selection: $draft.date, displayedComponents: .date)
                Picker("Prioritas", selection: $draft.priority) {
                    ForEach(WorkTask.Priority.allCases) { Text($0.label).tag($0) }
                }
                Picker("Status", selection: $draft.status) {
                    ForEach(WorkTask.Status.allCases) { Text($0.label).tag($0) }
                }
                HStack {
                    Button("Simpan", systemImage: "checkmark") {
                        save(draft, creating: creating, fromEditor: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Batal") {
                        if coordinator.workspaceHasUnsavedChanges { confirmDiscard = true }
                        else { closeEditor() }
                    }
                    .keyboardShortcut(.cancelAction)
                }
            }
            .padding(2)
            .disabled(operation != nil)
        }
    }

    private func color(for task: WorkTask) -> Color {
        if task.status == .done { return .green }
        if task.status == .canceled { return .gray }
        switch task.priority {
        case .high: return .orange
        case .normal: return .indigo
        case .low: return .teal
        }
    }

    private func openEditor(_ task: WorkTask?) {
        let initial = task ?? WorkTask()
        original = initial
        draft = initial
        creating = task == nil
        message = nil
        editing = true
        coordinator.workspaceEditorOpen = true
        coordinator.workspaceHasUnsavedChanges = false
    }

    private func closeEditor() {
        editing = false
        message = nil
        coordinator.workspaceEditorOpen = false
        coordinator.workspaceHasUnsavedChanges = false
        coordinator.cancelWorkspaceDismiss()
    }

    private func changeStatus(_ task: WorkTask, to status: WorkTask.Status) {
        var updated = task
        updated.status = status
        save(updated, creating: false, fromEditor: false)
    }

    private func save(_ task: WorkTask, creating: Bool, fromEditor: Bool) {
        perform(apply: { saved in
            if let index = tasks.firstIndex(where: { $0.id == saved.id }) {
                tasks[index] = saved
            } else {
                tasks.append(saved)
            }
            if fromEditor {
                if !Calendar.current.isDateInToday(saved.date) { todayOnly = false }
                statusFilter = nil
                closeEditor()
            }
        }) { repo in
            try await repo.saveWorkTask(task, creating: creating)
        }
    }

    private func perform<Result: Sendable>(apply: @escaping @MainActor (Result) -> Void,
                                            _ action: @escaping @Sendable (LocalRepository) async throws -> Result) {
        guard operation == nil, let repo = coordinator.workspaceRepository else { return }
        message = nil
        operation = Task {
            defer { operation = nil }
            do {
                let result = try await action(repo)
                try Task.checkCancellation()
                apply(result)
            } catch where Task.isCancelled {}
            catch { message = errorText(error) }
        }
    }

    private func errorText(_ error: Error) -> String {
        switch error {
        case WorkTaskFailure.invalidTitle: "Judul harus berisi 1–120 karakter."
        case WorkTaskFailure.noteTooLong: "Catatan maksimal 1.000 karakter."
        case WorkTaskFailure.quota: "Batas penyimpanan 1.000 tugas tercapai."
        default: "Tugas tidak dapat diakses atau disimpan. Coba lagi."
        }
    }
}
