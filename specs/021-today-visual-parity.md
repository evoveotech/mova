# 021 - Today visual and interaction parity

> **Status:** IMPLEMENTING | **Branch:** `devin/021-today-visual-parity`

## Objective

Make a missing score look different from a low score, keep notices actionable,
and open Settings in the right place. Preserve Neo's character and score tiles
and Classic/Liquid's gauges. Match behavior, not pixels.

## UI wireframe

Illustrative content, not new strings or a fixed calibration threshold:

```text
                 Charge             Effort           Rest
Classic/Liquid   [icon + ticks]     [bolt]           [moon]
                 Calibrating        No data          Needs a tracked night
Neo tiles        | Charge      |    | Effort    |    | Rest                 |
                 | icon, ticks |    | bolt      |    | moon                 |
                 | Calibrating |    | No data   |    | Needs a tracked night|

Notice title                                [Calibrating] [x]
Explanation wraps below the title, not underneath the button.
```

## Requirements and acceptance

| ID | Requirement | Acceptance check |
|----|-------------|------------------|
| FR-01 / AC-01 | On iOS 26 shared cards use `.glassEffect(.regular, in: shape)`. Keep metric color in content and a faint border. | Changing card transparency visibly changes the surface, not text opacity. Neither theme gains a full-card metric wash. |
| FR-02 / AC-02 | Give shared sheet/split headers full-width glass and a hairline divider; use `.scrollEdgeEffectStyle(.soft, for: .all)` in the shared scroll scaffold. | Scroll a populated list under its header in each design. On pre-26 iOS the existing fallback remains. |
| FR-03 / AC-03 | Use capsule glass for shared badges, state pills and readiness; use interactive glass discs for circular Today actions. | Only the primary action keeps its accent. Secondary actions remain legible; pre-26 fills remain intact. |
| FR-04 / AC-04 | Use an icon and state label for each missing score in the same footprint as its scored state. Use one tick per required Charge night, filling only earned nights. Show the tracked-night hint when Charge exists but Rest does not. | Check empty, calibrating, carried, valid zero and populated states. No empty gauge or invented number. A carried Charge keeps its real, dimmed gauge or Neo value and date; an arriving score does not move adjacent cells. |
| FR-05 / AC-05 | Put dismiss in the title row rather than on top of the notice. | With a long title, calibration badge and large text, all remain readable and dismiss is reachable. Dismiss to Updates, then restore the same notice. |
| FR-06 / AC-06 | Lead collapsed intelligence with `brain.head.profile` on Apple and `Psychology` on Android. | Expand/collapse still works. VoiceOver/TalkBack reads the title and control state, not a second glyph label. |
| FR-07 / AC-07 | Route the Today avatar through the host's Settings action, including Neo. | Native Mac selects the sidebar pane; iOS running on Mac pushes Settings under More; iPhone and iPad open the existing sheet. Back/dismiss returns normally. |
| FR-08 / AC-08 | All three iOS Home Screen widget sizes explain an absent first snapshot. | With a reachable shared group: "Open MOVA once". With an unreachable group: explain the install problem and reinstall action. A published snapshot still shows scores. |

## Implementation scope

- Apple reference for missing data: `Strand/Screens/TodayView.swift`. Check
  `Strand/Liquid/LiquidTodayView.swift` separately: `neoHeroCard` uses score
  tiles, and `neoScene` currently sets `showSettings` directly.
- Android: `ScoreHeroRow` in `TodayScreen.kt` and `DataPendingNote` in
  `Components.kt`. Preserve existing metric taps, responsive stacking,
  calibration priority and score formatting. Do not introduce an Android Neo
  shell to mirror an iOS design toggle.
- Verify existing `Packages/StrandDesign` components and
  `StrandiOSWidgets/MOVAWidget.swift` before changing them. Keep bespoke Neo
  surfaces distinct from shared glass chrome.
- NFR-01: Reuse existing localized state labels, metric icons and accessibility
  actions. Ticks convey one spoken progress value, not individual focus stops.
- NFR-02: No changes to scoring, storage, sync, strap behavior or widget payloads.

## Verification before acceptance

Build `Strand` and `MOVAiOS` if app Swift changes. Run Android
`assembleFullDebug` and `testFullDebugUnitTest` for Compose changes. Exercise
AC-01 through AC-08 on the applicable hosts, with the iOS design toggle both
ways, normal and enlarged text, and both empty and populated data. Record
runtime checks separately from compile results. No implementation or runtime
validation is claimed by this draft.
