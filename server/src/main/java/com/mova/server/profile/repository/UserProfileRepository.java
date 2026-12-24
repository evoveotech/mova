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
