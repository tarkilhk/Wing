package com.tarkilhk.wing

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.math.min
import kotlin.math.roundToInt

internal class MediaPreviewChannel(
    binaryMessenger: BinaryMessenger,
    private val activity: Activity,
    private val isActivityResumed: () -> Boolean,
) {
    private val channel = MethodChannel(binaryMessenger, CHANNEL_NAME)
    private val executor = Executors.newSingleThreadExecutor()
    private val thumbnailExecutor = Executors.newFixedThreadPool(2)
    private val previewDirectory = File(activity.cacheDir, MEDIA_PREVIEW_CACHE_DIRECTORY)
    private val allowedLocalRoots = listOf(activity.filesDir, activity.cacheDir)

    @Volatile
    private var closed = false

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val mimeType = normalizedMimeType(call.argument<String>("mimeType"))
                    val title = safeTitle(call.argument<String>("title"))
                    if (closed) {
                        result.error("media_preview_closed", "Media preview is unavailable.", null)
                    } else if (bytes == null || bytes.isEmpty() || bytes.size > MAX_MEDIA_BYTES ||
                        mimeType !in supportedMediaPreviewTypes
                    ) {
                        result.error("media_preview_invalid", "This media could not be opened.", null)
                    } else {
                        open(bytes, title, mimeType, call.argument<Map<String, Any>>("appearance").orEmpty(), result)
                    }
                }
                "openFile" -> {
                    val path = call.argument<String>("path")
                    val mimeType = normalizedMimeType(call.argument<String>("mimeType"))
                    val title = safeTitle(call.argument<String>("title"))
                    if (closed) {
                        result.error("media_preview_closed", "Media preview is unavailable.", null)
                    } else if (path.isNullOrBlank() || mimeType !in supportedMediaPreviewTypes) {
                        result.error("media_preview_invalid", "This media could not be opened.", null)
                    } else {
                        openFile(path, title, mimeType, call.argument<Map<String, Any>>("appearance").orEmpty(), result)
                    }
                }
                "thumbnailFromFile" -> {
                    val path = call.argument<String>("path")
                    val maxWidth = clampedDimension(call.argument<Number>("maxWidth")?.toInt())
                    val maxHeight = clampedDimension(call.argument<Number>("maxHeight")?.toInt())
                    if (closed) {
                        result.error("media_preview_closed", "Media preview is unavailable.", null)
                    } else if (path.isNullOrBlank()) {
                        result.success(null)
                    } else {
                        thumbnailFromFile(path, maxWidth, maxHeight, result)
                    }
                }
                "thumbnailFromBytes" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val mimeType = normalizedMimeType(call.argument<String>("mimeType"))
                    val maxWidth = clampedDimension(call.argument<Number>("maxWidth")?.toInt())
                    val maxHeight = clampedDimension(call.argument<Number>("maxHeight")?.toInt())
                    if (closed) {
                        result.error("media_preview_closed", "Media preview is unavailable.", null)
                    } else if (bytes == null || bytes.isEmpty() || bytes.size > MAX_MEDIA_BYTES ||
                        mimeType !in supportedVideoPreviewTypes
                    ) {
                        result.success(null)
                    } else {
                        thumbnailFromBytes(bytes, mimeType, maxWidth, maxHeight, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    fun closeAll() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        executor.shutdown()
        thumbnailExecutor.shutdown()
    }

    private fun open(
        bytes: ByteArray,
        title: String,
        mimeType: String,
        appearance: Map<String, Any>,
        result: MethodChannel.Result,
    ) {
        try {
            executor.execute {
                if (closed) {
                    postError(result, "media_preview_closed", "Media preview is unavailable.")
                    return@execute
                }
                var output: File? = null
                try {
                    prepareDirectory()
                    cleanupOldFiles()
                    val extension = extensionForMediaPreview(mimeType)
                    output = File(previewDirectory, "${UUID.randomUUID()}.$extension")
                    FileOutputStream(output).use { stream ->
                        stream.write(bytes)
                        stream.fd.sync()
                    }
                    launchPreview(output, title, mimeType, appearance, result)
                } catch (_: Exception) {
                    output?.delete()
                    postError(result, "media_preview_failed", "This media could not be opened.")
                }
            }
        } catch (_: RejectedExecutionException) {
            result.error("media_preview_closed", "Media preview is unavailable.", null)
        }
    }

    private fun openFile(
        path: String,
        title: String,
        mimeType: String,
        appearance: Map<String, Any>,
        result: MethodChannel.Result,
    ) {
        try {
            executor.execute {
                if (closed) {
                    postError(result, "media_preview_closed", "Media preview is unavailable.")
                    return@execute
                }
                val source = resolveManagedLocalFile(path, allowedLocalRoots, MAX_MEDIA_BYTES.toLong())
                if (source == null) {
                    postError(result, "media_preview_invalid", "This media could not be opened.")
                    return@execute
                }
                var output: File? = null
                try {
                    prepareDirectory()
                    cleanupOldFiles()
                    val extension = extensionForMediaPreview(mimeType)
                    output = File(previewDirectory, "${UUID.randomUUID()}.$extension")
                    source.inputStream().use { input ->
                        FileOutputStream(output).use { stream ->
                            input.copyTo(stream)
                            stream.fd.sync()
                        }
                    }
                    launchPreview(output, title, mimeType, appearance, result)
                } catch (_: Exception) {
                    output?.delete()
                    postError(result, "media_preview_failed", "This media could not be opened.")
                }
            }
        } catch (_: RejectedExecutionException) {
            result.error("media_preview_closed", "Media preview is unavailable.", null)
        }
    }

    private fun launchPreview(
        savedFile: File,
        title: String,
        mimeType: String,
        appearance: Map<String, Any>,
        result: MethodChannel.Result,
    ) {
        activity.runOnUiThread {
            if (closed || activity.isFinishing || activity.isDestroyed ||
                !isActivityResumed()
            ) {
                savedFile.delete()
                result.error(
                    "media_preview_inactive",
                    "This media could not be opened.",
                    null,
                )
                return@runOnUiThread
            }
            try {
                activity.startActivity(
                    Intent(activity, MediaPreviewActivity::class.java).apply {
                        putExtra(MediaPreviewActivity.EXTRA_FILE_NAME, savedFile.name)
                        putExtra(MediaPreviewActivity.EXTRA_TITLE, title)
                        putExtra(MediaPreviewActivity.EXTRA_MIME_TYPE, mimeType)
                        for (key in listOf("dark", "surface", "text", "accent", "onAccent", "error")) {
                            (appearance[key] as? Number)?.let {
                                putExtra("studio_$key", it.toInt())
                            }
                        }
                    },
                )
                result.success(true)
            } catch (_: Exception) {
                savedFile.delete()
                result.error(
                    "media_preview_failed",
                    "This media could not be opened.",
                    null,
                )
            }
        }
    }

    private fun thumbnailFromFile(
        path: String,
        maxWidth: Int,
        maxHeight: Int,
        result: MethodChannel.Result,
    ) {
        try {
            thumbnailExecutor.execute {
                if (closed) {
                    postSuccess(result, null)
                    return@execute
                }
                val file = resolveManagedLocalFile(path, allowedLocalRoots, MAX_THUMBNAIL_FILE_BYTES)
                val payload = file?.let { extractVideoThumbnail(it, maxWidth, maxHeight) }
                postSuccess(result, payload)
            }
        } catch (_: RejectedExecutionException) {
            result.success(null)
        }
    }

    private fun thumbnailFromBytes(
        bytes: ByteArray,
        mimeType: String,
        maxWidth: Int,
        maxHeight: Int,
        result: MethodChannel.Result,
    ) {
        try {
            thumbnailExecutor.execute {
                if (closed) {
                    postSuccess(result, null)
                    return@execute
                }
                var tempFile: File? = null
                val payload = try {
                    prepareDirectory()
                    val extension = extensionForMediaPreview(mimeType)
                    tempFile = File(previewDirectory, "thumb-${UUID.randomUUID()}.$extension")
                    FileOutputStream(tempFile).use { stream ->
                        stream.write(bytes)
                    }
                    extractVideoThumbnail(tempFile, maxWidth, maxHeight)
                } catch (_: Exception) {
                    null
                } finally {
                    tempFile?.delete()
                }
                postSuccess(result, payload)
            }
        } catch (_: RejectedExecutionException) {
            result.success(null)
        }
    }

    private fun prepareDirectory() {
        if ((!previewDirectory.exists() && !previewDirectory.mkdirs()) || !previewDirectory.isDirectory) {
            throw IllegalStateException()
        }
    }

    private fun cleanupOldFiles() {
        val cutoff = System.currentTimeMillis() - ORPHAN_MAX_AGE_MS
        previewDirectory.listFiles()
            ?.asSequence()
            ?.filter { it.isFile && it.lastModified() in 1 until cutoff }
            ?.take(MAX_ORPHANS_PER_OPEN)
            ?.forEach { it.delete() }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        activity.runOnUiThread { result.error(code, message, null) }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        activity.runOnUiThread { result.success(value) }
    }

    private fun normalizedMimeType(raw: String?): String = raw
        ?.substringBefore(';')
        ?.trim()
        ?.lowercase()
        .orEmpty()

    private fun clampedDimension(raw: Int?): Int = (raw ?: DEFAULT_THUMBNAIL_MAX_PX).coerceIn(64, 1024)

    private fun safeTitle(raw: String?): String = raw
        ?.substringAfterLast('/')
        ?.substringAfterLast('\\')
        ?.replace(Regex("[\\p{Cntrl}]"), "")
        ?.trim()
        ?.take(120)
        ?.takeIf { it.isNotEmpty() }
        ?: "Media preview"

    private companion object {
        const val CHANNEL_NAME = "com.tarkilhk.wing/media_preview"
        const val MAX_MEDIA_BYTES = 32 * 1024 * 1024
        const val MAX_THUMBNAIL_FILE_BYTES = 128L * 1024L * 1024L
        const val DEFAULT_THUMBNAIL_MAX_PX = 512
        const val MAX_ORPHANS_PER_OPEN = 32
        const val ORPHAN_MAX_AGE_MS = 24L * 60L * 60L * 1_000L
    }
}

internal const val MEDIA_PREVIEW_CACHE_DIRECTORY = "media_previews"

internal fun resolveManagedLocalFile(
    rawPath: String?,
    allowedRoots: List<File>,
    maxBytes: Long,
): File? {
    if (rawPath.isNullOrBlank()) return null
    val candidate = runCatching { File(rawPath).canonicalFile }.getOrNull() ?: return null
    if (!candidate.isFile) return null
    val size = candidate.length()
    if (size !in 1..maxBytes) return null
    val inAllowedRoot = allowedRoots.any { root ->
        val canonicalRoot = runCatching { root.canonicalFile }.getOrNull() ?: return@any false
        val rootPath = canonicalRoot.path
        val filePath = candidate.path
        filePath == rootPath || filePath.startsWith("$rootPath${File.separator}")
    }
    return candidate.takeIf { inAllowedRoot }
}

internal fun extractVideoThumbnail(file: File, maxWidth: Int, maxHeight: Int): Map<String, Any>? {
    val retriever = MediaMetadataRetriever()
    try {
        retriever.setDataSource(file.absolutePath)
        val durationMs = retriever
            .extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            ?.toLongOrNull()
            ?.takeIf { it > 0L }
        val targetUs = if (durationMs != null && durationMs >= 1_500L) 1_000_000L else 0L
        val rawBitmap = scaledVideoFrame(retriever, targetUs, maxWidth, maxHeight)
            ?: (if (targetUs != 0L) scaledVideoFrame(retriever, 0L, maxWidth, maxHeight) else null)
            ?: retriever.getFrameAtTime(-1L, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            ?: return null
        val boundedBitmap = boundBitmap(rawBitmap, maxWidth, maxHeight)
        try {
            val width = boundedBitmap.width
            val height = boundedBitmap.height
            val output = ByteArrayOutputStream()
            if (!boundedBitmap.compress(Bitmap.CompressFormat.JPEG, 82, output)) return null
            val encoded = output.toByteArray()
            if (encoded.isEmpty()) return null
            return buildMap {
                put("bytes", encoded)
                if (durationMs != null) put("durationMs", durationMs)
                if (width > 0) put("width", width)
                if (height > 0) put("height", height)
            }
        } finally {
            if (boundedBitmap !== rawBitmap) boundedBitmap.recycle()
            rawBitmap.recycle()
        }
    } catch (_: Exception) {
        return null
    } finally {
        runCatching { retriever.release() }
    }
}

private fun scaledVideoFrame(
    retriever: MediaMetadataRetriever,
    timeUs: Long,
    maxWidth: Int,
    maxHeight: Int,
): Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
    retriever.getScaledFrameAtTime(
        timeUs,
        MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
        maxWidth,
        maxHeight,
    )
} else {
    retriever.getFrameAtTime(timeUs, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
}

private fun boundBitmap(bitmap: Bitmap, maxWidth: Int, maxHeight: Int): Bitmap {
    val width = bitmap.width
    val height = bitmap.height
    if (width <= 0 || height <= 0 || (width <= maxWidth && height <= maxHeight)) return bitmap
    val scale = min(maxWidth.toFloat() / width, maxHeight.toFloat() / height)
    val targetWidth = (width * scale).roundToInt().coerceAtLeast(1)
    val targetHeight = (height * scale).roundToInt().coerceAtLeast(1)
    return Bitmap.createScaledBitmap(bitmap, targetWidth, targetHeight, true)
}

private val mediaPreviewExtensions = mapOf(
    "audio/aac" to "aac",
    "audio/flac" to "flac",
    "audio/mp4" to "m4a",
    "audio/mpeg" to "mp3",
    "audio/ogg" to "ogg",
    "audio/wav" to "wav",
    "audio/webm" to "weba",
    "audio/x-wav" to "wav",
    "video/3gpp" to "3gp",
    "video/mp4" to "mp4",
    "video/mpeg" to "mpeg",
    "video/quicktime" to "mov",
    "video/webm" to "webm",
    "video/x-matroska" to "mkv",
    "video/x-msvideo" to "avi",
)

internal val supportedMediaPreviewTypes = mediaPreviewExtensions.keys

internal val supportedVideoPreviewTypes = mediaPreviewExtensions.keys.filterTo(mutableSetOf()) {
    it.startsWith("video/")
}

internal fun extensionForMediaPreview(mimeType: String): String =
    mediaPreviewExtensions.getValue(mimeType)
