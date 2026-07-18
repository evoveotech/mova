# ADR-009: Milestone 5 — Compliance Reports + Audit Log CSV Export

**Date:** 2026-07-18
**Status:** Accepted
**Milestone:** M5 — Compliance Reports

## Context

Organizations using NOOP's cloud server need compliance reports for GDPR, HIPAA, SOC2, and CCPA frameworks. These reports summarize data access, user rights actions, security controls, and audit trail integrity over a configurable period. Additionally, compliance officers need to export the audit log as CSV for external audits.

## Decision

### ComplianceReportService
Generates framework-specific reports with sections covering key compliance requirements:

**GDPR:**
- Art 17 — Right to Erasure (soft/hard delete counts)
- Art 20 — Data Portability (export counts)
- Art 33 — Breach Notification (critical alert count)
- Art 32 — Security of Processing (suspended/banned user counts)
- Audit Trail Integrity (total audit entries)

**HIPAA:**
- §164.312(a) — Access Controls (RBAC, admin actions)
- §164.312(b) — Audit Controls (tamper-evident audit log)
- §164.502(b) — Minimum Necessary (data exports)
- §164.404 — Breach Detection (anomaly alerts)

**SOC2:**
- CC6 — Logical Access Controls (RBAC, admin logins, user management)
- CC7 — System Monitoring (audit entries, alerts, Micrometer metrics)
- CC8 — Change Management (admin creations/deactivations)
- CC9 — Risk Mitigation (suspended/banned users)

**CCPA:**
- §1798.100 — Right to Know (data exports)
- §1798.105 — Right to Delete (soft/hard deletes)
- §1798.120 — Right to Opt-Out (session revocations)
- §1798.125 — Non-Discrimination (audit trail)

### Audit Log CSV Export
- `exportAuditLogAsCsv(start, end)` — generates CSV with all audit entries in the period
- Columns: id, actor_type, actor_id, actor_email, action, target_type, target_id, ip_address, user_agent, created_at
- CSV escaping for commas, quotes, and newlines

### ComplianceController
- `GET /api/v1/admin/compliance/reports/{framework}?days=30` — generate report (SUPER_ADMIN, COMPLIANCE_OFFICER, READ_ONLY_AUDITOR)
- `GET /api/v1/admin/compliance/audit-log/export?days=30` — CSV download (SUPER_ADMIN, COMPLIANCE_OFFICER, READ_ONLY_AUDITOR)
- SUPPORT_AGENT role is excluded from compliance endpoints

## Consequences

### Positive
- All 4 major compliance frameworks covered
- Reports are generated on-demand with configurable time periods
- CSV export enables external audit submissions
- All report generation is audit-logged itself

### Negative
- Reports are point-in-time snapshots, not continuous monitoring
- No PDF generation — reports are JSON only (CSV for audit log)
- Framework requirements are hardcoded — adding new frameworks requires code changes

## Test Coverage

| Test Class | Tests | Type |
|---|---|---|
| `ComplianceReportTest` | 8 | Integration |
| **Total (cumulative)** | **91** | |

## Files Changed

**New:**
- `src/main/java/.../admin/dto/ComplianceReportResponse.java`
- `src/main/java/.../admin/service/ComplianceReportService.java`
- `src/main/java/.../admin/controller/ComplianceController.java`
- `src/test/java/.../admin/ComplianceReportTest.java`
