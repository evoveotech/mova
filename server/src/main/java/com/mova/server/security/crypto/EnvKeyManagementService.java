package com.noop.server.security.crypto;

import jakarta.annotation.PostConstruct;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.context.annotation.Profile;
import org.springframework.stereotype.Service;

import javax.crypto.Cipher;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;

/**
 * Dev / self-hosted {@link KeyManagementService}: the KEK is derived from a
 * master key supplied via the {@code noop.encryption.master-key} environment
 * variable (a 256-bit key, base64- or hex-encoded, or a passphrase that is
 * SHA-256'd to a 32-byte key). Wrap/unwrap use AES-256-GCM.
 *
 * <p>This is the fallback bean; a production deployment provides a real
 * {@code KeyManagementService} bean backed by AWS KMS / GCP KMS / Vault, which
 * replaces this one via {@code @ConditionalOnMissingBean}.
 *
 * <p><b>Security note:</b> in this dev impl the KEK material is held in
 * application memory. That is acceptable for a self-hosted single-node deploy
 * but is NOT the production posture — production must keep the KEK in the KMS
 * and perform wrap/unwrap there. See ADR-015.
 */
@Service
@Profile("!kms")
@Slf4j
public class EnvKeyManagementService implements KeyManagementService {

    private static final String TRANSFORM = "AES/GCM/NoPadding";
    private static final int GCM_TAG_BITS = 128;
    private static final int IV_BYTES = 12;

    private final String masterKeyRaw;
    private SecretKeySpec kek;
    private final SecureRandom random = new SecureRandom();

    public EnvKeyManagementService(@Value("${noop.encryption.master-key:}") String masterKeyRaw) {
        this.masterKeyRaw = masterKeyRaw;
    }

    @PostConstruct
    void init() {
        byte[] keyBytes;
        if (masterKeyRaw == null || masterKeyRaw.isBlank()) {
            // Dev default: a deterministic throwaway key so local/test runs work without
            // configuration. Production MUST set noop.encryption.master-key (or supply a
            // KMS bean). This is logged loudly at startup.
            log.warn("noop.encryption.master-key not set — using insecure dev default. "
                    + "DO NOT use in production; configure a KMS-backed KeyManagementService.");
            keyBytes = sha256("noop-dev-kek-do-not-use-in-production".getBytes(StandardCharsets.UTF_8));
        } else {
            keyBytes = decodeKey(masterKeyRaw);
        }
        this.kek = new SecretKeySpec(keyBytes, "AES");
    }

    @Override
    public byte[] wrapDek(byte[] dek) {
        return gcmCrypt(Cipher.ENCRYPT_MODE, dek);
    }

    @Override
    public byte[] unwrapDek(byte[] wrappedDek) {
        return gcmCrypt(Cipher.DECRYPT_MODE, wrappedDek);
    }

    @Override
    public int kekVersion() {
        return 1;
    }

    private byte[] gcmCrypt(int mode, byte[] input) {
        try {
            Cipher cipher = Cipher.getInstance(TRANSFORM);
            if (mode == Cipher.ENCRYPT_MODE) {
                byte[] iv = new byte[IV_BYTES];
                random.nextBytes(iv);
                cipher.init(Cipher.ENCRYPT_MODE, kek, new GCMParameterSpec(GCM_TAG_BITS, iv));
                byte[] ct = cipher.doFinal(input);
                // prepend IV
                byte[] out = new byte[iv.length + ct.length];
                System.arraycopy(iv, 0, out, 0, iv.length);
                System.arraycopy(ct, 0, out, iv.length, ct.length);
                return out;
            } else {
                byte[] iv = Arrays.copyOfRange(input, 0, IV_BYTES);
                byte[] ct = Arrays.copyOfRange(input, IV_BYTES, input.length);
                cipher.init(Cipher.DECRYPT_MODE, kek, new GCMParameterSpec(GCM_TAG_BITS, iv));
                return cipher.doFinal(ct);
            }
        } catch (Exception e) {
            throw new IllegalStateException("KEK wrap/unwrap failed", e);
        }
    }

    private static byte[] decodeKey(String raw) {
        String trimmed = raw.trim();
        // Try base64 first (32 bytes), then hex (64 chars), else SHA-256 the passphrase.
        try {
            byte[] b64 = java.util.Base64.getDecoder().decode(trimmed);
            if (b64.length == 32) return b64;
        } catch (IllegalArgumentException ignored) { }
        if (trimmed.length() == 64 && trimmed.matches("[0-9a-fA-F]+")) {
            return HexFormatCompat.parseHex(trimmed);
        }
        return sha256(trimmed.getBytes(StandardCharsets.UTF_8));
    }

    private static byte[] sha256(byte[] input) {
        try {
            return MessageDigest.getInstance("SHA-256").digest(input);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    // Minimal hex parser to avoid depending on HexFormat (Java 17+) edge cases.
    private static final class HexFormatCompat {
        static byte[] parseHex(String hex) {
            byte[] out = new byte[hex.length() / 2];
            for (int i = 0; i < out.length; i++) {
                out[i] = (byte) Integer.parseInt(hex.substring(2 * i, 2 * i + 2), 16);
            }
            return out;
        }
    }
}
