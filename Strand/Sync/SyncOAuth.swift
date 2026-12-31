import Foundation
import AuthenticationServices
import CryptoKit
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Client-side pieces of the hosted-sync OAuth sign-in ("Continue with Apple" /
/// "Continue with Google"). Each flow yields the provider's OIDC ID token, which the
/// app then sends to `POST /api/v1/auth/oauth` — the server verifies it against the
/// provider's JWKS (`OAuthTokenVerifier`) and links or creates the account.
///
/// Nothing here runs unless the user taps a provider button — offline mode never
/// touches this code path (local-first, docs/SCOPE.md).

/// The result of a finished provider flow — the ID token plus whatever profile the
/// provider returned. `email` is forwarded to the server for the account-create path
/// (Apple only exposes it on the very first consent).
struct SyncOAuthCredential {
    let provider: String          // "apple" | "google" — matches OAuthLoginRequest.provider
    let idToken: String
    let email: String?
    let displayName: String?
}

enum SyncOAuthError: LocalizedError, Equatable {
    /// The app's Google iOS client ID isn't set — the button surfaces this as a hint
    /// rather than pretending to work.
    case googleNotConfigured
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .googleNotConfigured:
            return "Google sign-in isn't configured in this build yet."
        case .cancelled:
            return "Sign-in was cancelled."
        case .failed(let message):
            return message
        }
    }
}

/// OAuth configuration — read from Info.plist keys so a signed build carries its own
/// IDs (client IDs are public identifiers, not secrets — they still don't get hard-
/// coded here because a build without them must simply report "not configured").
enum SyncOAuthConfig {
    /// Google OAuth iOS client ID (`….apps.googleusercontent.com`), read from the
    /// `MovaGoogleClientID` Info.plist key. Create one in Google Cloud Console →
    /// APIs & Services → Credentials → "OAuth client ID" (iOS application type),
    /// and set the same value as the server's `mova.oauth.google-client-id`.
    static var googleClientID: String {
        (Bundle.main.object(forInfoDictionaryKey: "MovaGoogleClientID") as? String) ?? ""
    }

    static var googleConfigured: Bool { !googleClientID.isEmpty }

    /// Apple's audience is the app's own bundle ID — the server should set
    /// `mova.oauth.apple-client-id` to the same value.
    static var appleClientID: String { Bundle.main.bundleIdentifier ?? "" }
}

// MARK: - Sign in with Apple
//
// Apple sign-in runs through SwiftUI's `SignInWithAppleButton` directly at the call
// site (OnboardingWizard's AccountStep) — it manages its own ASAuthorizationController,
// so no coordinator class is needed here. The app's
// `com.apple.developer.applesignin` entitlement is what makes the flow succeed on a
// signed build; without it the system fails the request and the error surfaces to the
// user.

// MARK: - Sign in with Google

/// Google's OIDC code flow over ASWebAuthenticationSession with PKCE — the same
/// consent UX as the GoogleSignIn SDK, without the dependency. Needs an iOS-type
/// OAuth client ID (`MovaGoogleClientID` in Info.plist); the redirect is Google's
/// conventional `com.googleusercontent.apps.<id>:/oauth2callback`, which the web
/// session intercepts directly.
final class GoogleSignInCoordinator: NSObject {
    private let session: URLSession
    private var anchor: ASPresentationAnchor?
    /// The in-flight auth session, retained until its completion fires. Without this the
    /// `ASWebAuthenticationSession` local died when the continuation body returned, the
    /// session cancelled mid-consent, and — on macOS, where consent runs in the external
    /// browser — the user could finish signing in there while the callback had already
    /// gone (surfacing as "signed in, then it disappeared"). Strong capture in the
    /// completion keeps the coordinator alive until then; nil'ing this field breaks the
    /// cycle.
    private var webSession: ASWebAuthenticationSession?

    init(session: URLSession = .shared) {
        self.session = session
    }

    @MainActor
    func signIn() async throws -> SyncOAuthCredential {
        anchor = syncPresentationAnchor()
        let clientID = SyncOAuthConfig.googleClientID
        guard !clientID.isEmpty else { throw SyncOAuthError.googleNotConfigured }

        // The iOS client ID "123-abc.apps.googleusercontent.com" maps to the
        // reversed-custom-scheme redirect Google registers for native apps.
        let shortID = clientID.replacingOccurrences(of: ".apps.googleusercontent.com", with: "")
        let scheme = "com.googleusercontent.apps.\(shortID)"
        let redirectURI = "\(scheme):/oauth2callback"

        let verifier = Self.codeVerifier()
        let state = UUID().uuidString
        let nonce = UUID().uuidString

        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "code_challenge", value: Self.codeChallenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
        ]
        guard let authURL = components.url else {
            throw SyncOAuthError.failed("Couldn't build the Google sign-in URL.")
        }

        let callback: URL = try await withCheckedThrowingContinuation { cont in
            let session = ASWebAuthenticationSession(url: authURL, callbackURLScheme: scheme) { url, error in
                self.webSession = nil   // done — release the session (and the retain cycle)
                if let url {
                    cont.resume(returning: url)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    cont.resume(throwing: SyncOAuthError.cancelled)
                } else {
                    cont.resume(throwing: SyncOAuthError.failed(error?.localizedDescription ?? "Google sign-in failed."))
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            if !session.start() {
                webSession = nil
                cont.resume(throwing: SyncOAuthError.failed("Couldn't open the Google sign-in page."))
            }
        }

        let query = Dictionary(uniqueKeysWithValues: (
            URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        ).map { ($0.name, $0.value ?? "") })
        guard query["state"] == state else { throw SyncOAuthError.failed("Sign-in state mismatch.") }
        guard let code = query["code"], !code.isEmpty else {
            throw SyncOAuthError.failed(query["error"].map { "Google: \($0)" } ?? "Google returned no code.")
        }

        let idToken = try await exchange(code: code, verifier: verifier, clientID: clientID, redirectURI: redirectURI)
        let claims = Self.jwtClaims(idToken)
        guard claims["nonce"] as? String == nonce else {
            throw SyncOAuthError.failed("Sign-in nonce mismatch.")
        }
        return SyncOAuthCredential(
            provider: "google",
            idToken: idToken,
            email: claims["email"] as? String,
            displayName: claims["name"] as? String
        )
    }

    /// Authorization-code → tokens exchange at Google's token endpoint. iOS OAuth
    /// clients are public clients — PKCE stands in for a secret.
    private func exchange(code: String, verifier: String, clientID: String, redirectURI: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = [
            "code=\(code)",
            "client_id=\(clientID)",
            "redirect_uri=\(redirectURI)",
            "grant_type=authorization_code",
            "code_verifier=\(verifier)",
        ].map { $0.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? $0 }
         .joined(separator: "&")
        request.httpBody = body.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idToken = json["id_token"] as? String else {
            throw SyncOAuthError.failed("Google token exchange failed.")
        }
        return idToken
    }

    // MARK: PKCE + JWT helpers

    private static func codeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64url(Data(bytes))
    }

    private static func codeChallenge(for verifier: String) -> String {
        base64url(SHA256.hash(data: Data(verifier.utf8)).withUnsafeBytes { Data($0) })
    }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Decode the unverified claims segment of a JWT — used only for nonce/email
    /// extraction; the server does the real signature + issuer + audience verification.
    private static func jwtClaims(_ jwt: String) -> [String: Any] {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return [:] }
        var segment = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while segment.count % 4 != 0 { segment.append("=") }
        guard let data = Data(base64Encoded: segment),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return json
    }
}

extension GoogleSignInCoordinator: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor ?? ASPresentationAnchor()
    }
}

// MARK: - Presentation anchor

/// The key window, as an ASPresentationAnchor for the auth sheets — same lookup the
/// Oura flow uses, kept separate because that one compiles only under OURA_CLOUD_IMPORT.
@MainActor func syncPresentationAnchor() -> ASPresentationAnchor {
    #if os(iOS)
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    return scene?.keyWindow ?? scene?.windows.first ?? ASPresentationAnchor()
    #elseif os(macOS)
    return NSApplication.shared.keyWindow ?? NSApplication.shared.windows.first ?? ASPresentationAnchor()
    #else
    return ASPresentationAnchor()
    #endif
}
