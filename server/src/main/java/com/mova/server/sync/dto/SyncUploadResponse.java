package com.noop.server.sync.dto;

public record SyncUploadResponse(
        String table,
        int inserted,
        int updated,
        int deleted
) {}
