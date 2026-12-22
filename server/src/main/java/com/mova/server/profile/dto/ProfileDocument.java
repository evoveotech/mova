package com.mova.server.profile.dto;

import java.util.Map;

/**
 * The unified body-profile document exchanged over {@code GET/PUT
 * /api/v1/profile} (docs/proposals/unified-profile-sync.md §3.2).
 *
 * <ul>
 *   <li>{@code fields} — the eight known body metrics. Values are
 *       heterogeneous (String / Number / List&lt;Integer&gt;), so they ride
 *       as {@code Object}; strict type + bounds validation lives in
 *       {@code ProfileDocumentValidator}.</li>
 *   <li>{@code fieldTimestamps} — per-field client wall-clock epoch ms of
 *       that field's last edit; absent field = epoch 0.</li>
 *   <li>{@code updatedAt} — the document's max field timestamp.</li>
 * </ul>
 */
public record ProfileDocument(
        Map<String, Object> fields,
        Map<String, Long> fieldTimestamps,
        long updatedAt) {
}
