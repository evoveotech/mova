# Cherry-pick shortlist — upstream ryanbr/noop PRs worth taking into evoveotech/noop

Generated: 2026-12-18 from the 144-PR deep review. Ranked by user impact × parity-completeness × risk.
Apply notes: upstream diffs land at OLD paths (`com/noop/`, `NOOPWatch/`, `NoopLocalAccess/`). Cherry-picks will conflict on renamed paths — resolve by moving files to fork paths + identifier renames (sync-upstream.ps1 §11b logic). Re-run the fork-preservation/branding steps after each batch.

## Tier 1 — real user-facing bugs, parity-complete, low risk

| PR | Fix | Why take it | Watch for |
|---|---|---|---|
| #2875 | `LocalDate.ofInstant` crash on Android 8–13 | Actual crash on minSdk 26–33; tiny diff + guard test | Android-only |
| #2941 + #2939 | Imported sleep efficiency stored 0–100 vs 0–1 fraction | Wrong numbers on screen for every Oura/Garmin import; merge both together | Pair — order matters |
| #2909 + #2910 + #2911 | Remove→re-add strap loses nights/reconnect fails | Data-loss trio; mirrored fixes both platforms, same bug family | Take as a set |
| #2940 | Insights "Rest" reads wrong metric | Ranking bug; parity fix both platforms | — |
| #2920 | 2W/3W trend chips skip to ALL | Small, tested, self-contained | — |
| #2950 | Day cache doesn't invalidate on weight/height edit | Stale recovery/strains after profile edits; twin both sides | — |
| #2849 | `mergePeriods` drops worn night after >maxGap charging gap | Sleep data loss; oracle-verified 60 cases both twins | — |
| #2879 | HR-only nights get `stagingSparse` caveat | Honest UX; twins + all 9 locales | — |
| #2722 | 5-min SDNN accepts duplicated/banked beats | Data quality; Double-bit oracle both sides | avgSdnn can now be nil |
| #2649 | Main-sleep band 20:00→19:00 | Early bedtimes misclassified; oracle-pinned | Behavior change, intended |
| #2904 | Skin-temp deviation shown in wrong unit on °F | Formatter parity, oracle-pinned | — |
| #2905 | "From WHOOP" label on imported debt figure | Naming fix, twins + tests | — |
| #2919 | macOS App Nap stalls drains | Hardware-verified by author (~32 chunks/min) | macOS-only |
| #2816 | Type-48 EVENT frames re-arm backfill watchdog | Stuck-sync fix, twins + tests | BLE-adjacent but decode-level |
| #2797 | `buzzStrapOnce` can fire-and-clear armed alarm on 5/MG | Removes a write that eats an alarm slot; hardware-verified | Aligns with Android |
| #2960 | WHOOP4 skin-temp learned-anchor conversion | Mirrored resolvers + tests both platforms | Subsumes part of #2986? check |

## Tier 2 — solid improvements, needs the noted check

| PR | What | Note |
|---|---|---|
| #2913 + #2915 | Torn-backup fix (snapshot via backup API) | Stacked pair, iOS; apply together |
| #2914 | Localized Apple Health export recognition (`导出.xml`) | Shared rule, 14-case table both sides |
| #2912 | Battery rated-hours on BLE-restored models | App-target Swift |
| #2888 + #2891 | rowid-frontier re-score fingerprints | Stacked pair, perf, mirrored + plan tests |
| #2832 | `WhoopStore` nonisolated reads | Swift-only by design (Room separate); compiler-enforced |
| #2693 | Oura cursor contract moved to path-agnostic Tools suite | Fixes a real CI coverage hole |
| #2691 | Room skipped-release upgrade tests | Test-only |
| #2781 + #2933 | pt-PT translations | Stacked; order matters |
| #2878 | "Charge" mistranslations (fee/billing sense) | Both platforms |
| #2870 | Android i18n backlog close-out | Big; two flagged stragglers (younger/older, plural "s") |
| #2865 + #2866 | Dutch locale (Android + Apple pair) | Take together |
| #2972 | Thai locale + Buddhist-calendar guard | Complete |
| #2712 | Italian WHOOP CSV import | Identical maps both platforms + tools |
| #2717 | docs index + SAFEGUARDS policy update | Contains a policy sentence reversal — check before taking |
| #2707 | Per-app notification discovery on Android | Large but reviewed-clean; Android-only by design |
| #2599 | Clock-status verdict label | Devices card gets null clock (minor gap, noted) |
| #2804 | HR merge off main actor | Verify Sendable captures on our tree |
| #2767 | Oura last-seen refresh | Experimental-brand path |
| #2735, #2704, #2876, #2874 | Test-only improvements | Free wins |

## Skip / take with caution

- **BLE/connection-timing PRs** (#2976, #2977, #2750, #2802, #2787, #2751): Apple-only, hardware-derived behavior — can't validate; take only if you test on a strap.
- **Parity violators** (#2980–#2986 analytics stack, #2992, #2760, #2951, #2978): Swift-only logic — taking them makes OUR fork diverge instead; take only with the Kotlin twin written.
- **Broken rewrites** #1241, #1256 — skip entirely.
- **Redesign flips** #2892, #2907, #2918 — silently re-theme existing installs; decide deliberately, don't cherry-pick accidentally.
- **#2989, #2813** — fork-local code pollution; reject.
- **#2898** (stalebattery plist): check our generated Info.plist — xcodegen regen may already emit it; if so, no cherry-pick needed.

## Suggested execution order

Batch 1 (pure bugs, smallest): #2875, #2920, #2950, #2940
Batch 2 (data-loss trio): #2909, #2910, #2911
Batch 3 (pairs): #2941+#2939, #2913+#2915
Batch 4 (analytics oracles): #2849, #2722, #2649, #2904, #2905, #2960, #2879, #2816, #2797
Batch 5 (locales): #2781+#2933, #2878, #2870, #2865+#2866, #2972, #2712
Batch 6 (platform fixes): #2919, #2832, #2912, #2914, #2804, #2888+#2891, #2707, #2599, #2693, #2691, tests
