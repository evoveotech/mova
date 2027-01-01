package com.mova.server.sync.service;

import com.mova.server.common.SecurityUtils;
import com.mova.server.security.crypto.EnvelopeEncryptionService;
import com.mova.server.sync.dto.ServerBackupMeta;
import lombok.RequiredArgsConstructor;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Server-side .movabak backup slot (spec 038).
 *
 * One opaque whole-database backup blob per account. The payload the client
 * sends is the plaintext .movabak ZIP over TLS; it is envelope-encrypted under
 * the caller's per-user DEK before storage — the same at-rest protection the
 * sync bytea payloads get (ADR-015). The stored sha256 is of the PLAINTEXT
 * bytes so a download can be integrity-checked after decryption.
 */
@Service
@RequiredArgsConstructor
public class BackupService {

    private final JdbcTemplate jdbc;
    private final EnvelopeEncryptionService envelope;

    @Value("${mova.backup.max-bytes:536870912}")
    private long maxBytes;

    /** 422 — the sent body doesn't hash to the advertised sha256. */
    public static class ShaMismatchException extends RuntimeException {
        public ShaMismatchException(String message) { super(message); }
    }

    /** 413 — the body exceeds mova.backup.max-bytes. */
    public static class BackupTooLargeException extends RuntimeException {
        public BackupTooLargeException(String message) { super(message); }
    }

    /** 404 — no slot exists for this account. */
    public static class NoBackupException extends RuntimeException {
        public NoBackupException(String message) { super(message); }
    }

    // == Write ==

    @Transactional
    public ServerBackupMeta put(byte[] body, String advertisedSha256,
                                String deviceLabel, String appVersion) {
        UUID userId = SecurityUtils.currentUserId();
        if (body == null) body = new byte[0];
        if (body.length == 0) {
            throw new IllegalArgumentException("Backup body is empty");
        }
        if (body.length > maxBytes) {
            throw new BackupTooLargeException(
                    "Backup too large: " + body.length + " > " + maxBytes);
        }

        // The hash we store is of the bytes we received — computed here, never
        // trusted from the client. A sent header that disagrees means the body
        // was corrupted in transit (or the client hashed something else): 422.
        String actual = sha256Hex(body);
        if (advertisedSha256 != null
                && !advertisedSha256.equalsIgnoreCase(actual)) {
            throw new ShaMismatchException(
                    "Body sha256 does not match X-Mova-Backup-Sha256 header");
        }

        byte[] encrypted = envelope.encrypt(userId, body);
        jdbc.update("""
                INSERT INTO user_backup
                    (user_id, payload, payload_sha256, payload_bytes,
                     device_label, app_version, uploaded_at)
                VALUES (?, ?, ?, ?, ?, ?, now())
                ON CONFLICT (user_id) DO UPDATE SET
                    payload = EXCLUDED.payload,
                    payload_sha256 = EXCLUDED.payload_sha256,
                    payload_bytes = EXCLUDED.payload_bytes,
                    device_label = EXCLUDED.device_label,
                    app_version = EXCLUDED.app_version,
                    uploaded_at = now()
                """, userId, encrypted, actual, (long) body.length,
                deviceLabel, appVersion);
        return metaOrNull(userId);
    }

    // == Read ==

    /** Slot metadata, or null when the account has no slot. */
    public ServerBackupMeta metaOrNull() {
        return metaOrNull(SecurityUtils.currentUserId());
    }

    private ServerBackupMeta metaOrNull(UUID userId) {
        List<ServerBackupMeta> rows = jdbc.query("""
                SELECT payload_bytes, payload_sha256, uploaded_at,
                       device_label, app_version
                FROM user_backup WHERE user_id = ?
                """, (rs, i) -> new ServerBackupMeta(
                        rs.getLong("payload_bytes"),
                        rs.getString("payload_sha256"),
                        rs.getTimestamp("uploaded_at").toInstant().toEpochMilli(),
                        rs.getString("device_label"),
                        rs.getString("app_version")),
                userId);
        return rows.isEmpty() ? null : rows.get(0);
    }

    /** Decrypted slot payload, integrity-verified against the stored sha. */
    public byte[] download() {
        UUID userId = SecurityUtils.currentUserId();
        List<Map<String, Object>> rows = jdbc.queryForList(
                "SELECT payload, payload_sha256 FROM user_backup WHERE user_id = ?",
                userId);
        if (rows.isEmpty()) {
            throw new NoBackupException("No server backup exists");
        }
        byte[] encrypted = (byte[]) rows.get(0).get("payload");
        String storedSha = (String) rows.get(0).get("payload_sha256");
        byte[] plain = envelope.decrypt(userId, encrypted);
        // Defense-in-depth: a bit-rot/tamper check on the stored copy itself —
        // never serve bytes that fail the hash the upload recorded.
        if (!sha256Hex(plain).equalsIgnoreCase(storedSha)) {
            throw new IllegalStateException("Stored backup failed integrity check");
        }
        return plain;
    }

    // == Delete ==

    /** Idempotent: deleting a non-existent slot is a no-op. */
    public void delete() {
        jdbc.update("DELETE FROM user_backup WHERE user_id = ?",
                SecurityUtils.currentUserId());
    }

    private static String sha256Hex(byte[] body) {
        try {
            return HexFormat.of()
                    .formatHex(MessageDigest.getInstance("SHA-256").digest(body));
        } catch (NoSuchAlgorithmException e) {
            throw new IllegalStateException(e);
        }
    }
}
