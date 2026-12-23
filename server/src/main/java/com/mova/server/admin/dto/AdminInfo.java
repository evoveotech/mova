package com.mova.server.admin.dto;

import java.time.Instant;
import java.util.List;
import java.util.UUID;

public record AdminInfo(
        UUID id,
        String email,
        String displayName,
        String status,
        List<String> roles,
        Instant lastLoginAt,
        Instant createdAt
) {}
