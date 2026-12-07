import XCTest

/// Parcours du visualiseur Guitar Pro dans le simulateur.
///
/// Un test d'interface ne peut pas choisir un fichier dans le sélecteur de
/// documents : l'app embarque une partition GP5 de référence et l'ouvre au
/// lancement quand on lui passe `-autogamme-fixture-gp5` (build Debug).
final class GuitarProViewerUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testOpensFixtureThenCloses() throws {
        let app = XCUIApplication()
        app.launchArguments += ["-autogamme-fixture-gp5"]
        app.launch()

        let play = app.buttons["guitarProPlay"]
        XCTAssertTrue(play.waitForExistence(timeout: 60), "le visualiseur ne s'ouvre pas")
        // « Lecture seule » n'apparaît qu'une fois le lecteur prêt : le rendu et
        // la soundfont sont passés.
        XCTAssertTrue(
            app.staticTexts["Lecture seule"].waitForExistence(timeout: 90),
            "alphaTab n'a pas fini de préparer la partition"
        )
        XCTAssertFalse(
            app.staticTexts["Fichier illisible"].exists,
            "la fixture GP5 est signalée illisible"
        )
        attach(app, name: "07-guitar-pro-portrait")

        play.tap()
        // Le bouton bascule sur Pause dès qu'alphaTab est en lecture.
        expectation(for: NSPredicate(format: "label == %@", "Pause"), evaluatedWith: play)
        waitForExpectations(timeout: 15)

        // L'appui sur Lecture est le geste attendu par iOS : la page ne doit pas
        // avoir à réclamer un second appui pour autoriser le son.
        let blocked = app.staticTexts
            .matching(NSPredicate(format: "label CONTAINS %@", "Son bloqué"))
            .firstMatch
        XCTAssertFalse(
            blocked.waitForExistence(timeout: 3),
            "l'audio reste bloqué malgré l'appui sur Lecture"
        )
        attach(app, name: "08-guitar-pro-lecture")

        let close = app.buttons["guitarProClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 10))
        close.tap()

        XCTAssertTrue(
            app.tabBars.buttons["Bibliothèque"].waitForExistence(timeout: 15),
            "la fermeture ne rend pas la main"
        )
    }

    func testPickerOpensFromImportTab() throws {
        let app = XCUIApplication()
        app.launch()
        app.tabBars.buttons["Importer"].tap()

        let button = app.buttons["pickGuitarPro"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "le bouton Guitar Pro est absent")
        button.tap()

        let cancel = app.buttons["Annuler"].firstMatch
        let documents = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        let opened = cancel.waitForExistence(timeout: 15)
            || documents.wait(for: .runningForeground, timeout: 5)
        XCTAssertTrue(opened, "le sélecteur de documents ne s'ouvre pas")
        if cancel.exists {
            cancel.tap()
        } else {
            documents.buttons["Annuler"].firstMatch.tap()
        }
        XCTAssertTrue(app.staticTexts["Guitar Pro"].waitForExistence(timeout: 10))
    }

    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
