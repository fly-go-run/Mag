import Foundation
import XCTest
@testable import Mag

final class LegacyMigrationTests: XCTestCase {
    private var workDirectory: URL!

    override func setUpWithError() throws {
        workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MagLegacyMigrationTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workDirectory)
    }

    func test_migrateDataDirectory_LegacyOnly_CopiesEverythingAndKeepsLegacy() throws {
        let legacy = try makeLegacyRoot()
        let newRoot = workDirectory.appendingPathComponent("Mag", isDirectory: true)

        XCTAssertTrue(LegacyMigration.migrateDataDirectory(from: legacy, to: newRoot))

        XCTAssertEqual(try String(contentsOf: newRoot.appendingPathComponent("Database/clips.sqlite")), "db")
        XCTAssertEqual(try String(contentsOf: newRoot.appendingPathComponent("Images/originals/a.png")), "img")
        XCTAssertTrue(FileManager.default.fileExists(atPath: legacy.appendingPathComponent("Database/clips.sqlite").path))
    }

    func test_migrateDataDirectory_NewRootWithoutDatabase_ReplacesEmptyFolders() throws {
        let legacy = try makeLegacyRoot()
        let newRoot = workDirectory.appendingPathComponent("Mag", isDirectory: true)
        try FileManager.default.createDirectory(
            at: newRoot.appendingPathComponent("Database"),
            withIntermediateDirectories: true
        )

        XCTAssertTrue(LegacyMigration.migrateDataDirectory(from: legacy, to: newRoot))
        XCTAssertEqual(try String(contentsOf: newRoot.appendingPathComponent("Database/clips.sqlite")), "db")
    }

    func test_migrateDataDirectory_NewDatabaseExists_LeavesItAlone() throws {
        let legacy = try makeLegacyRoot()
        let newRoot = workDirectory.appendingPathComponent("Mag", isDirectory: true)
        try write("new", to: newRoot.appendingPathComponent("Database/clips.sqlite"))

        XCTAssertFalse(LegacyMigration.migrateDataDirectory(from: legacy, to: newRoot))
        XCTAssertEqual(try String(contentsOf: newRoot.appendingPathComponent("Database/clips.sqlite")), "new")
    }

    func test_migrateDataDirectory_NoLegacy_DoesNothing() {
        let newRoot = workDirectory.appendingPathComponent("Mag", isDirectory: true)
        XCTAssertFalse(LegacyMigration.migrateDataDirectory(
            from: workDirectory.appendingPathComponent("ClipLite"),
            to: newRoot
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: newRoot.path))
    }

    func test_migrateDefaults_CopiesLegacyKeysOnlyWhenMissing() throws {
        let target = InMemoryDefaults()
        let legacy = InMemoryDefaults()
        legacy.set(Data("settings".utf8), forKey: "ClipLite.AppSettings.v1")
        legacy.set(true, forKey: "ClipLite.HasShownWelcome")
        target.set(false, forKey: "Mag.HasShownWelcome")

        LegacyMigration.migrateDefaults(into: target, legacyDefaults: [legacy])

        XCTAssertEqual(target.data(forKey: "Mag.AppSettings.v1"), Data("settings".utf8))
        XCTAssertEqual(target.object(forKey: "Mag.HasShownWelcome") as? Bool, false)
    }

    private func makeLegacyRoot() throws -> URL {
        let legacy = workDirectory.appendingPathComponent("ClipLite", isDirectory: true)
        try write("db", to: legacy.appendingPathComponent("Database/clips.sqlite"))
        try write("img", to: legacy.appendingPathComponent("Images/originals/a.png"))
        return legacy
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

}

private final class InMemoryDefaults: DefaultsStore {
    private var values: [String: Any] = [:]

    func object(forKey defaultName: String) -> Any? {
        values[defaultName]
    }

    func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value
    }

    func data(forKey defaultName: String) -> Data? {
        values[defaultName] as? Data
    }
}
