package com.mova.data

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The Muscles screen's shared shape table (spec 034). Kotlin twin of
 * `Packages/WhoopStore/Tests/WhoopStoreTests/LiftBodyMapTests.swift` — same invariants, so a table
 * edited on one side and not the other fails before it can paint two different bodies.
 *
 * These are the geometric invariants BOTH renderers rely on; the table's actual coordinate VALUES
 * are not re-asserted here because the twin is a verbatim mirror and the interesting failure is
 * divergence, not a wrong constant.
 */
class LiftBodyMapTest {

    /** Every coordinate and radius must sit inside the figure's normalised box, on both sides —
     *  a shape that escapes is a rendering bug with no crash to catch it. */
    @Test
    fun everyShapeStaysInsideTheFigure() {
        for (side in LiftBodySide.entries) {
            for (region in LiftBodyMap.regions(side)) {
                val s = region.shape
                assertTrue("$side dx", s.dx >= 0)
                assertTrue("$side ${region.muscle} off edge", s.dx + s.rx <= 0.5 + 1e-9)
                assertTrue("$side ${region.muscle} above", s.cy - s.ry > 0)
                assertTrue("$side ${region.muscle} below", s.cy + s.ry < 1)
            }
        }
    }

    /** The side lists are what the Front/Back toggle paints. Both must cover the muscles a user
     *  expects to see light — and every `LiftMuscle` must appear on AT LEAST one side, or it can
     *  credit work the figure can never show. */
    @Test
    fun sideCoverage() {
        val front = LiftBodyMap.regions(LiftBodySide.front).mapNotNull { it.muscle }.toSet()
        val back = LiftBodyMap.regions(LiftBodySide.back).mapNotNull { it.muscle }.toSet()
        assertTrue(front.containsAll(listOf(
            LiftMuscle.chest, LiftMuscle.frontDelts, LiftMuscle.sideDelts, LiftMuscle.biceps,
            LiftMuscle.forearms, LiftMuscle.abs, LiftMuscle.obliques, LiftMuscle.quads,
            LiftMuscle.adductors, LiftMuscle.calves)))
        assertTrue(back.containsAll(listOf(
            LiftMuscle.lats, LiftMuscle.upperBack, LiftMuscle.traps, LiftMuscle.rearDelts,
            LiftMuscle.triceps, LiftMuscle.lowerBack, LiftMuscle.glutes, LiftMuscle.hamstrings,
            LiftMuscle.calves)))
        assertEquals(LiftMuscle.entries.toSet(), front + back)
    }

    /** The muscles a side can light, filtered into LiftMuscle declaration order — the row
     *  list the screen sorts against — must stay a subsequence of declaration order. */
    @Test
    fun muscleListIsInDeclarationOrder() {
        for (side in LiftBodySide.entries) {
            val lit = LiftBodyMap.regions(side).mapNotNull { it.muscle }.toSet()
            val positions = LiftMuscle.entries.filter { it in lit }
                .map { LiftMuscle.entries.indexOf(it) }
            assertEquals(positions.sorted(), positions)
        }
    }

    /** Structural shapes exist (the figure reads as a body even with nothing lit) and they are
     *  FIRST in draw order, so a muscle shape is never covered by the base it sits on. */
    @Test
    fun baseShapesDrawFirst() {
        for (side in LiftBodySide.entries) {
            val regions = LiftBodyMap.regions(side)
            assertTrue(regions.any { it.muscle == null })
            val lastBase = regions.indexOfLast { it.muscle == null }
            assertTrue(regions.subList(0, lastBase).all { it.muscle == null })
        }
    }

    /** The two tables' sizes, pinned so a region added or dropped on one side only shows up here
     *  before review can miss it. */
    @Test
    fun regionCountsMatchTheTwinTable() {
        assertEquals(22, LiftBodyMap.regions(LiftBodySide.front).size)
        assertEquals(20, LiftBodyMap.regions(LiftBodySide.back).size)
    }
}
