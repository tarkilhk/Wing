package com.tarkilhk.wing

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.ext.SdkExtensions
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicBoolean

internal class PhotoLibraryChannel(
    binaryMessenger: BinaryMessenger,
    private val activity: Activity,
) {
    private val channel = MethodChannel(binaryMessenger, CHANNEL_NAME)
    private val executor = Executors.newSingleThreadExecutor()
    private val cacheRoot = File(activity.cacheDir, CACHE_DIRECTORY)

    @Volatile
    private var closed = false
    private var pending: PendingPick? = null

    private var permission: OneShotResult? = null
    private var shelf = emptyMap<Long, RecentMedia>()

    private fun loadRecent(result: OneShotResult) {
        executor.execute {
            val loaded = runCatching { loadMediaShelf(activity.applicationContext) }
            activity.runOnUiThread {
                if (closed) result.error("photo_library_cancelled", CANCELLED_ERROR, null)
                else loaded.fold({ page ->
                    shelf = page.items.associateBy { it.id }
                    result.success(page.data())
                }, {
                    shelf = emptyMap()
                    result.error("recent_failed", "Recent media could not be loaded.", null)
                })
            }
        }
    }

    fun permissionResult(code: Int): Boolean {
        if (code != MEDIA_PERMISSION) return false
        val result = permission ?: return true
        permission = null
        loadRecent(result)
        return true
    }

    init {
        channel.setMethodCallHandler { call, rawResult ->
            val result = OneShotResult(rawResult)
            if (closed || activity.isFinishing || activity.isDestroyed) {
                result.error("photo_library_unavailable", GENERIC_ERROR, null)
                return@setMethodCallHandler
            }
            if (pending != null) {
                result.error("already_active", ALREADY_ACTIVE_ERROR, null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "recent" -> {
                    loadRecent(result)
                    return@setMethodCallHandler
                }
                "requestRecent" -> {
                    if (permission != null) result.error("already_active", ALREADY_ACTIVE_ERROR, null)
                    else {
                        permission = result
                        try {
                            activity.requestPermissions(mediaPermissions(Build.VERSION.SDK_INT), MEDIA_PERMISSION)
                        } catch (_: Exception) {
                            permission = null
                            result.error("media_permission", GENERIC_ERROR, null)
                        }
                    }
                    return@setMethodCallHandler
                }
                "thumbnail" -> {
                    val item = shelf[call.argument<Number>("id")?.toLong()]
                    executor.execute {
                        val bytes = runCatching { item?.thumbnail(activity.contentResolver) }.getOrNull()
                        activity.runOnUiThread { result.success(if (closed) null else bytes) }
                    }
                    return@setMethodCallHandler
                }
                "pick" -> Unit
                else -> {
                    rawResult.notImplemented()
                    return@setMethodCallHandler
                }
            }
            val maxItems = (call.argument<Number>("maxItems")?.toInt() ?: DEFAULT_MAX_ITEMS)
                .coerceIn(1, MAX_ITEMS_CAP)
            val maxTotalBytes = (call.argument<Number>("maxTotalBytes")?.toLong() ?: DEFAULT_MAX_TOTAL_BYTES)
                .coerceIn(1L, DEFAULT_MAX_TOTAL_BYTES)
            val ids = call.argument<List<Number>>("recentIds")
            if (ids != null) {
                val uris = ids.mapNotNull { shelf[it.toLong()]?.uri }
                if (ids.isEmpty() || uris.distinct().size != ids.size || ids.size > maxItems) {
                    result.error("invalid_recent", GENERIC_ERROR, null)
                } else {
                    executor.execute {
                        copyBatch(activity.applicationContext, uris, PendingPick(result, maxItems, maxTotalBytes))
                    }
                }
                return@setMethodCallHandler
            }
            val intent = buildPhotoLibraryIntent(
                sdkInt = Build.VERSION.SDK_INT,
                rExtensionVersion = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R)
                } else {
                    0
                },
                maxItems = maxItems,
                pickImagesMaxLimit = {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU ||
                        (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                            SdkExtensions.getExtensionVersion(Build.VERSION_CODES.R) >= 2)
                    ) {
                        MediaStore.getPickImagesMaxLimit()
                    } else {
                        maxItems
                    }
                },
                canResolve = { candidate -> candidate.resolveActivity(activity.packageManager) != null },
            )
            pending = PendingPick(result, maxItems, maxTotalBytes)
            try {
                activity.startActivityForResult(intent, REQUEST_CODE)
            } catch (_: ActivityNotFoundException) {
                pending = null
                result.error("photo_library_unavailable", GENERIC_ERROR, null)
            } catch (_: Exception) {
                pending = null
                result.error("photo_library_unavailable", GENERIC_ERROR, null)
            }
        }
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val active = pending ?: return true
        pending = null
        if (closed) {
            active.result.error("photo_library_cancelled", CANCELLED_ERROR, null)
            return true
        }
        if (resultCode != Activity.RESULT_OK || data == null) {
            active.result.success(emptyList<Map<String, Any>>())
            return true
        }
        val uris = extractSelectedUris(data)
        if (uris.isEmpty()) {
            active.result.success(emptyList<Map<String, Any>>())
            return true
        }
        if (uris.size > active.maxItems) {
            active.result.error(
                "too_many_items",
                "You can attach up to ${active.maxItems} items at once.",
                null,
            )
            return true
        }
        val context = activity.applicationContext
        try {
            executor.execute {
                copyBatch(context, uris, active)
            }
        } catch (_: RejectedExecutionException) {
            postError(active.result, "photo_library_cancelled", CANCELLED_ERROR)
        }
        return true
    }

    fun close() {
        if (closed) return
        closed = true
        channel.setMethodCallHandler(null)
        val active = pending
        pending = null
        active?.result?.error("photo_library_cancelled", CANCELLED_ERROR, null)
        permission?.error("photo_library_cancelled", CANCELLED_ERROR, null)
        permission = null
        executor.shutdown()
    }

    private fun copyBatch(context: Context, uris: List<Uri>, active: PendingPick) {
        if (closed) {
            postError(active.result, "photo_library_cancelled", CANCELLED_ERROR)
            return
        }
        var batchDir: File? = null
        try {
            cleanupOldBatches(cacheRoot)
            batchDir = File(cacheRoot, UUID.randomUUID().toString())
            if (!batchDir.mkdirs()) {
                throw IllegalStateException("Unable to create photo library cache directory.")
            }
            val canonicalBatch = batchDir.canonicalPath
            val items = mutableListOf<Map<String, Any>>()
            var totalBytes = 0L
            for ((index, uri) in uris.withIndex()) {
                if (closed) {
                    batchDir.deleteRecursively()
                    postError(active.result, "photo_library_cancelled", CANCELLED_ERROR)
                    return
                }
                val item = copyUri(
                    context = context,
                    uri = uri,
                    index = index,
                    batchDir = batchDir,
                    canonicalBatch = canonicalBatch,
                    remainingBytes = active.maxTotalBytes - totalBytes,
                )
                totalBytes += item.byteLength
                items.add(
                    mapOf(
                        "path" to item.path,
                        "name" to item.name,
                        "mediaType" to item.mediaType,
                        "byteLength" to item.byteLength,
                    ),
                )
            }
            if (closed) {
                batchDir.deleteRecursively()
                postError(active.result, "photo_library_cancelled", CANCELLED_ERROR)
                return
            }
            activity.runOnUiThread {
                if (closed) {
                    batchDir.deleteRecursively()
                    active.result.error("photo_library_cancelled", CANCELLED_ERROR, null)
                } else {
                    active.result.success(items)
                }
            }
        } catch (_: PhotoLibraryTooLargeException) {
            batchDir?.deleteRecursively()
            postError(active.result, "too_large", TOO_LARGE_ERROR)
        } catch (_: Exception) {
            batchDir?.deleteRecursively()
            postError(active.result, "photo_library_failed", GENERIC_ERROR)
        }
    }

    private fun copyUri(
        context: Context,
        uri: Uri,
        index: Int,
        batchDir: File,
        canonicalBatch: String,
        remainingBytes: Long,
    ): CopiedMediaItem {
        if (remainingBytes <= 0L) throw PhotoLibraryTooLargeException()
        val resolver = context.contentResolver
        val rawMime = resolver.getType(uri)
            ?.substringBefore(';')
            ?.trim()
            ?.lowercase()
            .orEmpty()
        val rawName = queryDisplayName(context, uri)
        val displayName = normalizePhotoLibraryDisplayName(rawName, rawMime, index)
        val resolvedMime = resolvePhotoLibraryMimeType(rawMime, displayName)
        val destination = File(batchDir, "${index + 1}-$displayName")
        if (!destination.canonicalPath.startsWith("$canonicalBatch${File.separator}")) {
            throw SecurityException("Invalid photo library destination path.")
        }
        val input = resolver.openInputStream(uri)
            ?: throw IllegalStateException("Selected media stream is unavailable.")
        var copied = 0L
        input.use { stream ->
            FileOutputStream(destination).use { output ->
                val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                while (true) {
                    if (closed) throw IllegalStateException("Photo library cancelled.")
                    val read = stream.read(buffer)
                    if (read < 0) break
                    copied += read
                    if (copied > remainingBytes) throw PhotoLibraryTooLargeException()
                    output.write(buffer, 0, read)
                }
                output.flush()
            }
        }
        if (copied <= 0L) {
            throw IllegalStateException("Selected media is empty.")
        }
        return CopiedMediaItem(
            path = destination.absolutePath,
            name = displayName,
            mediaType = resolvedMime,
            byteLength = copied,
        )
    }

    private fun queryDisplayName(context: Context, uri: Uri): String? = try {
        context.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            if (!cursor.moveToFirst()) null else {
                val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (column < 0) null else cursor.getString(column)
            }
        }
    } catch (_: Exception) {
        null
    }

    private fun cleanupOldBatches(root: File) {
        if (!root.exists() && !root.mkdirs()) return
        val cutoff = System.currentTimeMillis() - BATCH_MAX_AGE_MS
        val existing = root.listFiles()
            ?.filter { it.isDirectory }
            ?.sortedByDescending { it.lastModified() }
            .orEmpty()
        existing.forEachIndexed { index, dir ->
            if (index >= MAX_RETAINED_BATCHES || dir.lastModified() in 1 until cutoff) {
                dir.deleteRecursively()
            }
        }
    }

    private fun postError(result: OneShotResult, code: String, message: String) {
        activity.runOnUiThread { result.error(code, message, null) }
    }

    private data class PendingPick(
        val result: OneShotResult,
        val maxItems: Int,
        val maxTotalBytes: Long,
    )

    private data class CopiedMediaItem(
        val path: String,
        val name: String,
        val mediaType: String,
        val byteLength: Long,
    )

    private class OneShotResult(private val delegate: MethodChannel.Result) {
        private val settled = AtomicBoolean(false)

        fun success(value: Any?) {
            if (settled.compareAndSet(false, true)) delegate.success(value)
        }

        fun error(code: String, message: String?, details: Any?) {
            if (settled.compareAndSet(false, true)) delegate.error(code, message, details)
        }
    }

    private class PhotoLibraryTooLargeException : Exception()

    companion object {
        const val CHANNEL_NAME = "com.tarkilhk.wing/photo_library"
        const val REQUEST_CODE = 9302
        private const val MEDIA_PERMISSION = 9303
        const val CACHE_DIRECTORY = "photo_library"
        const val DEFAULT_MAX_ITEMS = 40
        const val MAX_ITEMS_CAP = 40
        const val DEFAULT_MAX_TOTAL_BYTES = 128L * 1024L * 1024L
        private const val MAX_RETAINED_BATCHES = 4
        private const val BATCH_MAX_AGE_MS = 60L * 60L * 1000L
        private const val ALREADY_ACTIVE_ERROR = "Photo library is already open."
        private const val TOO_LARGE_ERROR = "Attachments are limited to 128 MiB total per draft."
        private const val CANCELLED_ERROR = "Photo library selection was cancelled."
        private const val GENERIC_ERROR = "Selected media could not be opened. Choose it again."
    }
}

internal fun buildPhotoLibraryIntent(
    sdkInt: Int,
    rExtensionVersion: Int,
    maxItems: Int,
    pickImagesMaxLimit: () -> Int,
    canResolve: (Intent) -> Boolean,
): Intent {
    val supportsPhotoPicker = sdkInt >= Build.VERSION_CODES.TIRAMISU ||
        (sdkInt >= Build.VERSION_CODES.R && rExtensionVersion >= 2)
    if (supportsPhotoPicker) {
        val picker = Intent(MediaStore.ACTION_PICK_IMAGES).apply {
            // Omitting intent.type shows both photos and videos in the Android Photo Picker.
            val systemMax = pickImagesMaxLimit().coerceAtLeast(1)
            val limit = maxItems.coerceIn(1, systemMax)
            if (limit > 1) {
                putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, limit)
            }
        }
        if (canResolve(picker)) return picker
    }
    return Intent(Intent.ACTION_GET_CONTENT).apply {
        type = "*/*"
        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("image/*", "video/*"))
        addCategory(Intent.CATEGORY_OPENABLE)
        putExtra(Intent.EXTRA_ALLOW_MULTIPLE, maxItems > 1)
    }
}

internal fun extractSelectedUris(data: Intent): List<Uri> {
    val selected = LinkedHashSet<Uri>()
    val clip = data.clipData
    if (clip != null) {
        for (index in 0 until clip.itemCount) {
            clip.getItemAt(index).uri?.let(selected::add)
        }
    }
    if (selected.isEmpty()) {
        data.data?.let(selected::add)
    }
    return selected.toList()
}

internal fun normalizePhotoLibraryDisplayName(
    rawName: String?,
    mimeType: String,
    index: Int,
): String {
    val sanitized = rawName
        ?.substringAfterLast('/')
        ?.substringAfterLast('\\')
        ?.replace(Regex("[^A-Za-z0-9._() -]"), "_")
        ?.trim()
        ?.take(150)
        ?.takeIf { it.isNotEmpty() && it != "." && it != ".." }
        ?: "media-${index + 1}"
    val dot = sanitized.lastIndexOf('.')
    val hasExtension = dot > 0 && dot < sanitized.length - 1
    if (hasExtension) return sanitized
    val extension = extensionForPhotoLibraryMimeType(mimeType) ?: return sanitized
    return "$sanitized.$extension"
}

internal fun resolvePhotoLibraryMimeType(rawMimeType: String, displayName: String): String {
    val normalized = rawMimeType.substringBefore(';').trim().lowercase()
    if (normalized.isNotEmpty() && normalized != "*/*" && normalized != "application/octet-stream") {
        return normalized
    }
    val extension = displayName.substringAfterLast('.', "").lowercase()
    if (extension.isNotEmpty()) {
        knownPhotoLibraryMimeTypes[extension]?.let { return it }
        MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)?.let { return it.lowercase() }
    }
    return "application/octet-stream"
}

internal fun extensionForPhotoLibraryMimeType(mimeType: String): String? {
    val normalized = mimeType.substringBefore(';').trim().lowercase()
    if (normalized.isEmpty()) return null
    knownPhotoLibraryExtensions[normalized]?.let { return it }
    return MimeTypeMap.getSingleton().getExtensionFromMimeType(normalized)?.lowercase()
}

private val knownPhotoLibraryExtensions = mapOf(
    "image/jpeg" to "jpg",
    "image/jpg" to "jpg",
    "image/png" to "png",
    "image/webp" to "webp",
    "image/gif" to "gif",
    "image/heic" to "heic",
    "image/heif" to "heif",
    "video/mp4" to "mp4",
    "video/quicktime" to "mov",
    "video/webm" to "webm",
    "video/x-matroska" to "mkv",
    "video/x-msvideo" to "avi",
    "video/mpeg" to "mpeg",
    "video/3gpp" to "3gp",
)

private val knownPhotoLibraryMimeTypes = mapOf(
    "jpg" to "image/jpeg",
    "jpeg" to "image/jpeg",
    "png" to "image/png",
    "webp" to "image/webp",
    "gif" to "image/gif",
    "heic" to "image/heic",
    "heif" to "image/heif",
    "mp4" to "video/mp4",
    "m4v" to "video/mp4",
    "mov" to "video/quicktime",
    "webm" to "video/webm",
    "mkv" to "video/x-matroska",
    "avi" to "video/x-msvideo",
    "mpeg" to "video/mpeg",
    "mpg" to "video/mpeg",
    "3gp" to "video/3gpp",
)
