package com.noop.server.security.tenant;

import org.springframework.jdbc.datasource.DelegatingDataSource;

import javax.sql.DataSource;
import java.sql.Connection;
import java.sql.SQLException;
import java.sql.Statement;
import java.util.UUID;

/**
 * Wraps the primary {@link DataSource} so that every borrowed connection has the
 * PostgreSQL session GUC {@code app.current_user_id} set to the current request's
 * tenant (from {@link TenantContext}). The row-level security policies (V13)
 * read this GUC to enforce per-user isolation at the database layer — a
 * defense-in-depth second layer beyond the application's {@code WHERE user_id = ?}
 * filter.
 *
 * <p>The GUC is set on every {@code getConnection()} call, so it is always
 * correct for the current request regardless of which pooled connection is
 * returned. When no tenant is set (e.g. Flyway migrations, health checks), the
 * GUC is reset to empty, which makes the RLS policies deny all per-user rows —
 * the safe default.
 */
public class TenantAwareDataSource extends DelegatingDataSource {

    public TenantAwareDataSource(DataSource delegate) {
        super(delegate);
    }

    @Override
    public Connection getConnection() throws SQLException {
        Connection conn = super.getConnection();
        setTenantGuc(conn);
        return conn;
    }

    @Override
    public Connection getConnection(String username, String password) throws SQLException {
        Connection conn = super.getConnection(username, password);
        setTenantGuc(conn);
        return conn;
    }

    private void setTenantGuc(Connection conn) throws SQLException {
        UUID userId = TenantContext.get();
        try (Statement stmt = conn.createStatement()) {
            if (userId != null) {
                stmt.execute("SET app.current_user_id = '" + userId + "'");
            } else {
                stmt.execute("SET app.current_user_id = ''");
            }
        }
    }
}
