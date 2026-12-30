import SwiftUI
import StrandDesign
import Security
#if canImport(AuthenticationServices)
import AuthenticationServices
#endif

/// The shared hosted-sync provider flow — one combined consent row plus the
/// Apple / Google sign-in buttons — so the same OAuth path exists wherever an
/// account can be created: onboarding's Account step AND the Account & sync
/// sheet (previously the buttons existed only in onboarding, so a user who
/// skipped the step had no in-app route back to provider sign-in).
///
/// The flow owns its consent + error state; the host supplies the
/// `HostedSyncStore` and gets `onSignedIn` once the server accepts the
/// provider's ID token (`POST /api/v1/auth/oauth`). The combined attestation
/// records age + terms + privacy in one tap — the server only needs it when
/// the OAuth login CREATES the account, but collecting it up front keeps the
/// consent record identical whichever path runs.
///
/// `Strand/` compiles into the macOS target too: `AuthenticationServices`
/// ships on macOS, so the Apple button works there; the Google lane needs
/// `MOVA_GOOGLE_CLIENT_ID` baked into Info.plist and reports "not configured"
/// otherwise.
struct SyncOAuthFlow: View {
    @ObservedObject var store: HostedSyncStore
    let onSignedIn: () -> Void

    @State private var attested = false
    @State private var error: String?

    /// `com.apple.developer.applesignin` is stripped on unsigned/ad-hoc builds
    /// (project.yml only honours it when signed) — without it the authorization
    /// controller fails before any network call with `AuthorizationError 1000`,
    /// so the button renders disabled with an explanation instead of erroring.
    private static let appleSignInEntitled: Bool = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let modes = SecTaskCopyValueForEntitlement(task, "com.apple.developer.applesignin" as CFString, nil) as? [String]
        else { return false }
        return modes.contains("Default")
        #else
        return true
        #endif
    }()

    init(store: HostedSyncStore, onSignedIn: @escaping () -> Void = {}) {
        self.store = store
        self.onSignedIn = onSignedIn
    }

    var body: some View {
        VStack(alignment: .leading, spacing: MovaMetrics.space3) {
            attestRow
            #if canImport(AuthenticationServices)
            if attested && Self.appleSignInEntitled && !store.isBusy {
                // The native button must never carry `.disabled`/`.opacity` —
                // wrapping it in enable-state modifiers breaks the underlying
                // ASAuthorizationController on some iOS versions and the sheet
                // fails with `AuthorizationError 1000` before any network call.
                // Gate by rendering the real button only when consent is on and
                // no sign-in is in flight — never by disabling it.
                SignInWithAppleButton(.continue) { request in
                    request.requestedScopes = [.email, .fullName]
                } onCompletion: { result in
                    handleApple(result)
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: MovaMetrics.controlHeight)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                MovaButton("Continue with Apple", systemImage: "apple.logo",
                           kind: .secondary, fullWidth: true) {}
                .disabled(true)
                .opacity(0.5)
                if attested && !Self.appleSignInEntitled {
                    Text("Apple sign-in needs a signed build — the entitlement is stripped on unsigned/ad-hoc installs. Use Google or email here.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                }
            }
            #endif
            MovaButton(store.isBusy ? "Signing in…" : "Continue with Google",
                       systemImage: "g.circle.fill", kind: .secondary, fullWidth: true) {
                Task { await runGoogle() }
            }
            .disabled(!attested || store.isBusy)
            if store.isBusy {
                HStack(spacing: MovaMetrics.space2) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Verifying with the server — the first sign-in can take a moment.")
                        .font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let error {
                Text(error)
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.statusCritical)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// One combined attestation for the OAuth path — a single tap covering the
    /// three consents (18+, terms version, privacy version) the server records
    /// on account creation. Separate rows like the email path's would bury the
    /// two buttons under them.
    private var attestRow: some View {
        Button { attested.toggle() } label: {
            HStack(alignment: .top, spacing: MovaMetrics.space2 + 2) {
                Image(systemName: attested ? "checkmark.square.fill" : "square")
                    .foregroundStyle(attested ? StrandPalette.accent : StrandPalette.textTertiary)
                Text("I am 18 or older and accept the Terms of Use (v\(Terms.currentVersion)) and Privacy Policy (v\(Terms.privacyVersion)) — my health data may be stored on the sync server.")
                    .font(StrandFont.caption)
                    .foregroundStyle(StrandPalette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(attested ? .isSelected : [])
    }

    private func runGoogle() async {
        error = nil
        do {
            let credential = try await GoogleSignInCoordinator().signIn()
            let failure = await store.signInWithOAuth(
                provider: credential.provider,
                idToken: credential.idToken,
                email: credential.email,
                ageAttested: attested
            )
            if let failure { error = failure } else { onSignedIn() }
        } catch let oauthError as SyncOAuthError {
            if oauthError != .cancelled { error = oauthError.errorDescription }
        } catch {
            self.error = error.localizedDescription
        }
    }

    #if canImport(AuthenticationServices)
    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let idToken = String(data: tokenData, encoding: .utf8) else {
                error = "Apple returned no identity token."
                return
            }
            // Apple's profile fields (email/fullName) arrive only on the first consent;
            // the server takes the email from the verified ID token either way.
            error = nil
            Task {
                let failure = await store.signInWithOAuth(
                    provider: "apple",
                    idToken: idToken,
                    email: credential.email,
                    ageAttested: attested
                )
                if let failure { error = failure } else { onSignedIn() }
            }
        case .failure(let failure):
            if let authError = failure as? ASAuthorizationError {
                if authError.code == .canceled { return }   // user dismissed — nothing to surface
                // .unknown (1000) / .failed land here when the authorization
                // request itself can't run — the usual cause is no iCloud
                // account signed in on the device (simulators always hit it).
                // The raw code stays in the message so support can map it.
                error = "Sign in with Apple couldn't complete (error \(authError.code.rawValue)). Check this device is signed into iCloud — Settings → your name — then try again."
                return
            }
            error = failure.localizedDescription
        }
    }
    #endif
}
