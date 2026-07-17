-- ============================================================
-- V2: Seed Noop tenant with OAuth + local clients
-- Tenant: Noop
-- Clients: Google, Apple, Microsoft, Evoveo
-- ============================================================

-- Create Noop tenant
INSERT INTO tenants (id, name, slug, status, deleted, version)
VALUES (
    '00000000-0000-0000-0000-000000000001',
    'Noop',
    'noop',
    'ACTIVE',
    false,
    0
)
ON CONFLICT (slug) DO NOTHING;

-- Create clients under Noop tenant
INSERT INTO clients (id, tenant_id, name, slug, status, deleted, version)
VALUES
    ('00000000-0000-0000-0000-000000000101', '00000000-0000-0000-0000-000000000001', 'Google',    'google',    'ACTIVE', false, 0),
    ('00000000-0000-0000-0000-000000000102', '00000000-0000-0000-0000-000000000001', 'Apple',     'apple',     'ACTIVE', false, 0),
    ('00000000-0000-0000-0000-000000000103', '00000000-0000-0000-0000-000000000001', 'Microsoft', 'microsoft', 'ACTIVE', false, 0),
    ('00000000-0000-0000-0000-000000000104', '00000000-0000-0000-0000-000000000001', 'Evoveo',    'evoveo',    'ACTIVE', false, 0
)
ON CONFLICT (tenant_id, slug) DO NOTHING;
