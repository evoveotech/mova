package com.noop.server.admin.dto;

import java.util.List;
import java.util.UUID;

public record AdminAuthResponse(
        UUID adminId,
        String email,
        String displayName,
        List<String> roles,
        String accessToken
) {}
