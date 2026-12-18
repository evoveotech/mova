package com.mova.sync

import android.content.Context
import androidx.security.crypto.EncryptedSharedPreferences
import androidx.security.crypto.MasterKey

/**
 * Stores per-table pull highwater marks (the last `upTo` value from each
 * successful pull). Used as the `since` parameter for the next incremental
 * pull. Stored in EncryptedSharedPreferences so the cursor is not visible in
 * plain SharedPreferences.
 */
class SyncCursorStore(context: Context) {

    private val prefs = EncryptedSharedPreferences.create(
        context,
        "mova_sync_cursors",
        MasterKey.Builder(context).setKeyScheme(MasterKey.KeyScheme.AES256_GCM).build(),
        EncryptedSharedPreferences.PrefKeyEncryptionScheme.AES256_SIV,
        EncryptedSharedPreferences.PrefValueEncryptionScheme.AES256_GCM,
    )

    /** Returns the last `upTo` for the table, or 0 for a full pull. */
    fun getHighwater(table: String): Long = prefs.getLong("hw_$table", 0L)

    /** Sets the last `upTo` for the table after a successful pull. */
    fun setHighwater(table: String, upTo: Long) {
        prefs.edit().putLong("hw_$table", upTo).apply()
    }

    /** Clears all highwater marks (called on account switch or deletion). */
    fun clear() = prefs.edit().clear().apply()
}
