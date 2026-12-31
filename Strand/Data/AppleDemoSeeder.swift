#if DEBUG
import Foundation
import WhoopStore
import WhoopProtocol
import StrandAnalytics

// MARK: - DEBUG-only demo seed (Apple parity with Android's DemoSeeder)
// Seeds a comprehensive, self-contained synthetic dataset so a DEBUG build can walk every screen —
// Today, Sleep, Trends, Workouts, Health, Stress, Insights, Explore — with no strap and no import.
// This is the Apple twin of `android/.../data/DemoSeeder.kt` (same RNG seed, same physiology, same
// 120-day window) and exists so we can render iOS + macOS for verification and marketing screenshots.
//
// Gating: the whole file is `#if DEBUG`, so it is stripped from every Release build (the shipped
// app). At runtime it only seeds when launched with `--demo-seed` AND the store has no daily rows,
// so it runs at most once and never clobbers real data. Everything here is SYNTHETIC and
// DETERMINISTIC (fixed seed) — nothing is real biometric data. Values are physiologically plausible
// and internally correlated (recovery ↔ HRV ↔ resting-HR ↔ sleep; strain ↔ workouts; a slow fitness
// drift) so the charts, trends and insights all read like a real account.
enum AppleDemoSeeder {

    static let whoop = "my-whoop"
    static let apple = "apple-health"
    private static let DAYS = 120
    /// Effort rescale factor: the old 0–21 strain scale → the new 0–100 Effort scale.
    private static let STRAIN_SCALE = 100.0 / 21.0

    private static let SPORTS = [
        "Running", "Cycling", "Strength", "HIIT", "Swimming", "Yoga", "Walking", "Rowing",
    ]
    private static let DISTANCE_SPORTS: Set<String> = ["Running", "Cycling", "Walking", "Swimming", "Rowing"]

    /// True when the process was launched asking for either demo seed (Xcode scheme arg or `simctl
    /// launch … --demo-seed` / `--demo-import-only`).
    static var requested: Bool {
        CommandLine.arguments.contains("--demo-seed") || CommandLine.arguments.contains("--demo-import-only")
    }

    /// DEBUG/demo-only variant: seed Apple-Health-shaped INPUT rows without WHOOP's own scores, so
    /// the simulator exercises MOVA's no-strap scoring path instead of merely displaying seeded scores.
    static var importOnlyRequested: Bool { CommandLine.arguments.contains("--demo-import-only") }

    /// DEBUG/demo-only: with `--demo-guidance` (pair with `--demo-seed`), stamp the daily-guidance
    /// opt-in before the evidence snapshot is written so the spec-030 delivery path can run on the
    /// seeded nights — authorization permitting (it is the one thing a launch flag cannot grant).
    static var guidanceRequested: Bool { CommandLine.arguments.contains("--demo-guidance") }

    /// Seed only if requested AND the store is empty. Safe to call on every launch.
    static func seedIfRequested(into store: WhoopStore) async {
        guard requested else { return }
        seedDemoDeviceIfNeeded(into: store)
        let existing = (try? await store.dailyMetrics(deviceId: whoop, from: "0000-00-00", to: "9999-99-99")) ?? []
        let existingApple = (try? await store.dailyMetrics(deviceId: apple, from: "0000-00-00", to: "9999-99-99")) ?? []
        guard existing.isEmpty && existingApple.isEmpty else { return }
        do { try await seed(into: store) }
        catch { NSLog("AppleDemoSeeder: seed failed — \(error)") }
    }

    /// DEBUG/demo-only: so the Devices screen renders with content under `--demo-seed`, pair a second
    /// (non-WHOOP) strap alongside the seeded WHOOP. If the registry only holds the WHOOP, add a
    /// `.paired` "Polar H10" — the screenshot then shows the WHOOP (Active) plus a paired strap. Status
    /// `.paired` (not `.active`) keeps the WHOOP active, so the SourceCoordinator stays dormant and the
    /// existing WHOOP path is untouched. No-op once a second device already exists.
    private static func seedDemoDeviceIfNeeded(into store: WhoopStore) {
        guard !importOnlyRequested else { return }
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        guard let devices = try? registry.all() else { return }
        guard devices.allSatisfy({ $0.id == whoop }) else { return }  // only the seeded WHOOP present
        let now = Int(Date().timeIntervalSince1970)
        let polar = PairedDevice(
            id: "polar-h10-demo", brand: "Polar", model: "H10", nickname: nil,
            sourceKind: .liveBLE, capabilities: [.hr, .hrv], status: .paired,
            addedAt: now - 86_400, lastSeenAt: now - 3_600)
        try? registry.add(polar)
    }

    private static func seed(into store: WhoopStore) async throws {
        let importOnly = importOnlyRequested
        var rng = SplitMix64(seed: 0xC0FFEE)
        let cal = Calendar.current
        let zone = TimeZone.current
        let startDay = cal.date(byAdding: .day, value: -(DAYS - 1), to: cal.startOfDay(for: Date()))!

        try? await store.upsertDevice(id: importOnly ? apple : whoop, mac: nil,
                                      name: importOnly ? "Apple Watch (demo)" : "WHOOP (demo)")
        if importOnly {
            // The real Apple-Health lane is registered before its raw stream can own a day; mirror
            // that load-bearing shape here. Kept paired rather than active so the demo does not fake a
            // live Bluetooth link.
            let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
            if (try? registry.all().contains(where: { $0.id == apple })) != true {
                let now = Int(Date().timeIntervalSince1970)
                try? registry.add(PairedDevice(id: apple, brand: "Apple", model: "Apple Watch",
                                               sourceKind: .fileImport, capabilities: [.hr, .hrv, .sleep, .steps],
                                               status: .paired, addedAt: now, lastSeenAt: now))
            }
        }

        var daily: [DailyMetric] = []
        var sleeps: [CachedSleepSession] = []
        var series: [MetricPoint] = []
        var appleRows: [AppleDaily] = []
        var workouts: [WorkoutRow] = []
        var journal: [JournalEntry] = []
        var hrSamples: [HRSample] = []
        var guidanceNights: [DailyRecommendations.Night] = []

        var weight = 79.5
        var fitness = 0.0  // slow upward drift: HRV rises, resting-HR falls, VO2max climbs

        let isoFmt = DateFormatter()
        isoFmt.locale = Locale(identifier: "en_US_POSIX")
        isoFmt.timeZone = zone
        isoFmt.dateFormat = "yyyy-MM-dd"

        for i in 0..<DAYS {
            let date = cal.date(byAdding: .day, value: i, to: startDay)!
            let day = isoFmt.string(from: date)
            let weekday = cal.component(.weekday, from: date)  // 1=Sun … 7=Sat
            let weekend = (weekday == 1 || weekday == 7)
            fitness += 0.012

            // --- training load for the day ---
            let trains = weekend ? rng.nextDouble() < 0.40 : rng.nextDouble() < 0.62
            let nWorkouts = !trains ? 0 : (rng.nextDouble() < 0.22 ? 2 : 1)

            // --- sleep architecture ---
            // The last night is deliberately short: it is the evidence that resolves spec 029's
            // daily-guidance card to `.sleepOpportunity` on launch, deterministically.
            let totalSleep = i == DAYS - 1 ? 300.0 : gauss(&rng, 430.0, 35.0).clamped(300.0, 540.0)
            let efficiency = gauss(&rng, 89.0, 4.0).clamped(72.0, 98.0)
            let deep = (totalSleep * gauss(&rng, 0.20, 0.03)).clamped(35.0, 130.0)
            let rem = (totalSleep * gauss(&rng, 0.23, 0.03)).clamped(45.0, 150.0)
            let light = (totalSleep - deep - rem).atLeast(60.0)
            let disturbances = Int(gauss(&rng, 6.0, 3.0).clamped(0.0, 18.0))

            // --- autonomic markers ---
            let hrv = (gauss(&rng, 78.0 + fitness * 1.5, 12.0) + (weekend ? 6 : 0) - Double(nWorkouts) * 4)
                .clamped(28.0, 150.0)
            let rhr = Int((gauss(&rng, 56.0 - fitness * 0.4, 3.0) + Double(nWorkouts) * 1.2).clamped(42.0, 70.0))
            let spo2 = gauss(&rng, 96.5, 0.8).clamped(93.0, 100.0)
            let skinTempDev = gauss(&rng, 0.0, 0.25).clamped(-1.2, 1.4)
            let resp = gauss(&rng, 14.6, 0.9).clamped(11.0, 19.0)

            // --- recovery: a function of HRV, sleep quality and resting-HR ---
            let recovery = (
                40 + (hrv - 70) * 0.55 + (efficiency - 85) * 0.6 + (totalSleep - 420) * 0.03 -
                    (Double(rhr) - 55) * 1.4 - Double(disturbances) * 0.8 + gauss(&rng, 0.0, 5.0)
            ).clamped(8.0, 99.0)

            // --- strain (Effort): workout-driven, rescaled 0–21 → 0–100 ---
            let strain = (
                (nWorkouts == 0 ? gauss(&rng, 7.5, 1.8)
                 : gauss(&rng, 13.5, 2.4) + Double(nWorkouts - 1) * 2.5) * STRAIN_SCALE
            ).clamped(3.0 * STRAIN_SCALE, 100.0)

            daily.append(DailyMetric(
                day: day, totalSleepMin: round1(totalSleep), efficiency: round1(efficiency) / 100,
                deepMin: round1(deep), remMin: round1(rem), lightMin: round1(light),
                disturbances: disturbances, restingHr: rhr, avgHrv: round1(hrv),
                recovery: importOnly ? nil : round1(recovery), strain: importOnly ? nil : round1(strain),
                exerciseCount: nWorkouts,
                spo2Pct: round1(spo2), skinTempDevC: round2(skinTempDev), respRateBpm: round1(resp)))

            // --- sleep session: previous night ~23:10 → wake, with a REAL stage timeline so the
            //     hypnogram renders the computed segment path (not just the proportional bar). ---
            let onsetBase = cal.date(byAdding: .day, value: -1, to: date)!
            let onsetDay = cal.startOfDay(for: onsetBase)
            let onset = Int(onsetDay.timeIntervalSince1970) + 23 * 3600 + 10 * 60 + rng.nextInt(-1800, 1800)
            let inBedSec = Int((totalSleep + totalSleep * (100 - efficiency) / 100) * 60)
            sleeps.append(CachedSleepSession(
                startTs: onset, endTs: onset + inBedSec,
                efficiency: round1(efficiency) / 100, restingHr: rhr, avgHrv: round1(hrv),
                stagesJSON: segmentsJSON(onset: onset, deep: deep, rem: rem, light: light,
                                         awakeMin: Double(disturbances) * 1.6)))

            // --- long-format extras (body composition) under my-whoop ---
            weight += gauss(&rng, -0.02, 0.18)
            series.append(MetricPoint(day: day, key: "weightKg", value: round2(weight)))
            series.append(MetricPoint(day: day, key: "bodyFatPct",
                value: round1((18.0 - fitness * 0.2 + gauss(&rng, 0.0, 0.4)).clamped(10.0, 24.0))))
            // Export-verbatim sleep figures (same metricSeries keys the importers write), so the demo
            // Sleep tiles exercise the prefer-imported path.
            let demoNeedMin = i == DAYS - 1 ? 540.0
                : (totalSleep + gauss(&rng, 25.0, 20.0)).clamped(420.0, 560.0)
            if !importOnly {
                series.append(MetricPoint(day: day, key: "sleep_performance",
                    value: round1(min(totalSleep / demoNeedMin * 100.0, 100.0))))
                series.append(MetricPoint(day: day, key: "sleep_consistency",
                    value: round1(gauss(&rng, 80.0, 8.0).clamped(40.0, 100.0))))
                series.append(MetricPoint(day: day, key: "sleep_need_min", value: round1(demoNeedMin)))
                series.append(MetricPoint(day: day, key: "sleep_debt_min",
                    value: round1((demoNeedMin - totalSleep).atLeast(0.0))))
            }

            // The spec-029 evidence a WHOOP CSV import would leave behind for this night —
            // kept in lockstep with the stored session so `intactGuidanceNights` re-verifies it.
            guidanceNights.append(DailyRecommendations.Night(
                sourceId: whoop, wakeDay: day, startedAt: onset, endedAt: onset + inBedSec,
                asleepMinutes: totalSleep, needMinutes: demoNeedMin,
                hrv: round1(hrv), restingHr: rhr))

            // --- Apple Health daily aggregate ---
            let steps = Int(gauss(&rng, 8500.0, 2600.0).clamped(1200.0, 19000.0))
            appleRows.append(AppleDaily(
                day: day, steps: steps,
                activeKcal: round1((Double(steps) * 0.045 + Double(nWorkouts) * 220).clamped(120.0, 1400.0)),
                basalKcal: round1(gauss(&rng, 1650.0, 40.0)),
                vo2max: round1((46 + fitness * 0.3 + gauss(&rng, 0.0, 0.5)).clamped(38.0, 56.0)),
                avgHr: Int(gauss(&rng, 72.0, 5.0)), maxHr: Int(gauss(&rng, 150.0, 12.0)),
                walkingHr: Int(gauss(&rng, 108.0, 6.0)), weightKg: round2(weight)))

            if importOnly {
                // A sparse-but-sustained measured stream: one reading per minute through a 90-minute
                // training/commute block. This crosses StrainScorer's honest sparse gate without
                // pretending Apple Health supplied second-by-second strap data.
                let dayStart = cal.startOfDay(for: date)
                let blockStart = Int(dayStart.timeIntervalSince1970) + 17 * 3600
                for minute in 0..<90 {
                    let base = trains ? 134.0 : 104.0
                    let bpm = Int((base + gauss(&rng, 0.0, 7.0)).clamped(82.0, 164.0))
                    hrSamples.append(HRSample(ts: blockStart + minute * 60, bpm: bpm))
                }
            }

            // --- workouts on training days ---
            for k in 0..<nWorkouts {
                let sport = SPORTS[rng.nextInt(0, SPORTS.count)]
                let durSec = gauss(&rng, 48.0, 16.0).clamped(18.0, 110.0) * 60
                let hour = weekend ? 9 : 18
                let dayStart = cal.startOfDay(for: date)
                let start = Int(dayStart.timeIntervalSince1970) + hour * 3600 + rng.nextInt(0, 50) * 60 + k * 3600
                let avg = Int(gauss(&rng, 138.0, 12.0))
                let src = importOnly ? apple : (rng.nextDouble() < 0.7 ? whoop : apple)
                let zonesJSON: String? = src == whoop ? {
                    let z = [gauss(&rng, 15.0, 5.0), gauss(&rng, 30.0, 8.0), gauss(&rng, 28.0, 8.0),
                             gauss(&rng, 15.0, 6.0), gauss(&rng, 6.0, 3.0)].map { $0.clamped(0.0, 100.0) }
                    return "{\"zone1\":\(round1(z[0])),\"zone2\":\(round1(z[1])),\"zone3\":\(round1(z[2])),\"zone4\":\(round1(z[3])),\"zone5\":\(round1(z[4]))}"
                }() : nil
                workouts.append(WorkoutRow(
                    startTs: start, endTs: start + Int(durSec), sport: sport, source: src,
                    durationS: round1(durSec),
                    energyKcal: round1((durSec / 60) * gauss(&rng, 9.0, 2.0)),
                    avgHr: avg, maxHr: avg + Int(gauss(&rng, 22.0, 6.0)),
                    strain: round1((strain * gauss(&rng, 0.6, 0.1)).clamped(4.0 * STRAIN_SCALE, 100.0)),
                    distanceM: DISTANCE_SPORTS.contains(sport) ? round1(gauss(&rng, 6500.0, 2500.0).atLeast(500.0)) : nil,
                    zonesJSON: zonesJSON, notes: nil, steps: nil))
            }

            // --- journal answers for the recent 40 days (real catalog strings → Insights light up) ---
            if i >= DAYS - 40 {
                journal.append(JournalEntry(day: day, question: "Did you drink any alcohol?", answeredYes: rng.nextDouble() < 0.18, notes: nil))
                journal.append(JournalEntry(day: day, question: "Did you have caffeine late in the day?", answeredYes: rng.nextDouble() < 0.30, notes: nil))
                journal.append(JournalEntry(day: day, question: "Did you feel stressed?", answeredYes: rng.nextDouble() < 0.28, notes: nil))
            }
        }

        // --- weekly Fitness Age + VO2max estimate (the engine stamps these on each week's
        //     Saturday; mirror that here so the Fitness Age screen renders under --demo-seed).
        //     Trends from ~42 → ~36 (younger) as the demo "fitness" drift climbs; vo2max ~44 → ~50.
        var fitnessAge = 42.0
        var vo2 = 44.0
        var vitality = 55.0      // weekly Vitality (0–100) trending up as the demo habits improve
        var bodyAgeDemo = 40.0   // Body Age (years) trending down (younger)
        for i in 0..<DAYS {
            let date = cal.date(byAdding: .day, value: i, to: startDay)!
            guard cal.component(.weekday, from: date) == 7 else { continue }  // 7 = Saturday
            let day = isoFmt.string(from: date)
            series.append(MetricPoint(day: day, key: "fitness_age",
                value: round1((fitnessAge + gauss(&rng, 0.0, 0.3)).clamped(34.0, 44.0))))
            series.append(MetricPoint(day: day, key: "vo2max_est",
                value: round1((vo2 + gauss(&rng, 0.0, 0.4)).clamped(42.0, 52.0))))
            series.append(MetricPoint(day: day, key: "vitality",
                value: round1((vitality + gauss(&rng, 0.0, 1.0)).clamped(40.0, 80.0))))
            series.append(MetricPoint(day: day, key: "body_age",
                value: round1((bodyAgeDemo + gauss(&rng, 0.0, 0.3)).clamped(30.0, 45.0))))
            fitnessAge -= 0.75  // ~6 yr younger across the 8 seeded Saturdays
            vo2 += 0.75
            vitality += 2.0
            bodyAgeDemo -= 0.6
        }

        let scoreInputSource = importOnly ? apple : whoop
        _ = try await store.upsertDailyMetrics(daily, deviceId: scoreInputSource)
        _ = try await store.upsertSleepSessions(sleeps, deviceId: scoreInputSource)
        _ = try await store.upsertMetricSeries(series, deviceId: scoreInputSource)
        _ = try await store.upsertAppleDaily(appleRows, deviceId: apple)
        if !hrSamples.isEmpty { _ = try store.insertHrSamples(hrSamples, deviceId: apple) }
        if !workouts.isEmpty { _ = try await store.upsertWorkouts(workouts, deviceId: scoreInputSource) }
        if !journal.isEmpty { _ = try await store.upsertJournal(journal, deviceId: scoreInputSource) }
        try await seedSpecSurfaces(into: store, cal: cal, zone: zone, isoFmt: isoFmt,
                                   latestWeightKg: weight, guidanceNights: guidanceNights,
                                   importOnly: importOnly)
        NSLog("AppleDemoSeeder: seeded \(daily.count) days, \(workouts.count) workouts" +
              "\(importOnly ? " in import-only mode" : "").")
    }

    // MARK: - spec-surface rows (027–034)

    /// Wearer-data rows the Forge specs need for a no-strap walkthrough: a tracked workout goal,
    /// scheduled lift sessions, food entries, a running fast, lift sessions + sets for the muscle
    /// map and a MOVA weigh-in — plus the guidance-evidence document a WHOOP CSV import would have
    /// left behind (nights intact-check against the sessions seeded above). All the real tables,
    /// under the same constant device-ids the surfaces write to.
    private static func seedSpecSurfaces(into store: WhoopStore, cal: Calendar, zone: TimeZone,
                                         isoFmt: DateFormatter, latestWeightKg: Double,
                                         guidanceNights: [DailyRecommendations.Night],
                                         importOnly: Bool) async throws {
        let now = Int(Date().timeIntervalSince1970)
        let zoneId = zone.identifier
        func dayKey(_ offset: Int) -> String {
            isoFmt.string(from: cal.date(byAdding: .day, value: offset,
                                         to: cal.startOfDay(for: Date()))!)
        }
        func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Int {
            let base = cal.date(byAdding: .day, value: offset,
                                to: cal.startOfDay(for: Date()))!
            return Int(base.timeIntervalSince1970) + hour * 3600 + minute * 60
        }

        // 027 — a 5-week-old "at least 3 workouts a week" goal: the week-history strip has
        // pages to page and the current week has counted sessions behind it.
        let createdMs = Int64(now - 35 * 86_400) * 1000
        _ = try await store.createGoal(minimum: 3,
                                       effectiveAtMs: Goals.goalWeek(at: createdMs, zoneId: zoneId).startMs,
                                       nowMs: createdMs, zoneId: zoneId)

        // 028 — two programs plus a ledger covering every pill: yesterday `planned` but
        // trained (the spec's derived-done leg — `Plans.reconcile` answers Done on read),
        // day-before `skipped`, today `planned`, tomorrow `moved` (from today).
        let push = "demo-program-push", pull = "demo-program-pull"
        _ = try await store.upsertLiftPrograms([
            LiftProgramRow(id: push, deviceId: whoop, name: "Push Day", note: nil,
                           createdAt: now - 40 * 86_400, updatedAt: now - 86_400, archived: false),
            LiftProgramRow(id: pull, deviceId: whoop, name: "Pull Day", note: nil,
                           createdAt: now - 40 * 86_400, updatedAt: now - 86_400, archived: false)])
        _ = try await store.replaceLiftProgramItems(programId: push, items: [
            LiftProgramItemRow(id: "demo-pi-1", deviceId: whoop, programId: push, ord: 0,
                               exercise: "Bench Press", targetSets: 4, targetRepsLow: 6,
                               targetRepsHigh: 8, targetRpe: 8, targetWeightKg: 80,
                               restSec: 150, note: nil),
            LiftProgramItemRow(id: "demo-pi-2", deviceId: whoop, programId: push, ord: 1,
                               exercise: "Overhead Press", targetSets: 3, targetRepsLow: 8,
                               targetRepsHigh: 10, targetRpe: 8, targetWeightKg: 40,
                               restSec: 120, note: nil)])
        _ = try await store.replaceLiftProgramItems(programId: pull, items: [
            LiftProgramItemRow(id: "demo-pi-3", deviceId: whoop, programId: pull, ord: 0,
                               exercise: "Pull Up", targetSets: 4, targetRepsLow: 6,
                               targetRepsHigh: 8, targetRpe: 8, targetWeightKg: nil,
                               restSec: 150, note: nil)])
        for row in [
            ScheduledSessionRow(id: "demo-sched-skipped", planId: nil, programId: pull,
                                day: dayKey(-2), title: "Pull Day", status: "skipped",
                                movedFrom: nil, createdAt: now - 3 * 86_400,
                                updatedAt: now - 2 * 86_400),
            ScheduledSessionRow(id: "demo-sched-trained", planId: nil, programId: pull,
                                day: dayKey(-1), title: "Pull Day", status: "planned",
                                movedFrom: nil, createdAt: now - 3 * 86_400,
                                updatedAt: now - 3 * 86_400),
            ScheduledSessionRow(id: "demo-sched-today", planId: nil, programId: push,
                                day: dayKey(0), title: "Push Day", status: "planned",
                                movedFrom: nil, createdAt: now - 86_400, updatedAt: now - 86_400),
            ScheduledSessionRow(id: "demo-sched-moved", planId: nil, programId: pull,
                                day: dayKey(1), title: "Pull Day", status: "moved",
                                movedFrom: dayKey(0), createdAt: now - 86_400,
                                updatedAt: now - 3_600),
        ] { try await store.upsertScheduledSession(row) }

        // 034 — four weekly lift sessions whose sets light front and back on the muscle
        // map. "Smith Machine Press" names no rule on purpose (the unattributed bucket),
        // and one set carries a stored classification to exercise that read path too. The
        // day-1 session doubles as the recorded workout that derives spec 028's Done.
        let sessionPlans: [(day: Int, name: String?, program: String?,
                            sets: [(String, Double?, Int, Double)] )] = [
            (-1, "Pull Day", pull, [("Pull Up", nil, 4, 8.5), ("Barbell Row", 60, 4, 8.0),
                                    ("Bicep Curl", 15, 3, 8.0), ("Face Pull", 20, 3, 7.5)]),
            (-8, "Push Day", push, [("Bench Press", 82.5, 4, 8.5), ("Overhead Press", 42.5, 3, 8.0),
                                    ("Tricep Pushdown", 27.5, 3, 7.5), ("Smith Machine Press", 60, 2, 8.0)]),
            (-15, "Leg Day", nil, [("Squat", 100, 4, 9.0), ("Leg Curl", 45, 3, 8.0),
                                   ("Calf Raise", 60, 4, 8.5), ("Plank", nil, 3, 7.0)]),
            (-22, "Hinge Day", nil, [("Deadlift", 140, 4, 9.0), ("Romanian Deadlift", 70, 3, 8.5),
                                     ("Back Extension", nil, 3, 7.5)]),
        ]
        var liftSessions: [LiftSessionRow] = []
        var liftSets: [LiftSetRow] = []
        var liftWorkouts: [WorkoutRow] = []
        for (n, session) in sessionPlans.enumerated() {
            let start = at(session.day, 17, 45)
            let sessionId = "demo-lift-\(n)"
            liftSessions.append(LiftSessionRow(
                id: sessionId, deviceId: whoop, startTs: start, endTs: start + 75 * 60,
                sport: "Strength Training", programId: session.program,
                programName: session.name, sessionRpe: 8, note: nil))
            liftWorkouts.append(WorkoutRow(
                startTs: start, endTs: start + 75 * 60, sport: "Strength Training",
                source: whoop, durationS: 75 * 60, energyKcal: 380, avgHr: 118, maxHr: 152,
                strain: 55, distanceM: nil, zonesJSON: nil, notes: nil, steps: nil))
            var ord = 0
            for (exercise, kg, nSets, rpe) in session.sets {
                liftSets.append(LiftSetRow(
                    id: "\(sessionId)-w\(ord)", deviceId: whoop, sessionId: sessionId,
                    ord: ord, exercise: exercise,
                    primaryMuscle: nil, secondaryMuscles: [],
                    setIndex: 0, weightKg: kg.map { $0 * 0.7 }, reps: 15, rpe: nil,
                    isWarmup: true, startTs: start + ord * 240,
                    endTs: start + ord * 240 + 60, restSec: nil, note: nil))
                ord += 1
                for setIndex in 1...nSets {
                    // One stored-classification set exercises that read path — all the rest
                    // let `MuscleAttribution` name-guess from the exercise string.
                    let stored = (exercise == "Smith Machine Press")
                    liftSets.append(LiftSetRow(
                        id: "\(sessionId)-s\(ord)", deviceId: whoop, sessionId: sessionId,
                        ord: ord, exercise: exercise,
                        primaryMuscle: stored ? .chest : nil,
                        secondaryMuscles: stored ? [.frontDelts] : [],
                        setIndex: setIndex, weightKg: kg, reps: exercise == "Plank" ? 1 : 8,
                        rpe: rpe, isWarmup: false,
                        startTs: start + ord * 240, endTs: start + ord * 240 + 90,
                        restSec: 150, note: nil))
                    ord += 1
                }
            }
        }
        _ = try await store.upsertLiftSessions(liftSessions)
        _ = try await store.upsertLiftSets(liftSets)
        _ = try await store.upsertWorkouts(liftWorkouts, deviceId: whoop)

        // 032 — food entries across the 04:00 logical-day boundary: the 03:30 bite is
        // logged "today" but the rollover rule files it under yesterday.
        let nightBite = at(0, 3, 30)
        _ = try await store.saveFoodEntries([
            FoodEntry(id: "demo-food-1", deviceId: WhoopStore.foodDeviceId, loggedAt: nightBite,
                      day: LogicalDay.key(Date(timeIntervalSince1970: TimeInterval(nightBite))),
                      meal: "snack", name: "Midnight yoghurt", kcal: 180,
                      proteinG: 12, carbsG: 15, fatG: 4, note: nil,
                      origin: "manual", createdAt: now, updatedAt: now),
            FoodEntry(id: "demo-food-2", deviceId: WhoopStore.foodDeviceId, loggedAt: at(-1, 19, 20),
                      day: dayKey(-1), meal: "dinner", name: "Salmon, rice & greens", kcal: 640,
                      proteinG: 38, carbsG: 58, fatG: 24, note: nil,
                      origin: "manual", createdAt: now, updatedAt: now),
            FoodEntry(id: "demo-food-3", deviceId: WhoopStore.foodDeviceId, loggedAt: at(0, 8, 10),
                      day: dayKey(0), meal: "breakfast", name: "Oats & berries", kcal: 430,
                      proteinG: 15, carbsG: 63, fatG: 12, note: nil,
                      origin: "manual", createdAt: now, updatedAt: now),
            FoodEntry(id: "demo-food-4", deviceId: WhoopStore.foodDeviceId, loggedAt: at(0, 12, 45),
                      day: dayKey(0), meal: "lunch", name: "Chicken salad bowl", kcal: 520,
                      proteinG: 41, carbsG: 30, fatG: 22, note: "work canteen",
                      origin: "manual", createdAt: now, updatedAt: now)])

        // 033 — a running 16 h fast (live elapsed + target) and the one that ended
        // yesterday for the range list.
        try await store.saveFastingWindow(FastingWindow(
            id: "demo-fast-ended", deviceId: WhoopStore.fastingDeviceId,
            startTs: at(-2, 20, 15), endTs: at(-1, 12, 30), targetMinutes: 16 * 60,
            createdTs: at(-2, 20, 15)))
        try await store.saveFastingWindow(FastingWindow(
            id: "demo-fast-running", deviceId: WhoopStore.fastingDeviceId,
            startTs: at(-1, 20, 45), targetMinutes: 16 * 60, createdTs: at(-1, 20, 45)))

        // 031 — a MOVA weigh-in this morning: the union card then draws the mova-weight
        // source next to the imported tier the rows below write.
        _ = try await store.upsertBodyWeights([BodyWeightRow(
            id: "demo-weighin-today", deviceId: WhoopStore.movaWeightSourceId, day: dayKey(0),
            takenAt: now - 45 * 60, weightKg: latestWeightKg, source: "manual")])
        // 031 — imported tier of the union: an Apple-Health weight series so the weigh-in
        // log shows manual-shadows-imported on day 0 (imported reads 0.4 kg heavier) and
        // imported-only cells for the days before.
        let appleWeight = (0...13).map { back in
            MetricPoint(day: dayKey(-back), key: WhoopStore.bodyWeightMetricKey,
                        value: round2(latestWeightKg + Double(back) * 0.12 + (back == 0 ? 0.4 : 0)))
        }
        _ = try await store.upsertMetricSeries(appleWeight, deviceId: Repository.appleHealthSource)

        // 029/030 — the evidence document a WHOOP import would leave. With `--demo-guidance`
        // the opt-in is stamped first so the snapshot records `dailyDeliveryAllowed`
        // honestly (needs notification authorization, which no launch flag can grant).
        if !importOnly {
            if guidanceRequested {
                _ = await DailyGuidanceAlerts.refreshAuthorization()
                DailyGuidanceAlerts.settings.setOptedIn(
                    .dailyGuidance, enabled: true, nowMs: Int64(now) * 1000 - 60_000)
            }
            RecommendationSnapshot.replace(guidanceNights)
        }
    }

    // MARK: - helpers

    private static func round1(_ x: Double) -> Double { (x * 10).rounded() / 10 }
    private static func round2(_ x: Double) -> Double { (x * 100).rounded() / 100 }

    /// Box–Muller normal sample, matching DemoSeeder.gauss exactly.
    private static func gauss(_ rng: inout SplitMix64, _ mean: Double, _ sd: Double) -> Double {
        let u1 = rng.nextDouble().clamped(1e-9, 1.0)
        let u2 = rng.nextDouble()
        return mean + sd * (Foundation.sqrt(-2.0 * Foundation.log(u1)) * Foundation.cos(2.0 * Double.pi * u2))
    }

    /// A plausible light→deep→rem cycle as the COMPUTED segment array
    /// [{"start":epoch,"end":epoch,"stage":"light"|"deep"|"rem"|"wake"}] that SleepView.decodeSegments
    /// reads, laid end-to-end from `onset`.
    private static func segmentsJSON(onset: Int, deep: Double, rem: Double, light: Double, awakeMin: Double) -> String {
        var t = onset
        var parts: [String] = []
        func seg(_ stage: String, _ minutes: Double) {
            let secs = Int(minutes * 60)
            guard secs > 0 else { return }
            parts.append("{\"start\":\(t),\"end\":\(t + secs),\"stage\":\"\(stage)\"}")
            t += secs
        }
        seg("light", light * 0.35); seg("deep", deep * 0.6); seg("light", light * 0.30)
        seg("rem", rem * 0.6); seg("deep", deep * 0.4); seg("light", light * 0.35)
        seg("rem", rem * 0.4); seg("wake", awakeMin)
        return "[" + parts.joined(separator: ",") + "]"
    }
}

/// Deterministic SplitMix64 PRNG — gives a fixed, reproducible demo dataset across runs (the Apple
/// counterpart of Kotlin's `Random(0xC0FFEE)`). Not for any security use.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// Uniform in [0, 1).
    mutating func nextDouble() -> Double {
        Double(next() >> 11) * (1.0 / 9007199254740992.0)  // 2^53
    }

    /// Uniform Int in [lower, upper).
    mutating func nextInt(_ lower: Int, _ upper: Int) -> Int {
        guard upper > lower else { return lower }
        let span = UInt64(upper - lower)
        return lower + Int(next() % span)
    }
}

private extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
    func atLeast(_ lo: Double) -> Double { Swift.max(self, lo) }
}
#endif
