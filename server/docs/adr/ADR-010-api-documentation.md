# ADR-010: Milestone 6 — API Documentation (OpenAPI/Swagger)

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M6 — API Documentation

## Context

The server has 40+ endpoints across auth, sync, admin, KPIs, alerts, compliance, and chart data. Without interactive documentation, developers and integrators must read source code to understand the API.

## Decision

### springdoc-openapi 2.6.0
Added `springdoc-openapi-starter-webmvc-ui` for automatic OpenAPI 3.1 documentation generation from Spring MVC annotations.

### OpenApiConfig
- API title: "MOVA Cloud Server API"
- Version: 0.1.0
- JWT Bearer security scheme defined globally
- License: MIT

### Endpoints
- **Swagger UI:** `/swagger-ui.html` — interactive documentation with try-it-now
- **OpenAPI JSON:** `/v3/api-docs` — machine-readable spec for code generation

### Security
- Swagger UI and API docs endpoints are `permitAll` in `SecurityConfig`
- All other endpoints remain authenticated/authorized as before

### Configuration
- `springdoc.packages-to-scan: com.mova.server`
- `springdoc.paths-to-match: /api/v1/**`
- Operations sorted by HTTP method, tags sorted alphabetically

## Consequences

### Positive
- Interactive API explorer for developers
- OpenAPI spec enables client code generation (Swift, Kotlin, TypeScript)
- Security scheme documented — JWT Bearer token flow visible in Swagger UI
- All endpoints auto-discovered from controller annotations

### Negative
- Adds ~2MB to the artifact (springdoc + swagger-ui dependencies)
- API docs endpoint is public (no auth) — acceptable for internal API

## Test Coverage

| Test Class | Tests | Type |
|---|---|---|
| `OpenApiDocsTest` | 5 | Integration |
| **Total (cumulative)** | **96** | |

## Files Changed

**New:**
- `src/main/java/.../config/OpenApiConfig.java`
- `src/test/java/.../config/OpenApiDocsTest.java`

**Modified:**
- `pom.xml` — springdoc-openapi dependency
- `src/main/resources/application.yml` — springdoc config
- `src/main/java/.../config/SecurityConfig.java` — permit Swagger/docs endpoints
- `README.md` — API documentation section
