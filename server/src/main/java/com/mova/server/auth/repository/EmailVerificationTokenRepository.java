package com.mova.server.auth.repository;

import com.mova.server.auth.entity.EmailVerificationToken;
import org.springframework.data.jpa.repository.JpaRepository;

import java.time.Instant;
import java.util.Optional;
import java.util.UUID;

public interface EmailVerificationTokenRepository extends JpaRepository<EmailVerificationToken, UUID> {

    Optional<EmailVerificationToken> findTopByUserIdAndConsumedAtIsNullOrderByCreatedAtDesc(UUID userId);

    Optional<EmailVerificationToken> findTopByUserIdOrderByCreatedAtDesc(UUID userId);

    Optional<EmailVerificationToken> findByLinkHash(String linkHash);

    long countByUserIdAndCreatedAtAfter(UUID userId, Instant after);
}
