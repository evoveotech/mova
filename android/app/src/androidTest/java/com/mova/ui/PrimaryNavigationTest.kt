package com.mova.ui

import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.StateRestorationTester
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.navigation.NavHostController
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.rememberNavController
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class PrimaryNavigationTest {
    @get:Rule
    val composeRule = createComposeRule()

    private lateinit var nav: NavHostController

    @Composable
    private fun TestGraph() {
        nav = rememberNavController()
        NavHost(nav, startDestination = Destination.Today.route) {
            (primaryTabs.map { it.dest } + listOf(
                Destination.More, Destination.Sleep, Destination.SmartAlarm, Destination.VitalSignsDetail,
            )).forEach { destination ->
                composable(destination.route) { Text(destination.name) }
            }
        }
    }

    @Test
    fun primaryBranchesSurviveSwitchingAndSavedStateRecreation() {
        val restoration = StateRestorationTester(composeRule)
        restoration.setContent { TestGraph() }
        composeRule.onNodeWithText("Today").assertIsDisplayed()

        composeRule.runOnIdle {
            nav.navigate("vital_detail/rhr")
            nav.switchPrimaryTab(Destination.Today.route, Destination.HealthHome.route)
            nav.navigate(Destination.Sleep.route)
            nav.navigate(Destination.SmartAlarm.route)
            nav.switchPrimaryTab(Destination.HealthHome.route, Destination.Trends.route)
        }

        restoration.emulateSavedInstanceStateRestore()
        composeRule.onNodeWithText("Trends").assertIsDisplayed()
        composeRule.runOnIdle {
            nav.switchPrimaryTab(Destination.Trends.route, Destination.Today.route)
            assertEquals("rhr", nav.currentBackStackEntry?.arguments?.getString("key"))
            nav.switchPrimaryTab(Destination.Today.route, Destination.HealthHome.route)
            assertEquals(Destination.SmartAlarm.route, nav.currentDestination?.route)
            nav.popBackStack()
            assertEquals(Destination.Sleep.route, nav.currentDestination?.route)
            nav.popBackStack(Destination.HealthHome.route, inclusive = false)
            assertEquals(Destination.HealthHome.route, nav.currentDestination?.route)
        }
    }

    @Test
    fun contextualWorkoutDoesNotReplaceTheSavedWorkoutTab() {
        composeRule.setContent { TestGraph() }
        composeRule.runOnIdle {
            nav.switchPrimaryTab(Destination.Today.route, Destination.Workouts.route)
            nav.navigate("vital_detail/strain")
            nav.switchPrimaryTab(Destination.Workouts.route, Destination.Today.route)
            nav.navigate(Destination.More.route)
            nav.navigate(Destination.Workouts.route)
            nav.switchPrimaryTab(Destination.Today.route, Destination.Workouts.route)
            assertEquals("strain", nav.currentBackStackEntry?.arguments?.getString("key"))
            nav.switchPrimaryTab(Destination.Workouts.route, Destination.Today.route)
            assertEquals(Destination.Workouts.route, nav.currentDestination?.route)
            nav.popBackStack()
            assertEquals(Destination.More.route, nav.currentDestination?.route)
        }
    }

    @Test
    fun healthKeepsHydrationOptInAndOpensBothVitalDestinations() {
        val hydrationEnabled = mutableStateOf(false)
        val opened = mutableListOf<Destination>()
        composeRule.setContent {
            MovaTheme {
                HealthNavigationScreen(hydrationEnabled.value, onSelect = { opened += it })
            }
        }
        composeRule.onNodeWithText("Settings").performClick()
        composeRule.onNodeWithText("Sleep").performClick()
        composeRule.onNodeWithText("Stress").performClick()
        composeRule.onNodeWithText("Vital Signs").performScrollTo().performClick()
        composeRule.onNodeWithText("Health Monitor").performScrollTo().performClick()
        composeRule.runOnIdle { hydrationEnabled.value = true }
        composeRule.onNodeWithText("Settings").assertDoesNotExist()
        composeRule.onNodeWithText("Hydration").performScrollTo().performClick()
        composeRule.runOnIdle {
            assertEquals(
                listOf(
                    Destination.Settings,
                    Destination.Sleep,
                    Destination.Stress,
                    Destination.VitalSigns,
                    Destination.Health,
                    Destination.Hydration,
                ),
                opened,
            )
        }
    }

    @Test
    fun coachAvailabilityDoesNotHideTheOtherTodayActions() {
        val coachEnabled = mutableStateOf(false)
        composeRule.setContent {
            MovaTheme {
                TodayNavigationActions(coachEnabled.value, onCoach = {}, onInsights = {}, onMore = {})
            }
        }
        composeRule.onNodeWithText("Coach").assertDoesNotExist()
        composeRule.onNodeWithText("Insights").assertIsDisplayed()
        composeRule.onNodeWithText("More").assertIsDisplayed()
        composeRule.runOnIdle { coachEnabled.value = true }
        composeRule.onNodeWithText("Coach").assertIsDisplayed()
    }
}
