package com.mova.analytics

import com.mova.analytics.FastingTimer.Answer
import com.mova.analytics.FastingTimer.Fast
import com.mova.analytics.FastingTimer.Line
import com.mova.analytics.FastingTimer.Status
import com.mova.analytics.FastingTimer.StopOutcome
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * Pins the fasting-timer pure twin against the Swift `StrandAnalytics.FastingTimer` twin BY
 * ORACLE: the expected block below is the verbatim stdout of `Tools/FastingOracle`
 * (`cd Tools/FastingOracle && swift run`) run against the same fixture spread. Regenerate the
 * literal from the Swift side; never edit it to make this pass. Spec 033 AC-01.
 */
class FastingSwiftOracleTest {

    private val start = 1_766_000_000L

    private fun fast(id: String, startTs: Long, endTs: Long? = null, targetMinutes: Long? = null,
                     mealAt: Long? = null, endAsked: Boolean = false) = Fast(
        id = id, deviceId = "mova-fasting", startTs = startTs, endTs = endTs,
        targetMinutes = targetMinutes, mealAt = mealAt, endAsked = endAsked,
        createdTs = startTs)

    private fun i(v: Long?): String = v?.toString() ?: "nil"

    private fun describe(tag: String, f: Fast?): String =
        f?.let {
            "$tag=id:${it.id},deviceId:${it.deviceId},startTs:${it.startTs},endTs:${i(it.endTs)}," +
                "targetMinutes:${i(it.targetMinutes)},mealAt:${i(it.mealAt)}," +
                "endAsked:${it.endAsked},createdTs:${it.createdTs}"
        } ?: "$tag=nil"

    private fun describe(tag: String, s: Status): String =
        "$tag=id:${s.id},startTs:${s.startTs},targetMinutes:${i(s.targetMinutes)}," +
            "elapsedSeconds:${s.elapsedSeconds},targetEndTs:${i(s.targetEndTs)}," +
            "remainingSeconds:${i(s.remainingSeconds)},targetReached:${s.targetReached}," +
            "elapsedText:${s.elapsedText},remainingText:${s.remainingText ?: "nil"}"

    private fun describe(tag: String, l: Line?): String =
        l?.let {
            "$tag=id:${it.id},startTs:${it.startTs},endTs:${it.endTs},seconds:${it.seconds}," +
                "durationText:${it.durationText}"
        } ?: "$tag=nil"

    private fun describe(tag: String, o: StopOutcome): String = when (o) {
        is StopOutcome.Dropped -> "$tag=dropped"
        is StopOutcome.None -> "$tag=none"
        is StopOutcome.Kept -> describe("$tag-kept", o.fast)
    }

    private fun describe(tag: String, a: Answer): String =
        describe("$tag-updated", a.updated) + "\n" + "$tag-stopAt=${i(a.stopAt)}"

    private fun actual(): String {
        val out = StringBuilder()

        // durationText
        for ((seconds, tag) in listOf(16 * 3600 + 10 * 60 + 59 to "16h10m", 45 * 60 to "45m",
                                      5 * 3600 + 5 * 60 to "5h05m", -10 to "neg")) {
            out.appendLine("durationText-$tag=${FastingTimer.durationText(seconds.toLong())}")
        }

        // status (no length)
        out.appendLine(describe("status-plain",
            FastingTimer.status(fast(id = "a", startTs = start), now = start + 3600)))

        // status (16 h length, before / at / past the end)
        val aimed = fast(id = "b", startTs = start, targetMinutes = 16 * 60)
        out.appendLine(describe("status-early", FastingTimer.status(aimed, now = start + 12 * 3600)))
        out.appendLine(describe("status-exact", FastingTimer.status(aimed, now = start + 16 * 3600)))
        out.appendLine(describe("status-late", FastingTimer.status(aimed, now = start + 17 * 3600)))

        // line
        out.appendLine(describe("line-kept", FastingTimer.line(fast(id = "c", startTs = start,
            endTs = start + 16 * 3600 + 600))))
        out.appendLine(describe("line-running", FastingTimer.line(fast(id = "d", startTs = start))))

        // endedRange
        for (days in listOf(0, 1, 2, 7)) {
            val (from, to) = FastingTimer.endedRange(now = start + 17 * 3600, days = days)
            out.appendLine("endedRange-$days=from:$from,to:$to")
        }

        // newFast (target normalization)
        out.appendLine(describe("newFast-960", FastingTimer.newFast(id = "e",
            deviceId = "mova-fasting", now = start, targetMinutes = 960)))
        out.appendLine(describe("newFast-nil", FastingTimer.newFast(id = "f",
            deviceId = "mova-fasting", now = start, targetMinutes = null)))
        out.appendLine(describe("newFast-neg", FastingTimer.newFast(id = "g",
            deviceId = "mova-fasting", now = start, targetMinutes = -5)))

        // stopping (kept / dropped / clamped-before-start)
        out.appendLine(describe("stopping-slip",
            FastingTimer.stopping(fast(id = "h", startTs = start), at = start + 30)))
        out.appendLine(describe("stopping-59",
            FastingTimer.stopping(fast(id = "h", startTs = start), at = start + 59)))
        out.appendLine(describe("stopping-60",
            FastingTimer.stopping(fast(id = "h", startTs = start), at = start + 60)))
        out.appendLine(describe("stopping-kept",
            FastingTimer.stopping(fast(id = "h", startTs = start, mealAt = start + 100),
                at = start + 16 * 3600 + 600)))
        out.appendLine(describe("stopping-before",
            FastingTimer.stopping(fast(id = "h", startTs = start), at = start - 500)))

        // notingMeal
        val running = fast(id = "i", startTs = start)
        out.appendLine(describe("noteMeal-before", FastingTimer.notingMeal(running,
            loggedAt = listOf(start - 600), now = start + 3600)))
        out.appendLine(describe("noteMeal-during", FastingTimer.notingMeal(running,
            loggedAt = listOf(start + 14 * 3600 + 60, start + 14 * 3600),
            now = start + 14 * 3600 + 120)))
        out.appendLine(describe("noteMeal-future-clamp", FastingTimer.notingMeal(running,
            loggedAt = listOf(start + 400), now = start + 360)))
        out.appendLine(describe("noteMeal-beyond-slack", FastingTimer.notingMeal(running,
            loggedAt = listOf(start + 800), now = start + 360)))
        out.appendLine(describe("noteMeal-asked", FastingTimer.notingMeal(
            fast(id = "i", startTs = start, endAsked = true),
            loggedAt = listOf(start + 600), now = start + 700)))
        out.appendLine(describe("noteMeal-noted", FastingTimer.notingMeal(
            fast(id = "i", startTs = start, mealAt = start + 100),
            loggedAt = listOf(start + 600), now = start + 700)))

        // asksToEnd
        out.appendLine("asksToEnd-running-nil=" +
            FastingTimer.asksToEnd(fast(id = "j", startTs = start)))
        out.appendLine("asksToEnd-pending=" +
            FastingTimer.asksToEnd(fast(id = "j", startTs = start, mealAt = start + 100)))
        out.appendLine("asksToEnd-asked=" +
            FastingTimer.asksToEnd(fast(id = "j", startTs = start, mealAt = start + 100,
                endAsked = true)))
        out.appendLine("asksToEnd-ended=" +
            FastingTimer.asksToEnd(fast(id = "j", startTs = start, endTs = start + 600,
                mealAt = start + 100)))

        // answering
        out.appendLine(describe("answer-keep", FastingTimer.answering(
            fast(id = "k", startTs = start, mealAt = start + 14 * 3600),
            endFast = false, now = start + 15 * 3600)))
        out.appendLine(describe("answer-end", FastingTimer.answering(
            fast(id = "k", startTs = start, mealAt = start + 14 * 3600),
            endFast = true, now = start + 15 * 3600)))
        out.appendLine(describe("answer-end-nomeal", FastingTimer.answering(
            fast(id = "k", startTs = start),
            endFast = true, now = start + 15 * 3600)))

        return out.toString()
    }

    // === Tools/FastingOracle stdout (verbatim — regenerate, never hand-edit) ===
    private val expected = """
durationText-16h10m=16 h 10
durationText-45m=0 h 45
durationText-5h05m=5 h 05
durationText-neg=0 h 00
status-plain=id:a,startTs:1766000000,targetMinutes:nil,elapsedSeconds:3600,targetEndTs:nil,remainingSeconds:nil,targetReached:false,elapsedText:1 h 00,remainingText:nil
status-early=id:b,startTs:1766000000,targetMinutes:960,elapsedSeconds:43200,targetEndTs:1766057600,remainingSeconds:14400,targetReached:false,elapsedText:12 h 00,remainingText:4 h 00
status-exact=id:b,startTs:1766000000,targetMinutes:960,elapsedSeconds:57600,targetEndTs:1766057600,remainingSeconds:0,targetReached:true,elapsedText:16 h 00,remainingText:nil
status-late=id:b,startTs:1766000000,targetMinutes:960,elapsedSeconds:61200,targetEndTs:1766057600,remainingSeconds:0,targetReached:true,elapsedText:17 h 00,remainingText:nil
line-kept=id:c,startTs:1766000000,endTs:1766058200,seconds:58200,durationText:16 h 10
line-running=nil
endedRange-0=from:1765974800,to:1766061200
endedRange-1=from:1765974800,to:1766061200
endedRange-2=from:1765888400,to:1766061200
endedRange-7=from:1765456400,to:1766061200
newFast-960=id:e,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:960,mealAt:nil,endAsked:false,createdTs:1766000000
newFast-nil=id:f,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:false,createdTs:1766000000
newFast-neg=id:g,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:false,createdTs:1766000000
stopping-slip=dropped
stopping-59=dropped
stopping-60-kept=id:h,deviceId:mova-fasting,startTs:1766000000,endTs:1766000060,targetMinutes:nil,mealAt:nil,endAsked:false,createdTs:1766000000
stopping-kept-kept=id:h,deviceId:mova-fasting,startTs:1766000000,endTs:1766058200,targetMinutes:nil,mealAt:nil,endAsked:false,createdTs:1766000000
stopping-before=dropped
noteMeal-before=nil
noteMeal-during=id:i,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:1766050400,endAsked:false,createdTs:1766000000
noteMeal-future-clamp=id:i,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:1766000360,endAsked:false,createdTs:1766000000
noteMeal-beyond-slack=nil
noteMeal-asked=nil
noteMeal-noted=nil
asksToEnd-running-nil=false
asksToEnd-pending=true
asksToEnd-asked=false
asksToEnd-ended=false
answer-keep-updated=id:k,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:true,createdTs:1766000000
answer-keep-stopAt=nil
answer-end-updated=id:k,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:true,createdTs:1766000000
answer-end-stopAt=1766050400
answer-end-nomeal-updated=id:k,deviceId:mova-fasting,startTs:1766000000,endTs:nil,targetMinutes:nil,mealAt:nil,endAsked:true,createdTs:1766000000
answer-end-nomeal-stopAt=1766054000
    """.trimIndent() + "\n"

    @Test
    fun fastingTimerMatchesTheSwiftOracle() {
        assertEquals(expected, actual())
    }
}
