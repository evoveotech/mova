# 030 — Daily-guidance delivery on Apple (spec-019 notification leg port)

> **Status:** IMPLEMENTING
> **Branch:** `devin/030-guidance-delivery` → merges into `epic/forge-port` · **Depends on:** 029 · **Roadmap:** [`docs/FORGE_PORT_ROADMAP.md`](../docs/FORGE_PORT_ROADMAP.md) milestone M3 — completes the deterministic-guidance surface on Apple

## Objective

Spec 029 landed the deterministic guidance engine on Apple: the card
evaluates and renders identically to Android. What Apple still lacks is the
**delivery leg** — Android notifies the user once per qualifying morning
(`DailyGuidanceAlerts`), gated by opt-in settings, quiet hours, a durable
per-night dedup journal, and a wakeup scheduler that re-evaluates at each
deferred delivery boundary. On Apple the recommendation is invisible unless
the user happens to open Today. This spec ports that delivery policy, end to
end, with the Kotlin stack as the oracle.

## User stories

- As a user who opts in, I get one notification on a morning where the day's
  guidance is actionable — the same mornings Android notifies — never twice
  for the same night, never for a night that already existed when I opted in.
- As a user, notifications respect my quiet hours: fixed hours or my sleep
  plan (wind-down nudge / wake alarm), whichever I picked — identical
  effective-window behavior to Android including fallback and merged windows.
- As a user, toggling the feature off cancels every pending check; re-arming
  evaluates from the current state, not stale intent.
- As a user, the opt-in baseline means nights already on record when I enable
  don't retroactively notify.

## Product reference

- **Oracle:** `android/…/notif/DailyGuidanceAlerts.kt` (+ `DailyGuidanceJournal`),
  `notif/GuidanceNotificationPolicy.kt`, `notif/GuidanceQuietHours.kt`,
  `notif/GuidanceNotificationSettings.kt` (+ `GuidanceNotificationChannels`),
  `notif/GuidanceNotificationPost.kt`, `notif/GuidanceWakeup.kt`,
  `ui/GuidanceSettingsSection.kt`, `data/RecommendationSnapshot.kt` (the
  `dailyDeliveryAllowed` stamp + `recheck` hook), and the JVM tests under
  `android/app/src/test/java/com/mova/notif/` (DailyGuidanceDeliveryTest,
  GuidanceNotificationPolicyTest, GuidanceQuietHoursTest,
  GuidanceNotificationSettingsTest).
- **Apple anchors:** spec 029's `RecommendationSnapshot` (already persists
  `acceptedAt` + `dailyDeliveryAllowed` and emits `revisionPublisher`),
  `GuidanceEvidence` (carries `dailyDeliveryAllowed` + `eligibleAcceptance`),
  `CoachBriefScheduler` (the proven Apple pattern: BGAppRefreshTask on iOS,
  in-process timer on macOS, foreground catch-up), `NotificationPresenter`
  (tap routing), `NotificationSettingsView` (the settings mount, twin of
  `NotificationsSettingsScreen`), `WindDownNudge` + `BehaviorStore`
  (the planned-sleep inputs).

## Functional requirements

- FR-01: **Pure delivery policy — `StrandAnalytics/GuidanceNotificationPolicy.swift`.**
  Byte-parity twin of `GuidanceNotificationPolicy.kt`: `GuidanceCategory`
  (`goalProgress` opens 08:00/closes 21:00, `dailyGuidance` opens 07:00/closes
  13:00 — minute-of-day constants), `GuidanceEventKey` (`goalWeek`,
  `day`, `night`), `GuidanceEvent`, `dailyGuidanceEvent`,
  `GuidanceDelivery` (`skip`/`post`/
  `recheck(at)`), and `guidanceDelivery(event:enabledAndAllowed:optedInSince:consumed:quietHours:now:zone:)`
  with the identical guard order, delivery-day roll, Day-key requirement for
  DailyGuidance, and the opens/closes + quiet-interval walk.
- FR-02: **Pure quiet hours — `StrandAnalytics/GuidanceQuietHours.swift`.**
  Byte-parity twin of `GuidanceQuietHours.kt`: `QuietHoursMode` (fixed /
  followSleepSchedule), `FixedQuietHours.onWakeDate` (cross-midnight wrap),
  `PlannedSleepSchedule` (sleepNeedMinutes, windDownEnabled,
  phoneAlarmEnabled, phoneWakeDays, phoneWindowMinutes, wakeMinuteFor),
  `QuietInterval` (half-open `contains`), `quietInterval` (DST overlap:
  earlier offset for start, later for end; gap shift), `QuietHoursSource`
  (fixed / planned / fixedFallback / plannedWithFixedFallback / paused),
  `EffectiveQuietHours` (interval + recheckAt), `QuietHoursPolicy.resolve`
  (−1…+2 day window, merge, active, next-plan owns pre-wake time, paused
  recheck at nominal wake), `mergeIntervals`, `onWakeDate`, and the
  `setDeadlineOn` deadline-minute math (`(target+window) % 1440` on the
  wake date in-zone).
- FR-03: **Civil-time helpers.** The `LocalDateTime.atZone` semantics Java
  gives Kotlin for free — earlier/later offset at overlap, forward-shift in
  a gap, start-of-day, date↔epoch-day, `dayOfWeek` — implemented once,
  namespaced inside `GuidanceQuietHours.swift`, exercised by the Berlin DST
  test cases. `Instant` is Int epoch seconds; `LocalTime` is minute-of-day
  Int; `LocalDate` is a (y,m,d) struct with `toEpochDay`/`plusDays`/
  `atTime`/`atStartOfDay`.
- FR-04: **Delivery stores — `Strand/Data/GuidanceDeliveryStores.swift`.**
  UserDefaults twins of the SharedPreferences stores:
  `GuidanceNotificationSettings` (`mova_guidance_notifications`: `opted_in.*`
  epoch-ms per category, `daily_baseline` token set, `quiet_mode`,
  `fixed_start`/`fixed_end` minute-of-day, `requested_permission`;
  `setOptedIn` short-circuit on no-change + baseline write;
  `isDailyBaselineNight`; `dailyNightToken(source:startSec)`), and
  `DailyGuidanceJournal` (`mova_daily_guidance_delivery`: `date` epoch-day +
  `night.<sourceId>` start-sec claims; `consumed`, `reserve`, `discardNight`,
  `previousClaim`, `restoreUnposted` — identical comparison semantics).
- FR-05: **Delivery orchestrator — `Strand/System/DailyGuidanceAlerts.swift`.**
  Twin of `DailyGuidanceAlerts` evaluate/recheck/cancel/`allowedAtAcceptance`
  with the same gate order: opt-in → still before `closes` → source evidence →
  `eligibleAcceptance` → logicalDay gate (defer to `opens` when a night wakes
  today but the logical day hasn't rolled) → event → baseline-night filter →
  journal consumed → authorization status (re-resolved; `discardNight` when
  not deliverable) → `guidanceDelivery` decision → identity re-verify
  (same source + zone + event) → `previousClaim`/`reserve` → post or defer
  (`restoreUnposted` when the final decision isn't Post). Apple deferral
  replaces WorkManager+AlarmManager with: an in-process `Timer` while
  running, a `BGAppRefreshTaskRequest(earliestBeginDate:)` on iOS
  (`<bundle>.dailyguidance` added to `BGTaskSchedulerPermittedIdentifiers`),
  and `activateIfEnabled` catch-up on foreground/launch — same
  "best-effort wake, re-evaluate from current state" contract as
  `CoachBriefScheduler`. The wakeup store (`mova_guidance_wakeups` →
  UserDefaults: `schedule`/`cancel`/`takeDue`/`restore`) twins
  `GuidanceWakeup` so a persisted defer survives relaunch.
- FR-06: **Snapshot stamping.** `RecommendationSnapshot` writes
  `dailyDeliveryAllowed = DailyGuidanceAlerts.allowedAtAcceptance()` at
  acceptance (replacing the spec-029 hardcoded `false`) and calls
  `DailyGuidanceAlerts.recheck()` after a readable replace — mirroring
  `RecommendationSnapshot.kt:54,69`.
- FR-07: **Notification post + tap.** `postGuidanceNotification` twin:
  `UNMutableNotificationContent` (title + body keys from
  `guidance_notifications_*`), `categoryIdentifier = "mova_daily_guidance"`,
  immediate request, `interruptionLevel` default; Android's `timeoutAfter`
  retraction has no Apple equivalent (documented divergence — the card is
  still the destination and the notification auto-clears on tap).
  `NotificationPresenter` routes that category to a new
  `NavRouter.Destination.today` (`openToday()`), the twin of
  `mova://daily-guidance` → `Destination.Today` (+ `guidance_focus`).
- FR-08: **Settings UI — `GuidanceSettingsSection` twin.** In
  `NotificationSettingsView` (classic) and the Neo automations/notifications
  surface where present: an "On this phone" card with the Daily guidance
  toggle (opt-in baseline captured from `RecommendationSnapshot.read()` at
  enable), the platform status line (`permissionRequired`/`appBlocked`;
  `channelBlocked` has no Apple twin), the "Allow"/"Open Settings" action
  (`UIApplication.openSettingsURLString` / `NSWorkspace`), and the
  public-preview footnote; plus the Quiet hours card (Fixed/Follow sleep
  schedule segmented pick, `EffectiveQuietHoursPreview` twin, fixed-hours
  editor). `GoalProgress` toggle is NOT shown (OOS-01).
- FR-09: **Recheck wiring** mirroring the Kotlin call sites:
  snapshot `revisionPublisher`, device switch (`Registry.setActive` success
  path), smart-alarm setting changes (`behavior.smartAlarm*`),
  `WindDownNudge` setting changes (`setEnabled`/`setWakeMinutes`/
  `setWakeOverride`/`adoptSleepNeed`), quiet-hours edits, opt-in changes,
  permission grant, and app foreground.
- FR-10: **i18n.** `guidance_notifications.xml` keys into
  `Strand/Resources/Localizable.xcstrings` for all 12 locales, reusing the
  Android `values-*/` translations (nl/th/zh-Hant get matching-authored
  strings where Android lacks them), positional-identical arguments.

## Non-functional requirements

- NFR-01: Identical inputs → identical `GuidanceDelivery` /
  `EffectiveQuietHours` on both platforms (mirrored JVM test literals are
  the oracle; Berlin DST + cross-midnight + fallback-merge cases included).
- NFR-02: Everything on-device. New persisted state is UserDefaults keys +
  the BG task identifier only; no schema, no sync, no backup whitelist
  change (delivery state is device-local by design — same as Android's
  SharedPreferences).
- NFR-03: Delivery never blocks the Today render path; evaluation runs off
  main (the NFR from spec 019 still stands).
- NFR-04: Default OFF, opt-in only — consistent with every MOVA automation.
- NFR-05: `AICoach`/`CoachBriefScheduler` untouched; the brief's notification
  category and tap route are unaffected.

## Out of scope

- OOS-01: **`GoalProgressAlerts` delivery** (goal-crossing notifications).
  The whole goal-alert surface stays Android-only — the orchestrator,
  journal, the Goal-progress settings toggle, and the pure
  `goalCrossingEvent` producer (its sole caller is `GoalProgressAlerts`;
  the parity ledger flags inventory with only test callsites, so it lands
  with the follow-on goal-alert spec that ports its caller).
- OOS-02: Notification retraction at `expiresAt` — Android's
  `setTimeoutAfter` has no Apple API; the notification remains until
  tapped/cleared (documented platform divergence).
- OOS-03: `NotificationChannel`-level user muting (no Apple analog; the
  single app-level authorization is the gate).
- OOS-04: `GuidanceQuietHours`' `PlannedSleepSchedule.wakeOn` preview
  surface (only the Kotlin settings screen's internal detail; the preview
  shows interval + status only, matching the shipped Android text).

## Acceptance criteria

- AC-01: `swift test` StrandAnalytics: `GuidanceNotificationPolicyTests` +
  `GuidanceQuietHoursTests` pass, mirroring `GuidanceNotificationPolicyTest`
  + `GuidanceQuietHoursTest` literals (Berlin `2026-10-25`/`2026-03-29` DST
  cases, cross-midnight fixed wrap, planned/fixed merge, phone-only deadline
  weekday, exclusive wake boundary, delivery-day roll, Day-key skip,
  recheck-at-open, opt-in/expiry/consumed skips).
- AC-02: `StrandTests`: journal reserve/consumed/discard/restore semantics +
  settings opt-in/baseline/fixed-hours/mode round-trips pass (mirroring
  `DailyGuidanceDeliveryTest` + `GuidanceNotificationSettingsTest`).
- AC-03: `xcodebuild` Strand + MOVAiOS build; `compileFullDebugKotlin` +
  `testFullDebugUnitTest` unaffected (Android untouched).
- AC-04: i18n audit green — all new keys present in all 12 locales.
- AC-05: `Tools/check.sh` all legs; parity-ledger refresh + ratchet clean
  (claims/dispositions per convention).
- AC-06: Manual notes: enabling the toggle with a qualifying morning posts a
  notification on macOS; quiet-hours preview matches the Android settings
  text for the same stores.

## Files

| New | Purpose |
|---|---|
| `Packages/StrandAnalytics/Sources/StrandAnalytics/GuidanceNotificationPolicy.swift` | FR-01 pure policy |
| `Packages/StrandAnalytics/Sources/StrandAnalytics/GuidanceQuietHours.swift` | FR-02 + FR-03 |
| `Packages/StrandAnalytics/Tests/StrandAnalyticsTests/GuidanceNotificationPolicyTests.swift` | AC-01 |
| `Packages/StrandAnalytics/Tests/StrandAnalyticsTests/GuidanceQuietHoursTests.swift` | AC-01 |
| `Strand/Data/GuidanceDeliveryStores.swift` | FR-04 |
| `Strand/System/DailyGuidanceAlerts.swift` | FR-05 + FR-07 post |
| `Strand/Screens/GuidanceSettingsSection.swift` | FR-08 |
| `StrandTests/GuidanceDeliveryStoreTests.swift` | AC-02 |

| Modified | Purpose |
|---|---|
| `Strand/Data/RecommendationSnapshot.swift` | FR-06 stamping + recheck |
| `Strand/System/NotificationPresenter.swift` | FR-07 tap route |
| `Strand/App/NavRouter.swift` + both shells | FR-07 `.today` |
| `Strand/Screens/NotificationSettingsView.swift` (+ Neo surface) | FR-08 mount |
| `Strand/System/WindDownNudge.swift`, `Strand/Data/BehaviorStore.swift` callers, `Strand/App/AppModel.swift` | FR-09 rechecks |
| `StrandiOS/Resources/Info.plist` + `project.yml` | FR-05 BG task id |
| `Strand/Resources/Localizable.xcstrings` | FR-10 |
| `docs/PROGRESS.md` | 030 row |
