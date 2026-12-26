package com.mova.analytics

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.sign

/**
 * WMO `weather_code` → display condition, for the Today header's opt-in weather readout.
 * Twin of `WeatherCode` in `Packages/StrandAnalytics` — the code→condition table and the header
 * temperature rounding are byte-identical contracts, so the same Open-Meteo reading renders the
 * same condition and the same degree number on both platforms. Only the glyph differs (Material
 * icons here, SF Symbols there), which each platform maps in its own UI layer.
 */
object WeatherCode {

    /** The small condition set the header icon is drawn from. */
    enum class Condition {
        CLEAR_DAY, CLEAR_NIGHT,
        PARTLY_DAY, PARTLY_NIGHT,
        OVERCAST,
        FOG,
        DRIZZLE,
        FREEZING,
        RAIN,
        SNOW,
        STORM,
    }

    /**
     * WMO 4677 interpretation table — the code set Open-Meteo documents for
     * `current.weather_code`. `isDay` comes from the same response's `is_day` flag so
     * clear/partly get a night glyph after sunset. Unknown/future codes degrade to
     * [Condition.OVERCAST], the neutral "some sky" glyph, rather than risking a wrong icon.
     * Swift twin: `WeatherCode.condition(code:isDay:)`, byte-identical.
     */
    fun condition(code: Int, isDay: Boolean): Condition = when (code) {
        0 -> if (isDay) Condition.CLEAR_DAY else Condition.CLEAR_NIGHT
        1, 2 -> if (isDay) Condition.PARTLY_DAY else Condition.PARTLY_NIGHT
        3 -> Condition.OVERCAST
        45, 48 -> Condition.FOG
        51, 53, 55 -> Condition.DRIZZLE
        56, 57, 66, 67 -> Condition.FREEZING
        61, 63, 65, 80, 81, 82 -> Condition.RAIN
        71, 73, 75, 77, 85, 86 -> Condition.SNOW
        95, 96, 99 -> Condition.STORM
        else -> Condition.OVERCAST
    }

    /**
     * Compact header temperature — a whole-degree "24°" / "75°" with no unit letter, the format
     * both headers print. Half-degrees round AWAY FROM ZERO (Swift's
     * `.toNearestOrAwayFromZero`), not `roundToInt`'s towards-positive-infinity, so an exact
     * negative .5 can't render one degree apart across platforms.
     * Swift twin: `WeatherCode.headerTemp(celsius:fahrenheit:)`, byte-identical.
     */
    fun headerTemp(celsius: Double, fahrenheit: Boolean): String {
        val shown = if (fahrenheit) celsius * 9.0 / 5.0 + 32.0 else celsius
        val rounded = floor(abs(shown) + 0.5) * sign(shown)
        return "${rounded.toInt()}°"
    }
}
