# 024 — Apple-standard type ramp

> **Status:** IMPLEMENTING
> **Branch:** `devin/024-apple-type-ramp` · **Depends on:** none · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

Align MOVA's typography with the Apple Health / Fitness type standard — one family
(SF Pro on Apple platforms, platform sans on Android), Apple's named Dynamic Type
ramp, **semibold** titles, **bold** numerals, secondary-gray labels, and value+unit
decomposition (large bold figure, smaller unit) — replacing the current heavier
weights (`.heavy` numerals, `.bold` card titles) and the ~300 ad-hoc
`.font(.system(size:))` call sites that bypass the named scale.

## User stories

- As a user, I see the same typographic hierarchy as Apple Health/Fitness: bold
  screen titles, semibold card titles, bold accent-colored metric numbers with a
  smaller unit, gray secondary labels.
- As a user, all app text scales with Dynamic Type (iOS) / font scale (Android) —
  no fixed-size text in views.

## Product reference

Apple Fitness "Summary" tab (reference screenshot, 2026-12-27): SF Pro, Large Title
34 Bold ("Summary"), subheadline 15 Regular secondary (date), headline 17 Semibold
card titles, ~title1 28–34 Bold accent-colored metrics with footnote-size units,
caption 11–12 axis labels.

## Functional requirements

- FR-01: `NeoStyle` card titles use `.headline` **semibold** (was bold); section
  headers `NeoStyle.headline` use `.title2` bold (was `.title` bold); numeric
  styles (`bigNumber`, `number`, `rowNumber`, `NeoKit.heroNumber`/`blockNumber`/
  `tileNumber`/`factNumber`) use **bold**, not heavy.
- FR-02: `NeoStyle.body`/`bodyStrong`/`button` sit on `.body` (17 pt, Apple's
  body) instead of `.subheadline` (15 pt). `NeoKit.unit` drops to semibold
  (Apple units are lighter than the numeral); `NeoKit.name` subheadline semibold.
- FR-03: `StrandFont` doc comments corrected to actual SwiftUI point values
  (body 17, subhead 15, footnote 13, caption 12) — the comments were stale and
  caused the Android twin to hardcode wrong sizes.
- FR-04: `MovaType` (Android) mirrors the *actual* Swift ramp: body 17sp,
  subhead 15sp, footnote 13sp, bodyNumber 17sp (was 15/13/11).
- FR-05: Ad-hoc `.font(.system(size:…))` on text views maps to the nearest named
  token; only chart/Canvas internals and symbol-metric sizing keep fixed sizes.
- FR-06: No stored value, migration, decoder, or dedup key changes — UI parity is
  feature-level (type *appearance* converges; pixel parity is not required).

## Non-functional requirements

- NFR-01: All touched styles keep Dynamic Type scaling (named text styles or
  `UIFontMetrics`/`scaledFont`); no regression for accessibility sizes.
- NFR-02: Classic design (SF Rounded + ALL-CAPS labels, macOS always) keeps its
  face — the Apple alignment applies to sizes/weights; Neo is already plain SF.

## Scope and out of scope

In scope: `Packages/StrandDesign` type tokens (`Typography.swift`, `NeoStyle.swift`,
`NeoKit.swift`), `StrandiOS/**` and `Strand/**` view-level font call sites,
`android/app/src/main/java/com/mova/ui/Theme.kt` (`MovaType`) and raw `fontSize`
in Android screens where a token exists. Out of scope: widget/GLANCE text
(fixed-size by platform), Canvas/chart draw calls, the Classic ALL-CAPS label
idiom, `.movabak`/sync payloads, Android font family (Roboto is the documented
substitute — SF Pro cannot ship on Android).

## Existing reusable components

- `StrandFont` (`Packages/StrandDesign/.../Typography.swift`) — named ramp,
  `number(_:weight:)`/`display(_:)` for numerals, `overlineScaled(_:)`.
- `NeoStyle` (`NeoStyle.swift`), `NeoKit` tokens + `NeoMetric` (value+unit).
- `MovaType` (`Theme.kt`) — Android twin, `tnum` tabular figures.

## Affected source files

- `Packages/StrandDesign/Sources/StrandDesign/{Typography,NeoStyle,NeoKit}.swift`
- `StrandiOS/Neo/*.swift`, `StrandiOS/App/RootTabView.swift`
- `Strand/Screens/*.swift`, `Strand/Onboarding/`, `Strand/Liquid/`
- `android/app/src/main/java/com/mova/ui/Theme.kt` (+ raw `fontSize` call sites)

## Cross-platform parity plan

No stored/computed values cross platforms — UI-only. Parity is enforced by the
token tables staying numerically identical: `StrandFont` ↔ `MovaType` same
point/sp values and weights (this spec fixes the 15/13/11 vs 17/15/13 drift the
stale comments caused). Verification: side-by-side token table in PR + Android
`compileFullDebugKotlin` + iOS/macOS builds; visual check on simulator/device
documented in PROGRESS.md.

## Acceptance criteria

- AC-01: `swift build` + `swift test` green on `Packages/StrandDesign`.
- AC-02: `xcodebuild` builds `Strand` (macOS) and `MOVAiOS` schemes — the only
  validation for app-target Swift (no default CI).
- AC-03: `./gradlew compileFullDebugKotlin` + `testFullDebugUnitTest` green.
- AC-04: Zero `.font(.system(size:` on *text views* in `StrandiOS/Neo`;
  remaining fixed sizes limited to Canvas/chart internals + symbol sizing.
- AC-05: `rg "weight: \.heavy"` in view code → 0 (chart internals excepted).
- AC-06: Token tables numerically identical across `StrandFont`/`NeoStyle` and
  `MovaType` (17/15/13/12/11 + semibold titles/bold numerals).
- AC-07: Visual check: a Neo page vs. Apple Fitness Summary — title/card/number
  weights indistinguishable in hierarchy.
