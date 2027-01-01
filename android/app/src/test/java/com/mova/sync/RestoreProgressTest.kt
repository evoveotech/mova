package com.mova.sync

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Spec-037 unit tests on the Kotlin twin: the shared drain snapshot
 * (begin/advance/finish round-trip over an in-memory SharedPreferences — no
 * Robolectric, the `ProfileStoreAgeMigrationTest` precedent) plus the phase
 * classifier — the same case table as `StrandTests/RestoreProgressTests`,
 * since identical inputs must classify identically on both platforms.
 */
class RestoreProgressTest {

    // MARK: - RestoreProgressStore

    private fun freshStore() = RestoreProgressStore(FakeSharedPreferences())

    @Test
    fun `store begin advance finish round trips`() {
        val store = freshStore()
        assertEquals(RestoreSnapshot.EMPTY, store.snapshot())

        store.begin(expected = 1000)
        var s = store.snapshot()
        assertTrue(s.active)
        assertEquals(0, s.pulled)
        assertEquals(1000, s.expected)
        assertTrue(s.updatedAtMs > 0)
        assertEquals(0, s.finishedAtMs)

        store.advance(250)
        store.advance(250)
        s = store.snapshot()
        assertEquals(500, s.pulled)

        store.finish(pulled = 500, errorCount = 2, firstError = "pull:hr_sample:HTTP 500")
        s = store.snapshot()
        assertFalse(s.active)
        assertEquals(500, s.lastPulled)
        assertEquals(2, s.lastErrorCount)
        assertEquals("pull:hr_sample:HTTP 500", s.lastError)
        assertTrue(s.finishedAtMs > 0)
        // The drained counts stay readable after finish — the UI may still show them.
        assertEquals(500, s.pulled)
        assertEquals(1000, s.expected)
    }

    @Test
    fun `store clear wipes everything`() {
        val store = freshStore()
        store.begin(expected = 10)
        store.advance(5)
        store.finish(pulled = 5, errorCount = 0, firstError = null)
        store.clear()
        assertEquals(RestoreSnapshot.EMPTY, store.snapshot())
    }

    // MARK: - Classifier (mirrored case table)

    private fun classify(
        s: RestoreSnapshot,
        now: Long = 10_000_000,
        since: Long = 5_000_000,
    ) = RestoreProgressClassifier.classify(s, now, since)

    @Test
    fun `classifier case table`() {
        // Idle: nothing ever ran.
        assertEquals(RestorePhase.Idle, classify(RestoreSnapshot.EMPTY))

        // Running with a real expected → determinate.
        assertEquals(
            RestorePhase.Running(pulled = 40, expected = 100),
            classify(RestoreSnapshot(active = true, pulled = 40, expected = 100, updatedAtMs = 9_990_000)),
        )

        // Running with expected=0 → indeterminate (status fetch failed).
        assertEquals(
            RestorePhase.Running(pulled = 7, expected = 0),
            classify(RestoreSnapshot(active = true, pulled = 7, expected = 0, updatedAtMs = 9_990_000)),
        )

        // Stale active: a dead pass's flag must not pin the UI on running.
        assertEquals(
            RestorePhase.Idle,
            classify(RestoreSnapshot(active = true, pulled = 7, expected = 100, updatedAtMs = 9_000_000)),
        )

        // Done with rows: pass finished after the surface appeared.
        assertEquals(
            RestorePhase.Done(pulled = 1234, errorCount = 0),
            classify(RestoreSnapshot(finishedAtMs = 8_000_000, lastPulled = 1234, lastErrorCount = 0)),
        )

        // Done with partial errors — honest "N table errors" branch.
        assertEquals(
            RestorePhase.Done(pulled = 1234, errorCount = 2),
            classify(RestoreSnapshot(finishedAtMs = 8_000_000, lastPulled = 1234, lastErrorCount = 2)),
        )

        // Zero rows pulled, no errors → done(0,0): the "starts your history"
        // branch, NOT a failure.
        assertEquals(
            RestorePhase.Done(pulled = 0, errorCount = 0),
            classify(RestoreSnapshot(finishedAtMs = 8_000_000, lastPulled = 0, lastErrorCount = 0)),
        )

        // Zero rows pulled WITH errors → failed (server unreachable for the
        // whole drain).
        assertEquals(
            RestorePhase.Failed(message = "pull:hr_sample:HTTP 503"),
            classify(RestoreSnapshot(finishedAtMs = 8_000_000, lastPulled = 0,
                lastErrorCount = 41, lastError = "pull:hr_sample:HTTP 503")),
        )

        // A completion BEFORE the surface appeared is not this restore.
        assertEquals(
            RestorePhase.Idle,
            classify(RestoreSnapshot(finishedAtMs = 4_000_000, lastPulled = 999, lastErrorCount = 0)),
        )

        // Active outranks a stale finished record (retry running now).
        assertEquals(
            RestorePhase.Running(pulled = 3, expected = 100),
            classify(RestoreSnapshot(active = true, pulled = 3, expected = 100,
                updatedAtMs = 9_990_000, finishedAtMs = 4_000_000, lastPulled = 0, lastErrorCount = 5)),
        )
    }

    /** In-memory SharedPreferences — the `ProfileStoreAgeMigrationTest` pattern:
     * no Robolectric, just the read/write contract the store leans on. */
    private class FakeSharedPreferences : SharedPreferences {
        private val map = mutableMapOf<String, Any?>()
        override fun getAll(): MutableMap<String, *> = map
        override fun getString(key: String, defValue: String?): String? = map[key] as? String ?: defValue
        override fun getStringSet(key: String, defValues: MutableSet<String>?): MutableSet<String>? =
            @Suppress("UNCHECKED_CAST") (map[key] as? MutableSet<String>) ?: defValues
        override fun getInt(key: String, defValue: Int): Int = map[key] as? Int ?: defValue
        override fun getLong(key: String, defValue: Long): Long = map[key] as? Long ?: defValue
        override fun getFloat(key: String, defValue: Float): Float = map[key] as? Float ?: defValue
        override fun getBoolean(key: String, defValue: Boolean): Boolean = map[key] as? Boolean ?: defValue
        override fun contains(key: String): Boolean = map.containsKey(key)
        override fun edit(): SharedPreferences.Editor = Editor()
        override fun registerOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}
        override fun unregisterOnSharedPreferenceChangeListener(l: SharedPreferences.OnSharedPreferenceChangeListener?) {}

        inner class Editor : SharedPreferences.Editor {
            private val writes = mutableMapOf<String, Any?>()
            private val removals = mutableListOf<String>()
            private var cleared = false
            override fun putString(key: String, value: String?) = apply { writes[key] = value }
            override fun putStringSet(key: String, values: MutableSet<String>?) = apply { writes[key] = values }
            override fun putInt(key: String, value: Int) = apply { writes[key] = value }
            override fun putLong(key: String, value: Long) = apply { writes[key] = value }
            override fun putFloat(key: String, value: Float) = apply { writes[key] = value }
            override fun putBoolean(key: String, value: Boolean) = apply { writes[key] = value }
            override fun remove(key: String) = apply { removals += key }
            override fun clear() = apply { cleared = true }
            override fun commit(): Boolean { flush(); return true }
            override fun apply() { flush() }
            private fun flush() {
                if (cleared) map.clear()
                removals.forEach { map.remove(it) }
                map.putAll(writes)
            }
        }
    }
}
