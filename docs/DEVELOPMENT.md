# DEVELOPMENT.md — spec-driven development

How a numbered feature goes from [`docs/ROADMAP.md`](ROADMAP.md) to merged. This loop
exists so an agent (Devin, or a human) can pick up any `specs/NNN-*.md` file and carry
it to acceptance with no tribal knowledge. Status lives in
[`docs/PROGRESS.md`](PROGRESS.md) — keep it current.

## The loop

1. **Refine requirements.** Start from the roadmap and the applicable
   [feature spec](../specs/). Check the current code for behavior to preserve — the
   spec says what, the code says what already works. Give every requirement and
   acceptance criterion a stable ID. Ask the user about product decisions,
   significant architectural changes, or blockers after diagnosis; handle routine
   choices inside the spec and record assumptions that affect acceptance.
2. **Plan and implement.** Map each acceptance criterion to its verification *before*
   coding. One feature per branch, one branch at a time. Reuse existing components,
   data owners, and test harnesses — the spec's "Existing reusable components"
   section is a floor, not a suggestion. The contracts in `AGENTS.md` (parity, BLE
   safety, design tokens, offline/account-optional scope) bind every spec.
3. **Branch safely.** Branch from `main` (or the integration base the spec names) as
   `devin/<NNN>-<short-name>`. Continue existing work on its established branch.
   Preserve local edits. Get explicit approval before committing or pushing.
4. **Run targeted tests first.** Use the fast loops from `AGENTS.md` §"Fast local
   loops": `swift test` in each touched `Packages/<name>`,
   `cd android && ./gradlew testFullDebugUnitTest` (after a branch switch add
   `--no-build-cache --rerun-tasks` or Gradle may fail classes you never touched).
   App-target Swift (`Strand/`, `StrandiOS*/`) has **no default CI** — build it
   yourself: `xcodegen generate && xcodebuild -project Strand.xcodeproj -scheme
   Strand -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build`. Before
   merge, run `Tools/check.sh` (the same diff-scoped gates the Local Gate workflow
   runs) and the full Android JVM suite.
5. **Validate like a user.** Exercise the spec's manual-validation section: Demo
   flavor / seeded data on Android, the app on macOS/iOS for UI specs, and — for
   anything on the CoreBluetooth / `com.mova.ble` path — a **physical device**.
   BLE behavior cannot be CI-tested; record what hardware you validated on and
   what remains unvalidated. Save captures under an ignored directory and note
   their location in PROGRESS.md.
6. **Review and accept.** An independent pass checks the actual diff against the
   spec and the repo contracts — not the diff you intended. Resolve findings,
   record the reviewer and reviewed revision in PROGRESS.md, and record a result
   plus evidence for each AC before marking the feature ACCEPTED.
7. **Update documentation.** Update the spec's status header, affected docs
   (`docs/FEATURES.md`, `docs/DEVICE_SUPPORT_ROADMAP.md`, `docs/SCOPE.md`, …), and
   PROGRESS.md: implementation status, validation outcomes, blockers, next action.

## Long-running tasks and completion

When asked to implement, verify, or finish a spec, own the authorized work through
its stated acceptance criteria. A progress update is not a completion condition.

- **Verify the final outcome, not a remembered one.** Check actual exit codes and
  test reports against the *current* working diff — an earlier green build does not
  prove the current revision passes.
- **Status honesty.** PROGRESS.md uses the spec status vocabulary only (DRAFT /
  IMPLEMENTING / IN REVIEW / ACCEPTED / BLOCKED). "Compiles" is not "implemented";
  "implemented" is not "validated on hardware."
- **Recover autonomously.** Diagnose failures, fix what is in scope, and re-run the
  failing check. Escalate with evidence only after reasonable options are exhausted.
