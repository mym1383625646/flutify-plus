package com.flutify.music.flutify_app

import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Shares generated PNG/MP4 lyric cards and Stories exclusively from cache/flutify-shares/. */
object SharePlugin {
    private const val INSTAGRAM_PACKAGE = "com.instagram.android"
    private const val ACTION_ADD_TO_STORY = "com.instagram.share.ADD_TO_STORY"
    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private fun resolveShareFile(
        activity: MainActivity,
        path: String,
        allowedExtensions: Set<String>,
    ): File {
        val file = File(path).canonicalFile
        val root = File(activity.cacheDir, "flutify-shares").canonicalFile
        val ext = file.extension.lowercase()
        require(
            file.path.startsWith(root.path + File.separator) &&
                file.isFile &&
                ext in allowedExtensions,
        ) {
            "Invalid share file path"
        }
        return file
    }

    private fun launchChooser(
        activity: MainActivity,
        uri: Uri,
        mimeType: String,
        text: String?,
    ) {
        val sendIntent = Intent(Intent.ACTION_SEND).apply {
            type = mimeType
            putExtra(Intent.EXTRA_STREAM, uri)
            if (!text.isNullOrBlank()) {
                putExtra(Intent.EXTRA_TEXT, text)
            }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        activity.startActivity(
            Intent.createChooser(sendIntent, null).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            },
        )
    }

    fun register(engine: FlutterEngine, activity: MainActivity) {
        MethodChannel(engine.dartExecutor.binaryMessenger, "flutify/share")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareImage" -> {
                        try {
                            val path = call.argument<String>("path") ?: error("Missing image path")
                            val text = call.argument<String>("text")
                            val file = resolveShareFile(activity, path, setOf("png"))
                            val uri = FileProvider.getUriForFile(
                                activity,
                                "${activity.packageName}.updates",
                                file,
                            )
                            launchChooser(activity, uri, "image/png", text)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_IMAGE", e.message, null)
                        }
                    }

                    "shareVideo" -> {
                        try {
                            val path = call.argument<String>("path") ?: error("Missing video path")
                            val text = call.argument<String>("text")
                            val file = resolveShareFile(activity, path, setOf("mp4"))
                            val uri = FileProvider.getUriForFile(
                                activity,
                                "${activity.packageName}.updates",
                                file,
                            )
                            launchChooser(activity, uri, "video/mp4", text)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SHARE_VIDEO", e.message, null)
                        }
                    }

                    "shareInstagramStory" -> {
                        try {
                            val path = call.argument<String>("path") ?: error("Missing story path")
                            val file = resolveShareFile(activity, path, setOf("mp4", "png"))
                            val mimeType = if (file.extension.equals("mp4", ignoreCase = true)) {
                                "video/mp4"
                            } else {
                                "image/png"
                            }
                            val uri = FileProvider.getUriForFile(
                                activity,
                                "${activity.packageName}.updates",
                                file,
                            )
                            val storyIntent = Intent(ACTION_ADD_TO_STORY).apply {
                                setDataAndType(uri, mimeType)
                                setPackage(INSTAGRAM_PACKAGE)
                                putExtra("source_application", activity.packageName)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            if (storyIntent.resolveActivity(activity.packageManager) != null) {
                                activity.grantUriPermission(
                                    INSTAGRAM_PACKAGE,
                                    uri,
                                    Intent.FLAG_GRANT_READ_URI_PERMISSION,
                                )
                                activity.startActivity(storyIntent)
                                result.success("instagram")
                            } else {
                                launchChooser(activity, uri, mimeType, null)
                                result.success("chooser")
                            }
                        } catch (e: Exception) {
                            result.error("SHARE_INSTAGRAM_STORY", e.message, null)
                        }
                    }

                    "saveVideoToGallery" -> {
                        try {
                            val path = call.argument<String>("path") ?: error("Missing video path")
                            val rawName = call.argument<String>("displayName")?.trim().orEmpty()
                            val file = resolveShareFile(activity, path, setOf("mp4"))
                            val stem = rawName
                                .replace(Regex("[\\\\/:*?\"<>|\\s]+"), "_")
                                .removeSuffix(".mp4")
                                .trim('_')
                                .ifEmpty { file.nameWithoutExtension }
                                .take(50)
                            val displayName = "$stem.mp4"

                            ioExecutor.execute {
                                try {
                                    saveMp4ToGallery(activity, file, displayName)
                                    mainHandler.post { result.success(true) }
                                } catch (e: Exception) {
                                    mainHandler.post {
                                        result.error("SAVE_GALLERY", e.message, null)
                                    }
                                }
                            }
                        } catch (e: Exception) {
                            result.error("SAVE_GALLERY", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    private fun saveMp4ToGallery(activity: MainActivity, sourceFile: File, displayName: String) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = activity.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, displayName)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(
                    MediaStore.Video.Media.RELATIVE_PATH,
                    "${Environment.DIRECTORY_MOVIES}/Flutify+",
                )
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
                ?: error("Failed to create MediaStore video entry")
            try {
                resolver.openOutputStream(uri)?.use { out ->
                    sourceFile.inputStream().use { input ->
                        input.copyTo(out)
                    }
                } ?: error("Failed to open MediaStore output stream")
                values.clear()
                values.put(MediaStore.Video.Media.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val moviesDir = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES),
                "Flutify+",
            )
            moviesDir.mkdirs()
            val dest = File(moviesDir, displayName)
            sourceFile.copyTo(dest, overwrite = true)
            MediaScannerConnection.scanFile(
                activity,
                arrayOf(dest.absolutePath),
                arrayOf("video/mp4"),
                null,
            )
        }
    }
}
