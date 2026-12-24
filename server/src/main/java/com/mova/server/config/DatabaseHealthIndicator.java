package com.mova.server.config;

import org.springframework.boot.actuate.health.Health;
import org.springframework.boot.actuate.health.HealthIndicator;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

/**
 * Custom health indicator that checks database connectivity and reports
 * active connection count. Exposed at /actuator/health.
 */
@Component
public class DatabaseHealthIndicator implements HealthIndicator {

    private final JdbcTemplate jdbc;

    public DatabaseHealthIndicator(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    @Override
    public Health health() {
        try {
            Integer activeConnections = jdbc.queryForObject(
                    "SELECT count(*) FROM pg_stat_activity WHERE state = 'active'",
                    Integer.class);
            Integer totalConnections = jdbc.queryForObject(
                    "SELECT count(*) FROM pg_stat_activity",
                    Integer.class);
            return Health.up()
                    .withDetail("activeConnections", activeConnections)
                    .withDetail("totalConnections", totalConnections)
                    .build();
        } catch (Exception e) {
            return Health.down()
                    .withDetail("error", e.getMessage())
                    .build();
        }
    }
}
