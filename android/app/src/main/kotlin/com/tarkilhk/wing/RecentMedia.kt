package com.tarkilhk.wing

import android.Manifest.permission.*
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.MediaStore.Files.FileColumns as Column
import android.util.Size
import java.io.ByteArrayOutputStream

internal const val RECENT_LIMIT = 30

internal fun mediaPermissions(sdk: Int) = when {
    sdk >= 34 -> arrayOf(READ_MEDIA_IMAGES, READ_MEDIA_VIDEO, READ_MEDIA_VISUAL_USER_SELECTED)
    sdk >= 33 -> arrayOf(READ_MEDIA_IMAGES, READ_MEDIA_VIDEO)
    else -> arrayOf(READ_EXTERNAL_STORAGE)
}

internal data class RecentMedia(val id: Long, val video: Boolean, val duration: Long) {
    val uri: Uri get() = ContentUris.withAppendedId(
        if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
        id,
    )
    fun data() = mapOf("id" to id, "video" to video, "duration" to duration)

    fun thumbnail(resolver: ContentResolver): ByteArray {
        val bitmap = resolver.loadThumbnail(uri, Size(288, 288), null)
        try {
            return ByteArrayOutputStream().use {
                check(bitmap.compress(Bitmap.CompressFormat.JPEG, 84, it))
                it.toByteArray()
            }
        } finally {
            bitmap.recycle()
        }
    }
}

internal data class MediaShelf(val items: List<RecentMedia>, val full: Boolean, val camera: Boolean) {
    fun data() = mapOf("items" to items.map { it.data() }, "full" to full, "camera" to camera)
}

internal fun loadMediaShelf(context: Context): MediaShelf {
    fun granted(name: String) = context.checkSelfPermission(name) == PackageManager.PERMISSION_GRANTED
    val permissions = mediaPermissions(Build.VERSION.SDK_INT)
    val full = permissions.take(2).all(::granted)
    val camera = granted(CAMERA)
    if (permissions.none(::granted)) return MediaShelf(emptyList(), false, camera)
    // MediaStore applies Android's selected-item and per-type grants to this query.
    val args = Bundle().apply {
        putString(ContentResolver.QUERY_ARG_SQL_SELECTION,
            "${Column.MEDIA_TYPE} IN (${Column.MEDIA_TYPE_IMAGE},${Column.MEDIA_TYPE_VIDEO}) AND ${Column.SIZE}>0 AND ${Column.IS_PENDING}=0")
        putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "${Column.DATE_ADDED} DESC, ${Column._ID} DESC")
        putInt(ContentResolver.QUERY_ARG_LIMIT, RECENT_LIMIT)
    }
    val items = context.contentResolver.query(
        MediaStore.Files.getContentUri("external"),
        arrayOf(Column._ID, Column.MEDIA_TYPE, Column.DURATION), args, null,
    )?.use(::recentItems).orEmpty()
    return MediaShelf(items, full, camera)
}

internal fun recentItems(rows: Cursor): List<RecentMedia> = buildList {
    while (size < RECENT_LIMIT && rows.moveToNext()) {
        val type = rows.getInt(1)
        if (type == Column.MEDIA_TYPE_IMAGE || type == Column.MEDIA_TYPE_VIDEO) {
            add(RecentMedia(rows.getLong(0), type == Column.MEDIA_TYPE_VIDEO, rows.getLong(2)))
        }
    }
}
