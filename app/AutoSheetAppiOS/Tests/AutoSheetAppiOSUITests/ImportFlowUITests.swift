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
        XCUIDevice.shared.orientation = .portrait
        server?.stop()
        server = nil
    }

    func testManualImportThenScoreAndTuner() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestReset"]
        app.launch()

        try importScore(in: app)
        let back = openScore(in: app)
        XCTAssertTrue(app.buttons["Lecture"].waitForExistence(timeout: 10))
        XCTAssertTrue(
            firstTabSystem(in: app).waitForExistence(timeout: 10),
            "la tablature n'est pas rendue nativement"
        )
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

    /// Les trois modes d'affichage, en portrait puis en paysage : la tablature
    /// native se redécoupe et « Les deux » change de sens de séparation.
    func testDetailModesFollowRotation() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-UITestReset"]
        app.launch()

        try importScore(in: app)
        let back = openScore(in: app)

        XCTAssertTrue(mode("Tablature", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(firstTabSystem(in: app).waitForExistence(timeout: 10))
        attachScreenshot(app, name: "10-portrait-tablature")

        mode("Les deux", in: app).tap()
        XCTAssertTrue(partitionPane(in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(firstTabSystem(in: app).waitForExistence(timeout: 10))
        attachScreenshot(app, name: "11-portrait-les-deux")

        mode("Partition", in: app).tap()
        XCTAssertTrue(partitionPane(in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(firstTabSystem(in: app).exists, "la tablature reste visible en mode Partition")
        attachScreenshot(app, name: "12-portrait-partition")

        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        waitForRotation()

        mode("Tablature", in: app).tap()
        XCTAssertTrue(firstTabSystem(in: app).waitForExistence(timeout: 10))
        attachScreenshot(app, name: "20-paysage-tablature")

        mode("Les deux", in: app).tap()
        XCTAssertTrue(partitionPane(in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(firstTabSystem(in: app).waitForExistence(timeout: 10))
        attachScreenshot(app, name: "21-paysage-les-deux")

        mode("Partition", in: app).tap()
        XCTAssertTrue(partitionPane(in: app).waitForExistence(timeout: 10))
        attachScreenshot(app, name: "22-paysage-partition")

        XCUIDevice.shared.orientation = .portrait
        back.tap()
    }

    // MARK: - Étapes

    private func importScore(in app: XCUIApplication) throws {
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
    }

    private func openScore(in app: XCUIApplication) -> XCUIElement {
        app.tabBars.buttons["Bibliothèque"].tap()
        let row = app.staticTexts[scoreTitle].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "le morceau n'apparaît pas dans la bibliothèque")
        attachScreenshot(app, name: "04-bibliotheque")

        row.tap()
        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10), "la vue détail ne s'ouvre pas")
        return back
    }

    // MARK: - Repères d'interface

    /// Laisse la rotation se terminer avant la capture.
    private func waitForRotation() {
        Thread.sleep(forTimeInterval: 1.5)
    }

    private func mode(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons[name]
    }

    private func partitionPane(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)["partition"]
    }

    private func firstTabSystem(in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "tabSystem-"))
            .firstMatch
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
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
