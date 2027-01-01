package com.mova.server.share.controller;

import com.mova.server.share.dto.ShareLinkDtos.CreateShareRequest;
import com.mova.server.share.dto.ShareLinkDtos.CreatedShare;
import com.mova.server.share.dto.ShareLinkDtos.ShareLinkInfo;
import com.mova.server.share.service.ShareService;
import jakarta.servlet.http.HttpServletRequest;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.servlet.support.ServletUriComponentsBuilder;

import java.util.List;
import java.util.UUID;

/**
 * Owner-side share-link management (spec 039): create, list, revoke. All
 * endpoints require the user JWT — the public read capability lives on
 * {@link SharedViewController}.
 */
@RestController
@RequestMapping("/api/v1/shares")
@RequiredArgsConstructor
public class ShareController {

    private final ShareService shareService;

    /**
     * Mint a link. The returned URL carries the token in the FRAGMENT
     * (`shared.html#t=…`) so it never reaches access logs, proxies, or
     * Referer headers — the viewer page hands it to the API itself.
     */
    @PostMapping
    public ResponseEntity<CreatedShare> create(@RequestBody(required = false) CreateShareRequest body,
                                               HttpServletRequest request) {
        String base = ServletUriComponentsBuilder.fromRequestUri(request)
                .replacePath(null).replaceQuery(null).build().toUriString();
        return ResponseEntity.ok(shareService.create(
                body == null ? new CreateShareRequest(null, null) : body, base));
    }

    /** The caller's links, newest first — metadata only, never tokens. */
    @GetMapping
    public ResponseEntity<List<ShareLinkInfo>> list() {
        return ResponseEntity.ok(shareService.listMine());
    }

    /** Revoke. Idempotent within the owner; a stranger's id is 404. */
    @DeleteMapping("/{id}")
    public ResponseEntity<Void> revoke(@PathVariable UUID id) {
        shareService.revoke(id);
        return ResponseEntity.noContent().build();
    }
}
