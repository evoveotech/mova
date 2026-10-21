package com.mova.server.admin.service;

import com.mova.server.admin.dto.*;
import com.mova.server.admin.entity.AdminAccount;
import com.mova.server.admin.repository.AdminAccountRepository;
import com.mova.server.sync.registry.TableRegistry;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.time.Instant;
import java.util.*;
import java.util.stream.Collectors;

@Service
@RequiredArgsConstructor
@Slf4j
public class AdminService {

    private final JdbcTemplate jdbc;
    private final TableRegistry registry;
    private final AdminAccountRepository adminRepo;

    /**
     * Refresh the materialized views concurrently (non-blocking).
     * Called on dashboard load to keep stats reasonably fresh.
     */
    public void refreshStatsViews() {
        try {
            jdbc.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY user_data_stats");
            jdbc.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY global_table_stats");
        } catch (Exception e) {
            log.warn("Failed to refresh stats materialized views: {}", e.getMessage());
        }
    }

    public DashboardResponse getDashboard() {
        refreshStatsViews();

        long totalUsers = jdbc.queryForObject("SELECT COUNT(*) FROM user_account", Long.class);

        // Use the global_table_stats materialized view (single scan, not per-table COUNT)
        List<DashboardResponse.TableSummary> tableSummaries = new ArrayList<>();
        long totalRows = 0;
        try {
            List<Map<String, Object>> rows = jdbc.queryForList(
                    "SELECT table_name, row_count, last_updated FROM global_table_stats " +
                    "WHERE row_count > 0 ORDER BY row_count DESC");
            for (Map<String, Object> row : rows) {
                String table = (String) row.get("table_name");
                long count = ((Number) row.get("row_count")).longValue();
                long lastUpdated = ((Number) row.get("last_updated")).longValue();
                totalRows += count;
                tableSummaries.add(new DashboardResponse.TableSummary(table, count, lastUpdated));
            }
        } catch (Exception e) {
            log.warn("global_table_stats not available, falling back to per-table COUNT: {}", e.getMessage());
            // Fallback for first run before MV is populated
            for (String table : registry.tableNames()) {
                Long count = jdbc.queryForObject("SELECT COUNT(*) FROM " + table, Long.class);
                long c = count != null ? count : 0;
                if (c > 0) {
                    Long lastUpdated = jdbc.queryForObject(
                            "SELECT COALESCE(MAX(server_updated_at), 0) FROM " + table, Long.class);
                    long u = lastUpdated != null ? lastUpdated : 0;
                    totalRows += c;
                    tableSummaries.add(new DashboardResponse.TableSummary(table, c, u));
                }
            }
            tableSummaries.sort(Comparator.comparingLong(DashboardResponse.TableSummary::totalRows).reversed());
        }

        // Recent users via user_data_stats MV (no per-user-per-table COUNT loop)
        List<UserSummary> recentUsers = getRecentUsersWithStats(20);

        return new DashboardResponse(totalUsers, totalRows, recentUsers, tableSummaries);
    }

    /**
     * Validate that tableName is in the registry whitelist before using it in SQL.
     * This prevents SQL injection via the URL path parameter.
     */
    private String validateTable(String tableName) {
        if (!registry.tableNames().contains(tableName)) {
            throw new IllegalArgumentException("Unknown table: " + tableName);
        }
        return tableName;
    }

    public List<UserSummary> getAllUsers() {
        return getRecentUsersWithStats(1000);
    }

    public UserSummary getUser(UUID userId) {
        Map<String, Object> row = jdbc.queryForMap(
                "SELECT id, email, display_name, created_at, status FROM user_account WHERE id = ?",
                userId);
        return buildUserSummaryWithStats(row);
    }

    public List<UserSummary> searchUsers(String query) {
        String pattern = "%" + query.toLowerCase() + "%";
        List<Map<String, Object>> rows = jdbc.queryForList(
                "SELECT id, email, display_name, created_at, status FROM user_account " +
                "WHERE LOWER(email) LIKE ? OR LOWER(display_name) LIKE ? " +
                "ORDER BY created_at DESC LIMIT 100",
                pattern, pattern);
        return rows.stream().map(this::buildUserSummaryWithStats).toList();
    }

    public List<TableDataResponse> getUserDataSummary(UUID userId) {
        List<TableDataResponse> result = new ArrayList<>();
        for (String table : registry.tableNames()) {
            Long count = jdbc.queryForObject(
                    "SELECT COUNT(*) FROM " + table + " WHERE user_id = ?", Long.class, userId);
            Long lastUpdated = jdbc.queryForObject(
                    "SELECT COALESCE(MAX(server_updated_at), 0) FROM " + table + " WHERE user_id = ?",
                    Long.class, userId);
            long c = count != null ? count : 0;
            long u = lastUpdated != null ? lastUpdated : 0;
            if (c > 0) {
                result.add(new TableDataResponse(table, c, u, List.of(), 0, 0, false));
            }
        }
        result.sort(Comparator.comparingLong(TableDataResponse::rowCount).reversed());
        return result;
    }

    public TableDataResponse getTableData(UUID userId, String tableName, int page, int pageSize) {
        validateTable(tableName);
        TableRegistry.TableDescriptor desc = registry.get(tableName);
        int offset = page * pageSize;

        Long count = jdbc.queryForObject(
                "SELECT COUNT(*) FROM " + tableName + " WHERE user_id = ?", Long.class, userId);
        Long lastUpdated = jdbc.queryForObject(
                "SELECT COALESCE(MAX(server_updated_at), 0) FROM " + tableName + " WHERE user_id = ?",
                Long.class, userId);

        List<String> selectCols = new ArrayList<>(desc.columns());
        selectCols.add("server_updated_at");
        String sql = "SELECT " + String.join(", ", selectCols) + " FROM " + tableName +
                " WHERE user_id = ? ORDER BY server_updated_at DESC LIMIT ? OFFSET ?";
        List<Map<String, Object>> rows = jdbc.queryForList(sql, userId, pageSize, offset);

        long c = count != null ? count : 0;
        long u = lastUpdated != null ? lastUpdated : 0;
        boolean hasMore = (long) (offset + pageSize) < c;
        return new TableDataResponse(tableName, c, u, rows, page, pageSize, hasMore);
    }

    /**
     * Get recent users joined with their data stats from the materialized view.
     * This replaces the old N+1 pattern (per-user-per-table COUNT loop).
     */
    private List<UserSummary> getRecentUsersWithStats(int limit) {
        List<Map<String, Object>> rows = jdbc.queryForList(
                "SELECT u.id, u.email, u.display_name, u.created_at, u.status, " +
                "       COALESCE(s.total_rows, 0) AS total_rows, " +
                "       COALESCE(s.tables_used, 0) AS tables_used " +
                "FROM user_account u " +
                "LEFT JOIN user_data_stats s ON u.id = s.user_id " +
                "ORDER BY u.created_at DESC LIMIT ?",
                limit);
        return rows.stream().map(this::mapUserSummaryRow).toList();
    }

    /**
     * Build a UserSummary from a row that already includes stats columns
     * (total_rows, tables_used) from the materialized view join.
     */
    @SuppressWarnings("unchecked")
    private UserSummary mapUserSummaryRow(Map<String, Object> row) {
        UUID id = (UUID) row.get("id");
        String email = (String) row.get("email");
        String displayName = (String) row.get("display_name");
        Instant createdAt = toInstant(row.get("created_at"));
        long totalRows = row.get("total_rows") instanceof Number n ? n.longValue() : 0;
        int tablesUsed = row.get("tables_used") instanceof Number n ? n.intValue() : 0;
        return new UserSummary(id, email, displayName, createdAt, totalRows, tablesUsed);
    }

    /**
     * Build a UserSummary for a single user, looking up stats from the MV.
     */
    private UserSummary buildUserSummaryWithStats(Map<String, Object> row) {
        UUID id = (UUID) row.get("id");
        String email = (String) row.get("email");
        String displayName = (String) row.get("display_name");
        Instant createdAt = toInstant(row.get("created_at"));
        // Look up stats from the materialized view (single row lookup, not N+1)
        long totalRows = 0;
        int tablesUsed = 0;
        try {
            Map<String, Object> stats = jdbc.queryForMap(
                    "SELECT COALESCE(total_rows, 0) AS total_rows, COALESCE(tables_used, 0) AS tables_used " +
                    "FROM user_data_stats WHERE user_id = ?", id);
            totalRows = ((Number) stats.get("total_rows")).longValue();
            tablesUsed = ((Number) stats.get("tables_used")).intValue();
        } catch (org.springframework.dao.EmptyResultDataAccessException e) {
            // User has no data — stats are zero
        } catch (Exception e) {
            log.warn("user_data_stats not available, stats will be zero for user {}: {}", id, e.getMessage());
        }
        return new UserSummary(id, email, displayName, createdAt, totalRows, tablesUsed);
    }

    private Instant toInstant(Object value) {
        if (value instanceof Instant i) return i;
        if (value instanceof java.sql.Timestamp t) return t.toInstant();
        return null;
    }
}
