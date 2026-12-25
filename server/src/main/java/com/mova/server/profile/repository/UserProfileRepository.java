package com.mova.server.profile.repository;

import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.util.Optional;
import java.util.UUID;

/**
 * Persistence for {@code user_profile} (V18) — one envelope-encrypted profile
 * document per account. JdbcTemplate-based, matching the sync path: the
 * {@code user_id} filter plus the RLS tenant policy give the per-user
 * isolation, and the payload leaves/enters this class only as ciphertext.
 */
@Repository
@RequiredArgsConstructor
public class UserProfileRepository {

    private final JdbcTemplate jdbc;

    /**
     * Serializes {@code PUT /api/v1/profile} merges per account (spec 022 FR-04).
     * The read-merge-upsert in {@code ProfileService.put} is not atomic on its
     * own: under read-committed isolation two devices editing different fields
     * can merge against the same stored document, and the second upsert drops
     * the first's field. Locking the owning {@code user_account} row
     * (RLS-excluded, always present for an authenticated caller) makes the whole
     * merge transaction-serial per user — including the first-write race where
     * no {@code user_profile} row exists yet. Different users take different row
     * locks and never block each other.
     */
    public void lockAccount(UUID userId) {
        jdbc.query("SELECT 1 FROM user_account WHERE id = ? FOR UPDATE",
                rs -> null, userId);
    }

    /** The encrypted document, or empty when the user has never stored one. */
    public Optional<byte[]> findPayload(UUID userId) {
        return Optional.ofNullable(jdbc.query(
                "SELECT payload_encrypted FROM user_profile WHERE user_id = ?",
                rs -> rs.next() ? rs.getBytes("payload_encrypted") : null,
                userId));
    }

    /** Single-row upsert; bumps updated_at on every write. */
    public void upsert(UUID userId, byte[] payload) {
        jdbc.update(
                "INSERT INTO user_profile (user_id, payload_encrypted) VALUES (?, ?) "
                        + "ON CONFLICT (user_id) DO UPDATE SET "
                        + "payload_encrypted = EXCLUDED.payload_encrypted, updated_at = now()",
                userId, payload);
    }
}
