import Foundation
import StrandAnalytics
import WhoopStore
import StrandImport

/// Maps a parsed + aggregated Apple Health export into the on-device store under its own
/// source id ("apple-health"), so it sits BESIDE Whoop for the per-source pages and cross-source
/// consensus. Populates appleDaily, dailyMetric, the generic metricSeries, and workouts.
enum AppleHealthImport {

    /// Apple's per-day aggregates arrive as `Double`, and a step total genuinely can be fractional: the
    /// aggregator accumulates per source (`stepsBySource[…] += v`) before taking the winning source's
    /// figure, and nothing constrains a source to whole counts.
    ///
    /// ROUNDS, for two reasons. It matches every other count/rate converted on the same rows — `avgHr`,
    /// `maxHr`, `walkingHr`, `restingHr` all use `Int($0.rounded())` — and it matches the Kotlin twin's
    /// `Math.round(it).toInt()`. Truncating made the same Apple export store a step total one LOWER on
    /// Apple than on Android for any fractional day, which is stored-data divergence on an imported
    /// column. (#1535 follow-up)
    ///
    /// The two rules agree here because step counts are non-negative: Swift's `.rounded()` is
    /// half-away-from-zero and Kotlin's `Math.round` is half-up, which differ only for negatives.
    static func stepsInt(_ v: Double) -> Int { Int(v.rounded()) }


    /// The Apple Health mapping revision, stamped into the Import test-mode parser line. Bump when this
    /// importer's aggregate->store mapping changes. v3: raw `HeartRate` samples
    /// are now streamed into `hrSample` under this source (day Effort for
    /// strap-less days), in addition to the aggregates below.
    static let importerVersion = 3

    @discardableResult
    static func importExport(url: URL, into store: WhoopStore, deviceId: String,
                             trace: (@Sendable ([String]) -> Void)? = nil) async throws -> ImportSummary {
        // retainRawSamples:false — a multi-year export is millions of HealthSample
        // structs (hundreds of MB to >1 GB); iOS jetsam-kills the app if we hold
        // them all (issue #355). The importer folds them into per-day aggregates
        // incrementally and drops the raw array; `aggregate` consumes the
        // pre-folded `sampleDailies`.
        //
        // Raw `HeartRate` samples are the ONE stream kept at full resolution —
        // but never in memory: `hrSampleSink` fires mid-parse in bounded
        // batches (#355 shape) and each batch goes straight into `hrSample`
        // under this source. `hasHrInWindow` then owns the day for days no
        // strap covers, `analyzeDay`'s `StrainScorer` integrates them into a
        // day Effort, and `ScoreConfidence.effort` grades the day `.building`
        // on sample count — sparse watch cadence scores as the estimate it is.
        var hrBatched = 0
        var hrWritten = 0
        var hrWriteError: (any Error)? = nil
        let result = try ImportCoordinator().importAppleHealth(
            from: url, retainRawSamples: false,
            hrSampleSink: { batch in
                hrBatched += batch.count
                do {
                    hrWritten += try store.insertHrSamples(batch, deviceId: deviceId)
                } catch {
                    // First error wins; the parse keeps streaming — a failed
                    // batch forfeits only its own rows and is surfaced after.
                    if hrWriteError == nil { hrWriteError = error }
                }
            })
        let daily = AppleHealthAggregator.aggregate(result)

        // Apple-specific daily aggregates (steps/energy/vo2/hr/weight).
        let appleRows = daily.map { d in
            AppleDaily(day: d.day,
                       steps: d.steps.map(stepsInt),
                       activeKcal: d.activeKcal, basalKcal: d.basalKcal, vo2max: d.vo2max,
                       avgHr: d.avgHr.map { Int($0.rounded()) },
                       maxHr: d.maxHr.map { Int($0.rounded()) },
                       walkingHr: d.walkingHr.map { Int($0.rounded()) },
                       weightKg: d.weightKg)
        }
        // Capture the rows the store actually wrote (summed SQLite changes) for the Import test mode; the
        // return value already exists, so capturing it changes nothing about what is saved.
        let appleWritten = try await store.upsertAppleDaily(appleRows, deviceId: deviceId)

        // Recovery-relevant subset into dailyMetric (recovery/strain are nil — Apple doesn't compute them).
        let dm = daily.map { d in
            DailyMetric(day: d.day,
                        totalSleepMin: d.asleepMin, efficiency: nil,
                        deepMin: d.deepMin, remMin: d.remMin, lightMin: d.coreMin,
                        disturbances: nil,
                        restingHr: d.restingHr.map { Int($0.rounded()) },
                        avgHrv: d.hrvSDNN, recovery: nil, strain: nil, exerciseCount: nil,
                        spo2Pct: d.spo2Pct,
                        // NOTE: AppleSleepingWristTemperature is ABSOLUTE °C, not a baseline
                        // deviation — same convention as the WHOOP CSV lane (WhoopImporter
                        // writes absolute °C into skinTempDevC too); SkinTempDisplay/
                        // VitalBands.isAbsoluteSkinTemp distinguishes the two by magnitude.
                        skinTempDevC: d.wristTempC,
                        respRateBpm: d.respRate,
                        // #89: Apple Health steps must land in DailyMetric.steps too — the sourced-daily
                        // arbitration resolves "steps" via metricValue(d) = d.steps, so leaving it nil (the
                        // pre-fix state) meant imported Apple steps never surfaced there.
                        steps: d.steps.map(stepsInt),
                        avgSdnn: d.hrvSDNN)   // Apple HRV is SDNN — mirror into the SDNN field
        }
        let dmWritten = try await store.upsertDailyMetrics(dm, deviceId: deviceId)

        // Register the source as a `.fileImport` device when no row exists at
        // all (an export-only install, e.g. macOS or an iOS user who never
        // granted HealthKit): `resolveDayOwner` iterates the registry's paired
        // devices, so an unregistered source is invisible to it and its freshly
        // written `hrSample` rows could never own a strap-less day — meaning no
        // day Effort off the very stream just persisted. `.fileImport` is
        // priority 2: above activity files (3), below every live strap (0–1).
        // status `.paired`, never `.active` — it can never displace a real
        // strap. An EXISTING row is left alone: the live lane's
        // `.liveAppleWatch` row already participates.
        let registry = DeviceRegistryStore(dbQueue: store.registryWriter)
        if (try? registry.all().contains(where: { $0.id == deviceId })) == false {
            let nowTs = Int(Date().timeIntervalSince1970)
            // The honest capability trim over the rows just imported — a
            // Series-6-era export claims no wrist temp it never measured.
            let caps = AppleWatchDevice.capabilities(daily: dm, apple: appleRows)
            try? registry.add(PairedDevice(
                id: deviceId, brand: "Apple", model: "Apple Watch",
                sourceKind: .fileImport, capabilities: caps,
                status: .paired, addedAt: nowTs, lastSeenAt: nowTs))
        }

        // Staged sleep → CachedSleepSession (same shape WearableImporter writes for Fitbit's
        // hypnogram): the export's per-stage intervals become a real timeline, so SleepMerge's
        // imported-over-computed rule and the Sleep screens show a hypnogram for watch-only
        // nights rather than stage-minute totals only. Sessions the export didn't stage
        // (in-bed-only phone nights) emit nothing — never fabricated.
        let sleepSessions = AppleHealthAggregator.sleepSessions(from: result.sleepIntervals)
        var cachedSleeps: [CachedSleepSession] = []
        for s in sleepSessions {
            let startTs = Int(s.start.timeIntervalSince1970)
            let endTs = Int(s.end.timeIntervalSince1970)
            let segs: [[String: Any]] = s.stages.map {
                ["start": Int($0.start.timeIntervalSince1970),
                 "end": Int($0.end.timeIntervalSince1970),
                 "stage": $0.stage]
            }
            let json = segs.isEmpty ? nil : (try? JSONSerialization.data(withJSONObject: segs))
                .flatMap { String(data: $0, encoding: .utf8) }
            cachedSleeps.append(CachedSleepSession(
                startTs: startTs, endTs: endTs,
                efficiency: WearableImporter.efficiency(segs: segs, start: startTs, end: endTs),
                restingHr: nil, avgHrv: nil, stagesJSON: json))
        }
        let sleepsWritten = try await store.upsertSleepSessions(cachedSleeps, deviceId: deviceId)

        // Everything, generically, for the metric explorer.
        let points = AppleHealthAggregator.metricPoints(daily)
            .map { MetricPoint(day: $0.day, key: $0.key, value: $0.value) }
        try await store.upsertMetricSeries(points, deviceId: deviceId)

        // Workouts. The export carries no per-sample HR stream, so bout strain is the
        // constant-intensity estimate (`boutStrainEstimate`) from avg-HR × duration — an honest
        // lower bound, never the measured score; a workout without avg HR keeps strain nil.
        // Resting HR comes from the workout's own imported day when the export had one.
        let restingByDay = Dictionary(daily.compactMap { d -> (String, Double)? in
            guard let r = d.restingHr else { return nil }
            return (d.day, r)
        }, uniquingKeysWith: { a, _ in a })
        let workouts = result.workouts.map { w in
            let day = AppleHealthAggregator.localDay(w.start, tzOffsetMin: w.tzOffsetMin)
            let est = w.avgHr.flatMap { avg in
                w.durationS.flatMap { dur in
                    StrainScorer.boutStrainEstimate(avgBpm: avg, durationS: dur,
                                                    restingHR: restingByDay[day]
                                                        ?? StrainScorer.defaultRestingHR)
                }
            }
            return WorkoutRow(startTs: Int(w.start.timeIntervalSince1970),
                       endTs: Int(w.end.timeIntervalSince1970),
                       sport: w.activityType, source: WorkoutSource.appleHealthSource,
                       durationS: w.durationS, energyKcal: w.energyKcal,
                       avgHr: w.avgHr.map { Int($0.rounded()) },
                       maxHr: w.maxHr.map { Int($0.rounded()) }, strain: est,
                       distanceM: w.distanceM, zonesJSON: nil, notes: nil, steps: nil)
        }
        let workoutsWritten = try await store.upsertWorkouts(workouts, deviceId: deviceId)

        // #1205: GPS routes from workout-routes/*.gpx, keyed like the workout rows (startTs | sport).
        // Existing routes (recorded in-app, or an earlier import) are never overwritten or evicted.
        let routeEntries = result.routes.map { r -> (route: WorkoutRoute, startTs: Int, sport: String) in
            let latLng = r.points.map { RouteMath.LatLng($0.lat, $0.lon) }
            let pts = r.points.map { WorkoutRoutePoint(lat: $0.lat, lon: $0.lon, accuracyM: 0, tMs: $0.tMs) }
            return (WorkoutRoute(polyline: RouteMath.encode(latLng), distanceM: RouteMath.totalMeters(latLng),
                                 points: pts),
                    Int(r.workoutStart.timeIntervalSince1970), r.activityType)
        }
        let routeOutcome = RouteStore.storeImported(routeEntries)

        // Import & Data Ingest test mode: emit the per-stage / reject / day-delta trace iff the mode is on
        // (the caller passes a non-nil `trace` only when TestCentre.active(.dataImport)). The numbers are
        // exactly the import's own parsed + persisted counts, so emission changes nothing about what saved.
        // A batch that failed mid-parse forfeited only its own rows; surface it
        // in the trace (below) rather than failing the whole import over what
        // is an additive stream — aggregates already committed independently.
        if let trace {
            let daysMapped = Set(daily.map { $0.day }).count
            let lines: [String] = [
                ImportTrace.parserVersionLine(sourceKind: .appleHealth, importerVersion: importerVersion),
                ImportTrace.stageLine(category: "hrSamples", rowsIn: hrBatched, rowsOut: hrWritten),
                ImportTrace.stageLine(category: "appleDaily", rowsIn: appleRows.count, rowsOut: appleWritten),
                ImportTrace.stageLine(category: "dailyMetric", rowsIn: dm.count, rowsOut: dmWritten),
                ImportTrace.stageLine(category: "sleepSessions", rowsIn: cachedSleeps.count, rowsOut: sleepsWritten),
                ImportTrace.stageLine(category: "workouts", rowsIn: workouts.count, rowsOut: workoutsWritten),
                ImportTrace.stageLine(category: "routes", rowsIn: result.routes.count, rowsOut: routeOutcome.stored),
                // Apple Health is tolerant: skippedSpans counts XML spans the sanitizer scrubbed / a partial
                // parse. The aggregator drops nothing further, so droppedRows is 0 here.
                ImportTrace.rejectLine(droppedRows: 0, skippedSpans: result.summary.skippedSpans),
                ImportTrace.dayDeltaLine(category: "appleDaily", daysMapped: daysMapped, daysPersisted: appleWritten),
            ]
            // #1205: every skipped route file, and routes refused because a route already exists or the store
            // is at its cap (the import never evicts).
            trace(lines + result.routeSkips.map { "routes skipped: \($0)" }
                  + ["routes kept existing=\(routeOutcome.existing) overCap=\(routeOutcome.overCap)"]
                  + (hrWriteError.map { ["hrSamples write error: \($0)"] } ?? []))
        }

        return result.summary
    }
}
