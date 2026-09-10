package com.noop.server.sync.dto;

import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotEmpty;
import java.util.List;
import java.util.Map;

public record SyncUploadRequest(
        @NotBlank String table,
        @NotEmpty List<Map<String, Object>> rows
) {}
