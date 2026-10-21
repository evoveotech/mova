package com.mova.server.admin.dto;

import java.time.Instant;
import java.util.UUID;

public record UserDetail(
        UUID id,
        String email,
        String displayName,
        String status,
        Instant deletedAt,
        Instant suspendedAt,
        String suspendedReason,
        Instant createdAt,
        Instant updatedAt
) {}
