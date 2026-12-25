package com.mova.server.profile.service;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.mova.server.profile.dto.ProfileDocument;
import com.mova.server.profile.repository.UserProfileRepository;
import com.mova.server.security.crypto.EnvelopeEncryptionService;
import lombok.RequiredArgsConstructor;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.Optional;
import java.util.UUID;

/**
 * Unified-profile service (docs/proposals/unified-profile-sync.md §3.2/§3.3).
 *
 * <p>The document is envelope-encrypted at rest (per-user DEK, V12 path) —
 * the client always sees plaintext over TLS; the column never holds it.
 * {@link #put} validates the incoming document, loads the stored one, applies
 * the per-field LWW merge ({@link ProfileMerger}: stored doc = "local",
 * incoming = "remote"), persists the merged document, and returns it.
 */
@Service
@RequiredArgsConstructor
public class ProfileService {

    private final UserProfileRepository repo;
    private final EnvelopeEncryptionService envelope;
    private final ObjectMapper mapper;

    /** The decrypted document, or empty when the user has never stored one. */
    public Optional<ProfileDocument> get(UUID userId) {
        return repo.findPayload(userId).map(ct -> readStored(userId, ct));
    }

    /** Validates, merges (per-field LWW) and persists; returns the merged doc. */
    @Transactional
    public ProfileDocument put(UUID userId, JsonNode body) {
        ProfileDocument remote = ProfileDocumentValidator.validate(body);
        repo.lockAccount(userId);
        ProfileDocument local = repo.findPayload(userId)
                .map(ct -> readStored(userId, ct))
                .orElse(null);
        ProfileDocument merged = ProfileMerger.merge(local, remote);
        repo.upsert(userId, envelope.encrypt(userId, serialize(merged)));
        return merged;
    }

    private ProfileDocument readStored(UUID userId, byte[] ciphertext) {
        try {
            return mapper.readValue(envelope.decrypt(userId, ciphertext), ProfileDocument.class);
        } catch (Exception e) {
            throw new IllegalStateException("Failed to read stored profile for user " + userId, e);
        }
    }

    private byte[] serialize(ProfileDocument doc) {
        try {
            return mapper.writeValueAsBytes(doc);
        } catch (Exception e) {
            throw new IllegalStateException("Failed to serialize profile document", e);
        }
    }
}
