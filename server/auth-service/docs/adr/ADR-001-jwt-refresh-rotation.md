# ADR-001: JWT with Refresh Token Rotation

## Status
Accepted

## Context
The auth service needs a stateless token mechanism that supports short-lived access tokens and long-lived refresh tokens. Refresh tokens must be revocable and detect reuse.

## Decision
- **Access tokens**: JWT, 5-minute TTL, contains userId, email, tenantId, clientId, roles
- **Refresh tokens**: JWT with JTI, 30-day TTL, stored as SHA-256 hash in `refresh_tokens` table
- **Rotation**: On `/refresh`, old token is revoked and replaced with a new one. `replaced_by` tracks the chain.
- **Reuse detection**: If a revoked token is presented, all active tokens for that user are revoked immediately.

## Consequences
- **Pro**: Stateless access token validation (no DB lookup needed for access tokens)
- **Pro**: Refresh token reuse detection provides strong security against token theft
- **Con**: Refresh requires DB lookup (acceptable — refresh is infrequent)
- **Con**: Token rotation means clients must update stored refresh token after each refresh

## Alternatives Considered
- **Opaque tokens**: Would require DB lookup for every request — too slow
- **Non-rotating refresh tokens**: Simpler but vulnerable to replay attacks
- **Redis-based token store**: Would add infrastructure complexity
