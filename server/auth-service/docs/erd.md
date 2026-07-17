# Entity Relationship Diagram (ERD)

```
┌─────────────────────┐
│      tenants         │
├─────────────────────┤
│ id (PK, UUID)       │
│ name                │
│ slug (UNIQUE)       │
│ status              │
│ deleted             │
│ version             │
│ created_at          │
│ updated_at          │
│ created_by          │
└──────────┬──────────┘
           │ 1:N
           ▼
┌─────────────────────┐
│      clients         │
├─────────────────────┤
│ id (PK, UUID)       │
│ tenant_id (FK)      │──────► tenants.id
│ name                │
│ slug                │
│ status              │
│ deleted             │
│ version             │
│ created_at          │
│ updated_at          │
│ created_by          │
│ UNIQUE(tenant_id,   │
│        slug)        │
└──────────┬──────────┘
           │ 1:N
           ▼
┌─────────────────────┐
│       users          │
├─────────────────────┤
│ id (PK, UUID)       │
│ tenant_id (FK)      │──────► tenants.id
│ client_id (FK)      │──────► clients.id
│ email               │
│ password_hash       │
│ name                │
│ status              │
│ deleted             │
│ failed_login_count  │
│ locked_until        │
│ version             │
│ created_at          │
│ updated_at          │
│ created_by          │
│ UNIQUE(client_id,   │
│        email)       │
└──────────┬──────────┘
           │ N:M
           ▼
┌─────────────────────┐      ┌─────────────────────┐
│    user_roles        │      │       roles          │
├─────────────────────┤      ├─────────────────────┤
│ user_id (FK)        │─────►│ id (PK, UUID)       │
│ role_id (FK)        │─────►│ name (UNIQUE)       │
│ created_at          │      │ description         │
│ PK(user_id, role_id)│      │ created_at          │
└─────────────────────┘      │ updated_at          │
                             └──────────┬──────────┘
                                        │ N:M
                                        ▼
                             ┌─────────────────────┐
                             │  role_permissions    │
                             ├─────────────────────┤
                             │ role_id (FK)        │
                             │ permission_id (FK)  │
                             │ created_at          │
                             │ PK(role_id, perm_id)│
                             └──────────┬──────────┘
                                        │
                                        ▼
                             ┌─────────────────────┐
                             │    permissions       │
                             ├─────────────────────┤
                             │ id (PK, UUID)       │
                             │ name (UNIQUE)       │
                             │ description         │
                             │ created_at          │
                             └─────────────────────┘

┌─────────────────────┐
│   refresh_tokens     │
├─────────────────────┤
│ id (PK, UUID)       │
│ user_id (FK)        │──────► users.id
│ token_hash          │
│ status              │
│ expires_at          │
│ revoked_at          │
│ replaced_by (UUID)  │
│ created_at          │
│ updated_at          │
└─────────────────────┘

┌─────────────────────┐
│    audit_logs        │
├─────────────────────┤
│ id (PK, UUID)       │
│ actor_id            │
│ actor_email         │
│ tenant_id           │
│ client_id           │
│ action              │
│ resource_type       │
│ resource_id         │
│ details (JSONB)     │
│ ip_address          │
│ user_agent          │
│ created_at          │
└─────────────────────┘
```
