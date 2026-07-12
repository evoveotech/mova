package com.noop.server.auth.service;

import com.noop.server.auth.dto.*;
import com.noop.server.auth.entity.OAuthConnection;
import com.noop.server.auth.entity.RefreshToken;
import com.noop.server.auth.entity.UserAccount;
import com.noop.server.auth.repository.OAuthConnectionRepository;
import com.noop.server.auth.repository.RefreshTokenRepository;
import com.noop.server.auth.repository.UserAccountRepository;
import lombok.RequiredArgsConstructor;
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
public class AuthService {

    private final UserAccountRepository userRepo;
    private final OAuthConnectionRepository oauthRepo;
    private final RefreshTokenRepository refreshRepo;
    private final PasswordEncoder passwordEncoder;
    private final JwtService jwtService;

    @Transactional
    public AuthResponse register(RegisterRequest req) {
        if (userRepo.existsByEmail(req.email())) {
            throw new IllegalArgumentException("Email already registered");
        }
        UserAccount user = UserAccount.builder()
                .email(req.email())
                .passwordHash(passwordEncoder.encode(req.password()))
                .displayName(req.displayName())
                .build();
        user = userRepo.save(user);
        return issueTokens(user);
    }

    public AuthResponse login(LoginRequest req) {
        UserAccount user = userRepo.findByEmail(req.email())
                .orElseThrow(() -> new IllegalArgumentException("Invalid credentials"));
        if (user.getPasswordHash() == null) {
            throw new IllegalArgumentException("Account uses OAuth login; no password set");
        }
        if (!passwordEncoder.matches(req.password(), user.getPasswordHash())) {
            throw new IllegalArgumentException("Invalid credentials");
        }
        return issueTokens(user);
    }

    @Transactional
    public AuthResponse oauthLogin(OAuthLoginRequest req) {
        // Verify the provider ID token (delegates to OAuth2VerificationService)
        // For now we trust the provider_user_id extracted by the caller.
        // In production, OAuth2TokenVerifier verifies the JWT against Google/Apple keys.
        String providerUserId = req.idToken(); // placeholder — replaced by verifier
        String provider = req.provider();

        Optional<OAuthConnection> existing = oauthRepo
                .findByProviderAndProviderUserId(provider, providerUserId);
        UserAccount user;
        if (existing.isPresent()) {
            user = userRepo.findById(existing.get().getUserId())
                    .orElseThrow(() -> new IllegalStateException("OAuth connection references missing user"));
        } else {
            if (userRepo.existsByEmail(req.email())) {
                // Link OAuth to existing account
                user = userRepo.findByEmail(req.email()).orElseThrow();
            } else {
                user = UserAccount.builder()
                        .email(req.email())
                        .displayName(null)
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
        UUID userId = jwtService.extractUserId(refreshToken);
        String tokenHash = sha256(refreshToken);
        RefreshToken stored = refreshRepo.findByTokenHash(tokenHash)
                .orElseThrow(() -> new IllegalArgumentException("Invalid refresh token"));
        if (stored.isRevoked() || stored.getExpiresAt().isBefore(Instant.now())) {
            throw new IllegalArgumentException("Refresh token expired or revoked");
        }
        stored.setRevoked(true);
        refreshRepo.save(stored);
        UserAccount user = userRepo.findById(userId)
                .orElseThrow(() -> new IllegalArgumentException("User not found"));
        return issueTokens(user);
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
