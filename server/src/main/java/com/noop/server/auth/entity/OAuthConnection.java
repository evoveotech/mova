package com.noop.server.auth.entity;

import jakarta.persistence.*;
import lombok.*;
import java.time.Instant;
import java.util.UUID;

@Entity
@Table(name = "oauth_connection",
       uniqueConstraints = @UniqueConstraint(columnNames = {"provider", "providerUserId"}))
@Getter @Setter
@NoArgsConstructor @AllArgsConstructor
@Builder
public class OAuthConnection {

    @Id
    @GeneratedValue
    private UUID id;

    @Column(name = "user_id", nullable = false)
    private UUID userId;

    @Column(nullable = false)
    private String provider; // "google" | "apple"

    @Column(name = "provider_user_id", nullable = false)
    private String providerUserId;

    @Column(name = "created_at", updatable = false)
    private Instant createdAt;

    @PrePersist
    void prePersist() {
        createdAt = Instant.now();
    }
}
