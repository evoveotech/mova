import XCTest
@testable import StrandAnalytics

/// Pin the WMO code→condition table and the header temperature format — the byte-identical
/// contract shared with `com.mova.analytics.WeatherCode` (Kotlin). If a row changes here, the
/// Kotlin twin + its test must change in the same commit.
final class WeatherCodeTests: XCTestCase {

    func testConditionTable() {
        // (code, isDay, expected) — the full WMO 4677 set Open-Meteo emits, plus unknown codes.
        let cases: [(Int, Bool, WeatherCode.Condition)] = [
            (0, true, .clearDay), (0, false, .clearNight),
            (1, true, .partlyDay), (1, false, .partlyNight),
            (2, true, .partlyDay), (2, false, .partlyNight),
            (3, true, .overcast), (3, false, .overcast),
            (45, true, .fog), (48, false, .fog),
            (51, true, .drizzle), (53, false, .drizzle), (55, true, .drizzle),
            (56, true, .freezing), (57, false, .freezing),
            (66, true, .freezing), (67, true, .freezing),
            (61, true, .rain), (63, false, .rain), (65, true, .rain),
            (80, true, .rain), (81, false, .rain), (82, true, .rain),
            (71, true, .snow), (73, false, .snow), (75, true, .snow),
            (77, true, .snow), (85, false, .snow), (86, true, .snow),
            (95, true, .storm), (96, false, .storm), (99, true, .storm),
            // Unknown/future codes degrade to the neutral glyph on both platforms.
            (-1, true, .overcast), (4, true, .overcast), (100, false, .overcast),
        ]
        for (code, isDay, expected) in cases {
            XCTAssertEqual(WeatherCode.condition(code: code, isDay: isDay), expected,
                           "code \(code) isDay=\(isDay)")
        }
    }

    func testHeaderTemp() {
        let cases: [(Double, Bool, String)] = [
            (24.0, false, "24°"), (24.0, true, "75°"),
            (24.5, false, "25°"), (24.5, true, "76°"),
            (0.0, false, "0°"), (0.0, true, "32°"),
            (-2.5, false, "-3°"), (-2.5, true, "28°"),
            (-20.0, true, "-4°"), (37.7, false, "38°"),
        ]
        for (celsius, fahrenheit, expected) in cases {
            XCTAssertEqual(WeatherCode.headerTemp(celsius: celsius, fahrenheit: fahrenheit),
                           expected, "\(celsius)°C fahrenheit=\(fahrenheit)")
        }
    }
}
