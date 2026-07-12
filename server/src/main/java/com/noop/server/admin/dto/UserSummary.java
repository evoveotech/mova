package com.noop.server.admin.dto;

import java.time.Instant;
import java.util.UUID;

public record UserSummary(
        UUID id,
        String email,
        String displayName,
        Instant createdAt,
        long totalRows,
        int tablesUsed
) {}
