# 043 — Universal one-line Log sheet

> **Status:** IMPLEMENTING
> **Branch:** `devin/forge-unplanned-batch` · **Depends on:** none · **Roadmap:** [`docs/FORGE_PORT_ROADMAP.md`](../docs/FORGE_PORT_ROADMAP.md) (unplanned-features batch)

## Objective

"One line logs anything." A single text field — reachable from every Log surface — parses a
plain-English line and writes the right record to the right store: a weigh-in, a food entry,
a caffeine dose, or a journal note. The parser is a pure, deterministic twin
(`StrandAnalytics` + `com.mova.analytics`) so both platforms interpret the same line into the
same record, byte-identically. The sheet then routes the parsed intent through the existing
write paths — no new tables, no new stores.

## User stories

- As a user, I type `75.2 kg` and get a weigh-in for today — no form, no field-hunting.
- As a user, I type `coffee 80mg` or just `espresso` and get a caffeine log entry.
- As a user, I type `pasta 650 kcal` (optionally `lunch pasta 650`) and get a food entry.
- As a user, I type anything else and it lands as a journal note, not an error.
- As a user, I can confirm *what the line became* before it's written — the sheet shows the
  parsed interpretation, and I can send it back to text.

## Functional requirements

- FR-01: `QuickLogParser.parse(line:)` → a sealed/typed intent: `.weight(kg:)`,
  `.food(name:kcal:meal:)`, `.caffeine(mg:?)`, `.note(text:)`. Pure, no I/O.
- FR-02: Grammar (evaluated in this order, first match wins):
  - Weight: optional `weight`/`weigh`/`kg` keyword or bare `NN(.N) kg|lb` → `.weight`; lb
    converts via the shared constant.
  - Caffeine: a caffeine keyword (`coffee`, `espresso`, `tea`, `caffeine`, `energy drink`,
    `pre-workout`, `cola`) with optional `NN mg` → `.caffeine(mg)`, mg nil when unstated.
  - Food: `NN kcal` present → `.food(name: kcal:)`, name = the line minus the kcal token and
    minus an optional leading meal word (`breakfast|lunch|dinner|snack` → `meal`).
  - Fallback: the trimmed line → `.note`.
  - A line that trims to empty parses to `.invalid` (the sheet disables Log).
- FR-03: The sheet shows the parsed interpretation live (e.g. "Weigh-in · 75.2 kg · today")
  and writes on explicit confirm — never writes on typing.
- FR-04: Write targets are the EXISTING stores: `body_weight_entry` (day = logical day),
  `food_entry` (logical day + meal column), the caffeine log (existing UserDefaults lane on
  both platforms), `journal` note. Dedup/keys unchanged — the stores' own rules apply.
- FR-05: Optional `@HH:MM` suffix sets the timestamp within today (food/caffeine only;
  weight is a day-level record; a note keeps its line). Omitted → now.

## Non-functional requirements

- NFR-01: Parser is pure, allocation-light (single pass, no regex engine — plain scanning so
  the twins cannot disagree on regex semantics).
- NFR-02: No new table / migration / sync stream / backup key — the feature rides existing
  stores, all of which already sync and back up.

## Scope and out of scope

In scope: parser twins + tests, a `LogSheet`/`QuickLogSheet` UI mounted where logging already
happens (More/Log entry point on iPhone classic + Neo, macOS sidebar, Android Log sheet) and
the four write-path adapters. Out of scope: NLP/ML parsing, units beyond kg/lb/mg/kcal, water
logging (hydration store is Apple-only today — follow-on), medication logging (spec 044's
lane), editing existing entries from the sheet.

## UI wireframe

```text
┌ Quick log ────────────────────────────────┐
│  [ pasta 650 kcal                       ] │
│   ↳ Food · 650 kcal · lunch? · today 16:02│
│            [ Log ]      [ Clear ]         │
└───────────────────────────────────────────┘
```

## Existing reusable components

- Write paths: `BodyWeightStore`/`BodyWeightDao` (031), `FoodStore`/`FoodDao` (032),
  `CaffeineLog`/`CaffeineLog.kt` + `CaffeineDecay`, `journal` row writers.
- `LogicalDay`/`LogicalDay.kt` day bucketing (032/033 landed it on both platforms).
- Sheet idioms: `WeightLogSheet`, `FoodLogSheet`, `JournalLog.kt` for host mounting.

## Affected source files

- `Packages/StrandAnalytics/Sources/StrandAnalytics/QuickLogParser.swift` (new)
- `Packages/StrandAnalytics/Tests/StrandAnalyticsTests/QuickLogParserTests.swift` (new)
- `android/app/src/main/java/com/mova/analytics/QuickLogParser.kt` (new)
- `android/app/src/test/java/com/mova/analytics/QuickLogParserTest.kt` (new)
- `Strand/Screens/QuickLogSheet.swift` (new) + mounts in `StrandiOS`/classic/Neo/macOS
- `android/app/src/main/java/com/mova/ui/QuickLogSheet.kt` (new) + mount in the Log UI
- i18n: sheet strings through `.xcstrings` + `values*/strings.xml`

## Cross-platform parity plan

Oracle: `Tools/QuickLogOracle` — the Swift parser standalone over a ~40-line corpus
(each grammar branch, edge cases: empty, "0 kg", "kg", "kcal", "@25:99", Unicode food names,
lb/mg case variants, meal-word-only lines) printing the intent tag + normalized payload per
line. Stdout verbatim into `QuickLogParserTest.kt`; mirror literals in the Swift test.

## Measurable acceptance criteria

- AC-01: Every corpus line produces the identical intent on both platforms (oracle-pinned).
- AC-02: Confirm writes exactly one record to the intended store; the write lands under the
  existing dedup keys and syncs like any manually-entered record.
- AC-03: An empty/whitespace line cannot be logged (`.invalid`); every other line writes
  something — never a dead-end error.
- AC-04: Typing without confirming writes nothing (no side effects on input).

## Automated testing requirements

- `swift test` StrandAnalytics (`QuickLogParserTests`), `testFullDebugUnitTest`
  (`QuickLogParserTest`), `StrandTests` for the write-path adapter if reachable headless.

## Manual validation requirements

Sheet open → type → interpret → confirm → record visible in the target surface, on the
shells it mounts — recorded per shell in PROGRESS.md (device/simulator).

## Definition of Done

Parser twins + oracle green; sheet mounted on the agreed shells; write adapters reuse
existing stores; i18n gate green; PROGRESS.md updated.
