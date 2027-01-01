package com.mova.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.clickable
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.Badge
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CloudSync
import androidx.compose.material.icons.filled.Dns
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.AddLink
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Key
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MarkEmailRead
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import com.mova.BuildConfig
import com.mova.R
import com.mova.sync.HostedSyncController
import com.mova.sync.ShareLinkInfo
import com.mova.sync.SyncStreamPendingReason
import com.mova.sync.SyncStreamState
import com.mova.sync.SyncStreamStatus
import java.text.DateFormat
import java.util.Date
import kotlinx.coroutines.launch
import androidx.compose.runtime.LaunchedEffect

/**
 * Hosted sync & account screen: sign in, create account, and manage the
 * opt-in cloud sync. Reached from Settings → "Account & sync".
 *
 * Local-first rules the copy and behaviour both honour: MOVA works fully
 * without an account; signing in only adds a secondary cloud copy, and the
 * on-device store stays authoritative (docs/SCOPE.md, docs/SYNC_PROTOCOL.md).
 *
 * Mirror of iOS `HostedSyncView`.
 */
@Composable
fun SyncAccountScreen() {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val controller = remember { HostedSyncController.shared(context) }
    val scope = rememberCoroutineScope()

    var signUpMode by remember { mutableStateOf(false) }
    var email by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var confirmPassword by remember { mutableStateOf("") }
    var displayName by remember { mutableStateOf("") }
    var ageChecked by remember { mutableStateOf(false) }
    var termsChecked by remember { mutableStateOf(false) }
    var privacyChecked by remember { mutableStateOf(false) }
    var serverEdit by remember { mutableStateOf(controller.serverUrl) }
    var error by remember { mutableStateOf<String?>(null) }
    var info by remember { mutableStateOf<String?>(null) }
    var showDeleteConfirm by remember { mutableStateOf(false) }
    var showChangePassword by remember { mutableStateOf(false) }
    var currentPassword by remember { mutableStateOf("") }
    var newPassword by remember { mutableStateOf("") }
    var verifyCode by remember { mutableStateOf("") }
    var verifyError by remember { mutableStateOf<String?>(null) }
    var verifyInfo by remember { mutableStateOf<String?>(null) }
    var streamsExpanded by remember { mutableStateOf(false) }
    var shareLabel by remember { mutableStateOf("") }
    var createdShareUrl by remember { mutableStateOf<String?>(null) }
    var shareToRevoke by remember { mutableStateOf<ShareLinkInfo?>(null) }
    var showE2eEnableConfirm by remember { mutableStateOf(false) }
    var e2ePhrase by remember { mutableStateOf<List<String>?>(null) }
    var unlockPhrase by remember { mutableStateOf("") }
    var unlockError by remember { mutableStateOf<String?>(null) }
    var showE2eDisableConfirm by remember { mutableStateOf(false) }

    // Spec 035 — the per-stream surface fetches `status()` once per open
    // while signed in; failures degrade to cursor-only states. Spec 039 —
    // the share list refreshes on the same open.
    LaunchedEffect(controller.signedIn) {
        if (controller.signedIn) {
            controller.refreshStreamStatuses()
            controller.refreshShares()
            controller.refreshE2e()
        }
    }

    ScreenScaffold(
        title = stringResource(R.string.sync_account_title),
        subtitle = stringResource(
            if (controller.signedIn) R.string.sync_account_subtitle_in
            else R.string.sync_account_subtitle_out
        ),
    ) {
        if (!controller.signedIn) {
            // The endpoint is operator-managed: a build carrying a baked
            // MOVA_DEFAULT_SYNC_URL never offers the editor (the iOS twin shows the
            // URL as read-only text on the account card). Only fork/self-host
            // builds — where the baked value is empty and the stored URL is the
            // fallback — need this card.
            if (BuildConfig.MOVA_DEFAULT_SYNC_URL.isBlank()) {
                SettingsCard(
                    icon = Icons.Filled.Dns,
                    title = stringResource(R.string.sync_server_title),
                    blurb = stringResource(R.string.sync_server_blurb),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        SyncField(
                            value = serverEdit,
                            onValueChange = { serverEdit = it },
                            label = stringResource(R.string.sync_server_url_hint),
                            keyboardType = KeyboardType.Uri,
                        )
                        MovaButton(
                            text = stringResource(R.string.sync_save_server),
                            leadingIcon = Icons.Filled.Check,
                            kind = MovaButtonKind.Secondary,
                            fullWidth = true,
                            onClick = { controller.updateServerUrl(serverEdit) },
                            enabled = serverEdit.trim() != controller.serverUrl,
                        )
                    }
                }
            }

            // Provider sign-in — mirror of iOS `HostedSyncView.oauthCard`: the same
            // shared flow the onboarding Account step runs, so a user who skipped
            // the step can still reach Google sign-in from here.
            SettingsCard(
                icon = Icons.Filled.Badge,
                title = stringResource(R.string.sync_oauth_card_title),
                blurb = stringResource(R.string.sync_oauth_card_blurb),
            ) {
                SyncOAuthSection(controller = controller)
            }

            SettingsCard(
                icon = Icons.Filled.AccountCircle,
                title = stringResource(
                    if (signUpMode) R.string.sync_create_account else R.string.sync_sign_in
                ),
                blurb = stringResource(R.string.sync_auth_blurb),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SyncField(
                        value = email,
                        onValueChange = { email = it },
                        label = stringResource(R.string.sync_email),
                        keyboardType = KeyboardType.Email,
                    )
                    if (signUpMode) {
                        SyncField(
                            value = displayName,
                            onValueChange = { displayName = it },
                            label = stringResource(R.string.sync_display_name),
                        )
                    }
                    SyncField(
                        value = password,
                        onValueChange = { password = it },
                        label = stringResource(R.string.sync_password),
                        secret = true,
                    )
                    if (signUpMode) {
                        SyncField(
                            value = confirmPassword,
                            onValueChange = { confirmPassword = it },
                            label = stringResource(R.string.sync_confirm_password),
                            secret = true,
                        )
                        AttestRow(
                            text = stringResource(R.string.sync_attest_age),
                            checked = ageChecked,
                            onToggle = { ageChecked = !ageChecked },
                        )
                        AttestRow(
                            text = stringResource(R.string.sync_attest_terms, Terms.CURRENT_VERSION),
                            checked = termsChecked,
                            onToggle = { termsChecked = !termsChecked },
                        )
                        AttestRow(
                            text = stringResource(R.string.sync_attest_privacy, Terms.PRIVACY_VERSION),
                            checked = privacyChecked,
                            onToggle = { privacyChecked = !privacyChecked },
                        )
                    }

                    error?.let {
                        Text(it, style = MovaType.footnote, color = Palette.statusCritical)
                    }
                    info?.let {
                        Text(it, style = MovaType.footnote, color = Palette.accent)
                    }

                    if (!signUpMode) {
                        MovaButton(
                            text = stringResource(
                                if (controller.busy) R.string.sync_signing_in else R.string.sync_sign_in
                            ),
                            leadingIcon = Icons.Filled.AccountCircle,
                            kind = MovaButtonKind.Primary,
                            fullWidth = true,
                            onClick = {
                                scope.launch {
                                    error = null; info = null
                                    error = controller.signIn(email, password)
                                    if (error == null) controller.ensureWorkerScheduled()
                                }
                            },
                            enabled = email.isNotBlank() && password.isNotBlank() && !controller.busy,
                        )
                        MovaButton(
                            text = stringResource(R.string.sync_forgot),
                            kind = MovaButtonKind.Tertiary,
                            onClick = {
                                scope.launch {
                                    error = null
                                    val failure = controller.forgotPassword(email)
                                    if (failure != null) error = failure
                                    else info = context.getString(R.string.sync_forgot_sent)
                                }
                            },
                            enabled = email.isNotBlank() && !controller.busy,
                        )
                        MovaButton(
                            text = stringResource(R.string.sync_new_here),
                            kind = MovaButtonKind.Secondary,
                            fullWidth = true,
                            onClick = { signUpMode = true; error = null; info = null },
                        )
                    } else {
                        MovaButton(
                            text = stringResource(
                                if (controller.busy) R.string.sync_creating else R.string.sync_create_account
                            ),
                            leadingIcon = Icons.Filled.AccountCircle,
                            kind = MovaButtonKind.Primary,
                            fullWidth = true,
                            onClick = {
                                scope.launch {
                                    error = null; info = null
                                    if (password != confirmPassword) {
                                        error = context.getString(R.string.sync_passwords_mismatch)
                                        return@launch
                                    }
                                    error = controller.signUp(email, password, displayName)
                                    if (error == null) controller.ensureWorkerScheduled()
                                }
                            },
                            enabled = email.isNotBlank() && password.length >= 8 &&
                                ageChecked && termsChecked && privacyChecked && !controller.busy,
                        )
                        MovaButton(
                            text = stringResource(R.string.sync_have_account),
                            kind = MovaButtonKind.Secondary,
                            fullWidth = true,
                            onClick = { signUpMode = false; error = null; info = null },
                        )
                    }
                }
            }
        } else {
            // Mailbox-control prompt — stays up until the emailed code/link is
            // confirmed (or OAuth asserted the address). Mirror of iOS
            // `HostedSyncView.verifyCard`.
            if (!controller.emailVerified) {
                SettingsCard(
                    icon = Icons.Filled.MarkEmailRead,
                    title = stringResource(R.string.sync_verify_title),
                    blurb = stringResource(R.string.sync_verify_blurb),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        SyncField(
                            value = verifyCode,
                            onValueChange = { verifyCode = it.filter(Char::isDigit).take(6) },
                            label = stringResource(R.string.sync_verify_code),
                            keyboardType = KeyboardType.NumberPassword,
                        )
                        verifyError?.let {
                            Text(it, style = MovaType.footnote, color = Palette.statusCritical)
                        }
                        verifyInfo?.let {
                            Text(it, style = MovaType.footnote, color = Palette.accent)
                        }
                        MovaButton(
                            text = stringResource(
                                if (controller.busy) R.string.sync_verifying else R.string.sync_verify
                            ),
                            leadingIcon = Icons.Filled.MarkEmailRead,
                            kind = MovaButtonKind.Primary,
                            fullWidth = true,
                            onClick = {
                                scope.launch {
                                    verifyError = null; verifyInfo = null
                                    val failure = controller.verifyEmail(verifyCode)
                                    if (failure != null) verifyError = failure
                                    else {
                                        verifyCode = ""
                                        info = context.getString(R.string.sync_verified)
                                    }
                                }
                            },
                            enabled = verifyCode.length == 6 && !controller.busy,
                        )
                        MovaButton(
                            text = stringResource(R.string.sync_verify_resend),
                            kind = MovaButtonKind.Tertiary,
                            onClick = {
                                scope.launch {
                                    verifyError = null; verifyInfo = null
                                    val failure = controller.resendVerification()
                                    if (failure != null) verifyError = failure
                                    else verifyInfo = context.getString(R.string.sync_verify_sent)
                                }
                            },
                            enabled = !controller.busy,
                        )
                    }
                }
            }

            SettingsCard(
                icon = Icons.Filled.AccountCircle,
                title = stringResource(R.string.sync_account_card_title),
                blurb = stringResource(R.string.sync_account_card_blurb),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    controller.displayName?.takeIf { it.isNotBlank() }?.let {
                        Text(it, style = MovaType.headline, color = Palette.textPrimary)
                    }
                    Text(
                        controller.email ?: stringResource(R.string.sync_sign_in),
                        style = MovaType.subhead,
                        color = Palette.textSecondary,
                    )
                    Text(controller.serverUrl, style = MovaType.footnote, color = Palette.textTertiary)

                    MovaButton(
                        text = stringResource(R.string.sync_change_password),
                        leadingIcon = Icons.Filled.Key,
                        kind = MovaButtonKind.Secondary,
                        fullWidth = true,
                        onClick = { showChangePassword = true },
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        MovaButton(
                            text = stringResource(R.string.sync_sign_out),
                            kind = MovaButtonKind.Secondary,
                            onClick = { scope.launch { controller.signOut() } },
                        )
                        MovaButton(
                            text = stringResource(R.string.sync_delete_account),
                            kind = MovaButtonKind.Destructive,
                            onClick = { showDeleteConfirm = true },
                        )
                    }
                    error?.let { Text(it, style = MovaType.footnote, color = Palette.statusCritical) }
                    info?.let { Text(it, style = MovaType.footnote, color = Palette.accent) }
                }
            }

            SettingsCard(
                icon = Icons.Filled.CloudSync,
                title = stringResource(R.string.sync_card_title),
                blurb = stringResource(R.string.sync_card_blurb),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(
                        if (controller.lastSyncAtMs > 0)
                            stringResource(
                                R.string.sync_last_synced,
                                DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT)
                                    .format(Date(controller.lastSyncAtMs)),
                            )
                        else stringResource(R.string.sync_not_yet),
                        style = MovaType.footnote,
                        color = Palette.textTertiary,
                    )
                    // Restore meter while a deep pass drains the backlog —
                    // mirrors iOS `HostedSyncView`'s `store.restoring` row.
                    // Spec 037: metered "N of ~M" copy + completion notice.
                    controller.restoring?.let { (pulled, expected) ->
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
                                if (expected > 0) stringResource(R.string.sync_restoring_meter, pulled, expected)
                                else stringResource(R.string.sync_restoring),
                                style = MovaType.footnote,
                                color = Palette.textSecondary,
                            )
                        }
                    }
                    controller.restoredNotice?.let { (pulled, errors) ->
                        Text(
                            if (errors > 0) stringResource(R.string.sync_restored_errors, pulled, errors)
                            else stringResource(R.string.sync_restored, pulled),
                            style = MovaType.footnote,
                            color = if (errors > 0) Palette.statusWarning else Palette.textSecondary,
                        )
                    }
                    controller.profileConfirmed?.let { confirmed ->
                        Text(stringResource(if (confirmed) R.string.sync_profile_confirmed else R.string.sync_profile_unconfirmed),
                            style = MovaType.footnote)
                    }
                    if (controller.lastUploaded != null) {
                        Text(
                            stringResource(
                                R.string.sync_summary,
                                controller.lastUploaded ?: 0,
                                controller.lastPulled ?: 0,
                            ) + if (controller.lastErrorCount > 0)
                                " · ${controller.lastErrorCount} table errors" else "",
                            style = MovaType.footnote,
                            color = if (controller.lastErrorCount > 0)
                                Palette.statusWarning else Palette.textSecondary,
                        )
                    }
                    MovaButton(
                        text = stringResource(R.string.sync_now),
                        leadingIcon = Icons.Filled.CloudSync,
                        kind = MovaButtonKind.Primary,
                        fullWidth = true,
                        onClick = { scope.launch { controller.syncNow() } },
                    )
                    SyncStreamSection(
                        statuses = controller.streamStatuses,
                        expanded = streamsExpanded,
                        onToggle = { streamsExpanded = !streamsExpanded },
                    )
                }
            }

            // Spec 010 — the E2E opt-in surface. Three states mirror iOS
            // `HostedSyncView`'s `e2eCard`: at-rest tier → consequence dialog →
            // generated 16-word phrase; enabled+locked → phrase entry; enabled
            // +unlocked → status + disable.
            SettingsCard(
                icon = Icons.Filled.Lock,
                title = stringResource(R.string.sync_e2e_title),
                blurb = stringResource(R.string.sync_e2e_blurb),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    e2ePhrase?.let { phrase ->
                        Text(
                            stringResource(R.string.sync_e2e_phrase_headline),
                            style = MovaType.footnote,
                            color = Palette.statusWarning,
                        )
                        SelectionContainer {
                            Text(
                                phrase.mapIndexed { i, w -> "${i + 1}. $w" }
                                    .chunked(2) { it.joinToString("   ") }
                                    .joinToString(System.lineSeparator()),
                                style = MovaType.footnote,
                                color = Palette.textPrimary,
                            )
                        }
                        Text(
                            stringResource(R.string.sync_e2e_phrase_note),
                            style = MovaType.footnote,
                            color = Palette.textTertiary,
                        )
                        MovaButton(
                            text = stringResource(R.string.sync_e2e_phrase_done),
                            kind = MovaButtonKind.Primary,
                            fullWidth = true,
                            onClick = { e2ePhrase = null },
                        )
                    } ?: run {
                        when {
                            controller.e2eEnabled && controller.e2eLocked -> {
                                Text(
                                    stringResource(R.string.sync_e2e_locked_headline),
                                    style = MovaType.footnote,
                                    color = Palette.statusWarning,
                                )
                                Text(
                                    stringResource(R.string.sync_e2e_locked_note),
                                    style = MovaType.footnote,
                                    color = Palette.textTertiary,
                                )
                                SyncField(
                                    value = unlockPhrase,
                                    onValueChange = { unlockPhrase = it },
                                    label = stringResource(R.string.sync_e2e_phrase_hint),
                                )
                                MovaButton(
                                    text = stringResource(
                                        if (controller.e2eBusy) R.string.sync_e2e_unlocking
                                        else R.string.sync_e2e_unlock),
                                    leadingIcon = Icons.Filled.Key,
                                    kind = MovaButtonKind.Primary,
                                    fullWidth = true,
                                    enabled = !controller.e2eBusy &&
                                        unlockPhrase.trim().split(Regex("\\s+")).size == 16,
                                    onClick = {
                                        val words = unlockPhrase.trim()
                                            .split(Regex("\\s+"))
                                        scope.launch {
                                            unlockError = controller.unlockE2e(words)
                                            if (unlockError == null) unlockPhrase = ""
                                        }
                                    },
                                )
                                unlockError?.let {
                                    Text(it, style = MovaType.footnote,
                                        color = Palette.statusCritical)
                                }
                            }
                            controller.e2eEnabled -> {
                                Text(
                                    stringResource(R.string.sync_e2e_on_headline),
                                    style = MovaType.footnote,
                                    color = Palette.statusPositive,
                                )
                                Text(
                                    stringResource(R.string.sync_e2e_on_note),
                                    style = MovaType.footnote,
                                    color = Palette.textTertiary,
                                )
                                MovaButton(
                                    text = stringResource(R.string.sync_e2e_disable),
                                    kind = MovaButtonKind.Secondary,
                                    enabled = !controller.e2eBusy,
                                    onClick = { showE2eDisableConfirm = true },
                                )
                            }
                            else -> {
                                MovaButton(
                                    text = stringResource(
                                        if (controller.e2eBusy) R.string.share_working
                                        else R.string.sync_e2e_enable),
                                    leadingIcon = Icons.Filled.Lock,
                                    kind = MovaButtonKind.Primary,
                                    fullWidth = true,
                                    enabled = !controller.e2eBusy,
                                    onClick = { showE2eEnableConfirm = true },
                                )
                            }
                        }
                    }
                }
            }

            // Spec 039 — opt-in, revocable read-only share links for a coach
            // or partner. Mirror of `HostedSyncView`'s `shareCard`.
            SettingsCard(
                icon = Icons.Filled.Link,
                title = stringResource(R.string.share_title),
                blurb = stringResource(R.string.share_blurb),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SyncField(
                        value = shareLabel,
                        onValueChange = { shareLabel = it },
                        label = stringResource(R.string.share_label_hint),
                    )
                    MovaButton(
                        text = stringResource(
                            if (controller.sharesBusy) R.string.share_working
                            else R.string.share_create),
                        leadingIcon = Icons.Filled.AddLink,
                        kind = MovaButtonKind.Primary,
                        fullWidth = true,
                        enabled = !controller.sharesBusy,
                        onClick = {
                            val label = shareLabel.trim()
                            scope.launch {
                                controller.createShare(label.ifEmpty { null })
                                    .onSuccess {
                                        createdShareUrl = it.url
                                        shareLabel = ""
                                    }
                                    .onFailure { error = it.message }
                            }
                        },
                    )

                    createdShareUrl?.let { url ->
                        Text(
                            stringResource(R.string.share_created_note),
                            style = MovaType.footnote,
                            color = Palette.statusWarning,
                        )
                        SelectionContainer {
                            Text(url, style = MovaType.footnote, color = Palette.textSecondary)
                        }
                        MovaButton(
                            text = stringResource(R.string.share_copy),
                            leadingIcon = Icons.Filled.ContentCopy,
                            kind = MovaButtonKind.Secondary,
                            onClick = {
                                clipboard.setText(AnnotatedString(url))
                            },
                        )
                    }

                    val live = controller.shares.filter { it.isLive }
                    if (live.isNotEmpty()) {
                        live.forEach { share ->
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        share.label?.takeIf { it.isNotBlank() }
                                            ?: stringResource(R.string.share_default_label),
                                        style = MovaType.footnote,
                                        color = Palette.textPrimary,
                                    )
                                    Text(
                                        shareSubtitle(share),
                                        style = MovaType.footnote,
                                        color = Palette.textTertiary,
                                    )
                                }
                                TextButton(onClick = { shareToRevoke = share }) {
                                    Text(stringResource(R.string.share_revoke))
                                }
                            }
                        }
                    } else if (createdShareUrl == null) {
                        Text(
                            stringResource(R.string.share_none),
                            style = MovaType.footnote,
                            color = Palette.textTertiary,
                        )
                    }
                }
            }
        }
    }

    if (showE2eEnableConfirm) {
        AlertDialog(
            onDismissRequest = { showE2eEnableConfirm = false },
            title = { Text(stringResource(R.string.sync_e2e_enable_title)) },
            text = { Text(stringResource(R.string.sync_e2e_enable_msg)) },
            confirmButton = {
                TextButton(onClick = {
                    showE2eEnableConfirm = false
                    scope.launch {
                        controller.enableE2e()?.let { e2ePhrase = it }
                            ?: run { error = "Couldn't reach the server." }
                    }
                }) { Text(stringResource(R.string.sync_e2e_enable)) }
            },
            dismissButton = {
                TextButton(onClick = { showE2eEnableConfirm = false }) {
                    Text(stringResource(R.string.l10n_sync_account_screen_cancel_77dfd213))
                }
            },
        )
    }

    if (showE2eDisableConfirm) {
        AlertDialog(
            onDismissRequest = { showE2eDisableConfirm = false },
            title = { Text(stringResource(R.string.sync_e2e_disable_title)) },
            text = { Text(stringResource(R.string.sync_e2e_disable_msg)) },
            confirmButton = {
                TextButton(onClick = {
                    showE2eDisableConfirm = false
                    scope.launch {
                        controller.disableE2e()?.let { unlockError = it }
                    }
                }) { Text(stringResource(R.string.sync_e2e_disable)) }
            },
            dismissButton = {
                TextButton(onClick = { showE2eDisableConfirm = false }) {
                    Text(stringResource(R.string.l10n_sync_account_screen_cancel_77dfd213))
                }
            },
        )
    }

    shareToRevoke?.let { share ->
        AlertDialog(
            onDismissRequest = { shareToRevoke = null },
            title = { Text(stringResource(R.string.share_revoke_title)) },
            text = { Text(stringResource(R.string.share_revoke_msg)) },
            confirmButton = {
                TextButton(onClick = {
                    shareToRevoke = null
                    scope.launch {
                        controller.revokeShare(share.id)?.let { error = it }
                    }
                }) { Text(stringResource(R.string.share_revoke_confirm)) }
            },
            dismissButton = {
                TextButton(onClick = { shareToRevoke = null }) {
                    Text(stringResource(R.string.l10n_sync_account_screen_cancel_77dfd213))
                }
            },
        )
    }

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            title = { Text(stringResource(R.string.sync_delete_confirm_title)) },
            text = { Text(stringResource(R.string.sync_delete_confirm_message)) },
            confirmButton = {
                TextButton(onClick = {
                    showDeleteConfirm = false
                    scope.launch {
                        val failure = controller.deleteAccount()
                        if (failure != null) error = failure
                        else info = context.getString(R.string.sync_deleted)
                    }
                }) { Text(stringResource(R.string.sync_delete_confirm_yes)) }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) {
                    Text(stringResource(R.string.l10n_sync_account_screen_cancel_77dfd213))
                }
            },
        )
    }

    if (showChangePassword) {
        AlertDialog(
            onDismissRequest = { showChangePassword = false },
            title = { Text(stringResource(R.string.sync_change_password)) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    SyncField(
                        value = currentPassword,
                        onValueChange = { currentPassword = it },
                        label = stringResource(R.string.sync_current_password),
                        secret = true,
                    )
                    SyncField(
                        value = newPassword,
                        onValueChange = { newPassword = it },
                        label = stringResource(R.string.sync_new_password),
                        secret = true,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = currentPassword.isNotBlank() && newPassword.length >= 8,
                    onClick = {
                        scope.launch {
                            val failure = controller.changePassword(currentPassword, newPassword)
                            if (failure != null) error = failure
                            else {
                                showChangePassword = false
                                info = context.getString(R.string.sync_password_updated)
                            }
                        }
                    },
                ) { Text(stringResource(R.string.sync_update_password)) }
            },
            dismissButton = {
                TextButton(onClick = { showChangePassword = false }) {
                    Text(stringResource(R.string.l10n_sync_account_screen_cancel_77dfd213))
                }
            },
        )
    }
}

// The shared `SyncField` / `AttestRow` composables now live in SyncFormFields.kt —
// the onboarding Account step and the OAuth section use the same pieces.

// MARK: - Spec 039 — share links
// Mirror of `HostedSyncView.shareSubtitle`: "created X · viewed Y | never viewed".

@Composable
private fun shareSubtitle(share: ShareLinkInfo): String {
    val fmt = DateFormat.getDateInstance(DateFormat.MEDIUM)
    val parts = mutableListOf<String>()
    share.createdAt?.let {
        parts.add(stringResource(R.string.share_created_fmt, fmt.format(Date(it))))
    }
    share.lastAccessedAt?.let {
        parts.add(stringResource(R.string.share_viewed_fmt, fmt.format(Date(it))))
    } ?: parts.add(stringResource(R.string.share_never_viewed))
    return parts.joinToString(" · ")
}

// MARK: - Spec 035 — per-stream sync status surface
// Mirror of `HostedSyncView`'s `streamDisclosure`: a collapsed-by-default
// section listing every catalog stream with its derived state. The
// LaunchedEffect in SyncAccountScreen fetches `status()` once per open while
// signed in; failures degrade to cursor-only states.

@Composable
private fun SyncStreamSection(
    statuses: List<SyncStreamStatus>,
    expanded: Boolean,
    onToggle: () -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onToggle),
        ) {
            androidx.compose.material3.Icon(
                imageVector = if (expanded) Icons.Filled.ExpandMore else Icons.AutoMirrored.Filled.KeyboardArrowRight,
                contentDescription = null,
                tint = Palette.textTertiary,
                modifier = Modifier.size(14.dp),
            )
            Text(
                stringResource(R.string.sync_streams_title),
                style = MovaType.footnote,
                color = Palette.textSecondary,
            )
        }
        if (expanded) {
            statuses.forEach { SyncStreamRow(it) }
        }
    }
}

@Composable
private fun SyncStreamRow(status: SyncStreamStatus) {
    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                stringResource(syncStreamTitleRes(status.id)),
                style = MovaType.footnote,
                color = Palette.textPrimary,
            )
            androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
            SyncStreamChip(status.state)
        }
        if (status.state == SyncStreamState.ATTENTION && status.error != null) {
            // Verbatim coordinator diagnostic ("upload:hr_sample:HTTP 429")
            // — not localized.
            SelectionContainer {
                Text(status.error, style = MovaType.footnote, color = Palette.statusCritical)
            }
        } else {
            syncStreamDetail(status)?.let {
                Text(stringResource(it.res, *it.args), style = MovaType.footnote, color = Palette.textTertiary)
            }
        }
    }
}

@Composable
private fun SyncStreamChip(state: SyncStreamState) {
    val (res, color) = when (state) {
        SyncStreamState.SYNCED -> R.string.sync_stream_synced to Palette.statusPositive
        SyncStreamState.PENDING -> R.string.sync_stream_pending to Palette.statusWarning
        SyncStreamState.ATTENTION -> R.string.sync_stream_attention to Palette.statusCritical
        SyncStreamState.NEVER_SYNCED -> R.string.sync_stream_never to Palette.textTertiary
    }
    Text(stringResource(res), style = MovaType.footnote, color = color)
}

/** The secondary line under a stream row — the reason it is `pending`, or
 * the server-side row count when synced (`attention` renders its error
 * verbatim instead). */
private fun syncStreamDetail(status: SyncStreamStatus): DetailRes? = when (status.state) {
    SyncStreamState.ATTENTION -> null
    SyncStreamState.PENDING -> when (status.pendingReason) {
        SyncStreamPendingReason.SERVER_NEWER -> DetailRes(R.string.sync_stream_server_newer)
        SyncStreamPendingReason.LOCAL_NEWER -> DetailRes(R.string.sync_stream_local_newer)
        null -> null
    }
    SyncStreamState.SYNCED -> status.serverRows
        ?.let { DetailRes(R.string.sync_stream_server_rows, arrayOf(it)) }
        ?: DetailRes(R.string.sync_stream_up_to_date)
    SyncStreamState.NEVER_SYNCED -> DetailRes(R.string.sync_stream_no_data)
}

private class DetailRes(val res: Int, val args: Array<Any> = emptyArray())

/** Spec §"Stream catalog" labels — the `id → label` map is UI-only (not part
 * of the parity twin). */
private fun syncStreamTitleRes(id: String): Int = when (id) {
    "heart" -> R.string.sync_stream_heart
    "sleep" -> R.string.sync_stream_sleep
    "workouts" -> R.string.sync_stream_workouts
    "activity" -> R.string.sync_stream_activity
    "vitals" -> R.string.sync_stream_vitals
    "scores" -> R.string.sync_stream_scores
    "body" -> R.string.sync_stream_body
    "lift" -> R.string.sync_stream_lift
    "devices" -> R.string.sync_stream_devices
    "journal" -> R.string.sync_stream_journal
    else -> R.string.sync_stream_system
}
