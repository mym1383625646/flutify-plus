package com.flutify.music.flutify_app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Renders 9:16 animated Story MP4 videos (H.264 + optional trimmed AAC audio)
 * directly on device using Android's native MediaCodec / MediaExtractor / MediaMuxer.
 *
 * Supports two rendering modes:
 * 1. Layered gliding mode (`baseFramePath` + `lineFrames`): Apple-Music-style
 *    smooth 30fps vertical glide, scale-to-focus, and soft top/bottom edge fade.
 * 2. Legacy crossfade mode (`frames`): full-frame crossfades between PNGs.
 */
object StoryVideoPlugin {
    private const val CHANNEL = "flutify/story_video"
    private const val PROGRESS_CHANNEL = "flutify/story_video/progress"
    private const val VIDEO_BITRATE = 4_000_000
    private const val AUDIO_BITRATE = 128_000
    private const val CROSSFADE_MS = 180L
    private const val AUDIO_FADE_MS = 350L
    private const val CODEC_TIMEOUT_US = 10_000L

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    @Volatile
    private var progressSink: EventChannel.EventSink? = null

    private fun emitProgress(progress: Double, remainingMs: Long?) {
        if (progressSink == null) return
        val clamped = progress.coerceIn(0.0, 1.0)
        val eta = remainingMs ?: -1L
        mainHandler.post {
            progressSink?.success(
                mapOf(
                    "progress" to clamped,
                    "remainingMs" to eta,
                ),
            )
        }
    }

    private class FrameSpec(
        val path: String,
        val startMs: Long,
        val endMs: Long,
    )

    private class YuvFrame(
        val width: Int,
        val height: Int,
        val y: ByteArray,
        val u: ByteArray,
        val v: ByteArray,
    )

    private class EncodedSample(
        val data: ByteArray,
        val ptsUs: Long,
        val flags: Int,
    )

    private class EncodedAudio(
        val format: MediaFormat,
        val samples: List<EncodedSample>,
    )

    fun register(engine: FlutterEngine, activity: MainActivity) {
        EventChannel(engine.dartExecutor.binaryMessenger, PROGRESS_CHANNEL)
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        progressSink = events
                    }

                    override fun onCancel(arguments: Any?) {
                        progressSink = null
                    }
                },
            )

        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "renderStoryVideo") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val durationMs = (call.argument<Number>("durationMs")?.toLong() ?: 0L)
                    .coerceIn(2_000L, 60_000L)
                val rawWidth = call.argument<Number>("width")?.toInt() ?: 720
                val rawHeight = call.argument<Number>("height")?.toInt() ?: 1280
                val width = (rawWidth / 16 * 16).coerceAtLeast(160)
                val height = (rawHeight / 16 * 16).coerceAtLeast(160)
                val fps = (call.argument<Number>("fps")?.toInt() ?: 30).coerceIn(15, 30)
                val accentColor = call.argument<Number>("accentColor")?.toInt()
                    ?: Color.parseColor("#1DB954")
                val audioPath = call.argument<String>("audioPath")?.trim()?.takeIf { it.isNotEmpty() }
                val audioStartMs = (call.argument<Number>("audioStartMs")?.toLong() ?: 0L)
                    .coerceAtLeast(0L)
                val outputPath = call.argument<String>("outputPath")

                val baseFramePath = call.argument<String>("baseFramePath")?.trim()?.takeIf { it.isNotEmpty() }
                val rawLineFrames = call.argument<List<Map<String, Any?>>>("lineFrames")
                val rawFrames = call.argument<List<Map<String, Any?>>>("frames")
                val rtl = call.argument<Boolean>("rtl") ?: false
                val lyricsTop = call.argument<Number>("lyricsTop")?.toInt() ?: 295
                val lyricsBottom = call.argument<Number>("lyricsBottom")?.toInt() ?: 1085

                val useLayered = baseFramePath != null && !rawLineFrames.isNullOrEmpty()
                if ((!useLayered && rawFrames.isNullOrEmpty()) || outputPath.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing frames or outputPath", null)
                    return@setMethodCallHandler
                }

                val cacheRoot = activity.cacheDir.canonicalFile
                val sharesRoot = File(activity.cacheDir, "flutify-shares").canonicalFile

                fun parseSpecs(entries: List<Map<String, Any?>>): List<FrameSpec> =
                    entries.map { entry ->
                        val path = entry["path"] as? String
                            ?: error("Missing frame path")
                        val file = File(path).canonicalFile
                        require(
                            file.path.startsWith(cacheRoot.path + File.separator) &&
                                file.isFile,
                        ) {
                            "Invalid frame path"
                        }
                        val startMs = (entry["startMs"] as? Number)?.toLong() ?: 0L
                        val endMs = (entry["endMs"] as? Number)?.toLong() ?: durationMs
                        FrameSpec(file.path, startMs, max(startMs + 1L, endMs))
                    }

                executor.execute {
                    try {
                        val outputFile = File(outputPath).canonicalFile
                        require(
                            outputFile.path.startsWith(sharesRoot.path + File.separator) &&
                                outputFile.extension.equals("mp4", ignoreCase = true),
                        ) {
                            "Invalid output video path"
                        }
                        outputFile.parentFile?.mkdirs()

                        val audioFile = audioPath?.let { path ->
                            val f = File(path).canonicalFile
                            if (f.isFile && f.length() > 1024L) f else null
                        }

                        val hasAudio = if (useLayered) {
                            val baseFile = File(baseFramePath!!).canonicalFile
                            require(
                                baseFile.path.startsWith(cacheRoot.path + File.separator) &&
                                    baseFile.isFile,
                            ) {
                                "Invalid base frame path"
                            }
                            val lineSpecs = parseSpecs(rawLineFrames!!)
                            renderLayeredStoryMp4(
                                baseFrameFile = baseFile,
                                lineSpecs = lineSpecs,
                                durationMs = durationMs,
                                width = width,
                                height = height,
                                fps = fps,
                                accentColor = accentColor,
                                rtl = rtl,
                                lyricsTop = lyricsTop,
                                lyricsBottom = lyricsBottom,
                                audioFile = audioFile,
                                audioStartMs = audioStartMs,
                                outputFile = outputFile,
                            )
                        } else {
                            val specs = parseSpecs(rawFrames!!)
                            renderCrossfadeStoryMp4(
                                specs = specs,
                                durationMs = durationMs,
                                width = width,
                                height = height,
                                fps = fps,
                                accentColor = accentColor,
                                audioFile = audioFile,
                                audioStartMs = audioStartMs,
                                outputFile = outputFile,
                            )
                        }

                        mainHandler.post {
                            result.success(
                                mapOf(
                                    "path" to outputFile.path,
                                    "hasAudio" to hasAudio,
                                ),
                            )
                        }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("STORY_VIDEO_ERROR", e.message ?: e.javaClass.simpleName, null)
                        }
                    }
                }
            }
    }

    private fun renderLayeredStoryMp4(
        baseFrameFile: File,
        lineSpecs: List<FrameSpec>,
        durationMs: Long,
        width: Int,
        height: Int,
        fps: Int,
        accentColor: Int,
        rtl: Boolean,
        lyricsTop: Int,
        lyricsBottom: Int,
        audioFile: File?,
        audioStartMs: Long,
        outputFile: File,
    ): Boolean {
        val rawBase = BitmapFactory.decodeFile(baseFrameFile.path)
            ?: error("Failed to decode base frame PNG")
        val baseBitmap = if (rawBase.width != width || rawBase.height != height) {
            val scaled = Bitmap.createScaledBitmap(rawBase, width, height, true)
            if (scaled !== rawBase) rawBase.recycle()
            scaled
        } else {
            rawBase
        }

        val sideMargin = ((width * 56) / 720f)
        val maxLineWidth = max(64, (width - sideMargin * 2f).roundToInt())
        val lineBitmaps = ArrayList<Bitmap>(lineSpecs.size)
        var compositeBitmap: Bitmap? = null

        try {
            for (spec in lineSpecs) {
                val rawLine = BitmapFactory.decodeFile(spec.path)
                    ?: error("Failed to decode lyric line PNG")
                val lineBmp = if (rawLine.width > maxLineWidth) {
                    val targetH = max(1, (rawLine.height.toLong() * maxLineWidth / rawLine.width).toInt())
                    val scaled = Bitmap.createScaledBitmap(rawLine, maxLineWidth, targetH, true)
                    if (scaled !== rawLine) rawLine.recycle()
                    scaled
                } else {
                    rawLine
                }
                lineBitmaps.add(lineBmp)
            }

            val lineGap = (height * 30f) / 1280f
            val lineCenters = FloatArray(lineBitmaps.size)
            var cursorY = 0f
            for (i in lineBitmaps.indices) {
                val h = lineBitmaps[i].height.toFloat()
                lineCenters[i] = cursorY + h * 0.5f
                cursorY += h + lineGap
            }

            val dirtyTop = (lyricsTop / 2 * 2).coerceIn(0, height - 2)
            val dirtyBottom = (((lyricsBottom + 1) / 2) * 2).coerceIn(dirtyTop + 2, height)
            val dirtyHeight = dirtyBottom - dirtyTop
            val centerY = (dirtyTop + dirtyBottom) * 0.5f
            val edgeFadePx = (height * 100f) / 1280f

            val baseYuv = bitmapToYuv420(baseBitmap, width, height)
            val ySize = width * height
            val uvSize = ySize / 4
            val cachedY = baseYuv.y.copyOf()
            val cachedU = baseYuv.u.copyOf()
            val cachedV = baseYuv.v.copyOf()

            compositeBitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(compositeBitmap)
            val bandRect = Rect(0, dirtyTop, width, dirtyBottom)
            val linePaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            val dirtyPixels = IntArray(width * dirtyHeight)

            var lastRenderedPos = Float.NaN

            return encodeVideoWithProvider(
                durationMs = durationMs,
                width = width,
                height = height,
                fps = fps,
                accentColor = accentColor,
                audioFile = audioFile,
                audioStartMs = audioStartMs,
                outputFile = outputFile,
            ) { timeMs, frameY, frameU, frameV ->
                var segIdx = lineSpecs.lastIndex
                for (i in lineSpecs.indices) {
                    if (timeMs < lineSpecs[i].endMs) {
                        segIdx = i
                        break
                    }
                }

                val segStart = lineSpecs[segIdx].startMs
                val segDur = max(1L, lineSpecs[segIdx].endMs - segStart)
                val elapsed = max(0L, timeMs - segStart)
                val transMs = min(540L, (segDur * 65L) / 100L).coerceAtLeast(180L)

                val activePos = if (segIdx == 0) {
                    0f
                } else if (elapsed < transMs) {
                    val rawT = (elapsed.toFloat() / transMs.toFloat()).coerceIn(0f, 1f)
                    val inv = 1f - rawT
                    val eased = 1f - inv * inv * inv * inv
                    (segIdx - 1).toFloat() + eased
                } else {
                    segIdx.toFloat()
                }

                if (lastRenderedPos.isNaN() || abs(activePos - lastRenderedPos) > 0.0005f) {
                    canvas.drawBitmap(baseBitmap, bandRect, bandRect, null)

                    val floorIdx = floor(activePos).toInt().coerceIn(0, lineCenters.lastIndex)
                    val ceilIdx = min(floorIdx + 1, lineCenters.lastIndex)
                    val frac = (activePos - floorIdx).coerceIn(0f, 1f)
                    val cameraY = lineCenters[floorIdx] + (lineCenters[ceilIdx] - lineCenters[floorIdx]) * frac

                    canvas.save()
                    canvas.clipRect(0, dirtyTop, width, dirtyBottom)
                    for (i in lineBitmaps.indices) {
                        val bmp = lineBitmaps[i]
                        val lineY = centerY + (lineCenters[i] - cameraY)
                        if (lineY + bmp.height * 0.6f < dirtyTop || lineY - bmp.height * 0.6f > dirtyBottom) {
                            continue
                        }
                        val dist = abs(i.toFloat() - activePos)
                        val scale = 1.0f - dist.coerceAtMost(1.0f) * 0.11f
                        val focusAlpha = if (dist <= 1f) {
                            1.0f - dist * 0.62f
                        } else {
                            (0.38f - (dist - 1f) * 0.08f).coerceAtLeast(0.18f)
                        }
                        val topFade = ((lineY - dirtyTop) / edgeFadePx).coerceIn(0f, 1f)
                        val botFade = ((dirtyBottom - lineY) / edgeFadePx).coerceIn(0f, 1f)
                        val alpha = (focusAlpha * min(topFade, botFade) * 255f).roundToInt().coerceIn(0, 255)
                        if (alpha <= 2) continue

                        linePaint.alpha = alpha
                        val pivotX = if (rtl) width - sideMargin else sideMargin
                        val drawLeft = if (rtl) width - sideMargin - bmp.width else sideMargin
                        val drawTop = lineY - bmp.height * 0.5f

                        canvas.save()
                        canvas.scale(scale, scale, pivotX, lineY)
                        canvas.drawBitmap(bmp, drawLeft, drawTop, linePaint)
                        canvas.restore()
                    }
                    canvas.restore()

                    compositeBitmap.getPixels(dirtyPixels, 0, width, 0, dirtyTop, width, dirtyHeight)
                    val halfW = width / 2
                    for (localRow in 0 until dirtyHeight) {
                        val row = dirtyTop + localRow
                        val srcOff = localRow * width
                        val yOff = row * width
                        val isEvenRow = (row and 1) == 0
                        val uvRowOff = (row / 2) * halfW
                        for (col in 0 until width) {
                            val px = dirtyPixels[srcOff + col]
                            val r = (px ushr 16) and 0xFF
                            val g = (px ushr 8) and 0xFF
                            val b = px and 0xFF
                            cachedY[yOff + col] = rgbToY(r, g, b).toByte()
                            if (isEvenRow && (col and 1) == 0) {
                                val uvIdx = uvRowOff + (col / 2)
                                cachedU[uvIdx] = rgbToU(r, g, b).toByte()
                                cachedV[uvIdx] = rgbToV(r, g, b).toByte()
                            }
                        }
                    }
                    lastRenderedPos = activePos
                }

                System.arraycopy(cachedY, 0, frameY, 0, ySize)
                System.arraycopy(cachedU, 0, frameU, 0, uvSize)
                System.arraycopy(cachedV, 0, frameV, 0, uvSize)
            }
        } finally {
            runCatching { baseBitmap.recycle() }
            runCatching { compositeBitmap?.recycle() }
            for (bmp in lineBitmaps) {
                runCatching { bmp.recycle() }
            }
        }
    }

    private fun renderCrossfadeStoryMp4(
        specs: List<FrameSpec>,
        durationMs: Long,
        width: Int,
        height: Int,
        fps: Int,
        accentColor: Int,
        audioFile: File?,
        audioStartMs: Long,
        outputFile: File,
    ): Boolean {
        val keyframes = specs.map { decodeToYuv420(it.path, width, height) }
        val ySize = width * height
        val uvSize = ySize / 4

        return encodeVideoWithProvider(
            durationMs = durationMs,
            width = width,
            height = height,
            fps = fps,
            accentColor = accentColor,
            audioFile = audioFile,
            audioStartMs = audioStartMs,
            outputFile = outputFile,
        ) { timeMs, frameY, frameU, frameV ->
            var segIdx = specs.lastIndex
            for (i in specs.indices) {
                if (timeMs < specs[i].endMs) {
                    segIdx = i
                    break
                }
            }

            val current = keyframes[segIdx]
            val elapsedInSeg = timeMs - specs[segIdx].startMs
            if (segIdx > 0 && elapsedInSeg in 0 until CROSSFADE_MS) {
                val alpha = elapsedInSeg.toFloat() / CROSSFADE_MS.toFloat()
                blendYuv(keyframes[segIdx - 1], current, alpha, frameY, frameU, frameV)
            } else {
                System.arraycopy(current.y, 0, frameY, 0, ySize)
                System.arraycopy(current.u, 0, frameU, 0, uvSize)
                System.arraycopy(current.v, 0, frameV, 0, uvSize)
            }
        }
    }

    private fun encodeVideoWithProvider(
        durationMs: Long,
        width: Int,
        height: Int,
        fps: Int,
        accentColor: Int,
        audioFile: File?,
        audioStartMs: Long,
        outputFile: File,
        fillFrame: (timeMs: Long, y: ByteArray, u: ByteArray, v: ByteArray) -> Unit,
    ): Boolean {
        emitProgress(0.02, null)
        val encodedAudio = if (audioFile != null) {
            runCatching { encodeAudioClip(audioFile, audioStartMs, durationMs) }.getOrNull()
        } else {
            null
        }
        emitProgress(0.12, null)

        if (outputFile.exists()) {
            outputFile.delete()
        }

        val ySize = width * height
        val uvSize = ySize / 4
        val frameY = ByteArray(ySize)
        val frameU = ByteArray(uvSize)
        val frameV = ByteArray(uvSize)

        val accentY = rgbToY(Color.red(accentColor), Color.green(accentColor), Color.blue(accentColor))
        val accentU = rgbToU(Color.red(accentColor), Color.green(accentColor), Color.blue(accentColor))
        val accentV = rgbToV(Color.red(accentColor), Color.green(accentColor), Color.blue(accentColor))

        val videoFormat = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(
                MediaFormat.KEY_COLOR_FORMAT,
                MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible,
            )
            setInteger(MediaFormat.KEY_BIT_RATE, VIDEO_BITRATE)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }

        val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        val muxer = MediaMuxer(outputFile.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var muxerStarted = false
        var videoTrackIndex = -1
        var audioTrackIndex = -1
        var lastVideoPtsUs = -1L

        val bufferInfo = MediaCodec.BufferInfo()

        fun drainEncoder(endOfStream: Boolean) {
            var retries = 0
            while (true) {
                val outIdx = encoder.dequeueOutputBuffer(bufferInfo, CODEC_TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                        if (!endOfStream) break
                        retries++
                        if (retries > 400) break
                    }

                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        if (muxerStarted) continue
                        videoTrackIndex = muxer.addTrack(encoder.outputFormat)
                        if (encodedAudio != null && encodedAudio.samples.isNotEmpty()) {
                            audioTrackIndex = muxer.addTrack(encodedAudio.format)
                        }
                        muxer.start()
                        muxerStarted = true
                    }

                    outIdx >= 0 -> {
                        retries = 0
                        val outBuf = encoder.getOutputBuffer(outIdx)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                            bufferInfo.size = 0
                        }
                        if (outBuf != null && bufferInfo.size > 0 && muxerStarted) {
                            var ptsUs = bufferInfo.presentationTimeUs
                            if (ptsUs <= lastVideoPtsUs) {
                                ptsUs = lastVideoPtsUs + 1_000L
                            }
                            lastVideoPtsUs = ptsUs
                            bufferInfo.presentationTimeUs = ptsUs
                            outBuf.position(bufferInfo.offset)
                            outBuf.limit(bufferInfo.offset + bufferInfo.size)
                            muxer.writeSampleData(videoTrackIndex, outBuf, bufferInfo)
                        }
                        val eos = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0
                        encoder.releaseOutputBuffer(outIdx, false)
                        if (eos) break
                    }
                }
            }
        }

        try {
            encoder.configure(videoFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()

            val totalFrames = max(1, ((durationMs * fps) / 1000L).toInt())
            val barLeft = (width * 48) / 720
            val barRight = width - barLeft
            val barBottom = height - ((height * 38) / 1280)
            val barHeight = max(4, (height * 6) / 1280)
            val barTop = barBottom - barHeight
            val encodeStartMs = SystemClock.elapsedRealtime()
            var lastEmittedPct = -1

            for (frameIdx in 0 until totalFrames) {
                val timeMs = (frameIdx.toLong() * 1000L) / fps
                val ptsUs = (frameIdx.toLong() * 1_000_000L) / fps

                fillFrame(timeMs, frameY, frameU, frameV)

                val progress = if (totalFrames > 1) {
                    frameIdx.toFloat() / (totalFrames - 1).toFloat()
                } else {
                    1f
                }
                drawProgressBar(
                    y = frameY,
                    u = frameU,
                    v = frameV,
                    width = width,
                    height = height,
                    left = barLeft,
                    right = barRight,
                    top = barTop,
                    bottom = barBottom,
                    progress = progress,
                    accentY = accentY,
                    accentU = accentU,
                    accentV = accentV,
                )

                val inIdx = waitForInputBuffer(encoder)
                if (inIdx >= 0) {
                    val inputCap = encoder.getInputBuffer(inIdx)?.capacity() ?: (ySize + uvSize * 2)
                    val image = encoder.getInputImage(inIdx)
                    if (image != null) {
                        try {
                            fillInputImage(image, width, height, frameY, frameU, frameV)
                        } finally {
                            image.close()
                        }
                        encoder.queueInputBuffer(inIdx, 0, inputCap, ptsUs, 0)
                    } else {
                        val buf = encoder.getInputBuffer(inIdx)
                        if (buf != null) {
                            val written = fillInputBufferFallback(buf, frameY, frameU, frameV)
                            encoder.queueInputBuffer(inIdx, 0, written, ptsUs, 0)
                        }
                    }
                }
                drainEncoder(endOfStream = false)

                val frameFraction = (frameIdx + 1).toDouble() / totalFrames.toDouble()
                val overall = 0.12 + frameFraction * 0.84
                val pct = (overall * 100.0).toInt()
                if (pct >= lastEmittedPct + 2 || frameIdx == totalFrames - 1) {
                    val remainingMs = if (frameIdx >= 3) {
                        val elapsed = SystemClock.elapsedRealtime() - encodeStartMs
                        val estTotal = elapsed.toDouble() / frameFraction
                        max(0L, (estTotal - elapsed).toLong())
                    } else {
                        null
                    }
                    emitProgress(overall, remainingMs)
                    lastEmittedPct = pct
                }
            }

            val eosIdx = waitForInputBuffer(encoder)
            if (eosIdx >= 0) {
                val eosPtsUs = (totalFrames.toLong() * 1_000_000L) / fps
                encoder.queueInputBuffer(
                    eosIdx,
                    0,
                    0,
                    eosPtsUs,
                    MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                )
            }
            drainEncoder(endOfStream = true)

            if (muxerStarted && audioTrackIndex >= 0 && encodedAudio != null) {
                val audioInfo = MediaCodec.BufferInfo()
                var lastAudioPtsUs = -1L
                for (sample in encodedAudio.samples) {
                    var ptsUs = sample.ptsUs
                    if (ptsUs <= lastAudioPtsUs) {
                        ptsUs = lastAudioPtsUs + 1_000L
                    }
                    lastAudioPtsUs = ptsUs
                    audioInfo.set(0, sample.data.size, ptsUs, sample.flags)
                    muxer.writeSampleData(audioTrackIndex, ByteBuffer.wrap(sample.data), audioInfo)
                }
            }
        } finally {
            runCatching { encoder.stop() }
            runCatching { encoder.release() }
            if (muxerStarted) {
                runCatching { muxer.stop() }
            }
            runCatching { muxer.release() }
        }

        check(outputFile.isFile && outputFile.length() > 1024L) {
            "Rendered MP4 is empty or missing"
        }
        emitProgress(1.0, 0L)
        return audioTrackIndex >= 0 && encodedAudio != null
    }

    private fun waitForInputBuffer(encoder: MediaCodec): Int {
        repeat(200) {
            val idx = encoder.dequeueInputBuffer(CODEC_TIMEOUT_US)
            if (idx >= 0) return idx
        }
        return -1
    }

    private fun decodeToYuv420(path: String, width: Int, height: Int): YuvFrame {
        val raw = BitmapFactory.decodeFile(path) ?: error("Failed to decode frame PNG")
        val bitmap = if (raw.width != width || raw.height != height) {
            val scaled = Bitmap.createScaledBitmap(raw, width, height, true)
            if (scaled !== raw) raw.recycle()
            scaled
        } else {
            raw
        }
        return try {
            bitmapToYuv420(bitmap, width, height)
        } finally {
            bitmap.recycle()
        }
    }

    private fun bitmapToYuv420(bitmap: Bitmap, width: Int, height: Int): YuvFrame {
        val pixels = IntArray(width * height)
        bitmap.getPixels(pixels, 0, width, 0, 0, width, height)

        val y = ByteArray(width * height)
        val u = ByteArray((width * height) / 4)
        val v = ByteArray((width * height) / 4)

        var uvIndex = 0
        for (row in 0 until height) {
            val rowOffset = row * width
            for (col in 0 until width) {
                val px = pixels[rowOffset + col]
                val r = (px ushr 16) and 0xFF
                val g = (px ushr 8) and 0xFF
                val b = px and 0xFF
                y[rowOffset + col] = rgbToY(r, g, b).toByte()
                if ((row and 1) == 0 && (col and 1) == 0) {
                    u[uvIndex] = rgbToU(r, g, b).toByte()
                    v[uvIndex] = rgbToV(r, g, b).toByte()
                    uvIndex++
                }
            }
        }
        return YuvFrame(width, height, y, u, v)
    }

    private fun rgbToY(r: Int, g: Int, b: Int): Int =
        (((66 * r + 129 * g + 25 * b + 128) shr 8) + 16).coerceIn(0, 255)

    private fun rgbToU(r: Int, g: Int, b: Int): Int =
        (((-38 * r - 74 * g + 112 * b + 128) shr 8) + 128).coerceIn(0, 255)

    private fun rgbToV(r: Int, g: Int, b: Int): Int =
        (((112 * r - 94 * g - 18 * b + 128) shr 8) + 128).coerceIn(0, 255)

    private fun blendYuv(
        from: YuvFrame,
        to: YuvFrame,
        alpha: Float,
        outY: ByteArray,
        outU: ByteArray,
        outV: ByteArray,
    ) {
        val w2 = (alpha * 256f).roundToInt().coerceIn(0, 256)
        val w1 = 256 - w2
        for (i in outY.indices) {
            val a = from.y[i].toInt() and 0xFF
            val b = to.y[i].toInt() and 0xFF
            outY[i] = ((a * w1 + b * w2) shr 8).toByte()
        }
        for (i in outU.indices) {
            val au = from.u[i].toInt() and 0xFF
            val bu = to.u[i].toInt() and 0xFF
            outU[i] = ((au * w1 + bu * w2) shr 8).toByte()
            val av = from.v[i].toInt() and 0xFF
            val bv = to.v[i].toInt() and 0xFF
            outV[i] = ((av * w1 + bv * w2) shr 8).toByte()
        }
    }

    private fun drawProgressBar(
        y: ByteArray,
        u: ByteArray,
        v: ByteArray,
        width: Int,
        height: Int,
        left: Int,
        right: Int,
        top: Int,
        bottom: Int,
        progress: Float,
        accentY: Int,
        accentU: Int,
        accentV: Int,
    ) {
        val clampedLeft = left.coerceIn(0, width - 1)
        val clampedRight = right.coerceIn(clampedLeft + 1, width)
        val clampedTop = top.coerceIn(0, height - 1)
        val clampedBottom = bottom.coerceIn(clampedTop + 1, height)
        val fillX = clampedLeft + ((clampedRight - clampedLeft) * progress.coerceIn(0f, 1f)).roundToInt()
        val halfW = width / 2

        for (row in clampedTop until clampedBottom) {
            val rowOff = row * width
            for (col in clampedLeft until clampedRight) {
                val idx = rowOff + col
                val isFilled = col <= fillX
                if (isFilled) {
                    y[idx] = accentY.toByte()
                    if ((row and 1) == 0 && (col and 1) == 0) {
                        val uvIdx = (row / 2) * halfW + (col / 2)
                        u[uvIdx] = accentU.toByte()
                        v[uvIdx] = accentV.toByte()
                    }
                } else {
                    val orig = y[idx].toInt() and 0xFF
                    y[idx] = ((orig * 180 + 235 * 76) shr 8).coerceIn(0, 255).toByte()
                }
            }
        }
    }

    private fun fillInputImage(
        image: Image,
        width: Int,
        height: Int,
        y: ByteArray,
        u: ByteArray,
        v: ByteArray,
    ) {
        val planes = image.planes
        writePlane(planes[0], y, width, height)
        writePlane(planes[1], u, width / 2, height / 2)
        writePlane(planes[2], v, width / 2, height / 2)
    }

    private fun writePlane(
        plane: Image.Plane,
        src: ByteArray,
        planeWidth: Int,
        planeHeight: Int,
    ) {
        val buf = plane.buffer
        val rowStride = plane.rowStride
        val pixelStride = plane.pixelStride
        val cap = buf.capacity()

        if (pixelStride == 1 && rowStride == planeWidth && cap >= src.size) {
            buf.clear()
            buf.put(src, 0, min(src.size, cap))
            return
        }

        buf.clear()
        for (row in 0 until planeHeight) {
            val srcRow = row * planeWidth
            val dstRow = row * rowStride
            if (dstRow >= cap) break
            if (pixelStride == 1) {
                buf.position(dstRow)
                buf.put(src, srcRow, min(planeWidth, cap - dstRow))
            } else {
                for (col in 0 until planeWidth) {
                    val dstIdx = dstRow + col * pixelStride
                    if (dstIdx >= cap) break
                    buf.put(dstIdx, src[srcRow + col])
                }
            }
        }
    }

    private fun fillInputBufferFallback(
        buf: ByteBuffer,
        y: ByteArray,
        u: ByteArray,
        v: ByteArray,
    ): Int {
        buf.clear()
        val yLen = min(y.size, buf.remaining())
        buf.put(y, 0, yLen)
        val uLen = min(u.size, buf.remaining())
        buf.put(u, 0, uLen)
        val vLen = min(v.size, buf.remaining())
        buf.put(v, 0, vLen)
        return yLen + uLen + vLen
    }

    private fun encodeAudioClip(
        audioFile: File,
        audioStartMs: Long,
        durationMs: Long,
    ): EncodedAudio? {
        val extractor = MediaExtractor()
        var decoder: MediaCodec? = null
        var encoder: MediaCodec? = null
        try {
            extractor.setDataSource(audioFile.path)
            var trackIndex = -1
            var inputFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    trackIndex = i
                    inputFormat = fmt
                    break
                }
            }
            if (trackIndex < 0 || inputFormat == null) return null

            extractor.selectTrack(trackIndex)
            val mime = inputFormat.getString(MediaFormat.KEY_MIME) ?: return null
            var sampleRate = if (inputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                44_100
            }
            var channelCount = if (inputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            } else {
                2
            }
            if (sampleRate <= 0 || channelCount <= 0) return null

            val startUs = audioStartMs * 1_000L
            val endUs = startUs + durationMs * 1_000L
            val seekUs = max(0L, startUs - 1_000_000L)
            extractor.seekTo(seekUs, MediaExtractor.SEEK_TO_PREVIOUS_SYNC)

            decoder = MediaCodec.createDecoderByType(mime)
            decoder.configure(inputFormat, null, null, 0)
            decoder.start()

            val pcmOut = ByteArrayOutputStream()
            val decodeInfo = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var frameSize = channelCount * 2
            var targetBytes = (((durationMs * sampleRate) / 1000L) * frameSize).toInt()

            while (!outputDone && pcmOut.size() < targetBytes) {
                if (!inputDone) {
                    val inIdx = decoder.dequeueInputBuffer(CODEC_TIMEOUT_US)
                    if (inIdx >= 0) {
                        val inBuf = decoder.getInputBuffer(inIdx)
                        val sampleSize = if (inBuf != null) extractor.readSampleData(inBuf, 0) else -1
                        if (sampleSize < 0) {
                            decoder.queueInputBuffer(
                                inIdx,
                                0,
                                0,
                                0L,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            inputDone = true
                        } else {
                            val sampleTime = extractor.sampleTime
                            decoder.queueInputBuffer(inIdx, 0, sampleSize, sampleTime, 0)
                            extractor.advance()
                        }
                    }
                }

                val outIdx = decoder.dequeueOutputBuffer(decodeInfo, CODEC_TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val outFmt = decoder.outputFormat
                        if (outFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = outFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (outFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channelCount = outFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        }
                        frameSize = max(2, channelCount * 2)
                        targetBytes = (((durationMs * sampleRate) / 1000L) * frameSize).toInt()
                    }

                    outIdx >= 0 -> {
                        val outBuf = decoder.getOutputBuffer(outIdx)
                        if (outBuf != null && decodeInfo.size > 0) {
                            val bufPtsUs = decodeInfo.presentationTimeUs
                            val sampleFrames = decodeInfo.size / frameSize
                            val bufDurUs = if (sampleRate > 0) {
                                (sampleFrames.toLong() * 1_000_000L) / sampleRate
                            } else {
                                0L
                            }
                            val bufEndUs = bufPtsUs + bufDurUs

                            if (bufEndUs >= startUs && bufPtsUs <= endUs) {
                                outBuf.position(decodeInfo.offset)
                                outBuf.limit(decodeInfo.offset + decodeInfo.size)
                                val chunk = ByteArray(decodeInfo.size)
                                outBuf.get(chunk)

                                var skipBytes = 0
                                if (bufPtsUs < startUs) {
                                    val skipFrames = (((startUs - bufPtsUs) * sampleRate) / 1_000_000L).toInt()
                                    skipBytes = (skipFrames * frameSize).coerceIn(0, chunk.size)
                                }
                                val remainingTarget = max(0, targetBytes - pcmOut.size())
                                val rawTake = min(chunk.size - skipBytes, remainingTarget)
                                val alignedTake = (rawTake / frameSize) * frameSize
                                if (alignedTake > 0) {
                                    pcmOut.write(chunk, skipBytes, alignedTake)
                                }
                            } else if (bufPtsUs > endUs + 250_000L) {
                                outputDone = true
                            }
                        }
                        if ((decodeInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputDone = true
                        }
                        decoder.releaseOutputBuffer(outIdx, false)
                    }
                }
            }

            runCatching { decoder.stop() }
            runCatching { decoder.release() }
            decoder = null

            val pcm = pcmOut.toByteArray()
            if (pcm.size < frameSize * 64) return null

            applyLinearFadePcm16(pcm, sampleRate, channelCount, AUDIO_FADE_MS)

            val encFormat = MediaFormat.createAudioFormat(
                MediaFormat.MIMETYPE_AUDIO_AAC,
                sampleRate,
                channelCount,
            ).apply {
                setInteger(
                    MediaFormat.KEY_AAC_PROFILE,
                    MediaCodecInfo.CodecProfileLevel.AACObjectLC,
                )
                setInteger(MediaFormat.KEY_BIT_RATE, AUDIO_BITRATE)
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, max(16_384, frameSize * 4_096))
            }

            encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
            encoder.configure(encFormat, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            encoder.start()

            val samples = ArrayList<EncodedSample>()
            var aacFormat: MediaFormat? = null
            var offsetBytes = 0
            var eosSent = false
            var encDone = false
            val encInfo = MediaCodec.BufferInfo()
            var lastPtsUs = -1L

            while (!encDone) {
                if (!eosSent) {
                    val inIdx = encoder.dequeueInputBuffer(CODEC_TIMEOUT_US)
                    if (inIdx >= 0) {
                        if (offsetBytes >= pcm.size) {
                            val totalFramesFed = offsetBytes / frameSize
                            val eosPtsUs = (totalFramesFed.toLong() * 1_000_000L) / sampleRate
                            encoder.queueInputBuffer(
                                inIdx,
                                0,
                                0,
                                eosPtsUs,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                            )
                            eosSent = true
                        } else {
                            val inBuf = encoder.getInputBuffer(inIdx)
                            if (inBuf != null) {
                                inBuf.clear()
                                val maxChunk = min(inBuf.remaining(), pcm.size - offsetBytes)
                                val alignedChunk = (maxChunk / frameSize) * frameSize
                                if (alignedChunk > 0) {
                                    val ptsUs = ((offsetBytes / frameSize).toLong() * 1_000_000L) / sampleRate
                                    inBuf.put(pcm, offsetBytes, alignedChunk)
                                    encoder.queueInputBuffer(inIdx, 0, alignedChunk, ptsUs, 0)
                                    offsetBytes += alignedChunk
                                } else {
                                    offsetBytes = pcm.size
                                    encoder.queueInputBuffer(
                                        inIdx,
                                        0,
                                        0,
                                        0L,
                                        MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                    )
                                    eosSent = true
                                }
                            }
                        }
                    }
                }

                val outIdx = encoder.dequeueOutputBuffer(encInfo, CODEC_TIMEOUT_US)
                when {
                    outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        aacFormat = encoder.outputFormat
                    }

                    outIdx >= 0 -> {
                        val outBuf = encoder.getOutputBuffer(outIdx)
                        val isConfig = (encInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                        if (outBuf != null && encInfo.size > 0 && !isConfig) {
                            outBuf.position(encInfo.offset)
                            outBuf.limit(encInfo.offset + encInfo.size)
                            val data = ByteArray(encInfo.size)
                            outBuf.get(data)
                            var ptsUs = encInfo.presentationTimeUs
                            if (ptsUs <= lastPtsUs) {
                                ptsUs = lastPtsUs + 1_000L
                            }
                            lastPtsUs = ptsUs
                            samples.add(EncodedSample(data, ptsUs, encInfo.flags))
                        }
                        if ((encInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            encDone = true
                        }
                        encoder.releaseOutputBuffer(outIdx, false)
                    }
                }
            }

            return if (aacFormat != null && samples.isNotEmpty()) {
                EncodedAudio(aacFormat, samples)
            } else {
                null
            }
        } finally {
            decoder?.let {
                runCatching { it.stop() }
                runCatching { it.release() }
            }
            encoder?.let {
                runCatching { it.stop() }
                runCatching { it.release() }
            }
            runCatching { extractor.release() }
        }
    }

    private fun applyLinearFadePcm16(
        pcm: ByteArray,
        sampleRate: Int,
        channelCount: Int,
        fadeMs: Long,
    ) {
        val frameSize = channelCount * 2
        if (frameSize <= 0) return
        val totalFrames = pcm.size / frameSize
        val fadeFrames = min(totalFrames / 3, ((sampleRate * fadeMs) / 1000L).toInt())
        if (fadeFrames <= 0) return

        for (frame in 0 until totalFrames) {
            val gain = when {
                frame < fadeFrames -> frame.toFloat() / fadeFrames.toFloat()
                frame >= totalFrames - fadeFrames -> (totalFrames - 1 - frame).toFloat() / fadeFrames.toFloat()
                else -> continue
            }
            val frameOff = frame * frameSize
            for (ch in 0 until channelCount) {
                val i = frameOff + ch * 2
                val lo = pcm[i].toInt() and 0xFF
                val hi = pcm[i + 1].toInt() shl 8
                val sample = (hi or lo).toShort().toInt()
                val scaled = (sample * gain).roundToInt().coerceIn(-32768, 32767)
                pcm[i] = (scaled and 0xFF).toByte()
                pcm[i + 1] = ((scaled shr 8) and 0xFF).toByte()
            }
        }
    }
}
