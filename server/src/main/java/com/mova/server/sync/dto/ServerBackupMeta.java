package com.mova.server.sync.dto;

import java.time.Instant;

/**
 * Metadata for the account's single server-side .movabak slot (spec 038).
 * `uploadedAt` is epoch milliseconds — the same numeric convention the sync
 * highwater marks use, so the clients can mirror-decode without date parsing.
 */
public record ServerBackupMeta(
        long bytes,
        String sha256,
        long uploadedAt,
        String deviceLabel,
        String appVersion
) {}
