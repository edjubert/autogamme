import XCTest

/// Parcours de l'écran Accordeur : création d'un accordage depuis la feuille,
/// puis suppression par glissement.
final class TuningFormUITests: XCTestCase {
    func testCreateThenDeleteTuning() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-UITestReset"]
        app.launch()

        app.tabBars.buttons["Accordeur"].tap()
        XCTAssertTrue(app.navigationBars["Accordeur"].waitForExistence(timeout: 10))
        allowMicrophoneIfNeeded()
        XCTAssertTrue(app.staticTexts["Classique (EADGBE)"].firstMatch.waitForExistence(timeout: 5))

        app.buttons["Ajouter un accordage"].tap()
        XCTAssertTrue(app.navigationBars["Nouvel accordage"].waitForExistence(timeout: 5))

        let name = "Ouvert D \(UUID().uuidString.prefix(4))"
        let nameField = app.textFields["Ex. Drop D"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 5))
        nameField.tap()
        nameField.typeText(name)
        app.buttons["Enregistrer"].tap()

        let row = app.staticTexts[name].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "l'accordage créé n'apparaît pas")
        attachScreenshot(app, name: "accordeur-accordage-cree")

        // Suppression par glissement, pour ne pas laisser l'accordage de test.
        // La cellule du picker porte aussi le nom : la ligne de liste est la
        // seconde correspondance.
        let matches = app.cells.containing(.staticText, identifier: name)
        XCTAssertGreaterThanOrEqual(matches.count, 1)
        let cell = matches.element(boundBy: matches.count - 1)
        let list = app.collectionViews.firstMatch
        for _ in 0..<4 where !cell.isHittable {
            list.swipeUp()
        }
        XCTAssertTrue(cell.isHittable, "la ligne d'accordage reste hors écran")
        // Un glissement lent, comme un doigt : un flick rapide ne révèle pas
        // les actions de ligne.
        let start = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        let end = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        let delete = app.buttons["Supprimer"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "pas d'action de suppression au glissement")
        delete.tap()
        XCTAssertFalse(row.exists, "l'accordage supprimé est toujours affiché")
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
