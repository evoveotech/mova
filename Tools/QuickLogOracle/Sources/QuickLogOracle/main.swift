import Foundation
import StrandAnalytics

// Spec-043 parity oracle: one canonical line per corpus entry —
// `«line»|at=<mins or ->|weight kg=…|food name=… kcal=… meal=…|caffeine mg=…|note=…|invalid`
// Doubles print with %.6f on both platforms so nothing depends on shortest-repr agreement.
let corpus: [String] = [
    "",
    "   ",
    "75.2 kg",
    "75.2 KG",
    "75kg",
    "180 lb",
    "180lbs",
    "weight 75",
    "weight: 75",
    "weigh 75.2 kg",
    "kg 75",
    "0 kg",
    "-75 kg",
    "75",
    "weight",
    "kg",
    "coffee",
    "coffee 80mg",
    "coffee 80 mg",
    "coffee 650",
    "espresso",
    "green tea",
    "energy drink 100mg",
    "pre-workout",
    "team meeting",
    "morning coffee run",
    "coffee.",
    "Tea!",
    "weight 75lb",
    "pasta 650 kcal",
    "pasta 650kcal",
    "lunch pasta 650",
    "lunch pasta 650 kcal",
    "breakfast 600",
    "dinner chicken and rice 800 kcal",
    "snack 200 kcal",
    "snack",
    "650 kcal",
    "0 kcal",
    "kcal 300",
    "tea and biscuits 300 kcal",
    "café croissant 320 kcal",
    "ramen 500 kcal",
    "coffee @16:30",
    "pasta 650 kcal @8:05",
    "75.2 kg @7:30",
    "bad day @18:00",
    "coffee @8",
    "@25:99",
    "had a rough night",
    "WEIGHT 75.5KG",
]

func fmt(_ v: Double) -> String { String(format: "%.6f", v) }

for line in corpus {
    let r = QuickLogParser.parse(line)
    let at = r.atMinutes.map(String.init) ?? "-"
    let payload: String
    switch r.intent {
    case .weight(let kg): payload = "weight kg=\(fmt(kg))"
    case .food(let name, let kcal, let meal):
        payload = "food name=\(name) kcal=\(fmt(kcal)) meal=\(meal?.rawValue ?? "-")"
    case .caffeine(let mg): payload = "caffeine mg=\(mg.map(fmt) ?? "-")"
    case .note(let text): payload = "note=\(text)"
    case .invalid: payload = "invalid"
    }
    print("\u{00AB}\(line)\u{00BB}|at=\(at)|\(payload)")
}
