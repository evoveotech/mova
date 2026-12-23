# ADR-005: Milestone 1 — RBAC Enforcement

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M1 — RBAC Enforcement

## Context

The admin dashboard has 4 roles defined in the database (`SUPER_ADMIN`, `COMPLIANCE_OFFICER`, `SUPPORT_AGENT`, `READ_ONLY_AUDITOR`), and the `AdminJwtAuthFilter` already sets `ROLE_<NAME>` authorities in the SecurityContext. However, no `@PreAuthorize` annotations existed on any controller — every authenticated admin could access every endpoint regardless of role.

## Decision

Implement Spring Security method-level authorization using `@PreAuthorize` annotations on all admin controllers.

### RBAC Matrix

| Endpoint Category | SUPER_ADMIN | COMPLIANCE_OFFICER | SUPPORT_AGENT | READ_ONLY_AUDITOR |
|---|---|---|---|---|
| Dashboard, user list/search, user detail, chart data | ✅ | ✅ | ✅ | ✅ |
| Audit log | ✅ | ✅ | ❌ | ✅ |
| Suspend, ban, unsuspend, reset password, revoke sessions | ✅ | ❌ | ✅ | ❌ |
| Data export (GDPR Art 20) | ✅ | ✅ | ❌ | ❌ |
| Soft delete, hard delete | ✅ | ❌ | ❌ | ❌ |
| Admin account management (create/list/deactivate/reactivate) | ✅ | ❌ | ❌ | ❌ |

### Implementation

- **Class-level `@PreAuthorize`** on controllers that share the same role requirement for all endpoints
- **Method-level `@PreAuthorize`** on endpoints that need different restrictions within the same controller
- `@EnableMethodSecurity` already present on `SecurityConfig`
- `AdminAuthController.login` remains public (no auth required)
- `AdminAuthController.me` requires any admin role

## Consequences

### Positive
- Principle of least privilege enforced at the framework level
- 24 integration tests verify every role × endpoint combination
- No custom authorization logic — uses Spring Security's built-in `hasRole`/`hasAnyRole`
- Easy to audit: all access control rules visible in annotations

### Negative
- Adds one annotation check per request (negligible overhead)
- Role names are hardcoded in annotations (acceptable for 4 fixed roles)

## Test Coverage

| Test Class | Tests | Type |
|---|---|---|
| `RbacEnforcementTest` | 24 | Integration |
| **Total (cumulative)** | **69** | |

## Files Changed

**Modified:**
- `AdminController.java` — class-level + audit endpoint `@PreAuthorize`
- `AdminAuthController.java` — `me` endpoint `@PreAuthorize`
- `AdminManagementController.java` — class-level `@PreAuthorize` (SUPER_ADMIN only)
- `UserManagementController.java` — class-level + per-method `@PreAuthorize`
- `UserDataController.java` — class-level `@PreAuthorize`

**New:**
- `src/test/java/.../admin/RbacEnforcementTest.java`
