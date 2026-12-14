package com.tarkilhk.wing

import android.Manifest.permission.*
import android.database.MatrixCursor
import java.io.File
import java.nio.file.Files
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class PhotoLibraryChannelTest {
    @Test
    fun grantsRespectAndroidVersionAndPartialAccess() {
        assertArrayEquals(arrayOf(READ_EXTERNAL_STORAGE), mediaPermissions(32))
        assertArrayEquals(arrayOf(READ_MEDIA_IMAGES, READ_MEDIA_VIDEO), mediaPermissions(33))
        assertArrayEquals(arrayOf(READ_MEDIA_IMAGES, READ_MEDIA_VIDEO, READ_MEDIA_VISUAL_USER_SELECTED),
            mediaPermissions(34))
    }

    @Test
    fun recentMediaKeepsProviderOrderAndOnlyThirtyVisualItems() {
        MatrixCursor(arrayOf("_id", "media_type", "duration")).use { rows ->
            rows.addRow(arrayOf<Any?>(50L, MediaStore.Files.FileColumns.MEDIA_TYPE_AUDIO, 300L))
            rows.addRow(arrayOf<Any?>(49L, MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO, 65432L))
            for (id in 48L downTo 1L) {
                rows.addRow(arrayOf<Any?>(id, MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE, null))
            }
            val items = recentItems(rows)
            assertEquals((49L downTo 20L).toList(), items.map { it.id })
            assertEquals(RecentMedia(49L, true, 65432L), items.first())
            assertEquals("content://media/external/video/media/49", items.first().uri.toString())
            assertEquals("content://media/external/images/media/48", items[1].uri.toString())
        }
    }

    @Test
    fun recoveryIgnoresIncompleteCameraFiles() {
        val dir = Files.createTempDirectory("wing-camera").toFile()
        try {
            val photo = File(dir, "camera.jpg").apply { createNewFile() }
            val video = File(dir, "recording.mp4").apply { writeText("partial") }
            File(dir, "taking.jpg").writeText("partial")
            assertEquals(0L, completedCapture(photo).length())
            assertTrue(video.renameTo(File(dir, "camera.mp4")))
            assertEquals("camera.mp4", completedCapture(photo).name)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun api33UsesPhotoPickerShowingPhotosAndVideosWithClampedMax() {
        val intent = buildPhotoLibraryIntent(
            sdkInt = Build.VERSION_CODES.TIRAMISU,
            rExtensionVersion = 0,
            maxItems = 40,
            pickImagesMaxLimit = { 25 },
            canResolve = { true },
        )

        assertEquals(MediaStore.ACTION_PICK_IMAGES, intent.action)
        // Omitting type shows both photos and videos in Android's Photo Picker.
        assertNull(intent.type)
        assertEquals(25, intent.getIntExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, -1))
    }

    @Test
    fun android11WithExtensionUsesPhotoPicker() {
        val intent = buildPhotoLibraryIntent(
            sdkInt = Build.VERSION_CODES.R,
            rExtensionVersion = 2,
            maxItems = 8,
            pickImagesMaxLimit = { 100 },
            canResolve = { true },
        )

        assertEquals(MediaStore.ACTION_PICK_IMAGES, intent.action)
        assertNull(intent.type)
        assertEquals(8, intent.getIntExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, -1))
    }

    @Test
    fun singleItemPhotoPickerOmitsMultiSelectExtra() {
        val intent = buildPhotoLibraryIntent(
            sdkInt = Build.VERSION_CODES.TIRAMISU,
            rExtensionVersion = 0,
            maxItems = 1,
            pickImagesMaxLimit = { 100 },
            canResolve = { true },
        )

        assertEquals(MediaStore.ACTION_PICK_IMAGES, intent.action)
        assertFalse(intent.hasExtra(MediaStore.EXTRA_PICK_IMAGES_MAX))
    }

    @Test
    fun fallsBackToImageAndVideoOnlyContentPickerWhenPhotoPickerUnavailable() {
        val older = buildPhotoLibraryIntent(
            sdkInt = Build.VERSION_CODES.Q,
            rExtensionVersion = 0,
            maxItems = 40,
            pickImagesMaxLimit = { 100 },
            canResolve = { true },
        )
        assertEquals(Intent.ACTION_GET_CONTENT, older.action)
        assertEquals("*/*", older.type)
        assertArrayEquals(
            arrayOf("image/*", "video/*"),
            older.getStringArrayExtra(Intent.EXTRA_MIME_TYPES),
        )
        assertTrue(older.hasCategory(Intent.CATEGORY_OPENABLE))
        assertTrue(older.getBooleanExtra(Intent.EXTRA_ALLOW_MULTIPLE, false))

        val unresolved = buildPhotoLibraryIntent(
            sdkInt = Build.VERSION_CODES.TIRAMISU,
            rExtensionVersion = 0,
            maxItems = 40,
            pickImagesMaxLimit = { 100 },
            canResolve = { false },
        )
        assertEquals(Intent.ACTION_GET_CONTENT, unresolved.action)
        assertArrayEquals(
            arrayOf("image/*", "video/*"),
            unresolved.getStringArrayExtra(Intent.EXTRA_MIME_TYPES),
        )
    }

    @Test
    fun extractsOrderedUniqueUrisFromClipDataAndSingleData() {
        val first = Uri.parse("content://media/picker/0/1")
        val second = Uri.parse("content://media/picker/0/2")
        val multi = Intent().apply {
            clipData = ClipData.newRawUri("media", first).apply {
                addItem(ClipData.Item(second))
                addItem(ClipData.Item(first))
            }
        }
        assertEquals(listOf(first, second), extractSelectedUris(multi))

        val single = Intent().apply { data = second }
        assertEquals(listOf(second), extractSelectedUris(single))
    }

    @Test
    fun normalizesExtensionlessPickerNamesAndResolvesVideoMimeTypes() {
        assertEquals(
            "1000012345.mp4",
            normalizePhotoLibraryDisplayName("1000012345", "video/mp4", 0),
        )
        assertEquals(
            "1000012346.jpg",
            normalizePhotoLibraryDisplayName("1000012346", "image/jpeg", 1),
        )
        assertEquals(
            "clip.mov",
            normalizePhotoLibraryDisplayName("../nested/clip.mov", "video/quicktime", 2),
        )
        assertEquals(
            "video/mp4",
            resolvePhotoLibraryMimeType("application/octet-stream", "clip.mp4"),
        )
        assertEquals(
            "video/quicktime",
            resolvePhotoLibraryMimeType("video/quicktime; codecs=avc1", "clip.mov"),
        )
    }

    @Test
    fun mediaPreviewConfinementAcceptsManagedFilesAndRejectsOutsideOrOversized() {
        val root = Files.createTempDirectory("wing-media-preview-test").toFile()
        val filesDir = File(root, "files").apply { mkdirs() }
        val cacheDir = File(root, "cache").apply { mkdirs() }
        val outsideDir = File(root, "outside").apply { mkdirs() }
        try {
            val staged = File(filesDir, "attachment_drafts/clip.bin").apply {
                parentFile?.mkdirs()
                writeBytes(byteArrayOf(1, 2, 3, 4))
            }
            val empty = File(cacheDir, "empty.bin").apply { createNewFile() }
            val outside = File(outsideDir, "secret.mp4").apply {
                writeBytes(byteArrayOf(5, 6, 7))
            }
            val roots = listOf(filesDir, cacheDir)

            assertEquals(staged.canonicalFile, resolveManagedLocalFile(staged.path, roots, 1024))
            assertNull(resolveManagedLocalFile(staged.path, roots, 2))
            assertNull(resolveManagedLocalFile(empty.path, roots, 1024))
            assertNull(resolveManagedLocalFile(outside.path, roots, 1024))
            assertNull(
                resolveManagedLocalFile(
                    "${filesDir.path}/../outside/secret.mp4",
                    roots,
                    1024,
                ),
            )
            assertTrue("video/mp4" in supportedVideoPreviewTypes)
            assertTrue("video/3gpp" in supportedVideoPreviewTypes)
            assertFalse("audio/mpeg" in supportedVideoPreviewTypes)
            assertEquals("3gp", extensionForMediaPreview("video/3gpp"))
        } finally {
            root.deleteRecursively()
        }
    }
}
