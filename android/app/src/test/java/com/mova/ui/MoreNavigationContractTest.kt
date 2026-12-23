package com.mova.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/**
 * Pins the Android More-page navigation contract. More is a real NavHost destination, so each row must
 * push its destination onto the current stack. Treating a row like a bottom-tab switch pops More back to
 * Today before opening the destination, which makes Android Back skip More entirely.
 *
 * This source audit is deliberately paired with the existing navigation wiring: it proves every generated
 * [MoreRow] still flows through the shared push callback while the actual bottom bar retains the separate
 * top-level state-save/restore policy. It follows the source-locating pattern used by
 * [ResolvedSeriesCallSiteAuditTest].
 */
class MoreNavigationContractTest {

    /** Locate AppRoot.kt from Gradle, IDE, or repository-root test working directories. */
    private fun appRootSource(): File {
        val userDir = File(System.getProperty("user.dir") ?: ".")
        return listOf(
            File(userDir, "src/main/java/com/mova/ui/AppRoot.kt"),
            File(userDir, "app/src/main/java/com/mova/ui/AppRoot.kt"),
            File(userDir, "android/app/src/main/java/com/mova/ui/AppRoot.kt"),
        ).first { it.isFile }
    }

    @Test
    fun moreRowsPushSoBackReturnsToMore() {
        val source = appRootSource().readText().replace(Regex("""\s+"""), " ")
        assertTrue(source.contains("MoreScreen(onNavigate = { nav.navigate(it) })"))
        assertTrue(source.contains("MoreRow(dest = dest, onClick = { onNavigate(dest.route) })"))
        assertTrue(drawerGroups.any { Destination.Workouts in it.items })
    }

    @Test
    fun goalsRemainReachableFromMore() {
        assertTrue(drawerGroups.any { Destination.Goals in it.items })
    }

    @Test
    fun eachDestinationHasExactlyOneRegisteredScreen() {
        val pattern = Regex("""composable\(Destination\.(\w+)\.route\)""")
        val registered = pattern.findAll(appRootSource().readText()).map { it.groupValues[1] }.sorted().toList()
        assertEquals(Destination.entries.map { it.name }.sorted(), registered)
    }
}
