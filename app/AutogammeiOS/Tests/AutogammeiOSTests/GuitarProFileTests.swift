import UniformTypeIdentifiers
import XCTest
@testable import AutogammeiOS

@MainActor
final class GuitarProFileTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = try TestFixtures.makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        TestFixtures.remove(directory)
        directory = nil
    }

    func testOpensGP5Fixture() throws {
        let url = try copyFixture(to: directory)

        let file = try GuitarProFileReader().read(url)

        XCTAssertEqual(file.url.lastPathComponent, "expected_tablature.gp5")
        XCTAssertGreaterThan(file.data.count, 1000)
        // En-tête du format GP5 : « FICHIER GUITAR PRO v5.10 ».
        let entete = String(decoding: file.data.prefix(24), as: UTF8.self)
        XCTAssertTrue(entete.contains("FICHIER GUITAR PRO"), entete)
    }

    func testAcceptsEveryDeclaredExtension() throws {
        for ext in GuitarProFormat.extensions {
            let url = directory.appendingPathComponent("essai.\(ext)")
            try Data("contenu".utf8).write(to: url)
            XCTAssertTrue(GuitarProFormat.supports(url), ext)
            XCTAssertNoThrow(try GuitarProFileReader().read(url), ext)
        }
    }

    func testRefusesUnknownFormat() throws {
        let url = directory.appendingPathComponent("partition.txt")
        try Data("pas une tablature".utf8).write(to: url)

        XCTAssertFalse(GuitarProFormat.supports(url))
        XCTAssertThrowsError(try GuitarProFileReader().read(url)) { error in
            XCTAssertEqual(error as? GuitarProFileError, .unsupportedFormat("txt"))
            let message = (error as? LocalizedError)?.errorDescription ?? ""
            XCTAssertTrue(message.contains("Format non pris en charge"), message)
            XCTAssertTrue(message.contains(".gp5"), message)
        }
    }

    func testRefusesEmptyFile() throws {
        let url = directory.appendingPathComponent("vide.gp5")
        try Data().write(to: url)

        XCTAssertThrowsError(try GuitarProFileReader().read(url)) { error in
            XCTAssertEqual(error as? GuitarProFileError, .emptyFile("vide.gp5"))
        }
    }

    func testRefusesMissingFile() throws {
        let url = directory.appendingPathComponent("absent.gpx")

        XCTAssertThrowsError(try GuitarProFileReader().read(url)) { error in
            guard case .unreadable(let name, _)? = error as? GuitarProFileError else {
                return XCTFail("erreur inattendue : \(error)")
            }
            XCTAssertEqual(name, "absent.gpx")
        }
    }

    func testOpenerPublishesFileThenError() throws {
        let valid = try copyFixture(to: directory)
        let invalid = directory.appendingPathComponent("morceau.pdf")
        try Data("pas une tablature".utf8).write(to: invalid)
        let opener = GuitarProOpener()

        opener.open(valid)
        let opened = try XCTUnwrap(opener.file)
        XCTAssertNil(opener.error)

        // `onOpenURL` et `application(_:open:)` livrent la même URL : la
        // deuxième livraison ne rouvre pas le fichier.
        opener.open(valid)
        XCTAssertEqual(opener.file?.id, opened.id)

        opener.open(invalid)
        XCTAssertNil(opener.file)
        XCTAssertNotNil(opener.error)
    }

    func testFormatsAreDeclaredForFilesAndAirDrop() throws {
        for ext in GuitarProFormat.extensions {
            // LaunchServices peut résoudre l'extension vers le type d'une autre
            // app, ou d'une ancienne installation. Ce qui compte ici est que le
            // système connaisse l'extension, puis que l'app déclare ses propres
            // identifiants dans Info.plist (vérifié plus bas).
            XCTAssertNotNil(UTType(filenameExtension: ext), ext)
        }

        let info = Bundle.main
        let documentTypes = info.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]]
        let identifiers = documentTypes?.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] } ?? []
        for ext in GuitarProFormat.extensions {
            XCTAssertTrue(identifiers.contains(GuitarProFormat.identifier(ext)), ext)
        }

        let imported = info.object(forInfoDictionaryKey: "UTImportedTypeDeclarations") as? [[String: Any]]
        let declared = imported?.compactMap { $0["UTTypeIdentifier"] as? String } ?? []
        XCTAssertEqual(Set(declared).intersection(GuitarProFormat.extensions.map(GuitarProFormat.identifier)),
                       Set(GuitarProFormat.extensions.map(GuitarProFormat.identifier)))
    }

    func testAssetsAreBundled() {
        XCTAssertNotNil(AlphaTabAssets.page)
        XCTAssertNotNil(AlphaTabAssets.pageRoot, "dossier GuitarProPage absent du bundle")
        XCTAssertNotNil(AlphaTabAssets.assetsRoot, "dossier alphaTab absent du bundle")
        for name in ["alphaTab.min.js", "font/Bravura.woff2", "soundfont/sonivox.sf3"] {
            let url = AlphaTabAssets.assetsRoot?.appendingPathComponent(name)
            XCTAssertNotNil(url, name)
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: url?.path ?? ""),
                "actif absent : \(name)"
            )
        }
    }

    private func copyFixture(to directory: URL) throws -> URL {
        let source = try XCTUnwrap(
            TestFixtures.guitarProFixture,
            "fixture expected_tablature.gp5 absente du bundle de l'app"
        )
        let destination = directory.appendingPathComponent("expected_tablature.gp5")
        try FileManager.default.copyItem(at: source, to: destination)
        return destination
    }
}
