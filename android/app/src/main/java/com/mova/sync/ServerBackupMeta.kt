package com.mova.sync

import org.json.JSONObject

/**
 * `GET /api/v1/backup/meta` payload (spec 038): metadata for the account's
 * single server-side .movabak slot. `uploadedAt` is epoch milliseconds — the
 * same convention the sync highwater marks use.
 * Swift twin: `ServerBackupMeta` (Strand/Sync/ServerBackupMeta.swift).
 */
data class ServerBackupMeta(
    val bytes: Long,
    val sha256: String,
    val uploadedAt: Long,
    val deviceLabel: String?,
    val appVersion: String?,
) {
    companion object {
        fun parse(json: JSONObject): ServerBackupMeta = ServerBackupMeta(
            bytes = json.getLong("bytes"),
            sha256 = json.getString("sha256"),
            uploadedAt = json.getLong("uploadedAt"),
            deviceLabel = json.optString("deviceLabel").takeIf { it.isNotBlank() },
            appVersion = json.optString("appVersion").takeIf { it.isNotBlank() },
        )
    }
}
