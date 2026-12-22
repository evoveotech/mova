package com.mova.server.auth.repository;

import com.mova.server.auth.entity.OAuthConnection;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface OAuthConnectionRepository extends JpaRepository<OAuthConnection, UUID> {
    Optional<OAuthConnection> findByProviderAndProviderUserId(String provider, String providerUserId);
    List<OAuthConnection> findByUserId(UUID userId);
}
