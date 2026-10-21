package com.mova.server.admin.dto;

import java.util.List;

public record DashboardResponse(
        long totalUsers,
        long totalRows,
        List<UserSummary> recentUsers,
        List<TableSummary> tableSummaries
) {
    public record TableSummary(
            String table,
            long totalRows,
            long lastUpdatedAt
    ) {}
}
