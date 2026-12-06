import Foundation
import XCTest
@testable import Downtify

final class ConnectionServiceTests: XCTestCase {
    func testServerInfoDecodesLibraryOnlyAndDiscoverPolicy() throws {
        let enabled = try JSONDecoder().decode(MobileAPIV1.ServerInfoDTO.self, from: Data(
            #"{"product":"Downtify","server_id":"server-id","api_version":1,"library_only":true,"capabilities":{"discover":true}}"#.utf8
        ))
        XCTAssertTrue(enabled.isLibraryOnly)
        XCTAssertTrue(enabled.supportsDiscover)

        let legacy = try JSONDecoder().decode(MobileAPIV1.ServerInfoDTO.self, from: Data(
            #"{"product":"Downtify","server_id":"server-id","api_version":1}"#.utf8
        ))
        XCTAssertFalse(legacy.isLibraryOnly)
        XCTAssertFalse(legacy.supportsDiscover)
    }

    @MainActor
    func testArtworkChecksServerIdentityBeforeSendingBearerToken() async throws {
        let store = MemorySessionStore()
        try store.save(DeviceSession(baseAddress: "https://music.local/app", serverID: "server-id",
            serverName: "Server", deviceID: "device-id", username: "maria", role: nil,
            token: "test-token", allowsInsecureHTTP: false))
        let track = LibraryTrack(id: "track-id", file: "", title: "Song", artist: "Artist", artists: [],
            album: "Album", albumArtist: "", albumID: "", artistID: "", trackNumber: 0, year: "",
            duration: 0, codec: "", bitrate: 0, sampleRate: 0, channels: 0, size: 0, added: 0,
            hasCover: true, isExplicit: false, playlists: [])
        let transport = ScriptedConnectionTransport([.serverInfo, .init()])
        let connection = ConnectionService(transport: transport, store: store)
        let artwork = ArtworkLoader(connection: connection, transport: transport)
        _ = await artwork.image(for: track, size: 150)
        XCTAssertEqual(transport.requests.map { $0.url?.path }, ["/app/api/server/info", "/app/api/v1/tracks/track-id/cover"])
        XCTAssertNil(transport.requests.first?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertEqual(transport.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
        XCTAssertEqual(transport.requests.last?.url?.query, "size=150")

        let wrong = ScriptedConnectionTransport([.init(body: #"{"product":"Downtify","server_id":"other","api_version":1}"#)])
        let guarded = ArtworkLoader(connection: connection, transport: wrong)
        _ = await guarded.image(for: track, size: 150)
        XCTAssertEqual(wrong.requests.count, 1)
        XCTAssertNil(wrong.requests.first?.value(forHTTPHeaderField: "Authorization"))
    }

    func testAuthenticationCooldownCountsDownAndExpires() {
        let now = Date(timeIntervalSince1970: 1_000)
        let cooldown = AuthenticationCooldown(seconds: 2.2, now: now)

        XCTAssertEqual(cooldown.remainingSeconds(at: now), 3)
        XCTAssertEqual(cooldown.remainingSeconds(at: now.addingTimeInterval(1.3)), 1)
        XCTAssertEqual(cooldown.remainingSeconds(at: now.addingTimeInterval(3)), 0)
    }

    func testQRPayloadUsesNormalizedAddressAndRejectsAmbiguousParameters() throws {
        let payload = try PairingPayload("downtify://pair?url=https%3A%2F%2FMUSIC.local%3A8443%2Fapp%2F&sid=server-id&code=ABCD-EFGH")
        XCTAssertEqual(payload.address.baseURL.absoluteString, "https://music.local:8443/app")
        XCTAssertEqual(payload.serverID, "server-id")
        XCTAssertEqual(payload.code, "ABCD-EFGH")

        XCTAssertThrowsError(try PairingPayload("downtify://pair?url=https://music.local&sid=server-id&code=A&code=B"))
        XCTAssertThrowsError(try PairingPayload("downtify://pair?url=https://user:password@music.local&sid=server-id&code=A"))
    }

    func testQRChecksServerIDBeforeSendingPairingCode() async throws {
        let loader = ScriptedConnectionTransport([.serverInfo])
        let service = ConnectionService(transport: loader, store: MemorySessionStore())
        let payload = try PairingPayload("downtify://pair?url=https://music.local&sid=wrong-server&code=ABCD-EFGH")

        await assertError(ConnectionError.differentServer) {
            try await service.pair(payload, deviceName: "Test iPhone")
        }
        XCTAssertEqual(loader.requests.map { $0.url?.path }, ["/api/server/info"])
    }

    func testPairingSavesTheCheckedServerAndRestoresAfterRestart() async throws {
        let loader = ScriptedConnectionTransport([.serverInfo, .session])
        let store = KeychainSessionStore(service: "app.downtify.ios.tests.\(UUID())")
        defer { try? store.clear() }
        let service = ConnectionService(transport: loader, store: store)
        let payload = try PairingPayload("downtify://pair?url=https://music.local/app&sid=server-id&code=ABCD-EFGH")

        let session = try await service.pair(payload, deviceName: "Test iPhone")
        XCTAssertEqual(session.serverName, "Checked server name")
        XCTAssertEqual(session.deviceID, "device-id")
        XCTAssertEqual(session.username, "maria")
        XCTAssertEqual(loader.requests.last?.url?.path, "/app/api/auth/pair")
        XCTAssertEqual(loader.requests.last?.httpMethod, "POST")
        XCTAssertEqual(try body(of: loader.requests.last), [
            "code": "ABCD-EFGH", "device_name": "Test iPhone", "platform": "ios"
        ])

        let restarted = ConnectionService(transport: loader, store: store)
        let restored = try await restarted.restoreSession()
        XCTAssertEqual(restored, session)
        try await restarted.signOut()
        try await restarted.signOut()
        let signedOut = try await service.restoreSession()
        XCTAssertNil(signedOut)
    }

    func testPasswordCapabilityGatesSignInOnOlderServers() async throws {
        let loader = ScriptedConnectionTransport([.init(body: #"{"product":"Downtify","server_id":"server-id","api_version":1}"#)])
        let service = ConnectionService(transport: loader, store: MemorySessionStore())
        let target = try await service.probe("music.local")
        await assertError(ConnectionError.passwordSignInUnavailable) {
            try await service.signIn(username: "maria", password: "password", at: target, deviceName: "Test iPhone")
        }
        XCTAssertEqual(loader.requests.count, 1)
    }

    func testPasswordSignInCanReplaceTheKeychainSession() async throws {
        let loader = ScriptedConnectionTransport([
            .serverInfo, .session,
            .init(body: #"{"token":"updated-token","device":{"id":"new-device"}}"#)
        ])
        let store = KeychainSessionStore(service: "app.downtify.ios.tests.\(UUID())")
        defer { try? store.clear() }
        let service = ConnectionService(transport: loader, store: store)
        let target = try await service.probe("music.local")
        _ = try await service.pair(code: "ABCD-EFGH", at: target, deviceName: "Test iPhone")

        let signedIn = try await service.signIn(username: "maria", password: "password", at: target, deviceName: "Test iPhone")
        XCTAssertEqual(signedIn.deviceID, "new-device")
        XCTAssertEqual(signedIn.serverID, target.info.serverID)
        XCTAssertEqual(signedIn.serverName, target.info.name)
        let stored = try await service.restoreSession()
        XCTAssertEqual(stored, signedIn)
    }

    func testAuthenticationMapsEndpointSpecificErrorsAndRetryAfter() async throws {
        let loader = ScriptedConnectionTransport([
            .serverInfo, .init(status: 401), .init(status: 409), .init(status: 401),
            .init(status: 429, headers: ["Retry-After": "24"]), .init(status: 429)
        ])
        let service = ConnectionService(transport: loader, store: MemorySessionStore())
        let target = try await service.probe("music.local")

        await assertError(ConnectionError.wrongCredentials) {
            try await service.signIn(username: " maria ", password: " exact password ", at: target, deviceName: "Test iPhone")
        }
        XCTAssertEqual(loader.requests.last?.url?.path, "/api/auth/token")
        XCTAssertEqual(try body(of: loader.requests.last), [
            "username": "maria", "password": " exact password ", "device_name": "Test iPhone", "platform": "ios"
        ])
        await assertError(ConnectionError.passwordSignInUnavailable) {
            try await service.signIn(username: "maria", password: "password", at: target, deviceName: "Test iPhone")
        }
        for error: ConnectionError in [.wrongCode, .rateLimited(retryAfter: 24), .rateLimited(retryAfter: 60)] {
            await assertError(error) {
                try await service.pair(code: "ABCD-EFGH", at: target, deviceName: "Test iPhone")
            }
        }
        let session = try await service.restoreSession()
        XCTAssertNil(session)
    }

    func testHTTPConsentOnlyAppliesToTheApprovedAddress() async throws {
        let loader = ScriptedConnectionTransport([.serverInfo, .session])
        let service = ConnectionService(transport: loader, store: MemorySessionStore())
        let target = try await service.probe("http://music.local")
        let otherAddress = try ServerAddress("http://other.local")

        await assertError(APIError.insecureTransportConsentRequired) {
            try await service.pair(code: "ABCD-EFGH", at: target, deviceName: "Test iPhone", consentingTo: otherAddress)
        }
        XCTAssertEqual(loader.requests.count, 1)

        let session = try await service.pair(code: "ABCD-EFGH", at: target, deviceName: "Test iPhone", consentingTo: target.address)
        XCTAssertTrue(session.allowsInsecureHTTP)
        XCTAssertEqual(loader.requests.last?.url?.scheme, "http")
    }

    func testSessionVerificationKeepsTokenThroughProxyFailureAndClearsRevocation() async throws {
        let loader = ScriptedConnectionTransport([
            .serverInfo, .session,
            .serverInfo, .init(status: 403),
            .serverInfo, .init(),
            .serverInfo, .init(body: #"{"signed_in":true,"via":"device"}"#),
            .serverInfo, .init(status: 401)
        ])
        let service = ConnectionService(transport: loader, store: MemorySessionStore())
        let target = try await service.probe("music.local")
        let session = try await service.pair(code: "ABCD-EFGH", at: target, deviceName: "Test iPhone")

        await assertError(APIError.httpStatus(403, retryAfter: nil)) { try await service.verifySession() }
        await assertError(APIError.decodingFailure) { try await service.verifySession() }
        let retained = try await service.restoreSession()
        XCTAssertEqual(retained, session)
        let active = try await service.verifySession()
        XCTAssertEqual(active, .active)
        XCTAssertEqual(loader.requests.last?.url?.path, "/api/auth/status")
        XCTAssertEqual(loader.requests.last?.value(forHTTPHeaderField: "Authorization"), "Bearer \(session.token)")

        let revoked = try await service.verifySession()
        XCTAssertEqual(revoked, .revoked)
        let signedOut = try await service.verifySession()
        XCTAssertEqual(signedOut, .signedOut)
    }

    func testSessionVerificationSendsNoTokenToADifferentServer() async throws {
        let loader = ScriptedConnectionTransport([
            .serverInfo, .session, .init(body: #"{"product":"Downtify","server_id":"new-id","api_version":1}"#)
        ])
        let service = ConnectionService(transport: loader, store: MemorySessionStore())
        let target = try await service.probe("music.local")
        let session = try await service.pair(code: "ABCD-EFGH", at: target, deviceName: "Test iPhone")

        await assertError(ConnectionError.differentServer) { try await service.verifySession() }
        XCTAssertEqual(loader.requests.last?.url?.path, "/api/server/info")
        XCTAssertNil(loader.requests.last?.value(forHTTPHeaderField: "Authorization"))
        let retained = try await service.restoreSession()
        XCTAssertEqual(retained, session)
    }

    func testBonjourAdvertisementNormalizesAddressAndFiltersNewerAPI() throws {
        let server = try XCTUnwrap(DiscoveredServer(serviceName: "Server", host: "music.local.", resolvedPort: 8000,
            text: ["name": "Music", "id": "server-id", "api": "1", "scheme": "https", "port": "8443", "path": "/app/"]))
        XCTAssertEqual(server.name, "Music")
        XCTAssertEqual(server.serverID, "server-id")
        XCTAssertEqual(server.address.baseURL.absoluteString, "https://music.local:8443/app")
        XCTAssertNil(DiscoveredServer(serviceName: "Server", host: "music.local", resolvedPort: 8000, text: ["api": "2"]))
    }

    private func body(of request: URLRequest?) throws -> [String: String] {
        let data = try XCTUnwrap(request?.httpBody)
        return try JSONDecoder().decode([String: String].self, from: data)
    }

    private func assertError<Expected: Error & Equatable, Value>(
        _ expected: Expected, file: StaticString = #filePath, line: UInt = #line,
        operation: () async throws -> Value
    ) async {
        do {
            _ = try await operation()
            XCTFail("Expected an error", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? Expected, expected, file: file, line: line)
        }
    }
}

private final class MemorySessionStore: DeviceSessionStoring {
    private var session: DeviceSession?

    func load() throws -> DeviceSession? { session }
    func save(_ session: DeviceSession) throws { self.session = session }
    func clear() throws { session = nil }
}

final class ServerInputTests: XCTestCase {
    private func address(_ raw: String) throws -> (String, Bool) {
        guard case .address(let value, let cleaned) = try ServerInput(raw) else { throw APIError.invalidAddress }
        return (value.baseURL.absoluteString, cleaned)
    }

    func testPlainAddressesAreUnchanged() throws {
        XCTAssertEqual(try address("music.example.test").0, "https://music.example.test")
        XCTAssertEqual(try address("music.example.test").1, false)
        XCTAssertEqual(try address("http://Music.Local:8080/").0, "http://music.local:8080")
        XCTAssertEqual(try address("https://example.test/downtify///").0, "https://example.test/downtify")
    }

    func testBrowserStyleURLsLoseQueryAndFragment() throws {
        XCTAssertEqual(try address("https://music.example.test/#/library").0, "https://music.example.test")
        XCTAssertEqual(try address("https://music.example.test/app?x=1").0, "https://music.example.test/app")
        XCTAssertEqual(try address("https://music.example.test/?").1, true)
    }

    func testPastedTextWithNewlinesSpacesAndInvisibleCharactersIsCleaned() throws {
        let result = try address("\u{200B} https://music.example.test \n")
        XCTAssertEqual(result.0, "https://music.example.test")
        XCTAssertEqual(try address("music.example.\ntest").0, "https://music.example.test")
    }

    func testPairingLinkIsRecognizedWithinTheAddressField() throws {
        let link = " Downtify://pair?url=https%3A%2F%2Fmusic.local&sid=srv&code=ABCD-EFGH\n"
        guard case .pairing(let payload) = try ServerInput(link) else { return XCTFail("expected pairing") }
        XCTAssertEqual(payload.serverID, "srv")
        XCTAssertEqual(payload.address.baseURL.absoluteString, "https://music.local")
    }

    func testInvalidInputStillFails() {
        XCTAssertThrowsError(try ServerInput(""))
        XCTAssertThrowsError(try ServerInput("   \n"))
        XCTAssertThrowsError(try ServerInput("https://user:secret@example.test"))
        XCTAssertThrowsError(try ServerInput("ftp://example.test"))
        XCTAssertThrowsError(try ServerInput("downtify://pair?url=https://music.local"))
    }
}

final class ProbeRedirectTests: XCTestCase {
    private func request(_ url: String, method: String = "GET", auth: Bool = false) -> URLRequest {
        var value = URLRequest(url: URL(string: url)!)
        value.httpMethod = method
        if auth { value.setValue("Bearer secret", forHTTPHeaderField: "Authorization") }
        return value
    }

    func testOnlySameHostHTTPSUpgradeOfTheProbeIsFollowed() {
        let probe = request("http://music.local/api/server/info")
        XCTAssertTrue(RedirectPolicy.allows(original: probe, redirect: request("https://music.local/api/server/info")))
        XCTAssertTrue(RedirectPolicy.allows(original: probe, redirect: request("https://MUSIC.local:8443/api/server/info")))
        XCTAssertFalse(RedirectPolicy.allows(original: probe, redirect: request("https://evil.example/api/server/info")))
        XCTAssertFalse(RedirectPolicy.allows(original: probe, redirect: request("http://music.local/login")))
        XCTAssertFalse(RedirectPolicy.allows(original: request("https://music.local/api/server/info"),
                                             redirect: request("http://music.local/api/server/info")))
    }

    func testCredentialedAndNonProbeRequestsNeverFollowRedirects() {
        let https = request("https://music.local/x")
        XCTAssertFalse(RedirectPolicy.allows(original: request("http://music.local/api/auth/pair", method: "POST"), redirect: https))
        XCTAssertFalse(RedirectPolicy.allows(original: request("http://music.local/api/auth/status", auth: true), redirect: https))
        XCTAssertFalse(RedirectPolicy.allows(original: request("http://music.local/api/server/info", auth: true),
                                             redirect: request("https://music.local/api/server/info")))
    }

    func testProbeUpgradesSavedAddressToHTTPSAfterAnAllowedRedirect() async throws {
        let service = ConnectionService(transport: RedirectedTransport(finalURL: "https://music.local/api/server/info"),
                                        store: MemorySessionStore())
        let target = try await service.probe("http://music.local")
        XCTAssertEqual(target.address.baseURL.absoluteString, "https://music.local")
    }

    func testProbeKeepsAddressWhenNotRedirected() async throws {
        let service = ConnectionService(transport: RedirectedTransport(finalURL: "http://music.local/api/server/info"),
                                        store: MemorySessionStore())
        let target = try await service.probe("http://music.local")
        XCTAssertEqual(target.address.baseURL.absoluteString, "http://music.local")
    }
}

private struct RedirectedTransport: HTTPDataLoading {
    let finalURL: String
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let response = HTTPURLResponse(url: URL(string: finalURL)!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let body = #"{"product":"Downtify","server_id":"server-id","name":"Server","api_version":1,"capabilities":{}}"#
        return (Data(body.utf8), response)
    }
}

final class SetupDiagnosticsTests: XCTestCase {
    func testDetailsDescribeTheFailureWithoutTheServerAddress() throws {
        let address = try ServerAddress("https://secret-music.example.test:8443/private-path")
        let text = SetupDiagnostics.text(for: APIError.httpStatus(403, retryAfter: nil), address: address,
                                         source: "address", appVersion: "0.1.2 (19)", systemVersion: "27.0")
        XCTAssertTrue(text.contains("error: api.httpStatus"), text)
        XCTAssertTrue(text.contains("http status: 403"), text)
        XCTAssertTrue(text.contains("scheme: https"), text)
        XCTAssertTrue(text.contains("custom port: yes"), text)
        XCTAssertTrue(text.contains("app: 0.1.2 (19)"), text)
        XCTAssertFalse(text.contains("secret-music"), text)
        XCTAssertFalse(text.contains("private-path"), text)
        XCTAssertFalse(text.contains("8443"), text)
    }

    func testCategoriesAreStableAndFreeOfAssociatedValues() {
        XCTAssertEqual(SetupDiagnostics.category(APIError.transportFailure), "api.transportFailure")
        XCTAssertEqual(SetupDiagnostics.category(ConnectionError.rateLimited(retryAfter: 30)), "connection.rateLimited")
        XCTAssertEqual(SetupDiagnostics.category(URLError(.timedOut)), "urlError.-1001")
    }
}

final class SetupErrorMessageTests: XCTestCase {
    func testServerAndProxyFailuresGetSpecificMessagesInsteadOfTheGenericOne() {
        let generic = SetupErrorMessage.text(for: URLError(.unknown))
        let specific: [Error] = [
            APIError.httpStatus(301, retryAfter: nil), APIError.httpStatus(302, retryAfter: nil),
            APIError.httpStatus(401, retryAfter: nil), APIError.httpStatus(403, retryAfter: nil),
            APIError.httpStatus(404, retryAfter: nil), APIError.httpStatus(502, retryAfter: nil),
            APIError.incompatibleProduct("Other"), APIError.unsupportedAPIVersion(9),
            APIError.decodingFailure, APIError.invalidResponse
        ]
        for error in specific {
            XCTAssertNotEqual(SetupErrorMessage.text(for: error), generic, "\(error)")
        }
    }

    func testUnreachableQRNamesTheHostForTransportFailuresOnly() {
        XCTAssertTrue(SetupErrorMessage.isUnreachable(APIError.transportFailure))
        XCTAssertTrue(SetupErrorMessage.isUnreachable(APIError.secureConnectionFailed))
        XCTAssertTrue(SetupErrorMessage.isUnreachable(APIError.insecureConnectionBlocked))
        XCTAssertFalse(SetupErrorMessage.isUnreachable(APIError.httpStatus(403, retryAfter: nil)))
        XCTAssertFalse(SetupErrorMessage.isUnreachable(ConnectionError.wrongCode))
        let text = SetupErrorMessage.unreachableQRCode(host: "music.lan")
        XCTAssertTrue(text.contains("music.lan"), text)
        XCTAssertNotEqual(text, SetupErrorMessage.text(for: APIError.transportFailure))
    }

    func testMessagesDoNotLeakAddressesOrSecrets() {
        let errors: [Error] = [APIError.httpStatus(302, retryAfter: nil), APIError.transportFailure,
                               ConnectionError.rateLimited(retryAfter: 12), ConnectionError.differentServer]
        for error in errors {
            let text = SetupErrorMessage.text(for: error)
            XCTAssertFalse(text.contains("://music"), text)
            XCTAssertFalse(text.lowercased().contains("token"), text)
        }
    }
}

private final class ScriptedConnectionTransport: HTTPDataLoading {
    struct Response {
        var status = 200
        var body = "{}"
        var headers: [String: String] = [:]

        static let serverInfo = Response(body: #"{"product":"Downtify","server_id":"server-id","name":"Checked server name","api_version":1,"capabilities":{"password_sign_in":true}}"#)
        static let session = Response(body: #"{"token":"test-token","device":{"id":"device-id"},"server":{"server_id":"server-id","name":"Auth server name"},"user":{"username":"maria","role":"user"}}"#)
    }

    private var responses: [Response]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [Response]) {
        self.responses = responses
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        guard !responses.isEmpty else { throw APIError.invalidResponse }
        let next = responses.removeFirst()
        let url = try XCTUnwrap(request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: next.status, httpVersion: nil, headerFields: next.headers))
        return (Data(next.body.utf8), response)
    }
}
