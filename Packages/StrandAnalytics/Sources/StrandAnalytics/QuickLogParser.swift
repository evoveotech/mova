import Foundation

/// Spec 043: the "one line logs anything" parser. A single plain-English line becomes a typed
/// intent the Log sheet routes through the existing stores — a weigh-in, a food entry, a
/// caffeine intake, or a journal note. Pure and deterministic: single pass, no regex engine,
/// so this twin and the Kotlin `QuickLogParser` cannot disagree on regex semantics (NFR-01).
/// Grammar order is fixed — weight, then caffeine, then food, then note — first match wins.
/// The corpus in `Tools/QuickLogOracle` pins every branch byte-identically against Kotlin.
public enum QuickLogIntent: Equatable, Sendable {
    /// A weigh-in. `kg` is ALWAYS kilograms — lb input converts at parse, like the lifting
    /// importers. Guaranteed > 0: a non-positive value parses `.invalid`, not a nonsense weigh-in.
    case weight(kg: Double)
    /// "about `kcal` kcal of `name`". `meal` comes from a leading meal word; `kcal` > 0.
    case food(name: String, kcal: Double, meal: FoodLog.MealKind?)
    /// A caffeine intake; `mg` is nil when the line named no amount ("coffee").
    case caffeine(mg: Double?)
    /// Everything else — lands as a journal note, never an error. Carries the ORIGINAL line
    /// (an `@HH:MM` suffix stays in the text: a note keeps its line, FR-02/FR-05).
    case note(text: String)
    /// The line trimmed to nothing, or a weight/food line whose value can't be stored
    /// (`0 kg`, `0 kcal`). The sheet disables Log on this — nothing is written.
    case invalid
}

public struct QuickLogParse: Equatable, Sendable {
    /// Minutes since local midnight when the line ended in `@HH:MM` (`@8:05`, `@16:30`).
    /// Food and caffeine honour it as the record's time; weight ignores it (a weigh-in is a
    /// day-level record) and a note keeps the token in its text. nil when absent or malformed.
    public let atMinutes: Int?
    public let intent: QuickLogIntent
}

public enum QuickLogParser {

    /// lb → kg, the same literal the lifting importers and nutrition CSV importer use.
    public static let lbToKg = 0.45359237

    private static let weightKeywords: Set<String> = ["weight", "weigh", "weighed", "weigh-in", "weighin", "kg"]
    private static let kgUnits: Set<String> = ["kg", "kgs", "kilo", "kilos", "kilogram", "kilograms"]
    private static let lbUnits: Set<String> = ["lb", "lbs", "pound", "pounds"]
    private static let mgUnits: Set<String> = ["mg", "milligram", "milligrams"]
    private static let meals: [String: FoodLog.MealKind] = [
        "breakfast": .breakfast, "lunch": .lunch, "dinner": .dinner, "snack": .snack,
    ]
    /// Whole-word caffeine signals. Two-word phrases match consecutive tokens; `pre-workout`
    /// and friends arrive as one token. A line with a `kcal` amount is NEVER caffeine — the
    /// kcal makes it food (e.g. "tea and biscuits 300 kcal").
    private static let caffeineSingles: Set<String> = [
        "coffee", "espresso", "caffeine", "tea", "cola", "coke", "pepsi", "matcha",
        "latte", "cappuccino", "americano", "mocha", "macchiato", "decaf", "mate",
        "pre-workout", "preworkout", "redbull",
    ]
    private static let caffeinePairs: [[String]] = [
        ["energy", "drink"], ["energy", "shot"], ["pre", "workout"],
        ["green", "tea"], ["black", "tea"], ["iced", "coffee"], ["iced", "tea"],
        ["cold", "brew"], ["diet", "coke"], ["coca", "cola"], ["red", "bull"],
        ["flat", "white"], ["chai", "latte"], ["herbal", "tea"], ["sweet", "tea"],
    ]

    /// Parse one line into an intent. `line` is the raw field contents — trimming, case and
    /// punctuation normalisation happen inside so both platforms see identical inputs.
    /// Kotlin twin: `QuickLogParser.parse`.
    public static func parse(_ line: String) -> QuickLogParse {
        // Trim set is ASCII-only on purpose: Kotlin's `trim` and Swift's Unicode whitespace
        // sets disagree on NBSP — a fixed set keeps the twins byte-identical on exotic input.
        let original = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t\n\r"))
        guard !original.isEmpty else { return QuickLogParse(atMinutes: nil, intent: .invalid) }

        // Trailing `@HH:MM` (1-2 digit hour 0-23, 2-digit minute 0-59) is a time, stripped before
        // the grammar sees the line. A malformed `@x` stays part of the text.
        var atMinutes: Int? = nil
        var working = original
        let tokens0 = cleanedTokens(original)
        if let last = tokens0.last, last.hasPrefix("@"), last.count >= 4,
           let mins = parseClock(String(last.dropFirst())) {
            atMinutes = mins
            working = String(original.prefix(original.count - last.count))
        }

        let tokens = cleanedTokens(working)
        guard !tokens.isEmpty else {
            // "@8:00" alone — the time can't be the whole log line.
            return QuickLogParse(atMinutes: nil, intent: .note(text: original))
        }

        if let w = weightIntent(tokens) { return QuickLogParse(atMinutes: atMinutes, intent: w) }
        if let c = caffeineIntent(tokens) { return QuickLogParse(atMinutes: atMinutes, intent: c) }
        if let f = foodIntent(tokens) { return QuickLogParse(atMinutes: atMinutes, intent: f) }
        return QuickLogParse(atMinutes: atMinutes, intent: .note(text: original))
    }

    // MARK: - Grammar lanes (evaluated in declaration order — first match wins)

    /// `weight|weigh|kg NN(.N)? <unit>?` or a bare `NN(.N)? kg|lb` (unit fused or separate).
    /// Value must be > 0 — `0 kg` is `.invalid`, matching `logWeight`'s own `kg <= 0` guard.
    /// Kotlin twin: `QuickLogParser.weightIntent`.
    private static func weightIntent(_ tokens: [String]) -> QuickLogIntent? {
        var body = tokens
        if let first = body.first, weightKeywords.contains(first) {
            body.removeFirst()
            guard !body.isEmpty else { return nil }
        } else if !(body.count == 1 || body.count == 2) {
            return nil   // a bare quantity line is at most `NN unit`
        }
        guard let q = quantity(body) else { return nil }
        switch q.unit {
        case let u? where lbUnits.contains(u):
            let kg = q.value * lbToKg
            return kg > 0 ? .weight(kg: kg) : .invalid
        case let u? where kgUnits.contains(u):
            return q.value > 0 ? .weight(kg: q.value) : .invalid
        case nil:
            // Unit only optional when an explicit weight keyword led the line.
            guard tokens.first.map({ weightKeywords.contains($0) }) == true else { return nil }
            return q.value > 0 ? .weight(kg: q.value) : .invalid
        default:
            return nil
        }
    }

    /// A caffeine keyword with an optional `NN mg` amount. No `kcal` may appear — that makes
    /// the line food. Whole-word matches only ("team" is not "tea").
    /// Kotlin twin: `QuickLogParser.caffeineIntent`.
    private static func caffeineIntent(_ tokens: [String]) -> QuickLogIntent? {
        guard containsCaffeineKeyword(tokens), !tokens.contains("kcal") else { return nil }
        for (i, t) in tokens.enumerated() {
            guard let q = splitQuantity(t) else { continue }
            if let u = q.unit {
                if mgUnits.contains(u) { return .caffeine(mg: q.value > 0 ? q.value : nil) }
            } else if i + 1 < tokens.count, mgUnits.contains(tokens[i + 1]) {
                return .caffeine(mg: q.value > 0 ? q.value : nil)
            }
        }
        return .caffeine(mg: nil)
    }

    /// `… NN kcal` (fused or separate) or `<meal-word> … NN` with the bare trailing number read
    /// as kcal (`lunch pasta 650`). The name is the line minus the amount and a leading meal
    /// word; an empty name borrows the meal word, and a still-empty name is not food at all.
    /// Kotlin twin: `QuickLogParser.foodIntent`.
    private static func foodIntent(_ tokens: [String]) -> QuickLogIntent? {
        var meal: FoodLog.MealKind? = nil
        var body = tokens
        if let m = body.first.flatMap({ meals[$0] }) { meal = m; body.removeFirst() }

        var kcal: Double? = nil
        var nameTokens = body
        // fused `650kcal`, or `650 kcal` as the last pair
        if let last = body.last, let q = splitQuantity(last), q.unit == "kcal" {
            kcal = q.value; nameTokens.removeLast()
        } else if body.count >= 2, let q = splitQuantity(body[body.count - 2]),
                  q.unit == nil, body.last == "kcal" {
            kcal = q.value; nameTokens.removeLast(2)
        } else if meal != nil, let last = body.last, let q = splitQuantity(last), q.unit == nil {
            kcal = q.value; nameTokens.removeLast()
        }
        guard let kcal else { return nil }
        guard kcal > 0 else { return .invalid }

        var name = nameTokens.joined(separator: " ")
        if name.isEmpty, meal != nil { name = tokens.first ?? "" }
        if name.isEmpty { return nil }
        return .food(name: name, kcal: kcal, meal: meal)
    }

    // MARK: - Scanners (no regex — plain token walks so the twins stay honest)

    /// Lowercased, whitespace-split tokens with edge punctuation stripped for matching.
    /// `john.` reads as `john` — punctuation never decides a keyword.
    /// Kotlin twin: `QuickLogParser.cleanedTokens`.
    private static func cleanedTokens(_ s: String) -> [String] {
        s.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" })
            .map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:")) }
            .filter { !$0.isEmpty }
    }

    /// `NN` or `NN.ff` optionally fused with a unit suffix: `75`, `75kg`, `80mg`, `650kcal`.
    /// Plain digits and dots only — commas and exponents are never numbers here.
    /// Kotlin twin: `QuickLogParser.splitQuantity`.
    private static func splitQuantity(_ token: String) -> (value: Double, unit: String?)? {
        var i = token.startIndex
        var seenDigit = false
        var seenDot = false
        while i < token.endIndex {
            let c = token[i]
            if c >= "0" && c <= "9" { seenDigit = true }
            else if c == "." && !seenDot { seenDot = true }
            else { break }
            i = token.index(after: i)
        }
        guard seenDigit, let value = Double(token[token.startIndex..<i]) else { return nil }
        let unit = i == token.endIndex ? nil : String(token[i...])
        return (value, unit)
    }

    /// A token list that is exactly one quantity: `NN`, `NN unit`, or the fused `NNunit`.
    /// Kotlin twin: `QuickLogParser.quantity`.
    private static func quantity(_ tokens: [String]) -> (value: Double, unit: String?)? {
        if tokens.count == 1, let q = splitQuantity(tokens[0]) { return q }
        if tokens.count == 2, let q = splitQuantity(tokens[0]), q.unit == nil {
            return (q.value, tokens[1])
        }
        return nil
    }

    /// `@h:mm` / `@hh:mm` — hour 0-23, minute 0-59, both digit runs. Returns minutes.
    /// Kotlin twin: `QuickLogParser.parseClock`.
    private static func parseClock(_ s: String) -> Int? {
        guard let colon = s.firstIndex(of: ":") else { return nil }
        let h = s[s.startIndex..<colon], m = s[s.index(after: colon)...]
        guard h.count >= 1, h.count <= 2, m.count == 2,
              h.allSatisfy({ $0 >= "0" && $0 <= "9" }), m.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let hour = Int(h), let min = Int(m), hour <= 23, min <= 59 else { return nil }
        return hour * 60 + min
    }

    /// Kotlin twin: `QuickLogParser.containsCaffeineKeyword`.
    private static func containsCaffeineKeyword(_ tokens: [String]) -> Bool {
        for (i, t) in tokens.enumerated() {
            if caffeineSingles.contains(t) { return true }
            if i + 1 < tokens.count, caffeinePairs.contains([t, tokens[i + 1]]) { return true }
        }
        return false
    }
}
