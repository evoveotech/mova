# ADR-003: Clean Architecture with Layered Packages

## Status
Accepted

## Context
The service needs a maintainable structure that separates concerns and enforces dependency direction.

## Decision
- **Domain**: Enums, exceptions — no dependencies on other layers
- **Persistence**: JPA entities, repositories — depends on domain
- **Security**: JWT, filters, config — depends on domain, persistence
- **Application**: Service layer (use cases) — depends on domain, persistence, security
- **API**: Controllers, DTOs — depends on application
- **Common**: Cross-cutting concerns (exception handling)
- **Audit**: Audit logging service
- **Infrastructure**: Bootstrap, OpenAPI config

Dependency direction: Domain ← Application ← Infrastructure ← API

## Consequences
- **Pro**: Clear separation of concerns
- **Pro**: Domain logic is testable without Spring context
- **Pro**: Easy to swap implementations (e.g., different persistence layer)
- **Con**: More packages/files than a flat structure
- **Con**: Some boilerplate for DTO mapping (mitigated by MapStruct in future)
