# AGENTS.md — working on MOVA

Guidance for anyone (human or AI agent) submitting a pull request. This is the high-signal map;
[`docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md) is the full guide (BLE safety contract, design-system
rules, add-a-metric/screen/command recipes), [`docs/BUILD.md`](docs/BUILD.md) covers signing/pairing,
[`docs/IOS.md`](docs/IOS.md) covers the iOS target, and [`docs/SCOPE.md`](docs/SCOPE.md) names the
specific WHOOP-app features that stay out of scope (and their local equivalents). Read this first;
follow the links for depth.

## What MOVA is (and the hard scope limits)

MOVA is a **local-first, offline-by-default** fitness companion built to work with **any band** —
devices plug in through a per-brand driver layer (see `docs/DEVICE_DRIVER_ARCHITECTURE.md` and
`docs/DEVICE_SUPPORT_ROADMAP.md`). Shipped support is WHOOP 4.0 and 5.0/MG straps (with
gated Oura support in the tree — behind `UnlistedBrand`, not a shipped supported
strap). It pairs over Bluetooth, stores everything in on-device SQLite, and computes recovery / strain
/ HRV / sleep locally. Users who sign in with a **MOVA account** get hosted sync to MOVA's backend —
their data is stored server-side and follows them across devices worldwide (device migration, restore
on reinstall). Users who don't create an account get the **fully offline, anonymous** experience
(iOS/Android ship build-from-source / sideload, not via the App Store): nothing leaves the device.

**Hosted backend + accounts (product model — see
[`docs/proposals/scope-change-hosted-backend.md`](docs/proposals/scope-change-hosted-backend.md)).**
MOVA runs a **MOVA-operated hosted backend** (`server/` in this repository). Signing in with a MOVA
account stores the user's data server-side — two-way sync over TLS per
[`docs/SYNC_PROTOCOL.md`](docs/SYNC_PROTOCOL.md) — so it follows them across devices and restores on
reinstall. Using the app **without an account remains fully supported** as the offline, anonymous
mode. The boundaries that hold:

- **Offline mode intact.** No account required for the full offline experience; the backend is never a
  prerequisite for the BLE strap path or any local feature.
- **Local authority.** On-device SQLite stays authoritative; sync is an independent background job that
  must never delay or interfere with strap sync (the #1314 precedent).
- **Parity.** The sync client must exist on **both** Swift (`Strand/`) and Android (`com.mova.*`)
  with byte-identical stored values and platform-neutral dedup keys.
- **Security & compliance.** The backend must meet the controls in [`docs/SCOPE.md`](docs/SCOPE.md)
  §"Hosted backend" before launch; secrets never live in-repo (`server/k8s/secrets.yml` is never
  committed).
- Issue #1314's default-off one-way self-hosted push remains available as the
  user-owned-endpoint export path; the hosted backend is the MOVA-operated counterpart.

These are hard constraints, not preferences. A PR is out of scope if it:
- makes the account **mandatory** — requires sign-in for core behaviour, depends on endpoint
  availability for the offline path, or breaks the no-account experience;
- sends data off-device without the explicit user consent boundary in
  [`docs/SCOPE.md`](docs/SCOPE.md) (the opt-in account, or #1314's one-way self-hosted push);
- adds analytics/telemetry/crash-reporting that phones home;
- adds WHOOP firmware, decompiled app code, logos/assets, or any DRM circumvention. MOVA is
  **clean-room interoperability** with hardware the user owns — keep it that way. (That bars
  *implementations* and literals, not every fact learned from one: a protocol offset may be
  re-derived with attribution as an unvalidated candidate — see the "facts vs code" bullet in
  [`docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md) before telling a contributor no.)

Licensing: MOVA is maintained by Evoveo Tech
and distributed under the PolyForm Noncommercial License 1.0.0 — see [LICENSE](LICENSE).
Contributions are inbound=outbound under the same license.

## Architecture at a glance

Core logic lives in **cross-platform Swift packages**; each platform is a thin app layer over them.
The **macOS app is the reference implementation**; **Android is a full shipped app**; **iOS is a
build-from-source target** folded into the same repo.

| Layer | Path | What lives here |
|---|---|---|
| Protocol (pure) | `Packages/WhoopProtocol`, `Packages/OuraProtocol` | BLE frame parse, CRC, command/event/packet decode. **No CoreBluetooth.** Builds on Linux; also builds the `whoop-decode` CLI. |
| Storage | `Packages/WhoopStore` | GRDB/SQLite persistence: migrations, streams, caches. |
| Analytics (pure) | `Packages/StrandAnalytics` | HRV / recovery / strain / sleep / correlation math. Database-free. |
| Import | `Packages/StrandImport` | WHOOP CSV + Apple Health importers. |
| Design system | `Packages/StrandDesign` | SwiftUI palette / components / charts. |
| macOS + shared app | `Strand/` (scheme **Strand**, product `MOVA`, macOS 13+) | `BLE/` (CoreBluetooth), `Collect/`, `Data/` (Repository), `Screens/`, `App/` (`RootView`/`ContentView` = sidebar shell). Shared with iOS where a file isn't macOS-only. |
| iOS-only app | `StrandiOS/` (scheme **MOVAiOS**, iOS 17+), `StrandiOSShared/`, `StrandiOSWidgets/`, `MOVAWatch*` | `StrandiOSApp` (@main), `RootTabView` (the iOS tab shell — no macOS analogue), iOS widgets, watch app. |
| Android app | `android/` (Kotlin, Compose, Room; flavors `Full`/`Demo`) | `com.mova.{ble,collect,data,ingest,analytics,protocol,ui,widget,…}` — mirrors the Swift layering with its own reimplementations. |

`project.yml` is the **XcodeGen source of truth**; `Strand.xcodeproj/` is generated — never hand-edit
or commit it. Re-run `xcodegen generate` after adding/removing files or editing `project.yml`.

**Where new code goes:** the more "wire-level" (bytes) or "math-level" a change is, the deeper into
`Packages/` it belongs — and the more it must be covered by a `swift test` that runs with no app, no
strap, no CoreBluetooth. Never add `import AppKit` / `import UIKit` / `import CoreBluetooth` under
`Packages/`; guard framework code with `#if canImport(AppKit)` / `#elseif canImport(UIKit)`.

## The cross-platform parity contract (the #1 rule)

Android is an independent reimplementation of the same logic, **not** a port that shares code with
Swift. So:

- **Analytics and stored data must be byte-identical across Swift and Kotlin.** If you change a
  decoder, an analytics formula, a migration, or a stored value on one platform, change the twin on
  the other in the same PR (or explicitly call out why not). "It's Compose vs SwiftUI" is *not* a
  license to let the numbers diverge.
- **Verify byte-identical by oracle, not by eye.** Extract the pure helper, compile the Swift twin
  standalone (`swiftc -O twin.swift main.swift -o t && ./t`) over the whole input space or a spread of
  cases, and paste that stdout verbatim as the expected literal in the Kotlin test. Reading the two
  implementations side by side does not catch what this does: it found a Swift helper trimming its input
  where the Kotlin one only checked blank-ness — invisible in review, and it would have surfaced as two
  field logs that disagreed. Note the oracle only guards the direction it is written in; a matching test
  on the other side is what stops Swift drifting.
- **UI parity is feature-level, not pixel-level.** SwiftUI Charts vs Compose Canvas legitimately
  differ; the *behavior* and the *data* must not.
- **Cross-platform hashes/dedup keys must use a platform-neutral algorithm** (e.g. FNV-1a over UTF-16
  code units) — never `hashValue` (Swift randomizes it) or Kotlin `hashCode` if the value crosses the
  `.movabak` boundary.
- **The `.movabak` backup whitelist is a byte-identical contract.** `BackupSettings.swift`
  (`Packages/WhoopStore`) and `BackupSettingsCodec` (`android/…/data/BackupSettings.kt`) must carry
  the same canonical keys + JSON kinds. Only Int/Double/String cross the wire — no dates/objects.
- **Room (Android) and GRDB (iOS) migrations must agree** on the resulting schema. Column order in a
  Room `CREATE TABLE` must match the entity field order; pin migrations with tests.

## Spec-driven development

Numbered feature work follows [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md): pick a spec from
[docs/ROADMAP.md](docs/ROADMAP.md) / [`specs/`](specs/), implement it on
`devin/<NNN>-<short-name>` from `main` — one feature per branch — verify against the spec's own
acceptance criteria, and keep [docs/PROGRESS.md](docs/PROGRESS.md) current (DRAFT / IMPLEMENTING /
IN REVIEW / ACCEPTED / BLOCKED — "compiles" is not "implemented"; BLE changes record which physical
device validated them). New specs copy [`specs/000-template.md`](specs/000-template.md): every
requirement and acceptance criterion gets a stable ID so review can point at one clause.

## Spec-driven development for Proactive MOVA

Follow [DEVELOPMENT.md](docs/REDESIGN_DEVELOPMENT.md) and keep [PROGRESS.md](docs/REDESIGN_PROGRESS.md) current.

1. **Refine requirements.** Start from [REQUIREMENTS.md](docs/REQUIREMENTS.md), the
   [roadmap](docs/REDESIGN_ROADMAP.md), and the applicable [feature spec](specs/). Check the current code for
   behavior to preserve. Link product requirements, record dependencies and scope, and give
   measurable acceptance criteria stable IDs. Ask the user about important product decisions,
   significant architectural changes, or blocking errors after diagnosis. Handle routine choices
   within the spec and record assumptions that affect acceptance.
2. **Plan and implement.** Map each criterion to its verification before coding. Work on one
   feature at a time and reuse existing components, data owners and tests. Keep the scope, design
   system, BLE safety and cross-platform contracts below in force.
3. **Branch safely.** Start new features from the current integration base, normally `main`, as
   `codex/<NNN>-<short-name>`. Continue existing work on its established branch. Preserve local
   edits, including Feature 001 on `feature/001-design-foundation`. Obtain explicit approval
   before committing or pushing.
4. **Run targeted tests first.** On Windows, use the build and test scripts in
   [Tools/android](Tools/android/). Use the same JDK 17 for Android Studio and the Gradle wrapper.
   Keep the default daemon and caches for normal iteration. Apply `--no-build-cache --rerun-tasks`
   to affected verification tasks after a branch switch. Before merging, run the full Android JVM
   regression suite and build both debug flavors.
5. **Validate in the emulator.** Use seeded Demo data, run applicable instrumentation checks, and
   inspect the spec's manual UI states and accessibility scenarios. Save relevant screenshots under
   ignored `android/captures/` and record their location and test conditions. Validate changed BLE
   behavior on a physical strap.
6. **Review and accept.** Have an independent reviewer check the actual diff against the spec and
   repository contracts. Resolve findings and record the reviewer and reviewed revision or diff.
   Record a result and evidence for each acceptance criterion before marking the feature accepted.
7. **Update documentation.** Update affected specs and project docs for agreed changes. Record the
   implementation status, validation outcomes, blockers and next action in PROGRESS.md.

## Long-running tasks and completion

When asked to implement, verify, monitor, or finish a feature, own the authorized work through
its stated completion criteria. A progress update is not a completion condition.

- **Keep the turn active while work is running.** If a command or tool returns a session ID,
  poll that session until it reports an exit status. Use bounded waits of up to 60 seconds
  and repeat as needed. A timeout or yield is a signal to continue polling. Report progress
  in commentary and resume monitoring without waiting for another user message.
- **Verify the final outcome.** Check actual exit codes, test reports, APK outputs, screenshots,
  and review results against the current working diff. A launched command or an earlier
  successful build does not establish that the current revision passes.
- **Recover autonomously.** Diagnose failures, fix in-scope issues and rerun affected checks.
  Monitor existing Gradle processes before starting another build in the same checkout.
  Run dependent verification tasks sequentially, avoiding concurrent writes to generated
  outputs and caches. Retry schema regeneration or cache-related failures only after
  identifying the cause, using the repository's build and test scripts.
- **Complete the feature gate.** Follow the feature's acceptance criteria through targeted
  tests, full regression, both APKs, emulator and applicable physical-device checks,
  independent review, and PROGRESS.md evidence. Commit and push when explicitly authorized.
- **Return a final answer only when the requested work is complete or genuinely blocked.**
  A running build, recoverable failure, pending review, or pending in-scope check is not a
  reason to stop. If a hardware dependency, missing authorization or material product decision
  actually blocks progress, finish independent checks first, then identify the specific
  blocker and evidence needed. Never mark an unverified criterion as passed.

This applies equally to work resumed after an interrupted turn. Reconcile existing processes
and artifacts before retrying. Honor an explicit request to stop or pause.

## Build, test & CI — and what actually validates your change

**This is the part people get wrong.** Know exactly what covers your change before you claim it works.

### Prerequisites (toolchain & packages)
Versions are pinned by the repo — install these before the loops below:
- **JDK 17** — Android + Gradle (`sourceCompatibility`/`jvmTarget` are 17 in `android/app/build.gradle.kts`).
  Gradle **8.7** is provisioned by `android/gradlew`; don't install a system Gradle.
- **Android SDK** — `platform-tools`, the platform matching `compileSdk` in
  `android/app/build.gradle.kts` (currently `platforms;android-35`), and the build tools selected by
  the Android Gradle Plugin. Point Gradle at it via `android/local.properties`
  (`sdk.dir=…`, gitignored) or `$ANDROID_HOME`.
- **Swift toolchain ≥ 5.9** — the pure packages declare `swift-tools-version: 5.9`; a 6.x toolchain builds
  them. On **macOS** this ships with Xcode (also required for the app targets); on **Linux** use a
  swift.org toolchain.
- **Linux system packages** (a swift.org toolchain tarball does not bundle its build/runtime deps):
  `build-essential libc6-dev` — the C runtime / crt objects the linker needs; without them `swift build`
  fails at link with `cannot find Scrt1.o … -lc`. Plus `libncurses-dev libxml2 libcurl4 zlib1g-dev
  libedit2 pkg-config unzip`.
- **Android build-tools on non-x86-64 Linux (e.g. arm64):** Google ships `aapt2` / `d8` as **x86-64 only**,
  so resource processing dies with `aapt2 … Syntax error` / `Exec format error` on an arm64 host unless x86
  emulation is present — install `qemu-user-static binfmt-support` and the kernel runs them transparently.
  macOS and x86-64 Linux are unaffected.

### Fast local loops
```bash
# THE GATE — local-first verification: the same checks CI runs, enforced
# before any push. One-time: Tools/install-hooks.sh wires it into `git push`
# via .githooks/pre-push.
Tools/check.sh            # diff-scoped gates vs origin/main; --quick | --all | --skip leg
# Swift packages (fastest; no Xcode, no strap):
cd Packages/WhoopProtocol && swift build && swift test     # also OuraProtocol
# Android JVM unit tests (run on Linux/macOS, no device):
cd android && ./gradlew testFullDebugUnitTest              # add --tests "com.mova.…" to filter
# After a branch switch, ALWAYS: --no-build-cache --rerun-tasks. Gradle can otherwise serve
# generated sources (Room/KSP) from the previous branch and fail classes you never touched.
cd android && ./gradlew compileFullDebugKotlin             # compile the whole app module
# macOS app (needs Xcode on macOS):
xcodegen generate && xcodebuild -project Strand.xcodeproj -scheme Strand \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

### What each CI job covers — and the gaps
| Workflow | Covers | Runner | Default state |
|---|---|---|---|
| `swift-packages.yml` | TWO jobs. `test`: `swift test` over **`Packages/**`** (WhoopProtocol, WhoopStore, StrandAnalytics, StrandImport, StrandDesign, MovaLocalAccess). `tools`: `swift build` + `swift test` over **`Tools/SleepBench`, `Tools/SleepPSG`, `Tools/Backfill`** — Backfill has no test target, so it is build-only. Path-filtered to those directories. | macos-15 | **active** |
| `app-build.yml` | Builds the **app targets** (`Strand` macOS + `MOVAiOS` iOS) **and runs `StrandTests`** on the macOS/`Strand` leg only — the iOS leg is compile-only. iOS leg needs **macos-26** (iOS 26 SDK / `glassEffect`). | macos-15 / macos-26 | **active** — auto-runs on PRs touching its paths (`Strand/**`, `StrandTests/**`, `StrandiOS*/**`, `MOVAWatch*/**`, `Packages/**`, `project.yml`). NO push trigger, so a direct commit to `main` needs a manual dispatch. |
| `android.yml` | `assembleFullDebug` + `testFullDebugUnitTest` | ubuntu | **active**, path-filtered to `android/**` |
| `source-hygiene.yml` | Doc comments that bind to nothing (`Tools/doc_comment_lint.py`) | ubuntu | **active** |
| `i18n-coverage.yml` | Diff-scoped translation gate (`Tools/i18n_audit.py --ci`) | ubuntu | **active** |
| `tools-python.yml` | `unittest discover` over `Tools/` and `Tools/linux-capture` | ubuntu | **active**, NO path filter. The core `Tools/` suites assert on product source (`test_home_i18n.py` reads `TodayScreen.kt`, `AppModel.swift`, the xcstrings catalogues), so no path list describes its inputs. Runs on every PR and every push to `main`. |
| `tools-python-windows.yml` | The `Tools/linux-capture` tests a second time, under legacy Windows console encodings | windows | **active**, path-filtered to `Tools/linux-capture/**`. Those tests read nothing outside their own package, and the runner bills at twice a Linux minute. |
| `prune-stale-branches.yml` | Deletes branches whose PR merged or closed unmerged | ubuntu | **active**, weekly + dispatch |
| `compliance-guard.yml` | App-store/Play pre-submission scan (`app-store-compliance` guard over the repo); any `[CRITICAL]` fails the job. Checks out `evoveotech/app-store-compliance` (upstream main + repo-waiver support, pending upstream merge) | ubuntu | **active**, path-filtered to app paths + weekly cron + dispatch |
| `fork-testing-build.yml` / `fork-release.yml` | Staging / release builds (apk + mac + ios) | — | on dispatch |

### The compliance gate (app-store / Play pre-submission scan)

The [`app-store-compliance`](https://github.com/mjmirza/app-store-compliance) playbook's guard scans
the repo for store-rejection patterns and exits 2 on any `[CRITICAL]`. It is wired in at four levels,
so the same scan runs however a build starts:

- **CI:** `.github/workflows/compliance-guard.yml` — clones the playbook and runs
  `Tools/compliance-check.sh --enforce`. It checks out **our fork** `evoveotech/app-store-compliance`
  (upstream `main` + the repo-waiver feature; flip back once upstream merges it).
- **Android:** `app:complianceGuard` in `android/app/build.gradle.kts` — runs only on `*Release`/bundle
  tasks or with `-PcomplianceCheck`. On Windows it invokes Git Bash **by absolute path**
  (`C:\Program Files\Git\bin\bash.exe`): a bare `bash` resolves to the WSL launcher via CreateProcess.
- **Apple:** `preBuildScripts` on the `Strand` + `MOVAiOS` targets in `project.yml` call
  `Tools/compliance-check.sh` (re-run `xcodegen generate` after touching them).
- **Agent hooks:** `.devin/hooks.v1.json` runs `.devin/hooks/compliance_adapter.py` on `exec` calls —
  it translates Devin's payload to the `tool_info.command_line` shape the guard understands, so an
  agent submit command is scanned before it runs. A user-level copy lives in Devin/Windsurf config.
- **Agent skill:** `.devin/skills/app-store-compliance/SKILL.md` — the full pre-submission audit
  playbook. Invoke it when a feature touches compliance-relevant surface (new permissions or
  entitlement keys, a new SDK, tracking/consent flows, payments, store metadata, account deletion,
  HealthKit/Health Connect data), when preparing a submission, or after a store rejection. The agent
  can also invoke it on its own; it is the model-triggered half of this gate.

The playbook is **not vendored** — the wrapper resolves it from `~/repositories/app-store-compliance`,
`$APP_STORE_COMPLIANCE_HOME`, or the installed hooks copy; with none found it skips cleanly (advisory)
or fails (strict). Levers, weakest-first:

- **`compliance-waivers.txt`** (repo root) — one finding id per line, `#`-comment carries the reason.
  Waived findings print `[WAIVED]` and count in `Summary. ... waived=N`; they never silently drop.
  Currently waives `APPLE-2.1-STAGING-BACKEND` (the flagged "localhost" strings are the Custom-AI
  private-endpoint validator, not a backend the app calls). The `evoveotech` fork implements this
  natively; `compliance_adapter.py` applies the same rule so the agent hook honors waivers even
  against plain upstream.
- **`APP_STORE_GUARD_OK=1`** — env or repo variable; lets a run pass with criticals standing. Broader
  and unaudited; prefer waivers.
- **`MOVA_COMPLIANCE_STRICT=1`** / `--enforce` — makes a missing playbook or criticals fail rather
  than warn; used by CI.

The scan proves code/config/manifests only. The human checks it cannot see (demo account, privacy
labels matching runtime, screenshots, review notes) are recorded in `.app-review-readiness.json`
(template in the playbook's `templates/`). MOVA ships build-from-source/sideloaded today, so findings
map to a *future* store submission — the gate exists so that day is not a surprise.

**The trap:** `swift-packages` does **NOT** compile the app targets. App-target Swift under
`Strand/`, `StrandiOS/`, `StrandiOSShared/`, `StrandiOSWidgets/` and the watch targets is validated by
**`app-build.yml`**, which runs automatically on relevant PRs and runs `StrandTests` on its macOS leg.
When changing app-target Swift, build locally with `xcodebuild … build` or verify that both Apple
build checks passed on the current PR head. A green package suite alone is not app-build evidence.
The workflow has no push trigger; a direct non-release commit to `main` needs an on-demand dispatch.

### Local walls (things that will *not* build where you expect)
- **On Linux:** `WhoopProtocol` / `OuraProtocol` (pure) build & test with a bare toolchain. The
  GRDB-linked packages need the snapshot-enabled SQLite build in [`docs/BUILD.md`](docs/BUILD.md) — with
  it, all four build AND test: `StrandAnalytics` (1523), `WhoopStore` (439), `StrandImport` (249) and
  `MovaLocalAccess` (9). Without those flags they fail with `sqlite3.h not found` (GRDB's CSQLite). `StrandDesign`
  needs SwiftUI and is macOS-only. Android JVM unit tests **do** run on Linux.
  **None of this is CI-enforced** — `swift-packages.yml` is macOS-only, so Linux support is honour-system
  and a change can break it silently.
- **App targets** (`Strand`, `MOVAiOS`) need **Xcode on macOS**; `StrandTests` runs only under
  `xcodebuild … test` on macOS — locally, or via `app-build.yml`, which does run it on the `Strand` leg.
  The workflow runs automatically on relevant PRs; verify its macOS test step passed on the current
  head. Writing app-target tests is not the same as having run them.
- **BLE behavior cannot be CI- or Linux-tested.** Anything on the CoreBluetooth / offload / live-HR
  path (`Strand/BLE`, `Strand/Collect`, Android `com.mova.ble`) must be **validated on a real strap**;
  compile-success proves nothing about connection behavior. Say what you tested on hardware.

## Hard rules before you touch these areas

- **BLE (read [`docs/CONTRIBUTING.md`](docs/CONTRIBUTING.md) §BLE safety contract first):** never add
  **destructive** commands — firmware/DFU, ship-mode, power-cycle, force-trim, fuel-gauge reset, or
  anything else that can brick, wipe, or permanently alter the device. The ban is on *destructive*, not
  on writing: most of the curated set writes (toggle realtime HR, arm/cancel the alarm, start/stop raw
  data), and reversibility is the test. A new non-trivial command is **issue-first** — justify why it is
  reversible, confirmation-gate it, never send it automatically, and document its payload and its
  on-device verification before any code. That is the bar `rebootStrap` (#166) and the Oura Test Centre
  feature-mode write (#2105) were each held to. A write whose effect cannot be shown to reverse is
  treated as destructive until proven otherwise. CRC-gate every inbound frame; keep the connection path
  stable; no hardcoded hex frame bytes in app code — protocol facts live in the decoders/schema.
- **`didBond` is load-bearing well beyond the handshake — check every reader before you make a strap
  deliberately not bond.** At least three independent mechanisms treat "connected but never bonded" as a
  fault to be corrected: the bond watchdog bounces the link once its window expires, the #982 never-bonded
  detector counts self-drops toward pausing auto-reconnect, and the bond-refusal give-up latches on it.
  A change that legitimately leaves a strap unbonded — suppressing an unanswerable handshake, deferring
  one while an OS pairing is in flight — silently re-arms all of them, and each will undo the change a few
  seconds or a few drops later while reporting a cause that never happened (#1635). Not-bonding is only
  evidence of a fault when we were actually *trying* to bond.
- **A diagnostic may only assert what it can attribute.** Repeatedly in the #1635 investigation a line
  claimed more than it observed and sent the diagnosis backwards: a `GATT_*` status rendered through the
  `BluetoothStatusCodes` table (different enumeration, colliding small integers), a bond declared from a
  completion nobody checked the characteristic of, "we write WITH RESPONSE" printed before the code that
  decides whether to write at all, "the strap refused" for a local `SecurityException`, and a *persisted*
  refusal blaming a strap for a read that our own in-flight pairing broke. Prefer silence, or name the
  gap. Conversely, do not let a path go quiet: replacing a wrong line with no line removed the evidence
  that identified the bug. Gate per-connect readouts behind the Test Centre domain; leave rare-event
  evidence (a state transition, a mismatch) always-on, since it costs nothing when nothing happens and is
  what is missing when someone reports a problem without Test Centre enabled.
- **Two readouts of one fact must not be able to disagree.** The same rule as the bullet above, one
  layer up: it applies to what a SCREEN states, not only to what a log line claims. The Alarms screen is
  the worked example. It carried two pickers both labelled "Wake time", holding different values, only
  one of which woke anybody (#2353), and the per-day list under the wind-down card silently re-timed the
  strap alarm while its copy said it moved the reminder (#1864). The repair work then introduced the
  same shape five more times: a line naming the base alarm time where an override day fires at another,
  a card that hid where its own time came from, a countdown for an alarm that would never arm, a
  countdown and its date stamp resolved from two clocks a tick apart, and a deadline printed three times
  in one card.
  Three defences, in order of preference: do not show the fact twice (the second copy is usually noise,
  as a date stamp beside figures that already carry the time); when it must appear twice, resolve both
  from ONE gated funnel and ONE clock, passed in rather than read separately; and gate that funnel on
  whether the thing will actually happen, since a countdown is a promise and an unarmed alarm has none
  to make. Counting gated call sites is the weak version of that last test and it passes while a fourth
  reader resolves the fact by itself: assert the single resolver instead.
- **A gate must be able to fail on the change that caused it.** The same rule again, moved out to CI:
  when a check cannot see what invalidates it, the failure lands on whoever pushes next and reads as
  their fault. Three live instances, all hit in one day. The parity-governance path filter excludes
  product source, so ordinary feature merges moved the derived sets, the stored authority stopped
  reproducing, and nothing reported it until the 04:17 schedule failed against a commit that changed
  none of it; that needed hand repair twice in a day, and in between, a contributor running
  `parity_ratchet.py --base origin/main` got an error belonging to main rather than to their branch.
  That half is now shut: the repository-acceptance suite, the one test in that workflow which is about
  PRODUCT source rather than about the scanner, runs on the unfiltered `tools-python` leg, and a guard
  in `test_core_tools_filter_covers_every_governance_tool_path` asserts it stays there. On the day it
  landed, a fourth merge had already turned main red by orphaning a function into a test-only call site,
  and three more PRs were then found drifting the authority before they merged, each with its own CI
  green against a base that no longer existed. The scanner's own unit tests stay path-filtered,
  which is correct: those genuinely are about the scanner. Note what the remedy was NOT. Naming product
  paths in the filter only moves the trap, because the list is whatever the assertions happen to read
  today, which is the #1691 lesson written into that same guard test after a `Tools/**` filter silenced
  a suite reading `TodayScreen.kt` and main carried it red through nine merges.
  The governance discovery floor is an exact count, so a legitimate future removal of one test prints
  "discovery is broken, not the suite" on main against a change that removed nothing. And GitHub's
  external-PR approval gate re-arms on every force-push, parking workflows at `action_required`, which the
  check-runs API reports as a total of zero rather than as a failure.
  Two defences. Never gate a CI poll on `failures == 0`: an approval-parked or not-yet-registered roster
  has no failures and is not green. Require `non-success == 0` plus a stable total plus a roster floor
  for the paths touched, which is the only thing that stopped a PR merging with its compile legs unrun
  (#2343). And where a gate's trigger structurally cannot include what invalidates it, say so in the
  error text, so the person holding the failure can tell whose it is.
- **Device / strap model resolution:** map a registry `model` label to a family through the ONE
  canonical resolver (`DeviceFamily.forRegistryModel` on both platforms), never a scattered
  string compare — the wizard stores `"4.0"`, other paths `"WHOOP 4.0"`, and single-spelling checks
  silently miss straps. Reads must thread the registry's **active** strap id, not a raw BLE address.
- **`doc_comment_lint` reports at the wrong line on purpose — do not chase it.** The baseline is a
  *per-file count* of grandfathered sites, not a set of line numbers (deliberately: a line-keyed baseline
  goes stale constantly). So adding one new detached doc comment makes the file overflow its budget and
  the failures print against **other, pre-existing** sites — often nowhere near your edit. Look at what
  you just inserted, not at the lines it names. The usual cause is inserting a declaration directly above
  an existing one, which lands your code between that neighbour's doc block and the thing it documents:
  insert **above the neighbour's doc block**, or after the previous declaration's closing brace.
- **Design system is law:** UI uses only design tokens — `StrandPalette` / `StrandFont` / shared
  components on Apple, `Palette` / `Metrics` on Android. No hardcoded colors, fonts, or spacing.
- **Migrations:** add a versioned migration + a test; never mutate an existing migration. Watch for
  data-loss traps (window-wide deletes, backfill rewrites) — prefer additive/transactional changes.
- **Deriving a physiological signal from raw sensor data — validate against the artifact, not one
  match:** the WHOOP optical/motion buffers are fixed-N-samples-per-record, so autocorrelation/spectral
  methods can manufacture a peak at the record period that *looks* physiological and coincidentally
  matches the WHOOP app on a stable night — that's why the PPG→HR estimate (#194) was withdrawn. A
  single "matched WHOOP" night is **not** validation. Prove the method **tracks a varying input**
  (different subjects, or nights where the true value moves; for synthetic tests, recover *multiple*
  injected values, not one). Until it does, land it as **instrumentation** (decode + store + log the
  estimate beside the incumbent) or behind a **default-off opt-in toggle** — never make it the
  default or feed it a downstream gate (recovery, illness) on thin evidence. (WHOOP 4.0 motion is
  separately too sparse to reliably stage sleep or tell in-bed from out-of-bed — see #345.)

## iOS / Android specifics worth knowing

- **iOS is `MOVAiOS`**, not `Strand`. `ContentView`/`RootView` (the macOS sidebar) are excluded from
  iOS; the iOS shell is `RootTabView`. A file shared with macOS (`TodayView`, `Repository`, analytics)
  must keep compiling for **both** — check the `Strand` (macOS) build too when you edit shared files.
- **Android** is Compose + Room, flavors `Full` (real) and `Demo`. Profile/prefs live in
  SharedPreferences; the DB is Room. UI state uses a `mutate {}` recomposition-counter idiom in places.
- iOS/macOS deployment targets: macOS 13.0, iOS 17.0 (see `project.yml`).

## PR & commit conventions

- **One concern per PR.** Keep a protocol change, a schema migration, and a UI change separate.
- **Use English for all repository-facing text:** PR titles and descriptions, commit messages,
  issues, review comments, documentation, and code comments. App translations remain in their
  intended target languages.
- **Leave issue closure to maintainers.** Reference related issues neutrally with `Refs #N`.
  Avoid GitHub auto-closing keyword + issue references in commit messages, PR descriptions, and
  comments, including quoted text; maintainers decide when a report is resolved and its issue can
  be closed.
- **Show your verification.** BLE → what you tested on hardware. Analytics → the method + a test.
  UI → confirms design tokens only. App-target Swift → that you compiled the app (CI won't).
- **Keep generated artifacts out of git** (`Strand.xcodeproj/`, `build/`, `.build/`, `*.app`,
  DerivedData). Commit `project.yml`, not the generated project. `Package.resolved` is fine.
- **Cross-platform:** if the change applies to both platforms, do both (or say why not).
- **Versioning (SemVer):** bump `MARKETING_VERSION` in `project.yml` **and** `versionName` in
  `android/app/build.gradle.kts` together; build numbers increment independently. The parts are
  counters, not decimals (`2.0.10` follows `2.0.9`).
- **Voice:** docs/comments are neutral, third-person, project-voice.
- **Provenance:** MOVA is Evoveo Tech's product under PolyForm NC —
  the copyright notice in LICENSE and NOTICE must not be
  removed.

When in doubt, open an issue to coordinate first, and prefer the smallest change that's correct and
covered by a test that runs without a strap.
