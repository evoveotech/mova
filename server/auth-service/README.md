# Enterprise Multi-Tenant Authentication Service

Production-ready Authentication & Authorization Service built with Java 21, Spring Boot 3.x, Spring Security 6, JWT, and PostgreSQL.

## Features

- **Multi-tenant SaaS hierarchy**: Tenant → Client → User
- **RBAC**: SUPER_ADMIN, TENANT_ADMIN, CLIENT_ADMIN, USER
- **JWT auth**: Access tokens (5 min) + refresh tokens (30 days) with rotation
- **Refresh token rotation**: Old token revoked on refresh, reuse detection revokes entire session
- **OAuth2 Resource Server**: Bearer token validation
- **Tenant isolation**: Tenant resolved from JWT claims, never client-supplied
- **Audit logging**: All security events logged with actor, action, IP, user agent
- **Rate limiting**: Login endpoint protected against brute force
- **Account lock**: Configurable failed attempt threshold with time-based lockout
- **RFC 7807 Problem Details**: Structured error responses
- **Structured JSON logging**: Logback JSON encoder for production
- **OpenAPI/Swagger**: Auto-generated API documentation
- **Docker Compose**: Full stack with PostgreSQL

## Quick Start

### Prerequisites
- Java 21+
- Maven 3.9+
- Docker & Docker Compose

### Run with Docker Compose
```bash
cd server/auth-service
docker-compose up --build
```

The service is available at `http://localhost:8081`.
Swagger UI: `http://localhost:8081/swagger-ui.html`

### Run Locally
```bash
# Start PostgreSQL
docker run -d --name auth-pg -e POSTGRES_DB=authdb -e POSTGRES_USER=auth -e POSTGRES_PASSWORD=auth -p 5433:5432 postgres:16-alpine

# Build and run
cd server/auth-service
mvn spring-boot:run
```

### Default Super Admin
- Email: `superadmin@auth.local`
- Password: `ChangeMe@123!`

Override via environment variables:
- `BOOTSTRAP_SUPER_ADMIN_EMAIL`
- `BOOTSTRAP_SUPER_ADMIN_PASSWORD`

### Seed Data (V2 Migration)
The **Mova** tenant is created automatically with four clients:

| Client | Slug | Purpose |
|--------|------|---------|
| Google | `google` | Google OAuth sign-in |
| Apple | `apple` | Apple Sign In |
| Microsoft | `microsoft` | Microsoft OAuth sign-in |
| Evoveo | `evoveo` | Local email/password signup for the MOVA app |

When a user signs up with a custom email (not via Google/Apple/Microsoft), they are assigned to the **Evoveo** client.

Fixed UUIDs for reference:
- Mova Tenant: `00000000-0000-0000-0000-000000000001`
- Google Client: `00000000-0000-0000-0000-000000000101`
- Apple Client: `00000000-0000-0000-0000-000000000102`
- Microsoft Client: `00000000-0000-0000-0000-000000000103`
- Evoveo Client: `00000000-0000-0000-0000-000000000104`

## API Endpoints

### Authentication
| Method | Path | Description |
|--------|------|-------------|
| POST | `/signup` | Create new user (requires tenantId + clientId) |
| POST | `/login` | Login with email + password |
| POST | `/refresh` | Refresh access token (rotates refresh token) |
| POST | `/logout` | Revoke refresh token |
| GET | `/profile` | Get current user profile |
| POST | `/profile/change-password` | Change password (revokes all sessions) |

### Token Response Format (OAuth2)
All auth endpoints (`/login`, `/signup`, `/refresh`) return:

```json
{
  "access_token": "eyJhbGci...",
  "token_type": "bearer",
  "refresh_token": "eyJhbGci...",
  "expires_in": 300,
  "scope": "all",
  "user_id": "14f52a49-2a81-4a2f-8b92-5fe4753ddfda",
  "jti": "394137b9-3cdb-4e27-84dc-c9b12c97e08c",
  "client_id": "00000000-0000-0000-0000-000000000104"
}
```

### Admin — Tenants (SUPER_ADMIN only)
| Method | Path | Description |
|--------|------|-------------|
| GET | `/admin/tenants` | List tenants (paginated, searchable) |
| GET | `/admin/tenants/{id}` | Get tenant by ID |
| POST | `/admin/tenants` | Create tenant |
| PUT | `/admin/tenants/{id}` | Update tenant |
| DELETE | `/admin/tenants/{id}` | Soft-delete tenant |
| POST | `/admin/tenants/{id}/suspend` | Suspend tenant |

### Admin — Clients (SUPER_ADMIN, TENANT_ADMIN)
| Method | Path | Description |
|--------|------|-------------|
| GET | `/admin/clients` | List clients (tenant-scoped) |
| POST | `/admin/clients` | Create client |
| DELETE | `/admin/clients/{id}` | Delete client |

### Admin — Users (SUPER_ADMIN, TENANT_ADMIN, CLIENT_ADMIN)
| Method | Path | Description |
|--------|------|-------------|
| GET | `/admin/users` | List users (tenant/client-scoped) |
| POST | `/admin/users` | Create user |
| PUT | `/admin/users/{id}` | Update user |
| DELETE | `/admin/users/{id}` | Delete user |
| POST | `/admin/users/{id}/disable` | Disable user |

### Admin — Audit Logs
| Method | Path | Description |
|--------|------|-------------|
| GET | `/admin/audit` | Paginated audit log (filterable by action, actor) |

## Database Schema

### Tables
- `tenants` — Top-level organizations
- `clients` — Sub-organizations within a tenant
- `users` — End users belonging to a client
- `roles` — RBAC roles (SUPER_ADMIN, TENANT_ADMIN, CLIENT_ADMIN, USER)
- `permissions` — Granular permissions
- `role_permissions` — Many-to-many role ↔ permission
- `user_roles` — Many-to-many user ↔ role
- `refresh_tokens` — Hashed refresh tokens with rotation tracking
- `audit_logs` — Security event audit trail

### Migrations
- `V1__init_schema.sql` — Base schema (9 tables + roles + permissions seed data)
- `V2__noop_tenant_clients.sql` — Mova tenant with Google, Apple, Microsoft, Evoveo clients

### Conventions
- All tables have `created_at`, `updated_at`, `version` (optimistic locking)
- Entities have `status` (ACTIVE/SUSPENDED/DISABLED) and `deleted` (soft delete)
- User uniqueness: `(client_id, email)`
- Refresh tokens stored as SHA-256 hashes, never plaintext

## Testing

```bash
# Unit tests only
mvn test

# Integration tests (requires Docker for Testcontainers)
mvn verify
```

### Test Coverage
- **Unit tests**: JWT generation/validation, refresh token hashing, rate limiting
- **Integration tests**: Full auth flow (signup, login, refresh, logout, profile)
- **Security tests**: Token validation, RBAC enforcement, tenant isolation
- **Controller tests**: Admin API CRUD operations

## Configuration

| Variable | Default | Description |
|----------|---------|-------------|
| `SPRING_DATASOURCE_URL` | `jdbc:postgresql://localhost:5433/authdb` | Database URL |
| `JWT_SECRET` | *(dev key)* | HMAC-SHA256 key (min 256 bits) |
| `JWT_ACCESS_TOKEN_TTL` | `300` | Access token TTL in seconds (5 min) |
| `JWT_REFRESH_TOKEN_TTL` | `2592000` | Refresh token TTL in seconds (30 days) |
| `ACCOUNT_LOCK_MAX_ATTEMPTS` | `5` | Failed login attempts before lock |
| `ACCOUNT_LOCK_DURATION_MINUTES` | `15` | Lock duration |
| `LOGIN_RATE_LIMIT_CAPACITY` | `5` | Max login attempts per window |
| `LOGIN_RATE_LIMIT_REFILL_MINUTES` | `1` | Rate limit refill window |

## Architecture

```
auth-service/
├── domain/          # Enums, domain exceptions
├── persistence/     # JPA entities, repositories
├── security/        # JWT, SecurityConfig, filters, rate limiting
├── application/     # Service layer (auth, tenant, client, user)
├── api/             # REST controllers, DTOs
├── common/          # Exception handling
├── audit/           # Audit logging service
├── infrastructure/  # Bootstrap, OpenAPI config
└── resources/
    ├── application.yml
    └── db/migration/ # Flyway SQL migrations
```

### Dependency Direction
```
Domain ← Application ← Infrastructure ← API
```

## Security Checklist

- [x] Passwords hashed with BCrypt (never stored plaintext)
- [x] JWT access tokens (5 min TTL) + refresh tokens (30 day TTL)
- [x] Refresh tokens stored as SHA-256 hashes in DB
- [x] Refresh token rotation with reuse detection
- [x] Tenant isolation enforced (tenant from JWT, not client input)
- [x] RBAC via `@PreAuthorize` on all admin endpoints
- [x] Rate limiting on login endpoint
- [x] Account lockout after configurable failed attempts
- [x] CSRF disabled for stateless API
- [x] Security headers (XSS protection, content-type nosniff, frame deny)
- [x] Audit logging for all security events
- [x] RFC 7807 Problem Details for error responses
- [x] Structured JSON logging in production
- [x] Soft delete for GDPR compliance
- [x] Optimistic locking via `@Version`
