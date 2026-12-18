-- ============================================================
-- V6: Rebrand the seeded tenant Noop -> Mova
--
-- V2 seeded tenant 'Noop' (slug 'noop'). Flyway migrations are
-- immutable once applied, so the rename lands as its own migration:
-- fresh databases converge (V2 seeds, V6 renames) and already-applied
-- databases get the rename in place. Clients reference the tenant by
-- id, not slug, so they are unaffected.
-- ============================================================
UPDATE tenants SET name = 'Mova', slug = 'mova'
WHERE slug = 'noop';
