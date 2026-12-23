-- ============================================================
-- V1: Enterprise Multi-Tenant Auth Service Schema
-- Tables: tenants, clients, users, roles, permissions,
--         role_permissions, user_roles, refresh_tokens, audit_logs
-- ============================================================

-- ---------- TENANTS ----------
CREATE TABLE tenants (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name            VARCHAR(255) NOT NULL,
    slug            VARCHAR(100) NOT NULL UNIQUE,
    status          VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    deleted         BOOLEAN      NOT NULL DEFAULT FALSE,
    version         BIGINT       NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    created_by      UUID
);

-- ---------- CLIENTS ----------
CREATE TABLE clients (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id       UUID         NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
    name            VARCHAR(255) NOT NULL,
    slug            VARCHAR(100) NOT NULL,
    status          VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    deleted         BOOLEAN      NOT NULL DEFAULT FALSE,
    version         BIGINT       NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    created_by      UUID,
    UNIQUE(tenant_id, slug)
);

-- ---------- USERS ----------
CREATE TABLE users (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id       UUID         NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
    client_id       UUID         NOT NULL REFERENCES clients(id) ON DELETE CASCADE,
    email           VARCHAR(255) NOT NULL,
    password_hash   VARCHAR(255) NOT NULL,
    name            VARCHAR(255) NOT NULL,
    status          VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    deleted         BOOLEAN      NOT NULL DEFAULT FALSE,
    failed_login_count  INT      NOT NULL DEFAULT 0,
    locked_until    TIMESTAMPTZ,
    version         BIGINT       NOT NULL DEFAULT 0,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    created_by      UUID,
    UNIQUE(client_id, email)
);

CREATE INDEX idx_users_tenant   ON users(tenant_id);
CREATE INDEX idx_users_client   ON users(client_id);
CREATE INDEX idx_users_email    ON users(email);
CREATE INDEX idx_users_status   ON users(status);

-- ---------- ROLES ----------
CREATE TABLE roles (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name            VARCHAR(50)  NOT NULL UNIQUE,
    description     VARCHAR(500),
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- ---------- PERMISSIONS ----------
CREATE TABLE permissions (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name            VARCHAR(100) NOT NULL UNIQUE,
    description     VARCHAR(500),
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

-- ---------- ROLE_PERMISSIONS ----------
CREATE TABLE role_permissions (
    role_id         UUID         NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
    permission_id   UUID         NOT NULL REFERENCES permissions(id) ON DELETE CASCADE,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    PRIMARY KEY (role_id, permission_id)
);

-- ---------- USER_ROLES ----------
CREATE TABLE user_roles (
    user_id         UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    role_id         UUID         NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, role_id)
);

CREATE INDEX idx_user_roles_user   ON user_roles(user_id);
CREATE INDEX idx_user_roles_role   ON user_roles(role_id);

-- ---------- REFRESH_TOKENS ----------
CREATE TABLE refresh_tokens (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id         UUID         NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    token_hash      VARCHAR(512) NOT NULL,
    status          VARCHAR(20)  NOT NULL DEFAULT 'ACTIVE',
    expires_at      TIMESTAMPTZ  NOT NULL,
    revoked_at      TIMESTAMPTZ,
    replaced_by     UUID,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE INDEX idx_refresh_tokens_user       ON refresh_tokens(user_id);
CREATE INDEX idx_refresh_tokens_hash       ON refresh_tokens(token_hash);
CREATE INDEX idx_refresh_tokens_status     ON refresh_tokens(status);

-- ---------- AUDIT_LOGS ----------
CREATE TABLE audit_logs (
    id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    actor_id        UUID,
    actor_email     VARCHAR(255),
    tenant_id       UUID,
    client_id       UUID,
    action          VARCHAR(100) NOT NULL,
    resource_type   VARCHAR(50),
    resource_id     UUID,
    details         JSONB,
    ip_address      VARCHAR(45),
    user_agent      VARCHAR(500),
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

CREATE INDEX idx_audit_logs_actor    ON audit_logs(actor_id);
CREATE INDEX idx_audit_logs_tenant   ON audit_logs(tenant_id);
CREATE INDEX idx_audit_logs_action   ON audit_logs(action);
CREATE INDEX idx_audit_logs_created  ON audit_logs(created_at);

-- ============================================================
-- SEED DATA: Roles + Permissions
-- ============================================================

INSERT INTO roles (name, description) VALUES
    ('SUPER_ADMIN',   'Full system access — all tenants, clients, users'),
    ('TENANT_ADMIN',  'Manage their tenant — clients, users, invitations'),
    ('CLIENT_ADMIN',  'Manage users within their client'),
    ('USER',          'Standard user — login, profile, password change');

INSERT INTO permissions (name, description) VALUES
    ('tenant:read',         'View tenants'),
    ('tenant:create',       'Create tenants'),
    ('tenant:update',       'Update tenants'),
    ('tenant:delete',       'Delete tenants'),
    ('tenant:suspend',      'Suspend tenants'),
    ('client:read',         'View clients'),
    ('client:create',       'Create clients'),
    ('client:update',       'Update clients'),
    ('client:delete',       'Delete clients'),
    ('user:read',           'View users'),
    ('user:create',         'Create users'),
    ('user:update',         'Update users'),
    ('user:delete',         'Delete users'),
    ('user:disable',        'Disable users'),
    ('user:invite',         'Invite users'),
    ('dashboard:view',      'View admin dashboard'),
    ('profile:read',        'View own profile'),
    ('profile:update',      'Update own profile'),
    ('password:change',     'Change own password');

-- SUPER_ADMIN: all permissions
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM roles r, permissions p
WHERE r.name = 'SUPER_ADMIN';

-- TENANT_ADMIN: tenant-scoped management
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM roles r, permissions p
WHERE r.name = 'TENANT_ADMIN'
  AND p.name IN (
    'client:read', 'client:create', 'client:update', 'client:delete',
    'user:read', 'user:create', 'user:update', 'user:disable', 'user:invite',
    'dashboard:view', 'profile:read', 'profile:update', 'password:change'
  );

-- CLIENT_ADMIN: client-scoped user management
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM roles r, permissions p
WHERE r.name = 'CLIENT_ADMIN'
  AND p.name IN (
    'user:read', 'user:create', 'user:update', 'user:disable',
    'profile:read', 'profile:update', 'password:change'
  );

-- USER: self-service only
INSERT INTO role_permissions (role_id, permission_id)
SELECT r.id, p.id FROM roles r, permissions p
WHERE r.name = 'USER'
  AND p.name IN ('profile:read', 'profile:update', 'password:change');
