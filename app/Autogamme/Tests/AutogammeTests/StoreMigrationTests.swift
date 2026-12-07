import XCTest
@testable import Autogamme

final class StoreMigrationTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory
            .appendingPathComponent("autogamme-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
        base = nil
    }

    func testMovesLegacySupportFolder() throws {
        let legacy = base.appendingPathComponent("auto_sheet", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("settings.json"))

        let root = Store.rootDirectory(in: base)

        XCTAssertEqual(root.lastPathComponent, "Autogamme")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("settings.json").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    func testKeepsExistingNewFolder() throws {
        let root = base.appendingPathComponent("Autogamme", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("new.json"))
        let legacy = base.appendingPathComponent("auto_sheet", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("old.json"))

        XCTAssertEqual(Store.rootDirectory(in: base), root)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("new.json").path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: legacy.appendingPathComponent("old.json").path
        ))
    }
}
