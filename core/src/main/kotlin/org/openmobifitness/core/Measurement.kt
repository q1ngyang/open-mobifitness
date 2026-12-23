package org.openmobifitness.core

import kotlin.math.roundToInt

enum class Machine { ELLIPTICAL, BIKE, ROWER, TREADMILL, HEART, UNKNOWN, JUMP_ROPE, DUMBBELL }
enum class Protocol { V1, V2, FTMS, HUANTONG, DEMO, UNKNOWN }
data class ResistanceRange(val min: Double, val max: Double, val increment: Double = 1.0) {
    init { require(min.isFinite() && max.isFinite() && increment.isFinite() && min >= 0 && max >= min && max <= 3276.7 && increment > 0) }
    fun contains(value: Double) = value.isFinite() && value >= min - 0.0001 && value <= max + 0.0001 &&
        kotlin.math.abs((value - min) / increment - ((value - min) / increment).roundToInt()) < 0.001
    // Official MOBI: percentage is a fraction of the maximum level, not of the span.
    fun percent(percent: Int): Double = next(max * percent.coerceIn(0, 100) / 100, 0)
    fun next(value: Double, delta: Int): Double {
        val last=kotlin.math.floor((max-min)/increment+0.000001).toInt()
        return min+(((value-min)/increment).roundToInt()+delta).coerceIn(0,last)*increment
    }
    fun percentage(value: Double): Int = if(max==0.0) 0 else (value/max*100).roundToInt().coerceIn(0,100)
}
data class Metrics(
    val cadence: Double? = null, val resistance: Double? = null, val speedMps: Double? = null,
    val distanceM: Double? = null, val heartBpm: Int? = null, val powerW: Double? = null, val strokes: Int? = null,
    val caloriesKcal: Double? = null, val inclinePercent: Double? = null, val strideM: Double? = null,
    val forceN: Double? = null, val stepRate: Double? = null, val stepCount: Int? = null, val targetCadence: Double? = null,
    val powerEstimated: Boolean = false,
    val jumpCount: Int? = null, val continuousJumps: Int? = null, val jumpInterruptions: Int? = null,
    val repetitions: Int? = null, val loadKg: Double? = null, val deviceDurationSec: Int? = null,
    val dumbbellFewActions: Int? = null, val dumbbellActionNumber: Int? = null,
    val distanceEstimated: Boolean = false,
    val invalidated: Set<MetricId> = emptySet(),
    val counterModuli: Map<MetricId,Double> = emptyMap(),
    val cumulativeMotionMs: Long? = null
) {
    fun merge(new: Metrics): Metrics {
        val merged=Metrics(new.cadence ?: cadence, new.resistance ?: resistance, new.speedMps ?: speedMps,
        new.distanceM ?: distanceM, new.heartBpm ?: heartBpm, if(new.powerEstimated) new.powerW else new.powerW ?: powerW, new.strokes ?: strokes,
        new.caloriesKcal ?: caloriesKcal,new.inclinePercent ?: inclinePercent,new.strideM ?: strideM,
        new.forceN ?: forceN,new.stepRate ?: stepRate,new.stepCount ?: stepCount,new.targetCadence ?: targetCadence,
        if(new.powerW!=null || new.powerEstimated) new.powerEstimated else powerEstimated,
        new.jumpCount ?: jumpCount,new.continuousJumps ?: continuousJumps,new.jumpInterruptions ?: jumpInterruptions,
        new.repetitions ?: repetitions,new.loadKg ?: loadKg,new.deviceDurationSec ?: deviceDurationSec,
        new.dumbbellFewActions ?: dumbbellFewActions,new.dumbbellActionNumber ?: dumbbellActionNumber,
        if(new.distanceM!=null) new.distanceEstimated else distanceEstimated)
        return merged.copy(cadence=merged.cadence.takeUnless { MetricId.CADENCE in new.invalidated },
            resistance=merged.resistance.takeUnless { MetricId.RESISTANCE in new.invalidated },
            inclinePercent=merged.inclinePercent.takeUnless { MetricId.INCLINE in new.invalidated },
            speedMps=merged.speedMps.takeUnless { MetricId.SPEED in new.invalidated },
            powerW=merged.powerW.takeUnless { MetricId.POWER in new.invalidated },
            stepRate=merged.stepRate.takeUnless { MetricId.STEP_RATE in new.invalidated },
            strideM=merged.strideM.takeUnless { MetricId.STRIDE in new.invalidated },
            forceN=merged.forceN.takeUnless { MetricId.FORCE in new.invalidated },
            heartBpm=merged.heartBpm.takeUnless { MetricId.HEART in new.invalidated },counterModuli=counterModuli+new.counterModuli,
            cumulativeMotionMs=new.cumulativeMotionMs ?: cumulativeMotionMs)
    }
}

/** All selectable fields in the two original apps, plus useful derived summaries. */
enum class MetricId {
    TIME, DISTANCE, CALORIES, HEART, SPEED, RESISTANCE, CADENCE, STROKE_RATE, STROKES,
    FORCE, INCLINE, STEP_RATE, STRIDE, TARGET_CADENCE, POWER, PACE, AVERAGE_SPEED,
    JUMPS, JUMP_RATE, CONTINUOUS_JUMPS, JUMP_INTERRUPTS, REPETITIONS, LOAD
}

object Estimates {
    /** International 2.1.14's type-0 model, with the 0B11 elliptical correction.
     * Callers supply device cadence and the vendor's calculation resistance level.
     * This is a legacy model estimate, not measured mechanical power.
     */
    fun legacyPower(cadence: Double?, resistance: Double?, range: ResistanceRange?, magneticElliptical: Boolean,truncate: Boolean=true): Double? {
        if(cadence==null || !cadence.isFinite() || cadence !in 0.0..300.0 || resistance==null || range==null || !range.contains(resistance)) return null
        if(cadence==0.0) return 0.0
        val x=kotlin.math.exp(cadence/100)
        val y=kotlin.math.exp(resistance*32/range.max.coerceAtLeast(1.0)/10)
        val watts=(39.94501450202982-67.52588516*x-39.15593086*y+27.55487038*x*x+38.79652081*x*y-0.30231185*y*y).coerceAtLeast(0.0)
        // The original display truncates to integer watts after the subtype multiplier.
        val corrected=watts*if(magneticElliptical) 1.5 else 1.0
        return if(truncate) corrected.toInt().toDouble() else corrected
    }
    // Legacy apps use this virtual speed conversion; it is not physical travel distance.
    fun legacySpeed(cadence: Double?, machine: Machine): Double? {
        if(cadence==null || !cadence.isFinite() || cadence !in 0.0..300.0) return null
        return when(machine) {
            Machine.ELLIPTICAL -> cadence/2.68/4/3.6
            Machine.BIKE -> cadence/2.68/3.6
            else -> null
        }
    }
    // Gross energy estimate: MET × 3.5 × body mass / 200 kcal per minute.
    fun kcal(met: Double,weightKg: Double,milliseconds: Long): Double {
        require(met in 1.0..20.0 && weightKg in 20.0..300.0 && milliseconds>=0)
        return met*3.5*weightKg/200*milliseconds/60000
    }
    /** International type-0 energy rate. Uses unrounded model watts, as the original app does.
     * This reproduces the vendor estimate, not a calibrated physiological measurement. */
    fun legacyKcal(watts: Double,weightKg: Double,milliseconds: Long): Double {
        require(watts.isFinite() && watts>=0 && weightKg in 20.0..300.0 && milliseconds>=0)
        return if(watts==0.0) 0.0 else (weightKg/3600.0+watts/1000.0)*milliseconds/1000.0
    }
}
