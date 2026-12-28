package com.mova.ui

import com.mova.R
import com.mova.analytics.Spo2EmptyReason
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * The reason-coded SpO₂ tile caption must say WHY the field is empty, and every reason must land on
 * a real string resource — `vitalsFor`/`latestVitals` resolve through `MovaApplication`, so the
 * branch table is the part a JVM test can pin ([spo2EmptyCaptionRes] exists for exactly that, same
 * as its sibling [spo2MissingCaptionRes]).
 *
 * Byte-parity twin of the Swift `Spo2EmptyCopy.caption` in Strand/Screens/Spo2EmptyCopy.swift —
 * the reason → wording mapping must match word-for-word across platforms.
 */
class Spo2EmptyCaptionTest {

    @Test fun strapCannotReportNamesTheMissingMeasurement() {
        assertEquals(
            R.string.l10n_health_screen_not_measured_by_this_strap_3057601f,
            spo2EmptyCaptionRes(Spo2EmptyReason.STRAP_CANNOT_REPORT),
        )
    }

    @Test fun estimateAvailableOffNamesTheSwitch() {
        assertEquals(
            R.string.l10n_health_screen_strap_estimate_available_enable_in_settings_9cb45ddb,
            spo2EmptyCaptionRes(Spo2EmptyReason.ESTIMATE_AVAILABLE_OFF),
        )
    }

    @Test fun estimateOnNoReadingKeepsTheExistingLine() {
        assertEquals(
            R.string.spo2_toggle_on_no_data,
            spo2EmptyCaptionRes(Spo2EmptyReason.ESTIMATE_ON_NO_READING),
        )
    }

    @Test fun genericKeepsTheNeutralImportLine() {
        assertEquals(
            R.string.l10n_health_screen_no_spo_import_or_health_value_408f8c55,
            spo2EmptyCaptionRes(Spo2EmptyReason.GENERIC),
        )
    }

    /** The four reasons must read as four distinguishable states (save the intentional reuse). */
    @Test fun theReasonCaptionsAreDistinct() {
        val res = Spo2EmptyReason.entries.map { spo2EmptyCaptionRes(it) }.toSet()
        assertEquals("each reason must land on its own wording", 4, res.size)
    }

    // --- cross-platform wording parity (same pattern as Spo2MissingCaptionTest) ---

    private fun repoRoot(): File {
        val userDir = File(System.getProperty("user.dir") ?: ".")
        val candidates = listOf(userDir, File(userDir, ".."), File(userDir, "../.."))
        val found = candidates.firstOrNull { File(it, "Strand/Resources/Localizable.xcstrings").isFile }
        assertNotNull(
            "repo root not found from user.dir=$userDir — this guard cannot run, and a skip reads as a " +
                "pass. Add this host's working dir rather than letting it slide.",
            found,
        )
        return found!!
    }

    /**
     * The new captions must carry the SAME English text on both platforms — Apple resolves them via
     * `String(localized:)` in `Spo2EmptyCopy`, Android via these resources; reading both catalogues
     * is the only check available without running a device.
     */
    @Test
    fun theNewCaptionsMatchTheSwiftCatalogueWordForWord() {
        val root = repoRoot()
        val androidXml = File(root, "android/app/src/main/res/values/strings.xml").readText()
        val xcstrings = File(root, "Strand/Resources/Localizable.xcstrings").readText()

        val expected = mapOf(
            "l10n_health_screen_not_measured_by_this_strap_3057601f" to "Not measured by this strap",
            "l10n_health_screen_strap_estimate_available_enable_in_settings_9cb45ddb" to
                "Strap estimate available — enable in Settings",
            "l10n_health_screen_not_carried_by_this_device_c6f5c653" to "Not carried by this device",
        )
        for ((key, en) in expected) {
            assertTrue(
                "Android is missing $key -> \"$en\"",
                androidXml.contains("<string name=\"$key\">$en</string>"),
            )
            assertTrue(
                "the Swift catalogue has no entry for \"$en\" — the twin captions have drifted apart",
                xcstrings.contains("\"$en\""),
            )
        }
    }

    /**
     * Every new caption must be translated everywhere its siblings are — the whole point of the
     * reason-coded captions is that a non-English user gets the real cause, not English fallback
     * text on precisely the tile that used to confuse them.
     */
    @Test
    fun theNewCaptionsAreTranslatedInEveryLocale() {
        val root = File(repoRoot(), "android/app/src/main/res")
        val locales = root.listFiles { f: File -> f.isDirectory && f.name.startsWith("values-") }
            ?.filterNot { it.name.matches(Regex("values-(night|v\\d+|land|sw\\d+.*)")) }
            ?.filter { File(it, "strings.xml").isFile }
            ?: emptyList()
        assertTrue("no locale dirs found — the census is looking in the wrong place", locales.isNotEmpty())

        val keys = listOf(
            "l10n_health_screen_not_measured_by_this_strap_3057601f",
            "l10n_health_screen_strap_estimate_available_enable_in_settings_9cb45ddb",
            "l10n_health_screen_not_carried_by_this_device_c6f5c653",
        )
        val missing = locales.flatMap { dir ->
            val xml = File(dir, "strings.xml").readText()
            keys.filterNot { xml.contains(it) }.map { "${dir.name}:$it" }
        }
        assertEquals("locales missing the new captions: $missing", emptyList<String>(), missing)
    }
}
