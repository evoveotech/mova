package com.mova.analytics

import com.mova.analytics.FoodLog.MealKind
import java.time.Instant
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.ZonedDateTime
import java.util.Locale
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Pins the food-log pure twins (`LogicalDay`, `DayKeyNumbers`, `FoodLog`) against the Swift
 * `StrandAnalytics` twins BY ORACLE: the expected lines below are the verbatim stdout of
 * `Tools/FoodOracle` (`cd Tools/FoodOracle && swift run`) run against the same fixture spread.
 * Regenerate the literal from the Swift side; never edit it to make this pass. Spec 032 AC-02.
 */
class FoodSwiftOracleTest {

    private val gmt: ZoneId = ZoneOffset.UTC
    private val ny: ZoneId = ZoneId.of("America/New_York")

    private fun at(y: Int, mo: Int, d: Int, h: Int = 12, mi: Int = 0,
                   zone: ZoneId = gmt): Instant =
        ZonedDateTime.of(y, mo, d, h, mi, 0, 0, zone).toInstant()

    private fun epoch(d: Instant?): String =
        d?.let { String.format(Locale.US, "%.0f", it.epochSecond.toDouble()) } ?: "nil"
    private fun f(v: Double): String = String.format(Locale.US, "%.6f", v)
    private fun f(v: Double?): String = v?.let { String.format(Locale.US, "%.6f", it) } ?: "nil"

    private fun keyOf(d: Instant, zone: ZoneId): String =
        d.atZone(zone).toLocalDate().toString()

    private fun entry(id: String, y: Int, mo: Int, d: Int, h: Int, mi: Int,
                      meal: String? = null, kcal: Double = 100.0, createdAt: Long = 1,
                      proteinG: Double? = null, carbsG: Double? = null,
                      fatG: Double? = null) = FoodLog.Entry(
        id = id, deviceId = "mova-food",
        loggedAt = at(y, mo, d, h, mi).epochSecond,
        day = "2026-12-28", meal = meal, name = id, kcal = kcal,
        proteinG = proteinG, carbsG = carbsG, fatG = fatG,
        note = null, origin = "quick", createdAt = createdAt, updatedAt = createdAt)

    private fun describeMeals(entries: List<FoodLog.Entry>): String =
        FoodLog.meals(entries, gmt).joinToString("|") {
            "${it.kind.storageToken}[${it.entries.joinToString("+") { e -> e.id }}]=" +
                "${f(it.totals.kcal)},${f(it.totals.proteinG)}," +
                "${f(it.totals.carbsG)},${f(it.totals.fatG)}"
        }

    private fun describeMealsKindOnly(entries: List<FoodLog.Entry>): String =
        FoodLog.meals(entries, gmt).joinToString("|") {
            "${it.kind.storageToken}[${it.entries.joinToString("+") { e -> e.id }}]"
        }

    private fun actual(): String {
        val out = StringBuilder()

        // LogicalDay.key across the 04:00 boundary (GMT)
        for ((h, mi) in listOf(0 to 30, 3 to 59, 4 to 0, 4 to 30, 12 to 0, 23 to 59)) {
            out.appendLine("key-${h}h${String.format(Locale.US, "%02d", mi)}m=" +
                LogicalDay.key(at(2026, 12, 28, h, mi), zone = gmt))
        }

        // DST spread (America/New_York: spring forward 2026-03-08, fall back 2026-11-01)
        for ((y, mo, d, h, mi, tag) in listOf(
            Tuple6(2026, 3, 8, 1, 30, "spring-before"),
            Tuple6(2026, 3, 8, 3, 30, "spring-after"),
            Tuple6(2026, 3, 8, 4, 30, "spring-newday"),
            Tuple6(2026, 11, 1, 1, 30, "fall-before"),
            Tuple6(2026, 11, 1, 4, 30, "fall-newday"),
        )) {
            out.appendLine("key-dst-$tag=" + LogicalDay.key(at(y, mo, d, h, mi, ny), zone = ny))
        }

        // moment(onDay:timeOf:)
        out.appendLine("moment-1340=" + epoch(LogicalDay.moment("2026-12-28",
            at(2026, 12, 1, 13, 40), gmt)))
        out.appendLine("moment-0100=" + epoch(LogicalDay.moment("2026-12-28",
            at(2026, 12, 1, 1, 0), gmt)))
        out.appendLine("moment-0359=" + epoch(LogicalDay.moment("2026-12-28",
            at(2026, 12, 1, 3, 59), gmt)))
        out.appendLine("moment-0400=" + epoch(LogicalDay.moment("2026-12-28",
            at(2026, 12, 1, 4, 0), gmt)))
        out.appendLine("moment-badkey=" + epoch(LogicalDay.moment("2026-02-30",
            at(2026, 12, 1, 13, 40), gmt)))
        out.appendLine("moment-shortkey=" + epoch(LogicalDay.moment("2026-2-8",
            at(2026, 12, 1, 13, 40), gmt)))

        // DayKeyNumbers.of
        for (key in listOf("2026-12-28", "2026-02-29", "2024-02-29", "2026-13-01", "2026-00-10",
            "2026-12-32", "2026-2-8", "2026-121-28", "abc", "2026-12", "", "2026-12-28x",
            "2026--28", "0999-01-31")) {
            out.appendLine("daynum-$key=" + DayKeyNumbers.of(key).joinToString(";"))
        }

        // MealKind.around
        for ((h, mi) in listOf(3 to 59, 4 to 0, 9 to 15, 10 to 29, 10 to 30, 10 to 59, 11 to 0,
            14 to 59, 15 to 0, 17 to 0, 21 to 59, 22 to 0, 23 to 30, 0 to 15)) {
            val label = String.format(Locale.US, "%02d%02d", h, mi)
            out.appendLine("meal-$label=" +
                MealKind.around(at(2026, 12, 28, h, mi), gmt).storageToken)
        }

        // meals() grouping
        val gapJoin = listOf(
            entry("a", 2026, 12, 28, 9, 0, kcal = 200.0, proteinG = 10.0),
            entry("b", 2026, 12, 28, 9, 40, kcal = 300.0, carbsG = 40.0),
            entry("c", 2026, 12, 28, 10, 30, kcal = 50.0))
        out.appendLine("meals-gapjoin=" + describeMeals(gapJoin))

        val pickedJoin = listOf(
            entry("a", 2026, 12, 28, 9, 0, meal = "lunch"),
            entry("b", 2026, 12, 28, 12, 0, meal = "lunch"),
            entry("c", 2026, 12, 28, 12, 10, meal = "dinner"))
        out.appendLine("meals-pickedjoin=" + describeMealsKindOnly(pickedJoin))

        val pickedVsUnpicked = listOf(
            entry("a", 2026, 12, 28, 9, 0),
            entry("b", 2026, 12, 28, 9, 10, meal = "breakfast"),
            entry("c", 2026, 12, 28, 9, 20))
        out.appendLine("meals-mixed=" + describeMealsKindOnly(pickedVsUnpicked))

        val unordered = listOf(
            entry("c", 2026, 12, 28, 13, 0, createdAt = 3),
            entry("a", 2026, 12, 28, 12, 0, createdAt = 1),
            entry("b", 2026, 12, 28, 12, 30, createdAt = 2))
        out.appendLine("meals-unordered=" + describeMealsKindOnly(unordered))

        // FoodTotals.sum
        val sumAll = FoodLog.FoodTotals.sum(listOf(
            entry("a", 2026, 12, 28, 9, 0, kcal = 240.0,
                  proteinG = 12.0, carbsG = 30.0, fatG = 8.0),
            entry("b", 2026, 12, 28, 13, 0, kcal = 600.0),
            entry("c", 2026, 12, 28, 20, 0, kcal = 0.0)))
        out.appendLine("sum-mixed=${f(sumAll.kcal)},${f(sumAll.proteinG)}," +
            "${f(sumAll.carbsG)},${f(sumAll.fatG)}")

        // quickEntry / edited
        val quick = FoodLog.quickEntry(name = "Canteen", kcal = 600.0,
            at = at(2026, 12, 28, 0, 30), note = "off-menu",
            deviceId = "mova-food", id = "q1",
            now = at(2026, 12, 28, 15, 0), zone = gmt)
        out.appendLine("quick=${quick.id},${quick.day},${quick.loggedAt},${f(quick.kcal)}," +
            "${quick.meal ?: "nil"},${quick.note ?: "nil"},${quick.origin},${quick.createdAt}")

        val moved = FoodLog.edited(quick, at = at(2026, 12, 29, 3, 30),
            now = at(2026, 12, 29, 8, 0), zone = gmt)
        out.appendLine("edited-moved=${moved.day},${moved.loggedAt}," +
            "${moved.updatedAt},${moved.createdAt}")
        val cleared = FoodLog.edited(quick, meal = FieldEdit.Write(MealKind.LUNCH),
            note = FieldEdit.Write(null), now = at(2026, 12, 29, 8, 0), zone = gmt)
        out.appendLine("edited-cleared=${cleared.note ?: "nil"}," +
            "${cleared.meal ?: "nil"},${cleared.day}")
        val untouched = FoodLog.edited(quick, now = at(2026, 12, 29, 8, 0), zone = gmt)
        out.appendLine("edited-keep=${untouched.day},${untouched.meal ?: "nil"}," +
            "${untouched.note ?: "nil"}")

        return out.toString()
    }

    private data class Tuple6(val y: Int, val mo: Int, val d: Int, val h: Int, val mi: Int,
                              val tag: String)

    @Test
    fun foodTwinsMatchSwiftOracle() {
        val expected = """
key-0h30m=2026-12-27
key-3h59m=2026-12-27
key-4h00m=2026-12-28
key-4h30m=2026-12-28
key-12h00m=2026-12-28
key-23h59m=2026-12-28
key-dst-spring-before=2026-03-07
key-dst-spring-after=2026-03-07
key-dst-spring-newday=2026-03-08
key-dst-fall-before=2026-10-31
key-dst-fall-newday=2026-11-01
moment-1340=1798465200
moment-0100=1798506000
moment-0359=1798516740
moment-0400=1798430400
moment-badkey=nil
moment-shortkey=1770558000
daynum-2026-12-28=2026;12;28
daynum-2026-02-29=
daynum-2024-02-29=2024;2;29
daynum-2026-13-01=
daynum-2026-00-10=
daynum-2026-12-32=
daynum-2026-2-8=2026;2;8
daynum-2026-121-28=
daynum-abc=
daynum-2026-12=
daynum-=
daynum-2026-12-28x=
daynum-2026--28=
daynum-0999-01-31=999;1;31
meal-0359=snack
meal-0400=breakfast
meal-0915=breakfast
meal-1029=breakfast
meal-1030=snack
meal-1059=snack
meal-1100=lunch
meal-1459=lunch
meal-1500=snack
meal-1700=dinner
meal-2159=dinner
meal-2200=snack
meal-2330=snack
meal-0015=snack
meals-gapjoin=breakfast[a+b]=500.000000,10.000000,40.000000,nil|snack[c]=50.000000,nil,nil,nil
meals-pickedjoin=lunch[a+b]|dinner[c]
meals-mixed=breakfast[a]|breakfast[b]|breakfast[c]
meals-unordered=lunch[a+b+c]
sum-mixed=840.000000,12.000000,30.000000,8.000000
quick=q1,2026-12-27,1798417800,600.000000,nil,off-menu,quick,1798470000
edited-moved=2026-12-28,1798515000,1798531200,1798470000
edited-cleared=nil,lunch,2026-12-27
edited-keep=2026-12-27,nil,off-menu
""".trimIndent() + "\n"
        assertEquals(expected, actual())
    }
}
