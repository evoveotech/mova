package com.noop.server.sync.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import jakarta.validation.constraints.NotNull;
import java.util.List;
import java.util.Map;

public record SyncUploadRequest(
        @NotBlank String table,
        @NotEmpty List<Map<String, Object>> rows,
        Window window
) {
    /**
     * Optional authoritative-replacement window for the mutable streams
     * (docs/SYNC_PROTOCOL.md §6/§7.2). When present, the server upserts the
     * batch rows and then deletes every row for {@code deviceId} whose
     * {@code column} value falls inside {@code [from, to]} and whose natural
     * key is absent from the batch ("absence-means-delete").
     */
    public record Window(
            @NotBlank String deviceId,
            @NotBlank String column,
            @NotNull Object from,
            @NotNull Object to
    ) {}
}
