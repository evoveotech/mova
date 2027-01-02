package com.mova.ui

import com.mova.BuildConfig
import com.mova.R
import androidx.compose.ui.res.stringResource
import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.health.connect.client.HealthConnectClient
import androidx.health.connect.client.PermissionController
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AccountCircle
import androidx.compose.material.icons.filled.AutoGraph
import androidx.compose.material.icons.filled.Bluetooth
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.DevicesOther
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.FileUpload
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material.icons.filled.MonitorHeart
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.RadioButtonUnchecked
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material.icons.filled.Smartphone
import androidx.compose.material.icons.filled.Storage
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import com.mova.ble.WhoopModel
import com.mova.data.ImportSummary
import com.mova.ingest.AppleHealthImporter
import com.mova.ingest.HealthConnectImporter
import com.mova.ingest.WhoopCsvImporter
import com.mova.sync.HostedSyncController
import com.mova.sync.RestorePhase
import com.mova.sync.RestoreProgressClassifier
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

// MARK: - OnboardingScreen
//
// Android's first-run flow mirrors the macOS OnboardingWizard shape: a paged,
// full-screen sequence that sets expectations, scans/connects to the strap, captures
// the profile values that power zones/calories, imports history, and then hands off to
// the app shell. It uses the same AppViewModel/Repository/BLE client as the app itself.

@Composable
fun OnboardingScreen(viewModel: AppViewModel, onFinished: () -> Unit) {
    val context = LocalContext.current
    // The demo tier can't create an account — its 120 synthetic days must never reach the hosted
    // backend — so the optional account step is not part of its flow.
    val pages = remember {
        if (BuildConfig.ENABLE_DEMO) OnboardingPage.entries.filter { it != OnboardingPage.Account }
        else OnboardingPage.entries.toList()
    }
    // rememberSaveable so a config change (rotation, dark-mode, font-scale, locale,
    // multi-window) doesn't recreate the Activity and throw the user back to page 1.
    var pageIndex by rememberSaveable { mutableIntStateOf(0) }
    val page = pages[pageIndex]
    val live by viewModel.live.collectAsState()

    // The source picked on ChooseSource — WHOOP band is the default so Continue is
    // live immediately; every source row carries equal visual weight. Hoisted here
    // because both the pair step and the skip logic (which band-path pages apply)
    // read it.
    var sourceKind by rememberSaveable { mutableStateOf(ConnectSource.Whoop) }
    val healthConnectAvailable = remember {
        HealthConnectImporter.sdkStatus(context) == HealthConnectClient.SDK_AVAILABLE
    }

    // The bonded celebration only makes sense once a strap is actually bonded. Auto-advance to it
    // the moment that happens on the Connect step (mirrors macOS's scan → celebration), and skip
    // it in both directions when nothing is bonded so it never shows a false "You're connected".
    LaunchedEffect(live.bonded) {
        if (live.bonded && page == OnboardingPage.Connect) pageIndex++
    }

    fun complete() {
        // Onboarding deferred the foreground promotion; do it now if a strap is live.
        viewModel.promoteBackgroundConnectionIfActive()
        onFinished()
    }

    // Each permission is requested as the user LEAVES the step that explains it — never on top of
    // the explaining screen, and never at launch: Bluetooth on the "before you connect" step,
    // notifications on the dedicated notifications step. We advance once the prompt is dismissed,
    // whatever the result. blePermissions() is the same shared source of truth Live/Settings use.
    fun nextOrFinish() {
        if (pageIndex == pages.lastIndex) complete() else pageIndex++
    }

    val blePerms = remember { blePermissions() }
    val bleAdvanceLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestMultiplePermissions(),
    ) { nextOrFinish() }
    val notifAdvanceLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.RequestPermission(),
    ) { nextOrFinish() }

    // True for every page that only applies to a band path: with the phone's health
    // store or no wearable picked, band prep / pairing / the bonded
    // celebration are all skipped — forward AND back. (Bonded is also skipped for band
    // users until something actually bonds.)
    fun bandPathPage(p: OnboardingPage): Boolean =
        p == OnboardingPage.BandPrep || p == OnboardingPage.Connect

    fun skipsPage(p: OnboardingPage): Boolean = when (p) {
        OnboardingPage.Bonded -> !live.bonded
        else -> bandPathPage(p) &&
            (sourceKind == ConnectSource.HealthConnect || sourceKind == ConnectSource.NoWearable)
    }

    fun advance() {
        when (page) {
            OnboardingPage.Account -> {
                // Health-store / no-wearable sources have no band path — after the
                // (optional) account step they jump straight to Profile.
                if (sourceKind == ConnectSource.HealthConnect || sourceKind == ConnectSource.NoWearable) {
                    pageIndex = pages.indexOf(OnboardingPage.Profile); return
                }
            }
            OnboardingPage.BandPrep -> {
                val granted = blePerms.all {
                    ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
                }
                if (!granted) { bleAdvanceLauncher.launch(blePerms); return }
            }
            OnboardingPage.Connect -> {
                // No strap bonded → skip the celebration and go straight to Profile.
                if (!live.bonded) { pageIndex = pages.indexOf(OnboardingPage.Profile); return }
            }
            OnboardingPage.Notifications -> {
                val needsNotif = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                    ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
                    PackageManager.PERMISSION_GRANTED
                if (needsNotif) { notifAdvanceLauncher.launch(Manifest.permission.POST_NOTIFICATIONS); return }
            }
            else -> {}
        }
        nextOrFinish()
    }

    Surface(
        modifier = Modifier.fillMaxSize(),
        color = Palette.surfaceBase,
    ) {
        // Design Reset: the flow sits on a flat opaque surfaceBase substrate — no scenic starfield
        // hero behind the steps (mirrors the iOS onboarding's clean surfaceBase background). Each
        // step's read-outs live on flat opaque MovaCards over this canvas, not floating on a scene.
        Box(modifier = Modifier.fillMaxSize()) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                // Edge-to-edge (setDecorFitsSystemWindows=false) draws under the system bars,
                // so inset for them here — the onboarding has no Scaffold to do it for us.
                .statusBarsPadding()
                .navigationBarsPadding()
                .padding(horizontal = Metrics.screenPadding)
                .padding(top = 16.dp, bottom = 16.dp),
        ) {
            OnboardingTopBar(
                page = pageIndex + 1,
                total = pages.size,
                progress = (pageIndex + 1).toFloat() / pages.size.toFloat(),
            )

            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(top = 44.dp, bottom = 18.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                when (page) {
                    OnboardingPage.Welcome -> WelcomeStep()
                    OnboardingPage.ChooseSource -> ChooseSourceStep(
                        viewModel = viewModel,
                        sourceKind = sourceKind,
                        healthConnectAvailable = healthConnectAvailable,
                        onSelect = { sourceKind = it },
                    )
                    OnboardingPage.Account -> AccountStep(onAdvance = { advance() })
                    OnboardingPage.BandPrep -> BandPrepStep()
                    OnboardingPage.Connect -> ConnectStep(viewModel, sourceKind)
                    OnboardingPage.Bonded -> BondedStep(viewModel)
                    OnboardingPage.Profile -> ProfileStep()
                    OnboardingPage.Import -> ImportStep(viewModel)
                    OnboardingPage.Notifications -> NotificationsStep()
                }
            }

            OnboardingFooter(
                canGoBack = pageIndex > 0,
                cta = uiString(page.ctaRes),
                onBack = {
                    var target = pageIndex - 1
                    // Mirror the forward skips: the bonded celebration when nothing
                    // bonded, and the whole band path for health-store / no-wearable.
                    while (target >= 0 && skipsPage(pages[target])) target--
                    if (target >= 0) pageIndex = target
                },
                // Always route through advance(): the last page (Notifications) may still
                // have a permission to request before nextOrFinish() completes the flow.
                onNext = { advance() },
            )
        }
        }
    }
}

/// How the user collects, picked on the ChooseSource step BEFORE any Bluetooth or
/// wear instructions. WHOOP stays the lead (MOVA's primary band) but onboarding
/// serves every source: the phone's own health store, a second wearable through
/// the shared device wizard, or no hardware at all. Mirrors the macOS onboarding's
/// `ScanStep.SourceKind`.
private enum class ConnectSource { Whoop, OtherDevice, HealthConnect, NoWearable }

private enum class OnboardingPage(val ctaRes: Int) {
    Welcome(R.string.onboarding_cta_begin),
    // The source decision comes BEFORE Bluetooth priming: users without a band (or
    // with data already in Health Connect) never walk through strap instructions.
    ChooseSource(R.string.onboarding_cta_continue),
    // Optional sign-in (data-residency choice: hosted sync vs fully local) — sits
    // ahead of the band path for every source, matching iOS's `.account` step.
    // Plain "Continue" doubles as the skip: offline/no-account stays a first-class path.
    Account(R.string.onboarding_cta_continue),
    BandPrep(R.string.onboarding_cta_continue),
    Connect(R.string.onboarding_cta_continue),
    Bonded(R.string.onboarding_cta_continue),
    Profile(R.string.onboarding_cta_save_continue),
    Import(R.string.onboarding_cta_continue),
    Notifications(R.string.onboarding_cta_enter);
}

// MARK: - Shell

@Composable
private fun OnboardingTopBar(page: Int, total: Int, progress: Float) {
    val animated by animateFloatAsState(
        targetValue = progress.coerceIn(0f, 1f),
        animationSpec = tween(Motion.durationStandard),
        label = uiString(R.string.l10n_onboarding_screen_onboardingprogress_6e1e5c29),
    )

    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Overline("MOVA", color = Palette.accent)
            Spacer(Modifier.weight(1f))
            Text(uiString(R.string.l10n_onboarding_screen_page_total_50b38f9a, page, total), style = MovaType.captionNumber, color = Palette.textTertiary)
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(3.dp)
                .clip(RoundedCornerShape(50))
                .background(Palette.hairline),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(animated)
                    .height(3.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Palette.accent),
            )
        }
    }
}

@Composable
private fun OnboardingFooter(
    canGoBack: Boolean,
    cta: String,
    nextEnabled: Boolean = true,
    onBack: () -> Unit,
    onNext: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(top = Metrics.gap),
        horizontalArrangement = Arrangement.spacedBy(Metrics.gap),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        OutlinedButton(
            onClick = onBack,
            enabled = canGoBack,
            colors = ButtonDefaults.outlinedButtonColors(
                contentColor = Palette.textPrimary,
                disabledContentColor = Palette.textTertiary,
            ),
            modifier = Modifier.weight(0.9f),
        ) {
            Text(uiString(R.string.l10n_onboarding_screen_back_b52b36b7), style = MovaType.subhead)
        }
        Button(
            onClick = onNext,
            enabled = nextEnabled,
            colors = ButtonDefaults.buttonColors(
                containerColor = Palette.accent,
                contentColor = Palette.surfaceBase,
            ),
            modifier = Modifier.weight(1.4f),
        ) {
            Text(cta, style = MovaType.headline)
        }
    }
}

@Composable
private fun StepShell(
    title: String? = null,
    subtitle: String? = null,
    content: @Composable () -> Unit,
) {
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        if (title != null || subtitle != null) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                title?.let {
                    // Big SF-Rounded hero headline — the onboarding's first-impression voice.
                    Text(
                        it,
                        style = MovaType.display(30f),
                        color = Palette.textPrimary,
                        textAlign = TextAlign.Center,
                    )
                }
                subtitle?.let {
                    Text(
                        it,
                        style = MovaType.body,
                        color = Palette.textSecondary,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }
        content()
    }
}

// MARK: - Steps

@Composable
private fun WelcomeStep() {
    StepShell {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 430.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            // The MOVA mark — the shipping app-icon badge, identical to the launcher icon.
            BrandMark(size = 140.dp)
            Spacer(Modifier.height(18.dp))
            Text(
                uiString(R.string.l10n_onboarding_screen_your_data_our_cloud_or_fully_96f23e9c),
                style = MovaType.title2,
                color = Palette.textSecondary,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(12.dp))
            Text(
                uiString(R.string.l10n_onboarding_screen_a_private_window_into_your_recovery_79205d89),
                style = MovaType.body,
                color = Palette.textTertiary,
                textAlign = TextAlign.Center,
            )
        }
    }
}

// MARK: - Band prep (Bluetooth priming + wear & wake, one page)

// MARK: - Account step

/// Optional sign-in: hosted sync carries the user's data to their other devices, while
/// skipping keeps everything on this device (exportable, just not cross-device). This step
/// must stay optional — the offline/no-account experience is a hard product boundary
/// (docs/SCOPE.md), so the wizard's plain "Continue" doubles as the skip.
///
/// Mirror of iOS `OnboardingWizard.AccountStep` — the same pared-down form
/// `SyncAccountScreen` renders, built on the shared `HostedSyncController`.
@Composable
private fun AccountStep(onAdvance: () -> Unit) {
    val context = LocalContext.current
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
    var error by remember { mutableStateOf<String?>(null) }
    var didSignIn by remember { mutableStateOf(false) }
    // Spec 037 — the guided restore stage: once sign-in succeeds (or the step
    // finds a drain already running), the choice UI swaps for the drain meter
    // and its done/failed summary. `restoreSinceMs` scopes "done" to passes
    // that finished after the stage appeared; `mergeWording` flips the title
    // to "Syncing your devices" when this device already holds history (FR-06).
    var restoreStage by remember { mutableStateOf(false) }
    var restoreSinceMs by remember { mutableStateOf(0L) }
    var mergeWording by remember { mutableStateOf(false) }
    val signUpReady = email.isNotBlank() && password.length >= 8 &&
        ageChecked && termsChecked && privacyChecked

    fun enterRestoreStage() {
        if (restoreStage) return
        restoreSinceMs = System.currentTimeMillis()
        restoreStage = true
        scope.launch { mergeWording = controller.hasLocalHistory() }
    }

    // The step's restore loop: refreshes the shared drain snapshot at 2Hz and
    // enters the restore stage if a drain is (or becomes) in flight — covering
    // the already-signed-in reinstall case where SyncWorker, not this screen's
    // sign-in, owns the pass.
    LaunchedEffect(Unit) {
        while (true) {
            controller.refreshRestore()
            if ((controller.signedIn || didSignIn) && controller.restore.active) {
                enterRestoreStage()
            }
            delay(500)
        }
    }

    fun submit() {
        scope.launch {
            error = null
            val failure = if (!signUpMode) {
                controller.signIn(email, password)
            } else {
                if (password != confirmPassword) {
                    error = uiString(R.string.sync_passwords_mismatch)
                    return@launch
                }
                controller.signUp(email, password, displayName)
            }
            if (failure != null) {
                error = failure
            } else {
                didSignIn = true
                enterRestoreStage()
                controller.ensureWorkerScheduled()
            }
        }
    }

    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_your_data_your_choice_a7d2b6c7),
        subtitle = uiString(R.string.l10n_onboarding_screen_an_account_lets_mova_follow_you_cddf5005),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            if (restoreStage) {
                // Spec 037 — stage two of the Account step: live drain meter,
                // then the honest done/failed summary. Never a gate.
                RestoreStageCard(
                    controller = controller,
                    mergeWording = mergeWording,
                    restoreSinceMs = restoreSinceMs,
                    scope = scope,
                    onAdvance = onAdvance,
                )
            } else {
            // The two storage stories the user is choosing between — written out plainly so
            // "sign in" vs "stay local" is an informed choice, not a dark pattern.
            MovaCard(padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    AccountExplainerRow(
                        icon = Icons.Filled.AccountCircle,
                        title = uiString(R.string.l10n_onboarding_screen_sign_in_your_data_follows_you_07d63315),
                        body = uiString(R.string.l10n_onboarding_screen_sign_in_on_any_device_and_02b77ad2),
                    )
                    ThinDivider()
                    AccountExplainerRow(
                        icon = Icons.Filled.Smartphone,
                        title = uiString(R.string.l10n_onboarding_screen_no_account_everything_stays_here_1fdb8331),
                        body = uiString(R.string.l10n_onboarding_screen_skip_sign_in_and_all_data_c611f620),
                    )
                }
            }

            if (controller.signedIn || didSignIn) {
                MovaCard(padding = 16.dp) {
                    Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        Icon(
                            Icons.Filled.CheckCircle,
                            contentDescription = null,
                            tint = Palette.recovery100,
                            modifier = Modifier.size(24.dp),
                        )
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                uiString(R.string.l10n_onboarding_screen_signed_in_1b6c524f),
                                style = MovaType.headline,
                                color = Palette.textPrimary,
                            )
                            controller.email?.takeIf { it.isNotBlank() }?.let {
                                Text(it, style = MovaType.footnote, color = Palette.textSecondary)
                            }
                            Text(
                                uiString(R.string.l10n_onboarding_screen_hosted_sync_is_on_your_data_3d2b5a63),
                                style = MovaType.footnote,
                                color = Palette.textSecondary,
                            )
                        }
                    }
                }
            } else {
                // Email + password — the pared-down mirror of SyncAccountScreen's auth card:
                // sign-in and create-account share the fields, sign-up adds name/confirm
                // and the clickwrap attestations the server's register endpoint requires.
                MovaCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Overline(uiString(R.string.sync_account_card_title))
                        SyncField(
                            value = email,
                            onValueChange = { email = it },
                            label = uiString(R.string.sync_email),
                            keyboardType = KeyboardType.Email,
                        )
                        if (signUpMode) {
                            SyncField(
                                value = displayName,
                                onValueChange = { displayName = it },
                                label = uiString(R.string.sync_display_name),
                            )
                        }
                        SyncField(
                            value = password,
                            onValueChange = { password = it },
                            label = uiString(R.string.sync_password),
                            secret = true,
                        )
                        if (signUpMode) {
                            SyncField(
                                value = confirmPassword,
                                onValueChange = { confirmPassword = it },
                                label = uiString(R.string.sync_confirm_password),
                                secret = true,
                            )
                            AttestRow(
                                text = uiString(R.string.sync_attest_age),
                                checked = ageChecked,
                                onToggle = { ageChecked = !ageChecked },
                            )
                            AttestRow(
                                text = uiString(R.string.sync_attest_terms, Terms.CURRENT_VERSION),
                                checked = termsChecked,
                                onToggle = { termsChecked = !termsChecked },
                            )
                            AttestRow(
                                text = uiString(R.string.sync_attest_privacy, Terms.PRIVACY_VERSION),
                                checked = privacyChecked,
                                onToggle = { privacyChecked = !privacyChecked },
                            )
                        }

                        error?.let {
                            Text(it, style = MovaType.footnote, color = Palette.statusCritical)
                        }

                        if (!signUpMode) {
                            MovaButton(
                                text = uiString(
                                    if (controller.busy) R.string.sync_signing_in else R.string.sync_sign_in,
                                ),
                                leadingIcon = Icons.Filled.AccountCircle,
                                kind = MovaButtonKind.Primary,
                                fullWidth = true,
                                onClick = { submit() },
                                enabled = email.isNotBlank() && password.isNotBlank() && !controller.busy,
                            )
                            MovaButton(
                                text = uiString(R.string.sync_new_here),
                                kind = MovaButtonKind.Tertiary,
                                fullWidth = true,
                                onClick = { signUpMode = true; error = null },
                            )
                        } else {
                            MovaButton(
                                text = uiString(
                                    if (controller.busy) R.string.sync_creating else R.string.sync_create_account,
                                ),
                                leadingIcon = Icons.Filled.AccountCircle,
                                kind = MovaButtonKind.Primary,
                                fullWidth = true,
                                onClick = { submit() },
                                enabled = signUpReady && !controller.busy,
                            )
                            MovaButton(
                                text = uiString(R.string.sync_have_account),
                                kind = MovaButtonKind.Tertiary,
                                fullWidth = true,
                                onClick = { signUpMode = false; error = null },
                            )
                        }
                    }
                }

                // Provider sign-in — the shared SyncOAuthSection (consent row + Google
                // button + error line), identical to the one the Account & sync
                // settings screen renders, so the OAuth path lives in exactly one place.
                MovaCard(padding = 16.dp) {
                    SyncOAuthSection(controller = controller) { didSignIn = true; enterRestoreStage() }
                }

                // "Or stay offline" — the step is optional by contract; this line names
                // the skip plainly next to the wizard's Continue button rather than hiding it.
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .clickable(onClick = onAdvance)
                        .padding(vertical = 10.dp, horizontal = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(
                        Icons.Filled.Smartphone,
                        contentDescription = null,
                        tint = Palette.textSecondary,
                        modifier = Modifier.size(18.dp),
                    )
                    Text(
                        uiString(R.string.l10n_onboarding_screen_continue_without_an_account_keep_all_6cc8d3f2),
                        style = MovaType.subhead,
                        color = Palette.textSecondary,
                    )
                }
            }
            }
        }
    }
}

/// Spec 037 — stage two of the Account step: live drain meter, then the honest
/// done/failed summary. Never a gate — "Finish in background" is always offered
/// and nothing is cancelled by advancing.
/// Mirror of iOS `AccountStepInner.restoreCard`.
@Composable
private fun RestoreStageCard(
    controller: HostedSyncController,
    mergeWording: Boolean,
    restoreSinceMs: Long,
    scope: kotlinx.coroutines.CoroutineScope,
    onAdvance: () -> Unit,
) {
    val phase = RestoreProgressClassifier.classify(
        controller.restore,
        System.currentTimeMillis(),
        restoreSinceMs,
    )
    MovaCard(padding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (phase) {
                is RestorePhase.Done -> {
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(
                            Icons.Filled.CheckCircle,
                            contentDescription = null,
                            tint = Palette.recovery100,
                            modifier = Modifier.size(24.dp),
                        )
                        Text(
                            uiString(
                                if (phase.pulled > 0) R.string.onboarding_restore_done
                                else R.string.onboarding_restore_done_fresh,
                            ),
                            style = MovaType.headline,
                            color = Palette.textPrimary,
                        )
                    }
                    if (phase.pulled > 0) {
                        Text(
                            uiString(
                                if (phase.errorCount > 0) R.string.onboarding_restore_done_rows_errors
                                else R.string.onboarding_restore_done_rows,
                                phase.pulled, phase.errorCount,
                            ),
                            style = MovaType.footnote,
                            color = if (phase.errorCount > 0) Palette.statusWarning else Palette.textSecondary,
                        )
                    }
                    MovaButton(
                        text = uiString(R.string.onboarding_cta_continue),
                        leadingIcon = Icons.Filled.CheckCircle,
                        kind = MovaButtonKind.Primary,
                        fullWidth = true,
                        onClick = onAdvance,
                    )
                }
                is RestorePhase.Failed -> {
                    Text(
                        uiString(R.string.onboarding_restore_failed),
                        style = MovaType.headline,
                        color = Palette.textPrimary,
                    )
                    if (phase.message.isNotEmpty()) {
                        Text(
                            phase.message,
                            style = MovaType.footnote,
                            color = Palette.textTertiary,
                        )
                    }
                    MovaButton(
                        text = uiString(R.string.onboarding_restore_retry),
                        leadingIcon = Icons.Filled.CheckCircle,
                        kind = MovaButtonKind.Primary,
                        fullWidth = true,
                        onClick = { scope.launch { controller.syncNow() } },
                    )
                    RestoreBackgroundLink(onAdvance)
                }
                else -> {
                    Text(
                        uiString(
                            if (mergeWording) R.string.onboarding_restore_title_merge
                            else R.string.onboarding_restore_title,
                        ),
                        style = MovaType.headline,
                        color = Palette.textPrimary,
                    )
                    if (phase is RestorePhase.Running && phase.expected > 0) {
                        LinearProgressIndicator(
                            progress = { minOf(1f, phase.pulled.toFloat() / phase.expected) },
                            color = Palette.accent,
                        )
                        Text(
                            uiString(R.string.onboarding_restore_counter, phase.pulled, phase.expected),
                            style = MovaType.footnote,
                            color = Palette.textSecondary,
                        )
                    } else {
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
                                uiString(
                                    if (phase is RestorePhase.Running && phase.pulled > 0)
                                        R.string.onboarding_restore_partial
                                    else R.string.onboarding_restore_preparing,
                                    (phase as? RestorePhase.Running)?.pulled ?: 0,
                                ),
                                style = MovaType.footnote,
                                color = Palette.textSecondary,
                            )
                        }
                    }
                    Text(
                        uiString(R.string.onboarding_restore_hint),
                        style = MovaType.footnote,
                        color = Palette.textTertiary,
                    )
                    RestoreBackgroundLink(onAdvance)
                }
            }
        }
    }
}

/// The "finish in background" affordance shared by the running and failed
/// states — advances the wizard while the drain keeps running.
@Composable
private fun RestoreBackgroundLink(onAdvance: () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(onClick = onAdvance)
            .padding(vertical = 10.dp, horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            uiString(R.string.onboarding_restore_background),
            style = MovaType.subhead,
            color = Palette.textSecondary,
        )
    }
}

/// One explainer row of the Account step's choice card — icon + title + body,
/// mirroring iOS `AccountStepInner.explainerRow`.
@Composable
private fun AccountExplainerRow(icon: ImageVector, title: String, body: String) {
    Row(
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = Palette.accent,
            modifier = Modifier.size(22.dp),
        )
        Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, style = MovaType.subhead, color = Palette.textPrimary)
            Text(body, style = MovaType.footnote, color = Palette.textSecondary)
        }
    }
}

/// What was two pages — the Bluetooth explainer and the wear/wake checklist — is one
/// "get your band ready" stop: strap on, charged, in pairing mode, and MOVA asks for
/// Bluetooth as the user LEAVES this page (never on top of it). Only band users see it.
@Composable
private fun BandPrepStep() {
    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_put_your_strap_on_031d4807),
        subtitle = uiString(R.string.onboarding_bluetooth_subtitle),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            IconBadge(icon = Icons.Filled.Sensors, tint = Palette.accent, size = 86)
            MovaCard(padding = 18.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Checkline(uiString(R.string.onboarding_wear_snug))
                    Checkline(uiString(R.string.onboarding_wear_charge))
                    Checkline(uiString(R.string.onboarding_wear_nearby))
                    Checkline(uiString(R.string.onboarding_whoop_pairing_mode))
                }
            }
            InfoCard(
                icon = Icons.Filled.Lock,
                tint = Palette.statusPositive,
                title = uiString(R.string.l10n_onboarding_screen_no_server_in_the_middle_539e2d47),
                message = uiString(R.string.onboarding_bluetooth_local_body),
            )
            Checkline(uiString(R.string.onboarding_bluetooth_permission))
        }
    }
}

// MARK: - Choose source

/// Where the user's data comes from, asked BEFORE any Bluetooth or wear copy: a WHOOP,
/// another wearable through the device wizard, the phone's own health store, or no
/// wearable at all. WHOOP band is the default pick — Continue is live immediately —
/// while every source row carries equal visual weight (the old segmented control
/// shrank four labels into one cramped, ellipsized row). The connect/pair UI itself
/// stays on the Connect step, after the band-prep explainer.
@Composable
private fun ChooseSourceStep(
    viewModel: AppViewModel,
    sourceKind: ConnectSource,
    healthConnectAvailable: Boolean,
    onSelect: (ConnectSource) -> Unit,
) {
    val sources: List<ConnectSource> = remember(healthConnectAvailable) {
        ConnectSource.entries
            .filter { it != ConnectSource.HealthConnect || healthConnectAvailable }
    }
    StepShell(
        title = uiString(R.string.onboarding_choose_source_title),
        subtitle = uiString(R.string.onboarding_choose_source_subtitle),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            Column(
                modifier = Modifier.fillMaxWidth().selectableGroup(),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                sources.forEach { source ->
                    SourceOptionRow(
                        icon = when (source) {
                            ConnectSource.Whoop -> Icons.Filled.Sensors
                            ConnectSource.OtherDevice -> Icons.Filled.DevicesOther
                            ConnectSource.HealthConnect -> Icons.Filled.MonitorHeart
                            ConnectSource.NoWearable -> Icons.Filled.Smartphone
                        },
                        label = when (source) {
                            ConnectSource.Whoop -> uiString(R.string.onboarding_source_whoop)
                            ConnectSource.OtherDevice -> uiString(R.string.onboarding_source_other)
                            ConnectSource.HealthConnect -> uiString(R.string.onboarding_source_health_connect)
                            ConnectSource.NoWearable -> uiString(R.string.onboarding_source_none)
                        },
                        selected = source == sourceKind,
                        onSelect = { onSelect(source) },
                    )
                }
            }

            when (sourceKind) {
                ConnectSource.Whoop -> MovaCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(uiString(R.string.onboarding_choose_whoop_title), style = MovaType.body, color = Palette.textPrimary)
                        Text(uiString(R.string.onboarding_choose_whoop_body), style = MovaType.footnote, color = Palette.textSecondary)
                    }
                }
                ConnectSource.OtherDevice -> MovaCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(uiString(R.string.onboarding_other_title), style = MovaType.body, color = Palette.textPrimary)
                        Text(uiString(R.string.onboarding_other_body), style = MovaType.footnote, color = Palette.textSecondary)
                        Text(uiString(R.string.onboarding_other_watch_note), style = MovaType.footnote, color = Palette.textTertiary)
                    }
                }
                ConnectSource.HealthConnect -> HealthConnectSourceCard(viewModel)
                ConnectSource.NoWearable -> MovaCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(uiString(R.string.onboarding_none_title), style = MovaType.body, color = Palette.textPrimary)
                        Text(uiString(R.string.onboarding_none_body), style = MovaType.footnote, color = Palette.textSecondary)
                    }
                }
            }
        }
    }
}

/// One tappable source option on the ChooseSource page — the row replaces the
/// segmented-pill row so the four labels get full-width, app-standard
/// `MovaType.headline` type (font-scale aware, no ellipsized squish).
/// Selected = accent hairline + filled check; unselected = plain card + open circle.
@Composable
private fun SourceOptionRow(
    icon: ImageVector,
    label: String,
    selected: Boolean,
    onSelect: () -> Unit,
) {
    val shape = RoundedCornerShape(14.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (selected) Palette.accentMuted.copy(alpha = 0.30f) else Palette.surfaceRaised)
            .border(1.dp, if (selected) Palette.accent else Palette.hairline, shape)
            .selectable(
                selected = selected,
                enabled = true,
                role = Role.RadioButton,
                onClick = onSelect,
            )
            .padding(horizontal = 16.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Icon(
            icon,
            contentDescription = null,
            tint = if (selected) Palette.accent else Palette.textSecondary,
            modifier = Modifier.size(22.dp),
        )
        Text(label, style = MovaType.headline, color = Palette.textPrimary, modifier = Modifier.weight(1f))
        Icon(
            if (selected) Icons.Filled.CheckCircle else Icons.Filled.RadioButtonUnchecked,
            contentDescription = null,
            tint = if (selected) Palette.accent else Palette.hairlineStrong,
            modifier = Modifier.size(20.dp),
        )
    }
}

/// Consent + first read for the phone's health store, run from the ChooseSource card —
/// the same grant-recovery and ask-once machinery the Import step uses, scoped to the
/// categories already selected there (defaults until the user tunes them on Import /
/// Data Sources). Partial grants still import (#150).
@Composable
private fun HealthConnectSourceCard(viewModel: AppViewModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var busy by remember { mutableStateOf(false) }
    var status by rememberSaveable { mutableStateOf<String?>(null) }
    val importingText = uiString(R.string.onboarding_importing)
    val importLabel = uiString(R.string.onboarding_import_label)
    val importFailed = uiString(R.string.onboarding_failed)
    val healthConnectDenied = uiString(R.string.onboarding_health_connect_denied)

    fun runImport(block: suspend () -> ImportSummary) {
        busy = true
        status = importingText
        scope.launch {
            val summary = withContext(Dispatchers.IO) {
                runCatching { block() }.getOrElse { ImportSummary.failure(importLabel, it.message ?: importFailed) }
            }
            busy = false
            status = summary.message
            Toast.makeText(context, summary.message, Toast.LENGTH_LONG).show()
        }
    }

    val hcPermissionLauncher = rememberLauncherForActivityResult(
        PermissionController.createRequestPermissionResultContract(),
    ) { granted ->
        val selectedPermissions = HealthConnectImporter.permissionsFor(
            HealthConnectImporter.selectedCategories(context),
        )
        if (granted.any { it in selectedPermissions }) {
            runImport { HealthConnectImporter.import(context, viewModel.repo, ProfileStore.from(context).heightCm, viewModel.deviceRegistry) }
        } else {
            status = healthConnectDenied
            Toast.makeText(context, healthConnectDenied, Toast.LENGTH_LONG).show()
        }
    }

    fun startHealthConnect() {
        scope.launch {
            val granted = runCatching {
                HealthConnectImporter.client(context).permissionController.getGrantedPermissions()
            }.getOrDefault(emptySet())
            // #645: recover the real granted scope before reading the stored selection,
            // so a pre-selector install isn't narrowed to Recovery-only.
            HealthConnectImporter.migrateSelectionFromGrants(context, granted)
            val categories = HealthConnectImporter.selectedCategories(context)
            val selectedPermissions = HealthConnectImporter.permissionsFor(categories)
            if (granted.any { it in selectedPermissions } &&
                !HealthConnectImporter.hasUnaskedPermissions(context, categories)
            ) {
                runImport { HealthConnectImporter.import(context, viewModel.repo, ProfileStore.from(context).heightCm, viewModel.deviceRegistry) }
            } else {
                // Marked before launching so the request is made ONCE per permission set (#949).
                HealthConnectImporter.markPermissionsAsked(context, categories)
                hcPermissionLauncher.launch(selectedPermissions)
            }
        }
    }

    MovaCard(padding = 16.dp) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(uiString(R.string.onboarding_choose_health_title), style = MovaType.body, color = Palette.textPrimary)
            Text(uiString(R.string.onboarding_choose_health_body), style = MovaType.footnote, color = Palette.textSecondary)
            OnboardingActionButton(
                label = uiString(R.string.onboarding_health_connect_connect),
                icon = Icons.Filled.MonitorHeart,
                enabled = !busy,
            ) { startHealthConnect() }
            status?.let {
                Text(
                    it,
                    style = MovaType.footnote,
                    color = if (busy) Palette.accent else Palette.textSecondary,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun ConnectStep(viewModel: AppViewModel, sourceKind: ConnectSource) {
    val context = LocalContext.current
    val live by viewModel.live.collectAsState()
    val selectedModel by viewModel.selectedModel.collectAsState()

    val blePerms = remember { blePermissions() }
    // The Scan button goes through the same shared gate as Live/Settings (requests the permission
    // if missing, then connects). Onboarding connects without promoting the foreground service —
    // OnboardingScreen promotes it on completion. See AppViewModel.connect(promoteService).
    val requestConnect = rememberRequestScan { viewModel.connect(promoteService = false) }
    var autoConnectStarted by rememberSaveable { mutableStateOf(false) }

    val bleGranted = blePerms.all {
        ContextCompat.checkSelfPermission(context, it) == PackageManager.PERMISSION_GRANTED
    }

    LaunchedEffect(Unit) {
        if (!autoConnectStarted && !live.bonded && !live.connected && !live.scanning) {
            autoConnectStarted = true
            // Only auto-scan if permission is already in hand (granted on the Bluetooth step). We
            // never raise the OS prompt here — that would land on top of this step's own content.
            if (bleGranted) viewModel.connect(promoteService = false)
        }
    }

    StepShell(
        title = uiString(R.string.onboarding_connect_title),
        subtitle = when {
            live.bonded -> uiString(R.string.onboarding_connect_bonded_subtitle)
            bleGranted -> uiString(R.string.onboarding_connect_searching_subtitle)
            else -> uiString(R.string.onboarding_connect_permission_subtitle)
        },
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            IconBadge(
                icon = if (live.bonded) Icons.Filled.CheckCircle else Icons.Filled.Bluetooth,
                tint = if (live.bonded) Palette.statusPositive else Palette.accent,
                size = 92,
            )

            val (label, tone, pulsing) = when {
                live.encryptedBond -> Triple(uiString(R.string.onboarding_state_bonded_streaming), StrandTone.Positive, true)
                live.bonded -> Triple(uiString(R.string.onboarding_state_live_hr_unpaired), StrandTone.Warning, true)
                live.connected -> Triple(uiString(R.string.onboarding_state_connected_pairing), StrandTone.Warning, true)
                live.scanning -> Triple(uiString(R.string.onboarding_state_searching), StrandTone.Accent, true)
                else -> Triple(uiString(R.string.onboarding_state_ready_scan), StrandTone.Neutral, false)
            }
            StatePill(label, tone = tone, pulsing = pulsing, showsDot = true)

            live.statusNote?.let {
                Text(
                    it,
                    style = MovaType.footnote,
                    color = Palette.textSecondary,
                    textAlign = TextAlign.Center,
                )
            }

            if (!live.bonded) {
                // The source was picked earlier on ChooseSource (it's a saved screen-level
                // value): this page is pair-only. HealthConnect/NoWearable never reach it —
                // the nav skips the whole band path for those sources.
                var showAddWizard by rememberSaveable { mutableStateOf(false) }

                when (sourceKind) {
                ConnectSource.Whoop ->
                MovaCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Text(uiString(R.string.l10n_onboarding_screen_strap_02b88eeb), style = MovaType.footnote, color = Palette.textSecondary)
                            SegmentedPillControl(
                                items = WhoopModel.entries.toList(),
                                selection = selectedModel,
                                label = { it.displayName },
                                onSelect = {
                                    viewModel.setSelectedModel(it)
                                    if (!live.bonded) {
                                        viewModel.disconnect()
                                        requestConnect()
                                    }
                                },
                                modifier = Modifier.weight(1f),
                            )
                        }

                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.fillMaxWidth()) {
                            Button(
                                onClick = { requestConnect() },
                                colors = ButtonDefaults.buttonColors(
                                    containerColor = Palette.accent,
                                    contentColor = Palette.surfaceBase,
                                ),
                                modifier = Modifier.weight(1f),
                            ) {
                                Icon(Icons.Filled.Bluetooth, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(6.dp))
                                Text(uiString(R.string.onboarding_rescan), style = MovaType.body)
                            }
                            OutlinedButton(
                                onClick = { viewModel.disconnect() },
                                enabled = live.connected || live.scanning,
                                colors = ButtonDefaults.outlinedButtonColors(contentColor = Palette.statusCritical),
                                modifier = Modifier.weight(1f),
                            ) {
                                Text(uiString(R.string.l10n_onboarding_screen_stop_9e253470), style = MovaType.body)
                            }
                        }
                    }
                }
                ConnectSource.OtherDevice -> MovaCard(padding = 16.dp) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Text(uiString(R.string.onboarding_other_title), style = MovaType.body, color = Palette.textPrimary)
                        Text(uiString(R.string.onboarding_other_body), style = MovaType.footnote, color = Palette.textSecondary)
                        Text(uiString(R.string.onboarding_other_watch_note), style = MovaType.footnote, color = Palette.textTertiary)
                        OutlinedButton(
                            onClick = { showAddWizard = true },
                            colors = ButtonDefaults.outlinedButtonColors(contentColor = Palette.accent),
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Icon(Icons.Filled.Bluetooth, contentDescription = null, modifier = Modifier.size(18.dp))
                            Spacer(Modifier.width(6.dp))
                            Text(uiString(R.string.onboarding_pair_device), style = MovaType.body)
                        }
                    }
                }
                // HealthConnect / NoWearable skip this page entirely (see skipsPage).
                else -> {}
                }

                // Other wearables pair through the same guided wizard the Devices
                // screen uses — one flow, two entry points.
                if (showAddWizard) {
                    AddDeviceWizard(
                        viewModel = viewModel,
                        onClose = { showAddWizard = false },
                    )
                }
            }

            InfoCard(
                icon = Icons.Filled.Lock,
                tint = Palette.statusPositive,
                title = uiString(R.string.l10n_onboarding_screen_this_can_run_while_you_finish_cd7ef783),
                message = uiString(R.string.onboarding_connect_background_body),
            )

            // WHOOP is MOVA's primary band, so the Connect step leads with it — but
            // the source picker above makes the other lanes (another device, no
            // wearable) first-class choices rather than a footnote.
        }
    }
}

// A short celebration once the strap bonds — the Connect step auto-advances here on bond, and
// the nav skips it entirely when nothing is bonded (mirrors the macOS scan → bonded moment).
@Composable
private fun BondedStep(viewModel: AppViewModel) {
    val live by viewModel.live.collectAsState()
    StepShell {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 430.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.Center,
        ) {
            Box(contentAlignment = Alignment.Center) {
                RecoveryRing(score = 100.0, diameter = 200.dp, lineWidth = 14.dp, showsLabel = false)
                Icon(
                    Icons.Filled.Check,
                    contentDescription = null,
                    tint = Palette.statusPositive,
                    modifier = Modifier.size(54.dp),
                )
            }
            Spacer(Modifier.height(24.dp))
            Text(
                uiString(R.string.l10n_onboarding_screen_you_re_connected_7e06aee0),
                style = MovaType.title1,
                color = Palette.textPrimary,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(10.dp))
            Text(
                live.batteryPct?.let { uiString(R.string.onboarding_strap_bonded_battery, it.toInt()) }
                    ?: uiString(R.string.onboarding_strap_bonded_ready),
                style = MovaType.body,
                color = Palette.textSecondary,
                textAlign = TextAlign.Center,
            )
        }
    }
}

@Composable
private fun ProfileStep() {
    val context = LocalContext.current
    val profile = remember { ProfileStore.from(context.applicationContext) }
    // The stored profile is always SI. Body measurements and exercise distance can follow regional
    // conventions independently; an unset distance choice follows the body choice for compatibility.
    var unitSystem by remember { mutableStateOf(UnitPrefs.system(context)) }
    var distanceSystemRaw by remember {
        mutableStateOf(MovaPrefs.of(context).getString(MovaPrefs.KEY_DISTANCE_UNIT_SYSTEM, "") ?: "")
    }
    val distanceUnitSystem = UnitPrefs.resolveDistance(unitSystem, distanceSystemRaw)
    var rev by remember { mutableIntStateOf(0) }
    fun mutate(block: () -> Unit) {
        block()
        rev++
    }
    @Suppress("UNUSED_VARIABLE") val tick = rev

    // Wheel-picker option lists — replace the +/- stepper tap-spamming with a tap-to-scroll selector. The
    // stored profile stays SI; Weight/Height option labels re-format per the live unit system, and the
    // picker maps the chosen index back to SI on select. Age is 13..100 (matches setAge's clamp).
    val ageSteps = remember { (13..100).toList() }
    val weightSteps = remember { generateSequence(30.0) { it + 0.5 }.takeWhile { it <= 250.0001 }.toList() }
    val heightSteps = remember { (120..230).toList() }
    val ageOptions = remember { ageSteps.map { "$it" } }
    val weightOptions = remember(unitSystem) { weightSteps.map { UnitFormatter.massFromKilograms(it, unitSystem) } }
    val heightOptions = remember(unitSystem) { heightSteps.map { UnitFormatter.heightFromCentimeters(it.toDouble(), unitSystem) } }

    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_about_you_5c4698b6),
        subtitle = uiString(R.string.onboarding_profile_subtitle),
    ) {
        MovaCard(padding = 18.dp) {
            Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
                ProfileFieldRow(label = uiString(R.string.l10n_onboarding_screen_age_ff9f1ff3)) {
                    WheelPickerField(
                        value = "${profile.age}",
                        unit = uiString(R.string.onboarding_years),
                        accessibility = uiString(R.string.onboarding_age_accessibility, profile.age),
                        options = ageOptions,
                        selectedIndex = ageSteps.indexOf(profile.age).coerceAtLeast(0),
                        dialogTitle = uiString(R.string.l10n_onboarding_screen_age_ff9f1ff3),
                        // #146: age derives from a stored date of birth; setAge re-anchors it (clamped 13..100).
                        onSelected = { mutate { profile.setAge(ageSteps[it]) } },
                    )
                }
                ThinDivider()
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(uiString(R.string.onboarding_sex), color = Palette.textTertiary)
                    SegmentedPillControl(
                        items = ONBOARDING_SEX_OPTIONS,
                        selection = ONBOARDING_SEX_OPTIONS.firstOrNull { it.tag == profile.sex }
                            ?: ONBOARDING_SEX_OPTIONS[0],
                        label = { uiString(it.labelRes) },
                        onSelect = { mutate { profile.sex = it.tag } },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                ThinDivider()
                // Keep the two choices explicit: "Metric/Imperial" alone cannot describe common mixed
                // conventions such as Canadian pounds with kilometres.
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(uiString(R.string.units_body_measurements), color = Palette.textTertiary)
                    SegmentedPillControl(
                        items = listOf(UnitSystem.METRIC, UnitSystem.IMPERIAL),
                        selection = unitSystem,
                        label = { if (it == UnitSystem.METRIC) uiString(R.string.onboarding_metric) else uiString(R.string.onboarding_imperial) },
                        onSelect = {
                            unitSystem = it
                            MovaPrefs.setUnitSystem(context, it)
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                ThinDivider()
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Overline(uiString(R.string.units_exercise_distance_pace), color = Palette.textTertiary)
                    SegmentedPillControl(
                        items = listOf(UnitSystem.METRIC, UnitSystem.IMPERIAL),
                        selection = distanceUnitSystem,
                        label = {
                            if (it == UnitSystem.METRIC) uiString(R.string.units_kilometres)
                            else uiString(R.string.units_miles)
                        },
                        onSelect = {
                            distanceSystemRaw = it.raw
                            MovaPrefs.setDistanceUnitSystem(context, it)
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                ThinDivider()
                ProfileFieldRow(label = uiString(R.string.l10n_onboarding_screen_weight_69c0b815)) {
                    WheelPickerField(
                        // Full re-labelled string (e.g. "74.5 kg" / "164.2 lb"); unit folded into value.
                        value = UnitFormatter.massFromKilograms(profile.weightKg, unitSystem),
                        accessibility = uiString(R.string.l10n_onboarding_screen_weight_69c0b815),
                        options = weightOptions,
                        selectedIndex = weightSteps.indices.minByOrNull { kotlin.math.abs(weightSteps[it] - profile.weightKg) } ?: 0,
                        dialogTitle = uiString(R.string.l10n_onboarding_screen_weight_69c0b815),
                        onSelected = { mutate { profile.weightKg = weightSteps[it] } },
                    )
                }
                ThinDivider()
                ProfileFieldRow(label = uiString(R.string.l10n_onboarding_screen_height_3f608b49)) {
                    WheelPickerField(
                        value = UnitFormatter.heightFromCentimeters(profile.heightCm, unitSystem),
                        accessibility = uiString(R.string.l10n_onboarding_screen_height_3f608b49),
                        options = heightOptions,
                        selectedIndex = heightSteps.indices.minByOrNull { kotlin.math.abs(heightSteps[it] - profile.heightCm) } ?: 0,
                        dialogTitle = uiString(R.string.l10n_onboarding_screen_height_3f608b49),
                        onSelected = { mutate { profile.heightCm = heightSteps[it].toDouble() } },
                    )
                }
            }
        }

        Row(
            modifier = Modifier.semantics { contentDescription = uiString(R.string.l10n_onboarding_screen_estimated_max_heart_rate_profile_hrmax_622da889, profile.hrMax) },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Icon(Icons.Filled.FavoriteBorder, contentDescription = null, tint = Palette.accent, modifier = Modifier.size(17.dp))
            Text(
                uiString(R.string.l10n_onboarding_screen_estimated_max_heart_rate_profile_hrmax_06356290, profile.hrMax),
                style = MovaType.footnote,
                color = Palette.textTertiary,
            )
        }
    }
}

@Composable
private fun ImportStep(viewModel: AppViewModel) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    // busy stays transient: a config change / process death cancels the import coroutine,
    // so a persisted busy=true would strand the buttons disabled with nothing running.
    var busy by remember { mutableStateOf(false) }
    var status by rememberSaveable { mutableStateOf<String?>(null) }
    var hcReadCategories by remember {
        mutableStateOf(HealthConnectImporter.selectedCategories(context))
    }
    val importingText = uiString(R.string.onboarding_importing)
    val importLabel = uiString(R.string.onboarding_import_label)
    val importFailed = uiString(R.string.onboarding_failed)
    val healthConnectDenied = uiString(R.string.onboarding_health_connect_denied)

    fun runImport(block: suspend () -> ImportSummary) {
        busy = true
        status = importingText
        scope.launch {
            val summary = withContext(Dispatchers.IO) {
                runCatching { block() }.getOrElse { ImportSummary.failure(importLabel, it.message ?: importFailed) }
            }
            busy = false
            status = summary.message
            Toast.makeText(context, summary.message, Toast.LENGTH_LONG).show()
        }
    }

    val whoopImportLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri -> if (uri != null) runImport { WhoopCsvImporter.importZip(context, uri, viewModel.repo) } }

    val appleImportLauncher = rememberLauncherForActivityResult(
        ActivityResultContracts.OpenDocument(),
    ) { uri -> if (uri != null) runImport { AppleHealthImporter.importExport(context, uri, viewModel.repo) } }

    val hcPermissionLauncher = rememberLauncherForActivityResult(
        PermissionController.createRequestPermissionResultContract(),
    ) { granted ->
        val selectedPermissions = HealthConnectImporter.permissionsFor(hcReadCategories)
        if (granted.any { it in selectedPermissions }) {
            runImport { HealthConnectImporter.import(context, viewModel.repo, ProfileStore.from(context).heightCm, viewModel.deviceRegistry) }
        } else {
            val message = healthConnectDenied
            status = message
            Toast.makeText(context, message, Toast.LENGTH_LONG).show()
        }
    }

    val healthConnectAvailable = remember {
        HealthConnectImporter.sdkStatus(context) == HealthConnectClient.SDK_AVAILABLE
    }

    fun startHealthConnect() {
        scope.launch {
            val granted = runCatching {
                HealthConnectImporter.client(context).permissionController.getGrantedPermissions()
            }.getOrDefault(emptySet())
            // #645: a user who predates the selector has nothing stored. Recover their real scope from
            // what Android already grants BEFORE the checkboxes are read back, or a first visit would
            // show Recovery-only and saving it would lock in the narrowing.
            HealthConnectImporter.migrateSelectionFromGrants(context, granted)
            hcReadCategories = HealthConnectImporter.selectedCategories(context)
            val selectedPermissions = HealthConnectImporter.permissionsFor(hcReadCategories)
            if (granted.any { it in selectedPermissions } &&
                !HealthConnectImporter.hasUnaskedPermissions(context, hcReadCategories)
            ) {
                runImport { HealthConnectImporter.import(context, viewModel.repo, ProfileStore.from(context).heightCm, viewModel.deviceRegistry) }
            } else {
                // Marked before launching so the request is made ONCE per permission set: a user who
                // declines is not asked again on every visit (#949). The request set also asks for
                // health-data history (#026) so a grant reaches back past the ~30-day cap.
                HealthConnectImporter.markPermissionsAsked(context, hcReadCategories)
                hcPermissionLauncher.launch(HealthConnectImporter.requestPermissionsFor(hcReadCategories))
            }
        }
    }

    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_bring_your_history_5b8775c9),
        subtitle = uiString(R.string.onboarding_import_subtitle),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            IconBadge(icon = Icons.Filled.Storage, tint = Palette.accent, size = 82)
            InfoCard(
                icon = Icons.Filled.AutoGraph,
                tint = Palette.accent,
                title = uiString(R.string.l10n_onboarding_screen_history_fills_the_dashboard_immediately_9728dde5),
                message = uiString(R.string.onboarding_import_history_body),
            )

            MovaCard(padding = 16.dp) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    OnboardingActionButton(
                        label = uiString(R.string.l10n_onboarding_screen_import_whoop_export_zip_16f4176b),
                        icon = Icons.Filled.FileUpload,
                        enabled = !busy,
                    ) { whoopImportLauncher.launch(arrayOf("*/*")) }
                    OnboardingActionButton(
                        label = uiString(R.string.l10n_onboarding_screen_import_from_health_connect_35d55e21),
                        icon = Icons.Filled.MonitorHeart,
                        enabled = !busy && healthConnectAvailable,
                    ) { startHealthConnect() }
                    if (healthConnectAvailable) {
                        HealthConnectCategorySelector(
                            selected = hcReadCategories,
                            onSelectionChange = { categories ->
                                hcReadCategories = categories
                                HealthConnectImporter.setSelectedCategories(context, categories)
                            },
                        )
                    }
                    OnboardingActionButton(
                        label = uiString(R.string.l10n_onboarding_screen_import_apple_health_export_077b5624),
                        icon = Icons.Filled.FavoriteBorder,
                        enabled = !busy,
                    ) { appleImportLauncher.launch(arrayOf("*/*")) }
                }
            }

            if (!healthConnectAvailable) {
                Text(
                    uiString(R.string.l10n_onboarding_screen_health_connect_is_not_available_on_0336b16d),
                    style = MovaType.footnote,
                    color = Palette.textTertiary,
                    textAlign = TextAlign.Center,
                )
            }
            status?.let {
                Text(
                    it,
                    style = MovaType.footnote,
                    color = if (busy) Palette.accent else Palette.textSecondary,
                    textAlign = TextAlign.Center,
                )
            }
        }
    }
}

@Composable
private fun NotificationsStep() {
    StepShell(
        title = uiString(R.string.l10n_onboarding_screen_stay_in_the_loop_f54254af),
        subtitle = uiString(R.string.onboarding_notifications_subtitle),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            IconBadge(icon = Icons.Filled.Notifications, tint = Palette.accent, size = 86)
            InfoCard(
                icon = Icons.Filled.Bluetooth,
                tint = Palette.statusPositive,
                title = uiString(R.string.l10n_onboarding_screen_a_quiet_ongoing_status_97bf2a44),
                message = uiString(R.string.onboarding_notifications_status_body),
            )
            Checkline(uiString(R.string.onboarding_notifications_alerts))
            Checkline(uiString(R.string.onboarding_notifications_permission))
        }
    }
}


@Composable
private fun InfoCard(icon: ImageVector, tint: Color, title: String, message: String) {
    MovaCard(padding = 16.dp) {
        Row(
            horizontalArrangement = Arrangement.spacedBy(14.dp),
            verticalAlignment = Alignment.Top,
        ) {
            IconSquare(icon = icon, tint = tint)
            Column(verticalArrangement = Arrangement.spacedBy(5.dp), modifier = Modifier.weight(1f)) {
                Text(title, style = MovaType.headline, color = Palette.textPrimary)
                Text(message, style = MovaType.subhead, color = Palette.textSecondary)
            }
        }
    }
}

@Composable
private fun OnboardingActionButton(
    label: String,
    icon: ImageVector,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    Button(
        onClick = onClick,
        enabled = enabled,
        modifier = Modifier.fillMaxWidth(),
        colors = ButtonDefaults.buttonColors(
            containerColor = Palette.accent,
            contentColor = Palette.surfaceBase,
            disabledContainerColor = Palette.surfaceInset,
            disabledContentColor = Palette.textTertiary,
        ),
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(label, style = MovaType.body)
    }
}

@Composable
private fun Checkline(text: String) {
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        Icon(Icons.Filled.Check, contentDescription = null, tint = Palette.statusPositive, modifier = Modifier.size(17.dp))
        Text(text, style = MovaType.subhead, color = Palette.textSecondary, modifier = Modifier.weight(1f))
    }
}

@Composable
private fun IconBadge(icon: ImageVector, tint: Color, size: Int) {
    Box(
        modifier = Modifier
            .size(size.dp)
            .clip(CircleShape)
            .background(tint.copy(alpha = 0.13f))
            .border(1.dp, tint.copy(alpha = 0.28f), CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size((size * 0.42f).dp))
    }
}

@Composable
private fun IconSquare(icon: ImageVector, tint: Color) {
    Box(
        modifier = Modifier
            .size(42.dp)
            .clip(RoundedCornerShape(11.dp))
            .background(tint.copy(alpha = 0.13f))
            .border(1.dp, tint.copy(alpha = 0.22f), RoundedCornerShape(11.dp)),
        contentAlignment = Alignment.Center,
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
    }
}

/** Label-left, control-right form row — mirrors Settings' FormRow so profile editors match. */
@Composable
private fun ProfileFieldRow(label: String, control: @Composable () -> Unit) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Text(label, style = MovaType.body, color = Palette.textPrimary, modifier = Modifier.weight(1f))
        control()
    }
}

@Composable
private fun ThinDivider() {
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(1.dp)
            .background(Palette.hairline),
    )
}

private data class OnboardingSexOption(val tag: String, val labelRes: Int)

private val ONBOARDING_SEX_OPTIONS = listOf(
    OnboardingSexOption("male", R.string.onboarding_male),
    OnboardingSexOption("female", R.string.onboarding_female),
    OnboardingSexOption("nonbinary", R.string.onboarding_other),
)
