package com.mova.server.auth.service;

import com.mova.server.auth.dto.*;
import com.mova.server.auth.entity.OAuthConnection;
import com.mova.server.auth.entity.RefreshToken;
import com.mova.server.auth.entity.UserAccount;
import com.mova.server.auth.repository.OAuthConnectionRepository;
import com.mova.server.auth.repository.RefreshTokenRepository;
import com.mova.server.auth.repository.UserAccountRepository;
import com.mova.server.common.SecurityUtils;
import com.mova.server.common.exception.UnauthorizedException;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.security.MessageDigest;
import java.time.Instant;
import java.util.HexFormat;
import java.util.Optional;
import java.util.UUID;

@Service
@RequiredArgsConstructor
@Slf4j
public class AuthService {

    private final UserAccountRepository userRepo;
    private final OAuthConnectionRepository oauthRepo;
    private final RefreshTokenRepository refreshRepo;
    private final PasswordEncoder passwordEncoder;
    private final JwtService jwtService;
    private final OAuthTokenVerifier oauthTokenVerifier;

    @Transactional
    public AuthResponse register(RegisterRequest req) {
        String email = normalizeEmail(req.email());
        if (userRepo.existsByEmail(email)) {
            throw new IllegalArgumentException("Email already registered");
        }
        UserAccount user = UserAccount.builder()
                .email(email)
                .passwordHash(passwordEncoder.encode(req.password()))
                .displayName(req.displayName())
                .termsVersion(req.acceptedTermsVersion())
                .privacyVersion(req.acceptedPrivacyVersion())
                .ageAttested(true)
                .consentedAt(Instant.now())
                .build();
        user = userRepo.save(user);
        return issueTokens(user);
    }

    public AuthResponse login(LoginRequest req) {
        UserAccount user = userRepo.findByEmail(normalizeEmail(req.email()))
                .orElseThrow(() -> new UnauthorizedException("Invalid credentials"));
        if (user.getPasswordHash() == null) {
            throw new UnauthorizedException("Account uses OAuth login; no password set");
        }
        if (!passwordEncoder.matches(req.password(), user.getPasswordHash())) {
            throw new UnauthorizedException("Invalid credentials");
        }
        return issueTokens(user);
    }

    @Transactional
    public AuthResponse oauthLogin(OAuthLoginRequest req) {
        OAuthTokenVerifier.VerifiedToken verified = oauthTokenVerifier.verify(req.provider(), req.idToken());
        String providerUserId = verified.providerUserId();
        String provider = req.provider();
        String email = verified.email() != null ? verified.email() : req.email();
        if (email != null) {
            email = normalizeEmail(email);
        }

        Optional<OAuthConnection> existing = oauthRepo
                .findByProviderAndProviderUserId(provider, providerUserId);
        UserAccount user;
        if (existing.isPresent()) {
            user = userRepo.findById(existing.get().getUserId())
                    .orElseThrow(() -> new IllegalStateException("OAuth connection references missing user"));
        } else {
            if (email != null && !email.isBlank() && userRepo.existsByEmail(email)) {
                user = userRepo.findByEmail(email).orElseThrow();
            } else {
                // New account via OAuth — same consent requirement as password
                // registration (GDPR Art 9(2)(a)); a sign-in to an existing
                // account does not re-collect it.
                if (req.acceptedTermsVersion() == null || req.acceptedTermsVersion().isBlank()
                        || req.acceptedPrivacyVersion() == null || req.acceptedPrivacyVersion().isBlank()
                        || !Boolean.TRUE.equals(req.ageAttested())) {
                    throw new IllegalArgumentException(
                            "Terms, privacy and age consents are required to create an account");
                }
                user = UserAccount.builder()
                        .email(email != null && !email.isBlank() ? email : provider + ":" + providerUserId)
                        .displayName(null)
                        .termsVersion(req.acceptedTermsVersion())
                        .privacyVersion(req.acceptedPrivacyVersion())
                        .ageAttested(true)
                        .consentedAt(Instant.now())
                        .build();
                user = userRepo.save(user);
            }
            oauthRepo.save(OAuthConnection.builder()
                    .userId(user.getId())
                    .provider(provider)
                    .providerUserId(providerUserId)
                    .build());
        }
        return issueTokens(user);
    }

    @Transactional
    public AuthResponse refresh(String refreshToken) {
        // Reject anything that isn't a well-formed, unexpired refresh-type JWT
        // before touching the store — a malformed/expired token is a 401, not a 500.
        try {
            if (!jwtService.isRefreshToken(refreshToken)) {
                throw new UnauthorizedException("Not a refresh token");
            }
        } catch (io.jsonwebtoken.JwtException | IllegalArgumentException e) {
            throw new UnauthorizedException("Invalid refresh token");
        }
        UUID userId = jwtService.extractUserId(refreshToken);
        String tokenHash = sha256(refreshToken);
        RefreshToken stored = refreshRepo.findByTokenHash(tokenHash)
                .orElseThrow(() -> new UnauthorizedException("Invalid refresh token"));
        if (stored.isRevoked() || stored.getExpiresAt().isBefore(Instant.now())) {
            throw new UnauthorizedException("Refresh token expired or revoked");
        }
        stored.setRevoked(true);
        refreshRepo.save(stored);
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new UnauthorizedException("User not found"));
        return issueTokens(user);
    }

    @Transactional
    public void logout(String refreshToken) {
        String tokenHash = sha256(refreshToken);
        refreshRepo.findByTokenHash(tokenHash)
                .ifPresent(token -> {
                    token.setRevoked(true);
                    refreshRepo.save(token);
                });
    }

    @Transactional
    public void changePassword(ChangePasswordRequest req) {
        UUID userId = SecurityUtils.currentUserId();
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found"));
        if (user.getPasswordHash() == null) {
            throw new IllegalArgumentException("Account uses OAuth login; no password set");
        }
        if (!passwordEncoder.matches(req.currentPassword(), user.getPasswordHash())) {
            throw new IllegalArgumentException("Current password is incorrect");
        }
        user.setPasswordHash(passwordEncoder.encode(req.newPassword()));
        userRepo.save(user);
        refreshRepo.deleteByUserId(userId);
    }

    public String forgotPassword(ForgotPasswordRequest req) {
        Optional<UserAccount> userOpt = userRepo.findByEmail(normalizeEmail(req.email()));
        if (userOpt.isEmpty()) return null;
        UserAccount user = userOpt.get();
        if ("DELETED".equals(user.getStatus())) return null;
        String resetToken = jwtService.generatePasswordResetToken(user.getId());
        log.info("Password reset token generated for user {}", user.getEmail());
        return resetToken;
    }

    @Transactional
    public void resetPassword(ResetPasswordRequest req) {
        UUID userId;
        try {
            userId = jwtService.extractUserId(req.resetToken());
        } catch (io.jsonwebtoken.JwtException | IllegalArgumentException e) {
            throw new UnauthorizedException("Invalid or expired reset token");
        }
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new UnauthorizedException("User not found"));
        if ("DELETED".equals(user.getStatus())) {
            throw new UnauthorizedException("Account is deleted");
        }
        user.setPasswordHash(passwordEncoder.encode(req.newPassword()));
        userRepo.save(user);
        refreshRepo.deleteByUserId(userId);
    }

    private AuthResponse issueTokens(UserAccount user) {
        String access = jwtService.generateAccessToken(user.getId(), user.getEmail());
        String refresh = jwtService.generateRefreshToken(user.getId());
        String hash = sha256(refresh);
        refreshRepo.save(RefreshToken.builder()
                .userId(user.getId())
                .tokenHash(hash)
                .expiresAt(Instant.now().plus(jwtService.getRefreshTokenTtl()))
                .revoked(false)
                .build());
        return new AuthResponse(user.getId(), user.getEmail(), user.getDisplayName(), access, refresh);
    }

    private static String normalizeEmail(String email) {
        return email == null ? null : email.trim().toLowerCase(java.util.Locale.ROOT);
    }

    private static String sha256(String input) {
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] hash = md.digest(input.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            return HexFormat.of().formatHex(hash);
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }
}
