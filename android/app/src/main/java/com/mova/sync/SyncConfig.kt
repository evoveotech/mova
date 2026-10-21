package com.mova.sync

/**
 * Configuration for the opt-in hosted sync client. The server URL and auth
 * tokens are stored in [SyncAuthManager] (EncryptedSharedPreferences). This
 * object holds the non-secret configuration.
 *
 * Sync is strictly opt-in: if no server URL or tokens are configured, the sync
 * client is dormant and never interferes with the BLE strap path or local
 * features (local-first, per [docs/SCOPE.md] and [docs/SYNC_PROTOCOL.md]).
 */
data class SyncConfig(
    /** Base URL of the MOVA hosted backend, e.g. "https://sync.mova.app". No trailing slash. */
    val serverUrl: String,
    /** Sync protocol version sent as the `MOVA-Sync-Version` header. */
    val protocolVersion: String = "1.0",
    /** Max rows per upload batch (server enforces 5,000). */
    val maxBatchSize: Int = 5_000,
    /** Default pull page size (server max 5,000). */
    val defaultPageSize: Int = 1_000,
    /** Connect/read/write timeouts in seconds. */
    val timeoutSeconds: Long = 15,
)

object SyncProtocol {
    const val VERSION_HEADER = "MOVA-Sync-Version"
    const val VERSION = "1.0"
    const val MAX_BATCH_SIZE = 5_000
    const val MAX_PAGE_SIZE = 5_000
    const val DEFAULT_PAGE_SIZE = 1_000
}
