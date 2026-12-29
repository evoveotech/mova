# 034 — Muscle map (Balance / Fatigue / Strength body view)

> **Status:** IN REVIEW
> **Branch:** `devin/034-muscle-map` · **Depends on:** the Forge lift log (liftSet/liftSession
> schema, `LiftMuscle`, `MuscleAttribution`) · **Roadmap:** [`docs/ROADMAP.md`](../docs/ROADMAP.md)

## Objective

A "Muscles" screen — reachable from the Health tab on iOS and Android — that shows a
front/back body figure coloured by where the user's recent lifting went, in the style of
the reference screen (segmented **Balance / Fatigue / Strength**, a **Front / Back**
toggle, a muscle list). Every number on it is arithmetic the user can redo from their own
logged sets: no invented fatigue or strength scores.

## User stories

- As a user, I can see which muscles my recent lifting has been hitting, on a body figure.
- As a user, I can check how this week's sets per muscle compare with the research floor.
- As a user, I can see my best estimated one-rep max per muscle over the recent window.
- As a user, I can see how much of my logged work carried muscle attribution at all
  ("N of M sets attributed").

## Product reference

Reference UX: the muscle-balance screen popularised by lifting trackers (Hevy's Muscles
view). Data model: `LiftMuscle` (`Packages/WhoopStore`), `MuscleAttribution`
(`Packages/StrandImport` — landed as "groundwork for a per-muscle strength view"; this is
that view), `LiftMetrics` (`Packages/StrandAnalytics`).

## Functional requirements

- FR-01: A Muscles screen exists on iOS (Neo + classic Health surfaces) and Android
  (Health → records section), titled "Muscles", pushed from the Health tab.
- FR-02: Three segments — Balance, Fatigue, Strength — share one body figure with a
  Front/Back toggle. Each muscle's shading follows that segment's intensity (0 → base
  colour, 1 → full hue).
- FR-03: **Balance** — share of credited sets per muscle over the last 28 days; list rows
  read "N% of recent work", sorted descending. Intensity = share / max share.
- FR-04: **Fatigue** — fractional sets per muscle over the last 7 days vs
  `LiftMetrics.ReferenceDose.hypertrophyMinimumSetsPerWeek` (4/wk); list rows read
  "N sets this week". Intensity = min(1, sets / floor).
- FR-05: **Strength** — best Epley est. 1RM (`LiftMetrics.estimatedOneRepMaxKg`) among
  sets crediting each muscle as a PRIMARY mover over the last 28 days; list rows read
  "est. 1RM N kg" (display-unit aware). Intensity = best / max best.
- FR-06: Attribution chain, identical on both platforms — a performed, non-warmup set
  credits (a) its stored `primaryMuscle` at 1.0 and stored `secondaryMuscles` at 0.5 when
  the snapshot exists, else (b) `MuscleAttribution.muscles(for: exercise)` expanded
  through `MuscleGroup.liftMuscles`, each at 1.0 (the table's contract is "primary
  movers"). A set with neither counts as unattributed.
- FR-07: A coverage line reads "N of M sets attributed · K rated" — M = performed working
  sets in the window, N = those with any credit, K = those carrying an RPE.
- FR-08: The body figure is drawn from one normalised shape table (`LiftBodyMap`) shared
  Swift ⇄ Kotlin — ellipses per muscle region per side, plus non-muscle base shapes
  (head, hands, knees, shins, feet) that never tint.
- FR-09: Empty state when the window holds no performed sets: a caption inviting the user
  to log or import a lifting session.
- FR-10: The screen is clearly labelled estimated: name-inferred attribution is a guess at
  primary movers, and the caption says so.

## Non-functional requirements

- NFR-01: No stored-data changes — reads only; no migrations. `LiftMuscle` tokens
  unchanged.
- NFR-02: Per the parity contract, `MuscleWork` (attribution + rollup) and `LiftBodyMap`
  (shape table) ship as byte-identical Swift ⇄ Kotlin twins, pinned by tests.
- NFR-03: Nothing here feeds `workout.strain` / Effort; est. 1RM stays an estimate label.
- NFR-04: New user-facing strings carry de/es/fr/pt-PT translations (the audited set).

## Scope and out of scope

In scope: `Packages/WhoopStore` (shape table + window read), `Packages/StrandImport`
(`MuscleGroup.liftMuscles`, `MuscleWork`), `Strand/Screens/MusclesView.swift`,
`Strand/App/TabRoute.swift`, Health entry points (`StrandiOS/Neo/HealthPage.swift`,
`Strand/Screens/HealthView.swift`), `android/…/{data,ingest,analytics,ui}` twins +
`MusclesScreen.kt` + `AppRoot`/`HealthScreen` wiring.

Out of scope: per-muscle detail pages; assigning muscles to exercises from this screen;
a period picker (the window is fixed); ACWR/fatigue scores (the LiftMetrics header bans
them); macOS navigation entry (the view compiles for macOS but is only wired into iOS +
Android Health per request); Android native muscle assignment at log time (a separate
Forge gap — the attribution fallback covers it meanwhile).

## UI wireframe

```text
Muscles                                [Back]
[Balance | Fatigue | Strength]   [Front | Back]

        ( segmented body figure,        )
        ( muscles tinted by intensity   )

 42 of 58 sets attributed · 31 rated
 Glutes        14% of recent work
 Triceps        9% of recent work
 Upper back     8% of recent work
 …
```

## Existing reusable components

- `LiftMuscle` (19 stored tokens; `region`, `ordered`, credits) — WhoopStore + twin.
- `MuscleAttribution` / `MuscleGroup` (name→group rules) — StrandImport + twin.
- `LiftMetrics.{isPerformed, estimatedOneRepMaxKg, ReferenceDose}` — both platforms.
- `SegmentedPillControl`, `NeoSectionTitle`, `LiftPlates` idiom, `MovaCard`/`LazyScreenScaffold`.
- `LiftFormat.weight` (Swift) / `UnitFormatter.massFromKilograms` (Android).

## Affected source files

- `Packages/WhoopStore/Sources/WhoopStore/LiftBodyMap.swift` (new),
  `LiftLogStore.swift` (`liftWindowSets` read)
- `Packages/StrandImport/Sources/StrandImport/{MuscleGroups.swift,MuscleWork.swift}` (new)
- `Strand/Screens/MusclesView.swift` (new), `Strand/App/TabRoute.swift`,
  `Strand/Screens/HealthView.swift`, `StrandiOS/Neo/HealthPage.swift`,
  `Strand/Resources/Localizable.xcstrings`
- `android/app/src/main/java/com/mova/data/{LiftBodyMap.kt,MuscleMapStore.kt}` (new),
  `WhoopDatabase.kt`, `ingest/{MuscleGroups.kt,MuscleWork.kt}` (new),
  `ui/{MusclesScreen.kt,AppRoot.kt,HealthScreen.kt}`, `res/values*/strings.xml`

## Dependencies on other features

The lift tables ship empty on Android until the strength-plan logger lands muscle
assignment — the name-inference fallback is what makes the screen useful there today.
On iOS the liftExercise picker already classifies sets at log time.

## Cross-platform parity plan

- `MuscleWork` (credit chain + `summarize`) and `LiftBodyMap` (shape table) are the
  byte-identical twins. Oracle: compile the Swift twin standalone over a fixed input
  battery, paste stdout as the Kotlin expected literal; a mirror test on the Swift side
  stops drift in the other direction.
- `liftWindowSets` SQL is textually mirrored in `MuscleMapDao`.
- UI is feature-level parity (SwiftUI Canvas vs Compose Canvas), per contract.

## Measurable acceptance criteria

- AC-01: On both platforms the screen lists the same muscles with the same figures for a
  shared fixture of set rows (oracle-tested rollup).
- AC-02: `swift test` (WhoopStore + StrandImport) and `testFullDebugUnitTest` pass with
  the new tests.
- AC-03: Health tab on iOS opens the Muscles page; Health screen on Android opens its
  twin; both show the coverage line, the three segments, and the Front/Back toggle.
- AC-04: No Effort/strain writes; no new stored schema.

## Automated testing requirements

- `Packages/StrandImport`: `MuscleWorkTests.swift` — credit chain + rollup.
- `Packages/WhoopStore`: shape-table sanity + `liftWindowSets` decode test.
- `android/app/src/test/java/com/mova/ingest/MuscleWorkTest.kt` — oracle-pinned twin.
- `android/app/src/test/java/com/mova/data/LiftBodyMapTest.kt` — shape-table twin count/
  membership parity.

## Manual validation requirements

- iOS simulator build (`xcodebuild -scheme MOVAiOS`) and a run through Health → Muscles
  with seeded set rows; Android emulator or `compileFullDebugKotlin` + unit tests.
- No BLE surface touched — no strap validation required.

## Definition of Done

- Implemented on both platforms, twins pinned by tests, package + Android unit suites
  green, i18n audit clean for the audited languages, PROGRESS.md updated, spec moved to
  IN REVIEW.
