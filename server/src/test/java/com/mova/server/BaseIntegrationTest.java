package com.mova.server;

import org.springframework.boot.test.autoconfigure.jdbc.AutoConfigureTestDatabase;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

/**
 * Base class for integration tests using a real PostgreSQL instance.
 * Ensures all native SQL (ON CONFLICT, gen_random_uuid, extract(epoch...))
 * works exactly as in production.
 *
 * Uses a local PostgreSQL instance (e.g., via Docker: docker run -d --name mova-test-pg
 * -e POSTGRES_DB=mova -e POSTGRES_USER=mova -e POSTGRES_PASSWORD=mova -p 5432:5432 postgres:16)
 *
 * Connection params are env-overridable (TEST_DB_URL / TEST_DB_USERNAME /
 * TEST_DB_PASSWORD) — required on the self-hosted Oracle runner, where the
 * prod Postgres already owns 5432 and the CI instance lives on 15432.
 * Never default to the prod port on a box that runs prod.
 */
@SpringBootTest
@AutoConfigureTestDatabase(replace = AutoConfigureTestDatabase.Replace.NONE)
public abstract class BaseIntegrationTest {

    @DynamicPropertySource
    static void configureProps(DynamicPropertyRegistry registry) {
        registry.add("spring.datasource.url",
                () -> System.getenv().getOrDefault("TEST_DB_URL",
                        "jdbc:postgresql://localhost:5432/mova"));
        registry.add("spring.datasource.username",
                () -> System.getenv().getOrDefault("TEST_DB_USERNAME", "mova"));
        registry.add("spring.datasource.password",
                () -> System.getenv().getOrDefault("TEST_DB_PASSWORD", "mova"));
    }
}
