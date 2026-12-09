import CoreGraphics
import Foundation
import Observation

@Observable
@MainActor
final class AppCoordinator {
    enum Consent: String {
        case undecided
        case history
        case collectionsOnly
    }

    enum SecurityReadiness: Equatable {
        case unchecked
        case checking
        case ready
        case keychainUnavailable(Int32)
        case missingKey
        case storageUnavailable
        case corruptData
        case resetPending
        case resetting
    }

    enum Permission: Equatable {
        case unchecked
        case requiresUserAction
        case allowed
        case denied
    }

    enum MonitoringReadiness: Equatable {
        case stopped
        case sessionInactive
        case notConsented
        case paused
        case permissionDenied
        case securityUnavailable
        case awaitingPermission
        case ready
    }

    nonisolated static let consentKey = "clipdesk.captureConsent"
    static let pauseKey = "clipdesk.manualPause"
    private static let automaticCaptureKey = "clipdesk.automaticCapture"
    static let imagesKey = "clipdesk.saveImages"
    private static let pauseUntilKey = "clipdesk.pauseUntil"
    private static let daysKey = "clipdesk.historyDays"
    private static let countKey = "clipdesk.historyCount"
    private static let quotaKey = "clipdesk.historyQuotaMiB"
    private static let appearanceKey = "clipdesk.appearance"
    private static let closeCopyKey = "clipdesk.closeAfterCopy"
    private static let heuristicsKey = "clipdesk.sensitiveHeuristics"
    private static let resetIntentKey = "clipdesk.resetInProgress"

    enum SessionBlock: Hashable { case sleep, display, inactive }
    private(set) var sessionBlocks: Set<SessionBlock> = [] { didSet { statusDidChange?() } }
    private(set) var pause: ManualPause = .none
    private(set) var historyPreferences = HistoryPreferences()
    private(set) var appearance: AppAppearance = .system { didSet { statusDidChange?() } }
    private(set) var closeAfterCopy = true
    private(set) var sensitiveHeuristics = true
    private(set) var excludedApplications: Set<String> = []
    private(set) var resetting = false

    @ObservationIgnored private var pauseTask: Task<Void, Never>?
    @ObservationIgnored private var resumeAfterTimedPause = false
    @ObservationIgnored private var resetTask: Task<Void, Never>?

    private(set) var consent: Consent { didSet { statusDidChange?() } }
    private(set) var isPaused: Bool { didSet { statusDidChange?() } }
    private(set) var security: SecurityReadiness = .unchecked { didSet { statusDidChange?() } }
    private(set) var permission: Permission = .unchecked { didSet { statusDidChange?() } }
    private(set) var isRunning = false { didSet { statusDidChange?() } }

    private(set) var isCapturing = false { didSet { statusDidChange?() } }
    private(set) var history: [HistoryEntry] = []
    private(set) var historyNotice: HistoryNotice?

    enum HistoryNotice { case copied, copyFailed, full, diskFull, unavailable }
    private(set) var automaticCapture = false
    private(set) var savesImages: Bool
    private(set) var workspaceDismissRequested = false

    @ObservationIgnored var closePanel: (() -> Void)?
    @ObservationIgnored var scheduleDirectPaste: ((@escaping @MainActor () -> Bool) -> Bool)?
    var workspaceHasUnsavedChanges = false
    var workspaceEditorOpen = false
    private(set) var workspaceSession = UUID()
    private(set) var historyRevision = UUID()

    var workspaceRepository: LocalRepository? {
        panelVisible && sessionBlocks.isEmpty && security == .ready ? repository : nil
    }

    func allowPanelClose() -> Bool {
        guard workspaceHasUnsavedChanges else { return true }
        workspaceDismissRequested = true
        return false
    }

    func cancelWorkspaceDismiss() { workspaceDismissRequested = false }

    func requestPanelClose() {
        if allowPanelClose() { closePanel?() }
    }

    @ObservationIgnored private var monitorTask: Task<Void, Never>?
    @ObservationIgnored private var panelTask: Task<Void, Never>?
    @ObservationIgnored private var engine: ClipboardEngine?
    private var popoverVisible = false
    private var expandedVisible = false
    private var panelVisible: Bool { popoverVisible || expandedVisible }

    @ObservationIgnored var statusDidChange: (() -> Void)?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var repository: LocalRepository?

    private let defaults: UserDefaults
    private let openStore: @Sendable (HistoryLimits) async throws -> LocalRepository
    private let eraseStore: (@Sendable () async throws -> Void)?
    private let now: @MainActor () -> Date
    private let makeClipboard: (@MainActor () -> any ClipboardBoard)?
    private let frontmost: @MainActor () -> String?
    private let requestPermission: @MainActor () -> Void
    private let inspectPermission: @MainActor () -> Permission

    init(defaults: UserDefaults, openStore: @escaping @Sendable (HistoryLimits) async throws -> LocalRepository,
         eraseStore: (@Sendable () async throws -> Void)? = nil,
         now: @escaping @MainActor () -> Date = Date.init,
         makeClipboard: (@MainActor () -> any ClipboardBoard)? = nil,
         frontmost: @escaping @MainActor () -> String? = { nil },
         requestPermission: @escaping @MainActor () -> Void = {},
         inspectPermission: @escaping @MainActor () -> Permission) {
        self.defaults = defaults
        self.openStore = openStore
        self.eraseStore = eraseStore
        self.now = now
        self.inspectPermission = inspectPermission
        self.requestPermission = requestPermission
        self.makeClipboard = makeClipboard
        self.frontmost = frontmost
        consent = defaults.string(forKey: Self.consentKey).flatMap(Consent.init(rawValue:)) ?? .undecided
        let restoredPause: ManualPause
        if let until = defaults.object(forKey: Self.pauseUntilKey) as? Date {
            restoredPause = until > now() ? .until(until) : .none
        } else {
            restoredPause = defaults.bool(forKey: Self.pauseKey) ? .untilResumed : .none
        }
        pause = restoredPause
        isPaused = restoredPause.isPaused(now: now())
        savesImages = defaults.object(forKey: Self.imagesKey) as? Bool ?? true
        closeAfterCopy = defaults.object(forKey: Self.closeCopyKey) as? Bool ?? true
        sensitiveHeuristics = defaults.object(forKey: Self.heuristicsKey) as? Bool ?? true
        appearance = defaults.string(forKey: Self.appearanceKey).flatMap(AppAppearance.init(rawValue:)) ?? .system
        historyPreferences = HistoryPreferences(days: defaults.integer(forKey: Self.daysKey),
                                                count: defaults.integer(forKey: Self.countKey),
                                                quotaMiB: defaults.integer(forKey: Self.quotaKey)).validated
        automaticCapture = consent == .history && defaults.bool(forKey: Self.automaticCaptureKey)
        if defaults.bool(forKey: Self.resetIntentKey) {
            consent = .undecided
            automaticCapture = false
            security = .resetPending
        }
    }

    var monitoringReadiness: MonitoringReadiness {
        guard isRunning else { return .stopped }
        guard sessionBlocks.isEmpty else { return .sessionInactive }
        guard consent == .history else { return .notConsented }
        guard !isPaused else { return .paused }
        guard permission != .denied else { return .permissionDenied }
        guard security == .ready else { return .securityUnavailable }
        return permission == .allowed ? .ready : .awaitingPermission
    }

    func start() {
        isRunning = true
        schedulePauseExpiry()
        resumeAutomaticCapture()
    }

    func stop() {
        stopCapture()
        resumeAfterTimedPause = false
        pauseTask?.cancel()
        pauseTask = nil
        popoverVisible = false
        expandedVisible = false
        clearWorkspaceIfHidden()
        isRunning = false
        loadTask?.cancel()
        loadTask = nil
        repository = nil
        security = .unchecked
        permission = .unchecked
    }

    func choose(_ choice: Consent) {
        guard isRunning, !resetting, security != .resetPending,
              choice != .undecided, choice != consent else { return }
        stopCapture()
        resumeAfterTimedPause = false
        defaults.set(choice.rawValue, forKey: Self.consentKey)
        permission = .unchecked
        consent = choice
        if choice != .history { setAutomaticCapture(false) }
        prepareStorageIfNeeded()
        refreshHistory()
    }

    func setPaused(_ paused: Bool) { setPause(paused ? .untilResumed : .none) }

    func setPause(_ mode: ManualPause) {
        guard isRunning, consent == .history else { return }
        if case .until = mode {
            resumeAfterTimedPause = isCapturing || resumeAfterTimedPause
        } else {
            resumeAfterTimedPause = false
        }
        updatePause(mode)
        if isPaused { stopCapture() }
        schedulePauseExpiry()
        resumeAutomaticCapture()
    }

    func setPause(minutes: Int) {
        setPause(.until(now().addingTimeInterval(Double(minutes) * 60)))
    }

    private func updatePause(_ mode: ManualPause) {
        pause = mode
        isPaused = mode.isPaused(now: now())
        if case .until(let date) = mode {
            defaults.set(date, forKey: Self.pauseUntilKey)
        } else {
            defaults.removeObject(forKey: Self.pauseUntilKey)
        }
        defaults.set(mode == .untilResumed, forKey: Self.pauseKey)
    }

    private func schedulePauseExpiry() {
        pauseTask?.cancel()
        pauseTask = nil
        guard isRunning, case .until(let until) = pause else { return }
        let delay = until.timeIntervalSince(now())
        if delay <= 0 { expireTimedPause(); return }
        pauseTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(min(delay, 3_600))) }
            catch { return }
            self?.schedulePauseExpiry()
        }
    }

    private func expireTimedPause() {
        let resume = resumeAfterTimedPause
        resumeAfterTimedPause = false
        updatePause(.none)
        if resume, sessionBlocks.isEmpty, consent == .history {
            reportPermission(inspectPermission())
            startCapture(allowUnknownSource: true)
        }
        resumeAutomaticCapture()
    }

    func suspendSession(_ reason: SessionBlock) {
        sessionBlocks.insert(reason)
        stopCapture()
        resumeAfterTimedPause = false
        permission = .unchecked
        popoverVisible = false
        expandedVisible = false
        clearWorkspaceIfHidden()
    }

    func resumeSession(_ reason: SessionBlock) {
        sessionBlocks.remove(reason)
        if sessionBlocks.isEmpty {
            schedulePauseExpiry()
            resumeAutomaticCapture()
        }
    }

    func reportPermission(_ result: Permission) {
        guard isRunning, consent == .history else { return }
        if result != .allowed {
            stopCapture()
            resumeAfterTimedPause = false
        }
        permission = result
    }

    func checkPermission() {
        guard isRunning, sessionBlocks.isEmpty, consent == .history else { return }
        reportPermission(inspectPermission())
        if automaticCapture { startCapture(allowUnknownSource: true) }
    }

    func requestClipboardPermission() {
        guard isRunning, sessionBlocks.isEmpty, consent == .history, security == .ready,
              permission == .requiresUserAction else { return }
        // Consult current OS state before making the one user-initiated metadata request.
        if inspectPermission() == .requiresUserAction { requestPermission() }
        checkPermission()
    }

    @discardableResult
    func prepareStorageIfNeeded() -> Task<Void, Never>? {
        guard security == .unchecked else { return loadTask }
        return retryStorage()
    }

    @discardableResult
    func retryStorage() -> Task<Void, Never>? {
        guard isRunning, !resetting, security != .resetPending, sessionBlocks.isEmpty,
              consent != .undecided else { return nil }
        if let loadTask { return loadTask }
        guard security != .ready else { return nil }

        security = .checking
        let limits = historyPreferences.limits
        let operation = Task { [weak self, openStore] in
            do {
                let repository = try await openStore(limits)
                let exclusions = try await repository.excludedApplications()
                guard !Task.isCancelled, let self else { return }
                self.repository = repository
                self.excludedApplications = exclusions
                self.security = .ready
                self.loadTask = nil
                self.refreshHistory()
                self.resumeAutomaticCapture()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.security = Self.readiness(for: error)
                self.loadTask = nil
            }
        }
        loadTask = operation
        return operation
    }

    func panelOpened() {
        popoverVisible = true
        prepareStorageIfNeeded()
        refreshHistory()
    }

    func panelClosed() {
        popoverVisible = false
        clearWorkspaceIfHidden()
    }

    func expandedOpened() {
        expandedVisible = true
        prepareStorageIfNeeded()
        refreshHistory()
    }

    func expandedClosed() {
        expandedVisible = false
        clearWorkspaceIfHidden()
    }

    private func clearWorkspaceIfHidden() {
        guard !panelVisible else { return }
        workspaceSession = UUID()
        workspaceHasUnsavedChanges = false
        workspaceEditorOpen = false
        workspaceDismissRequested = false
        panelTask?.cancel()
        panelTask = nil
        history.removeAll()
        historyNotice = nil
    }

    func setAutomaticCapture(_ enabled: Bool) {
        guard !enabled || (isRunning && consent == .history && !resetting) else { return }
        automaticCapture = enabled
        defaults.set(enabled, forKey: Self.automaticCaptureKey)
        if enabled { resumeAutomaticCapture() }
        else {
            resumeAfterTimedPause = false
            stopCapture()
        }
    }

    private func resumeAutomaticCapture() {
        guard automaticCapture, isRunning, !isCapturing, !isPaused, !resetting,
              sessionBlocks.isEmpty, consent == .history else { return }
        prepareStorageIfNeeded()
        guard security == .ready else { return }
        reportPermission(inspectPermission())
        startCapture(allowUnknownSource: true)
    }

    func startCapture(allowUnknownSource: Bool) {
        guard !isCapturing, allowUnknownSource, monitoringReadiness == .ready,
              let repository, let makeClipboard else { return }
        let usesHeuristics = sensitiveHeuristics
        let engine = ClipboardEngine(board: makeClipboard(), privacy: PrivacyPolicy(
            additionalExcludedBundleIDs: excludedApplications, allowsUnknownSource: true, sensitiveHeuristics: usesHeuristics
        ), savesImages: savesImages)
        engine.start()
        self.engine = engine
        isCapturing = true
        monitorTask = Task { [weak self] in
            let clock = ContinuousClock()
            var nextMaintenance = clock.now.advanced(by: .seconds(900))
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .milliseconds(500), tolerance: .milliseconds(100))
                } catch { return }
                guard let self, self.isCapturing, !Task.isCancelled else { return }
                let permission = self.inspectPermission()
                if permission != .allowed {
                    self.reportPermission(permission)
                    return
                }
                if clock.now >= nextMaintenance {
                    do {
                        try await repository.maintainHistory()
                        nextMaintenance = clock.now.advanced(by: .seconds(900))
                        if !Task.isCancelled { self.refreshHistory() }
                    } catch {
                        if !Task.isCancelled { self.handleHistoryFailure(error) }
                        return
                    }
                }
                guard !Task.isCancelled else { return }
                if let (payload, date) = engine.next(permission: true, frontmost: self.frontmost) {
                    do {
                        try await repository.capture(payload, at: date, sensitiveHeuristics: usesHeuristics)
                        guard !Task.isCancelled else { return }
                        self.refreshHistory()
                    } catch ClipboardFailure.invalidImage, ClipboardFailure.sensitiveContent {
                        continue
                    } catch StorageFailure.historyFull {
                        if !Task.isCancelled { self.historyNotice = .full }
                    } catch StorageFailure.diskFull {
                        guard !Task.isCancelled else { return }
                        self.historyNotice = .diskFull
                        self.stopCapture()
                        return
                    } catch {
                        if !Task.isCancelled { self.handleHistoryFailure(error) }
                        return
                    }
                }
            }
        }
    }

    func setSavesImages(_ enabled: Bool) {
        guard !isCapturing else { return }
        defaults.set(enabled, forKey: Self.imagesKey)
        savesImages = enabled
    }

    func thumbnail(id: UUID, size: Int = 64) async -> CGImage? {
        guard panelVisible, consent == .history, let repository else { return nil }
        // Missing or tampered optional previews display the same safe symbol.
        return try? await repository.thumbnail(id: id, size: size)
    }

    func stopCapture() {
        monitorTask?.cancel()
        monitorTask = nil
        engine?.stop()
        engine = nil
        isCapturing = false
    }

    @discardableResult
    func copyHistory(id: UUID, pasteWhenEnabled: Bool = false) -> Task<Void, Never>? {
        guard panelVisible, isRunning, sessionBlocks.isEmpty, consent == .history, security == .ready, permission == .allowed,
              let repository, let makeClipboard else { return nil }
        panelTask?.cancel()
        panelTask = Task { [weak self] in
            defer {
                if let self, !Task.isCancelled {
                    self.panelTask = nil
                    self.refreshHistory()
                }
            }
            do {
                let payload = try await repository.historyPayload(id: id)
                try Task.checkCancellation()
                guard let self, self.panelVisible, self.isRunning, self.consent == .history,
                      self.security == .ready else { return }
                let permission = self.inspectPermission()
                guard permission == .allowed else {
                    self.reportPermission(permission)
                    self.historyNotice = .copyFailed
                    return
                }
                let board = makeClipboard()
                let writer = self.engine ?? ClipboardEngine(board: board)
                let token = try writer.restore(payload)
                self.historyNotice = .copied
                self.finishCopy(pasteWhenEnabled: pasteWhenEnabled, board: board, token: token)
            } catch is ClipboardFailure {
                if !Task.isCancelled { self?.historyNotice = .copyFailed }
            } catch StorageFailure.missingBlob {
                if !Task.isCancelled { self?.historyNotice = .copyFailed }
            } catch SecurityFailure.corruptPayload {
                if !Task.isCancelled { self?.historyNotice = .copyFailed }
            } catch {
                if !Task.isCancelled { self?.handleHistoryFailure(error); self?.historyNotice = .copyFailed }
            }
        }
        return panelTask
    }

    func deleteHistory(id: UUID?) {
        guard panelVisible, consent == .history, security == .ready, let repository else { return }
        if id == nil { stopCapture() }
        panelTask?.cancel()
        panelTask = Task { [weak self] in
            do {
                try await repository.deleteHistory(id: id)
                if !Task.isCancelled { self?.historyNotice = nil }
            } catch {
                if !Task.isCancelled { self?.handleHistoryFailure(error) }
            }
            if let self, !Task.isCancelled {
                self.panelTask = nil
                self.refreshHistory()
            }
        }
    }

    func copySaved(id: UUID, pasteWhenEnabled: Bool = false) async throws {
        guard let repository = workspaceRepository, let makeClipboard else { throw StorageFailure.unavailable }
        let payload = try await repository.collectionPayload(id: id)
        try Task.checkCancellation()
        guard workspaceRepository != nil else { throw CancellationError() }
        // A user-initiated write does not need permission to read history.
        let board = makeClipboard()
        let token = try (engine ?? ClipboardEngine(board: board)).restore(payload)
        finishCopy(pasteWhenEnabled: pasteWhenEnabled, board: board, token: token)
    }

    private func finishCopy(pasteWhenEnabled: Bool, board: any ClipboardBoard, token: Int) {
        let scheduled = pasteWhenEnabled && scheduleDirectPaste? { [weak self] in
            guard let self, isRunning, sessionBlocks.isEmpty, !resetting else { return false }
            return board.changeCount == token
        } == true
        if closeAfterCopy || scheduled { requestPanelClose() }
    }

    func readClipboardImage() throws -> ClipboardPayload {
        guard workspaceRepository != nil, let makeClipboard, inspectPermission() == .allowed else {
            throw WorkspaceFailure.protectedClipboard
        }
        let reader = ClipboardEngine(board: makeClipboard(), privacy: PrivacyPolicy(allowsUnknownSource: true))
        guard let payload = reader.readCurrent(frontmost: frontmost) else { throw WorkspaceFailure.protectedClipboard }
        let images = payload.items.map { $0.filter { ImageThumbnail.types.contains($0.type) } }
            .filter { !$0.isEmpty }
        guard !images.isEmpty else { throw WorkspaceFailure.protectedClipboard }
        return ClipboardPayload(items: images)
    }

    func setAppearance(_ value: AppAppearance) {
        defaults.set(value.rawValue, forKey: Self.appearanceKey)
        appearance = value
    }

    func setCloseAfterCopy(_ value: Bool) {
        defaults.set(value, forKey: Self.closeCopyKey)
        closeAfterCopy = value
    }

    func setSensitiveHeuristics(_ value: Bool) {
        stopCapture()
        resumeAfterTimedPause = false
        defaults.set(value, forKey: Self.heuristicsKey)
        sensitiveHeuristics = value
        resumeAutomaticCapture()
    }

    func setExcludedApplication(_ identifier: String, excluded: Bool) async throws {
        guard let repository = workspaceRepository else { throw StorageFailure.unavailable }
        stopCapture()
        resumeAfterTimedPause = false
        var updated = excludedApplications
        if excluded { updated.insert(identifier) } else { updated.remove(identifier) }
        try await repository.saveExcludedApplications(updated)
        if self.repository === repository, !resetting {
            excludedApplications = updated
            resumeAutomaticCapture()
        }
    }

    func historyRemovalCount(for preferences: HistoryPreferences) async throws -> Int {
        guard let repository = workspaceRepository else { throw StorageFailure.unavailable }
        return try await repository.historyRemovalCount(for: preferences.limits)
    }

    func applyHistoryPreferences(_ values: HistoryPreferences, expectedCount: Int) async throws {
        guard let repository = workspaceRepository else { throw StorageFailure.unavailable }
        stopCapture()
        resumeAfterTimedPause = false
        let safe = values.validated
        try await repository.applyHistoryLimits(safe.limits, expectedCount: expectedCount)
        if !resetting {
            defaults.set(safe.days, forKey: Self.daysKey)
            defaults.set(safe.count, forKey: Self.countKey)
            defaults.set(safe.quotaMiB, forKey: Self.quotaKey)
            historyPreferences = safe
            refreshHistory()
            resumeAutomaticCapture()
        }
    }

    func waitForReset() async { await resetTask?.value }

    @discardableResult
    func clearAllConfirmed() -> Task<Void, Never>? {
        guard isRunning, !resetting, sessionBlocks.isEmpty, let eraseStore,
              !workspaceHasUnsavedChanges else { return nil }
        defaults.set(true, forKey: Self.resetIntentKey)
        resetting = true
        security = .resetting
        resumeAfterTimedPause = false
        pauseTask?.cancel()
        pauseTask = nil
        let monitor = monitorTask
        stopCapture()
        let pending = loadTask
        pending?.cancel()
        loadTask = nil
        let operation = panelTask
        operation?.cancel()
        panelTask = nil
        history.removeAll()
        historyNotice = nil
        workspaceSession = UUID()
        workspaceEditorOpen = false
        excludedApplications = []
        consent = .undecided
        permission = .unchecked
        defaults.removeObject(forKey: Self.consentKey)
        setAutomaticCapture(false)
        updatePause(.none)
        let repository = self.repository
        self.repository = nil

        let task = Task { [weak self] in
            await pending?.value
            await monitor?.value
            await operation?.value
            await repository?.retire()
            do {
                try await eraseStore()
                self?.defaults.removeObject(forKey: Self.resetIntentKey)
                self?.security = .unchecked
            } catch {
                self?.security = .resetPending
            }
            self?.resetting = false
            self?.resetTask = nil
        }
        resetTask = task
        return task
    }

    private func refreshHistory() {
        guard panelVisible, consent == .history, security == .ready, let repository else {
            history.removeAll()
            return
        }
        // Do not supersede an in-flight user-initiated restore.
        guard panelTask == nil else { return }
        panelTask = Task { [weak self] in
            do {
                let entries = try await repository.recentHistory()
                guard let self, !Task.isCancelled else { return }
                if self.panelVisible, self.consent == .history {
                    self.history = entries
                    self.historyRevision = UUID()
                }
            } catch {
                if !Task.isCancelled { self?.handleHistoryFailure(error) }
            }
            if !Task.isCancelled { self?.panelTask = nil }
        }
    }

    private func handleHistoryFailure(_ error: Error) {
        stopCapture()
        history.removeAll()
        historyNotice = .unavailable
        repository = nil
        security = Self.readiness(for: error)
    }

    private static func readiness(for error: Error) -> SecurityReadiness {
        switch error {
        case ResetFailure.incomplete:
            return .resetPending
        case SecurityFailure.missingKey:
            return .missingKey
        case SecurityFailure.keychainUnavailable(let status):
            return .keychainUnavailable(status)
        case SecurityFailure.invalidKeyMaterial, SecurityFailure.corruptPayload, StorageFailure.invalidStoreSeal:
            return .corruptData
        default:
            return .storageUnavailable
        }
    }
}
