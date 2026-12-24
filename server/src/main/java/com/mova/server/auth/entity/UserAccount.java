package com.mova.server.auth.entity;

import jakarta.persistence.*;
import lombok.*;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "user_account")
@Getter @Setter
@NoArgsConstructor @AllArgsConstructor
@Builder
public class UserAccount {

    @Id
    @GeneratedValue
    private UUID id;

    @Column(unique = true, nullable = false)
    private String email;

    private String passwordHash;

    private String displayName;

    private String status;           // ACTIVE, SUSPENDED, BANNED, DELETED

    private Instant emailVerifiedAt; // NULL until mailbox control is proven

    private java.time.Instant deletedAt;

    private java.time.Instant suspendedAt;

    private String suspendedReason;

    // Legal consent record (GDPR Art 9(2)(a) / Art 7): which text was accepted,
    // the minimum-age attestation, and the server-side acceptance timestamp.
    private String termsVersion;

    private String privacyVersion;

    private Boolean ageAttested;

    private Instant consentedAt;

    @Column(name = "created_at", updatable = false)
    private Instant createdAt;

    @Column(name = "updated_at")
    private Instant updatedAt;

    @PrePersist
    void prePersist() {
        createdAt = Instant.now();
        updatedAt = Instant.now();
        if (status == null) status = "ACTIVE";
    }

    @PreUpdate
    void preUpdate() {
        updatedAt = Instant.now();
    }
}
