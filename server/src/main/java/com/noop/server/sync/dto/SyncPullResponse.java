package com.noop.server.sync.dto;

import java.util.List;
import java.util.Map;

public record SyncPullResponse(
        String table,
        long since,
        long upTo,
        List<Map<String, Object>> rows,
        boolean hasMore
) {}
