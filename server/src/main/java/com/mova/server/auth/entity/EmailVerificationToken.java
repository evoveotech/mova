package com.mova.server.auth.entity;

import jakarta.persistence.*;
import lombok.*;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "email_verification_token")
@Getter @Setter
@NoArgsConstructor @AllArgsConstructor
@Builder
public class EmailVerificationToken {

    @Id
    @GeneratedValue
    private UUID id;

    @Column(name = "user_id", nullable = false)
    private UUID userId;

    /** SHA-256 hex of the 6-digit code the user types in-app. */
    @Column(name = "code_hash", nullable = false)
    private String codeHash;

    /** SHA-256 hex of the random token carried by the verify link. */
    @Column(name = "link_hash", nullable = false)
    private String linkHash;

    @Column(name = "expires_at", nullable = false)
    private Instant expiresAt;

    private int attempts;

    private Instant consumedAt;

    @Column(name = "created_at", updatable = false)
    private Instant createdAt;

    @PrePersist
    void prePersist() {
        createdAt = Instant.now();
    }
}
