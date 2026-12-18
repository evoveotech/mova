-- V5__pgcrypto_extension.sql
-- Enable pgcrypto for column-level encryption of PII and health data.
-- This enables pgp_sym_encrypt/pgp_sym_decrypt for sensitive columns
-- such as user_profile.date_of_birth, user_profile.sex, journal.notes, etc.
-- Actual column encryption will be applied in later migrations per the data model design.

CREATE EXTENSION IF NOT EXISTS pgcrypto;
