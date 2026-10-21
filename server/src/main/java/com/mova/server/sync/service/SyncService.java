package com.mova.server.sync.service;

import com.mova.server.admin.service.KpiService;
import com.mova.server.common.SecurityUtils;
import com.mova.server.security.crypto.EnvelopeEncryptionService;
import com.mova.server.sync.dto.*;
import com.mova.server.sync.metrics.SyncMetrics;
import com.mova.server.sync.registry.TableRegistry;
import com.mova.server.sync.registry.TableRegistry.TableDescriptor;
import com.mova.server.sync.registry.TableValidator;
import com.mova.server.sync.service.QuotaService.QuotaExceededException;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.*;
import java.util.stream.Collectors;

@Service
@RequiredArgsConstructor
public class SyncService {

    private final JdbcTemplate jdbc;
    private final TableRegistry registry;
    private final SyncMetrics metrics;
    private final TableValidator validator;
    private final KpiService kpiService;
    private final QuotaService quotaService;
    private final EnvelopeEncryptionService envelope;

    private static final int MAX_BATCH = 5000;

    /**
     * Mutable replace-window streams (spec §7.2) and the column each uses as
     * its window bound. An upload for one of these tables MAY carry a
     * {@code window}; rows in the window absent from the batch are deleted
     * ("absence-means-delete", spec §6).
     */
    private static final Map<String, String> MUTABLE_WINDOW_COLUMNS = Map.of(
            "daily_metric", "day",
            "sleep_session", "start_ts",
            "workout", "start_ts",
            "journal", "day");

    // == Upload (batch upsert) ==

    @Transactional
    public SyncUploadResponse upload(SyncUploadRequest req) {
        UUID userId = SecurityUtils.currentUserId();
        TableDescriptor desc = registry.get(req.table());

        if (req.rows().size() > MAX_BATCH) {
            throw new IllegalArgumentException(
                    "Batch too large: " + req.rows().size() + " > " + MAX_BATCH);
        }

        // Validate the reconcile window BEFORE writing — an invalid window is a
        // 400 and must not partially persist the batch.
        if (req.window() != null) {
            validateWindow(desc, req.window());
        }

        validator.validate(req.table(), desc, req.rows());

        quotaService.checkQuota(userId, req.rows().size());

        String sql = buildUpsertSql(desc);
        List<Object[]> batchArgs = req.rows().stream()
                .map(row -> buildArgs(desc, userId, row))
                .toList();

        long start = System.nanoTime();
        int[] results = jdbc.batchUpdate(sql, batchArgs);
        long duration = System.nanoTime() - start;
        int total = Arrays.stream(results).sum();

        // Absence-means-delete for the mutable replace-window streams (spec
        // §6/§7.2): when the client declares an authoritative window, every
        // row in that window whose natural key is absent from the batch is
        // removed. Runs inside the same transaction as the upsert.
        int deleted = 0;
        if (req.window() != null) {
            deleted = applyWindowDelete(desc, userId, req);
        }

        metrics.recordUpload(req.table(), total, duration);
        kpiService.recordSyncActivity(userId, "UPLOAD", req.table(), total, true, null, duration / 1_000_000);

        // ON CONFLICT DO UPDATE returns 1 for both insert and update;
        // we can't distinguish without RETURNING, so report total affected.
        return new SyncUploadResponse(req.table(), total, 0, deleted);
    }

    /**
     * Deletes the user's rows for {@code window.deviceId} inside
     * {@code window.column ∈ [from, to]} whose natural key is not in the
     * uploaded batch. Only the four mutable streams accept a window — a
     * window on an append stream would let a client bulk-delete samples.
     */
    /** Throws 400 if the window is absent from the mutable-stream allowlist. */
    private void validateWindow(TableDescriptor desc, SyncUploadRequest.Window w) {
        String windowCol = MUTABLE_WINDOW_COLUMNS.get(desc.name());
        if (windowCol == null) {
            throw new IllegalArgumentException(
                    "window is only supported for mutable streams " + MUTABLE_WINDOW_COLUMNS.keySet()
                            + " — " + desc.name() + " is an append stream");
        }
        if (!windowCol.equals(w.column())) {
            throw new IllegalArgumentException(
                    "window.column must be '" + windowCol + "' for table " + desc.name()
                            + " (got '" + w.column() + "')");
        }
    }

    private int applyWindowDelete(TableDescriptor desc, UUID userId, SyncUploadRequest req) {
        SyncUploadRequest.Window w = req.window();
        String windowCol = MUTABLE_WINDOW_COLUMNS.get(desc.name());
        List<String> keyCols = desc.conflictColumns();
        StringBuilder sql = new StringBuilder()
                .append("DELETE FROM ").append(desc.name())
                .append(" WHERE user_id = ? AND device_id = ? AND ").append(windowCol)
                .append(" BETWEEN ? AND ? AND (").append(String.join(", ", keyCols)).append(") NOT IN (");

        List<Object> params = new ArrayList<>(List.of(userId, w.deviceId(), w.from(), w.to()));
        for (int i = 0; i < req.rows().size(); i++) {
            Map<String, Object> row = req.rows().get(i);
            if (i > 0) sql.append(", ");
            sql.append('(');
            for (int k = 0; k < keyCols.size(); k++) {
                if (k > 0) sql.append(", ");
                sql.append('?');
                params.add(row.get(keyCols.get(k)));
            }
            sql.append(')');
        }
        sql.append(')');

        int deleted = jdbc.update(sql.toString(), params.toArray());
        if (deleted > 0) {
            kpiService.recordSyncActivity(userId, "DELETE", desc.name(), deleted, true, null, 0);
        }
        return deleted;
    }

    // == Pull (incremental download) ==

    public SyncPullResponse pull(String tableName, long since, int limit) {
        UUID userId = SecurityUtils.currentUserId();
        TableDescriptor desc = registry.get(tableName);
        int effectiveLimit = Math.min(limit, MAX_BATCH);

        String sql = buildPullSql(desc);
        long start = System.nanoTime();
        List<Map<String, Object>> rows = jdbc.queryForList(sql, userId, since, effectiveLimit + 1);
        long duration = System.nanoTime() - start;

        boolean hasMore = rows.size() > effectiveLimit;
        if (hasMore) {
            rows = rows.subList(0, effectiveLimit);
        }

        long upTo = rows.stream()
                .mapToLong(r -> ((Number) r.getOrDefault("server_updated_at", 0)).longValue())
                .max()
                .orElse(since);

        metrics.recordPull(tableName, rows.size(), duration);
        kpiService.recordSyncActivity(userId, "PULL", tableName, rows.size(), true, null, duration / 1_000_000);

        // Decrypt envelope-encrypted BYTEA payloads back to plaintext for the
        // authenticated client (transparent at-rest encryption: the client sees
        // plaintext over TLS; only the stored copy is encrypted).
        for (Map<String, Object> row : rows) {
            for (String col : desc.columns()) {
                if (registry.isBlobColumn(tableName, col) && row.get(col) instanceof byte[] ct) {
                    row.put(col, envelope.decrypt(userId, ct));
                }
            }
        }

        return new SyncPullResponse(tableName, since, upTo, rows, hasMore);
    }

    // == Sync status ==

    public SyncStatusResponse status() {
        UUID userId = SecurityUtils.currentUserId();
        List<SyncStatusResponse.TableStatus> statuses = new ArrayList<>();

        for (String table : registry.tableNames()) {
            TableDescriptor desc = registry.get(table);
            Long lastUpdated = jdbc.queryForObject(
                    "SELECT COALESCE(MAX(server_updated_at), 0) FROM " + desc.name() + " WHERE user_id = ?",
                    Long.class, userId);
            Long count = jdbc.queryForObject(
                    "SELECT COUNT(*) FROM " + desc.name() + " WHERE user_id = ?",
                    Long.class, userId);
            statuses.add(new SyncStatusResponse.TableStatus(
                    table, lastUpdated != null ? lastUpdated : 0, count != null ? count : 0));
        }

        return new SyncStatusResponse(statuses);
    }

    // == SQL builders ==

    private String buildUpsertSql(TableDescriptor desc) {
        // Columns: user_id, <data columns>, server_updated_at
        // Placeholders: ?, ?, ..., extract(epoch from now())::bigint
        List<String> cols = new ArrayList<>();
        cols.add("user_id");
        cols.addAll(desc.columns());
        cols.add("server_updated_at");

        String placeholders = cols.stream()
                .map(c -> "server_updated_at".equals(c) ? "extract(epoch from now())::bigint" : "?")
                .collect(Collectors.joining(", "));

        // ON CONFLICT target: (user_id, <conflict columns>)
        List<String> conflictTarget = new ArrayList<>();
        conflictTarget.add("user_id");
        conflictTarget.addAll(desc.conflictColumns());

        // DO UPDATE SET <non-key columns> = EXCLUDED.<col>, server_updated_at = extract(epoch from now())::bigint
        Set<String> keyCols = new HashSet<>(conflictTarget);
        String updateSet = desc.columns().stream()
                .filter(c -> !keyCols.contains(c))
                .map(c -> c + " = EXCLUDED." + c)
                .collect(Collectors.joining(", "));
        updateSet += (updateSet.isEmpty() ? "" : ", ") + "server_updated_at = extract(epoch from now())::bigint";

        return "INSERT INTO " + desc.name() + " (" +
                String.join(", ", cols) + ") VALUES (" + placeholders + ") " +
                "ON CONFLICT (" + String.join(", ", conflictTarget) + ") DO UPDATE SET " + updateSet;
    }

    private String buildPullSql(TableDescriptor desc) {
        // Select all columns + server_updated_at, ordered by server_updated_at, limited
        List<String> selectCols = new ArrayList<>(desc.columns());
        selectCols.add("server_updated_at");
        return "SELECT " + String.join(", ", selectCols) + " FROM " + desc.name() +
                " WHERE user_id = ? AND server_updated_at > ? " +
                "ORDER BY server_updated_at ASC LIMIT ?";
    }

    private Object[] buildArgs(TableDescriptor desc, UUID userId, Map<String, Object> row) {
        // Order: user_id, <data columns in registry order>
        Object[] args = new Object[desc.columns().size() + 1];
        args[0] = userId;
        for (int i = 0; i < desc.columns().size(); i++) {
            String col = desc.columns().get(i);
            Object value = row.get(col);
            // BYTEA columns arrive as base64 strings from JSON — decode to byte[], then
            // envelope-encrypt with the user's DEK before storage (defense-in-depth at rest).
            if (value instanceof String s && registry.isBlobColumn(desc.name(), col)) {
                byte[] decoded = java.util.Base64.getDecoder().decode(s);
                value = envelope.encrypt(userId, decoded);
            }
            // SQLite has no boolean type: on-device BOOL columns are INTEGER 0/1,
            // so an upload may carry a JSON number (both platforms) into a server
            // BOOLEAN column — which PostgreSQL rejects. Coerce in the registered
            // direction both ways so neither platform has to care.
            if (registry.isBoolColumn(desc.name(), col)) {
                if (value instanceof Number n) {
                    value = n.intValue() != 0;
                } else if (value instanceof String s) {
                    value = "1".equals(s) || "true".equalsIgnoreCase(s) || "t".equalsIgnoreCase(s);
                }
            } else if (value instanceof Boolean b) {
                // Symmetric case: iOS sends a JSON bool for an INTEGER-affinity
                // flag column (e.g. daily_metric.sleep_hr_only / staging_sparse).
                value = b ? 1 : 0;
            }
            args[i + 1] = value;
        }
        return args;
    }
}
