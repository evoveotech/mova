# Spec: Enterprise Multi-Tenant Authentication Service

## Objective
Build a production-ready Authentication & Authorization Service supporting multi-tenant SaaS hierarchy (Tenant → Client → User), RBAC with four roles, JWT-based auth with refresh token rotation, OAuth2 resource server, audit logging, and admin dashboard APIs.

## Tech Stack
- Java 21, Spring Boot 3.3.x, Spring Security 6
- Spring Data JPA, PostgreSQL 16, Flyway
- Maven, Docker, Docker Compose
- JWT (jjwt 0.12.x), OAuth2 Resource Server
- Bean Validation, MapStruct, Lombok
- OpenAPI/Swagger (springdoc-openapi)
- Testcontainers, JUnit 5, Mockito, RestAssured
- GitHub Actions CI

## Commands
```bash
Build:     mvn clean package
Test:      mvn test
Integration: mvn verify
Run:       mvn spring-boot:run
Docker:    docker-compose up --build
```

## Project Structure
```
auth-service/
├── src/main/java/com/noop/auth/
│   ├── domain/          # Entities, enums, value objects, domain exceptions
│   ├── application/     # Service layer (use cases)
│   ├── infrastructure/  # Config, external adapters
│   ├── api/             # REST controllers, DTOs, mappers
│   ├── security/        # JWT, OAuth2, SecurityConfig, filters
│   ├── persistence/     # JPA entities, repositories
│   ├── common/          # Shared utilities, exception handling
│   └── audit/           # Audit logging service
├── src/main/resources/
│   ├── application.yml
│   └── db/migration/    # Flyway SQL migrations
├── src/test/            # Unit + integration tests
├── Dockerfile
├── docker-compose.yml
├── pom.xml
└── docs/                # ADRs, ERD, sequence diagrams, Postman
```

## Code Style
- Clean architecture: domain → application → infrastructure → API
- Small classes, small methods, no God objects
- Self-documenting code, meaningful names
- Lombok for boilerplate, MapStruct for DTO mapping
- RFC 7807 Problem Details for all error responses
- Structured JSON logging (Logback + JSON encoder)

## Testing Strategy
- Unit tests: domain logic, service layer (Mockito mocks)
- Integration tests: full Spring context with Testcontainers PostgreSQL
- Security tests: JWT validation, RBAC enforcement, tenant isolation
- Controller tests: RestAssured for API endpoint testing
- Target: 90%+ coverage on auth, authorization, tenant isolation

## Boundaries
- **Always:** Run tests before commits, validate inputs, use @PreAuthorize
- **Ask first:** Schema changes, new dependencies, CI config changes
- **Never:** Commit secrets, store plaintext passwords, trust client-supplied tenant IDs

## Success Criteria
- All API endpoints functional (signup, login, refresh, profile, logout)
- Multi-tenant isolation enforced (no cross-tenant access)
- RBAC enforced via @PreAuthorize on all admin endpoints
- Refresh token rotation with reuse detection
- Audit logs for all security events
- Docker Compose brings up full stack
- CI pipeline runs build + tests + migrations
- 90%+ test coverage on core logic
