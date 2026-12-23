package com.mova.data

import androidx.room.Dao
import androidx.room.Insert
import androidx.room.Query
import androidx.room.withTransaction
import com.mova.ingest.AlphaWorkoutCsv
import kotlinx.coroutines.flow.Flow

@Dao
interface LiftWorkoutImportDao {
    @Query("SELECT id FROM liftSession WHERE importKey <> ''")
    suspend fun importedIds(): List<String>

    @Insert
    suspend fun insertSessions(rows: List<LiftSessionRow>)

    @Insert
    suspend fun insertMetadata(rows: List<LiftImportSessionRow>)

    @Insert
    suspend fun insertExercises(rows: List<LiftImportExerciseRow>)

    @Insert
    suspend fun insertSets(rows: List<LiftSetEntity>)

    @Insert
    suspend fun insertLoads(rows: List<LiftImportLoadRow>)

    @Query(
        """
        SELECT meta.* FROM liftImportSession meta
        JOIN liftSession session ON session.id = meta.sessionId
        WHERE meta.source = 'alpha_progression'
        ORDER BY session.startTs DESC, meta.sourceOrdinal ASC, meta.sessionId ASC
        """
    )
    fun history(): Flow<List<LiftImportSessionRow>>

    @Query("SELECT * FROM liftSession WHERE id = :id")
    suspend fun session(id: String): LiftSessionRow?

    @Query("SELECT * FROM liftImportExercise WHERE sessionId = :id ORDER BY ord")
    suspend fun exercises(id: String): List<LiftImportExerciseRow>

    @Query("SELECT * FROM liftSet WHERE sessionId = :id ORDER BY ord")
    suspend fun sets(id: String): List<LiftSetEntity>

    @Query(
        """
        SELECT load.* FROM liftImportLoad load
        JOIN liftSet sets ON sets.id = load.setId
        WHERE sets.sessionId = :id
        """
    )
    suspend fun loads(id: String): List<LiftImportLoadRow>
}

internal class LiftWorkoutImportStore(private val db: WhoopDatabase) {
    private val dao = db.liftWorkoutImportDao()

    data class Selection(
        val add: List<AlphaWorkoutCsv.Workout>,
        val duplicates: Int,
        val conflicts: List<AlphaWorkoutCsv.Workout>,
    )

    data class Detail(
        val exercises: List<LiftImportExerciseRow>,
        val sets: List<LiftSetEntity>,
        val loads: Map<String, LiftImportLoadRow>,
        val durationSeconds: Long?,
    )

    fun history() = dao.history()

    suspend fun detail(id: String): Detail = db.withTransaction {
        val session = dao.session(id)
        val duration = session?.endTs?.let { (it - session.startTs).coerceAtLeast(0) }
        Detail(dao.exercises(id), dao.sets(id), dao.loads(id).associateBy { it.setId }, duration)
    }

    suspend fun preview(workouts: List<AlphaWorkoutCsv.Workout>): Selection =
        select(workouts, dao.importedIds().toHashSet())

    suspend fun save(preview: Selection): Selection = db.withTransaction {
        // Review bounds the write. A concurrent import may reduce the selection.
        val current = select(preview.add, dao.importedIds().toHashSet())
        if (current.add.isNotEmpty()) insert(current.add)
        current.copy(
            duplicates = preview.duplicates + current.duplicates,
            conflicts = preview.conflicts + current.conflicts,
        )
    }

    private fun select(workouts: List<AlphaWorkoutCsv.Workout>, known: Set<String>): Selection {
        val add = mutableListOf<AlphaWorkoutCsv.Workout>()
        val conflicts = mutableListOf<AlphaWorkoutCsv.Workout>()
        var duplicates = 0
        val knownBlocks = known.mapTo(mutableSetOf()) { it.substringBeforeLast('-') }
        for (workout in workouts) {
            when {
                workout.key in known -> duplicates++
                // Two identical blocks are distinct inside one export. Across partially
                // overlapping files their occurrence cannot be identified reliably.
                workout.key.substringBeforeLast('-') in knownBlocks -> conflicts += workout
                else -> add += workout
            }
        }
        return Selection(add, duplicates, conflicts)
    }

    private suspend fun insert(workouts: List<AlphaWorkoutCsv.Workout>) {
        // Source-owned history stays local and independent of the currently selected strap.
        val owner = "alpha-progression"
        val sessions = workouts.map {
            LiftSessionRow(
                id = it.key, deviceId = owner, startTs = it.startTs,
                endTs = it.startTs + it.durationSeconds, sport = "Strength", importKey = it.key,
            )
        }
        val metadata = workouts.map {
            LiftImportSessionRow(
                it.key, "alpha_progression", it.title, it.localStart,
                it.zoneId, it.offsetSeconds, it.sourceOrdinal,
            )
        }
        val exercises = mutableListOf<LiftImportExerciseRow>()
        val sets = mutableListOf<LiftSetEntity>()
        val loads = mutableListOf<LiftImportLoadRow>()
        for (workout in workouts) {
            var setOrdinal = 0
            for ((exerciseOrdinal, exercise) in workout.exercises.withIndex()) {
                exercises += LiftImportExerciseRow(workout.key, exerciseOrdinal, exercise.heading, exercise.note)
                for (set in exercise.sets) {
                    val id = "${workout.key}:$setOrdinal"
                    sets += LiftSetEntity(
                        id = id, deviceId = owner, sessionId = workout.key, ord = setOrdinal,
                        exercise = exercise.heading, setIndex = set.index, weightKg = set.weightKg,
                        reps = set.reps, importExerciseOrd = exerciseOrdinal,
                    )
                    set.originalKg?.let { loads += LiftImportLoadRow(id, it, "kg") }
                    setOrdinal++
                }
            }
        }
        dao.insertSessions(sessions)
        dao.insertMetadata(metadata)
        dao.insertExercises(exercises)
        dao.insertSets(sets)
        dao.insertLoads(loads)
    }
}
