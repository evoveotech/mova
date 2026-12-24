import XCTest
@testable import Strand

/// Stubbed-transport coverage for the email-verification client calls added
/// with the backend feature: request shape, `emailVerified` parsing, and
/// keychain persistence — no live server needed (mirrors the live E2E the
/// curl-level test can't drive, since codes are only server-logged).
final class SyncEmailVerificationTests: XCTestCase {

    private var auth: SyncAuthManager!

    override func setUp() {
        super.setUp()
        auth = SyncAuthManager()
        auth.clear()
        OuraURLProtocolStub.reset()
    }

    override func tearDown() {
        auth.clear()
        OuraURLProtocolStub.reset()
        super.tearDown()
    }

    private func client() -> SyncHttpClient {
        SyncHttpClient(
            auth: auth,
            config: SyncConfig(serverURL: URL(string: "http://stub.local")!),
            session: OuraURLProtocolStub.session()
        )
    }

    func testLoginPersistsEmailVerified() async throws {
        OuraURLProtocolStub.queue = [
            .init(status: 200, body: authResponse(emailVerified: true))
        ]
        let resp = try await client().login(email: "a@b.c", password: "x")
        XCTAssertEqual(resp.emailVerified, true)
        XCTAssertTrue(auth.emailVerified)
    }

    func testRegisterDefaultsUnverified() async throws {
        OuraURLProtocolStub.queue = [
            .init(status: 200, body: authResponse(emailVerified: false))
        ]
        let resp = try await client().register(
            email: "a@b.c", password: "x", displayName: nil,
            acceptedTermsVersion: "1.0", acceptedPrivacyVersion: "1.0",
            ageAttested: true)
        XCTAssertEqual(resp.emailVerified, false)
        XCTAssertFalse(auth.emailVerified)
    }

    /// Pre-verification servers omit the key — decoding must tolerate it and
    /// treat the account as unverified rather than crashing.
    func testMissingFlagDecodesAsUnverified() async throws {
        var obj = try JSONSerialization.jsonObject(with: authResponse(emailVerified: true)) as! [String: Any]
        obj.removeValue(forKey: "emailVerified")
        OuraURLProtocolStub.queue = [
            .init(status: 200, body: try JSONSerialization.data(withJSONObject: obj))
        ]
        let resp = try await client().login(email: "a@b.c", password: "x")
        XCTAssertNil(resp.emailVerified)
        XCTAssertFalse(auth.emailVerified)
    }

    func testVerifyEmailPostsCodeAndFlipsFlag() async throws {
        OuraURLProtocolStub.queue = [.init(status: 204, body: Data())]
        try await client().verifyEmail(email: "a@b.c", code: "105863")
        XCTAssertTrue(auth.emailVerified)
        let url = try XCTUnwrap(OuraURLProtocolStub.requestedURLs.last)
        XCTAssertEqual(url.path, "/api/v1/auth/email/verify")
    }

    func testVerifyEmailWrongCodeSurfacesError() async throws {
        OuraURLProtocolStub.queue = [
            .init(status: 400, body: Data(#"{"error":"Invalid or expired verification code."}"#.utf8))
        ]
        do {
            try await client().verifyEmail(email: "a@b.c", code: "000000")
            XCTFail("expected throw")
        } catch {
            XCTAssertFalse(auth.emailVerified)
        }
    }

    func testResendVerificationPostsEmail() async throws {
        OuraURLProtocolStub.queue = [.init(status: 204, body: Data())]
        try await client().resendVerification(email: "a@b.c")
        let url = try XCTUnwrap(OuraURLProtocolStub.requestedURLs.last)
        XCTAssertEqual(url.path, "/api/v1/auth/email/resend")
    }

    private func authResponse(emailVerified: Bool) -> Data {
        Data("""
        {"accessToken":"at","refreshToken":"rt","userId":"u1","email":"a@b.c","displayName":"T","emailVerified":\(emailVerified)}
        """.utf8)
    }
}
