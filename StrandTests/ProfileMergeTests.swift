import XCTest
@testable import Strand

/// The unified-profile merge (docs/proposals/unified-profile-sync.md §3.3) — the
/// pure `ProfileMerge.merge` over the fixed §5.1 case matrix, plus the
/// first-sign-in bootstrap and a multi-field "remote wins only that field" case.
/// The same expectations are pinned verbatim on the Kotlin twin (the oracle's
/// stdout is printed by the standalone harness, `swiftc -O ProfileDocument.swift
/// main.swift`).
final class ProfileMergeTests: XCTestCase {

    /// Builds a document carrying a single field at a given timestamp — nil value
    /// = the field is absent (the "∅" rows of the matrix).
    private func doc(_ key: String, _ value: ProfileFieldValue?, _ ts: Int64) -> ProfileDocument {
        var fields = ProfileFields()
        if let value { fields.set(value, forKey: key) }
        let timestamps: [String: Int64] = value == nil ? [:] : [key: ts]
        return ProfileDocument(fields: fields, fieldTimestamps: timestamps,
                               updatedAt: timestamps.values.max() ?? 0)
    }

    private func merged(_ key: String,
                        local: ProfileFieldValue?, _ localTs: Int64,
                        remote: ProfileFieldValue?, _ remoteTs: Int64) -> ProfileDocument {
        ProfileMerge.merge(local: doc(key, local, localTs), remote: doc(key, remote, remoteTs))
    }

    // MARK: - §5.1 case matrix (weightKg is the spec's worked example)

    func testCase1_RemoteNewerWins() {
        let m = merged("weightKg", local: .number(70), 100, remote: .number(75), 200)
        XCTAssertEqual(m.fields.weightKg, 75)
        XCTAssertEqual(m.fieldTimestamps["weightKg"], 200)
        XCTAssertEqual(m.updatedAt, 200)
    }

    func testCase2_LocalNewerWins() {
        let m = merged("weightKg", local: .number(70), 200, remote: .number(75), 100)
        XCTAssertEqual(m.fields.weightKg, 70)
        XCTAssertEqual(m.fieldTimestamps["weightKg"], 200)
    }

    func testCase3_TieKeepsLocal() {
        let m = merged("weightKg", local: .number(70), 150, remote: .number(75), 150)
        XCTAssertEqual(m.fields.weightKg, 70)
        XCTAssertEqual(m.fieldTimestamps["weightKg"], 150)
    }

    func testCase4_BothUntimestampedKeepsLocal() {
        let m = merged("weightKg", local: .number(70), 0, remote: .number(75), 0)
        XCTAssertEqual(m.fields.weightKg, 70)
        XCTAssertEqual(m.fieldTimestamps["weightKg"], 0)
    }

    func testCase5_RemoteOnlyFillsAbsentLocal() {
        let m = merged("weightKg", local: nil, 0, remote: .number(75), 200)
        XCTAssertEqual(m.fields.weightKg, 75)
        XCTAssertEqual(m.fieldTimestamps["weightKg"], 200)
    }

    func testCase6_RemoteAbsentKeepsLocal() {
        let m = merged("weightKg", local: .number(70), 100, remote: nil, 0)
        XCTAssertEqual(m.fields.weightKg, 70)
        XCTAssertEqual(m.fieldTimestamps["weightKg"], 100)
    }

    func testCase7_BothAbsentStaysAbsent() {
        let m = merged("weightKg", local: nil, 0, remote: nil, 0)
        XCTAssertNil(m.fields.weightKg)
        XCTAssertNil(m.fieldTimestamps["weightKg"])
        XCTAssertEqual(m.updatedAt, 0)
    }

    /// Timestamps decide, never the value: a "worse-looking" local date still wins
    /// when its clock is newer.
    func testCase8_StringFieldMergesByTimestampNotValue() {
        let m = merged("dateOfBirth", local: .text("1990-05-12"), 100, remote: .text("1985-01-01"), 50)
        XCTAssertEqual(m.fields.dateOfBirth, "1990-05-12")
        XCTAssertEqual(m.fieldTimestamps["dateOfBirth"], 100)
    }

    /// Arrays merge as whole-field values, never element-wise — a winning EMPTY
    /// array (conventional zones) replaces the local five.
    func testCase9_WholeFieldWinIncludingEmptyArray() {
        let m = merged("hrZoneThresholds",
                       local: .integers([180, 170, 160, 150, 140]), 100,
                       remote: .integers([]), 200)
        XCTAssertEqual(m.fields.hrZoneThresholds, [])
        XCTAssertEqual(m.fieldTimestamps["hrZoneThresholds"], 200)
    }

    // MARK: - Bootstrap & multi-field

    /// First sign-in on the first device: no remote document (404 → empty), so the
    /// merged document is the local one verbatim — what the bootstrap PUT pushes.
    func testBootstrap_NoRemoteKeepsLocalVerbatim() {
        var fields = ProfileFields()
        fields.weightKg = 70
        fields.sex = "male"
        let local = ProfileDocument(fields: fields,
                                    fieldTimestamps: ["weightKg": 100],
                                    updatedAt: 100)
        let remote = ProfileDocument(fields: ProfileFields(), fieldTimestamps: [:], updatedAt: 0)
        let m = ProfileMerge.merge(local: local, remote: remote)
        XCTAssertEqual(m.fields, local.fields)
        // Every present field carries the winning side's timestamp — a local field
        // that was never stamped wins with an explicit 0 (equivalent to absent on
        // the wire, but unambiguous about which side won).
        XCTAssertEqual(m.fieldTimestamps, ["weightKg": 100, "sex": 0])
        XCTAssertEqual(m.updatedAt, 100)
    }

    /// The point of per-field (not whole-document) LWW: remote's newer `sex` wins
    /// while local's newer `weightKg`/`heightCm` survive — a stale device can't
    /// clobber unrelated fields.
    func testRemoteWinsOnlyTheFieldItEditedLast() {
        var localFields = ProfileFields()
        localFields.weightKg = 70
        localFields.heightCm = 178
        var remoteFields = ProfileFields()
        remoteFields.weightKg = 80
        remoteFields.sex = "female"
        let local = ProfileDocument(fields: localFields,
                                    fieldTimestamps: ["weightKg": 200, "heightCm": 100],
                                    updatedAt: 200)
        let remote = ProfileDocument(fields: remoteFields,
                                     fieldTimestamps: ["weightKg": 50, "sex": 300],
                                     updatedAt: 300)
        let m = ProfileMerge.merge(local: local, remote: remote)
        XCTAssertEqual(m.fields.weightKg, 70)          // local newer — kept
        XCTAssertEqual(m.fields.heightCm, 178)         // local only — kept
        XCTAssertEqual(m.fields.sex, "female")         // remote only — filled
        XCTAssertEqual(m.fieldTimestamps["weightKg"], 200)
        XCTAssertEqual(m.fieldTimestamps["heightCm"], 100)
        XCTAssertEqual(m.fieldTimestamps["sex"], 300)
        XCTAssertEqual(m.updatedAt, 300)               // the max winning timestamp
    }

    /// The document's wire shape (§3.2): present fields encode, absent fields are
    /// simply not in `fields`, and timestamps round-trip as epoch-ms ints.
    func testDocumentCodableRoundTrip() throws {
        var fields = ProfileFields()
        fields.weightKg = 75.5
        fields.hrZoneThresholds = [180, 170, 160, 150, 140]
        let doc = ProfileDocument(fields: fields,
                                  fieldTimestamps: ["weightKg": 1_720_000_000_000],
                                  updatedAt: 1_720_000_000_000)
        let data = try JSONEncoder().encode(doc)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let wireFields = try XCTUnwrap(json["fields"] as? [String: Any])
        XCTAssertNil(wireFields["sex"])                    // unset → absent, not null
        XCTAssertNil(wireFields["waistCm"])
        XCTAssertEqual(wireFields["weightKg"] as? Double, 75.5)
        XCTAssertEqual(try JSONDecoder().decode(ProfileDocument.self, from: data), doc)
    }
}

/// Provider persistence (spec §3.1): the `auth.providers` cache beside the tokens —
/// written per auth path, refreshed by `GET /api/v1/account`, cleared on logout.
final class ProfileProviderPersistenceTests: XCTestCase {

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

    /// The keychain round-trip every UI surface relies on: written once, a fresh
    /// `SyncAuthManager` instance reads the same provider list (offline chip).
    func testProvidersRoundTripThroughKeychain() {
        auth.providers = ["google"]
        XCTAssertEqual(SyncAuthManager().providers, ["google"])
        auth.providers = ["google", "apple"]
        XCTAssertEqual(SyncAuthManager().providers, ["google", "apple"])
        auth.providers = []
        XCTAssertEqual(SyncAuthManager().providers, [])   // empty deletes the key
        auth.clear()
        XCTAssertEqual(SyncAuthManager().providers, [])
    }

    /// OAuth sign-in writes the used provider (`["google"]` / `["apple"]`).
    func testOAuthSignInPersistsProvider() async throws {
        OuraURLProtocolStub.queue = [
            .init(status: 200, body: Data(#"{"accessToken":"at","refreshToken":"rt","emailVerified":true}"#.utf8))
        ]
        _ = try await client().oauth(provider: "google", idToken: "t", email: "a@b.c",
                                     acceptedTermsVersion: "1.0", acceptedPrivacyVersion: "1.0",
                                     ageAttested: true)
        XCTAssertEqual(auth.providers, ["google"])
    }

    /// The email/password path leaves providers empty — `GET /account` fills them later.
    func testEmailLoginLeavesProvidersEmpty() async throws {
        auth.providers = ["google"]   // a stale chip from an earlier session must not survive
        OuraURLProtocolStub.queue = [
            .init(status: 200, body: Data(#"{"accessToken":"at","refreshToken":"rt","emailVerified":false}"#.utf8))
        ]
        _ = try await client().login(email: "a@b.c", password: "x")
        XCTAssertEqual(auth.providers, [])
    }

    /// `GET /api/v1/account` decodes the §3.1 shape — providers + hasPassword.
    func testAccountResponseDecodesProviders() async throws {
        auth.accessToken = "at"
        OuraURLProtocolStub.queue = [
            .init(status: 200, body: Data(#"{"email":"a@b.c","displayName":"T","emailVerified":true,"providers":["google"],"hasPassword":true}"#.utf8))
        ]
        let account = try await client().account()
        XCTAssertEqual(account.providers, ["google"])
        XCTAssertEqual(account.hasPassword, true)
        XCTAssertEqual(OuraURLProtocolStub.requestedURLs.last?.path, "/api/v1/account")
    }

    /// `GET /api/v1/profile` → nil on 404 (the first-device bootstrap branch).
    func testFetchProfile404DecodesAsNil() async throws {
        auth.accessToken = "at"
        OuraURLProtocolStub.queue = [.init(status: 404, body: Data())]
        let doc = try await client().fetchProfile()
        XCTAssertNil(doc)
        XCTAssertEqual(OuraURLProtocolStub.requestedURLs.last?.path, "/api/v1/profile")
    }

    /// `PUT /api/v1/profile` sends the merged document and decodes the server's copy.
    func testPutProfileSendsMergedDocument() async throws {
        auth.accessToken = "at"
        let serverDoc = #"{"fields":{"weightKg":75},"fieldTimestamps":{"weightKg":200},"updatedAt":200}"#
        OuraURLProtocolStub.queue = [.init(status: 200, body: Data(serverDoc.utf8))]
        var fields = ProfileFields()
        fields.weightKg = 75
        let returned = try await client().putProfile(
            ProfileDocument(fields: fields, fieldTimestamps: ["weightKg": 200], updatedAt: 200))
        XCTAssertEqual(returned.fields.weightKg, 75)
        XCTAssertEqual(returned.updatedAt, 200)
        XCTAssertEqual(OuraURLProtocolStub.requestedURLs.last?.path, "/api/v1/profile")
    }
}
