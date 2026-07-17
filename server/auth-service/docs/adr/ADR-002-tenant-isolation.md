# ADR-002: Multi-Tenant Isolation via JWT Claims

## Status
Accepted

## Context
The service supports multi-tenant SaaS. Users must never access data from another tenant. Client-supplied tenant IDs cannot be trusted.

## Decision
- Tenant ID is embedded in the JWT access token as a claim
- `TenantContext` (ThreadLocal) is populated from JWT claims during authentication
- All queries automatically filter by tenant ID from `TenantContext`
- Client-supplied tenant IDs in request bodies are ignored for authorization purposes
- SUPER_ADMIN is the only role that can bypass tenant filtering

## Consequences
- **Pro**: Tenant isolation is enforced at the framework level, not per-endpoint
- **Pro**: No risk of horizontal privilege escalation through parameter tampering
- **Con**: Tenant ID is baked into token — changing tenants requires re-authentication
- **Con**: ThreadLocal context must be cleaned up to prevent context leakage

## Alternatives Considered
- **Subdomain-based tenant resolution**: Would require DNS/SSL management
- **Header-based tenant ID**: Vulnerable to client tampering
- **Database-level RLS**: PostgreSQL Row Level Security — considered for future hardening
