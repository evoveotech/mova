package com.mova.server.sync.service;

import com.mova.server.common.SecurityUtils;
import com.mova.server.sync.dto.E2eDtos.*;
import com.mova.server.sync.registry.TableRegistry;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.*;

/**
 * End-to-end encryption channel (spec 010). The server stores and serves
 * ciphertext it cannot read: {@code e2e_bundle} holds the phrase-wrapped key
 * material, {@code e2e_row} mirrors encrypted rows keyed by client-computed
 * blind indexes. Pull/status semantics deliberately mirror {@link SyncService}
 * so the client's cursor logic is unchanged.
 */
@Service
@RequiredArgsConstructor
public class E2eService {

    private final JdbcTemplate jdbc;
    private final TableRegistry registry;

    private static final int MAX_BATCH = 5000;
    private static final Base64.Decoder B64 = Base64.getDecoder();
    private static final Base64.Encoder B64E = Base64.getEncoder();

    // == Key bundle ==

    /** Opt-in / re-wrap: upserts the bundle. The wrapped DEK and salt are
     *  opaque to the server — only the shape is validated. */
    @Transactional
    public void putBundle(E2eBundleRequest req) {
        UUID userId = SecurityUtils.currentUserId();
        byte[] salt = B64.decode(req.salt());
        byte[] wrapped = B64.decode(req.wrappedDek());
        if (salt.length != 16) {
            throw new IllegalArgumentException("salt must be 16 bytes");
        }
        if (wrapped.length < 12 + 16) {
            throw new IllegalArgumentException("wrappedDek too short");
        }
        jdbc.update("""
                INSERT INTO e2e_bundle (user_id, kdf_salt, wrapped_dek, kdf_iterations, key_version, updated_at)
                VALUES (?, ?, ?, ?, ?, now())
                ON CONFLICT (user_id) DO UPDATE SET
                    kdf_salt = EXCLUDED.kdf_salt,
                    wrapped_dek = EXCLUDED.wrapped_dek,
                    kdf_iterations = EXCLUDED.kdf_iterations,
                    key_version = EXCLUDED.key_version,
                    updated_at = now()
                """, userId, salt, wrapped, req.iterations(), req.keyVersion());
    }

    /** The bundle for bootstrap on a second device, or empty when the account
     *  is on the at-rest tier. */
    public Optional<E2eBundleResponse> getBundle() {
        UUID userId = SecurityUtils.currentUserId();
        List<E2eBundleResponse> rows = jdbc.query("""
                SELECT kdf_salt, wrapped_dek, kdf_iterations, key_version,
                       extract(epoch from updated_at)::bigint * 1000 AS updated_ms
                FROM e2e_bundle WHERE user_id = ?
                """, (rs, i) -> new E2eBundleResponse(
                B64E.encodeToString(rs.getBytes("kdf_salt")),
                B64E.encodeToString(rs.getBytes("wrapped_dek")),
                rs.getInt("kdf_iterations"),
                rs.getInt("key_version"),
                rs.getLong("updated_ms")), userId);
        return rows.stream().findFirst();
    }

    /** Disable E2E: remove the bundle AND every ciphertext row — the rows are
     *  unreadable without the DEK anyway, and leaving them would mix keys if
     *  the user re-enables under a new phrase. Plaintext-mirrored history is
     *  untouched (FR-05). */
    @Transactional
    public void disable() {
        UUID userId = SecurityUtils.currentUserId();
        jdbc.update("DELETE FROM e2e_row WHERE user_id = ?", userId);
        jdbc.update("DELETE FROM e2e_bundle WHERE user_id = ?", userId);
    }

    // == Ciphertext rows ==

    @Transactional
    public E2eUploadResponse upload(E2eUploadRequest req) {
        UUID userId = SecurityUtils.currentUserId();
        if (!registry.tableNames().contains(req.table())) {
            throw new IllegalArgumentException("Unknown table: " + req.table());
        }
        if (req.rows().size() > MAX_BATCH) {
            throw new IllegalArgumentException(
                    "Batch too large: " + req.rows().size() + " > " + MAX_BATCH);
        }
        String sql = """
                INSERT INTO e2e_row (user_id, table_name, blind_key, ciphertext)
                VALUES (?, ?, ?, ?)
                ON CONFLICT (user_id, table_name, blind_key) DO UPDATE SET
                    ciphertext = EXCLUDED.ciphertext,
                    server_updated_at = extract(epoch from now())::bigint
                """;
        int total = 0;
        for (E2eRow row : req.rows()) {
            total += jdbc.update(sql, userId, req.table(),
                    B64.decode(row.k()), B64.decode(row.d()));
        }
        return new E2eUploadResponse(req.table(), total);
    }

    /**
     * Mirror of {@link SyncService#pull}: `order=asc` returns rows with
     * server_updated_at > since (upTo = max stamp seen); `order=desc` walks
     * newest-first with `before` as an inclusive upper bound (upTo = min
     * stamp seen). Both page a second's boundary by re-sending it — blind-key
     * upserts dedup them client-side.
     */
    public E2ePullResponse pull(String table, long since, int limit, String order, long before) {
        UUID userId = SecurityUtils.currentUserId();
        if (!registry.tableNames().contains(table)) {
            throw new IllegalArgumentException("Unknown table: " + table);
        }
        boolean descending = "desc".equalsIgnoreCase(order);
        int effectiveLimit = Math.min(limit, MAX_BATCH);

        String sql = descending
                ? """
                  SELECT blind_key, ciphertext, server_updated_at FROM e2e_row
                  WHERE user_id = ? AND table_name = ? AND server_updated_at <= ?
                  ORDER BY server_updated_at DESC, blind_key DESC LIMIT ?
                  """
                : """
                  SELECT blind_key, ciphertext, server_updated_at FROM e2e_row
                  WHERE user_id = ? AND table_name = ? AND server_updated_at > ?
                  ORDER BY server_updated_at ASC, blind_key ASC LIMIT ?
                  """;

        long bound = descending ? before : since;
        List<Map<String, Object>> rows = jdbc.queryForList(
                sql, userId, table, bound, effectiveLimit + 1);

        boolean hasMore = rows.size() > effectiveLimit;
        if (hasMore) {
            rows = rows.subList(0, effectiveLimit);
        }

        long upTo;
        if (rows.isEmpty()) {
            upTo = bound;
        } else {
            var stamps = rows.stream()
                    .mapToLong(r -> ((Number) r.get("server_updated_at")).longValue())
                    .summaryStatistics();
            upTo = descending ? stamps.getMin() : stamps.getMax();
        }

        List<E2eRow> out = rows.stream()
                .map(r -> new E2eRow(
                        B64E.encodeToString((byte[]) r.get("blind_key")),
                        B64E.encodeToString((byte[]) r.get("ciphertext"))))
                .toList();
        return new E2ePullResponse(table, since, upTo, out, hasMore);
    }

    /** Per-table ciphertext counts + newest stamp — same shape as the
     *  plaintext `/sync/status` so the status surface reads both channels. */
    public E2eStatusResponse status() {
        UUID userId = SecurityUtils.currentUserId();
        List<E2eTableStatus> tables = jdbc.query("""
                SELECT table_name, max(server_updated_at) AS last_updated, count(*) AS n
                FROM e2e_row WHERE user_id = ? GROUP BY table_name
                """, (rs, i) -> new E2eTableStatus(
                rs.getString("table_name"),
                rs.getLong("last_updated"),
                rs.getLong("n")), userId);
        return new E2eStatusResponse(tables);
    }
}
