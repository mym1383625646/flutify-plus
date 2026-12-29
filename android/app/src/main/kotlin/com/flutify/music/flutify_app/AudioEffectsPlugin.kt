package com.flutify.music.flutify_app

import android.media.audiofx.BassBoost
import android.media.audiofx.Equalizer
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/**
 * Exposes system 5-band Equalizer and BassBoost audio effects on Android.
 *
 * Uses audio session 0 (global mix) inside safe guards so devices that forbid
 * session-0 audio effects degrade gracefully without crashing playback.
 */
object AudioEffectsPlugin {
    private const val CHANNEL = "com.flutify/audio_effects"
    private var equalizer: Equalizer? = null
    private var bassBoost: BassBoost? = null

    fun register(flutterEngine: FlutterEngine) {
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "apply" -> handleApply(call, result)
                    "release" -> {
                        release()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun ensureInitialized() {
        if (equalizer == null) {
            try {
                equalizer = Equalizer(0, 0)
            } catch (_: Throwable) {
                equalizer = null
            }
        }
        if (bassBoost == null) {
            try {
                bassBoost = BassBoost(0, 0)
            } catch (_: Throwable) {
                bassBoost = null
            }
        }
    }

    private fun handleApply(call: MethodCall, result: MethodChannel.Result) {
        val enabled = call.argument<Boolean>("enabled") ?: false
        val bandsDb = call.argument<List<Number>>("bandsDb")?.map { it.toDouble() } ?: emptyList()
        val bassStrength = (call.argument<Number>("bassBoost")?.toDouble() ?: 0.0).coerceIn(0.0, 1.0)

        try {
            if (!enabled) {
                equalizer?.enabled = false
                bassBoost?.enabled = false
                result.success(true)
                return
            }
            ensureInitialized()

            equalizer?.let { eq ->
                val bandCount = eq.numberOfBands.toInt()
                val levelRange = eq.bandLevelRange
                val minLevel = levelRange.getOrNull(0)?.toInt() ?: -1500
                val maxLevel = levelRange.getOrNull(1)?.toInt() ?: 1500
                for (i in 0 until bandCount) {
                    val gainDb = interpolateGain(bandsDb, i, bandCount)
                    val targetMb = (gainDb * 100.0).roundToInt().coerceIn(minLevel, maxLevel)
                    eq.setBandLevel(i.toShort(), targetMb.toShort())
                }
                eq.enabled = true
            }

            bassBoost?.let { bb ->
                if (bb.strengthSupported) {
                    val strength = (bassStrength * 1000.0).roundToInt().coerceIn(0, 1000)
                    bb.setStrength(strength.toShort())
                }
                bb.enabled = bassStrength > 0.01
            }

            result.success(equalizer != null || bassBoost != null)
        } catch (_: Throwable) {
            result.success(false)
        }
    }

    private fun interpolateGain(bandsDb: List<Double>, index: Int, count: Int): Double {
        if (bandsDb.isEmpty()) return 0.0
        if (bandsDb.size == 1 || count <= 1) return bandsDb.first()
        val pos = index.toDouble() * (bandsDb.size - 1) / (count - 1)
        val lo = pos.toInt().coerceIn(0, bandsDb.size - 1)
        val hi = (lo + 1).coerceIn(0, bandsDb.size - 1)
        val frac = pos - lo
        return bandsDb[lo] + (bandsDb[hi] - bandsDb[lo]) * frac
    }

    fun release() {
        try {
            equalizer?.release()
        } catch (_: Throwable) {
        } finally {
            equalizer = null
        }
        try {
            bassBoost?.release()
        } catch (_: Throwable) {
        } finally {
            bassBoost = null
        }
    }
}
