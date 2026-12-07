import XCTest
@testable import AutogammeiOS

@MainActor
final class LibraryStoreMigrationTests: XCTestCase {
    private var base: URL!

    override func setUpWithError() throws {
        base = try TestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        TestFixtures.remove(base)
        base = nil
    }

    func testMovesLegacyDocumentsFolder() throws {
        let legacy = base.appendingPathComponent("AutoSheet", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("manifest.json"))

        let root = LibraryStore.rootDirectory(in: base)

        XCTAssertEqual(root.lastPathComponent, "Autogamme")
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("manifest.json").path
        ))
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
    }

    func testKeepsExistingNewFolder() throws {
        let root = base.appendingPathComponent("Autogamme", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: root.appendingPathComponent("new.json"))
        let legacy = base.appendingPathComponent("AutoSheet", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("old.json"))

        XCTAssertEqual(LibraryStore.rootDirectory(in: base), root)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: root.appendingPathComponent("new.json").path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: legacy.appendingPathComponent("old.json").path
        ))
    }
}
