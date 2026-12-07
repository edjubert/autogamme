import XCTest

/// Parcours réel dans le simulateur : import manuel depuis un serveur local,
/// ouverture du morceau puis accordeur.
///
/// Par défaut le serveur sert des données synthétiques. Pour rejouer le
/// parcours sur un dossier de génération réel :
/// `TEST_RUNNER_AUTOSHEET_REAL_GENERATION_DIR=/chemin/absolu`.
final class ImportFlowUITests: XCTestCase {
    private var server: TestHTTPServer!
    private var scoreTitle = UITestData.title

    override func setUpWithError() throws {
        continueAfterFailure = false
        if let path = ProcessInfo.processInfo.environment["AUTOSHEET_REAL_GENERATION_DIR"] {
            let fixture = try UITestData.fixture(fromDirectory: URL(fileURLWithPath: path))
            scoreTitle = fixture.title
            server = try TestHTTPServer(token: UITestData.token, routes: fixture.routes)
            print("UI test : dossier de génération réel \(path)")
        } else {
            server = try TestHTTPServer(token: UITestData.token, routes: try UITestData.routes())
        }
    }

    override func tearDownWithError() throws {
        server?.stop()
        server = nil
    }

    func testManualImportThenScoreAndTuner() throws {
        let app = XCUIApplication()
        app.launch()

        app.tabBars.buttons["Importer"].tap()

        let serverField = app.textFields["serverURL"]
        XCTAssertTrue(serverField.waitForExistence(timeout: 10))
        serverField.tap()
        serverField.typeText(server.baseURL.absoluteString)

        let tokenField = app.textFields["token"]
        tokenField.tap()
        tokenField.typeText(UITestData.token)
        // Le retour ferme le clavier pour laisser le bouton accessible.
        tokenField.typeText("\n")

        let download = app.buttons["download"]
        XCTAssertTrue(download.waitForExistence(timeout: 5))
        download.tap()

        let done = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS %@", "importé"))
            .firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 120), "le transfert n'a pas abouti")
        attachScreenshot(app, name: "03-import-termine")

        app.tabBars.buttons["Bibliothèque"].tap()
        let row = app.staticTexts[scoreTitle].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "le morceau n'apparaît pas dans la bibliothèque")
        attachScreenshot(app, name: "04-bibliotheque")

        row.tap()
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), "la vue détail ne s'ouvre pas")
        XCTAssertTrue(app.buttons["Lecture"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["partition"].waitForExistence(timeout: 10))
        attachScreenshot(app, name: "05-detail")

        back.tap()

        // Repli Fichiers : le sélecteur de documents s'ouvre depuis l'onglet
        // Importer, puis se referme sans rien choisir.
        app.tabBars.buttons["Importer"].tap()
        app.buttons["pickFile"].tap()
        let cancel = app.buttons["Annuler"].firstMatch
        let documents = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        let pickerOpened = cancel.waitForExistence(timeout: 15)
            || documents.wait(for: .runningForeground, timeout: 5)
        XCTAssertTrue(pickerOpened, "le sélecteur de documents ne s'ouvre pas")
        if cancel.exists {
            cancel.tap()
        } else {
            documents.buttons["Annuler"].firstMatch.tap()
        }

        app.tabBars.buttons["Accordeur"].tap()
        XCTAssertTrue(app.navigationBars["Accordeur"].waitForExistence(timeout: 10))
        allowMicrophoneIfNeeded()
        attachScreenshot(app, name: "06-accordeur")
    }

    private func allowMicrophoneIfNeeded() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let alert = springboard.alerts.firstMatch
        guard alert.waitForExistence(timeout: 3) else { return }
        let buttons = alert.buttons
        guard buttons.count > 0 else { return }
        buttons.element(boundBy: buttons.count - 1).tap()
    }

    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
