package com.noop.server.common;

import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import java.util.UUID;

public final class AdminSecurityUtils {

    private AdminSecurityUtils() {}

    /**
     * Get the current authenticated admin's ID from the SecurityContext.
     * Throws if no admin is authenticated.
     */
    public static UUID currentAdminId() {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth == null || auth.getPrincipal() == null || !(auth.getPrincipal() instanceof UUID)) {
            throw new IllegalStateException("No authenticated admin");
        }
        return (UUID) auth.getPrincipal();
    }

    /**
     * Get the current admin's roles from SecurityContext authorities.
     * Role names are stored as ROLE_<NAME> in authorities.
     */
    public static java.util.List<String> currentAdminRoles() {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth == null) return java.util.List.of();
        return auth.getAuthorities().stream()
                .map(a -> a.getAuthority())
                .filter(r -> r.startsWith("ROLE_"))
                .map(r -> r.substring(5))
                .toList();
    }

    public static boolean hasRole(String role) {
        return currentAdminRoles().contains(role);
    }
}
