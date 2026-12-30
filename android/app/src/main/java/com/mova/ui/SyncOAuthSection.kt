package com.mova.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Login
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.mova.R
import com.mova.sync.GoogleSignInCoordinator
import com.mova.sync.HostedSyncController
import com.mova.sync.SyncOAuthError
import kotlinx.coroutines.launch

/**
 * The shared hosted-sync provider flow — one combined consent row plus the
 * Google sign-in button — so the same OAuth path exists wherever an account
 * can be created: onboarding's Account step AND the Account & sync screen.
 * Mirror of iOS `SyncOAuthFlow` (its Apple button has no Android analogue —
 * `ASAuthorizationController` is an Apple-platform API).
 *
 * The flow owns its consent + error state; the host supplies the
 * [HostedSyncController] and gets [onSignedIn] once the server accepts the
 * provider's ID token (`POST /api/v1/auth/oauth`). The combined attestation
 * records age + terms + privacy in one tap — the server only needs it when
 * the OAuth login CREATES the account, but collecting it up front keeps the
 * consent record identical whichever path runs.
 */
@Composable
fun SyncOAuthSection(
    controller: HostedSyncController,
    onSignedIn: () -> Unit = {},
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var attested by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    // Custom Tabs report no cancel signal: if the user backed out of the tab the
    // only observable is this composable resuming without a delivered redirect —
    // resolve the dangling attempt as cancelled (mirrors iOS's .canceledLogin).
    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_RESUME) GoogleSignInCoordinator.onHostResumed()
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        // One combined attestation for the OAuth path — a single tap covering the
        // three consents (18+, terms version, privacy version) the server records
        // on account creation. Separate rows like the email path's would bury the
        // button under them. Mirror of iOS `SyncOAuthFlow.attestRow`.
        AttestRow(
            text = stringResource(
                R.string.sync_oauth_attest,
                Terms.CURRENT_VERSION,
                Terms.PRIVACY_VERSION,
            ),
            checked = attested,
            onToggle = { attested = !attested },
        )
        MovaButton(
            text = stringResource(
                if (controller.busy) R.string.sync_signing_in else R.string.sync_continue_with_google,
            ),
            leadingIcon = Icons.AutoMirrored.Filled.Login,
            kind = MovaButtonKind.Secondary,
            fullWidth = true,
            onClick = {
                scope.launch {
                    error = null
                    try {
                        val credential = GoogleSignInCoordinator.signIn(context)
                        val failure = controller.signInWithOAuth(
                            provider = credential.provider,
                            idToken = credential.idToken,
                            email = credential.email,
                            ageAttested = attested,
                        )
                        if (failure != null) {
                            error = failure
                        } else {
                            controller.ensureWorkerScheduled()
                            onSignedIn()
                        }
                    } catch (oauthError: SyncOAuthError) {
                        if (oauthError != SyncOAuthError.Cancelled) error = oauthError.message
                    } catch (e: Exception) {
                        error = e.message
                    }
                }
            },
            enabled = attested && !controller.busy,
        )
        // Live progress while the server verifies the token — a bare
        // "Signing in…" button reads as a hang on a slow first fetch.
        // Mirror of iOS `SyncOAuthFlow`'s isBusy row.
        if (controller.busy) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                CircularProgressIndicator(
                    modifier = Modifier.size(14.dp),
                    strokeWidth = 2.dp,
                    color = Palette.textTertiary,
                )
                Text(
                    stringResource(R.string.sync_signing_in_hint),
                    style = MovaType.footnote,
                    color = Palette.textTertiary,
                )
            }
        }
        error?.let {
            Text(it, style = MovaType.footnote, color = Palette.statusCritical)
        }
    }
}
