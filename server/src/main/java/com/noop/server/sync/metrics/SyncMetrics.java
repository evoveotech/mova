package com.noop.server.sync.metrics;

import io.micrometer.core.instrument.Counter;
import io.micrometer.core.instrument.MeterRegistry;
import io.micrometer.core.instrument.Timer;
import org.springframework.stereotype.Component;

import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ConcurrentMap;

/**
 * Micrometer metrics for sync operations. Exposed at /actuator/prometheus
 * for scraping by Prometheus/Grafana.
 *
 * Metrics:
 *   - noop_sync_upload_total{table} — counter of upload calls
 *   - noop_sync_upload_rows_total{table} — counter of rows uploaded
 *   - noop_sync_pull_total{table} — counter of pull calls
 *   - noop_sync_pull_rows_total{table} — counter of rows pulled
 *   - noop_sync_upload_duration_seconds{table} — timer for upload latency
 *   - noop_sync_pull_duration_seconds{table} — timer for pull latency
 */
@Component
public class SyncMetrics {

    private final MeterRegistry registry;
    private final ConcurrentMap<String, Counter> uploadCounters = new ConcurrentHashMap<>();
    private final ConcurrentMap<String, Counter> uploadRowCounters = new ConcurrentHashMap<>();
    private final ConcurrentMap<String, Counter> pullCounters = new ConcurrentHashMap<>();
    private final ConcurrentMap<String, Counter> pullRowCounters = new ConcurrentHashMap<>();
    private final ConcurrentMap<String, Timer> uploadTimers = new ConcurrentHashMap<>();
    private final ConcurrentMap<String, Timer> pullTimers = new ConcurrentHashMap<>();

    public SyncMetrics(MeterRegistry registry) {
        this.registry = registry;
    }

    public void recordUpload(String table, int rowCount, long durationNanos) {
        uploadCounters.computeIfAbsent(table, t ->
                Counter.builder("noop_sync_upload_total")
                        .tag("table", t)
                        .register(registry)).increment();
        uploadRowCounters.computeIfAbsent(table, t ->
                Counter.builder("noop_sync_upload_rows_total")
                        .tag("table", t)
                        .register(registry)).increment(rowCount);
        uploadTimers.computeIfAbsent(table, t ->
                Timer.builder("noop_sync_upload_duration_seconds")
                        .tag("table", t)
                        .register(registry)).record(java.time.Duration.ofNanos(durationNanos));
    }

    public void recordPull(String table, int rowCount, long durationNanos) {
        pullCounters.computeIfAbsent(table, t ->
                Counter.builder("noop_sync_pull_total")
                        .tag("table", t)
                        .register(registry)).increment();
        pullRowCounters.computeIfAbsent(table, t ->
                Counter.builder("noop_sync_pull_rows_total")
                        .tag("table", t)
                        .register(registry)).increment(rowCount);
        pullTimers.computeIfAbsent(table, t ->
                Timer.builder("noop_sync_pull_duration_seconds")
                        .tag("table", t)
                        .register(registry)).record(java.time.Duration.ofNanos(durationNanos));
    }
}
