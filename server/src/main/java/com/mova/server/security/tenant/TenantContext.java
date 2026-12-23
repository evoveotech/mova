package com.mova.server.security.tenant;

import java.util.UUID;

/**
 * ThreadLocal holder for the current request's tenant (user) id. Set by
 * {@link TenantContextFilter} from the Spring Security context and read by
 * {@link TenantAwareDataSource} to set the PostgreSQL session GUC
 * {@code app.current_user_id} on each borrowed connection, which the row-level
 * security policies (V13) use to enforce per-user isolation at the database
 * layer.
 */
public final class TenantContext {

    private static final ThreadLocal<UUID> CURRENT = new ThreadLocal<>();

    private TenantContext() {}

    public static void set(UUID userId) {
        CURRENT.set(userId);
    }

    public static UUID get() {
        return CURRENT.get();
    }

    public static void clear() {
        CURRENT.remove();
    }
}
