package com.mova.server.sync.controller;

import com.mova.server.sync.dto.E2eDtos.*;
import com.mova.server.sync.service.E2eService;
import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

/**
 * End-to-end encryption channel (spec 010). Bundle presence is the account's
 * "E2E enabled" flag — the client GETs it on sign-in to decide which channel
 * its sync passes use. All payloads are opaque ciphertext the server stores
 * and serves transparently.
 */
@RestController
@RequestMapping("/api/v1/e2e")
@RequiredArgsConstructor
public class E2eController {

    private final E2eService e2e;

    /** Enable E2E / rotate the wrapped key material. Idempotent upsert. */
    @PutMapping("/bundle")
    public ResponseEntity<Void> putBundle(@Valid @RequestBody E2eBundleRequest req) {
        e2e.putBundle(req);
        return ResponseEntity.noContent().build();
    }

    /** The bundle for second-device bootstrap — 404 on the at-rest tier. */
    @GetMapping("/bundle")
    public ResponseEntity<E2eBundleResponse> bundle() {
        return e2e.getBundle()
                .map(ResponseEntity::ok)
                .orElseGet(() -> ResponseEntity.notFound().build());
    }

    /** Disable E2E: drops the bundle and every ciphertext row for the
     *  account. Plaintext-mirrored history is untouched (FR-05). */
    @DeleteMapping("/bundle")
    public ResponseEntity<Void> disable() {
        e2e.disable();
        return ResponseEntity.noContent().build();
    }

    /**
     * Batch upsert encrypted rows for a single table. Rows carry only a blind
     * key + ciphertext; `ON CONFLICT` on (user, table, blind key) gives the
     * same dedup semantics as the plaintext mirrors' natural-key upserts.
     */
    @PostMapping("/upload")
    public ResponseEntity<E2eUploadResponse> upload(@Valid @RequestBody E2eUploadRequest req) {
        return ResponseEntity.ok(e2e.upload(req));
    }

    /** Pull ciphertext rows — identical paging contract as `/sync/pull`. */
    @GetMapping("/pull")
    public ResponseEntity<E2ePullResponse> pull(
            @RequestParam String table,
            @RequestParam(defaultValue = "0") long since,
            @RequestParam(defaultValue = "1000") int limit,
            @RequestParam(defaultValue = "asc") String order,
            @RequestParam(defaultValue = "9223372036854775807") long before
    ) {
        return ResponseEntity.ok(e2e.pull(table, since, limit, order, before));
    }

    /** Per-table ciphertext counts + newest stamps — same shape as
     *  `/sync/status` so the status surface covers both channels. */
    @GetMapping("/status")
    public ResponseEntity<E2eStatusResponse> status() {
        return ResponseEntity.ok(e2e.status());
    }
}
