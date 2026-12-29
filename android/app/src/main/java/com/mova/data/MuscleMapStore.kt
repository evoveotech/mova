package com.mova.data

import androidx.room.Dao
import androidx.room.Query

/**
 * The muscle-map screen's read (spec 034).
 *
 * Performed, non-warmup sets from sessions STARTED within [fromTs, toTs] — ACROSS owners
 * (a namespace is where a session lives, not whose body did the work) and across import
 * lanes, so an imported session is real training just like a logged one. Rows return in
 * session order.
 *
 * Swift twin: `WhoopStore.liftWindowSets` — same SQL, same filters.
 */
@Dao
interface MuscleMapDao {
    @Query(
        """
        SELECT s.* FROM liftSet s
        JOIN liftSession sess ON sess.id = s.sessionId
        WHERE sess.startTs >= :fromTs AND sess.startTs <= :toTs
          AND s.isWarmup = 0
          AND (s.reps IS NULL OR s.reps <> 0)
        ORDER BY sess.startTs ASC, s.ord ASC
        """
    )
    suspend fun windowSets(fromTs: Long, toTs: Long): List<LiftSetEntity>
}
