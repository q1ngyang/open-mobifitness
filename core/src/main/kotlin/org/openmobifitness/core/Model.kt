package org.openmobifitness.core

import java.time.Instant
import java.time.ZoneId
import java.util.UUID

data class Session(
    val id: String = UUID.randomUUID().toString(), val start: String = Instant.now().toString(),
    val end: String = "", val zone: String = ZoneId.systemDefault().id, val device: String = "",
    val machine: Machine = Machine.UNKNOWN, val protocol: Protocol = Protocol.UNKNOWN,
    val elapsedMs: Long = 0, val distanceM: Double? = null, val demo: Boolean = false, val status: String = "active",
    val caloriesKcal: Double? = null, val caloriesEstimated: Boolean = false, val distanceEstimated: Boolean = false,
    val weightKg: Double? = null, val met: Double? = null,
    val workoutId: String = "", val workoutTitle: String = "", val archived: Boolean = false, val energyModel: String = "",
    val ownerUserId: String?=null, val startedUserId: String?=null, val startedUserName: String="",
    val weightSource: String="", val metSource: String="", val workoutSnapshot: String="",
    val capabilitySnapshot: String="", val identityVersion: Int=0, val ownerHistory: String="", val enteredStageIds: String="",
    val planCompletedMs: Long?=null, val completionPending: Boolean=false
)
data class Sample(val sessionId: String, val elapsedMs: Long, val metrics: Metrics)
enum class Condition { TIME, DISTANCE, STROKES }
data class Step(val condition: Condition = Condition.TIME, val target: Double, val resistancePercent: Int? = null,
    val id: String="", val kind: StageKind=StageKind.TRAINING,
    val frequency: StageRange=StageRange(),val heart: StageRange=StageRange(),
    val speedTargetMps: Double?=null,val inclineTargetPercent: Double?=null) {
    init {
        require(target.isFinite() && target > 0 && target <= 86400); require(resistancePercent == null || resistancePercent in 0..100)
        require(id.length<=80 && (id.isEmpty() || id.matches(Regex("[A-Za-z0-9_-]+"))))
        require(speedTargetMps==null || speedTargetMps.isFinite() && speedTargetMps in 0.0..100.0)
        require(inclineTargetPercent==null || inclineTargetPercent.isFinite() && inclineTargetPercent in -100.0..100.0)
        require(listOfNotNull(heart.lower,heart.upper).all { it>0 && it%1.0==0.0 })
    }
}
data class Workout(val id: String = UUID.randomUUID().toString(), val title: String, val steps: List<Step>, val builtin: Boolean = false,
    val ownerUserId: String?=null,val machine: Machine?=null,val hints: WorkoutHints=WorkoutHints(),
    val legacyUnclassified: Boolean=false,val clonedFrom: String="") {
    init { require(title.isNotBlank() && title.length <= 120 && steps.size in 1..200); require(steps.map { it.id }.filter { it.isNotEmpty() }.let { it.distinct()==it }) }
}
object Presets {
    // Original, editable templates. Device-range targets are not physiological intensity measurements.
    private fun plan(id: String, vararg sections: Pair<Int, Int>) = Workout(id, id, sections.map { Step(target = it.first * 60.0, resistancePercent = it.second) }, true)
    val all = listOf(
        plan("warmup", 2 to 5, 2 to 10, 2 to 15, 2 to 20),
        plan("recovery", 2 to 5, 6 to 15, 2 to 5),
        plan("steady20", 5 to 10, 10 to 30, 5 to 10),
        plan("steady30", 5 to 10, 20 to 30, 5 to 10),
        plan("endurance", 5 to 10, 35 to 25, 5 to 10),
        plan("interval10", 2 to 10, 1 to 35, 1 to 10, 1 to 35, 1 to 10, 1 to 35, 1 to 10, 2 to 5),
        plan("interval20", 3 to 10, 2 to 40, 2 to 15, 2 to 40, 2 to 15, 2 to 40, 2 to 15, 2 to 30, 3 to 5),
        plan("interval30", 5 to 10, 3 to 40, 2 to 15, 3 to 40, 2 to 15, 3 to 40, 2 to 15, 3 to 40, 2 to 15, 5 to 5),
        plan("pyramid20", 3 to 10, 3 to 20, 3 to 30, 2 to 40, 3 to 30, 3 to 20, 3 to 5),
        plan("pyramid30", 5 to 10, 4 to 20, 4 to 30, 4 to 40, 4 to 30, 4 to 20, 5 to 5),
        plan("progressive", 5 to 10, 5 to 20, 5 to 30, 5 to 40, 5 to 10),
        plan("cooldown", 2 to 20, 2 to 15, 2 to 10, 2 to 5),
        plan("light", 5 to 5, 10 to 15, 5 to 5),
        plan("moderate", 5 to 10, 20 to 30, 5 to 5),
        plan("vigorous", 5 to 10, 5 to 40, 10 to 65, 5 to 40, 5 to 10),
        plan("strength", 5 to 10, 2 to 55, 2 to 15, 2 to 60, 2 to 15, 2 to 65, 2 to 15, 5 to 5),
        plan("weight", 5 to 10, 10 to 35, 10 to 45, 10 to 35, 5 to 5),
        plan("hiit", 5 to 10, 1 to 45, 1 to 15, 1 to 50, 1 to 15, 1 to 55, 1 to 15, 1 to 60, 1 to 15, 1 to 65, 1 to 15, 5 to 5),
        plan("cardio40", 5 to 10, 5 to 35, 10 to 50, 10 to 60, 5 to 45, 5 to 10),
        plan("hiit30", 5 to 10, 1 to 55, 1 to 20, 1 to 60, 1 to 20, 1 to 60, 1 to 20, 1 to 65, 1 to 20, 1 to 65, 1 to 20, 1 to 70, 1 to 20, 1 to 70, 1 to 20, 1 to 75, 1 to 20, 1 to 70, 1 to 20, 1 to 60, 1 to 20, 5 to 10),
        plan("hiit40", 5 to 10, 5 to 35, 3 to 65, 2 to 25, 3 to 70, 2 to 25, 3 to 75, 2 to 25, 3 to 80, 2 to 25, 5 to 40, 5 to 10)
    )
}

/** Uses active session time, never wall clock. Missing sensor targets cannot complete a stage. */
class TrainingEngine(val workout: Workout) {
    var index = 0; private set
    private var startMs = 0L
    private var startDistance: Double? = null
    private var startStrokes: Int? = null
    var done = false; private set
    /** Exact deadline when every remaining stage uses time; sensor stages have no predicted end. */
    fun completionDeadlineMs(): Long? = if(done || workout.steps.drop(index).any { it.condition!=Condition.TIME }) null
        else startMs+workout.steps.drop(index).sumOf { (it.target*1000).toLong() }
    fun remainingMs(elapsedMs: Long): Long? = when {
        done -> 0L
        workout.steps[index].condition!=Condition.TIME -> null
        else -> (startMs+(workout.steps[index].target*1000).toLong()-elapsedMs).coerceAtLeast(0)
    }
    fun resetBaseline(elapsedMs: Long, distance: Double?, strokes: Int?) {
        startMs = elapsedMs; startDistance = distance; startStrokes = strokes
    }
    fun progress(elapsedMs: Long, distance: Double?, strokes: Int?): Double {
        val s = workout.steps[index]
        val v = when(s.condition) {
            Condition.TIME -> (elapsedMs - startMs) / 1000.0
            Condition.DISTANCE -> if(distance != null && startDistance != null) distance - startDistance!! else 0.0
            Condition.STROKES -> if(strokes != null && startStrokes != null) (strokes - startStrokes!!).toDouble() else 0.0
        }
        return (v / s.target).coerceIn(0.0, 1.0)
    }
    fun tick(elapsedMs: Long, distance: Double?, strokes: Int?): Boolean {
        if (done) return false
        if (startDistance == null) startDistance = distance
        if (startStrokes == null) startStrokes = strokes
        var advanced = false
        while (!done && progress(elapsedMs, distance, strokes) >= 1.0) {
            advanced = true
            val previous = workout.steps[index]
            if (index == workout.steps.lastIndex) {
                done = true
            } else {
                // Carry elapsed time through timed stages so a delayed tick does not
                // extend every interval. Sensor boundaries use the observed sample.
                val boundary = if (previous.condition == Condition.TIME) startMs + (previous.target * 1000).toLong() else elapsedMs
                index++
                resetBaseline(boundary, distance, strokes)
            }
        }
        return advanced
    }
}
