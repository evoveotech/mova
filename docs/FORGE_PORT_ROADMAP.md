# FORGE_PORT_ROADMAP.md — porting selected `noop_forge` features into MOVA

> **Status:** DRAFT — proposal for sequencing, not evidence any item is done.
> **Source audited:** [`aa-phan/noop_forge`](https://github.com/aa-phan/noop_forge)
> `main` @ `3780fb2544` (fetched 2026-12-29 into `noop-upstream/main`; pin this
> revision for all gap audits — re-fetch deliberately, never silently).
> **Execution detail:** [`FORGE_PORT_FEATURES.md`](FORGE_PORT_FEATURES.md) —
> per-feature plans, port order, and the never-break list.

## What this is

`noop_forge` is a sibling fork of `ryanbr/noop` (the "NOOP AI" / DX fork,
upstream base `2a1de76098`, v12.1.0). It carries ~4,400 commits of its own work:
training plans, coach semantic memory, food/fasting logging, goals, weight,
race prep, integrations, plus a large fix set on subsystems MOVA shares.

**There is no shared git ancestry** — MOVA's history is a squashed import.
Nothing merges; everything ports. `git cherry-pick` only where the commit's
diff still lands on matching file context (the pure `Packages/` are closest);
renamed or restructured code is a manual port. Treat the fork as a **feature
reference implementation**, never a branch to pull wholesale.

**Branding is the constraint, not the blocker.** Every ported surface ships as
MOVA: `MOVA*`/`Mova*` naming, `StrandDesign`/`Palette` tokens, existing
navigation (classic **and** Neo on iPhone, Compose shell on Android), MOVA
terminology and i18n. No `NOOP*`/`Forge`/`Svea`/`DX` strings, assets, or
personas cross over. Attribution obligations are unaffected — see "Porting
contract" below.

## Source inventory (triage)

| Category | Items | Verdict |
|---|---|---|
| Feature areas (≈1,330 commits on paths MOVA lacks) | Training plans + MuscleMap, food/fasting, goals, weight, journal, race prep, Intervals.icu + Hevy integrations, cycle/stress/stress pages, `StrandWatchLink` | **Port candidates** — one feature per numbered spec; thin slice first (see milestones) |
| Shared-code fixes | WHOOP-4.0 `@80` control-word ≠ respiration; event-32 wear-detector decode; SQLite trigger-on-rename table rebuild; cursor reads (R-R, merged HR, gravity); batched per-second writes; backup memory clearing; strap-alarm repeat resend; HRV placeholder ≠ heartbeat; "one score per wake date" | **Port on a maintenance track** — reproduce the bug in MOVA first; several may already be fixed differently |
| Verified already absorbed | v25 optical window (#30), `@82` SpO2 candidate gating, `SleepStageVocabulary.canonicalStage`, Banister female multiplier | **Skip** |
| Fork machinery | DX release trains, sideload-source publishing, in-app roadmap feed refreshes, fork docs/attribution files, agent-runs logs, upstream-merge commits | **Skip** |
| Architecture conflicts | `NoopCoreJNI` + `android/swift-core` (Swift core shared with Android over JNI), `StrandPush` (overlaps `server/` + #1314 self-hosted push), `SemanticMemory` + bundled `Vendor/` model + coach persona | **Out of scope** — see "Not this program" |

## Porting contract (applies to every ported item)

1. **Parity first.** Any decoder, formula, migration, or stored value gets a
   Kotlin twin in the same PR, verified byte-identical by oracle per
   `AGENTS.md`. Never adopt the fork's JNI shared-core approach — MOVA keeps
   the independent reimplementation.
2. **MOVA schema, not theirs.** Fork WhoopStore migrations run to ~v130 on
   their own numbering. Port schema *content* onto MOVA's next migration
   number on both GRDB and Room; keep column order matching entity fields;
   update the `.movabak` whitelist in the same PR.
3. **Sync contract.** New mutable tables join `SyncStreams.mutable` (both
   `SyncModels.swift` and `SyncModels.kt`) and the server registry together —
   account users get the feature's records synced; offline users keep the full
   local experience. Sync never blocks the strap path (#1314 precedent).
4. **Attribution.** Both repos are PolyForm Noncommercial 1.0.0; fork
   additions are © DX23876. Keep required notices and the ATTRIBUTION trail
   for ported code — rebranding is not a reason to strip credit. Do not copy
   artwork, datasets, or model weights without a separate licensing check.
5. **BLE safety contract unchanged.** Ported protocol facts go through the
   decoder layer with CRC gating; no new write commands without the
   issue-first reversibility bar. Physical strap validation is recorded for
   anything touching the connection path.
6. **One spec, one branch.** Each ported feature is a `specs/NNN-*.md` copied
   from `000-template.md` (stable FR/AC IDs), implemented on
   `devin/NNN-short-name` from `main`, tracked in `docs/PROGRESS.md`.
   Numbering continues from 026.

## Design coverage rules

Visual parity with the fork is **explicitly not a goal** — behavior parity is.
Every ported surface rebuilds in MOVA idiom:

1. **Name the surface per design system in the spec.** A ported feature lists
   its home in each shell it touches: iPhone classic page, iPhone Neo variant
   (gated via `NeoDesign.enabled` per `docs/NEO_DESIGN.md` — never a second
   forked page set), macOS sidebar surface, Android Compose screen, and
   watch/complications where applicable. A feature that intentionally skips a
   shell records that in the spec — silence is a gap, not a decision.
2. **Reuse MOVA containers.** Classic surfaces use `StrandDesign` components;
   Neo pages follow the `neo*`/`classic*` dual-declaration pattern; Android
   uses the approved Data-Focused Modern components. Fork layout code is
   reference only — it does not carry over.
3. **States are part of the design.** Each spec includes empty, error,
   insufficient-data, and permission-denied states in MOVA idiom — not just
   the happy path the fork screenshots show.
4. **Strings enter MOVA's i18n pipeline.** The fork's translations do not
   carry over (they reference its brand and terms). The `i18n-coverage` CI
   gate applies to ported strings like any other.
5. **Net-new surfaces need a design decision first.** If a feature has no
   existing MOVA home, the spec records the approved placement/style decision
   (same bar as the Proactive MOVA Figma-gated features) before
   implementation.
6. **macOS is not an afterthought.** As the reference implementation it gets
   the ported feature's surface too, or the spec documents why it defers.

The per-screen visual audit itself happens inside each feature's spec ("Existing
reusable components" + wireframe sections) during M0-style gap work — auditing
all ~4,400 fork commits' design deltas up front is impractical and most are
irrelevant to what we actually port.

## Milestones

### M0 — Gap audit (exit: audit table accepted)

For each milestone-1 candidate, run the same fixture on both MOVA platforms
and against the fork's behavior: record `source commit | fork behavior |
MOVA iOS | MOVA Android | gap | decision (covered / adapt / defer)`.
Deliverable is the audit table, not code. Starting fixture for goal
eligibility: *workout logged → weekly goal created → does the pre-goal workout
count? Then move the workout to another week.*

### M1 — Goal progress clarity (first pilot)

In the existing Goals/Workout surfaces (no new tab, no Today card): the user
can see which saved workouts count toward an active weekly goal, and why.
Acceptance: create a goal, log a workout, **switch App design (Neo ⇄
classic)** — goal and count survive the switch — then move the workout to
another week; both platforms agree offline. If the audit finds MOVA already
correct and legible on both designs, close without a port.

### M2 — Training plans, thin slice

One complete flow only: schedule a session → complete or move it → see planned
vs completed in Workout. Progression logic, strength visualization
(MuscleMap), smart-trainer/FTMS control, and race prep are follow-on specs,
not this milestone. Reuse the fork's plan/reconcile semantics as the
reference; the store, UI, and naming are MOVA's.

### M3 — Proactive insight on existing Today guidance

One deterministic, evidence-backed rule added to the existing
recommendations surface (spec-019 pattern): shows the evidence used, links to
the underlying record, withholds when data is missing or stale. No separate
feed, persona, or model. Coach semantic memory is a later, separately-reviewed
decision (offline-embedding privacy review required).

### M4 — Nutrition & integrations (separate decisions, not a bundle)

Weight trends, food/fasting, Hevy import, Intervals.icu sync — each its own
spec, scheduled only if it clears the gap audit. Prefer user-initiated import
over two-way sync for third-party integrations; nothing here may require an
account or delay a branding release.

## Not this program

Explicitly deferred — record reasons here so the decision is findable:

- **JNI shared core** (`NoopCoreJNI`, `android/swift-core`) — conflicts with
  the independent-Kotlin parity contract.
- **`StrandPush`** — overlaps MOVA's hosted `server/` + #1314 self-hosted
  push; needs an architecture decision before any port.
- **Coach semantic memory / bundled embedding model / persona** — privacy and
  product review required; the deterministic-rule route (M3) ships first.
- **Fork release/feed/docs machinery** — branding noise, no user value.
- **Upstream-merge commits** — already in MOVA's base via `ryanbr/noop`.

## Change and verification gates

- `Tools/check.sh` gates every push; run the diff-scoped legs for the paths
  touched.
- `swift test` on the touched `Packages/`; `testFullDebugUnitTest` +
  `compileFullDebugKotlin` for Android; `xcodebuild` app build whenever
  app-target Swift changes (no default CI covers it).
- UI changes: both themes + enlarged text, **both** iPhone design modes where
  the surface exists in each, plus the Android Compose counterpart.
- Every ported fix lands with a reproducer or the explicit note "verified
  absent in MOVA" in the audit table — never "probably already fixed."
- PROGRESS.md rows move DRAFT → ACCEPTED on evidence only; hardware-affecting
  ports name the strap that validated them.
