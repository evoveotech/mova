package com.mova.sync

import org.json.JSONArray
import org.json.JSONObject

// MARK: - Unified profile document + merge (docs/proposals/unified-profile-sync.md)
//
// The body profile (DOB, sex, weight, height, waist, HRmax override, HR-zone
// thresholds, manual steps coefficient) rides the hosted-sync account as a new
// `user_profile` document so it follows the user across devices. On-device the
// same fields stay in `ProfileStore` (SharedPreferences) — the app works fully
// offline with no account.
//
// PARITY CONTRACT: `ProfileMerge.merge` is a pure function whose output must be
// byte-identical to the Swift `ProfileMerge` twin — same field keys, same
// per-field last-write-wins rule, same tie-break (ties and absent timestamps
// keep LOCAL), same output document. The §5.1 case matrix is pinned by
// `ProfileMergeTest` with the identical expectations the Swift side produces.

/** The eight synced body-profile fields — §3.2 wire shape. Null = field absent
 *  (the side never had it). `waistCm`/`hrMaxOverride`/`stepsManualCoefficient`
 *  use `0` = unset, matching `ProfileStore`. `hrZoneThresholds` empty list =
 *  conventional %HRmax zones; absent = never set. */
data class ProfileFields(
    /** ISO-8601 `YYYY-MM-DD`, no timezone. */
    val dateOfBirth: String? = null,
    /** "male" | "female" | "nonbinary". */
    val sex: String? = null,
    val weightKg: Double? = null,
    val heightCm: Double? = null,
    /** 0 = unset. */
    val waistCm: Double? = null,
    /** 0 = automatic (Tanaka). */
    val hrMaxOverride: Int? = null,
    /** 5 personalized inclusive zone lower bounds in BPM; [] = conventional zones. */
    val hrZoneThresholds: List<Int>? = null,
    /** 0 = auto-fit. */
    val stepsManualCoefficient: Double? = null,
    val dayCycleMode: String? = null,
) {
    /** Field value by canonical wire key; null for absent fields AND unknown keys. */
    fun value(key: String): Any? = when (key) {
        KEY_DATE_OF_BIRTH -> dateOfBirth
        KEY_SEX -> sex
        KEY_WEIGHT_KG -> weightKg
        KEY_HEIGHT_CM -> heightCm
        KEY_WAIST_CM -> waistCm
        KEY_HR_MAX_OVERRIDE -> hrMaxOverride
        KEY_HR_ZONE_THRESHOLDS -> hrZoneThresholds
        KEY_STEPS_MANUAL_COEFFICIENT -> stepsManualCoefficient
        KEY_DAY_CYCLE -> dayCycleMode
        else -> null
    }

    /** Returns a copy with [key] set to [value] (null clears it). Unknown keys are no-ops. */
    @Suppress("UNCHECKED_CAST")   // key fixes the value type — the casts are safe by construction
    fun with(key: String, value: Any?): ProfileFields = when (key) {
        KEY_DATE_OF_BIRTH -> copy(dateOfBirth = value as? String)
        KEY_SEX -> copy(sex = value as? String)
        KEY_WEIGHT_KG -> copy(weightKg = value as? Double)
        KEY_HEIGHT_CM -> copy(heightCm = value as? Double)
        KEY_WAIST_CM -> copy(waistCm = value as? Double)
        KEY_HR_MAX_OVERRIDE -> copy(hrMaxOverride = value as? Int)
        KEY_HR_ZONE_THRESHOLDS -> copy(hrZoneThresholds = value as? List<Int>)
        KEY_STEPS_MANUAL_COEFFICIENT -> copy(stepsManualCoefficient = value as? Double)
        KEY_DAY_CYCLE -> copy(dayCycleMode = value as? String)
        else -> this
    }

    /** `fields` JSON object — only present fields are written. */
    fun toJson(): JSONObject = JSONObject().apply {
        dateOfBirth?.let { put(KEY_DATE_OF_BIRTH, it) }
        sex?.let { put(KEY_SEX, it) }
        weightKg?.let { put(KEY_WEIGHT_KG, it) }
        heightCm?.let { put(KEY_HEIGHT_CM, it) }
        waistCm?.let { put(KEY_WAIST_CM, it) }
        hrMaxOverride?.let { put(KEY_HR_MAX_OVERRIDE, it) }
        hrZoneThresholds?.let { list ->
            put(KEY_HR_ZONE_THRESHOLDS, JSONArray().apply { list.forEach { put(it) } })
        }
        stepsManualCoefficient?.let { put(KEY_STEPS_MANUAL_COEFFICIENT, it) }
        dayCycleMode?.let { put(KEY_DAY_CYCLE, it) }
    }

    companion object {
        const val KEY_DATE_OF_BIRTH = "dateOfBirth"
        const val KEY_SEX = "sex"
        const val KEY_WEIGHT_KG = "weightKg"
        const val KEY_HEIGHT_CM = "heightCm"
        const val KEY_WAIST_CM = "waistCm"
        const val KEY_HR_MAX_OVERRIDE = "hrMaxOverride"
        const val KEY_HR_ZONE_THRESHOLDS = "hrZoneThresholds"
        const val KEY_STEPS_MANUAL_COEFFICIENT = "stepsManualCoefficient"
        const val KEY_DAY_CYCLE = "dayCycleMode"

        /** Canonical field keys in stable order — identical on Swift. */
        val ALL_KEYS: List<String> = listOf(
            KEY_DATE_OF_BIRTH, KEY_SEX, KEY_WEIGHT_KG, KEY_HEIGHT_CM, KEY_WAIST_CM,
            KEY_HR_MAX_OVERRIDE, KEY_HR_ZONE_THRESHOLDS, KEY_STEPS_MANUAL_COEFFICIENT, KEY_DAY_CYCLE,
        )

        fun parse(json: JSONObject): ProfileFields = ProfileFields(
            dateOfBirth = json.optString(KEY_DATE_OF_BIRTH).ifBlank { null },
            sex = json.optString(KEY_SEX).ifBlank { null },
            weightKg = if (json.has(KEY_WEIGHT_KG)) json.optDouble(KEY_WEIGHT_KG) else null,
            heightCm = if (json.has(KEY_HEIGHT_CM)) json.optDouble(KEY_HEIGHT_CM) else null,
            waistCm = if (json.has(KEY_WAIST_CM)) json.optDouble(KEY_WAIST_CM) else null,
            hrMaxOverride = if (json.has(KEY_HR_MAX_OVERRIDE)) json.optInt(KEY_HR_MAX_OVERRIDE) else null,
            hrZoneThresholds = json.optJSONArray(KEY_HR_ZONE_THRESHOLDS)?.let { arr ->
                (0 until arr.length()).map { arr.getInt(it) }
            },
            stepsManualCoefficient =
                if (json.has(KEY_STEPS_MANUAL_COEFFICIENT)) json.optDouble(KEY_STEPS_MANUAL_COEFFICIENT) else null,
            dayCycleMode = json.optString(KEY_DAY_CYCLE).takeIf { it == "midnight" || it == "sleep_onset" },
        )
    }
}

/** The `user_profile` document in both directions of `GET|PUT /api/v1/profile` —
 *  `{"fields":{…}, "fieldTimestamps":{…}, "updatedAt":…}`. */
data class ProfileDocument(
    val fields: ProfileFields = ProfileFields(),
    /** Per-field client wall-clock epoch ms of that field's last edit. Absent key = epoch 0. */
    val fieldTimestamps: Map<String, Long> = emptyMap(),
    /** The document's max field timestamp. */
    val updatedAt: Long = 0L,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("fields", fields.toJson())
        put("fieldTimestamps", JSONObject().apply {
            fieldTimestamps.forEach { (k, v) -> put(k, v) }
        })
        put("updatedAt", updatedAt)
    }

    companion object {
        fun parse(json: JSONObject): ProfileDocument {
            val tsObj = json.optJSONObject("fieldTimestamps")
            val ts = mutableMapOf<String, Long>()
            tsObj?.keys()?.forEach { k -> ts[k] = tsObj.optLong(k, 0L) }
            return ProfileDocument(
                fields = json.optJSONObject("fields")?.let(ProfileFields::parse) ?: ProfileFields(),
                fieldTimestamps = ts,
                updatedAt = json.optLong("updatedAt", 0L),
            )
        }
    }
}

/** Pure per-field last-write-wins merge — §3.3 / §5.1, byte-identical to the Swift twin. */
object ProfileMerge {

    /**
     * For each known field independently:
     * ```
     * if remoteTs > localTs → take remote value + remoteTs
     * else                  → keep local value + localTs   (ties and absent timestamps keep local)
     * ```
     * An absent VALUE on a side means that side never had the field (effective
     * timestamp 0): a remote-only field fills in from remote even with no
     * timestamp contest; a local-only field is simply kept. Ties and absent
     * timestamps keep local — the device is never forced to accept a server
     * value blindly (§2 local authority). Arrays/strings merge as whole-field
     * values, never element-wise (a winning `hrZoneThresholds` of `[]` replaces
     * the local array — that's how "zones turned off" propagates, since an
     * absent value can never win). The returned `fieldTimestamps` carry the
     * winning side's timestamp per present field — including an explicit `0`
     * for an untimestamped winner (the Swift twin emits the key either way, and
     * the wire shape must be identical). `updatedAt` is their max.
     */
    fun merge(local: ProfileDocument, remote: ProfileDocument): ProfileDocument {
        var mergedFields = ProfileFields()
        val mergedTs = LinkedHashMap<String, Long>()
        for (key in ProfileFields.ALL_KEYS) {
            val localValue = local.fields.value(key)
            val remoteValue = remote.fields.value(key)
            // An absent value contributes no timestamp — it never "wins" a contest.
            val localTs = if (localValue == null) 0L else (local.fieldTimestamps[key] ?: 0L)
            val remoteTs = if (remoteValue == null) 0L else (remote.fieldTimestamps[key] ?: 0L)
            if (remoteValue != null && (localValue == null || remoteTs > localTs)) {
                // Remote is newer — or the field never existed locally (remote fills).
                mergedFields = mergedFields.with(key, remoteValue)
                mergedTs[key] = remoteTs
            } else if (localValue != null) {
                // Local newer, tie, remote absent, or remote untimestamped: local keeps.
                mergedFields = mergedFields.with(key, localValue)
                mergedTs[key] = localTs
            }
        }
        return ProfileDocument(
            fields = mergedFields,
            fieldTimestamps = mergedTs,
            updatedAt = mergedTs.values.maxOrNull() ?: 0L,
        )
    }
}

/**
 * One profile-sync pass, shared by `HostedSyncController.syncNow`, the
 * post-sign-in hook, and `SyncWorker` (§4):
 *
 * `GET /api/v1/profile` → merge vs the local ProfileStore export → apply
 * winners → `PUT` the merged document. No remote doc (404) → the merge is the
 * local profile and the PUT is the first-device bootstrap. A failed GET returns
 * null with the local store untouched; a failed PUT still leaves the merged
 * winners applied (self-heals next pass). Never throws into the data-sync pass
 * or sign-in.
 */
object ProfileSync {

    /**
     * Returns the merge-resolved document, or null when the server was unreachable
     * or the session changed mid-cycle. Mirrors the Swift
     * `HostedProfileSync.syncNow` cycle exactly: a 404 fetches as an empty
     * document so the PUT bootstraps the first device. The server owns ties;
     * newer edits made during the PUT still win.
     *
     * Session binding (spec 022 FR-05): the account id is captured up front and
     * re-verified before each apply/PUT — the same `auth.isConfigured` +
     * `userId` guards the Swift twin runs, so a sign-out or account switch
     * mid-cycle can never apply or push a merge under a dead session.
     */
    suspend fun syncOnce(
        http: SyncHttpClient,
        store: com.mova.ui.ProfileStore,
        auth: SyncAuthManager,
    ): ProfileDocument? {
        val accountId = auth.userId
        val remote = http.fetchProfile().getOrElse { return null } ?: ProfileDocument()
        if (!auth.isConfigured || auth.userId != accountId) return null
        val merged = ProfileMerge.merge(store.exportProfileDocument(), remote)
        // Apply the winners BEFORE pushing so a failed PUT still leaves the
        // locally-correct values on-device (self-heals on the next pass).
        store.applyMergedProfileDocument(merged)
        // spec 036 FR-18: when the merge resolves to remote's own document, local had nothing
        // newer — the PUT would resend the server its own bytes on every pass. Skip it (and the
        // post-PUT reconcile, which is a no-op without a PUT response). Swift twin:
        // `HostedProfileSync.syncNow`'s `merged != remote` guard.
        if (merged == remote) return merged
        val stored = http.putProfile(merged).getOrNull() ?: return null
        if (!auth.isConfigured || auth.userId != accountId) return null
        val resolved = ProfileMerge.merge(stored, store.exportProfileDocument())
        store.applyMergedProfileDocument(resolved)
        return resolved
    }
}
