package com.mova.server.admin.dto;

public record CreateAdminRequest(
        String email,
        String password,
        String displayName,
        String role
) {}
