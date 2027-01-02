package com.mova.sync

import android.content.Context
import com.mova.BuildConfig
import com.mova.data.DataBackup
import java.io.IOException
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.mova.ui.ProfileStore
import com.mova.ui.Terms

/**
 * UI-facing orchestrator for hosted sync: owns the [SyncAuthManager]
 * credentials, lazily builds the [SyncHttpClient] once a server URL is set,
 * and drives [SyncCoordinator] passes. Local-first stays intact — with no
 * server URL the controller is dormant and nothing touches the network.
 *
 * Mirror of iOS `HostedSyncStore`.
 */
class HostedSyncController(context: Context) {

    private val appContext = context.applicationContext
    private val auth = SyncAuthManager(appContext)
    private val cursors = SyncCursorStore(appContext)
    private val prefs = appContext.getSharedPreferences("mova_sync_state", Context.MODE_PRIVATE)
    private var http: SyncHttpClient? = null
    /** The last `GET /api/v1/sync/status` snapshot — per-table server row
     * counts + `lastUpdatedAt` feeding the stream rows' "N on server" and
     * pending-serverNewer checks. A failed fetch just leaves this stale. */
    private var lastStatusSnapshot: SyncStatusResponse? = null

    var serverUrl by mutableStateOf(auth.serverUrl ?: "")
        private set
    var email by mutableStateOf(auth.userEmail)
        private set
    var displayName by mutableStateOf(auth.displayName)
        private set
    var signedIn by mutableStateOf(auth.isConfigured)
        private set
    var emailVerified by mutableStateOf(auth.emailVerified)
        private set
    /** Linked sign-in providers ("google" / "apple"; empty = password-only) — the
     *  unified-profile provider chip's offline-renderable source (§3.1). */
    var authProviders by mutableStateOf(auth.authProviders)
        private set
    var busy by mutableStateOf(false)
        private set
    var lastSyncAtMs by mutableLongStateOf(prefs.getLong(KEY_LAST_SYNC, 0L))
        private set
    var lastUploaded by mutableStateOf<Int?>(null)
        private set
    var lastPulled by mutableStateOf<Int?>(null)
        private set
    var lastErrorCount by mutableStateOf(0)
        private set
    /** Spec 035 — last pass's per-table error strings ("upload:tbl:diag") —
     * the per-stream `attention` surface routes them by table. */
    var lastErrors by mutableStateOf<List<String>>(emptyList())
        private set
    /** Spec 035 — per-stream sync status, one entry per `SyncStreamCatalog`
     * stream. Rebuilt by [refreshStreamStatuses] (sheet open) and after every
     * completed pass; empty while signed out. */
    var streamStatuses by mutableStateOf<List<SyncStreamStatus>>(emptyList())
        private set
    var profileConfirmed by mutableStateOf<Boolean?>(null)
    /** Live progress while a deep pass drains the backlog — (rows applied,
     *  rows the server reports). Non-null only mid-drain; the account screen
     *  turns it into "Restoring your data — N of ~M". iOS twin: `restoring`. */
    var restoring by mutableStateOf<Pair<Int, Int>?>(null)
        private set
    /** Spec 037 — shared drain snapshot. Unlike [restoring] (this controller's
     *  passes only), every deep pass in the process publishes here — SyncWorker
     *  drains included — so the onboarding restore stage can observe a pass it
     *  didn't start. iOS twin: `restore`. */
    var restore by mutableStateOf(RestoreSnapshot.EMPTY)
        private set
    /** Spec 037 — one-shot completion data for the sheet's "History restored"
     *  line: set when a deep pass pulls ≥1 row, cleared on the next pass.
     *  iOS twin: `restoredNotice`. */
    var restoredNotice by mutableStateOf<Pair<Int, Int>?>(null)
        private set
    private val restoreProgress = RestoreProgressStore.from(appContext)

    /** Spec 038 — the account's server-side .movabak slot metadata. Null means
     *  "unknown or no slot" until [refreshServerBackup] runs; signed-out ⇒ null. */
    var serverBackup by mutableStateOf<ServerBackupMeta?>(null)
        private set
    /** True while a slot op (meta refresh, upload, download, delete) is in flight. */
    var serverBackupBusy by mutableStateOf(false)
        private set

    /** Spec 039 — the account's share links (metadata only, never tokens). */
    var shares by mutableStateOf<List<ShareLinkInfo>>(emptyList())
        private set
    /** True while a share-link op (refresh, create, revoke) is in flight. */
    var sharesBusy by mutableStateOf(false)

    /** Spec 010 — `e2eEnabled` = the account has a key bundle on the server;
     *  `e2eLocked` = bundle exists but this device holds no DEK (sync pauses
     *  until the recovery phrase unlocks it — FR-04/FR-06). */
    var e2eEnabled by mutableStateOf(false)
        private set
    var e2eLocked by mutableStateOf(false)
        private set
    /** True while an E2E op (enable/unlock/disable) is in flight. */
    var e2eBusy by mutableStateOf(false)
        private set

    init {
        if (auth.isConfigured) rebuildClient()
        refreshRestore()
    }

    // MARK: - Server URL

    /** Sets the server base URL. Signing in saves it alongside the tokens;
     * changing it while signed in rebuilds the client in place. */
    fun updateServerUrl(url: String) {
        val trimmed = url.trim()
        serverUrl = trimmed
        if (auth.accessToken == null) return   // signed out: saved for real on sign-in
        auth.serverUrl = trimmed.ifBlank { null }
        rebuildClient()   // empty URL leaves tokens but makes the client dormant
    }

    // MARK: - Auth actions

    suspend fun signIn(email: String, password: String): String? {
        demoBlocked()?.let { return it }
        val client = clientForAuth() ?: return "Enter the sync server address first."
        busy = true
        val result = client.login(email.trim(), password)
        busy = false
        return result.fold(
            onSuccess = {
                auth.userEmail = email.trim()
                finishSignIn()
                onSignInComplete()
                null
            },
            onFailure = { friendly(it) },
        )
    }

    suspend fun signUp(email: String, password: String, displayName: String): String? {
        demoBlocked()?.let { return it }
        val client = clientForAuth() ?: return "Enter the sync server address first."
        busy = true
        val result = client.register(
            email = email.trim(),
            password = password,
            displayName = displayName.ifBlank { null },
            acceptedTermsVersion = Terms.CURRENT_VERSION,
            acceptedPrivacyVersion = Terms.PRIVACY_VERSION,
            ageAttested = true,
        )
        busy = false
        return result.fold(
            onSuccess = {
                auth.userEmail = email.trim()
                finishSignIn()
                onSignInComplete()
                null
            },
            onFailure = { friendly(it) },
        )
    }

    /** Provider sign-in (Google): the caller runs the provider consent flow,
     *  hands us the provider's OIDC ID token, and the server verifies it against
     *  the provider's JWKS (`POST /api/v1/auth/oauth`). `ageAttested` comes from
     *  the UI's consent check — it's only meaningful when the sign-in creates
     *  the account. Mirror of iOS `HostedSyncStore.signInWithOAuth`. */
    suspend fun signInWithOAuth(provider: String, idToken: String, email: String?, ageAttested: Boolean): String? {
        demoBlocked()?.let { return it }
        val client = clientForAuth() ?: return "Enter the sync server address first."
        busy = true
        val result = client.oauth(
            provider = provider,
            idToken = idToken,
            email = email,
            acceptedTermsVersion = Terms.CURRENT_VERSION,
            acceptedPrivacyVersion = Terms.PRIVACY_VERSION,
            ageAttested = ageAttested,
        )
        busy = false
        return result.fold(
            onSuccess = {
                if (!email.isNullOrBlank()) auth.userEmail = email
                finishSignIn()
                onSignInComplete()
                null
            },
            onFailure = { friendly(it) },
        )
    }

    private fun finishSignIn() {
        email = auth.userEmail
        displayName = auth.displayName
        emailVerified = auth.emailVerified
        authProviders = auth.authProviders
        signedIn = true
    }

    /**
     * §4 of the unified-profile spec — the same cycle the Swift
     * `HostedProfileSync.syncNow` runs: `GET /api/v1/account` refreshes the
     * cached provider list + emailVerified, then `GET /api/v1/profile` → merge
     * against the local ProfileStore → apply winners → `PUT` merged (no remote
     * doc → `PUT` local = first-device bootstrap). Best-effort: a failure here
     * must never break sign-in (offline stays intact).
     */
    private suspend fun onSignInComplete() {
        runCatching { refreshAccountInfo() }
        runCatching {
            http?.let { ProfileSync.syncOnce(it, ProfileStore.from(appContext), auth) }
        }
        // iOS twin: `finishSignIn` kicks `syncNow(deep: true)` — sign-in is
        // deliberate intent, so the restore drain starts now instead of
        // waiting for the worker cadence. (SyncPassGate makes it a no-op if
        // a pass is already in flight.)
        runCatching { syncNow() }
    }

    /** `GET /api/v1/account` → persist + publish providers/emailVerified/name.
     *  Only fields the response actually carries are written — a partial payload
     *  must not wipe the cached chip. */
    private suspend fun refreshAccountInfo() {
        val client = http ?: return
        client.fetchAccount().onSuccess { info ->
            info.email?.takeIf { it.isNotEmpty() }?.let { auth.userEmail = it }
            info.displayName?.takeIf { it.isNotEmpty() }?.let { auth.displayName = it }
            info.emailVerified?.let { auth.emailVerified = it }
            info.providers?.let { auth.authProviders = it }
            email = auth.userEmail
            displayName = auth.displayName
            emailVerified = auth.emailVerified
            authProviders = auth.authProviders
        }
    }

    suspend fun signOut() {
        http?.logout()
        resetSession()
    }

    /** Deletes the server-side account AND local credentials (Play policy:
     * deletion must be possible in-app without contacting support). */
    suspend fun deleteAccount(): String? {
        val client = http ?: return "Not connected to a server."
        return client.deleteAccount().fold(
            onSuccess = { resetSession(); null },
            onFailure = { friendly(it) },
        )
    }

    suspend fun changePassword(current: String, new: String): String? {
        val client = http ?: return "Not connected to a server."
        return client.changePassword(current, new).fold(
            onSuccess = { null },
            onFailure = { friendly(it) },
        )
    }

    suspend fun forgotPassword(email: String): String? {
        val client = clientForAuth() ?: return "Enter the sync server address first."
        return client.forgotPassword(email.trim()).fold(
            onSuccess = { null },
            onFailure = { friendly(it) },
        )
    }

    /** Submits the 6-digit code mailed at sign-up/resend. On success the
     *  account flips to verified and the verify card hides itself. */
    suspend fun verifyEmail(code: String): String? {
        val client = clientForAuth() ?: return "Enter the sync server address first."
        val account = auth.userEmail ?: return "No account email on file."
        busy = true
        val result = client.verifyEmail(account, code.trim())
        busy = false
        return result.fold(
            onSuccess = {
                emailVerified = true
                null
            },
            onFailure = { friendly(it) },
        )
    }

    /** Re-mails the verification code. Server rate-caps resends; the response
     *  is intentionally opaque (204 even for unknown emails). */
    suspend fun resendVerification(): String? {
        val client = clientForAuth() ?: return "Enter the sync server address first."
        val account = auth.userEmail ?: return "No account email on file."
        return client.resendVerification(account).fold(
            onSuccess = { null },
            onFailure = { friendly(it) },
        )
    }

    // MARK: - Sync

    /** One full upload→pull pass. Safe while signed out (returns no-op), and
     * a no-op while another pass is already running (SyncPassGate). */
    suspend fun syncNow(): SyncSummary {
        // Demo tier: no sync, ever — see demoBlocked().
        if (BuildConfig.ENABLE_DEMO) return SyncSummary(emptyMap(), emptyMap(), emptyList())
        val client = http ?: return SyncSummary(emptyMap(), emptyMap(), emptyList())
        val local = SyncBridge.getDataSource(appContext)
            ?: return SyncSummary(emptyMap(), emptyMap(), emptyList())
        if (!SyncPassGate.tryAcquire()) return SyncSummary(emptyMap(), emptyMap(), emptyList())
        try {
            // §4: every pull cycle runs the profile lane FIRST (account refresh +
            // GET → merge → apply → PUT) — same order as the Swift `syncNow`, on
            // its own error boundary so a profile failure can never fail sync.
            runCatching { refreshAccountInfo() }
            profileConfirmed = runCatching { ProfileSync.syncOnce(client, ProfileStore.from(appContext), auth) }.getOrNull() != null
            // The only caller is the account screen's "Sync now" — explicit
            // user intent, so the deep pass is allowed even on battery
            // (Swift twin: `syncNow(deep: true)` on the manual button).
            // The deep pass gets a restore meter: the server reports how many
            // rows it holds, the coordinator reports each page applied.
            // spec 036 FR-18: the SAME response feeds the coordinator's pull gates via
            // `knownStatus` — before this, `hotPull` re-fetched status verbatim.
            val status = client.status().getOrNull()
            status?.let { lastStatusSnapshot = it }
            val expected = status?.tables?.sumOf { it.count.toInt() } ?: 0
            restoring = 0 to expected
            restoredNotice = null
            val summary = SyncCoordinator(
                client, cursors, local,
                e2eDek = auth::e2eDek,
                expectedRows = expected,
                restoreProgress = restoreProgress,
                onPullProgress = { pageRows ->
                    restoring?.let { restoring = (it.first + pageRows) to it.second }
                    refreshRestore()
                },
                knownStatus = status,
            ).syncOnce(deep = true)
            restoring = null
            refreshRestore()
            if (summary.errors.contains(SyncCoordinator.E2E_LOCKED_SENTINEL)) {
                e2eEnabled = true
                e2eLocked = true
            }
            val pulledTotal = summary.pulled.values.sum()
            restoredNotice = if (pulledTotal > 0) pulledTotal to summary.errors.size else null
            lastSyncAtMs = System.currentTimeMillis()
            prefs.edit().putLong(KEY_LAST_SYNC, lastSyncAtMs).apply()
            lastUploaded = summary.uploaded.values.sum()
            lastPulled = summary.pulled.values.sum()
            lastErrorCount = summary.errors.size
            lastErrors = summary.errors
            // Spec 035 — refresh the per-stream surface with the pass's own
            // cursors/errors plus a fresh status snapshot.
            client.status().onSuccess { lastStatusSnapshot = it }
            recomputeStreamStatuses(local)
            return summary
        } finally {
            SyncPassGate.release()
        }
    }

    /** Schedules the periodic background sync worker once signed in, and
     * cancels it on sign-out. Called by the account screen after auth changes. */
    // == End-to-end encryption (spec 010) ==
    // Swift twin: `HostedSyncStore` e2e ops (Strand/Sync/HostedSyncStore.swift).

    /** Refreshes `e2eEnabled`/`e2eLocked` from the server bundle + the
     *  device's stored DEK — display state; the coordinator re-resolves per
     *  pass on its own. */
    suspend fun refreshE2e() {
        val client = http ?: run { e2eEnabled = false; e2eLocked = false; return }
        val bundle = client.e2eBundle().getOrNull()
        e2eEnabled = bundle != null
        e2eLocked = bundle != null && auth.e2eDek == null
    }

    /** Opt-in: generates entropy + DEK, wraps, uploads the bundle, stores the
     *  DEK locally. Returns the 16 recovery words on success — the ONLY place
     *  they exist outside the user's written-down copy; null on failure. The
     *  caller MUST show them before treating the tier as live. */
    suspend fun enableE2e(): List<String>? {
        val client = http ?: return null
        e2eBusy = true
        try {
            val entropy = SyncCrypto.generateEntropy()
            val phrase = SyncCrypto.phraseFromEntropy(entropy)
            val salt = SyncCrypto.generateEntropy()     // 16 random bytes
            val kek = SyncCrypto.deriveKek(entropy, salt)
            val dek = SyncCrypto.generateDek()
            val wrapped = SyncCrypto.wrapDek(dek, kek)
            client.putE2eBundle(salt, wrapped, SyncCrypto.KDF_ITERATIONS, 1).getOrThrow()
            auth.e2eDek = dek
            e2eEnabled = true
            e2eLocked = false
            return phrase
        } catch (e: Exception) {
            return null
        } finally {
            e2eBusy = false
        }
    }

    /** Second-device unlock: derive the KEK from the entered phrase + the
     *  bundle's salt, then unwrap the DEK. Wrong phrase → GCM auth failure →
     *  a plain "doesn't match" message; nothing syncs while locked (FR-04/06).
     *  Returns null on success, a user-facing message otherwise. */
    suspend fun unlockE2e(words: List<String>): String? {
        val client = http ?: return "Not connected to a server."
        val entropy = SyncCrypto.entropyFromPhrase(words)
            ?: return "That recovery phrase isn't valid — check each word."
        e2eBusy = true
        try {
            val bundle = client.e2eBundle().getOrNull()
                ?: return "This account doesn't have end-to-end encryption turned on."
            val kek = SyncCrypto.deriveKek(entropy, bundle.salt, bundle.iterations)
            val dek = SyncCrypto.unwrapDek(bundle.wrappedDek, kek)
                ?: return "That phrase doesn't match this account — check each word and try again."
            auth.e2eDek = dek
            e2eEnabled = true
            e2eLocked = false
            return null
        } finally {
            e2eBusy = false
        }
    }

    /** Disable E2E: drops the bundle + all ciphertext rows server-side and
     *  forgets the DEK locally. Plaintext history stays (FR-05). Returns null
     *  on success, a user-facing message otherwise. */
    suspend fun disableE2e(): String? {
        val client = http ?: return "Not connected to a server."
        e2eBusy = true
        try {
            client.deleteE2eBundle().getOrThrow()
            auth.e2eDek = null
            e2eEnabled = false
            e2eLocked = false
            return null
        } catch (e: Exception) {
            return e.message ?: "Couldn't reach the server."
        } finally {
            e2eBusy = false
        }
    }

    fun ensureWorkerScheduled() {
        if (BuildConfig.ENABLE_DEMO) SyncWorkerScheduler.cancel(appContext)
        else SyncWorkerScheduler.schedule(appContext)
    }
    fun cancelWorker() = SyncWorkerScheduler.cancel(appContext)

    /** Spec 037 — republishes the shared drain snapshot. Restore surfaces poll
     * this while visible so a drain owned by SyncWorker (which bypasses this
     * controller) still moves their meter. iOS twin: `refreshRestore()`. */
    fun refreshRestore() {
        restore = restoreProgress.snapshot()
    }

    /** Spec 037 FR-06 — "existing local history" for the restore-vs-merge
     * wording: true when this device holds rows a merge would carry (pending
     * uploads) or synced before this install (watermarks) — provided no drain
     * has run yet to pollute the watermark check. iOS twin: `hasLocalHistory()`. */
    suspend fun hasLocalHistory(): Boolean {
        if (!restore.active && restore.finishedAtMs == 0L) {
            for (table in SyncStreams.ALL) {
                if (cursors.getHighwater(table) > 0 || cursors.getUploadWatermark(table) > 0) {
                    return true
                }
            }
        }
        val local = SyncBridge.getDataSource(appContext) ?: return false
        for (table in SyncStreams.ALL) {
            if (runCatching { local.hasUnsyncedRows(table) }.getOrDefault(false)) return true
        }
        return false
    }

    // MARK: - Server backup slot (spec 038)

    /** Refetches `GET /api/v1/backup/meta`. A transport failure keeps the
     * stale meta (a real 404 still clears it); signed-out ⇒ null.
     * iOS twin: `HostedSyncStore.refreshServerBackup()`. */
    suspend fun refreshServerBackup() {
        val client = http ?: run { serverBackup = null; return }
        serverBackupBusy = true
        try {
            client.backupMeta().onSuccess { serverBackup = it }
        } finally {
            serverBackupBusy = false
        }
    }

    /** Builds a fresh `.movabak` into the cache dir and PUTs it to the slot.
     *  Returns null on success, a user-facing message otherwise. The export
     *  runs the same checkpoint→verify→snapshot sequence as the folder/file
     *  path (`DataBackup.exportToFile`). iOS twin: `uploadServerBackup`. */
    suspend fun uploadServerBackup(): String? {
        val client = http ?: return "Not connected to a server."
        serverBackupBusy = true
        try {
            val tmp = java.io.File(appContext.cacheDir, "server-backup-upload.movabak")
            try {
                DataBackup.exportToFile(appContext, tmp)
            } catch (e: IOException) {
                return e.message ?: "Backup failed."
            }
            val bytes = try { tmp.readBytes() } catch (e: IOException) {
                return "Couldn't read the backup file for upload."
            } finally {
                tmp.delete()
            }
            val sha = sha256Hex(bytes)
            return client.putBackup(bytes, sha, deviceLabel(), appVersion()).fold(
                onSuccess = { serverBackup = it; null },
                onFailure = { friendly(it) },
            )
        } finally {
            serverBackupBusy = false
        }
    }

    /** Downloads the slot into the cache dir and hands it to the standard
     *  import path (zip-magic detection, oversize staging, foreign-backup
     *  rejection all apply — same as a file restore). `allowOversize` is the
     *  second call's answer to a `TooLarge` outcome.
     *  iOS twin: `restoreServerBackup`. */
    suspend fun restoreServerBackup(allowOversize: Boolean = false): DataBackup.ImportResult {
        val client = http ?: return DataBackup.ImportResult.Failed("Not connected to a server.")
        serverBackupBusy = true
        try {
            val bytes = client.downloadBackup().getOrNull()
                ?: return DataBackup.ImportResult.Failed("There's no server backup to restore.")
            // Verify the bytes against the slot's advertised sha BEFORE they
            // touch disk — a corrupted download never reaches the import path.
            val advertised = serverBackup?.sha256
                ?: client.backupMeta().getOrNull()?.sha256
            if (advertised != null && !sha256Hex(bytes).equals(advertised, ignoreCase = true)) {
                return DataBackup.ImportResult.Failed(
                    "The downloaded server backup failed its integrity check.")
            }
            val tmp = java.io.File(appContext.cacheDir, "server-backup-restore.movabak")
            try {
                tmp.writeBytes(bytes)
            } catch (e: IOException) {
                return DataBackup.ImportResult.Failed("Couldn't stage the server backup for restore.")
            }
            return try {
                DataBackup.importFrom(appContext, android.net.Uri.fromFile(tmp), allowOversize)
            } finally {
                tmp.delete()
            }
        } finally {
            serverBackupBusy = false
        }
    }

    /** `DELETE /api/v1/backup` + clear. Idempotent server-side. */
    suspend fun deleteServerBackup(): String? {
        val client = http ?: return "Not connected to a server."
        serverBackupBusy = true
        try {
            return client.deleteBackup().fold(
                onSuccess = { serverBackup = null; null },
                onFailure = { friendly(it) },
            )
        } finally {
            serverBackupBusy = false
        }
    }

    // == Share links (spec 039) ==

    /** Refetches `GET /api/v1/shares`. Signed-out → empty; a dropped fetch
     *  keeps the last list rather than flashing "no links".
     *  iOS twin: `HostedSyncStore.refreshShares()`. */
    suspend fun refreshShares() {
        val client = http ?: run { shares = emptyList(); return }
        client.listShares().onSuccess { shares = it }
    }

    /** `POST /api/v1/shares`. The [Result] carries the created link — the
     *  only place the plaintext token exists.
     *  iOS twin: `HostedSyncStore.createShare(label:expiresInDays:)`. */
    suspend fun createShare(label: String?, expiresInDays: Int? = null): Result<CreatedShare> {
        val client = http ?: return Result.failure(
            IOException("Not connected to a server."))
        sharesBusy = true
        try {
            return client.createShare(label, expiresInDays).also { result ->
                result.onSuccess { client.listShares().onSuccess { shares = it } }
            }
        } finally {
            sharesBusy = false
        }
    }

    /** `DELETE /api/v1/shares/{id}` then refresh. Returns null on success, a
     *  user-facing message otherwise. iOS twin: `revokeShare(id:)`. */
    suspend fun revokeShare(id: String): String? {
        val client = http ?: return "Not connected to a server."
        sharesBusy = true
        try {
            client.revokeShare(id).fold(
                onSuccess = {
                    client.listShares().onSuccess { shares = it }
                    return null
                },
                onFailure = { return friendly(it) },
            )
        } finally {
            sharesBusy = false
        }
    }

    private fun sha256Hex(bytes: ByteArray): String =
        java.security.MessageDigest.getInstance("SHA-256")
            .digest(bytes).joinToString("") { "%02x".format(it) }

    /** Device label for the slot's provenance — what wrote the backup. */
    private fun deviceLabel(): String =
        "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL}".trim()

    private fun appVersion(): String? =
        com.mova.BuildConfig.VERSION_NAME

    /** Spec 035 — refetches `status()` and rebuilds [streamStatuses]. The
     * account screen calls this on open; a failed fetch degrades to
     * cursor-only states, never blocks a pass. Signed-out → empty. */
    suspend fun refreshStreamStatuses() {
        val client = http ?: run { streamStatuses = emptyList(); return }
        client.status().onSuccess { lastStatusSnapshot = it }
        recomputeStreamStatuses(SyncBridge.getDataSource(appContext))
    }

    /** Gathers each stream's [SyncStreamInputs] from the cursor store, the
     * latest `status()` snapshot, the last pass's errors, and the data
     * source's unsent-row checks — then classifies (spec FR-03). Android has
     * no mutable dirty-stamp twin, so a table counts as ever-synced on its
     * watermarks or on any completed pass (`lastSyncAtMs > 0`). */
    private suspend fun recomputeStreamStatuses(local: SyncLocalDataSource?) {
        val errorsByStream = mutableMapOf<String, String>()
        for (entry in lastErrors) {
            val table = SyncStreamClassifier.errorTable(entry) ?: continue
            val sid = SyncStreamCatalog.streamIdFor(table) ?: continue
            if (sid !in errorsByStream) errorsByStream[sid] = entry
        }
        val serverByTable = (lastStatusSnapshot?.tables ?: emptyList())
            .associateBy { it.table }
        val out = mutableListOf<SyncStreamStatus>()
        for (stream in SyncStreamCatalog.all) {
            val inputs = SyncStreamInputs()
            var rows = 0L
            var sawSnapshot = false
            for (table in stream.tables) {
                val highwater = cursors.getHighwater(table)
                if (highwater > inputs.pullHighwater) inputs.pullHighwater = highwater
                if (highwater > 0 || cursors.getUploadWatermark(table) > 0 || lastSyncAtMs > 0) {
                    inputs.everSynced = true
                }
                serverByTable[table]?.let { server ->
                    sawSnapshot = true
                    rows += server.count
                    if (server.lastUpdatedAt > (inputs.serverUpdatedAt ?: 0)) {
                        inputs.serverUpdatedAt = server.lastUpdatedAt
                    }
                }
                if (local != null && runCatching { local.hasUnsyncedRows(table) }.getOrDefault(false)) {
                    inputs.hasPendingUpload = true
                }
            }
            if (sawSnapshot) inputs.serverRows = rows
            inputs.error = errorsByStream[stream.id]
            out += SyncStreamClassifier.classify(stream.id, inputs)
        }
        streamStatuses = out
    }

    // MARK: - Internals

    /** The demo tier has no accounts: its store is 120 synthetic days that must never reach the
     *  hosted backend. Every auth entry point fails with this honest message — the sign-in UI is
     *  hidden in that build too, so reaching it means a caller went around the UI, and "no" is
     *  still the right answer. */
    private fun demoBlocked(): String? =
        "Accounts aren't available in the demo build.".takeIf { BuildConfig.ENABLE_DEMO }

    private fun clientForAuth(): SyncHttpClient? {
        http?.let { return it }
        val url = serverUrl.trim()
        if (!url.startsWith("http://") && !url.startsWith("https://")) return null
        val client = SyncHttpClient(auth, SyncConfig(serverUrl = url))
        http = client
        return client
    }

    private fun rebuildClient() {
        http = null
        clientForAuth()
    }

    private fun resetSession() {
        auth.clear()
        cursors.clear()
        http = null
        signedIn = false
        email = null
        displayName = null
        emailVerified = false
        authProviders = emptyList()
        lastUploaded = null
        lastPulled = null
        lastErrorCount = 0
        lastErrors = emptyList()
        streamStatuses = emptyList()
        lastStatusSnapshot = null
        profileConfirmed = null
        restoreProgress.clear()
        restore = RestoreSnapshot.EMPTY
        restoredNotice = null
        serverBackup = null
        serverBackupBusy = false
        shares = emptyList()
        sharesBusy = false
        cancelWorker()
    }

    private fun friendly(error: Throwable): String {
        val msg = error.message ?: return "Something went wrong. Try again."
        return when {
            msg.startsWith("HTTP 401") -> "Wrong email or password."
            msg.startsWith("HTTP ") -> msg.removePrefix("HTTP ").substringAfter(": ", msg)
            error is java.io.IOException -> "Couldn't reach the server. Check the address and your connection."
            else -> msg
        }
    }

    companion object {
        private const val KEY_LAST_SYNC = "last_sync_at"

        /** Shared instance for the process — the account screen and any
         * background trigger both act on the same session. */
        @Volatile private var shared: HostedSyncController? = null
        fun shared(context: Context): HostedSyncController =
            shared ?: synchronized(this) {
                shared ?: HostedSyncController(context).also { shared = it }
            }
    }
}
