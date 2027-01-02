package com.mova.server.sync;

import com.mova.server.BaseIntegrationTest;
import com.mova.server.sync.dto.SyncStatusResponse.TableStatus;
import com.mova.server.sync.registry.TableRegistry;
import com.mova.server.sync.service.SyncService;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.ValueSource;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.transaction.annotation.Transactional;

import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;

/** Opt-in service benchmark; run explicitly against a disposable PostgreSQL database. */
@Transactional
class SyncStatusBenchmark extends BaseIntegrationTest {
    @Autowired JdbcTemplate jdbc;
    @Autowired SyncService sync;
    @Autowired TableRegistry registry;

    @AfterEach
    void clearPrincipal() {
        SecurityContextHolder.clearContext();
    }

    @ParameterizedTest
    @ValueSource(ints = {0, 30, 365, 1095})
    void measureStatus(int days) {
        UUID tenant = UUID.randomUUID();
        UUID other = UUID.randomUUID();
        for (UUID id : List.of(tenant, other)) {
            jdbc.update("INSERT INTO user_account(id, email) VALUES (?, ?)", id, id + "@example.invalid");
        }
        int count = days * 24;
        jdbc.update("""
                INSERT INTO hr_sample(user_id, device_id, ts, bpm, server_updated_at)
                SELECT ?, 'fixture', i * 3600, 60, i FROM generate_series(1, ?) i
                """, tenant, count);
        jdbc.update("""
                INSERT INTO hr_sample(user_id, device_id, ts, bpm, server_updated_at)
                VALUES (?, 'fixture', 0, 60, 9999999)
                """, other);
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(tenant, null));
        var expected = registry.tableNames().stream()
                .map(t -> new TableStatus(t, t.equals("hr_sample") ? count : 0,
                        t.equals("hr_sample") ? count : 0)).toList();
        long[] times = new long[100];
        for (int i = -10; i < times.length; i++) {
            long start = System.nanoTime();
            var actual = sync.status();
            long elapsed = System.nanoTime() - start;
            assertEquals(expected, actual.tables());
            if (i >= 0) times[i] = elapsed;
        }
        Arrays.sort(times);
        System.out.printf(Locale.ROOT, "status rows=%d n=100 ms p50=%.3f p95=%.3f p99=%.3f%n",
                count, times[49] / 1e6, times[94] / 1e6, times[98] / 1e6);
    }
}
