package com.tarkilhk.wing

import android.content.Intent
import android.content.res.Configuration
import android.graphics.Rect
import android.os.Bundle
import android.util.Size
import android.view.Gravity
import android.view.OrientationEventListener
import android.view.Surface
import android.view.View
import android.view.View.MeasureSpec
import android.widget.FrameLayout
import androidx.camera.core.ImageCapture
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.video.Recorder
import androidx.camera.video.VideoCapture
import androidx.camera.view.PreviewView
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.nio.file.Files

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class CaptureActivityTest {

    @Test
    fun resolveCaptureRotationMapsAllFourPhysicalOrientationsAndHysteresis() {
        // Initial sensor sample uses exact 45-degree quadrant boundaries.
        assertEquals(Surface.ROTATION_0, resolveCaptureRotation(0, null))
        assertEquals(Surface.ROTATION_0, resolveCaptureRotation(44, null))
        assertEquals(Surface.ROTATION_0, resolveCaptureRotation(315, null))
        assertEquals(Surface.ROTATION_0, resolveCaptureRotation(359, null))
        assertEquals(Surface.ROTATION_270, resolveCaptureRotation(45, null))
        assertEquals(Surface.ROTATION_270, resolveCaptureRotation(90, null))
        assertEquals(Surface.ROTATION_270, resolveCaptureRotation(134, null))
        assertEquals(Surface.ROTATION_180, resolveCaptureRotation(135, null))
        assertEquals(Surface.ROTATION_180, resolveCaptureRotation(180, null))
        assertEquals(Surface.ROTATION_180, resolveCaptureRotation(224, null))
        assertEquals(Surface.ROTATION_90, resolveCaptureRotation(225, null))
        assertEquals(Surface.ROTATION_90, resolveCaptureRotation(270, null))
        assertEquals(Surface.ROTATION_90, resolveCaptureRotation(314, null))

        // Hysteresis prevents diagonal jitter near 45 degrees once an orientation is established.
        assertEquals(Surface.ROTATION_0, resolveCaptureRotation(48, Surface.ROTATION_0))
        assertEquals(Surface.ROTATION_270, resolveCaptureRotation(50, Surface.ROTATION_0))
        assertEquals(Surface.ROTATION_270, resolveCaptureRotation(41, Surface.ROTATION_270))
        assertEquals(Surface.ROTATION_0, resolveCaptureRotation(40, Surface.ROTATION_270))
        assertEquals(Surface.ROTATION_0, resolveCaptureRotation(312, Surface.ROTATION_0))
        assertEquals(Surface.ROTATION_90, resolveCaptureRotation(310, Surface.ROTATION_0))

        // Flat device (ORIENTATION_UNKNOWN) preserves the last known capture orientation.
        assertEquals(
            Surface.ROTATION_90,
            resolveCaptureRotation(OrientationEventListener.ORIENTATION_UNKNOWN, Surface.ROTATION_90),
        )
        assertEquals(
            Surface.ROTATION_0,
            resolveCaptureRotation(OrientationEventListener.ORIENTATION_UNKNOWN, null),
        )
    }

    @Test
    fun isLandscapeViewportPrefersMeasuredDimensionsOverConfigOrientation() {
        assertTrue(isLandscapeViewport(844, 390, Configuration.ORIENTATION_PORTRAIT))
        assertFalse(isLandscapeViewport(390, 844, Configuration.ORIENTATION_LANDSCAPE))
        assertTrue(isLandscapeViewport(0, 0, Configuration.ORIENTATION_LANDSCAPE))
        assertFalse(isLandscapeViewport(0, 0, Configuration.ORIENTATION_PORTRAIT))
    }

    @Test
    @Config(qualifiers = "w390dp-h844dp-port")
    fun portraitLayoutUsesFullScreenPreviewAndBottomOverlayControlsWithoutOverlap() {
        val dir = Files.createTempDirectory("wing-capture-port").toFile()
        try {
            val intent = Intent().putExtra(CaptureActivity.OUTPUT, File(dir, "camera.jpg").absolutePath)
            val controller = Robolectric.buildActivity(CaptureActivity::class.java, intent).setup()
            val activity = controller.get()

            assertEquals(PreviewView.ScaleType.FILL_CENTER, activity.preview.scaleType)
            assertFalse(activity.isLandscapeControls)

            val insets = WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.systemBars(), Insets.of(0, 32, 0, 24))
                .build()
            ViewCompat.dispatchApplyWindowInsets(activity.controls, insets)
            measureAndLayout(activity.root, 390, 844)

            // Preview fills the entire root edge-to-edge while insets pad only the overlay controls.
            assertEquals(Rect(0, 0, 390, 844), boundsIn(activity.preview, activity.root))
            assertEquals(0, activity.root.paddingTop)
            assertEquals(0, activity.root.paddingBottom)
            assertEquals(32, activity.controls.paddingTop)
            assertEquals(24, activity.controls.paddingBottom)

            val closeRect = boundsIn(activity.closeButton, activity.root)
            val hdRect = boundsIn(activity.hdButton, activity.root)
            val statusRect = boundsIn(activity.statusPill, activity.root)
            val modesRect = boundsIn(activity.modes, activity.root)
            val shutterRect = boundsIn(activity.shutter, activity.root)

            assertTrue("Close button must be at least 48dp", closeRect.width() >= 48 && closeRect.height() >= 48)
            assertTrue("HD toggle must be at least 48dp", hdRect.width() >= 48 && hdRect.height() >= 48)
            assertTrue("Shutter must be at least 48dp", shutterRect.width() >= 48 && shutterRect.height() >= 48)
            assertTrue("Modes must sit above shutter in portrait", modesRect.bottom <= shutterRect.top)
            assertFalse("Close and HD must not overlap", Rect.intersects(closeRect, hdRect))
            assertFalse("HD and status must not overlap", Rect.intersects(hdRect, statusRect))
            assertFalse("Close and modes must not overlap", Rect.intersects(closeRect, modesRect))
            assertFalse("Modes and shutter must not overlap", Rect.intersects(modesRect, shutterRect))

            val shutterLp = activity.shutter.layoutParams as FrameLayout.LayoutParams
            assertEquals(Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL, shutterLp.gravity)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    @Config(qualifiers = "w390dp-h844dp-port")
    fun landscapeConfigurationChangeKeepsFullScreenPreviewAndMovesShutterToRightEdge() {
        val dir = Files.createTempDirectory("wing-capture-land").toFile()
        try {
            val intent = Intent().putExtra(CaptureActivity.OUTPUT, File(dir, "camera.jpg").absolutePath)
            val controller = Robolectric.buildActivity(CaptureActivity::class.java, intent).setup()
            val activity = controller.get()

            val landscapeConfig = Configuration(activity.resources.configuration).apply {
                orientation = Configuration.ORIENTATION_LANDSCAPE
                screenWidthDp = 844
                screenHeightDp = 390
                fontScale = 2.0f
            }
            activity.onConfigurationChanged(landscapeConfig)
            assertTrue(activity.isLandscapeControls)

            val insets = WindowInsetsCompat.Builder()
                .setInsets(WindowInsetsCompat.Type.systemBars(), Insets.of(40, 24, 36, 16))
                .build()
            ViewCompat.dispatchApplyWindowInsets(activity.controls, insets)
            measureAndLayout(activity.root, 844, 390)

            // Preview still fills 100% of the landscape screen with zero letterboxing container.
            assertEquals(Rect(0, 0, 844, 390), boundsIn(activity.preview, activity.root))
            assertEquals(PreviewView.ScaleType.FILL_CENTER, activity.preview.scaleType)

            val closeRect = boundsIn(activity.closeButton, activity.root)
            val hdRect = boundsIn(activity.hdButton, activity.root)
            val statusRect = boundsIn(activity.statusPill, activity.root)
            val modesRect = boundsIn(activity.modes, activity.root)
            val shutterRect = boundsIn(activity.shutter, activity.root)

            val shutterLp = activity.shutter.layoutParams as FrameLayout.LayoutParams
            assertEquals(Gravity.END or Gravity.CENTER_VERTICAL, shutterLp.gravity)
            assertTrue("Shutter must stay within safe right inset", shutterRect.right <= 844 - 36)
            assertTrue("HD toggle must stay within safe right inset", hdRect.right <= 844 - 36)
            assertTrue("Close must stay within safe left inset", closeRect.left >= 40)
            assertFalse("Close and status must not overlap", Rect.intersects(closeRect, statusRect))
            assertFalse("Status and HD must not overlap", Rect.intersects(statusRect, hdRect))
            assertFalse("HD and shutter must not overlap", Rect.intersects(hdRect, shutterRect))
            assertFalse("Status and shutter must not overlap", Rect.intersects(statusRect, shutterRect))
            assertFalse("Modes and shutter must not overlap even at 200% font scale", Rect.intersects(modesRect, shutterRect))
            assertFalse("Close and modes must not overlap", Rect.intersects(closeRect, modesRect))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    @Config(qualifiers = "w390dp-h844dp-port")
    fun physicalPhoneOrientationUpdatesImageAndVideoTargetRotationUnderRotationLock() {
        val dir = Files.createTempDirectory("wing-capture-rot").toFile()
        try {
            val intent = Intent().putExtra(CaptureActivity.OUTPUT, File(dir, "camera.jpg").absolutePath)
            val controller = Robolectric.buildActivity(CaptureActivity::class.java, intent).setup()
            val activity = controller.get()

            val imageCapture = ImageCapture.Builder().setTargetRotation(Surface.ROTATION_0).build()
            val videoCapture = VideoCapture.Builder(Recorder.Builder().build())
                .setTargetRotation(Surface.ROTATION_0)
                .build()
            activity.image = imageCapture
            activity.video = videoCapture

            // Rotate phone 90° counter-clockwise (landscape-left) while display stays locked to portrait.
            activity.onDeviceOrientationDegrees(270)
            assertEquals(Surface.ROTATION_90, activity.currentCaptureRotation)
            assertEquals(Surface.ROTATION_90, imageCapture.targetRotation)
            assertEquals(Surface.ROTATION_90, videoCapture.targetRotation)

            // Rotate phone 90° clockwise (landscape-right).
            activity.onDeviceOrientationDegrees(90)
            assertEquals(Surface.ROTATION_270, activity.currentCaptureRotation)
            assertEquals(Surface.ROTATION_270, imageCapture.targetRotation)
            assertEquals(Surface.ROTATION_270, videoCapture.targetRotation)

            // Lay phone flat on a desk: retain last known orientation.
            activity.onDeviceOrientationDegrees(OrientationEventListener.ORIENTATION_UNKNOWN)
            assertEquals(Surface.ROTATION_270, activity.currentCaptureRotation)
            assertEquals(Surface.ROTATION_270, imageCapture.targetRotation)

            // Rotate phone upside-down, then back upright.
            activity.onDeviceOrientationDegrees(180)
            assertEquals(Surface.ROTATION_180, imageCapture.targetRotation)
            activity.onDeviceOrientationDegrees(0)
            assertEquals(Surface.ROTATION_0, imageCapture.targetRotation)
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun captureQualityDefaultsToStandardAndPromotesPhotoAndVideoWhenHdIsEnabled() {
        val standardPhoto = buildCaptureImageUseCase(Surface.ROTATION_0, highDefinition = false)
        assertEquals(STANDARD_PHOTO_JPEG_QUALITY, standardPhoto.jpegQuality)
        assertEquals(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY, standardPhoto.captureMode)
        assertEquals(
            Size(STANDARD_PHOTO_MAX_LONG_EDGE, STANDARD_PHOTO_MAX_SHORT_EDGE),
            standardPhoto.resolutionSelector?.resolutionStrategy?.boundSize,
        )

        val hdPhoto = buildCaptureImageUseCase(Surface.ROTATION_90, highDefinition = true)
        assertEquals(HD_PHOTO_JPEG_QUALITY, hdPhoto.jpegQuality)
        assertEquals(ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY, hdPhoto.captureMode)
        assertEquals(
            ResolutionStrategy.HIGHEST_AVAILABLE_STRATEGY,
            hdPhoto.resolutionSelector?.resolutionStrategy,
        )
        assertEquals(Surface.ROTATION_90, hdPhoto.targetRotation)

        val standardRecorder = buildCaptureVideoRecorder(highDefinition = false)
        assertEquals(STANDARD_VIDEO_BITRATE_BPS, standardRecorder.targetVideoEncodingBitRate)
        assertTrue(
            "Standard video should target 720p HD",
            standardRecorder.qualitySelector.toString().contains("HD"),
        )
        assertFalse(
            "Standard video must not request 1080p FHD",
            standardRecorder.qualitySelector.toString().contains("FHD"),
        )

        val hdRecorder = buildCaptureVideoRecorder(highDefinition = true)
        assertEquals(0, hdRecorder.targetVideoEncodingBitRate)
        assertTrue(
            "HD video should target 1080p FHD",
            hdRecorder.qualitySelector.toString().contains("FHD"),
        )
    }

    @Test
    @Config(qualifiers = "w390dp-h844dp-port")
    fun hdToggleDefaultsOffUpdatesSemanticsAndSurvivesInstanceState() {
        val dir = Files.createTempDirectory("wing-capture-hd").toFile()
        try {
            val intent = Intent().putExtra(CaptureActivity.OUTPUT, File(dir, "camera.jpg").absolutePath)
            val controller = Robolectric.buildActivity(CaptureActivity::class.java, intent).setup()
            val activity = controller.get()

            assertFalse(activity.highDefinition)
            assertFalse(activity.hdButton.isSelected)
            assertEquals("HD quality off", activity.hdButton.contentDescription)

            activity.toggleHighDefinition()
            assertTrue(activity.highDefinition)
            assertTrue(activity.hdButton.isSelected)
            assertEquals("HD quality on", activity.hdButton.contentDescription)

            val saved = Bundle()
            controller.saveInstanceState(saved)
            val recreated = Robolectric.buildActivity(CaptureActivity::class.java, intent)
                .setup(saved)
                .get()
            assertTrue(recreated.highDefinition)
            assertTrue(recreated.hdButton.isSelected)
            assertEquals("HD quality on", recreated.hdButton.contentDescription)

            // Fresh launch without saved state resets to Standard (HD off).
            val fresh = Robolectric.buildActivity(CaptureActivity::class.java, intent).setup().get()
            assertFalse(fresh.highDefinition)
            assertFalse(fresh.hdButton.isSelected)
        } finally {
            dir.deleteRecursively()
        }
    }

    private fun measureAndLayout(root: View, width: Int, height: Int) {
        root.measure(
            MeasureSpec.makeMeasureSpec(width, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY),
        )
        root.layout(0, 0, width, height)
    }

    private fun boundsIn(child: View, ancestor: View): Rect {
        var left = child.left
        var top = child.top
        var current = child.parent as? View
        while (current != null && current !== ancestor) {
            left += current.left
            top += current.top
            current = current.parent as? View
        }
        return Rect(left, top, left + child.width, top + child.height)
    }
}
