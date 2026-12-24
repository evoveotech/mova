# NNN — <Feature name>

> **Status:** DRAFT | IMPLEMENTING | IN REVIEW | ACCEPTED | BLOCKED
> **Branch:** `devin/NNN-short-name` · **Depends on:** <NNN or none> · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

<One paragraph: what this feature is and why it exists.>

## User stories

- As a user, I can <outcome>.
- As a user, I can <outcome>.

## Product reference

<Link the proposal / design doc / roadmap row this implements, e.g.
[`docs/proposals/….md`](../docs/proposals/x.md), [`docs/DEVICE_SUPPORT_ROADMAP.md`](../docs/DEVICE_SUPPORT_ROADMAP.md).>

## Functional requirements

- FR-01: <requirement with a verifiable edge>
- FR-02: …

## Non-functional requirements

- NFR-01: <performance / memory / compatibility constraint>
- NFR-02: …

## Scope and out of scope

In scope: <paths / layers>. Out of scope: <explicit exclusions — name the tempting
adjacent work that is NOT this spec>.

## UI wireframe

```text
<ASCII sketch if the spec has a UI surface; delete the section if not.>
```

## Existing reusable components

<Components / stores / pure helpers that already exist and MUST be reused rather than
re-implemented. Verify exact coverage against current source before implementation.>

## Affected source files

<Concrete paths, both platforms where the parity contract applies: `Strand/…`,
`Packages/…`, `android/app/src/main/java/com/mova/…`, `server/…`.>

## Dependencies on other features

<NNN specs or external prerequisites (entitlements, hardware, server deploys).>

## Cross-platform parity plan

<What must be byte-identical Swift ⇄ Kotlin, which pure helper is the oracle, and how
the oracle test is produced (compile the Swift twin standalone, paste stdout verbatim
as the Kotlin expected literal, plus the mirror test). Delete only if nothing stored
or computed crosses platforms.>

## Measurable acceptance criteria

- AC-01: <observable, testable statement>
- AC-02: …

## Automated testing requirements

<Which suite(s): `swift test` in `Packages/<name>`, `testFullDebugUnitTest` filters,
`StrandTests` (on-demand CI only — must be run locally or via `app-build.yml` dispatch),
server tests. Name new test files.>

## Manual validation requirements

<Device/emulator/hardware states to exercise. BLE changes MUST say which physical
device validates them and record that validation in PROGRESS.md — compile-success
proves nothing about connection behavior.>

## Definition of Done

<The checklist: implemented, parity-twin landed or explicitly waived, automated checks
green (and which ones), manual validation recorded, reviewer recorded, PROGRESS.md
updated, docs updated.>
