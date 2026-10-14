import Foundation

/// One-time carry-over from the app's previous name, ClipLite: copies the data
/// directory and settings so the rename doesn't look like data loss. The old
/// copies stay in place as a backup.
enum LegacyMigration {
    static let legacyDirectoryName = "ClipLite"
    // The packaged app's domain first; the bare debug binary used its process name.
    static let legacyDefaultsDomains = ["com.example.ClipLite", "ClipLite"]
    static let defaultsKeyMap = [
        "ClipLite.AppSettings.v1": "Mag.AppSettings.v1",
        "ClipLite.HasShownWelcome": "Mag.HasShownWelcome",
    ]

    private static let databaseRelativePath = "Database/clips.sqlite"

    static func runIfNeeded() {
        migrateDefaults(
            into: UserDefaults.standard,
            legacyDefaults: legacyDefaultsDomains.compactMap(UserDefaults.init(suiteName:))
        )

        // A redirected root is a sandbox; never seed it with real history.
        guard AppPaths.rootDirectoryOverride == nil,
              let appSupport = try? AppPaths.applicationSupportDirectory() else {
            return
        }
        migrateDataDirectory(
            from: appSupport.appendingPathComponent(legacyDirectoryName, isDirectory: true),
            to: appSupport.appendingPathComponent(AppPaths.directoryName, isDirectory: true)
        )
    }

    /// Copies `legacyRoot` to `newRoot` when only the legacy root holds a database.
    /// `newRoot` may already exist without one (an earlier empty launch creates its
    /// folders); it is replaced wholesale since nothing in it is reachable.
    @discardableResult
    static func migrateDataDirectory(
        from legacyRoot: URL,
        to newRoot: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        let legacyDatabase = legacyRoot.appendingPathComponent(databaseRelativePath)
        let newDatabase = newRoot.appendingPathComponent(databaseRelativePath)
        guard fileManager.fileExists(atPath: legacyDatabase.path),
              !fileManager.fileExists(atPath: newDatabase.path) else {
            return false
        }

        let staging = newRoot.deletingLastPathComponent()
            .appendingPathComponent(".\(newRoot.lastPathComponent)-migrating-\(UUID().uuidString)", isDirectory: true)
        do {
            try fileManager.copyItem(at: legacyRoot, to: staging)
            if fileManager.fileExists(atPath: newRoot.path) {
                try fileManager.removeItem(at: newRoot)
            }
            try fileManager.moveItem(at: staging, to: newRoot)
            Logger.info("Migrated data directory from \(legacyRoot.path)")
            return true
        } catch {
            try? fileManager.removeItem(at: staging)
            Logger.error("Data directory migration failed: \(error)")
            return false
        }
    }

    static func migrateDefaults(into defaults: some DefaultsStore, legacyDefaults: [any DefaultsStore]) {
        for (legacyKey, newKey) in defaultsKeyMap where defaults.object(forKey: newKey) == nil {
            if let value = legacyDefaults.lazy.compactMap({ $0.object(forKey: legacyKey) }).first {
                defaults.set(value, forKey: newKey)
            }
        }
    }
}

/// The slice of `UserDefaults` the migration needs, so tests can use an
/// in-memory store instead of writing preference files.
protocol DefaultsStore {
    func object(forKey defaultName: String) -> Any?
    func set(_ value: Any?, forKey defaultName: String)
}

extension UserDefaults: DefaultsStore {}
