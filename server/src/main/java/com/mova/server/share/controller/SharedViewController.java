package com.mova.server.share.controller;

import com.mova.server.share.dto.ShareLinkDtos.SharedMeta;
import com.mova.server.share.dto.ShareLinkDtos.SharedView;
import com.mova.server.share.service.ShareService;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

/**
 * Public read capability for share links (spec 039). No authentication — the
 * URL-safe token IS the credential. These endpoints sit in their own
 * rate-limit bucket (per client IP) and are permitAll in SecurityConfig.
 * Revoked/expired links answer 410, unknown ones 404.
 */
@RestController
@RequestMapping("/api/v1/shared")
@RequiredArgsConstructor
public class SharedViewController {

    private final ShareService shareService;

    /** Header for the viewer page — label + creation time, no data. */
    @GetMapping("/{token}/meta")
    public ResponseEntity<SharedMeta> meta(@PathVariable String token) {
        return ResponseEntity.ok(shareService.publicMeta(token));
    }

    /**
     * The read-only shared view: 30 days of day-merged metrics, 10 recent
     * sleep sessions, 10 recent workouts — all scoped to the link owner via
     * the tenant GUC/RLS.
     */
    @GetMapping("/{token}")
    public ResponseEntity<SharedView> view(@PathVariable String token) {
        return ResponseEntity.ok(shareService.publicView(token));
    }
}
