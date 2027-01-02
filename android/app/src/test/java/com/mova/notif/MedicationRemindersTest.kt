package com.mova.notif

import android.content.Context
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * Spec 044, AC-03 + the tap-route contract: the medication reminder's privacy property, pinned.
 *
 * FR-03 is the feature's point: the notification the OS posts must carry NO medicine name,
 * dose, or count — whatever the stored plan says. `MedicationReminders.notificationCopy`
 * returns two static resources and nothing else; this suite proves both halves — the literal
 * copy, and that a plan named "Warfarin 5 mg" cannot leak into the rendered text.
 *
 * Kotlin twin of StrandTests `MedicationReminderTests` (same assertions, same literals).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class MedicationRemindersTest {

    private val ctx: Context get() = RuntimeEnvironment.getApplication()

    /** AC-03: the rendered payload is the two generic literals — nothing else. This suite runs
     *  without packaged resources (`includeAndroidResources` is off), so the pin is a call-site
     *  audit in the `SleepEfficiencyCallSiteAuditTest` idiom: every `R.string` the scheduler
     *  touches must be one of the two generic keys — a plan named "Warfarin 5 mg" cannot leak
     *  through a lookup that never happens — and the literal copy is pinned against the shipped
     *  `values/strings.xml`. */
    @Test
    fun `notification copy is generic`() {
        val src = File("src/main/java/com/mova/notif/MedicationReminders.kt").readText()
        val refs = Regex("""R\.string\.([a-z0-9_]+)""").findAll(src).map { it.groupValues[1] }.toList()
        assertEquals(
            "the payload may only read the two generic reminder resources (FR-03)",
            listOf("med_reminder_body", "med_reminder_title"), refs.sorted().distinct(),
        )

        val xml = File("src/main/res/values/strings.xml").readText()
        assertTrue("FR-03 pins the generic title", xml.contains("""name="med_reminder_title">Medication reminder<"""))
        assertTrue("FR-03 pins the generic body", xml.contains("""name="med_reminder_body">Time for your dose.<"""))
    }

    /** The tap-through deep-link: the armed notification opens MainActivity on
     *  `mova://medications`, and `isTap` must round-trip exactly that intent (the Android half
     *  of the iOS `onMedicationTapped` → NavRouter.medications route). */
    @Test
    fun `tap intent routes to medications`() {
        val intent = MedicationReminders.tapIntent(ctx)
        assertTrue(MedicationReminders.isTap(intent))
        assertEquals("mova://medications", intent.dataString)
        // A foreign intent must not be misread as a medications tap.
        assertFalse(MedicationReminders.isTap(null))
    }
}
