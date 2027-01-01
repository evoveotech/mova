import Foundation
import Security

/// Stores the opt-in hosted sync credentials (server URL, access token, refresh
/// token) in the iOS Keychain. Tokens are never logged and never written to
/// UserDefaults.
///
/// If no server URL is configured, sync is dormant — the local GRDB store
/// remains authoritative and the BLE strap path is unaffected (local-first).
struct SyncAuthManager {
    private static let defaultService = NSClassFromString("XCTestCase") == nil ? "com.mova.sync" : "com.mova.sync.tests"
    private let service: String
    /// False → reads/writes go to the UserDefaults suite, not the Keychain. False on the simulator
    /// (always) and on any build where the probe below shows the Keychain is denied — see
    /// `Self.keychainUsable`. Set once at init: the signing entitlement can't change mid-process.
    private let useKeychain: Bool

    init(service: String = SyncAuthManager.defaultService) {
        self.service = service
        #if targetEnvironment(simulator)
        self.useKeychain = false
        #else
        self.useKeychain = Self.keychainUsable(service: service)
        #endif
    }

    /// Resolution order: the build-baked `MovaDefaultSyncServerURL` Info.plist
    /// value (operator-managed via `MOVA_DEFAULT_SYNC_URL` in the xcconfigs) wins —
    /// the sync endpoint is an app-configuration decision, not a user one. The
    /// keychain-stored value is the fallback for builds shipped without a baked
    /// URL (self-hosters who set one before this change).
    var serverURL: String? {
        get {
            if let baked = Bundle.main.object(forInfoDictionaryKey: "MovaDefaultSyncServerURL") as? String,
               !baked.isEmpty { return baked }
            return read("server_url")
        }
        set { newValue.map { write("server_url", $0) } ?? delete("server_url") }
    }

    var accessToken: String? {
        get { read("access_token") }
        set { newValue.map { write("access_token", $0) } ?? delete("access_token") }
    }

    var refreshToken: String? {
        get { read("refresh_token") }
        set { newValue.map { write("refresh_token", $0) } ?? delete("refresh_token") }
    }

    var userEmail: String? {
        get { read("user_email") }
        set { newValue.map { write("user_email", $0) } ?? delete("user_email") }
    }

    var userId: String? {
        get { read("user_id") }
        set { newValue.map { write("user_id", $0) } ?? delete("user_id") }
    }

    var displayName: String? {
        get { read("display_name") }
        set { newValue.map { write("display_name", $0) } ?? delete("display_name") }
    }

    /// Mailbox control proven on the server (code/link/OAuth). Persisted so the
    /// verify prompt survives process death; absent → unverified.
    var emailVerified: Bool {
        get { read("email_verified") == "1" }
        set { write("email_verified", newValue ? "1" : "0") }
    }

    /// Linked sign-in providers ("google" / "apple"), comma-joined under one key —
    /// the same shape `GET /api/v1/account` returns (spec §3.1). Written at OAuth
    /// sign-in, refreshed by the account call on each sync pass, left empty for
    /// password-only accounts. Persisted so the provider chip renders offline.
    var providers: [String] {
        get { read("auth_providers")?.split(separator: ",").map(String.init) ?? [] }
        set { newValue.isEmpty ? delete("auth_providers") : write("auth_providers", newValue.joined(separator: ",")) }
    }

    /// Spec 010 — the E2E data key (base64), written at opt-in or after a
    /// successful recovery-phrase unlock. Same store as the tokens — keychain
    /// when usable, the app-sandbox suite otherwise. Losing it just means the
    /// phrase prompt re-appears; it is not itself the recovery material.
    var e2eDek: Data? {
        get { read("e2e_dek").flatMap { Data(base64Encoded: $0) } }
        set { newValue.map { write("e2e_dek", $0.base64EncodedString()) } ?? delete("e2e_dek") }
    }

    /// True when the user has opted in and configured a server URL + tokens.
    var isConfigured: Bool {
        guard let url = serverURL, !url.isEmpty,
              let token = accessToken, !token.isEmpty else { return false }
        return true
    }

    /// Clears all credentials (called on logout or account deletion).
    mutating func clear() {
        delete("server_url")
        delete("access_token")
        delete("refresh_token")
        delete("user_email")
        delete("user_id")
        delete("display_name")
        delete("email_verified")
        delete("auth_providers")
        delete("e2e_dek")
    }

    // == Storage helpers ==
    // On the simulator a build without embedded entitlements (e.g. the
    // documented `CODE_SIGNING_ALLOWED=NO` fast-compile loop, or any
    // linker-signed/ad-hoc product) gets no `application-identifier`, so
    // securityd denies EVERY SecItem call with -34018 — the session silently
    // never persists and sign-in appears to do nothing. The same denial hits
    // DEVICE and macOS builds signed ad-hoc / unsigned ("Sign to Run Locally"
    // — how the staging app is normally built), where the previous
    // simulator-only fallback meant OAuth succeeded server-side but the tokens
    // were silently dropped and the account "disappeared" on the next
    // session reload. So the backend is now picked by a live probe at init:
    // keychain when it answers, the UserDefaults suite when it can't. The suite
    // is plaintext inside the app sandbox — strictly weaker than the keychain,
    // but strictly better than a session that never persists; the README/
    // signed-build path is unchanged. `service` doubles as the suite name so
    // XCTest stays isolated.
    private var store: UserDefaults { UserDefaults(suiteName: service) ?? .standard }

    /// One write/delete round-trip against a probe item. `errSecSuccess` means the
    /// build holds a keychain grant; anything else (the usual answer is
    /// `errSecMissingEntitlement`, -34018) means this signing state has none.
    private static func keychainUsable(service: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "mova_keychain_probe",
        ]
        SecItemDelete(query as CFDictionary)   // clear any stale probe item first
        var attrs = query
        attrs[kSecValueData as String] = Data("1".utf8)
        let status = SecItemAdd(attrs as CFDictionary, nil)
        SecItemDelete(query as CFDictionary)
        return status == errSecSuccess
    }

    private func write(_ key: String, _ value: String) {
        guard useKeychain else { store.set(value, forKey: key); return }
        keychainWrite(key, value)
    }

    private func read(_ key: String) -> String? {
        guard useKeychain else { return store.string(forKey: key) }
        return keychainRead(key)
    }

    private func delete(_ key: String) {
        guard useKeychain else { store.removeObject(forKey: key); return }
        keychainDelete(key)
    }

    private func keychainWrite(_ key: String, _ value: String) {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        SecItemAdd(attrs as CFDictionary, nil)
    }

    private func keychainRead(_ key: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private func keychainDelete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
