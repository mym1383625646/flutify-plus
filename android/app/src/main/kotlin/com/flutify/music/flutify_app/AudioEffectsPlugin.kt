package com.flutify.music.flutify_app

import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.ln
import kotlin.math.roundToInt

/**
 * Exposes system Equalizer and BassBoost audio effects on Android attached to
 * each active player's real non-zero `audioSessionId` (both Widevine ExoPlayer
 * and PlayPlay/offline `just_audio` ExoPlayer).
 *
 * Session 0 (global output mix) is intentionally never used because Android 9+
 * and OEM ROMs (HyperOS/MIUI) block or silently ignore global mix effects.
 */
object AudioEffectsPlugin {
    private const val CHANNEL = "com.flutify/audio_effects"
    private val targetFreqsHz = doubleArrayOf(60.0, 230.0, 910.0, 3600.0, 14000.0)

    private data class EqState(
        val enabled: Boolean = false,
        val bandsDb: List<Double> = listOf(0.0, 0.0, 0.0, 0.0, 0.0),
        val bassBoost: Double = 0.0,
    )

    private class SessionEffects(
        val sessionId: Int,
        var equalizer: Equalizer?,
        var bassBoost: BassBoost?,
    )

    private var state = EqState()
    private val sessions = LinkedHashMap<Int, SessionEffects>()

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "apply" -> handleApply(call, result)
                    "attachSession" -> {
                        val sessionId = call.argument<Number>("sessionId")?.toInt() ?: 0
                        attachSession(sessionId)
                        result.success(sessionId > 0)
                    }
                    "detachSession" -> {
                        val sessionId = call.argument<Number>("sessionId")?.toInt() ?: 0
                        detachSession(sessionId)
                        result.success(true)
                    }
                    "release" -> {
                        release()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Synchronized
    fun attachSession(sessionId: Int) {
        if (sessionId <= 0) return
        val existing = sessions[sessionId]
        if (existing != null) {
            applyToSession(existing, state)
            return
        }
        val eq = try {
            Equalizer(0, sessionId)
        } catch (_: Throwable) {
            null
        }
        val bb = try {
            BassBoost(0, sessionId)
        } catch (_: Throwable) {
            null
        }
        if (eq == null && bb == null) return
        val holder = SessionEffects(sessionId, eq, bb)
        sessions[sessionId] = holder
        applyToSession(holder, state)
    }

    @Synchronized
    fun detachSession(sessionId: Int) {
        if (sessionId <= 0) return
        val holder = sessions.remove(sessionId) ?: return
        releaseHolder(holder)
    }

    @Synchronized
    private fun handleApply(call: MethodCall, result: MethodChannel.Result) {
        val enabled = call.argument<Boolean>("enabled") ?: false
        val bandsDb = call.argument<List<Number>>("bandsDb")?.map { it.toDouble() } ?: listOf(0.0, 0.0, 0.0, 0.0, 0.0)
        val bassStrength = (call.argument<Number>("bassBoost")?.toDouble() ?: 0.0).coerceIn(0.0, 1.0)
        state = EqState(enabled = enabled, bandsDb = bandsDb, bassBoost = bassStrength)
        for (holder in sessions.values) {
            applyToSession(holder, state)
        }
        result.success(true)
    }

    private fun applyToSession(holder: SessionEffects, s: EqState) {
        try {
            if (!s.enabled) {
                holder.equalizer?.enabled = false
                holder.bassBoost?.enabled = false
                return
            }

            val bb = holder.bassBoost
            val hwBassWorks = bb != null && bb.strengthSupported

            holder.equalizer?.let { eq ->
                val bandCount = eq.numberOfBands.toInt()
                val levelRange = eq.bandLevelRange
                val minLevel = levelRange.getOrNull(0)?.toInt() ?: -1500
                val maxLevel = levelRange.getOrNull(1)?.toInt() ?: 1500
                for (i in 0 until bandCount) {
                    val centerHz = try {
                        eq.getCenterFreq(i.toShort()).toDouble() / 1000.0
                    } catch (_: Throwable) {
                        0.0
                    }
                    var gainDb = if (centerHz > 0.0) {
                        interpolateGainByFreq(s.bandsDb, centerHz)
                    } else {
                        interpolateGainByIndex(s.bandsDb, i, bandCount)
                    }
                    if (s.bassBoost > 0.01 && !hwBassWorks) {
                        gainDb += when {
                            centerHz in 1.0..120.0 -> 6.0 * s.bassBoost
                            centerHz in 120.0..320.0 -> 3.0 * s.bassBoost
                            centerHz <= 0.0 && i == 0 -> 6.0 * s.bassBoost
                            centerHz <= 0.0 && i == 1 -> 3.0 * s.bassBoost
                            else -> 0.0
                        }
                    }
                    val targetMb = (gainDb * 100.0).roundToInt().coerceIn(minLevel, maxLevel)
                    eq.setBandLevel(i.toShort(), targetMb.toShort())
                }
                eq.enabled = true
            }

            bb?.let {
                if (it.strengthSupported) {
                    val strength = (s.bassBoost * 1000.0).roundToInt().coerceIn(0, 1000)
                    it.setStrength(strength.toShort())
                }
                it.enabled = s.bassBoost > 0.01
            }
        } catch (_: Throwable) {
            // Keep playback uninterrupted if a device HAL rejects an update.
        }
    }

    private fun interpolateGainByFreq(bandsDb: List<Double>, centerHz: Double): Double {
        if (bandsDb.isEmpty()) return 0.0
        val count = minOf(bandsDb.size, targetFreqsHz.size)
        if (count == 1) return bandsDb.first()
        if (centerHz <= targetFreqsHz[0]) return bandsDb[0]
        if (centerHz >= targetFreqsHz[count - 1]) return bandsDb[count - 1]
        val logCenter = ln(centerHz)
        for (i in 0 until count - 1) {
            val f0 = targetFreqsHz[i]
            val f1 = targetFreqsHz[i + 1]
            if (centerHz in f0..f1) {
                val log0 = ln(f0)
                val log1 = ln(f1)
                val frac = (logCenter - log0) / (log1 - log0)
                return bandsDb[i] + (bandsDb[i + 1] - bandsDb[i]) * frac
            }
        }
        return bandsDb.last()
    }

    private fun interpolateGainByIndex(bandsDb: List<Double>, index: Int, count: Int): Double {
        if (bandsDb.isEmpty()) return 0.0
        if (bandsDb.size == 1 || count <= 1) return bandsDb.first()
        val pos = index.toDouble() * (bandsDb.size - 1) / (count - 1)
        val lo = pos.toInt().coerceIn(0, bandsDb.size - 1)
        val hi = (lo + 1).coerceIn(0, bandsDb.size - 1)
        val frac = pos - lo
        return bandsDb[lo] + (bandsDb[hi] - bandsDb[lo]) * frac
    }

    private fun releaseHolder(holder: SessionEffects) {
        try {
            holder.equalizer?.release()
        } catch (_: Throwable) {
        } finally {
            holder.equalizer = null
        }
        try {
            holder.bassBoost?.release()
        } catch (_: Throwable) {
        } finally {
            holder.bassBoost = null
        }
    }

    @Synchronized
    fun release() {
        for (holder in sessions.values) {
            releaseHolder(holder)
        }
        sessions.clear()
    }
}
