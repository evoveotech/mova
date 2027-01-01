import XCTest
@testable import StrandAnalytics

/// Spec 043 / AC-01: mirror direction of the oracle guard — the Kotlin test carries the
/// `Tools/QuickLogOracle` stdout verbatim; this test pins the same literals here so Swift
/// cannot drift from the block Kotlin is verified against. Same renderer, same corpus.
final class QuickLogParserTests: XCTestCase {

    private func fmt(_ v: Double) -> String { String(format: "%.6f", v) }

    private func render(_ line: String) -> String {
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
        return "\u{00AB}\(line)\u{00BB}|at=\(at)|\(payload)"
    }

    private let corpus: [String] = [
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

    func testCorpusMatchesOracleLiterals() {
        let expected = """
«»|at=-|invalid
«   »|at=-|invalid
«75.2 kg»|at=-|weight kg=75.200000
«75.2 KG»|at=-|weight kg=75.200000
«75kg»|at=-|weight kg=75.000000
«180 lb»|at=-|weight kg=81.646627
«180lbs»|at=-|weight kg=81.646627
«weight 75»|at=-|weight kg=75.000000
«weight: 75»|at=-|weight kg=75.000000
«weigh 75.2 kg»|at=-|weight kg=75.200000
«kg 75»|at=-|weight kg=75.000000
«0 kg»|at=-|invalid
«-75 kg»|at=-|note=-75 kg
«75»|at=-|note=75
«weight»|at=-|note=weight
«kg»|at=-|note=kg
«coffee»|at=-|caffeine mg=-
«coffee 80mg»|at=-|caffeine mg=80.000000
«coffee 80 mg»|at=-|caffeine mg=80.000000
«coffee 650»|at=-|caffeine mg=-
«espresso»|at=-|caffeine mg=-
«green tea»|at=-|caffeine mg=-
«energy drink 100mg»|at=-|caffeine mg=100.000000
«pre-workout»|at=-|caffeine mg=-
«team meeting»|at=-|note=team meeting
«morning coffee run»|at=-|caffeine mg=-
«coffee.»|at=-|caffeine mg=-
«Tea!»|at=-|caffeine mg=-
«weight 75lb»|at=-|weight kg=34.019428
«pasta 650 kcal»|at=-|food name=pasta kcal=650.000000 meal=-
«pasta 650kcal»|at=-|food name=pasta kcal=650.000000 meal=-
«lunch pasta 650»|at=-|food name=pasta kcal=650.000000 meal=lunch
«lunch pasta 650 kcal»|at=-|food name=pasta kcal=650.000000 meal=lunch
«breakfast 600»|at=-|food name=breakfast kcal=600.000000 meal=breakfast
«dinner chicken and rice 800 kcal»|at=-|food name=chicken and rice kcal=800.000000 meal=dinner
«snack 200 kcal»|at=-|food name=snack kcal=200.000000 meal=snack
«snack»|at=-|note=snack
«650 kcal»|at=-|note=650 kcal
«0 kcal»|at=-|invalid
«kcal 300»|at=-|note=kcal 300
«tea and biscuits 300 kcal»|at=-|food name=tea and biscuits kcal=300.000000 meal=-
«café croissant 320 kcal»|at=-|food name=café croissant kcal=320.000000 meal=-
«ramen 500 kcal»|at=-|food name=ramen kcal=500.000000 meal=-
«coffee @16:30»|at=990|caffeine mg=-
«pasta 650 kcal @8:05»|at=485|food name=pasta kcal=650.000000 meal=-
«75.2 kg @7:30»|at=450|weight kg=75.200000
«bad day @18:00»|at=1080|note=bad day @18:00
«coffee @8»|at=-|caffeine mg=-
«@25:99»|at=-|note=@25:99
«had a rough night»|at=-|note=had a rough night
«WEIGHT 75.5KG»|at=-|weight kg=75.500000
"""
        XCTAssertEqual(expected, corpus.map(render).joined(separator: "\n"))
    }

    /// The intent shapes the sheet switches on — independent of the oracle block.
    func testIntentShapes() {
        XCTAssertEqual(QuickLogParser.parse("75.2 kg").intent, .weight(kg: 75.2))
        XCTAssertEqual(QuickLogParser.parse("180 lb").intent,
                       .weight(kg: 180 * QuickLogParser.lbToKg))
        XCTAssertEqual(QuickLogParser.parse("lunch pasta 650").intent,
                       .food(name: "pasta", kcal: 650, meal: .lunch))
        XCTAssertEqual(QuickLogParser.parse("coffee 80mg").intent, .caffeine(mg: 80))
        XCTAssertEqual(QuickLogParser.parse("espresso").intent, .caffeine(mg: nil))
        XCTAssertEqual(QuickLogParser.parse("rough day").intent, .note(text: "rough day"))
        XCTAssertEqual(QuickLogParser.parse("   ").intent, .invalid)
        XCTAssertEqual(QuickLogParser.parse("0 kg").intent, .invalid)
        XCTAssertEqual(QuickLogParser.parse("bad day @18:00").intent,
                       .note(text: "bad day @18:00"))
    }
}
