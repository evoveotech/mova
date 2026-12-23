# Design Review: Enterprise Multi-Tenant Auth Service

## Trade-offs

### 1. JWT vs Opaque Tokens
**Decision**: JWT for access tokens, DB-backed refresh tokens.
- **Trade-off**: JWT cannot be individually revoked without a blocklist. We accept this because access tokens are short-lived (5 min). For immediate revocation, refresh tokens are DB-backed and can be revoked instantly.
- **Future**: If instant access token revocation is needed, introduce a Redis-based JWT blocklist.

### 2. Refresh Token Rotation Complexity
**Decision**: Rotate on every refresh, detect reuse → revoke entire session.
- **Trade-off**: Adds complexity to the refresh flow and requires DB writes on every refresh.
- **Benefit**: Strong protection against token theft — if an attacker steals a refresh token, the legitimate user's next refresh will detect reuse and revoke everything.

### 3. ThreadLocal Tenant Context vs Explicit Parameter
**Decision**: ThreadLocal `TenantContext` populated from JWT claims.
- **Trade-off**: ThreadLocal can leak if not cleaned up. We mitigate by clearing in the filter after request processing.
- **Alternative**: Pass tenant ID explicitly to every service method — more verbose but safer. Consider for future hardening.

### 4. Soft Delete vs Hard Delete
**Decision**: Soft delete (`deleted = true`) for tenants, clients, users.
- **Trade-off**: Data accumulates, queries must always filter `deleted = false`.
- **Benefit**: GDPR compliance (right to erasure can anonymize PII while retaining audit trail), recoverability.

### 5. Single Database vs Per-Tenant Databases
**Decision**: Single PostgreSQL database with `tenant_id` column on every table.
- **Trade-off**: No physical isolation between tenants. A bug in tenant filtering could expose cross-tenant data.
- **Mitigation**: All queries filter by tenant ID from JWT claims (not client input). Integration tests verify tenant isolation.
- **Future**: For high-security tenants, consider PostgreSQL Row Level Security (RLS) or per-tenant schemas.

## Assumptions

1. **One user per email per client**: Uniqueness is `(client_id, email)`, not global. The same email can exist in different clients.
2. **Tenant ID is immutable**: Once a user is created, they cannot change tenants. Re-creation is required.
3. **Roles are predefined**: The four roles (SUPER_ADMIN, TENANT_ADMIN, CLIENT_ADMIN, USER) are seeded at migration time. Custom roles require a schema change.
4. **Bootstrap super-admin**: Created on first startup via env vars. In production, this should be done via a secure initialization script, not env vars.

## Future Scalability Improvements

### SSO (Single Sign-On)
- Add SAML 2.0 or OIDC provider integration
- Support external identity providers (Okta, Auth0, Azure AD)
- Map external identities to internal users via an `identity_providers` table

### MFA (Multi-Factor Authentication)
- Add TOTP-based MFA (Google Authenticator, Authy)
- Add WebAuthn/FIDO2 support for passwordless auth
- Store MFA secrets encrypted in a `user_mfa` table
- Require MFA for TENANT_ADMIN and SUPER_ADMIN roles

### OIDC Provider Mode
- Expose `/userinfo`, `/.well-known/openid-configuration` endpoints
- Support `id_token` generation
- Act as an OIDC provider for downstream services

### Tenant-Specific Identity Providers
- Allow each tenant to configure its own SSO provider
- Add `tenant_identity_providers` table (tenant_id, provider_type, config_json)
- Support per-tenant login flows (e.g., Tenant A uses Okta, Tenant B uses Azure AD)

### Performance
- **Redis for rate limiting**: Replace in-memory Bucket4j with Redis-backed distributed rate limiting
- **Redis for refresh token cache**: Cache active refresh token hashes to reduce DB lookups
- **Database read replicas**: Route read-heavy queries (profile, audit log) to replicas
- **Connection pooling**: Tune HikariCP for production load

### Security Hardening
- **PostgreSQL RLS**: Enable Row Level Security policies for defense-in-depth tenant isolation
- **JWT blocklist**: Redis-based blocklist for instant access token revocation
- **IP allowlisting**: Per-tenant IP restrictions for admin endpoints
- **Anomaly detection**: Flag unusual login patterns (new geolocation, new device, off-hours)
- **Password breach checking**: Integrate Have I Been Pwned API on signup/password change

### Observability
- **Distributed tracing**: OpenTelemetry integration for request tracing across services
- **Metrics**: Micrometer + Prometheus for auth-specific metrics (login success rate, token refresh rate, active sessions)
- **Alerting**: Alert on spike in failed logins, token reuse detection, account lockouts

## Security Review Checklist

- [x] Passwords hashed with BCrypt (cost 10+)
- [x] No plaintext token storage (refresh tokens hashed with SHA-256)
- [x] JWT signed with HMAC-SHA256 (min 256-bit key)
- [x] Access token TTL = 5 minutes
- [x] Refresh token TTL = 30 days, rotated on every use
- [x] Refresh token reuse detection → session revocation
- [x] Tenant ID from JWT claims, never from client input
- [x] `@PreAuthorize` on all admin endpoints
- [x] Rate limiting on login (Bucket4j)
- [x] Account lockout after configurable failed attempts
- [x] CSRF disabled (stateless API)
- [x] Security headers (XSS, content-type, frame-options)
- [x] CORS configured (tighten for production)
- [x] Audit logging for all security events
- [x] RFC 7807 Problem Details for errors
- [x] Soft delete for GDPR compliance
- [x] Optimistic locking via `@Version`
- [x] No sensitive data in JWT claims (no passwords, no PII beyond email)
- [x] Input validation on all endpoints (Bean Validation)
- [x] SQL injection prevention (JPA parameterized queries)
- [ ] HTTPS enforcement (terminate at reverse proxy)
- [ ] Secret management (use Vault or cloud KMS in production)
- [ ] Dependency vulnerability scanning (Dependabot/OWASP Dependency-Check)
