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

    init(service: String = SyncAuthManager.defaultService) {
        self.service = service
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
    }

    // == Storage helpers ==
    // On the simulator a build without embedded entitlements (e.g. the
    // documented `CODE_SIGNING_ALLOWED=NO` fast-compile loop, or any
    // linker-signed/ad-hoc product) gets no `application-identifier`, so
    // securityd denies EVERY SecItem call with -34018 — the session silently
    // never persists and sign-in appears to do nothing. Simulator builds keep
    // the session in a UserDefaults suite instead; device builds keep the
    // keychain. `service` doubles as the suite name so XCTest stays isolated.
    #if targetEnvironment(simulator)
    private var store: UserDefaults { UserDefaults(suiteName: service) ?? .standard }

    private func write(_ key: String, _ value: String) {
        store.set(value, forKey: key)
    }

    private func read(_ key: String) -> String? {
        store.string(forKey: key)
    }

    private func delete(_ key: String) {
        store.removeObject(forKey: key)
    }
    #else
    private func write(_ key: String, _ value: String) {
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

    private func read(_ key: String) -> String? {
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

    private func delete(_ key: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
        SecItemDelete(query as CFDictionary)
    }
    #endif
}
