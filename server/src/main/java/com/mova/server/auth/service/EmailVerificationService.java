package com.mova.server.auth.service;

import com.mova.server.auth.entity.EmailVerificationToken;
import com.mova.server.auth.entity.UserAccount;
import com.mova.server.auth.repository.EmailVerificationTokenRepository;
import com.mova.server.auth.repository.UserAccountRepository;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.time.Duration;
import java.time.Instant;
import java.util.HexFormat;
import java.util.Optional;

/**
 * Email ownership verification: a 6-digit code for in-app entry plus a random
 * link token, mailed together on registration and on resend. Both are stored
 * as SHA-256 hashes, single-use, expiring, and attempt-limited; issuing a new
 * one invalidates the previous.
 */
@Service
@RequiredArgsConstructor
@Slf4j
public class EmailVerificationService {

    private static final SecureRandom RANDOM = new SecureRandom();
    private static final String INVALID_MSG = "Invalid or expired verification code";

    private final EmailVerificationTokenRepository tokenRepo;
    private final UserAccountRepository userRepo;
    private final MailService mailService;

    @Value("${mova.verification.code-ttl-minutes:10}")
    private long codeTtlMinutes;

    @Value("${mova.verification.resend-cooldown-seconds:60}")
    private long resendCooldownSeconds;

    @Value("${mova.verification.max-daily-emails:5}")
    private long maxDailyEmails;

    @Value("${mova.verification.max-attempts:5}")
    private int maxAttempts;

    /** Issue a fresh code+link for the account and mail it. Best-effort:
     *  mail failures are logged inside MailService and never surface here. */
    @Transactional
    public void issue(UserAccount user) {
        // Invalidate any still-active challenge so only the newest works.
        tokenRepo.findTopByUserIdAndConsumedAtIsNullOrderByCreatedAtDesc(user.getId())
                .ifPresent(t -> {
                    t.setConsumedAt(Instant.now());
                    tokenRepo.save(t);
                });

        String code = String.format("%06d", RANDOM.nextInt(1_000_000));
        byte[] linkBytes = new byte[32];
        RANDOM.nextBytes(linkBytes);
        String linkToken = HexFormat.of().formatHex(linkBytes);

        tokenRepo.save(EmailVerificationToken.builder()
                .userId(user.getId())
                .codeHash(sha256(code))
                .linkHash(sha256(linkToken))
                .expiresAt(Instant.now().plus(Duration.ofMinutes(codeTtlMinutes)))
                .build());
        mailService.sendVerificationEmail(user.getEmail(), code, linkToken);
    }

    // noRollbackFor: a wrong-code attempt must COMMIT its attempts++
    // (and the burn at max attempts) even though it still surfaces as a 400 —
    // otherwise the counter rolls back and codes can be tried forever.
    @Transactional(noRollbackFor = IllegalArgumentException.class)
    public void verifyByCode(String email, String code) {
        UserAccount user = userRepo.findByEmail(normalizeEmail(email))
                .orElseThrow(() -> new IllegalArgumentException(INVALID_MSG));
        if (user.getEmailVerifiedAt() != null) return; // idempotent
        EmailVerificationToken token = activeToken(user)
                .orElseThrow(() -> new IllegalArgumentException(INVALID_MSG));

        byte[] expected = HexFormat.of().parseHex(token.getCodeHash());
        byte[] actual = sha256Bytes(code);
        if (MessageDigest.isEqual(expected, actual)) {
            consumeAndVerify(user, token);
            return;
        }
        token.setAttempts(token.getAttempts() + 1);
        if (token.getAttempts() >= maxAttempts) {
            token.setConsumedAt(Instant.now()); // burn the code after too many tries
        }
        tokenRepo.save(token);
        throw new IllegalArgumentException(INVALID_MSG);
    }

    @Transactional
    public boolean verifyByLink(String rawToken) {
        Optional<EmailVerificationToken> found = tokenRepo.findByLinkHash(sha256(rawToken));
        if (found.isEmpty()) return false;
        EmailVerificationToken token = found.get();
        if (token.getConsumedAt() != null || token.getExpiresAt().isBefore(Instant.now())) {
            return false;
        }
        UserAccount user = userRepo.findById(token.getUserId()).orElse(null);
        if (user == null) return false;
        consumeAndVerify(user, token);
        return true;
    }

    /** Silent by design — must not reveal whether the address is registered. */
    @Transactional
    public void resend(String email) {
        Optional<UserAccount> userOpt = userRepo.findByEmail(normalizeEmail(email));
        if (userOpt.isEmpty()) return;
        UserAccount user = userOpt.get();
        if (user.getEmailVerifiedAt() != null || "DELETED".equals(user.getStatus())) return;

        Instant now = Instant.now();
        boolean withinCooldown = tokenRepo.findTopByUserIdOrderByCreatedAtDesc(user.getId())
                .map(t -> t.getCreatedAt().isAfter(now.minus(Duration.ofSeconds(resendCooldownSeconds))))
                .orElse(false);
        if (withinCooldown) return;
        if (tokenRepo.countByUserIdAndCreatedAtAfter(user.getId(), now.minus(Duration.ofDays(1)))
                >= maxDailyEmails) {
            log.warn("Verification resend cap reached for user {}", user.getId());
            return;
        }
        issue(user);
    }

    private Optional<EmailVerificationToken> activeToken(UserAccount user) {
        return tokenRepo.findTopByUserIdAndConsumedAtIsNullOrderByCreatedAtDesc(user.getId())
                .filter(t -> t.getExpiresAt().isAfter(Instant.now()))
                .filter(t -> t.getAttempts() < maxAttempts);
    }

    private void consumeAndVerify(UserAccount user, EmailVerificationToken token) {
        token.setConsumedAt(Instant.now());
        tokenRepo.save(token);
        user.setEmailVerifiedAt(Instant.now());
        userRepo.save(user);
    }

    private static String normalizeEmail(String email) {
        return email == null ? null : email.trim().toLowerCase(java.util.Locale.ROOT);
    }

    private static String sha256(String input) {
        return HexFormat.of().formatHex(sha256Bytes(input));
    }

    private static byte[] sha256Bytes(String input) {
        try {
            return MessageDigest.getInstance("SHA-256")
                    .digest(input.getBytes(StandardCharsets.UTF_8));
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }
}
