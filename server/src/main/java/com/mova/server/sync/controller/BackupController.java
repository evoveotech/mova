package com.mova.server.sync.controller;

import com.mova.server.sync.dto.ServerBackupMeta;
import com.mova.server.sync.service.BackupService;
import lombok.RequiredArgsConstructor;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

/**
 * Server-side .movabak backup slot (spec 038) — one whole-database backup blob
 * per account. The payload is an opaque byte stream: the server never parses
 * it; it envelope-encrypts on write and integrity-checks (sha256) on read.
 */
@RestController
@RequestMapping("/api/v1/backup")
@RequiredArgsConstructor
public class BackupController {

    private final BackupService backupService;

    /**
     * Upload/replace the slot. Body is the raw .movabak bytes; the optional
     * X-Mova-Backup-Sha256 header is verified against the received body (a
     * mismatch means transit corruption → 422). Device/app metadata rides
     * headers so the slot can show where it came from.
     */
    @PutMapping(consumes = MediaType.APPLICATION_OCTET_STREAM_VALUE)
    public ResponseEntity<ServerBackupMeta> put(
            @RequestBody byte[] body,
            @RequestHeader(value = "X-Mova-Backup-Sha256", required = false) String sha256,
            @RequestHeader(value = "X-Mova-Device-Label", required = false) String deviceLabel,
            @RequestHeader(value = "X-Mova-App-Version", required = false) String appVersion
    ) {
        return ResponseEntity.ok(backupService.put(body, sha256, deviceLabel, appVersion));
    }

    /** Slot metadata, or 404 when the account has never uploaded one. */
    @GetMapping("/meta")
    public ResponseEntity<ServerBackupMeta> meta() {
        ServerBackupMeta meta = backupService.metaOrNull();
        return meta == null ? ResponseEntity.notFound().build() : ResponseEntity.ok(meta);
    }

    /** Decrypted slot payload — sha256-verified before serving. */
    @GetMapping(produces = MediaType.APPLICATION_OCTET_STREAM_VALUE)
    public ResponseEntity<byte[]> download() {
        return ResponseEntity.ok()
                .contentType(MediaType.APPLICATION_OCTET_STREAM)
                .body(backupService.download());
    }

    /** Remove the slot. Idempotent — 204 whether or not one existed. */
    @DeleteMapping
    public ResponseEntity<Void> delete() {
        backupService.delete();
        return ResponseEntity.noContent().build();
    }
}
