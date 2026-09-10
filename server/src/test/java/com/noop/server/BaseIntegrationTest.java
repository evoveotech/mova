package com.noop.server;

import org.springframework.boot.test.autoconfigure.jdbc.AutoConfigureTestDatabase;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

/**
 * Base class for integration tests using a real PostgreSQL instance.
 * Ensures all native SQL (ON CONFLICT, gen_random_uuid, extract(epoch...))
 * works exactly as in production.
 *
 * Uses a local PostgreSQL instance (e.g., via Docker: docker run -d --name noop-test-pg
 * -e POSTGRES_DB=noop -e POSTGRES_USER=noop -e POSTGRES_PASSWORD=noop -p 5432:5432 postgres:16)
 */
@SpringBootTest
@AutoConfigureTestDatabase(replace = AutoConfigureTestDatabase.Replace.NONE)
public abstract class BaseIntegrationTest {

    @DynamicPropertySource
    static void configureProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url",
                () -> "jdbc:postgresql://localhost:5432/noop");
        registry.add("spring.datasource.username", () -> "noop");
        registry.add("spring.datasource.password", () -> "noop");
    }
}
