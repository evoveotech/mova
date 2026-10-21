package com.noop.server.security.crypto;

import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.UUID;

/**
 * Application-level envelope encryption for biometric payloads at rest.
 *
 * <p>Each user has a data-encryption key (DEK), generated lazily on first use,
 * wrapped by the KMS-managed KEK and stored in {@code user_encryption_key}. The
 * DEK is held in memory only for the duration of a request. Payloads are
 * encrypted with AES-256-GCM under the user's DEK; the IV is prepended to the
 * ciphertext.
 *
 * <p>This is transparent to the client: the server encrypts on write and
 * decrypts on read, so the (authenticated) client always sees plaintext over
 * the TLS wire. Per-user DEKs mean one user's key cannot decrypt another user's
 * payloads — the storage-layer encryption (TDE / volume encryption) is the
 * outer layer; this is the inner, per-tenant layer. See ADR-015.
 */
@Service
@RequiredArgsConstructor
@Slf4j
public class EnvelopeEncryptionService {

    private static final String TRANSFORM = "AES/GCM/NoPadding";
    private static final int GCM_TAG_BITS = 128;
    private static final int IV_BYTES = 12;
    private static final int DEK_BITS = 256;

    private final JdbcTemplate jdbc;
    private final KeyManagementService kms;
    private final SecureRandom random = new SecureRandom();

    /** Encrypts a plaintext payload under the user's DEK. Returns IV||ciphertext. */
    public byte[] encrypt(UUID userId, byte[] plaintext) {
        if (plaintext == null) return null;
        try {
            SecretKey dek = getDek(userId);
            byte[] iv = new byte[IV_BYTES];
            random.nextBytes(iv);
            Cipher cipher = Cipher.getInstance(TRANSFORM);
            cipher.init(Cipher.ENCRYPT_MODE, dek, new GCMParameterSpec(GCM_TAG_BITS, iv));
            byte[] ct = cipher.doFinal(plaintext);
            byte[] out = new byte[iv.length + ct.length];
            System.arraycopy(iv, 0, out, 0, iv.length);
            System.arraycopy(ct, 0, out, iv.length, ct.length);
            return out;
        } catch (Exception e) {
            throw new IllegalStateException("Envelope encryption failed for user " + userId, e);
        }
    }

    /** Decrypts an IV||ciphertext payload under the user's DEK. Returns plaintext. */
    public byte[] decrypt(UUID userId, byte[] ciphertext) {
        if (ciphertext == null) return null;
        try {
            SecretKey dek = getDek(userId);
            byte[] iv = Arrays.copyOfRange(ciphertext, 0, IV_BYTES);
            byte[] ct = Arrays.copyOfRange(ciphertext, IV_BYTES, ciphertext.length);
            Cipher cipher = Cipher.getInstance(TRANSFORM);
            cipher.init(Cipher.DECRYPT_MODE, dek, new GCMParameterSpec(GCM_TAG_BITS, iv));
            return cipher.doFinal(ct);
        } catch (Exception e) {
            throw new IllegalStateException("Envelope decryption failed for user " + userId, e);
        }
    }

    /** Lazily creates and persists a wrapped DEK for the user if none exists. */
    private SecretKey getDek(UUID userId) {
        byte[] wrapped = jdbc.query(
                "SELECT wrapped_dek FROM user_encryption_key WHERE user_id = ?",
                rs -> rs.next() ? rs.getBytes("wrapped_dek") : null,
                userId);
        byte[] dekBytes;
        if (wrapped == null) {
            dekBytes = generateDek();
            byte[] wrappedNow = kms.wrapDek(dekBytes);
            jdbc.update(
                    "INSERT INTO user_encryption_key (user_id, wrapped_dek, dek_iv, kek_version, algorithm) "
                            + "VALUES (?, ?, ?, ?, 'AES-256-GCM') "
                            + "ON CONFLICT (user_id) DO NOTHING",
                    userId, wrappedNow, new byte[IV_BYTES], kms.kekVersion());
            // Re-read in case of a race (ON CONFLICT DO NOTHING means another request won).
            wrapped = jdbc.query(
                    "SELECT wrapped_dek FROM user_encryption_key WHERE user_id = ?",
                    rs -> rs.next() ? rs.getBytes("wrapped_dek") : null,
                    userId);
            dekBytes = kms.unwrapDek(wrapped);
        } else {
            dekBytes = kms.unwrapDek(wrapped);
        }
        return new javax.crypto.spec.SecretKeySpec(dekBytes, "AES");
    }

    private byte[] generateDek() {
        try {
            KeyGenerator kg = KeyGenerator.getInstance("AES");
            kg.init(DEK_BITS);
            return kg.generateKey().getEncoded();
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }
}
