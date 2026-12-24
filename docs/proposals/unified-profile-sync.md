# Unified profile + provider visibility

> **Status: IMPLEMENTING.** Branch `feat/unified-profile`. Decision driver: hosted-sync users
> signing in on a second device got their health data back but silently lost their body profile
> (it lived only in UserDefaults), so analytics baselines diverged between devices. Industry
> precedent (Apple Health, Google Health, Bevel): identity and profile are *separate entities* —
> the profile is health data in the record, not an attribute of the login.

## 1. What is being proposed

Two changes, one surface:

1. **Unified profile.** One conceptual profile per user:
   - **Identity** stays in `user_account` + `oauth_connection` (auth, consent, status).
   - **Body profile** (date of birth, sex, weight, height, waist, HRmax override, HR-zone
     thresholds, manual steps coefficient) gets a new server-side `user_profile` entity so it
     follows the account across devices. On-device it remains in `ProfileStore` (UserDefaults /
     SharedPreferences) — the app still works fully offline with no account, and the profile
     stays editable without sign-in (hard scope rule: account never becomes mandatory).
2. **Unified "You" UI.** One screen combines the account header (avatar, display name, email,
   **sign-in provider** — Google / Apple / email) with the body-metric fields and sync state.
   Signed-out users see the same screen minus the account chrome. Replaces the separate
   Settings "Profile" card + "Account & sync" card.

## 2. Boundaries that hold (from the accepted hosted-backend proposal)

- **Account stays optional.** Profile editing, viewing, and all analytics work signed-out.
- **Local authority.** The merge is last-write-wins *per field*; the device is never forced to
  accept a server value blindly — a field only moves when the server's timestamp for that field
  is newer than the local edit time.
- **No new telemetry.** Profile sync carries only the fields below, only for signed-in users,
  inside the existing consent boundary (registration/OAuth already collects Terms + Privacy
  version + age attestation; `user_profile` inherits that consent record).
- **Parity.** Identical merge semantics and stored values on Swift and Kotlin, verified by
  oracle test (§5).

## 3. API contract (sync protocol v1.0, additive)

### 3.1 Account info — provider visibility

```http
GET /api/v1/account          Authorization: Bearer <access-token>

200 {"email","displayName","emailVerified","providers":["google"|"apple"],"hasPassword":true}
```

`providers` lists the linked `oauth_connection` rows; `hasPassword` is true when the account
also has a password credential. A password-only account returns `"providers":[]`. The client
also caches the provider used at sign-in so the chip renders offline.

### 3.2 Profile document

```http
GET /api/v1/profile          → 200 {document} | 404 when never stored
PUT /api/v1/profile          → 200 {merged document}
```

Document shape (both directions):

```json
{
  "fields": {
    "dateOfBirth": "1990-05-12",
    "sex": "male",
    "weightKg": 75.5,
    "heightCm": 178.0,
    "waistCm": 84.0,
    "hrMaxOverride": 0,
    "hrZoneThresholds": [180, 170, 160, 150, 140],
    "stepsManualCoefficient": 0
  },
  "fieldTimestamps": { "weightKg": 1720000000000 },
  "updatedAt": 1720000000000
}
```

- `dateOfBirth` is ISO-8601 `YYYY-MM-DD` (no timezone). `sex` ∈ `"male"|"female"|"nonbinary"`.
- `waistCm`/`hrMaxOverride`/`stepsManualCoefficient` use `0` = unset, matching `ProfileStore`.
- `hrZoneThresholds` is a 5-element int array; empty array = conventional %HRmax zones.
- `fieldTimestamps`: per-field client wall-clock epoch ms of that field's last edit. Absent
  field = epoch 0. `updatedAt` is the document's max field timestamp.

### 3.3 Merge policy (identical in Java, Swift, Kotlin)

For each known field independently:

```
if remoteTs > localTs → take remote value + remoteTs
else                  → keep local value + localTs   (ties and absent timestamps keep local)
```

Clock-skew caveat: two devices editing the same field within the skew window can order
arbitrarily — accepted for v1 (fields are user-edited, not sensor streams; wrong-order cost is
one stale body metric, self-healing on next edit). Whole-document LWW is *not* used: it would
let a stale device clobber unrelated newer fields.

### 3.4 Server storage

```sql
user_profile (
    user_id           UUID PK REFERENCES user_account(id) ON DELETE CASCADE,
    payload_encrypted BYTEA NOT NULL,   -- whole document, envelope-encrypted (V12 DEK path)
    created_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now()
)
```

- Whole-document envelope encryption (AES-256-GCM, per-user DEK) — DOB/sex/weight are
  GDPR Art-9-adjacent; the column never holds plaintext (the V5 schema comment already named
  these fields as encryption candidates).
- RLS `user_profile_tenant_isolation` policy, same template as V13.
- `ON DELETE CASCADE` covers GDPR erasure; the admin/self export path decrypts the document
  into the user's Art-20 export.

### 3.5 What does NOT sync (v1)

- **Avatar image** — local-only (binary blob path deferred; WHOOP-style avatars are not the
  goal anyway).
- **Engine outputs** — `stepsCalibrationCoefficient`, `stepsCalibrationSampleDays`,
  `stepsCalibrationConfidence`, `stepsHasBankedMotion`, `stepsCalibrationManual`: device-local
  fitted state, not user intent. `stepsManualCoefficient` (the user-set override) does sync.
- **`stepTicksPerStep`** — per-strap motion calibration; device-local.
- **Display prefs** (unit system, theme) — device-local.

## 4. Client behaviour

### Follow-up: settings shown alongside the profile

These changes are **not** part of the original V18 release:

| Setting | Scope and compatibility | Verification |
|---|---|---|
| Day cycle (implemented in the follow-up) | Optional `fields.dayCycleMode`: `"sleep_onset"` or `"midnight"`, with the existing per-field edit timestamp. An install that never selected a mode omits it; an older client omitting the field does not delete it. Deploy the accepting server **before** enabling new clients: the V18 validator rejects unknown fields. | Choose midnight on the phone, sync, then sync a second device. Verify the stored preference and the day boundary, including after restart. A subsequent legacy-client PUT must preserve it. |
| Avatar (proposed) | Keep already-selected images local unless the user explicitly enables account sharing. Use a separate, account-scoped image resource, not bytes in every profile PUT. Normalize dimensions, strip metadata, bound the decoded image size, and support removal on every device and account erasure. | No network upload before consent. Verify replace, remove, offline edit, and account switch without showing the previous account's image. |
| Strap step calibration (proposed) | Sync manual ticks-per-step **per physical strap**, not as a single user default. Establish a shared strap identity first; a platform-local Bluetooth identifier or the generic `my-whoop` label is insufficient. Keep automatically fitted calibration local. | Two receivers using the same strap get its manual factor; a second strap or unknown identity does not inherit it. |

**Effort is not a profile field.** Before changing its display, distinguish a
missing phone upload from an incomplete Mac pull. Account for new rows rather
than charging an update as another insert; choose a retention or capacity
policy explicitly rather than silently dropping old samples. For pulls, a
timestamp alone cannot resume inside an upload batch. Test a stable continuation
over the timestamp and natural key, including a page break inside one batch.
Previously skipped rows need an idempotent repair pull, not a reset of uploads
or local user data.

- **On sign-in:** `GET /api/v1/profile` → merge against local `ProfileStore` → apply winners.
  No server doc → PUT the local profile (first-device bootstrap).
- **On local edit while signed in:** stamp `fieldTimestamps[field] = now`, then schedule a PUT
  (piggybacks on the existing hosted-sync scheduler; no dedicated timer).
- **On hosted-sync pull cycle:** merge again (multi-device churn).
- **Provider chip:** `auth.providers` persisted beside the tokens at sign-in, refreshed from
  `GET /api/v1/account` when reachable; UI renders Google / Apple / Email badge(s).

## 5. Parity & verification

- The merge function is pure `(localFields, localTs, remoteFields, remoteTs) → merged` in both
  languages. The Swift version is compiled standalone and its stdout over a fixed case matrix is
  pasted verbatim as the Kotlin expected literal (the AGENTS.md oracle pattern), plus a mirror
  Kotlin test to stop Swift drifting.

### 5.1 Fixed merge case matrix (identical expectations on all three implementations)

Each row is `(localValue@localTs, remoteValue@remoteTs) → expectedValue`. `∅` = field absent
(treated as timestamp 0; an absent *value* means the side never had the field). All eight
known fields use the same rule — `weightKg` is the worked example; arrays/strings merge as
whole-field values, never element-wise.

| # | local | remote | expected | why |
|---|-------|--------|----------|-----|
| 1 | 70.0@100 | 75.0@200 | **75.0** | remote newer wins |
| 2 | 70.0@200 | 75.0@100 | **70.0** | local newer wins |
| 3 | 70.0@150 | 75.0@150 | **70.0** | tie → local (device authority) |
| 4 | 70.0@0 | 75.0@0 | **70.0** | both untimestamped → local |
| 5 | ∅ | 75.0@200 | **75.0** | field never set locally → remote fills it |
| 6 | 70.0@100 | ∅ | **70.0** | field never set remotely → local keeps |
| 7 | ∅ | ∅ | ∅ | stays absent |
| 8 | "1990-05-12"@100 | "1985-01-01"@50 | **"1990-05-12"** | timestamps decide, never the value |
| 9 | [180,170,160,150,140]@100 | []@200 | **[]** | whole-field win incl. empty array |

Returned `fieldTimestamps` carry the winning side's timestamp per field; `updatedAt` is the max.

- Server: `@WebMvcTest`/service tests for merge order, encryption round-trip, RLS scoping,
  export/delete coverage.
- UI: design tokens only (`StrandPalette`/`StrandFont`; `Palette`/`Metrics`); new strings go
  through the xcstrings catalogues + Android resources (i18n gate).

## 6. Open items for follow-up PRs

- Avatar blob sync (signed upload URL or a `BYTEA` column), version 2.
- HealthKit / Health Connect profile prefill (Bevel-style onboarding shortcut).
- Full E2E encryption (client-held keys) — out of scope for v1; envelope-encrypted at rest is
  the committed tier.
