# Implementation Plan: Enterprise Multi-Tenant Auth Service

## Overview
Build a complete multi-tenant authentication service with JWT, RBAC, refresh token rotation, audit logging, and admin dashboard APIs.

## Architecture Decisions
- **Clean architecture layers**: domain → application → infrastructure → API
- **Package-by-feature within layers**: group by tenant, auth, user, admin concerns
- **JWT + OAuth2 Resource Server**: Spring Security 6 with custom JWT decoder
- **Refresh token rotation**: store hashed tokens in DB, detect reuse → revoke session
- **Multi-tenant isolation**: tenant resolved from JWT claims, never from client input
- **Flyway for migrations**: versioned SQL, never auto-DDL
- **MapStruct for DTO mapping**: compile-time type-safe mappers
- **RFC 7807 Problem Details**: global exception handler with ProblemDetail

## Task List

### Phase 1: Foundation
- [ ] Task 1: Maven project scaffold (pom.xml with all dependencies)
- [ ] Task 2: Dockerfile + docker-compose.yml
- [ ] Task 3: application.yml + Spring Boot main class
- [ ] Task 4: Flyway migrations (all 9 tables)

### Checkpoint: Foundation
- [ ] Project compiles, Docker Compose starts, migrations run

### Phase 2: Domain + Persistence
- [ ] Task 5: Domain entities + enums
- [ ] Task 6: JPA entities + repositories
- [ ] Task 7: MapStruct mappers

### Phase 3: Security
- [ ] Task 8: JWT service (access + refresh token generation/validation)
- [ ] Task 9: SecurityConfig + OAuth2 resource server config
- [ ] Task 10: Custom JWT auth filter + tenant context resolver

### Phase 4: Application Services
- [ ] Task 11: AuthService (signup, login, refresh, logout)
- [ ] Task 12: TenantService + ClientService
- [ ] Task 13: UserService + AdminService
- [ ] Task 14: AuditService

### Phase 5: API Layer
- [ ] Task 15: Auth controllers (signup, login, refresh, profile, logout)
- [ ] Task 16: Admin controllers (tenant/client/user CRUD)
- [ ] Task 17: DTOs + request/response models
- [ ] Task 18: Global exception handler (RFC 7807)

### Checkpoint: Core Features
- [ ] All endpoints functional, auth flow works end-to-end

### Phase 6: Hardening
- [ ] Task 19: Rate limiting (login)
- [ ] Task 20: Account lock after failed attempts
- [ ] Task 21: Secure HTTP headers, CSRF config
- [ ] Task 22: Structured JSON logging

### Phase 7: Tests
- [ ] Task 23: Unit tests (domain + service layer)
- [ ] Task 24: Integration tests (Testcontainers)
- [ ] Task 25: Security tests (JWT, RBAC, tenant isolation)
- [ ] Task 26: Controller tests (RestAssured)

### Phase 8: Documentation + CI
- [ ] Task 27: README, ADRs, ERD, sequence diagrams
- [ ] Task 28: Postman collection
- [ ] Task 29: GitHub Actions CI pipeline
- [ ] Task 30: OpenAPI/Swagger config

## Risks and Mitigations
| Risk | Impact | Mitigation |
|------|--------|------------|
| Refresh token rotation complexity | High | TDD the rotation + reuse detection |
| Tenant isolation gaps | Critical | Integration tests for cross-tenant access |
| Flyway migration conflicts | Medium | Version all migrations, test with Testcontainers |
| MapStruct + Lombok conflicts | Low | Configure annotation processors in pom.xml |
