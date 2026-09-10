package com.noop.server.auth.repository;

import com.noop.server.auth.entity.OAuthConnection;
import org.springframework.data.jpa.repository.JpaRepository;
import java.util.Optional;
import java.util.UUID;

public interface OAuthConnectionRepository extends JpaRepository<OAuthConnection, UUID> {
    Optional<OAuthConnection> findByProviderAndProviderUserId(String provider, String providerUserId);
}
