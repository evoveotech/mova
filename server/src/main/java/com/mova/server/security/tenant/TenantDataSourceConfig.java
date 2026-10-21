package com.mova.server.security.tenant;

import org.springframework.boot.autoconfigure.jdbc.DataSourceProperties;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.context.annotation.Primary;

import javax.sql.DataSource;

/**
 * Wraps the auto-configured HikariCP {@link DataSource} in a
 * {@link TenantAwareDataSource} so every borrowed connection has the
 * {@code app.current_user_id} GUC set for row-level security. The wrapper is
 * {@code @Primary} so all {@code JdbcTemplate} / JPA usage goes through it.
 */
@Configuration
public class TenantDataSourceConfig {

    @Bean
    @Primary
    public DataSource dataSource(DataSourceProperties properties) {
        DataSource delegate = properties.initializeDataSourceBuilder().build();
        return new TenantAwareDataSource(delegate);
    }
}
