# Upstream PR Triage — ryanbr/noop (190 open PRs)

Generated: 2026-12-18 · Source: `gh` GraphQL on ryanbr/noop · Reviewed by: automated triage (metadata only, no code execution yet)

## Summary

| Metric | Count |
|---|---|
| Open PRs | 190 |
| Mergeable (no conflicts) | 148 |
| Conflicting with main | 40 |
| CI green | 103 |
| CI failed | 15 |
| No CI run (likely awaiting maintainer approval for fork PRs) | 72 |
| Drafts | 12 |
| Touch BLE/protocol/collect code (need hardware to truly verify) | 81 |
| Parity-risk (touches analytics/protocol/store on ONE platform only) | 40 |

## Tiers

| Tier | Meaning | Count |
|---|---|---|
| A-clean | CI green + mergeable + no parity risk + no BLE code | 37 |
| B-review | CI green + mergeable, but parity-risk and/or BLE/hardware code | 34 |
| C-ci-fail | CI failing | 15 |
| C-conflict | Merge conflicts vs main | 34 |
| D-draft | Marked draft | 12 |
| D-other | No CI / unknown state — needs manual look | 58 |

## Notes on interpretation

- **CI `none`** on a PR usually means the fork author's workflows need maintainer approval to run — NOT that the code is broken.
- **BLE/protocol-touched** PRs can only be *code-reviewed* — per repo rules they need on-strap validation before merge, which no CI can provide.
- **parity-risk** means the diff touches analytics/protocol/store logic on only Swift or only Kotlin — the repo's #1 rule requires twins. Needs checking whether the twin change is genuinely unnecessary (e.g. platform-only fix) or missing.
- Deep review (reading diffs) is the next step; this file is triage only.

## A-clean (37)

| PR | Title | Author | Created | +/- | Files | Area | CI | Merge | Flags |
|---|---|---|---|---|---|---|---|---|---|
| #2958 | fix(coach): retry streaming OpenAI requests with max_completion_tokens | kvnloo | 2026-12-07 | 103 | 2 | android | SUCCESS | MERGEABLE | - |
| #2940 | fix(insights): rank the Rest outcome on the Rest score, strap-only nights included | matthiasthomas | 2026-11-24 | 483 | 9 | android+app-swift | SUCCESS | MERGEABLE | - |
| #2926 | health: the Apple live Heart Rate card arms the realtime stream while shown | andremiliano | 2026-11-20 | 5 | 1 | app-swift | SUCCESS | MERGEABLE | - |
| #2920 | fix(trends): keep the 2W and 3W ranges from widening straight to ALL | matthiasthomas | 2026-11-18 | 40 | 2 | app-swift | SUCCESS | MERGEABLE | - |
| #2901 | fix(trends): call the range-average card what it is, below the range it averages | UtkuDenizAltiok | 2026-11-05 | 43 | 2 | android+app-swift | SUCCESS | MERGEABLE | - |
| #2833 | health: write each NOOP sport to Apple Health as its own activity type | andremiliano | 2026-10-22 | 165 | 4 | app-swift | SUCCESS | MERGEABLE | - |
| #2804 | Move day-cycle heart-rate processing off the main actor | AlexSchmidt1999 | 2026-10-16 | 84 | 2 | app-swift | SUCCESS | MERGEABLE | - |
| #2803 | Limit Apple shell updates to displayed state | AlexSchmidt1999 | 2026-10-16 | 211 | 5 | app-swift | SUCCESS | MERGEABLE | - |
| #2784 | fix(i18n): localize Android Explore window names | jvascopf | 2026-10-13 | 293 | 10 | android | SUCCESS | MERGEABLE | - |
| #2776 | fix(android): report deleted sleep recompute scope accurately | kavemang | 2026-10-12 | 143 | 13 | android | SUCCESS | MERGEABLE | - |
| #2774 | fix(ai): GPT-5 fails when streaming â€” retry with max_completion_tokens on 400 | midozy | 2026-10-12 | 42 | 2 | app-swift | SUCCESS | MERGEABLE | - |
| #2766 | fix(today): run the auto-detect scan, so "looks like a workout?" can appear | DX23876 | 2026-10-10 | 70 | 1 | app-swift | SUCCESS | MERGEABLE | - |
| #2765 | fix(today): start the journal card's load, so the card can appear | DX23876 | 2026-10-10 | 70 | 2 | app-swift | SUCCESS | MERGEABLE | - |
| #2764 | Reuse Trends calendar dates and heat-strip identities | AlexSchmidt1999 | 2026-10-10 | 29 | 2 | app-swift+pkgs | SUCCESS | MERGEABLE | - |
| #2763 | Keep HR chart annotations stable while scrolling | AlexSchmidt1999 | 2026-10-10 | 47 | 4 | app-swift+pkgs | SUCCESS | MERGEABLE | - |
| #2762 | Use native vectorized plots for Apple line charts | AlexSchmidt1999 | 2026-10-10 | 175 | 2 | pkgs | SUCCESS | MERGEABLE | - |
| #2757 | Publish Today history results together after loading | AlexSchmidt1999 | 2026-10-10 | 92 | 1 | app-swift | SUCCESS | MERGEABLE | - |
| #2756 | Keep Apple Today sync status from shifting the dashboard | AlexSchmidt1999 | 2026-10-10 | 481 | 5 | app-swift+pkgs | SUCCESS | MERGEABLE | - |
| #2755 | Use the app language for Apple coach replies and briefs | AlexSchmidt1999 | 2026-10-10 | 35 | 2 | app-swift | SUCCESS | MERGEABLE | - |
| #2754 | Fix Apple AI requests and refresh chat-capable model choices | AlexSchmidt1999 | 2026-10-10 | 500 | 8 | app-swift | SUCCESS | MERGEABLE | - |
| #2728 | Gate onboarding connection celebration on bond state | kavemang | 2026-10-08 | 57 | 2 | app-swift | SUCCESS | MERGEABLE | - |
| #2727 | fix(coach): refresh stale Android model lists on settings entry | kavemang | 2026-10-08 | 27 | 2 | android | SUCCESS | MERGEABLE | - |
| #2726 | test(sleep): cover the production bedtime resolver | kavemang | 2026-10-08 | 79 | 3 | app-swift | SUCCESS | MERGEABLE | - |
| #2725 | fix(android): retry failed Stress detail reads | kavemang | 2026-10-08 | 126 | 3 | android | SUCCESS | MERGEABLE | - |
| #2722 | hrv: refuse daily SDNN from over-counted or banked beats | UtkuDenizAltiok | 2026-10-07 | 161 | 6 | android+pkgs | SUCCESS | MERGEABLE | - |
| #2717 | docs: simplify guide navigation and retire completed execution recipes | UtkuDenizAltiok | 2026-10-06 | 3668 | 12 | docs | SUCCESS | MERGEABLE | - |
| #2712 | feat(import): read Italian WHOOP exports | paradix86 | 2026-10-06 | 295 | 10 | android+ci-tools+pkgs | SUCCESS | MERGEABLE | - |
| #2706 | fix(workouts): show saved edits before history rescoring | kavemang | 2026-10-04 | 4 | 2 | android+app-swift | SUCCESS | MERGEABLE | - |
| #2705 | perf(store): avoid per-row MAX work in the gravity witness | kavemang | 2026-10-04 | 143 | 3 | android+ci-tools+pkgs | SUCCESS | MERGEABLE | - |
| #2704 | test(design): make recovery band assertions locale-independent | kavemang | 2026-10-04 | 22 | 1 | pkgs | SUCCESS | MERGEABLE | - |
| #2649 | fix(day-cycle): recognize early bedtimes with the canonical sleep selector | kavemang | 2026-10-03 | 214 | 4 | android+pkgs | SUCCESS | MERGEABLE | - |
| #2638 | Build Apple dashboard sections lazily without scroll entrance animations | AlexSchmidt1999 | 2026-10-02 | 26 | 3 | app-swift | SUCCESS | MERGEABLE | - |
| #2613 | sleep: halve the RSA respiration weight, measured against PSG with R-R (DREAMT) | UtkuDenizAltiok | 2026-09-30 | 909 | 10 | android+ci-tools+docs+pkgs | SUCCESS | MERGEABLE | - |
| #2598 | Android: restore Today recording status | kavemang | 2026-09-29 | 65 | 1 | android | SUCCESS | MERGEABLE | - |
| #2552 | Align Unicode numbers in Android lab marker keys | kavemang | 2026-09-28 | 455 | 14 | android+app-swift+ci-tools+pkgs | SUCCESS | MERGEABLE | - |
| #2532 | android: defer morning recap until recorded wake | kavemang | 2026-09-27 | 182 | 6 | android | SUCCESS | MERGEABLE | - |
| #506 | Restore recognizable Android dashboard metric icons | kavemang | 2026-07-16 | 56 | 1 | android | SUCCESS | MERGEABLE | - |

## B-review (34)

| PR | Title | Author | Created | +/- | Files | Area | CI | Merge | Flags |
|---|---|---|---|---|---|---|---|---|---|
| #2941 | fix(import): store wearable and Mi Band efficiency as a 0-1 fraction | matthiasthomas | 2026-11-24 | 314 | 12 | android+app-swift | SUCCESS | MERGEABLE | store-parity?,ble:2 |
| #2939 | fix(explore): read sleep efficiency from the daily column as a percentage | matthiasthomas | 2026-11-24 | 295 | 7 | android+app-swift | SUCCESS | MERGEABLE | store-parity? |
| #2934 | fix(i18n): translate Apple UI text that always showed in English | jvascopf | 2026-11-21 | 1296 | 27 | android+app-swift+ci-tools+l10n+pkgs | SUCCESS | MERGEABLE | ,ble:1 |
| #2933 | fix(i18n): use the informal "tu" register throughout pt-PT | jvascopf | 2026-11-21 | 1832 | 2 | android+app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2919 | fix(ble): keep macOS App Nap from stalling a sync while the strap is connected | matthiasthomas | 2026-11-17 | 54 | 2 | app-swift | SUCCESS | MERGEABLE | ,ble:1 |
| #2905 | fix(sleep): say when the Night detail sleep-debt tile shows WHOOP's figure | UtkuDenizAltiok | 2026-11-06 | 91 | 17 | android+app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2904 | fix(charge): show skin temperature in the reader's unit in the Charge breakdown | UtkuDenizAltiok | 2026-11-06 | 297 | 14 | android+app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2903 | fix(ui): say what each screen is for instead of a slogan | UtkuDenizAltiok | 2026-11-05 | 712 | 26 | android+app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2881 | feat(ios): add Quick Log widget shortcuts | Jordan2139 | 2026-10-30 | 313 | 10 | app-swift+build+docs+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2832 | perf(store): serve WhoopStore reads off the actor | andremiliano | 2026-10-22 | 166 | 15 | pkgs | SUCCESS | MERGEABLE | store-parity? |
| #2802 | fix(ble): park the bond-loop pause's standing connect once the link is down | DX23876 | 2026-10-16 | 175 | 5 | android+app-swift | SUCCESS | MERGEABLE | ,ble:4 |
| #2787 | fix(ble): end the link when the Mac's Bluetooth powers off or resets | matthiasthomas | 2026-10-13 | 121 | 3 | app-swift | SUCCESS | MERGEABLE | ,ble:1 |
| #2781 | fix(i18n): pt-PT translation corrections from a native speaker | jvascopf | 2026-10-12 | 288 | 2 | android+app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2773 | Test the production Android backup archive writer | kavemang | 2026-10-11 | 131 | 6 | android+ci-tools | SUCCESS | MERGEABLE | store-parity? |
| #2767 | fix(oura): refresh Last seen on authenticated ring sessions | kavemang | 2026-10-11 | 129 | 4 | android+app-swift | SUCCESS | MERGEABLE | ,ble:3 |
| #2761 | Add iPhone training favorites and interactive controls | AlexSchmidt1999 | 2026-10-10 | 2279 | 45 | app-swift+build+l10n+pkgs | SUCCESS | MERGEABLE | ,ble:3 |
| #2760 | Save offline Apple workouts and score samples off the main actor | AlexSchmidt1999 | 2026-10-10 | 1414 | 27 | app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2759 | Keep Apple training pauses and failed saves recoverable | AlexSchmidt1999 | 2026-10-10 | 672 | 18 | app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2758 | Keep opt-in iPhone performance capture running across tabs | AlexSchmidt1999 | 2026-10-10 | 1088 | 26 | app-swift+l10n | SUCCESS | MERGEABLE | ,ble:2 |
| #2751 | feat(sync): show sync progress as a share, a frontier time and time remaining | matthiasthomas | 2026-10-09 | 289 | 9 | app-swift+l10n+pkgs | SUCCESS | MERGEABLE | ,ble:5 |
| #2750 | fix(ble): stop labelling a WHOOP 5/MG as WHOOP 4.0 | christophersarmiento | 2026-10-09 | 92 | 2 | android+app-swift | SUCCESS | MERGEABLE | ,ble:2 |
| #2735 | test(analytics): cover the production recalibration fold | kavemang | 2026-10-08 | 112 | 4 | ci-tools+pkgs | SUCCESS | MERGEABLE | analytics-parity? |
| #2715 | feat(push): export sleep performance and consistency in protocol 1.1 | fearthedear | 2026-10-06 | 676 | 12 | android+docs | SUCCESS | MERGEABLE | protocol-parity?,store-parity?,ble:3 |
| #2700 | fix(alarm): move per-day wake times into alarm settings | rodrigosa7 | 2026-10-04 | 395 | 4 | app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2693 | Run Oura interrupted-drain source contract on Swift-only changes | kavemang | 2026-10-04 | 260 | 3 | android+ci-tools | SUCCESS | MERGEABLE | ,ble:1 |
| #2691 | test(android): cover skipped-release Room upgrades with banked rows | kavemang | 2026-10-04 | 69 | 1 | android | SUCCESS | MERGEABLE | store-parity? |
| #2661 | ios: a silent reminder when NOOP has not synced the strap for 3 hours | UtkuDenizAltiok | 2026-10-03 | 184 | 9 | app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2660 | sleep: list deleted nights on iOS and macOS, with recompute and hide | UtkuDenizAltiok | 2026-10-03 | 330 | 5 | app-swift+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2652 | Android: show session and lifetime offload counts in Test Centre | kavemang | 2026-10-03 | 105 | 18 | android+ci-tools+pkgs | SUCCESS | MERGEABLE | analytics-parity? |
| #2651 | feat(ios): log typed sleep marks through Shortcuts | kavemang | 2026-10-03 | 290 | 7 | app-swift+docs+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #2599 | Show connection diagnostics and classify strap clock faults | kavemang | 2026-09-29 | 291 | 24 | android+app-swift+ci-tools+pkgs | SUCCESS | MERGEABLE | ,ble:1 |
| #2583 | Separate WHOOP 5 HRV baseline at labelled R-R boundary | kavemang | 2026-09-29 | 73 | 5 | android+app-swift+ci-tools | SUCCESS | MERGEABLE | analytics-parity?,store-parity? |
| #2512 | Localize Apple Whatâ€™s New headlines from release notes | kavemang | 2026-09-26 | 277 | 20 | android+app-swift+ci-tools+docs+l10n | SUCCESS | MERGEABLE | ,ble:1 |
| #1587 | Record app build provenance for computed scores | kavemang | 2026-08-24 | 3101 | 33 | android+app-swift+ci-tools+pkgs | SUCCESS | MERGEABLE | analytics-parity?,ble:1 |

## C-ci-fail (15)

| PR | Title | Author | Created | +/- | Files | Area | CI | Merge | Flags |
|---|---|---|---|---|---|---|---|---|---|
| #2927 | sleep: stages-vs-typical uses the breakdown's percent split | andremiliano | 2026-11-20 | 15 | 1 | app-swift | FAILURE | MERGEABLE | - |
| #2925 | trends report: keep the fixed 460x640 sheet size on macOS only | andremiliano | 2026-11-20 | 5 | 1 | app-swift | FAILURE | MERGEABLE | - |
| #2906 | fix(alarms): time the wind-down nudge from the sleep need the Sleep tab states | UtkuDenizAltiok | 2026-11-06 | 291 | 8 | android+app-swift | FAILURE | MERGEABLE | - |
| #2900 | fix(sleep): measure "hours vs needed" against the one sleep need | UtkuDenizAltiok | 2026-11-05 | 127 | 6 | android+app-swift | FAILURE | MERGEABLE | - |
| #2899 | fix(apple): the Charge breakdown reports skin temperature once | UtkuDenizAltiok | 2026-11-05 | 55 | 3 | app-swift | FAILURE | MERGEABLE | - |
| #2898 | build(ios): commit the stale-battery task id that project.yml already declares | UtkuDenizAltiok | 2026-11-05 | 1 | 1 | app-swift | FAILURE | MERGEABLE | - |
| #2897 | i18n(apple): fix the readiness "Push" and confidence "Building" translations | UtkuDenizAltiok | 2026-11-05 | 10 | 1 | app-swift+l10n | FAILURE | MERGEABLE | ,ble:1 |
| #2896 | fix(ios): a tab swipe never lands on a missing Coach tab | UtkuDenizAltiok | 2026-11-05 | 76 | 3 | app-swift | FAILURE | MERGEABLE | - |
| #2879 | Flag HR-only sleep estimates as incomplete | fadkeprasad | 2026-10-29 | 80 | 17 | android+app-swift+l10n+pkgs | FAILURE | MERGEABLE | ,ble:1 |
| #2782 | feat(sleep): recalculate a selected past wake date | kavemang | 2026-10-13 | 2437 | 39 | android+app-swift+ci-tools+l10n+pkgs | FAILURE | MERGEABLE | ,ble:1 |
| #2778 | fix(ios): refresh stale custom Coach models | dev-slax | 2026-10-12 | 65 | 5 | app-swift+docs | FAILURE | MERGEABLE | - |
| #2777 | feat(ios): export NOOP states to Home Assistant | dev-slax | 2026-10-12 | 697 | 13 | app-swift+build+docs | FAILURE | CONFLICTING | - |
| #2103 | Polish German Today localization | bhelm | 2026-09-11 | 662 | 15 | android+app-swift+ci-tools+l10n | FAILURE | CONFLICTING | ,ble:1 |
| #1256 | Agent/notification center vnext | binesheb | 2026-08-11 | 1529 | 9 | android+docs | FAILURE | UNKNOWN | - |
| #746 | feat: import an iOS or cross-fork NOOP backup by row-copy instead of rejecting it | tanarchytan | 2026-07-23 | 2565 | 15 | android+app-swift+pkgs | FAILURE | CONFLICTING | - |

## C-conflict (34)

| PR | Title | Author | Created | +/- | Files | Area | CI | Merge | Flags |
|---|---|---|---|---|---|---|---|---|---|
| #2850 | feat(ios): store a zone split on imported Apple Health workouts | goodgord | 2026-10-24 | 195 | 12 | app-swift+ci-tools+l10n+pkgs | none | CONFLICTING | analytics-parity?,ble:1 |
| #2842 | feat(oura): active calories from the ring's own MET stream, behind a default-off Experimental toggle | pipiche38 | 2026-10-24 | 5057 | 65 | android+app-swift+ci-tools+docs+l10n+pkgs | SUCCESS | CONFLICTING | protocol-parity?,ble:10 |
| #2841 | feat(oura): send the official app's SetNotification mask ff on every session; retire the Test Centre A/B toggle | pipiche38 | 2026-10-24 | 852 | 31 | android+app-swift+ci-tools+docs+l10n+pkgs | SUCCESS | CONFLICTING | protocol-parity?,ble:11 |
| #2831 | fix(ios): avoid repeated RR history scans during sleep repair | ksaitor | 2026-10-22 | 125 | 10 | android+pkgs | none | CONFLICTING | store-parity? |
| #2753 | fix(whoopstore): re-home legacy 'community research' alias rows onto the registry device id | pranav6226 | 2026-10-10 | 299 | 7 | app-swift+ci-tools+pkgs | none | CONFLICTING | store-parity?,ble:1 |
| #2747 | fix(ble): reject incomplete standard heart-rate fields | UtkuDenizAltiok | 2026-10-09 | 330 | 11 | android+app-swift+ci-tools+pkgs | SUCCESS | CONFLICTING | ,ble:8 |
| #2724 | analytics: compute resting heart-rate bins in one pass | UtkuDenizAltiok | 2026-10-07 | 379 | 6 | android+ci-tools+pkgs | SUCCESS | CONFLICTING | - |
| #2723 | fix(dates): show day-keyed dates on their own day in every time zone | matthiasthomas | 2026-10-07 | 827 | 35 | android+app-swift+ci-tools+pkgs | SUCCESS | CONFLICTING | ,ble:1 |
| #2614 | i18n(android): translate the Sleep tab's hardcoded copy | paradix86 | 2026-09-30 | 1311 | 19 | android+ci-tools | SUCCESS | CONFLICTING | - |
| #2588 | test(android): keep the Charge driver half-tie tests independent of platform libm | Iskrata | 2026-09-29 | 113 | 5 | android+ci-tools+pkgs | SUCCESS | CONFLICTING | - |
| #2499 | feat: add dated weight logging and history | MatteoFari | 2026-09-26 | 1185 | 32 | android+app-swift+ci-tools+docs+l10n+pkgs | SUCCESS | CONFLICTING | ,ble:1 |
| #2498 | i18n(android): translate the Settings screen's hardcoded copy | paradix86 | 2026-09-26 | 1293 | 15 | android+ci-tools | SUCCESS | CONFLICTING | store-parity? |
| #2298 | fix(health): hold write-back while the phone is locked and skip rewriting unchanged batches | Iskrata | 2026-09-17 | 189 | 5 | app-swift+ci-tools+pkgs | SUCCESS | CONFLICTING | - |
| #2285 | fix(import): store WHOOP's absolute skin temperature as skinTempC, not as the deviation | Iskrata | 2026-09-16 | 355 | 19 | android+app-swift+ci-tools+pkgs | SUCCESS | CONFLICTING | - |
| #2284 | fix(rhr): report resting HR as the deep-sleep mean, not the night's lowest 5-min bin | Iskrata | 2026-09-16 | 730 | 22 | android+app-swift+ci-tools+docs+pkgs | SUCCESS | CONFLICTING | - |
| #1737 | feat: add on-device Daily Coach briefings | tigercraft4 | 2026-08-29 | 409 | 12 | android+app-swift | SUCCESS | CONFLICTING | - |
| #1630 | Sleep: promote the wake-spelling fold to `SleepStageVocabulary.canonicalStage`, and apply the #979 rule to SleepBench | vishk23 | 2026-08-25 | 467 | 9 | ci-tools+docs+pkgs | SUCCESS | CONFLICTING | analytics-parity? |
| #1605 | Sleep: "Bridge brief wakes" (experimental, default OFF) â€” one session per night across brief wakes | vishk23 | 2026-08-25 | 31902 | 199 | app-swift+build+docs+pkgs | none | CONFLICTING | analytics-parity?,protocol-parity?,store-parity?,ble:17 |
| #1078 | Bring macOS UI toward iOS redesign parity | liaolo | 2026-08-05 | 5143 | 56 | app-swift+docs+l10n+pkgs | none | CONFLICTING | ,ble:3 |
| #959 | Privacy: split HealthKit permissions into staged categories | tigercraft4 | 2026-07-30 | 957 | 3 | app-swift+l10n | SUCCESS | CONFLICTING | ,ble:1 |
| #957 | Privacy: route raw+log quick export through the Test Centre redaction gate | tigercraft4 | 2026-07-30 | 140 | 12 | android+app-swift+l10n | SUCCESS | CONFLICTING | ,ble:1 |
| #905 | test(schema): let the oracle declare a second migration lineage, for identifiers that cannot be renumbered | vishk23 | 2026-07-27 | 120 | 4 | android+pkgs | SUCCESS | CONFLICTING | - |
| #898 | Ask the strap to LIST its device-config keys before guessing any: a read-only 115/116 enumeration probe, with a derived key-name sweep as the fallback (#103) | vishk23 | 2026-07-27 | 4746 | 15 | android+app-swift+docs+pkgs | SUCCESS | CONFLICTING | ,ble:15 |
| #553 | coach: on-device AI Coach â€” bundled local LLM via llama.cpp (iOS) | hkuehl | 2026-07-17 | 3109 | 19 | app-swift+build+docs+pkgs | none | CONFLICTING | - |
| #464 | Sleep debt: recency-weighted, capped, asymmetric ledger (stacked on #456) | vishk23 | 2026-07-14 | 944 | 13 | android+app-swift+pkgs | SUCCESS | CONFLICTING | - |
| #422 | Sleep accuracy: self-consistency, Rest weighting, sparse deep/REM, stress night floor | Newbbsss | 2026-07-14 | 569 | 12 | android+pkgs | none | CONFLICTING | - |
| #419 | fix(notifications): battery alerts never requested OS notification permission | vishk23 | 2026-07-14 | 340 | 6 | app-swift+l10n | SUCCESS | CONFLICTING | ,ble:1 |
| #418 | Add stress/sleep ML train harness and reproduce pack | Newbbsss | 2026-07-14 | 3440 | 29 | ci-tools+docs | none | CONFLICTING | - |
| #411 | docs: document DaytimeStress, StressIndex, HRVFreqDomain, StressOnsetDetector | vishk23 | 2026-07-14 | 47 | 1 | docs | SUCCESS | CONFLICTING | - |
| #403 | Personalize the Today view greeting | Quaii | 2026-07-13 | 352 | 20 | android+app-swift+pkgs | SUCCESS | CONFLICTING | - |
| #397 | Replace the More tab with Quick Launch and customisable Favourites | Quaii | 2026-07-13 | 5003 | 40 | android+app-swift+docs+l10n+pkgs | SUCCESS | CONFLICTING | ,ble:2 |
| #394 | feat(today): calibration-milestone countdown cards (WHOOP-style timeline) | tanarchytan | 2026-07-13 | 741 | 8 | android+app-swift+pkgs | SUCCESS | CONFLICTING | - |
| #339 | Respiratory rate: prefer PPG-derived estimate over RSA when available (#103) | digitalerdude | 2026-07-12 | 1681 | 48 | android+app-swift+l10n+pkgs | SUCCESS | CONFLICTING | ,ble:12 |
| #84 | PROTOTYPE: procedural weather moods on the day-cycle sky | ryanbr | 2026-07-08 | 481 | 11 | android+app-swift+docs | none | CONFLICTING | ,ble:1 |

## D-draft (12)

| PR | Title | Author | Created | +/- | Files | Area | CI | Merge | Flags |
|---|---|---|---|---|---|---|---|---|---|
| #2966 | feat(ios): notify when live heart rate stops being recorded | attorneydev | 2026-12-11 | 64 | 3 | app-swift+l10n | none | MERGEABLE | draft,ble:1 |
| #2965 | feat: opt-in Net Energy Key Metrics tile | attorneydev | 2026-12-11 | 1134 | 29 | android+app-swift+ci-tools+l10n+pkgs | none | MERGEABLE | store-parity?,draft,ble:1 |
| #2964 | feat: Energy screen â€” calories burned vs eaten, net and estimated weight change | attorneydev | 2026-12-11 | 1004 | 21 | android+app-swift+ci-tools+l10n+pkgs | none | MERGEABLE | store-parity?,draft,ble:1 |
| #2963 | feat(ios): read Dietary Energy from Apple Health into Calories In | attorneydev | 2026-12-11 | 13 | 1 | app-swift | none | MERGEABLE | draft |
| #2921 | docs: cognitive annealing protocol + falsification slice (#79) | kvnloo | 2026-11-19 | 520 | 2 | docs | SUCCESS | MERGEABLE | draft,ble:1 |
| #2837 | fix(power): enforce saving cadence for automatic sync triggers | fadkeprasad | 2026-10-24 | 197 | 6 | android+app-swift | SUCCESS | MERGEABLE | draft,ble:5 |
| #2829 | Bound Android WHOOP 4 history stalls and scan outcomes | kavemang | 2026-10-21 | 631 | 8 | android | SUCCESS | MERGEABLE | draft,ble:8 |
| #2792 | fix: show intraday stress before a nightly baseline exists | srv1n | 2026-10-15 | 216 | 13 | android+app-swift | none | MERGEABLE | draft |
| #2647 | fix(apple): await active-device seed before WHOOP startup | kavemang | 2026-10-02 | 299 | 3 | app-swift | SUCCESS | MERGEABLE | draft,ble:3 |
| #2611 | feat(workouts): preserve timed GPS routes across platforms | SpurgtBror | 2026-09-30 | 2908 | 31 | android+app-swift+ci-tools+pkgs | SUCCESS | CONFLICTING | analytics-parity?,draft,ble:1 |
| #2282 | feat(health): write each night's beat-to-beat intervals to Apple Health as heartbeat series | Iskrata | 2026-09-16 | 508 | 7 | app-swift+ci-tools+pkgs | SUCCESS | CONFLICTING | analytics-parity?,draft |
| #2281 | feat(health): stamp nightly vitals inside the night they describe, not at its wake | Iskrata | 2026-09-16 | 158 | 5 | app-swift+ci-tools+pkgs | SUCCESS | CONFLICTING | draft |

## D-other (58)

| PR | Title | Author | Created | +/- | Files | Area | CI | Merge | Flags |
|---|---|---|---|---|---|---|---|---|---|
| #2992 | fix(import): let date-named wellness JSON reach brand detection | coder-kuttappan | 2026-12-17 | 17 | 2 | pkgs | none | MERGEABLE | ,ble:2 |
| #2989 | Backup/pre source sync 2026 12 16 | binesheb | 2026-12-16 | 1369 | 23 | android+app-swift+ci-tools+docs+pkgs | none | MERGEABLE | analytics-parity?,ble:7 |
| #2986 | WHOOP 4.0: skin temperature is v24 @76, not @72 (#2945) | xdozh | 2026-12-14 | 2202 | 35 | android+app-swift+docs+pkgs | none | MERGEABLE | analytics-parity?,protocol-parity?,store-parity?,ble:13 |
| #2985 | macOS: stable local signing identity so the Bluetooth grant survives rebuilds (#309) | xdozh | 2026-12-14 | 43 | 2 | build+docs | none | MERGEABLE | - |
| #2984 | Import workout routes from an Apple Health export (#1205) | xdozh | 2026-12-14 | 417 | 8 | app-swift+pkgs | none | MERGEABLE | - |
| #2983 | Strain: TRIMP-fed ATL/CTL training load (default-off) | xdozh | 2026-12-14 | 190 | 2 | pkgs | none | MERGEABLE | analytics-parity? |
| #2982 | HRV: fixed 5-min nightly window (default-off) | xdozh | 2026-12-14 | 573 | 6 | pkgs | none | MERGEABLE | analytics-parity? |
| #2981 | Recovery: ln(RMSSD) z-score vs 7-day baseline (default-off) | xdozh | 2026-12-14 | 139 | 2 | pkgs | none | MERGEABLE | analytics-parity? |
| #2980 | HRV: Lipponenâ€“Tarvainen artifact correction (default-off) | xdozh | 2026-12-14 | 199 | 2 | pkgs | none | MERGEABLE | analytics-parity? |
| #2979 | WHOOP 4.0: store the v24 frame-92 step counter as instrumentation (#2945) | xdozh | 2026-12-14 | 246 | 14 | android+pkgs | none | MERGEABLE | protocol-parity?,store-parity?,ble:7 |
| #2978 | macOS: one source of truth for connection status, plus sync/menu-bar UI fixes | xdozh | 2026-12-14 | 718 | 68 | app-swift+l10n+pkgs | none | MERGEABLE | ,ble:4 |
| #2977 | Empty-offload banner: stop blaming the clock when it is verified (#1754) | xdozh | 2026-12-14 | 618 | 9 | app-swift+pkgs | none | MERGEABLE | protocol-parity?,ble:6 |
| #2976 | WHOOP 4.0: pace the clock exchange so SET_CLOCK latches (#2869) | xdozh | 2026-12-14 | 528 | 7 | app-swift+pkgs | none | MERGEABLE | protocol-parity?,ble:5 |
| #2972 | Add Thai localization | s0ngkran | 2026-12-12 | 15648 | 16 | android+app-swift+build+ci-tools+l10n+pkgs | none | MERGEABLE | ,ble:4 |
| #2971 | feat(coach): add GPT-6 OpenAI models and Fast options | s0ngkran | 2026-12-12 | 607 | 23 | android+app-swift+l10n | none | MERGEABLE | ,ble:1 |
| #2960 | fix(timeline): convert WHOOP 4.0 skin temp with the learned anchor | Ayu5hsingh | 2026-12-08 | 164 | 11 | android+app-swift+ci-tools+pkgs | none | MERGEABLE | - |
| #2956 | docs: warn about data loss before Android reinstall | eabdenna | 2026-12-06 | 8 | 1 | docs | none | MERGEABLE | - |
| #2952 | fix(ios): keep the background re-score under the iOS CPU limit | BraedenBDev | 2026-11-29 | 3138 | 43 | app-swift+pkgs | none | MERGEABLE | analytics-parity?,store-parity?,ble:9 |
| #2951 | feat(ios): tell the user once when strap data has stopped arriving for 6 hours | BraedenBDev | 2026-11-29 | 414 | 6 | app-swift+l10n | none | MERGEABLE | ,ble:2 |
| #2950 | fix(analytics): sign weight and height into the day cache config | BraedenBDev | 2026-11-29 | 75 | 5 | android+app-swift+pkgs | none | MERGEABLE | - |
| #2949 | perf(store): cut the store-read CPU of a background re-score | BraedenBDev | 2026-11-29 | 517 | 5 | ci-tools+pkgs | none | MERGEABLE | store-parity? |
| #2946 | fix(ios): stop background CPU kills during history sync; hand off a stalled scan | newideas99 | 2026-11-29 | 170 | 5 | app-swift | none | MERGEABLE | ,ble:2 |
| #2944 | fix(sleep): resolve displayed efficiency from the selected night | ssthormess | 2026-11-25 | 226 | 13 | android+app-swift | none | MERGEABLE | - |
| #2937 | feat(android): upgrade to latest stable toolchain | hugoncosta | 2026-11-22 | 6055 | 37 | android+ci-tools+docs | none | MERGEABLE | analytics-parity?,store-parity? |
| #2918 | Android: simplify dark theme and Today dashboard | farreshashil-ctrl | 2026-11-16 | 185 | 7 | android | none | MERGEABLE | - |
| #2915 | fix(backup): zip a SQLite backup-API copy, not the live database file | johannesdwicahyo | 2026-11-13 | 101 | 2 | app-swift | none | MERGEABLE | - |
| #2914 | fix(import): accept localised Apple Health export filenames | scottham | 2026-11-13 | 236 | 6 | android+ci-tools+pkgs | none | MERGEABLE | - |
| #2913 | fix(restore): the pre-import snapshot keeps commits still in the live WAL | johannesdwicahyo | 2026-11-12 | 65 | 2 | app-swift | none | MERGEABLE | - |
| #2912 | fix(ios): a restored WHOOP 5/MG estimates battery against the 5/MG rated life | johannesdwicahyo | 2026-11-12 | 80 | 2 | app-swift | none | MERGEABLE | ,ble:1 |
| #2911 | fix(day-owner): minutes of live HR no longer override a night stored under the same strap's archived row | johannesdwicahyo | 2026-11-12 | 167 | 11 | android+app-swift+ci-tools+pkgs | none | MERGEABLE | - |
| #2910 | fix(devices): re-adding a removed strap reconnects without an app restart | johannesdwicahyo | 2026-11-11 | 44 | 5 | android+app-swift | none | MERGEABLE | ,ble:4 |
| #2909 | fix(source-identity): removed devices never claim a live link | johannesdwicahyo | 2026-11-11 | 33 | 4 | android+pkgs | none | MERGEABLE | ,ble:2 |
| #2907 | Whoop style UI | abdullahalmaeeni7-dot | 2026-11-06 | 150 | 3 | app-swift+pkgs | none | MERGEABLE | - |
| #2902 | UI additions/Optimisations on Your Cards, Charts, Workouts, Data Sources & Margins | themagicalmammal | 2026-11-05 | 111156 | 34 | android+app-swift+ci-tools+l10n+pkgs | none | MERGEABLE | ,ble:1 |
| #2895 | feat(ios): Workout Live Activity with its own switch | Sternpaul | 2026-11-05 | 507 | 9 | app-swift+l10n | none | MERGEABLE | ,ble:1 |
| #2892 | feat(design): slate dashboard look on Apple platforms | Sander2501 | 2026-11-03 | 941 | 35 | app-swift+pkgs | none | MERGEABLE | - |
| #2891 | fix(store): stop recounting unchanged nights in the per-day witnesses | msff | 2026-11-03 | 1826 | 31 | android+app-swift+ci-tools+pkgs | none | MERGEABLE | ,ble:1 |
| #2889 | fix(macos): redraw the menu-bar label only when what it shows changes | msff | 2026-11-01 | 290 | 4 | app-swift | none | MERGEABLE | - |
| #2888 | fix(store): stop the re-score fingerprints walking whole streams | msff | 2026-11-01 | 249 | 15 | android+app-swift+pkgs | none | MERGEABLE | ,ble:1 |
| #2883 | feat(coach): add OpenRouter as a bring-your-own-key provider | manuelrdz16 | 2026-10-30 | 480 | 10 | android+app-swift+docs | none | MERGEABLE | - |
| #2878 | fix(i18n): correct wrong and untranslated Charge and Effort labels | andynilson | 2026-10-28 | 32 | 6 | android+app-swift+l10n | none | MERGEABLE | ,ble:2 |
| #2876 | test(analytics): skip the negative half-tie on JVMs whose exp is fdlibm | andynilson | 2026-10-28 | 24 | 1 | android | none | MERGEABLE | analytics-parity? |
| #2875 | fix(android): stop calling the API 34 LocalDate.ofInstant on minSdk 26 | andynilson | 2026-10-28 | 59 | 4 | android | none | MERGEABLE | - |
| #2874 | test(tools): resolve the temp root so source-reference tests pass on macOS | andynilson | 2026-10-28 | 4 | 1 | ci-tools | none | MERGEABLE | - |
| #2870 | i18n(android): complete the ru catalog and close the hardcoded-literal backlog | Mauladen | 2026-10-28 | 3217 | 53 | android+ci-tools | none | MERGEABLE | store-parity? |
| #2866 | i18n: add Dutch localization to the Apple apps | Lukasjoosten | 2026-10-27 | 24548 | 8 | app-swift+ci-tools+l10n+pkgs | none | MERGEABLE | ,ble:4 |
| #2865 | i18n: add Dutch localization (Android) | Lukasjoosten | 2026-10-27 | 2869 | 6 | android+ci-tools | none | MERGEABLE | - |
| #2851 | Keep the strap switcher visible when a strap drops out | charliecai01 | 2026-10-25 | 30 | 3 | android+app-swift | none | MERGEABLE | - |
| #2849 | fix(sleep): stop mergePeriods absorbing short runs across a data gap | goodgord | 2026-10-24 | 328 | 4 | android+pkgs | none | MERGEABLE | - |
| #2845 | perf(coach): redraw only the reply bubbles whose text changed | goodgord | 2026-10-24 | 132 | 1 | app-swift | none | MERGEABLE | - |
| #2844 | fix(ios): Coach tab swipes switched tabs, and its keyboard could not be dismissed | goodgord | 2026-10-24 | 30 | 3 | app-swift | none | MERGEABLE | - |
| #2816 | fix(ble): stop WHOOP 4.0 EVENT frames from holding a stalled offload open | solpxlb | 2026-10-20 | 146 | 4 | android+app-swift | none | MERGEABLE | ,ble:3 |
| #2813 | Ios call buzz and coach fix | ahmadssadiq | 2026-10-19 | 570 | 16 | app-swift+build+pkgs | none | MERGEABLE | protocol-parity?,ble:3 |
| #2812 | iOS: buzz the strap for incoming calls (double-tap to silence) + fix Coach 400 on newer OpenAI models | ahmadssadiq | 2026-10-19 | 356 | 8 | app-swift+pkgs | none | MERGEABLE | protocol-parity?,ble:2 |
| #2797 | fix(ble): Apple one-shot buzz on WHOOP 5/MG no longer sends RUN_ALARM | JohanStefanes | 2026-10-15 | 35 | 3 | app-swift+pkgs | none | MERGEABLE | protocol-parity?,ble:2 |
| #2795 | fix(copy): correct stale and misleading WHOOP 5.0/MG text on Apple, Android and docs | JohanStefanes | 2026-10-15 | 2580 | 67 | android+app-swift+ci-tools+docs+l10n+pkgs | none | MERGEABLE | protocol-parity?,ble:12 |
| #2707 | feat(android): buzz the wrist for any app that notifies you, not just the curated nine | suprfire | 2026-10-04 | 1273 | 19 | android | none | MERGEABLE | - |
| #1241 | Feat/noop next v2 | binesheb | 2026-08-11 | 1533 | 8 | android+docs | none | UNKNOWN | - |
