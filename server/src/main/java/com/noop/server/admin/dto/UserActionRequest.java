package com.noop.server.admin.dto;

public record UserActionRequest(
        String reason,
        String newPassword
) {}
