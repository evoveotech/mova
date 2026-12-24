# ADR-011: Milestone 7 — Observability

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M7 — Observability

## Context

Production systems need structured logging, request tracing, and metrics for debugging and monitoring. The server had basic Micrometer metrics but lacked request tracing, structured JSON logging, and admin-specific metrics.

## Decision

### Request Tracing
- `RequestTracingFilter` — highest precedence filter that:
  - Generates or preserves `X-Request-Id` header
  - Puts requestId, method, path into SLF4J MDC for structured logging
  - Logs HTTP method, path, status, and duration (WARN for 4xx/5xx, DEBUG for 2xx/3xx)

### Structured JSON Logging
- `logback-spring.xml` with two modes:
  - **Default:** human-readable console pattern
  - **`json-logs` Spring profile:** Logstash JSON encoder with MDC fields for log aggregation (ELK, Loki, Datadog)
- Noise reduction: Hibernate SQL, Tomcat, and Spring MVC logging set to WARN

### Admin Metrics (`AdminMetrics`)
Custom Micrometer counters exposed at `/actuator/prometheus`:
- `mova_admin_login_total{success}` — login attempts
- `mova_admin_login_duration_seconds` — login latency timer
- `mova_admin_actions_total{action}` — admin action counter
- `mova_compliance_report_total{framework}` — report generation counter
- `mova_alerts_created_total{type,severity}` — anomaly alert counter

### Actuator Endpoint Security
- `/actuator/health` — public (health checks)
- `/actuator/prometheus` — public (Prometheus scraping)
- `/actuator/metrics` — public (debugging)
- `/actuator/info` — public
- All other actuator endpoints — authenticated

## Consequences

### Positive
- Every request has a traceable ID for log correlation
- JSON logging compatible with standard log aggregation stacks
- Custom admin metrics enable dashboards for admin activity, compliance, and alerting
- Prometheus scraping enabled without additional auth config

### Negative
- Request tracing adds ~1ms overhead per request (negligible)
- JSON logging requires `json-logs` profile activation (not default)
- Actuator endpoints are public — acceptable for internal network, should be firewalled in production

## Test Coverage

| Test Class | Tests | Type |
|---|---|---|
| `ObservabilityTest` | 5 | Integration |
| `SecurityHardeningTest` (updated) | 8 | Integration |
| **Total (cumulative)** | **101** | |

## Files Changed

**New:**
- `src/main/java/.../config/RequestTracingFilter.java`
- `src/main/java/.../admin/metrics/AdminMetrics.java`
- `src/main/resources/logback-spring.xml`
- `src/test/java/.../config/ObservabilityTest.java`

**Modified:**
- `pom.xml` — logstash-logback-encoder dependency
- `src/main/resources/application.yml` — logging config, env property
- `src/test/resources/application.yml` — management endpoint exposure
- `src/main/java/.../config/SecurityConfig.java` — actuator endpoint permissions
- `src/main/java/.../admin/service/AnomalyDetectionService.java` — AdminMetrics integration
- `src/test/java/.../config/SecurityHardeningTest.java` — updated prometheus test
