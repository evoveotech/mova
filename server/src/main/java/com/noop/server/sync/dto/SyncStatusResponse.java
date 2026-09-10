package com.noop.server.sync.dto;

import java.util.List;

public record SyncStatusResponse(
        List<TableStatus> tables
) {
    public record TableStatus(
            String table,
            long lastUpdatedAt,
            long rowCount
    ) {}
}
