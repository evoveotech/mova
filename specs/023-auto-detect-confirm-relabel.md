# 023 — Quiet workout detection, 24-hour review and saved history

> **Status:** DRAFT
> **Branch:** `devin/023-auto-detect-relabel` · **Depends on:** none · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

**Product decision:** replace the unsolicited "Looks like a workout" card with a user-opened
**Last 24 hours** review in Workouts. The reported failures are a prompt on waking and one during
an ordinary walk. Elevated heart rate can be real without the wearer intending to exercise.
Suppressing interruptions is a UI guarantee; identifying every workout correctly is not.
Keep detection opt-in. Users choose whether to confirm each workout themselves or authorize MOVA
to identify and save supported workouts for them. Both paths lead to the same database-backed
history. Only the opportunity to review an unsaved activity expires after 24 hours.

Preserve three useful parts of the earlier draft:

1. **Stop re-prompting the same physical bout after a dismiss.** Today the card store suppresses
   only the *exact* `"startSec:endSec"` token that was dismissed, but the detector's span edges are
   first/last elevated-sample timestamps — they drift as more HR data syncs in (backfill, an
   open window extending, two spans merging). A drifted re-detection produces a new token, survives
   the filter, and the card re-appears. The legacy `dismissedDetected` tombstones already match by
   interval overlap precisely because drift happens; the card store must match the same way.
2. **Confirm-and-relabel on save.** "Save it" currently always writes the
   generic sport `"Workout"`. The save flow gains the existing sport picker so the confirmed bout
   lands under the right label. Automatic saving is a separate permission, not implicit in review.
3. **Manual life-activity labels.** Keep the seven requested picker additions. None is a
   prediction or a default explanation for a heart-rate change.

## User stories

- As a user, when I dismiss "Looks like a workout", the same session never re-prompts — even after
  the strap syncs more samples and the detected window's edges move by seconds or minutes.
- As a user, I can wake up or walk to the shops without being asked if I exercised. Later I can
  review multiple possible activities, save the ones I recognize and ignore the rest.
- As a user, I know when each opportunity expires and where to find my saved workouts next week.
- As a user who does not open MOVA daily, I can let it quietly identify and save my workouts,
  see which entries MOVA created, and correct its mistakes without them returning on the next sync.
- As a user, tapping "Save it" lets me pick the real sport (Run, Strength, Sex, …) so history and
  strain attribute it correctly, instead of always "Workout".
- As a user, I can label sessions with life activities the catalogue previously lacked (Sex,
  Commuting, Housework, Yard work, Dog walking, Ice bath, Sauna).

## Product reference

[Oura's review flow](https://support.ouraring.com/hc/en-us/articles/360063022993-Automatic-Activity-Detection)
separates detection from confirmation. MOVA's [workout tracker](017-workout-tracker.md) already
owns manual entry and saved history. This draft uses those paths; it does not propose a second
workout database or claim clinical accuracy.

[Garmin Move IQ](https://support.garmin.com/en-US/?faq=zgFpy8MShkArqAxCug5wC6)
distinguishes a recognized movement event from an activity in workout history; compatible watches
offer a separate [automatic start option](https://support.garmin.com/en-US/?faq=vV8trfTjiF9f3X9ninHZR8).
[WHOOP](https://support.whoop.com/s/article/Automatic-and-Manual-Activity-Detection?language=en_US)
describes combining movement and HR and allowing uncertain classifications. MOVA adopts the
distinction between detecting exertion, naming a sport and authorizing a write, not proprietary
algorithms or another device's accuracy claims.

## Functional requirements

- FR-01: The card dismissal store keeps the `"startSec:endSec"` token format and storage keys
  unchanged (`workouts.autoDetectDismissed`), but suppression changes from exact-token match to
  **interval overlap**: a candidate is suppressed when it shares any second with a stored dismissed
  span (same half-open semantics as the legacy tombstones: `candidate.start < spanEnd &&
  spanStart < candidate.end`). Exact match remains trivially covered by overlap.
- FR-02: The suppression predicate is a single pure function shared conceptually across platforms:
  `AutoWorkoutDetector.isSuppressed(candidate:dismissedSpans:)` in `Packages/StrandAnalytics` and
  its Kotlin twin in `com.mova.analytics`. Both call sites convert stored tokens to spans once, then
  delegate — the card store and the legacy tombstone store go through the SAME predicate (legacy
  keeps half-open overlap; card tokens now parse to spans and match identically).
- FR-03: Documented tradeoff (accept): if the merge step fuses a dismissed bout with a NEW adjacent
  bout into one window, overlap suppression hides the whole merged window. The new bout resurfaces
  as its own span on the next scan once it no longer merges. This is preferable to re-prompting
  dismissed work, and is asserted by a named test.
- FR-04: "Save" on a pending review item opens the existing sport picker (iOS/macOS `StartWorkoutSheet` /
  `WorkoutSelectionScreen`; Android `SportPickerField`/`StartWorkoutSheet`), action verb "Save".
  Choosing a sport writes the manual-style row under THAT sport name via the unchanged
  `WorkoutSource.buildManualRow` / `WorkoutEditing.buildManualRow` path. The previous one-tap
  generic save is preserved as the picker's highlighted default ("Workout").
- FR-05: "Not a workout" explicitly dismisses only that item, durably. Navigating back, closing
  the review, or cancelling the picker is *not* dismissal. Leave all still-eligible items available.
- FR-06: Remove proactive suggestion cards in all Today designs. No modal, banner, notification,
  vibration, badge escalation or expiry reminder on detection, sync, wake, foreground or restart.
  A stable Workouts navigation entry is enough. Classifying completed bouts never starts live recording.
- FR-07: Catalogue additions, byte-identical name strings on both platforms, all GPS-off / Android
  EXTRA (no dedicated Health Connect type): `Sex`, `Commuting`, `Housework`, `Yard work`,
  `Dog walking`, `Ice bath`, `Sauna`. Positioned after the existing WHOOP-parity batches, before
  `Other`. `KnownWorkoutType` (StrandDesign `SportIcon`) and the Android `sportIcon` mapping gain
  cases in the same PR — the file header makes this mandatory.
- FR-08: New names are stored verbatim (DATA, not localized), but display strings go through the
  existing `WorkoutSource.displaySport` / Android display path; translation entries are added for
  all shipped locales (the `i18n-coverage` gate enforces this).

- FR-09: **Evidence before eligibility.** Treat the existing 12-minute, resting-HR + 30 bpm
  detector as a *candidate generator*, not a decision. Score only completed bouts: require at
  least two minutes of subsequent valid below-threshold HR; a stopped stream is not an ending.
  Split at HR gaps over 90 seconds *before* applying duration/merge rules; never merge across
  such gaps, known sleep or off-wrist intervals. Reject invalid timestamps and invalid samples
  using the existing ingestion validity rules; duplicates do not increase coverage.
- FR-10: **Conservative evidence policy (proposed v1, not calibrated).** Require a measured
  resting baseline, a supported on-wrist movement signal and a known latest sleep end before
  admitting an automatic candidate. Exclude sleep and the first 30 minutes after waking from
  the evidence; only an independently qualifying bout after that boundary can enter review.
  Require sustained exertion *and* corroborating movement above the ordinary-walking range.
  HR alone, elapsed duration alone or a nonzero step count is insufficient. Before enabling a
  strap/firmware combination, define its motion units, ordinary-walk cutpoint, minimum valid
  coverage and duration above cutpoint in a versioned decision table, freeze it before held-out
  evaluation and meet AC-08/AC-09. Missing context, missing calibrated cutpoint or ambiguous
  evidence means **abstain**. Do not substitute the existing generic motion floor as proof of
  exercise. Walking and lifting remain valid *manual* choices even when the detector abstains.
- FR-11: **Last 24 hours** lists *all* eligible, unsaved, undismissed bouts, newest end first
  (then newest start), not raw HR samples and not just the latest suggestion. Show local date/time,
  duration, observed HR, a plain-language reason and save deadline. Say "Possible activity",
  not "You exercised". Empty state: "No activities to review. You can still add a workout."
  If data is unavailable, say that instead of implying the wearer was inactive.
- FR-12: **Rolling expiry.** Use Unix seconds and a single injected clock. A completed bout with
  end `E` is reviewable iff `E <= now < E + 86_400` and all other gates pass. Anchor to activity
  end, not discovery, dismissal, sync or local midnight. Example: a bout ending Monday 08:10 UTC,
  first synced Tuesday 07:10 UTC, has one hour left. At Tuesday 08:10 UTC it is neither listed
  nor saveable from review. A later sync of the same samples never restarts the clock. Read enough
  earlier context to evaluate a bout crossing the lookback boundary; don't truncate its start.
- FR-13: **Data lifecycle.** Persist eligible pending summaries in the user's local SQLite store,
  separate from workout rows; read them after restart without waiting for a strap resync. Exclude
  expired summaries on every query and purge them on the next local maintenance/open. Never delete raw
  samples, saved workouts, scores or an entire day's history. Re-evaluate at the nearest expiry
  while visible and on resume, refresh and save. No background timer or network needed. The
  opt-out hides review and stops detection; it does not erase saved history or dismissals.
- FR-14: **Manual save boundary.** In the local database write transaction recheck deadline, current
  eligibility, dismissal and saved overlap (including imported/manual sessions). Serialize review
  actions for the same bout. Concurrent taps, retry after a crash, or another screen saving first
  yield at most one workout. Report success only after commit; on storage failure roll back and
  offer retry while eligible. If the picker crosses expiry say "Review expired; nothing saved."
  Saved items leave review and appear in normal Workouts history even after 24 hours, offline,
  after relaunch, and with detection disabled. Ordinary user edits/deletion remain supported.

- FR-15: **Consent and modes.** Settings offers **Off**, **Review before saving** and
  **Let MOVA identify and save workouts**. Off remains the fresh-install default; migrate the
  existing opt-in to Review, never to automatic saving. Review copy: "Save within 24 hours
  of the activity ending." Auto copy: "Recognized workouts are saved to history. Uncertain ones
  stay in review for 24 hours." Display which sports the connected strap actually supports.
  Auto requires explicit consent on this installation; don't enable it by sync or backup restore.
  Store mode and effective-from time durably. Changing to Auto never promotes older pending
  items. Switching Auto off blocks unfinished automatic writes and preserves committed workouts.
- FR-16: **Which workout?** After FR-09/10 establish *that* a workout happened, evaluate a
  versioned on-device classifier against the device's validated classes. Initial targets:

  | History label | Evidence to validate, in addition to the workout gate | Counterexample |
  |---|---|---|
  | Walking | Sustained purposeful walking gait and step cadence with elevated exertion | Pottering around after waking, ordinary errands |
  | Running | Repeated running gait signature and cadence distinct from walking | Fast walking with elevated HR |
  | Swimming | Repeated swim-stroke motion distinguishable from land exercise | Rowing, repetitive arm movements, missing underwater samples |

  For each device/firmware and class, freeze feature definitions, sample coverage, units, integer
  score threshold and minimum lead over the runner-up before validation. Reject ties, unknowns,
  poor coverage and unsupported classes. HR or a missing GPS trace alone never names a sport.
  Do not infer pool versus open water; add the neutral `Swimming` label to both catalogues and
  use a neutral external mapping or documented fallback. Existing specific swim rows stay intact.
  Other sports require independent validation before auto-save. Never infer a sensitive activity.
- FR-17: **Decision at sync, independent of opening Workouts.** When a completed bout passes
  detection, apply the following rules after excluding saved, dismissed and user-deleted spans:

  | Mode at processing | Validated, unambiguous sport | Type uncertain but workout eligible |
  |---|---|---|
  | Off | No candidate or workout write | Same |
  | Review | Pending until FR-12 deadline; user chooses whether/what to save | Same, no type suggested |
  | Auto | Commit one labelled workout without a tap, even on delayed sync | Pending only while FR-12 permits; otherwise no write |

  For the Auto write the whole bout must begin at or after the current uninterrupted Auto
  consent began; recheck consent inside the commit. Earlier bouts follow Review expiry, not a
  retroactive import. Process newly ingested/backfilled intervals with bounded context, not just
  the Today query: e.g., a qualifying run delivered 36 hours late can be auto-saved if consent
  covered it and is still active. Never reclassify the entire archive on opt-in or model upgrade.
- FR-18: **Stored history contract.** In the existing local DB, persist source identity, original
  start/end UTC seconds, available duration/HR summary, canonical sport (nullable for pending),
  classifier version and decision reason. Keep missing metrics null; reference existing samples
  rather than copying biometric streams. Pending rows carry expiry; saved workouts have no review
  TTL. Distinguish user-confirmed from MOVA-auto in history/detail. Both are retrievable by date,
  newest first, offline. Only saved rows enter workout totals and normal saved-workout sync.
  Use an atomic promotion/upsert and platform-neutral identity independent of sport name; reconcile
  overlapping rescans of the same bout before insertion. A user's relabel wins over later sync;
  deleting an auto-saved workout suppresses its re-creation. Neither rescoring nor a change of
  mode may overwrite an imported/manual workout. Preserve history across upgrades.

## Non-functional requirements

- NFR-01: Read bounded local evidence off the UI thread; coalesce refreshes. Do not delay BLE
  ingestion, start a sensor, request GPS, or run continuous polling to populate this screen.
- NFR-02: Match additive GRDB/Room migrations, indexes by owner/source and time, and uniqueness
  constraints; preserve existing workout identities, labels and dismissal token format. Keep
  pending rows device-local and out of backups; test saved-history backup/restore and hosted
  sync on both clients, including provenance. A restore must not start a new automatic writer.
- NFR-03: Stored sport names are never localized; only display strings translate.
- NFR-04: Detection + suppression stay pure/headless in `Packages/StrandAnalytics` /
  `com.mova.analytics` — no CoreBluetooth, no I/O, runnable under `swift test` and
  `testFullDebugUnitTest`.
- NFR-05: No account required, no telemetry of behaviour, no pending items in hosted sync,
  exports, logs or widgets. User-confirmed and auto-saved rows follow existing workout sync/export controls. Never
  infer sensitive labels such as Sex. Local evaluation reports use consented, de-identified
  fixtures; do not commit identifiable timestamps or biometric recordings.

## Scope and out of scope

In scope: local evidence quality, sport classification and abstention, Workouts review and expiry, opt-in automatic save and
suppression, picker reuse and the seven catalogue additions.

Out of scope: unvalidated sport inference, cloud classification, a Journal/behaviours feature;
new BLE commands; changing daily strain/recovery calculations; proactive prompting.

## UI wireframe

```text
Workouts > Last 24 hours                 Saved workouts >
Possible activity | Mon 14:05-14:32 | 27 min | Avg HR 148
Heart rate and movement stayed elevated. Available until Tue 14:32.
[Save...]  [Not a workout]
Save... > Choose activity > Running > Save > View in workout history
History > Monday > Running | Saved by MOVA > Edit activity / Delete
```

## Existing reusable components

- `AutoWorkoutDetector.detect` + `DetectedWorkout` / `SavedWorkoutSpan` — pure candidate layer
  (`Packages/StrandAnalytics/.../AutoWorkoutDetector.swift`; Kotlin twin
  `com.mova.analytics.AutoWorkoutDetector`).
- `Repository.selectAutoDetectCandidate` / `AutoWorkoutPrefs.isDismissed` — the two call sites
  that swap exact-match for the shared overlap predicate.
- `StartWorkoutSheet` / `WorkoutSelectionScreen` (`Strand/Screens/WorkoutSelectionScreen.swift`) —
  already parameterized on title/actionVerb, reuses `RecentSportsPrefs` + `WorkoutCatalog`.
- Android `SportPickerField` (`WorkoutsScreen.kt`) and `StartWorkoutSheet` (`WorkoutStart.kt`).
- `Repository.saveDetectedWorkout` / `viewModel.saveManualWorkout` write path — gains a `sport`
  parameter, default `"Workout"`.
- `WorkoutCatalog.all` ⇄ `ExerciseTypes.NAMES + EXTRA` / `WorkoutSport.all` — the locked lists.
- `RecentSportsPrefs` — picked labels flow into recents automatically.

## Affected source files

- `Packages/StrandAnalytics/Sources/StrandAnalytics/AutoWorkoutDetector.swift` — new pure
  `isSuppressed` (or `dismissedSpans` overload of the existing filter).
- `android/app/src/main/java/com/mova/analytics/AutoWorkoutDetector.kt` — Kotlin twin.
- `Strand/Data/Repository.swift` — `selectAutoDetectCandidate`, `dismissDetectedSuggestion`,
  `saveDetectedWorkout(_:sport:)`.
- `android/app/src/main/java/com/mova/ui/AutoWorkoutPrefs.kt` — matching via shared predicate.
- `android/app/src/main/java/com/mova/ui/AutoWorkoutNudge.kt` — move review into Workouts.
- `Strand/Screens/AutoWorkoutCard.swift`, `StrandiOS/Neo/TodayCards.swift` (`TodayDetectedWorkout`)
  — retire automatic Today presentation; host review in `Strand/Screens/WorkoutsView.swift`
  and Android `WorkoutsScreen.kt`. Verify navigation from each shipped shell.
- `Strand/Data/WorkoutCatalog.swift` + `android/.../ingest/ExerciseTypes.kt` (+ `WorkoutSport`) —
  new entries.
- `Packages/StrandDesign/Sources/StrandDesign/SportIcon.swift` + `sportIcon`/`sportIconFuzzy` in
  `WorkoutsScreen.kt` — icon cases.
- `Strand/Resources/Localizable.xcstrings` + Android string resources — display translations.
- `docs/PROGRESS.md` — new row.
- `Packages/WhoopStore` and Android `com.mova.data`: migrations, pending queries and atomic
  history writes. Verify saved-record codecs, sync deduplication and upgrade/restore contracts
  before enabling Auto. Schedule classification after local ingest, outside the BLE path.

## Dependencies on other features

None. Unrelated to the in-flight specs (001–022).

## Cross-platform parity plan

- **Suppression predicate** is the oracle target: extract `isSuppressed(candidate:dismissedSpans:)`
  as pure Swift in StrandAnalytics; compile standalone (`swiftc -O twin.swift main.swift -o t &&
  ./t`) over a fixed matrix — exact match, edge-touch, drifted ±{1s, 30s, 5min} start/end, partial
  overlap, merged-window containment, disjoint pairs — paste stdout verbatim as the Kotlin expected
  literal in `AutoWorkoutDetectorTest`. Mirror direction guards Swift drift.
- **Dismissed-token → span parsing** must match `autoDetectToken`/`token` exactly (last-colon
  suffix parse, malformed tokens never suppress).
- **Catalogue list**: `WorkoutCatalogTests` / `WorkoutSportTest` already assert name sets match —
  extend with the 7 new names; order must stay identical (`Other` last).
- Saved-row sport label round-trips verbatim through `.movabak`/CSV — no platform-specific
  hashing involved.

## Measurable acceptance criteria

- AC-01: Dismiss a candidate; re-run detection after injecting additional HR samples that shift the
  detected start and/or end by seconds–minutes → no re-prompt (unit + integration).
- AC-02: Two eligible disjoint windows appear together. Dismiss the newer: only the older remains
  in review, and neither triggers any unsolicited UI.
- AC-03: A dismissed window adjacent-but-not-overlapping a new bout (touching endpoints, half-open
  semantics) does NOT suppress the new bout.
- AC-04: "Save" → picker → confirm "Running" writes a row with `sport == "Running"`;
  the window is excluded from all future suggestions via the saved-span overlap rule.
- AC-05: Cancel the picker or leave/re-enter Workouts: no write and no loss before expiry.
- AC-06: All 7 new names appear in both pickers, search finds them, icons render (not the unknown
  fallback), GPS defaults off on Android, and stored `sport` equals the English catalogue name in
  every locale.
- AC-07: `workouts.autoDetectDismissed` written by the OLD build is still honoured by the new
  matching rule (upgrade continuity — same key, no migration).
- AC-08 (FR-06/09/10): Replay labelled sleep-to-wake HR rise, post-wake chores, ordinary walk,
  stress while still, off-wrist, sparse HR, no motion, no baseline and open-ended signals.
  Each yields zero review entries and zero interruptions. Include positive controls: qualifying
  run after the wake guard and genuine sustained exercise outside sleep produce one review item
  each without a popup. Test both sides of every duration, coverage and intensity threshold.
- AC-09 (release gate, not an accuracy claim): On held-out, wearer-labelled sessions per
  enabled sensor profile, require zero review entries across at least 50 wake transitions and
  50 routine walks, plus detection of at least 24 of 30 intentional sustained workouts. Use
  at least 10 wearers distinct from tuning; include runs, brisk intentional walks and lifting.
  Report false positives, misses and abstentions by activity, coverage and device; count
  abstentions on intentional workouts as misses. Publish denominators and uncertainty in the
  release evidence, not a universal "zero false positives" claim. If evidence is absent or a
  gate fails, leave automatic review disabled for that profile; keep manual tracking available.
- AC-10 (FR-11/12/13): Fake-clock integration: multiple bouts spanning midnight, one synced
  23 hours late and another over 24 hours late. At `E+86_399` saving is allowed; at `E+86_400`
  and later it is rejected. Test a picker left open, foreground after a day offline, DST and
  timezone changes. Verify only the due items disappear and the source measurements survive.
- AC-11 (FR-14): In a temporary real SQLite store, double-save, race an import, inject write
  failure, retry and reopen the database. Assert exactly one saved row on success, none on
  failure, and no duplicate suggestion. Advance a week and disable detection: the saved label,
  original activity time and stats remain visible in history; unsaved candidates do not.
- AC-12 (FR-15/17): Replay the same labelled run across Off, Review and Auto; expect respectively
  zero rows, one expiring pending row with no workout, and one durable `Running` workout without
  a tap. Repeat across restart, delayed sync at +36h, consent revoked during processing, opt-in
  after the bout and Auto disabled/re-enabled mid-bout. Verify no popup or retroactive write.
- AC-13 (FR-16): For each proposed sport **and** sensor profile, on held-out wearers report a
  confusion matrix including other sports, daily activities and abstentions. Proposed gate:
  at least 30 true sessions per class, at least 80% correctly auto-labelled (misses count),
  at least 95% precision among assignments to that label, plus zero auto-saves on the AC-09
  wake/ordinary-walk set. Include swim versus rowing and run versus brisk walk. Report counts
  and uncertainty, not just percentages. Fail or lack evidence: do not offer that class for Auto.
- AC-14 (FR-13/18): Query a real upgraded DB offline before/after restart, review expiry and
  cleanup: eligible pending summaries survive restart, expired ones are not retrievable from
  review, saved records remain. Replay duplicate/drifted samples, crash during promotion, edit,
  delete, restore and two signed-in devices syncing the same workout. Assert one logical workout,
  correct provenance/time/metrics, no overwritten user edits and no resurrection of deletions.

## Automated testing requirements

- `cd Packages/StrandAnalytics && swift test` — new `AutoWorkoutSuppressionTests` (oracle matrix
  + edge cases).
- `cd android && ./gradlew testFullDebugUnitTest` — `AutoWorkoutDetectorTest` additions (pasted
  oracle output), `AutoWorkoutPrefsTest` for token→span parsing, `WorkoutSportTest`/`WorkoutCatalog`
  parity assertions.
- Extend the Swift oracle and mirrored Kotlin fixtures to compare ordered review spans, reasons,
  class scores, consent decisions, eligibility at the expiry boundary and saved labels, including duplicate/out-of-order syncs.
  Exercise GRDB and Room persistence independently; a pure test cannot prove a committed save.
- `StrandTests` — extend `DetectedWorkoutReconciliationTests` with a drifted-rescan case; runs only
  under `xcodebuild … test` locally or `app-build.yml` (disabled by default — run locally and say
  so).
- `Tools/check.sh` (diff-scoped) incl. `i18n_audit.py --ci` for the new display strings.

## Manual validation requirements

- On a build with auto-detect ON: wake, walk normally, then record a labelled exercise session.
  Verify Today stays quiet. Open Workouts, inspect the evidence, dismiss an item and resync;
  the same bout must not return. Repeat offline on iOS, macOS and Android, with enlarged text
  and a screen reader. Deadline and action labels must be understandable without color.
- Save via picker with a non-default sport, relaunch offline and verify the row appears in
  Workouts with that label and its original activity time.
- Record which physical device(s) validated in PROGRESS.md (BLE-adjacent surface: re-sync data
  arrival is what previously resurrected prompts).

## Definition of Done

- Suppression predicate landed in StrandAnalytics + Kotlin twin, oracle test pasted verbatim both
  directions documented.
- Off/Review/Auto, per-class abstention, picker, expiry and durable history verified on all three platforms;
  record sensor-policy version, supported profiles, held-out results and limitations. Rollback
  disables automatic admission without hiding any saved records.
- Catalogue names byte-identical, equivalent icons and localized display strings; `swift test`, `testFullDebugUnitTest`,
  `Tools/check.sh` green; StrandTests run locally (result recorded — app-build CI is on-demand).
- PROGRESS.md row added (DRAFT → IMPLEMENTING); this spec's IDs referenced in review.
