import Foundation

/// WMO `weather_code` → display condition, for the Today header's opt-in weather readout.
/// Twin of Android's `com.mova.analytics.WeatherCode` — the code→condition table and the header
/// temperature rounding are byte-identical contracts, so the same Open-Meteo reading renders the
/// same condition and the same degree number on both platforms. Only the glyph differs (SF Symbols
/// here, Material icons there), which each platform maps in its own UI layer.
public enum WeatherCode {
    /// The small condition set the header icon is drawn from. Raw values are pinned so a stored or
    /// logged condition reads identically across platforms.
    public enum Condition: String, CaseIterable, Sendable {
        case clearDay, clearNight
        case partlyDay, partlyNight
        case overcast
        case fog
        case drizzle
        case freezing
        case rain
        case snow
        case storm
    }

    /// WMO 4677 interpretation table — the code set Open-Meteo documents for `current.weather_code`.
    /// `isDay` comes from the same response's `is_day` flag so clear/partly get a night glyph after
    /// sunset. Unknown/future codes degrade to `.overcast`, the neutral "some sky" glyph, rather
    /// than risking a wrong icon (a new code would otherwise need an app update anyway).
    /// Kotlin twin: `WeatherCode.condition`, byte-identical.
    public static func condition(code: Int, isDay: Bool) -> Condition {
        switch code {
        case 0:                       return isDay ? .clearDay : .clearNight
        case 1, 2:                    return isDay ? .partlyDay : .partlyNight
        case 3:                       return .overcast
        case 45, 48:                  return .fog
        case 51, 53, 55:              return .drizzle
        case 56, 57, 66, 67:          return .freezing
        case 61, 63, 65, 80, 81, 82:  return .rain
        case 71, 73, 75, 77, 85, 86:  return .snow
        case 95, 96, 99:              return .storm
        default:                      return .overcast
        }
    }

    /// Compact header temperature — a whole-degree "24°" / "75°" with no unit letter, the format
    /// both headers print. Half-degrees round away from zero on both platforms, so an exact .5
    /// Celsius reading can't render differently per platform.
    /// Kotlin twin: `WeatherCode.headerTemp`, byte-identical.
    public static func headerTemp(celsius: Double, fahrenheit: Bool) -> String {
        let shown = fahrenheit ? celsius * 9.0 / 5.0 + 32.0 : celsius
        return "\(Int(shown.rounded(.toNearestOrAwayFromZero)))°"
    }
}
