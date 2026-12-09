import Foundation
import OSLog

private let migrationLog = Logger(subsystem: "ClipDesk", category: "Migration")

/// Migrates ClipDesk's encrypted store and preferences one time from the legacy App Sandbox
/// container into the unsandboxed user Library when running a personal local build.
enum LegacySandboxMigration {
    static let migratedKey = "clipdesk.legacySandboxMigrated"
    private static let allowedPrefixes = ["clipdesk.", "networkSwitcher.", "proxySwitcher."]

    static func migrateIfNeeded(bundleID: String, defaults: UserDefaults,
                                fileManager: FileManager = .default) {
        let environment = ProcessInfo.processInfo.environment
        guard environment["APP_SANDBOX_CONTAINER_ID"] == nil,
              environment["XCTestConfigurationFilePath"] == nil,
              !bundleID.isEmpty,
              let library = fileManager.urls(for: .libraryDirectory, in: .userDomainMask).first,
              let applicationSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        else {
            return
        }
        let legacyLibrary = library
            .appendingPathComponent("Containers", isDirectory: true)
            .appendingPathComponent(bundleID, isDirectory: true)
            .appendingPathComponent("Data/Library", isDirectory: true)
        let legacyStoreDir = legacyLibrary
            .appendingPathComponent("Application Support/ClipDesk/Store", isDirectory: true)
        let legacyPreferencesURL = legacyLibrary
            .appendingPathComponent("Preferences", isDirectory: true)
            .appendingPathComponent("\(bundleID).plist", isDirectory: false)
        let destinationStoreDir = applicationSupport
            .appendingPathComponent("ClipDesk/Store", isDirectory: true)

        migrate(legacyStoreDirectory: legacyStoreDir,
                legacyPreferencesURL: legacyPreferencesURL,
                destinationStoreDirectory: destinationStoreDir,
                defaults: defaults,
                fileManager: fileManager)
    }

    static func migrate(legacyStoreDirectory: URL,
                        legacyPreferencesURL: URL,
                        destinationStoreDirectory: URL,
                        defaults: UserDefaults,
                        fileManager: FileManager = .default) {
        guard !defaults.bool(forKey: migratedKey) else { return }

        migratePreferences(from: legacyPreferencesURL, to: defaults, fileManager: fileManager)
        let storeMigrated = migrateStore(from: legacyStoreDirectory,
                                         to: destinationStoreDirectory,
                                         fileManager: fileManager)
        if storeMigrated {
            defaults.set(true, forKey: migratedKey)
        }
    }

    private static func migratePreferences(from plistURL: URL,
                                           to defaults: UserDefaults,
                                           fileManager: FileManager) {
        guard defaults.object(forKey: AppCoordinator.consentKey) == nil,
              isRegularFile(plistURL, fileManager: fileManager),
              let raw = NSDictionary(contentsOf: plistURL) as? [String: Any]
        else { return }

        for (key, value) in raw where allowedPrefixes.contains(where: { key.hasPrefix($0) }) {
            if defaults.object(forKey: key) == nil {
                defaults.set(value, forKey: key)
            }
        }
        migrationLog.info("Migrated legacy preferences into unsandboxed UserDefaults")
    }

    /// Returns true when destination already has a store, no legacy store exists, or copy succeeds.
    /// Returns false only when copying failed so a clean launch can retry safely.
    private static func migrateStore(from sourceDir: URL,
                                     to destinationDir: URL,
                                     fileManager: FileManager) -> Bool {
        let destinationStore = destinationDir.appendingPathComponent("ClipDesk.store")
        let destinationAssets = destinationStore.appendingPathExtension("assets")
        let destinationResetMarker = destinationStore.appendingPathExtension("reset-pending")
        if fileManager.fileExists(atPath: destinationStore.path)
            || fileManager.fileExists(atPath: destinationAssets.path)
            || fileManager.fileExists(atPath: destinationResetMarker.path) {
            return true
        }

        let sourceStore = sourceDir.appendingPathComponent("ClipDesk.store")
        guard isDirectory(sourceDir, fileManager: fileManager),
              isRegularFile(sourceStore, fileManager: fileManager)
        else {
            return true
        }

        let parentDir = destinationDir.deletingLastPathComponent()
        let stagingDir = parentDir.appendingPathComponent("Store.migrating-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.createDirectory(at: parentDir, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
            try fileManager.copyItem(at: sourceDir, to: stagingDir)
            try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stagingDir.path)
            guard isRegularFile(stagingDir.appendingPathComponent("ClipDesk.store"), fileManager: fileManager) else {
                try? fileManager.removeItem(at: stagingDir)
                return false
            }
            if fileManager.fileExists(atPath: destinationDir.path) {
                let existing = (try? fileManager.contentsOfDirectory(atPath: destinationDir.path)) ?? ["nonempty"]
                guard existing.isEmpty else {
                    try? fileManager.removeItem(at: stagingDir)
                    return true
                }
                try fileManager.removeItem(at: destinationDir)
            }
            try fileManager.moveItem(at: stagingDir, to: destinationDir)
            migrationLog.info("Copied legacy sandbox container store into unsandboxed Application Support")
            return true
        } catch {
            try? fileManager.removeItem(at: stagingDir)
            migrationLog.error("Legacy store migration failed")
            return false
        }
    }

    private static func isRegularFile(_ url: URL, fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeRegular
    }

    private static func isDirectory(_ url: URL, fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeDirectory
    }
}
