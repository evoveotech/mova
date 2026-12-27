package com.mova.analytics

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Pin the WMO code→condition table and the header temperature format — the byte-identical
 * contract shared with `WeatherCode` in `Packages/StrandAnalytics` (Swift). Expected literals
 * were produced by running the Swift twin's test cases; if a row changes here, the Swift side
 * must change in the same commit.
 */
class WeatherCodeTest {

    @Test
    fun conditionTable() {
        data class C(val code: Int, val isDay: Boolean, val expected: WeatherCode.Condition)
        val cases = listOf(
            C(0, true, WeatherCode.Condition.CLEAR_DAY), C(0, false, WeatherCode.Condition.CLEAR_NIGHT),
            C(1, true, WeatherCode.Condition.PARTLY_DAY), C(1, false, WeatherCode.Condition.PARTLY_NIGHT),
            C(2, true, WeatherCode.Condition.PARTLY_DAY), C(2, false, WeatherCode.Condition.PARTLY_NIGHT),
            C(3, true, WeatherCode.Condition.OVERCAST), C(3, false, WeatherCode.Condition.OVERCAST),
            C(45, true, WeatherCode.Condition.FOG), C(48, false, WeatherCode.Condition.FOG),
            C(51, true, WeatherCode.Condition.DRIZZLE), C(53, false, WeatherCode.Condition.DRIZZLE),
            C(55, true, WeatherCode.Condition.DRIZZLE),
            C(56, true, WeatherCode.Condition.FREEZING), C(57, false, WeatherCode.Condition.FREEZING),
            C(66, true, WeatherCode.Condition.FREEZING), C(67, true, WeatherCode.Condition.FREEZING),
            C(61, true, WeatherCode.Condition.RAIN), C(63, false, WeatherCode.Condition.RAIN),
            C(65, true, WeatherCode.Condition.RAIN),
            C(80, true, WeatherCode.Condition.RAIN), C(81, false, WeatherCode.Condition.RAIN),
            C(82, true, WeatherCode.Condition.RAIN),
            C(71, true, WeatherCode.Condition.SNOW), C(73, false, WeatherCode.Condition.SNOW),
            C(75, true, WeatherCode.Condition.SNOW),
            C(77, true, WeatherCode.Condition.SNOW), C(85, false, WeatherCode.Condition.SNOW),
            C(86, true, WeatherCode.Condition.SNOW),
            C(95, true, WeatherCode.Condition.STORM), C(96, false, WeatherCode.Condition.STORM),
            C(99, true, WeatherCode.Condition.STORM),
            // Unknown/future codes degrade to the neutral glyph on both platforms.
            C(-1, true, WeatherCode.Condition.OVERCAST), C(4, true, WeatherCode.Condition.OVERCAST),
            C(100, false, WeatherCode.Condition.OVERCAST),
        )
        for (c in cases) {
            assertEquals("code ${c.code} isDay=${c.isDay}", c.expected,
                WeatherCode.condition(c.code, c.isDay))
        }
    }

    @Test
    fun headerTemp() {
        data class C(val celsius: Double, val fahrenheit: Boolean, val expected: String)
        val cases = listOf(
            C(24.0, false, "24°"), C(24.0, true, "75°"),
            C(24.5, false, "25°"), C(24.5, true, "76°"),
            C(0.0, false, "0°"), C(0.0, true, "32°"),
            C(-2.5, false, "-3°"), C(-2.5, true, "28°"),
            C(-20.0, true, "-4°"), C(37.7, false, "38°"),
        )
        for (c in cases) {
            assertEquals("${c.celsius}°C fahrenheit=${c.fahrenheit}", c.expected,
                WeatherCode.headerTemp(c.celsius, c.fahrenheit))
        }
    }
}
