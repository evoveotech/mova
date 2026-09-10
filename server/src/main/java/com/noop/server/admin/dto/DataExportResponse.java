package com.noop.server.admin.dto;

import java.util.Map;

public record DataExportResponse(
        Map<String, Object> data,
        long totalRows,
        int tablesExported
) {}
