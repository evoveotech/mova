package com.mova.server.admin.dto;

public record UserActionRequest(
        String reason,
        String newPassword
) {}
