import XCTest
@testable import AutogammeiOS

final class ImportRequestTests: XCTestCase {
    func testPayloadWithIPAndPort() throws {
        let request = try XCTUnwrap(ImportRequest(
            payload: "autogamme://import?base=http://192.168.1.20:8123&token=\(TestFixtures.token)"
        ))
        XCTAssertEqual(request.baseURL.absoluteString, "http://192.168.1.20:8123")
        XCTAssertEqual(request.token, TestFixtures.token)
    }

    func testLegacySchemeStillAccepted() throws {
        let request = try XCTUnwrap(ImportRequest(
            payload: "autosheet://import?base=http://192.168.1.20:8123&token=\(TestFixtures.token)"
        ))
        XCTAssertEqual(request.baseURL.absoluteString, "http://192.168.1.20:8123")
    }

    func testBaseKeepsPathAndDropsQuery() throws {
        let request = try XCTUnwrap(ImportRequest(
            payload: "autogamme://import?base=https://exemple.test/serveur?x=1&token=\(TestFixtures.token)"
        ))
        XCTAssertEqual(request.baseURL.absoluteString, "https://exemple.test/serveur")
    }

    func testRejectsUnknownScheme() {
        XCTAssertNil(ImportRequest(payload: "https://import?base=http://127.0.0.1:8123&token=\(TestFixtures.token)"))
    }

    func testRejectsUnknownHost() {
        XCTAssertNil(ImportRequest(payload: "autogamme://export?base=http://127.0.0.1:8123&token=\(TestFixtures.token)"))
    }

    func testRejectsMissingToken() {
        XCTAssertNil(ImportRequest(payload: "autogamme://import?base=http://127.0.0.1:8123"))
    }

    func testRejectsNonUUIDToken() {
        XCTAssertNil(ImportRequest(payload: "autogamme://import?base=http://127.0.0.1:8123&token=secret"))
    }

    func testRejectsSchemeFTPAndCredentials() {
        XCTAssertNil(ImportRequest(payload: "autogamme://import?base=ftp://127.0.0.1:8123&token=\(TestFixtures.token)"))
        XCTAssertNil(ImportRequest(payload: "autogamme://import?base=http://user:passe@127.0.0.1:8123&token=\(TestFixtures.token)"))
    }

    func testManualEntryAddsHTTP() throws {
        let request = try XCTUnwrap(ImportRequest(serverURL: "127.0.0.1:8123", token: TestFixtures.token))
        XCTAssertEqual(request.baseURL.absoluteString, "http://127.0.0.1:8123")
    }

    func testManualEntryAcceptsFullPayload() throws {
        let payload = "autogamme://import?base=http://10.0.0.4:9000&token=\(TestFixtures.token)"
        let request = try XCTUnwrap(ImportRequest(serverURL: payload, token: ""))
        XCTAssertEqual(request.baseURL.absoluteString, "http://10.0.0.4:9000")
        XCTAssertEqual(request.token, TestFixtures.token)
    }

    func testPayloadWithoutSchemeUsesHTTP() throws {
        let request = try XCTUnwrap(ImportRequest(
            payload: "autogamme://import?base=192.168.1.20:8123&token=\(TestFixtures.token)"
        ))
        XCTAssertEqual(request.baseURL.absoluteString, "http://192.168.1.20:8123")
    }

    func testManualEntryRejectsBadToken() {
        XCTAssertNil(ImportRequest(serverURL: "http://127.0.0.1:8123", token: "pas-un-uuid"))
    }

    func testHeaderName() {
        XCTAssertEqual(ImportRequest.tokenHeader, "X-Autogamme-Token")
    }
}
