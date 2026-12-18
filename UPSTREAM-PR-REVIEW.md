# Upstream PR Deep Review — ryanbr/noop

Generated: 2026-12-18 · 190 open PRs · 144 diffs reviewed hunk-by-hunk (15 parallel reviewers against the repo's parity/BLE/rules contract) · 33 conflict comments · 13 skipped (12 drafts + #84 maintainer prototype)

**VERIFIED = diff review only.** Nothing was compiled or executed — this machine has no Swift/Xcode/Android-SDK/WHOOP strap. Every "LGTM" means "the diff reads correctly against the rules", not "it builds".

## Verdict summary (144 reviewed)

| Verdict | Count | Meaning |
|---|---|---|
| LGTM | 28 | Sound, CI green, mergeable — ready for a maintainer merge |
| LGTM_UNVERIFIED | 87 | Diff looks right but needs CI run / app-build dispatch / hardware check |
| NEEDS_CHANGES | 29 | Concrete defect found — evidence in the comment |
| CONFLICTING (factual) | 33 | Conflicts with main — needs rebase or close |
| Skipped | 13 | 12 drafts (author not done) + #84 (maintainer's own prototype) |

## The big patterns

**Parity violations cluster (the #1 repo rule).** Nine PRs land analytics/protocol/store changes Swift-only with "Kotlin twin: not yet written" in comments and no justification: #2986, #2983, #2982, #2981, #2980, #2979, #2992, #2760, #2951. The parity contract requires twins in the same PR.

**The `.stalebattery` Info.plist stray hunk.** Four PRs (#2833, #2777, #2851, #2813) accidentally carry the same `$(PRODUCT_BUNDLE_IDENTIFIER).stalebattery` BGTaskScheduler addition — it's a local xcodegen regeneration artifact. PR #2898 proposes it standalone (LGTM). Each stray-carrier got told to drop or split it.

**i18n regressions.** #1241 and #1256 (same rewrite, two PRs) replace all localized strings with hardcoded English and silently delete the quiet-hours pickers + daily-reports section. #2778, #2777, #2103, #2902, #2512, #2870 also have specific i18n issues.

**Fork-local code leaking into upstream PRs.** #2813 ships literal `// Local patch:` comments and a commented-out watchOS target. #2989 ships the author's fork-maintenance docs (FORK_SYNC.md, boilerplate roadmap).

**Silent default flips.** #2918 and #2892 (redesign PRs) change palette/layout defaults — existing users who never saved a pref get silently re-themed on upgrade; no migration key. #2907 replaces three tabs with a placeholder "Community" tab and flips `liquidTodayEnabled` — empty PR body.

**Stale/conflicting-but-good.** The conflict tier has several substantive features (July–Sep) that only need a rebase: #418/#422 sleep ML harness, #553 on-device llama.cpp coach, #957/#959 privacy work, #1737 daily coach, #2723 timezone dates, #2747 BLE HR validation, #2841/#2842 Oura features.

**Stacked PRs to watch:** #2761 and #2758 stacked on #2759 (which itself NEEDS_CHANGES — dropped dedup path); #2891 stacked on #2888; #2982 ⊃ #2981; #2915 stacked on #2913; #2933 stacked on #2781.

## Cross-PR duplicates worth noting

- #1241 and #1256 are essentially the same notifications-screen rewrite, both broken the same way.
- #2976→#2977→#2978 is one author's clock-sequencing stack; #2977/2976 are LGTM_UNVERIFIED (Apple-only, hardware-derived behavior stated) but #2978 has a real Oura/WHOOP sync-chip bug.
- #2958 / #2774 / #2971 / #2715 all circle the same OpenAI modern-params retry on different surfaces — the Swift/Android twins should be reconciled once, not four times.

## What was NOT done

- No comments posted yet — pending your approval of the manifest.
- 12 draft PRs untouched.
- No execution testing (impossible here) — flagged in every LGTM_UNVERIFIED comment as "needs CI/app-build/hardware".
