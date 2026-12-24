# Feature 003 Android metric coverage

Source audit on `main` at `22cdbea7`, after Feature 002 merged in PR #5. Paths below
refer to `android/app/src/main/java/com/mova/`. This supplements the
[metric catalog](METRIC_CATALOG.md) and tracks evidence for FR-003 and decision U-08.

## Surface inventory and existing entry points

| Surface | Statistics and existing interactions | Binding owner |
|---|---|---|
| Today scores and readiness | Charge/Recovery, Effort/Strain, Rest, readiness/synthesis and contributors. Score info, scoring guide, Charge breakdown and detail routes provide partial explanation. | `ui/TodayScreen.kt`, `TodayScoring.kt`, `TodayProvenance.kt`, `ReadinessEngine`. Resolve the displayed value and carried/selected day first. |
| Today Key Metrics and dashboard | HRV, resting HR, respiration, SpO₂, skin temperature, Sleep, Stress, Steps, 30-day steps average, active energy, VO₂ max, Fitness Age, Vitality, hydration total/target and optional weight. Rows open a detail or dedicated route. Steps may open calibration. Coupled and Coach launcher rows contain no statistic. | `MetricGrid`, `dashboardCardValue`, `dashboardCardMetricKey`, `TodayMetricsLogic`. Audit every configured variant against `KeyMetric` and `DashboardCard`. |
| Today hosted cards | Daytime stress, HRV/resting HR/Effort trends, asleep duration, stages and stages vs typical, night detail, debt, hours vs needed and consistency. Sleep Marks are logging controls. | `HostedCardsSection` and `HostedCard`, with reused Stress, Sleep and Trends components. Bind in the shared cards so hosting and native entry agree. |
| Today activity | HR chart, windowed HR summaries, workout markers, recent workouts and current session. Existing chart controls and workout navigation expose detail. | `HeartRateTrendCard`, HR buckets, `lastWorkoutsFeed`, `WorkoutRow`, active workout state. |
| Health | Feature 002’s Health tab is a navigation hub. Health Monitor shows Fitness Age, VO₂ max, Vitality and HRV/resting HR/sleep/respiratory contributors. Vital Signs and per-vital routes show HR, zone, % of max, configured max HR, nightly vitals and their histories. Existing accuracy/readiness and per-reading provenance copy help explain some values. | `HealthNavigationScreen`, `HealthScreen`, `VitalSignsScreen`, `VitalDetailScreen`, `buildVitalDetail`, `buildSeriesVitalDetail`, `VitalReading`. Bind the same row as the value, including variant-specific temperature and steps. |
| Health direct destinations | Sleep, Stress and gated Hydration. Sleep includes score, sleep and in-bed times, naps, stage composition, efficiency, need/debt/consistency, hours vs needed and night detail. Stress includes daily score/markers, trend and daytime stress curve/time in band. It already has methodology copy. Hydration includes logged intake, goal/progress and history. Health Monitor links onward to legacy records screens. | `SleepScreen` and existing night/series models; `StressModel` and `DaytimeStress`; `HydrationScreen` and logged amounts/profile goal. Wire visible child headers as well as each headline. |
| Trends | Weekly Charge/Effort/Rest, Charge chart/calendar, HRV/resting HR/Effort Daily Signals, and chronic/acute load and balance. Existing controls change week/range. Counts, means, extrema and deltas share the chart explanation when it describes the displayed aggregation. Report export is an action. | `TrendsScreen`, `WeeklyDigestNav`, `TrainingLoadCard`, `TrendHostCard`. Use the actual effective window after sparse-history widening. The weekly digest has a separate Mon–Sun selection. |
| Explore | Fixed picker covers Charge, Effort, HRV, resting HR, sleep duration and efficiency, SpO₂ and respiration. Known discovered series add daily average/max HR, calorie intake, protein, carbs, fat and mood. Explore already has some descriptions and range/stat summaries. | `TrendsExploreScreen` uses its fixed specs, known descriptors, daily rows and discovered series keys. Its chart projection keeps day/value. Preserve known source at the binding boundary and state when point attribution is unavailable. |
| Workout and Goals reuse | Workout detail modal/source badges expose session context. Representative bindings cover duration, HR/zones, Effort, kcal and distance. Goals can use the same action for each target's metric and progress when Feature 008 lands. | `WorkoutsScreen`, `WorkoutRow`, `workoutSourceLabel`, active-session state. Row source alone cannot establish the method behind each field. Goal context comes from the future goal owner. |

## Verified content and gaps

Proposed keys below identify concepts. Absolute/deviation, alternate units and provider-specific
methods can use variants. Give independently meaningful statistics independent keys.

| Proposed keys | Verified method, unit and time basis | Direction, reference and known limits |
|---|---|---|
| `recovery`, `readiness` | Charge is 0–100. Local `RecoveryScorer` uses baseline-normalized HRV as the main driver, plus available usable inputs. `TodayScoring` handles scored, calibration, carried and needs-tracked-night states. `ReadinessEngine` owns the categorical interpretation. | Higher Charge indicates greater readiness within its model. Show actual scored date and supported personal context. Input providers and the score producer are distinct. Imported score formulas are undocumented. |
| `effort`, `session_effort`, `acute_load`, `chronic_load`, `training_balance` | Effort stores 0–100 and can display on a 0–21 axis through `UnitFormatter`. Local day Effort comes from `AnalyticsEngine`/`StrainScorer`. `TrainingLoadEngine` uses exponential weighting of daily Effort with 7-day acute and 42-day chronic time constants. Balance is chronic minus acute load in input units. | Higher Effort means more modeled effort. Favorability depends on training and recovery. Training-load history can be unavailable/building. Imported scoring formulas are undocumented. |
| `rest_score`, `sleep_duration`, `sleep_efficiency`, `sleep_stage`, `sleep_need`, `sleep_debt`, `sleep_consistency` | Rest is resolved `sleep_performance` on 0–100. Sleep duration stores minutes and can display hours or formatted duration. Efficiency and stage shares are percentages. Stage durations, need and debt are time measures. `SleepStager`/`SleepStagerV2` infer local stages and the import path retains supplied sessions. | Differentiate sleep duration, time in bed, efficiency and the composite. Use owner-supplied need or typical context when retained. No universal stage target. Exact imported score/staging methods are undocumented. |
| `hrv`, `resting_hr`, `respiratory_rate` | ms, beats/min and breaths/min. Local nightly R‑R analysis uses RMSSD over five-minute windows, with selectable sleep-window methods. `AppleHealthImporter` writes daily mean SDNN into both `avgHrv` and `avgSdnn`, and averages imported resting HR and respiration. `IntelligenceEngine` can carry device-reported respiration or a local RSA estimate. | Interpret HRV and resting HR against comparable personal observations. The `vitalBaseline` reference is an exponentially weighted fold on trusted HRV/resting-HR history (at least 14 valid nights, subject to freshness). Respiratory rate is contextual and its Today fallback is staleness-bounded. Other providers’ methods or exact sample times may be unavailable. |
| `spo2`, `skin_temperature` | SpO₂ is a percentage. Apple imports daily mean after conversion to percent. The gated `spo2_candidate` fallback is an unverified estimate. `SkinTempDisplay` renders a nightly absolute °C/°F reading or deviation in Δ units, using the corresponding reading. | Both are context-dependent. Preserve the candidate qualifier for the actual point. Explain temperature against its own baseline when a deviation is reported. Where the source baseline value/window is missing, state that explicitly. |
| `heart_rate`, `heart_rate_zone`, `percent_max_hr`, `max_hr` | Live HR uses existing live state, in bpm. Charts can show buckets or imported daily average/max in bpm. Percentage and zones use the existing HR max and zone logic. | Higher bpm means a faster rate. Interpret in context of rest/activity and the HR max source. Distinguish a live reading, configured maximum and summary maximum. Never infer “live” from a cached sample. |
| `steps`, `steps_average_30`, `active_energy`, `body_weight`, `hydration` | Counts, kcal, existing weight display units and volume. Today uses recorded or imported steps before `StepsEstimateEngine` fallback. The separate steps average labels 30 days. Hydration is the day’s logged intake against profile-derived target, displayed in L on Today. | Context or configured target. Preserve estimates, calibration and permission state. Zero logged hydration is valid. Unknown external counting/energy methods remain undocumented. |
| `stress`, `vo2_max`, `fitness_age`, `vitality` | The stress estimate uses a personal 30-day RHR/HRV baseline in the existing Today/Stress path, with separate daytime stress projection. VO₂ max is mL/kg/min and keeps the estimator identity. Fitness Age is a bounded comparison in years. Vitality is a 0–100 wellness estimate read by Health with aligned contributor summaries. | Label estimates and readiness, keep Fitness Age bounds and estimator changes. Higher Vitality describes the model scale. Do not present an estimated age as actual age or a population comparison as a personal baseline. |
| `energy_intake`, `protein`, `carbohydrate`, `fat`, `mood` | Explore’s dedicated imported nutrition series use kcal or grams, and the mood check-in uses /5. Preserve source ID with key. | Use context and check-in meaning, with no universal target. Unknown provider derivation remains undocumented. |
| `session_duration`, `session_distance`, `session_active_energy`, `session_hr`, `session_count` | Bind session/time span and existing formatted units (duration, distance, kcal, bpm, count). Track optional field evidence where exposed. A goal provides an explicit period. | Context or configured goal. Route, recording and per-field provenance can differ. External derivation may be undocumented. |

Use the production metric definitions and render branches to verify registry completeness,
including hidden/hosted variants. For dynamic series, prefer verified descriptors keyed by
series/source. An opaque key can fall back to available name, unit, date and source with explicit
unknown meaning, method, direction and baseline. This fallback does not satisfy coverage for
a known descriptor. Device battery, synchronization, reporting actions and diagnostic readouts
are operational or technical surfaces outside this health-statistic binding pass.

### Representative source traces

- **Measured heart rate.** `ble/WhoopBleClient.kt` publishes `LiveState.liveHr`.
  `HeartRateSection` consumes the live state and smoothed bpm through `displayHr`
  and separately checks `hrIsDerived`. Qualify the reading as strap-reported or
  locally derived using that evidence. The strap's own signal-processing method
  is undocumented. The live chart banks the displayed value at 1 Hz with a
  180-sample cap while started. Cached chart data does not establish a live source.
- **Imported HRV.** `ingest/AppleHealthImporter.kt` accumulates
  `HeartRateVariabilitySDNN` into a daily mean and writes it to the common HRV field.
  Bind the importer method only when the represented reading is attributable to it.
  Other import sources and the band that populated Apple Health may be unknown.
- **Calculated Charge.** `analytics/AnalyticsEngine.kt` calls `RecoveryScorer`
  with personal baseline-normalized inputs. Optional contributors are included
  when eligible. Today can carry the last scored day. Keep its score date and
  distinguish the local producer from the score input provider.
- **Estimated respiration.** `AnalyticsEngine` prefers a usable device-reported
  nightly value and otherwise takes the median of finite in-bed session estimates
  from R‑R respiratory sinus arrhythmia. When the represented record preserves only
  a rate and a coarse source label, label the finer-grained method unavailable.
- **Calculated resting HR.** `AnalyticsEngine` chooses the longest eligible
  physiology session. A supplied resting HR on that session wins. The local
  path uses its gated lowest five-minute bin. The duration of the chosen session
  and any imported resting-HR method are separate context.
- **Temperature context.** The same analytics engine computes a wear-gated in-bed
  mean for local absolute temperature and computes a deviation when a usable
  personal temperature baseline exists. The day's stored absolute and deviation
  can therefore have different availability.
