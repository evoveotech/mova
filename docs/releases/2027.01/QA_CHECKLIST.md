# MOVA 2027.01 — Manual QA Checklist

Branch under test: `release/2027.01` (tip: see sign-off report). Build both platforms from this
worktree/branch only; do not test on `main`.

**How to record results:** for each test write PASS / FAIL / BLOCKED, the build hash, the device +
OS, and attach the evidence listed. A test is not PASS without its evidence. Failing tests get a
blocker ID in `BLOCKER_TRACKER.md`.

**Global prerequisites**
- iOS: `xcodebuild -project Strand.xcodeproj -scheme MOVAiOS` installed on a real iPhone (iOS 17+).
- Android: `./gradlew installFullDebug` on a real device (Android 10+ recommended).
- A second device (or macOS `MOVA` build) for cross-device tests.
- WHOOP 4.0 and/or 5.0/MG strap, charged, previously paired.
- Polar OH1 / Verity Sense for the PPI tests.
- Test MOVA account (sign-in capable) + a no-account install for offline-mode checks.

---

## QA-01 Polar PPI stream (spec 001 / PR #2410) — hardware required

**Prereq:** Polar OH1 or Verity Sense charged; phone BT on; device not paired to another app.

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Data Sources → connect Polar strap | Device discovered, pairs, shows connected | Not discovered / pairs then drops |
| 2 | Open live HR / Today | HR updates ~1 Hz | Frozen value, stale timestamp |
| 3 | Keep connected 10 min | PPI samples persist; session summary shows RR-derived HRV | PPI counter stays 0; gaps > few sec without reason |
| 4 | Disconnect mid-session, reconnect | Stream resumes; no duplicate rows; HRV continuity sane | Duplicates, crash, stream dead until app restart |
| 5 | Repeat on the other platform | Byte-identical persisted PPI frames for same input (compare exported samples) | Frame fields diverge |

**Evidence:** screenshots of live HR + session summary; exported/stream PPI sample (first 20 rows);
logcat/syslog snippet showing connect→stream→reconnect.
**Source-pinned already:** identical-frame parity pin test green on both platforms — device test is
the remaining gate.

## QA-02 Strap stream liveness watchdog (PR #2414) — hardware required

Field-incident fix: liveness fuse is now keyed on strap-pushed data only (`lastStreamDataAt`),
reconnect bounce throttled to 15 min.

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Pair WHOOP strap, enable stream, confirm data flowing | HR/IMU ticks in live view | No stream start |
| 2 | Wedge the stream: strap under metal bowl / Faraday pouch, or walk out of BT range for 5 min while keeping phone screen on | App detects stall and reconnects; stream resumes on its own | Stream dead > watchdog window; requires manual reconnect or app restart |
| 3 | Repeat the wedge 3× within 30 min | Reconnect attempts throttle to ≥15 min spacing after bounce; app stays responsive; no ANR/crash | Reconnect storm (rapid retries), battery drain spike, watchdog never fires |
| 4 | Leave connected overnight (or ≥2 h) | No false-positive disconnects while data flows | False liveness trips during healthy stream |

**Evidence:** screen recording or timestamped screenshots of wedge→recovery; logs showing watchdog
fire + throttle; strap model + firmware noted.

## QA-03 Strong CSV import (spec 042 / PR #2415)

**Prereq:** a real Strong export CSV (or the synthetic fixture) with both kg and lb values if possible.

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Import → choose Strong CSV | Importer runs without prompt when units parse cleanly | Crash / silent zero-row import |
| 2 | Use a CSV with ambiguous/missing unit column | Unit prompt (kg vs lb) appears **before** commit | Wrong-unit commit with no prompt |
| 3 | Complete import | Sets/reps/weights land in Lifts; totals match CSV sums; kg/lb conversion correct | Weight off by 2.2046×; dropped rows unexplained |
| 4 | Re-import same file | Dedup: no duplicate sessions | Duplicates |
| 5 | Cross-check vs other platform same CSV | Identical parsed values (oracle-pinned) | Any divergence |

**Evidence:** the CSV (or hash + row count), screenshot of unit prompt, screenshots of imported
sessions both platforms.

## QA-04 Universal Log sheet + FitNotes import (spec 043)

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Open Log sheet, enter free text ("bench 3x8 @ 60kg") | Parse produces structured set entries; preview correct | Misparsed weight/reps; wrong exercise |
| 2 | Import FitNotes CSV | Sessions land with correct exercises/sets | Wrong mapping / dropped |
| 3 | Same inputs on other platform | Byte-identical parsed output | Divergence |

**Evidence:** screenshots of parse preview + resulting entries on both platforms.

## QA-05 Medication plan + reminders (spec 044) — device required

**Prereq:** notifications permission granted; quiet hours configured to a known window.

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Create medication, schedule 2 min ahead | Reminder fires at scheduled time | No notification |
| 2 | Inspect notification content | **No medication name/dose in payload** — generic text only | Med name visible on lock screen |
| 3 | Tap notification | Lands in app on medication/mark-taken surface | Wrong landing, app crash |
| 4 | Mark taken from reminder landing | Adherence recorded; next dose unaffected | Double-record; state lost on relaunch |
| 5 | Reschedule reminder while app killed | Still fires (local notif scheduled) | Lost when app killed |
| 6 | Delete medication | Pending reminders cancelled, none fire | Ghost notification after delete |
| 7 | Dose inside quiet hours | Deferral behavior per spec | Fires during quiet hours |
| 8 | Fresh-install upgrade path | Existing data intact after GRDB v57 / Room 50 migration | Migration crash / data loss |

**Evidence:** screenshot of lock-screen notification (proves payload privacy), screen recording of
fire→tap→mark-taken, screenshot of post-migration data.

## QA-06 Backup / restore (`.movabak` + server slot, specs 037/038)

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Settings → export `.movabak` | File produced, non-trivial size | Export error / empty file |
| 2 | Fresh install → guided restore prompt (spec 037) | Restore flow offered, completes | Restore missing/crashes |
| 3 | Verify restored state | History, settings whitelist, medication plan all present | Missing streams; settings lost |
| 4 | Server backup slot (signed-in): backup → wipe → sign in → restore | Data returns from server slot | Slot not found; partial restore |
| 5 | Cross-platform restore | iOS backup restores on Android and vice versa | Restore rejected / value corruption |

**Evidence:** file listing, screen recording of guided restore, before/after screenshots.

## QA-07 E2EE sync (spec 010) — two devices required

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Device A: enable E2EE sync, record recovery phrase | Phrase shown once; sync uploads ciphertext | Plaintext in server rows (check via DB/API) |
| 2 | Device B: sign in, restore with phrase | History decrypts and appears | Decrypt failure; partial history |
| 3 | Mixed history (pre-E2EE + post-E2EE rows) | Both eras readable | Old data unreadable |
| 4 | Wrong phrase on Device C | Clear error, no data exposure | Crash; silent empty state |
| 5 | Disable E2EE | Defined disable path works; residual state sane | Stuck half-on |

**Evidence:** server-side row dump showing ciphertext only, screenshots both devices.

## QA-08 Cross-device consistency / sync streams status (spec 035)

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Log a weight + medication dose on A | Appears on B after sync | Never arrives / arrives corrupted |
| 2 | Offline A for 1 h, log, reconnect | Queued changes converge; no dupes | Lost writes; duplicates |
| 3 | Conflicting edits | Last-writer or defined resolution; no crash | Divergent permanent state |

**Evidence:** side-by-side screenshots, sync status screens.

## QA-09 Share link + web dashboard (specs 039/040)

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Create share link → open in browser | Dashboard renders shared metrics | Broken page; leaked unshared data |
| 2 | Revoke link | Link stops working | Still accessible |
| 3 | Check payload | Only shared metrics exposed | Extra private fields |

## QA-10 Demo flavor gating (PR #2411)

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Build `demoDebug` APK | Builds (compile verified in automation) | — |
| 2 | Launch demo build | Hosted sync UI absent/disabled via `ENABLE_DEMO` guard | Sync sign-in reachable in demo build |
| 3 | Full flavor | Sync UI present | Regressed |

**Evidence:** screenshots of settings/account area in both flavors.

## QA-11 Firmware-lock warning + metric explanations (PRs #2411/#2412)

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Trigger/inspect firmware-lock warning surface | Warning text + action clear | Missing/unclear |
| 2 | Tap "?" / info affordances across ~15 metric surfaces | Explanation sheet opens, content correct for each metric | Missing binding; wrong metric text |
| 3 | Dynamic Type largest size | Layouts don't truncate critical text | Clipped/overlapping |
| 4 | Non-color cues | Status readable without color alone | Color-only signaling |

**Evidence:** screenshot set across surfaces; Dynamic Type screenshot at AX5.

## QA-12 Offline anonymous mode regression (scope floor)

| Step | Action | Expected | Failure condition |
|---|---|---|---|
| 1 | Fresh install, skip sign-in, airplane mode | Full BLE + local features work | Any feature demands account/network |
| 2 | Pair strap, collect a session | Works offline | BLE path touches backend |

**Evidence:** airplane-mode screen recording.

---

## Sign-off block
| Tester | Date | Build hash | Devices used | Overall result |
|---|---|---|---|---|
