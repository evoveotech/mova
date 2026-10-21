package com.mova.server.admin.dto;

import java.time.Instant;
import java.util.UUID;

public record AdminAccountInfo(
        UUID id,
        String email,
        String displayName,
        String status,
        java.util.List<String> roles,
        Instant lastLoginAt,
        Instant createdAt
) {}
