package com.noop.server.security.crypto;

/**
 * Key management abstraction for envelope encryption. The KEK (key-encryption
 * key) lives in a KMS and never leaves it; only wrapped/unwrapped DEKs cross the
 * boundary.
 *
 * <p>Implementations:
 * <ul>
 *   <li>{@link EnvKeyManagementService} — dev/self-hosted: the KEK is a master key
 *       supplied via the {@code noop.encryption.master-key} environment variable.</li>
 *   <li>Production: an AWS KMS / GCP KMS / HashiCorp Vault implementation that
 *       performs the wrap/unwrap inside the KMS (the master key never reaches the
 *       application memory in plaintext).</li>
 * </ul>
 */
public interface KeyManagementService {

    /** Wraps (encrypts) a DEK with the KEK. Returns the wrapped DEK bytes. */
    byte[] wrapDek(byte[] dek);

    /** Unwraps (decrypts) a wrapped DEK using the KEK. Returns the plaintext DEK. */
    byte[] unwrapDek(byte[] wrappedDek);

    /** The current KEK version, used to support key rotation. */
    int kekVersion();
}
