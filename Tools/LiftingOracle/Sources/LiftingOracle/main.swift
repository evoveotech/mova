import Foundation
import StrandImport

// Spec-042 oracle: canonical output lines for the LiftingImporter twins.
// One line per fact, stable order — Kotlin pastes this block verbatim.

let berlin = TimeZone(identifier: "Europe/Berlin")!

func fmt(_ s: LiftingSession) -> String {
    let top = s.topSetKg.map { String(format: "%.4f", $0) } ?? "nil"
    return "start=\(Int(s.start.timeIntervalSince1970))|end=\(Int(s.end.timeIntervalSince1970))"
        + "|vol=\(String(format: "%.4f", s.volumeLoadKg))|sets=\(s.setCount)"
        + "|ex=\(s.exerciseCount)|reps=\(s.totalReps)|top=\(top)|title=\(s.title ?? "nil")"
}

func dump(_ label: String, _ r: LiftingImportResult) {
    print("\(label).count=\(r.sessions.count)")
    print("\(label).skipped=\(r.skipped)")
    print("\(label).assumed=\(r.strongAssumedUnit?.rawValue ?? "nil")")
    for (i, s) in r.sessions.enumerated() {
        print("\(label)[\(i)]=\(fmt(s))")
    }
}

func fmtLabel(_ f: LiftingImporter.Format) -> String {
    switch f {
    case .hevyCsv: return "hevyCsv"
    case .liftosaurJson: return "liftosaurJson"
    case .strongCsv: return "strongCsv"
    case .fitnotesCsv: return "fitnotesCsv"
    }
}

// --- Fixture: Strong CSV, bare `Weight` column (kg assumed) --------------------
let strongKg = """
Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps,Distance,Seconds,Notes,Workout Notes,RPE
2026-01-05 18:30:00,Push Day,0:45:00,Bench Press,1,60,10,0,0,,,8
2026-01-05 18:30:00,Push Day,0:45:00,Bench Press,2,60,8,0,0,,,8
2026-01-05 18:30:00,Push Day,0:45:00,Incline Press,1,40,12,0,0,,,
2026-01-05 18:30:00,Push Day,0:45:00,Run,1,,0,500,60,,,
2026-01-07 09:00:00,Pull Day,30:00,Row,1,50,10,0,0,,,
""".data(using: .utf8)!

// --- Fixture: Strong CSV, unit-bearing `Weight (lb)` header (param ignored) ----
let strongLbHeader = """
Date,Workout Name,Duration,Exercise Name,Set Order,Weight (lb),Reps
2026-01-05 18:30:00,Push Day,0:45:00,Bench Press,1,100,10
""".data(using: .utf8)!

// --- Fixture: FitNotes, `Weight (kg)` column ----------------------------------
let fitnotesKg = """
Date,Exercise,Category,Weight (kg),Reps,Distance,Distance Unit,Time
05/01/2026,Squat,Legs,100,5,0,,00:30
05/01/2026,Squat,Legs,100,5,0,,00:30
05/01/2026,Bench Press,Chest,80,8,0,,
07/01/2026,Row,Back,60,10,0,,
""".data(using: .utf8)!

// --- Fixture: FitNotes, `Weight (lbs)` column ---------------------------------
let fitnotesLb = """
Date,Exercise,Category,Weight (lbs),Reps
05/01/2026,Squat,Legs,200,5
""".data(using: .utf8)!

// --- Fixture: malformed spread --------------------------------------------------
let malformed = """
Date,Workout Name,Duration,Exercise Name,Set Order,Weight,Reps
not-a-date,Bad,0:10:00,Bench,1,60,10
2026-01-05 18:30:00,Bad,0:10:00,Bench,2,60,zzz
2026-01-05 18:30:00,Bad,0:10:00,Bench,3,1e9999,10
2026-01-05 18:30:00,Good,0:10:00,Bench,4,60,10
""".data(using: .utf8)!

print("detect.strongKg=\(fmtLabel(LiftingImporter.detectFormat(data: strongKg)))")
print("detect.strongLbHeader=\(fmtLabel(LiftingImporter.detectFormat(data: strongLbHeader)))")
print("detect.fitnotesKg=\(fmtLabel(LiftingImporter.detectFormat(data: fitnotesKg)))")
print("detect.fitnotesLb=\(fmtLabel(LiftingImporter.detectFormat(data: fitnotesLb)))")
print("detect.malformed=\(fmtLabel(LiftingImporter.detectFormat(data: malformed)))")
print("strongNeedsUnit.strongKg=\(LiftingImporter.strongNeedsUnitChoice(data: strongKg))")
print("strongNeedsUnit.strongLbHeader=\(LiftingImporter.strongNeedsUnitChoice(data: strongLbHeader))")
print("strongNeedsUnit.fitnotesKg=\(LiftingImporter.strongNeedsUnitChoice(data: fitnotesKg))")

dump("strong.kgAssumed", LiftingImporter.parse(data: strongKg, zone: berlin, strongWeightUnit: .kg))
dump("strong.lbAssumed", LiftingImporter.parse(data: strongKg, zone: berlin, strongWeightUnit: .lb))
dump("strong.lbHeader", LiftingImporter.parse(data: strongLbHeader, zone: berlin, strongWeightUnit: .kg))
dump("fitnotes.kg", LiftingImporter.parse(data: fitnotesKg, zone: berlin))
dump("fitnotes.lb", LiftingImporter.parse(data: fitnotesLb, zone: berlin))
dump("malformed", LiftingImporter.parse(data: malformed, zone: berlin, strongWeightUnit: .kg))

print("duration.a=\(LiftingImporter.parseStrongDuration("0:45:00") ?? -1)")
print("duration.b=\(LiftingImporter.parseStrongDuration("30:00") ?? -1)")
print("duration.bad=\(LiftingImporter.parseStrongDuration("abc") ?? -1)")
print("noon=\(LiftingImporter.fitnotesNoon("05/01/2026", zone: berlin)?.timeIntervalSince1970 ?? -1)")
