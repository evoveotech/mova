package com.noop.server.sync.controller;

import com.noop.server.sync.dto.*;
import com.noop.server.sync.service.SyncService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

@RestController
@RequestMapping("/api/v1/sync")
@RequiredArgsConstructor
public class SyncController {

    private final SyncService syncService;

    /**
     * Batch upsert rows for a single table. The client sends the table name and
     * a list of row objects (JSON maps keyed by column name). Rows are upserted
     * using PostgreSQL ON CONFLICT ... DO UPDATE on the natural key + user_id.
     */
    @PostMapping("/upload")
    public ResponseEntity<SyncUploadResponse> upload(@Valid @RequestBody SyncUploadRequest req) {
        return ResponseEntity.ok(syncService.upload(req));
    }

    /**
     * Pull rows for a table updated since the given server_updated_at timestamp.
     * Returns rows in ascending server_updated_at order so the client can track
     * the highwater mark for the next pull.
     */
    @GetMapping("/pull")
    public ResponseEntity<SyncPullResponse> pull(
            @RequestParam String table,
            @RequestParam(defaultValue = "0") long since,
            @RequestParam(defaultValue = "1000") int limit
    ) {
        return ResponseEntity.ok(syncService.pull(table, since, limit));
    }

    /**
     * Get sync status for all tables: last updated timestamp and row count per table.
     */
    @GetMapping("/status")
    public ResponseEntity<SyncStatusResponse> status() {
        return ResponseEntity.ok(syncService.status());
    }
}
