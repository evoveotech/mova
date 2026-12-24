package com.mova.ui

import android.content.ContextWrapper
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.mova.analytics.ReadinessEngine.Evidence.MetricVsBaseline
import com.mova.analytics.ReadinessEngine.MetricUnit
import com.mova.analytics.recommendation.DailyRecommendations.Night
import com.mova.analytics.recommendation.DailyRecommendations.Result
import com.mova.data.RecommendationSnapshot
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.file.Files
import java.time.Instant
import java.time.LocalDate

@RunWith(AndroidJUnit4::class)
class DailyGuidanceCardTest {
    @get:Rule
    val compose = createComposeRule()

    private val date = LocalDate.parse("2026-12-11")
    private val night = Night(
        "my-whoop",
        date,
        Instant.parse("2026-12-10T23:00:00Z"),
        Instant.parse("2026-12-11T07:00:00Z"),
        420.0,
        480.0,
        32.0,
        72,
    )

    @Test
    fun sleepShowsEvidenceAndOpensExistingDetail() {
        var taps = 0
        compose.setContent {
            MovaTheme(AppearanceMode.DARK) {
                DailyGuidanceCard(Result.SleepOpportunity(night), { taps++ }, {})
            }
        }
        compose.onNodeWithText("Consider allowing more time for sleep tonight.").assertIsDisplayed()
        compose.onNodeWithText("7h 0m asleep", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Both are estimates.", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Open Sleep").performClick()
        compose.runOnIdle { assertEquals(1, taps) }
    }

    @Test
    fun activityShowsBothPersonalReferencesAndOpensReadiness() {
        var taps = 0
        val result = Result.ActivityCheckIn(
            night,
            date.minusDays(30),
            date.minusDays(1),
            MetricVsBaseline(32.0, 60.0, 0, MetricUnit.MS),
            MetricVsBaseline(72.0, 52.0, 0, MetricUnit.BPM),
        )
        compose.setContent {
            MovaTheme(AppearanceMode.LIGHT) {
                DailyGuidanceCard(result, {}, { taps++ })
            }
        }
        compose.onNodeWithText("HRV 32 ms vs 60 ms", substring = true).assertIsDisplayed()
        compose.onNodeWithText("72 bpm vs 52 bpm", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Wearable readings can vary.", substring = true).assertIsDisplayed()
        compose.onNodeWithText("Open Charge breakdown").performClick()
        compose.runOnIdle { assertEquals(1, taps) }
    }

    @Test
    fun unavailableExplainsMissingEvidenceAndNoMatchOmitsIt() {
        val state = mutableStateOf<Result>(Result.Insufficient)
        compose.setContent {
            MovaTheme(AppearanceMode.DARK) {
                DailyGuidanceCard(state.value, {}, {})
            }
        }
        val empty = compose.onNodeWithText("Not enough recent data for daily guidance")
        empty.assertIsDisplayed()
        compose.onNodeWithText("Open Sleep").assertDoesNotExist()
        compose.runOnIdle { state.value = Result.NoMatch }
        empty.assertDoesNotExist()
    }

    @Test
    fun privateEvidenceRoundTripsAndInvalidates() {
        val app = InstrumentationRegistry.getInstrumentation().targetContext
        val directory = Files.createTempDirectory(app.cacheDir.toPath(), "guidance-fixture").toFile()
        val context = object : ContextWrapper(app) {
            override fun getNoBackupFilesDir(): File = directory
        }
        try {
            RecommendationSnapshot.replace(context, listOf(night))
            assertEquals(listOf(night), RecommendationSnapshot.read(context))
            val revision = requireNotNull(RecommendationSnapshot.clear(context))
            RecommendationSnapshot.clear(context)
            RecommendationSnapshot.replace(context, listOf(night), expectedRevision = revision)
            assertEquals(emptyList<Night>(), RecommendationSnapshot.read(context))
        } finally {
            File(directory, "daily-recommendation-evidence.json").delete()
            directory.delete()
        }
    }
}
