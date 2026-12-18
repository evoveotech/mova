package com.mova.server.admin.dto;

public record TableDataResponse(
        String table,
        long rowCount,
        long lastUpdatedAt,
        java.util.List<java.util.Map<String, Object>> rows,
        int page,
        int pageSize,
        boolean hasMore
) {}
