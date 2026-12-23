package com.mova.sync

import android.content.Context
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment

/**
 * Provider persistence for the unified-profile spec (§3.1): the linked sign-in
 * providers are cached beside the tokens under `auth_providers` (comma-joined)
 * so the provider chip renders offline. Cleared with the rest of the session
 * on logout.
 */
@RunWith(RobolectricTestRunner::class)
class SyncAuthManagerProvidersTest {

    private val ctx: Context get() = RuntimeEnvironment.getApplication()

    @Test
    fun `providers round-trip comma-joined`() {
        val auth = SyncAuthManager(ctx)
        auth.clear()
        assertEquals(emptyList<String>(), auth.authProviders)

        auth.authProviders = listOf("google")
        assertEquals(listOf("google"), SyncAuthManager(ctx).authProviders)

        auth.authProviders = listOf("google", "apple")
        assertEquals(listOf("google", "apple"), SyncAuthManager(ctx).authProviders)
    }

    @Test
    fun `email auth writes empty providers and logout clears them`() {
        val auth = SyncAuthManager(ctx)
        auth.clear()
        auth.authProviders = emptyList()          // the email sign-in path writes this
        assertEquals(emptyList<String>(), auth.authProviders)

        auth.authProviders = listOf("apple")
        assertEquals(listOf("apple"), auth.authProviders)
        auth.clear()                               // logout wipes the whole session
        assertEquals(emptyList<String>(), SyncAuthManager(ctx).authProviders)
    }
}
