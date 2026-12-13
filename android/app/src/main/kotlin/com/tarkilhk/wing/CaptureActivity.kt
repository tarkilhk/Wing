package com.tarkilhk.wing

import android.Manifest
import android.animation.ValueAnimator
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.Typeface
import android.hardware.SensorManager
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Size
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.OrientationEventListener
import android.view.Surface
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.Chronometer
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.lifecycle.LifecycleOwner
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File
import kotlin.math.abs

private const val ORIENTATION_HYSTERESIS_DEGREES = 5
internal const val STANDARD_PHOTO_MAX_LONG_EDGE = 1920
internal const val STANDARD_PHOTO_MAX_SHORT_EDGE = 1080
internal const val STANDARD_PHOTO_JPEG_QUALITY = 80
internal const val HD_PHOTO_JPEG_QUALITY = 95
internal const val STANDARD_VIDEO_BITRATE_BPS = 2_500_000
private const val STUDIO_SELECTED_BG = 0xff20454a.toInt()
private const val STUDIO_SELECTED_FG = 0xff65c7bc.toInt()
private const val STUDIO_UNSELECTED_FG = 0xfff0f4f4.toInt()
private const val STUDIO_RECORD_RED = 0xffff5555.toInt()
private const val SCRIM_PILL_BG = 0x8c000000.toInt()
private const val SCRIM_STATUS_BG = 0x99000000.toInt()
private const val SCRIM_CLOSE_BG = 0x80000000.toInt()
private const val SCRIM_CLOSE_STROKE = 0x2effffff
private const val SCRIM_SHUTTER_BG = 0x59000000

internal fun buildCaptureImageUseCase(targetRotation: Int, highDefinition: Boolean): ImageCapture {
    val strategy = if (highDefinition) {
        ResolutionStrategy.HIGHEST_AVAILABLE_STRATEGY
    } else {
        ResolutionStrategy(
            Size(STANDARD_PHOTO_MAX_LONG_EDGE, STANDARD_PHOTO_MAX_SHORT_EDGE),
            ResolutionStrategy.FALLBACK_RULE_CLOSEST_LOWER_THEN_HIGHER,
        )
    }
    return ImageCapture.Builder()
        .setCaptureMode(
            if (highDefinition) ImageCapture.CAPTURE_MODE_MAXIMIZE_QUALITY
            else ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY,
        )
        .setJpegQuality(if (highDefinition) HD_PHOTO_JPEG_QUALITY else STANDARD_PHOTO_JPEG_QUALITY)
        .setResolutionSelector(ResolutionSelector.Builder().setResolutionStrategy(strategy).build())
        .setTargetRotation(targetRotation)
        .build()
}

internal fun buildCaptureVideoRecorder(highDefinition: Boolean): Recorder {
    val builder = Recorder.Builder()
    return if (highDefinition) {
        builder.setQualitySelector(
            QualitySelector.fromOrderedList(
                listOf(Quality.FHD, Quality.HD, Quality.SD),
                FallbackStrategy.higherQualityOrLowerThan(Quality.FHD),
            ),
        ).build()
    } else {
        builder.setQualitySelector(
            QualitySelector.fromOrderedList(
                listOf(Quality.HD, Quality.SD),
                FallbackStrategy.higherQualityOrLowerThan(Quality.HD),
            ),
        )
            .setTargetVideoEncodingBitRate(STANDARD_VIDEO_BITRATE_BPS)
            .build()
    }
}

// Only a finalized file may enter the durable intake queue, even after a restart.
internal fun completedCapture(photo: File): File =
    File(photo.parentFile, "camera.mp4").takeIf { it.isFile } ?: photo

private fun surfaceRotationToDeviceDegrees(rotation: Int): Int = when (rotation) {
    Surface.ROTATION_270 -> 90
    Surface.ROTATION_180 -> 180
    Surface.ROTATION_90 -> 270
    else -> 0
}

/**
 * Maps physical clockwise device orientation degrees from [OrientationEventListener]
 * to the matching CameraX target [Surface] rotation, preserving [currentRotation]
 * when the phone is flat or within the diagonal hysteresis dead zone.
 */
internal fun resolveCaptureRotation(orientationDegrees: Int, currentRotation: Int?): Int {
    if (orientationDegrees < 0) return currentRotation ?: Surface.ROTATION_0
    val normalized = ((orientationDegrees % 360) + 360) % 360
    if (currentRotation != null) {
        val currentDegrees = surfaceRotationToDeviceDegrees(currentRotation)
        val rawDiff = abs(normalized - currentDegrees)
        val delta = minOf(rawDiff, 360 - rawDiff)
        if (delta < 45 + ORIENTATION_HYSTERESIS_DEGREES) return currentRotation
    }
    return when {
        normalized >= 315 || normalized < 45 -> Surface.ROTATION_0
        normalized < 135 -> Surface.ROTATION_270
        normalized < 225 -> Surface.ROTATION_180
        else -> Surface.ROTATION_90
    }
}

internal fun isLandscapeViewport(widthPx: Int, heightPx: Int, configOrientation: Int): Boolean =
    if (widthPx > 0 && heightPx > 0) widthPx > heightPx
    else configOrientation == Configuration.ORIENTATION_LANDSCAPE

private fun ProcessCameraProvider.lens() =
    if (hasCamera(CameraSelector.DEFAULT_BACK_CAMERA)) CameraSelector.DEFAULT_BACK_CAMERA
    else CameraSelector.DEFAULT_FRONT_CAMERA

internal class CameraPreviewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        CameraTile(context)
}

private class CameraTile(context: Context) : PlatformView {
    private val view = PreviewView(context).apply {
        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
    }
    private val preview = Preview.Builder().build()
    private var provider: ProcessCameraProvider? = null
    private var disposed = false

    init {
        val camera = ProcessCameraProvider.getInstance(context)
        camera.addListener({
            if (disposed) return@addListener
            val owner = generateSequence(context) { (it as? ContextWrapper)?.baseContext }
                .filterIsInstance<LifecycleOwner>().firstOrNull() ?: return@addListener
            // The icon above this optional preview stays operable if the camera is busy.
            runCatching {
                val available = camera.get()
                provider = available
                preview.setSurfaceProvider(view.surfaceProvider)
                available.bindToLifecycle(owner, available.lens(), preview)
            }
        }, context.mainExecutor)
    }

    override fun getView(): View = view
    override fun dispose() {
        disposed = true
        provider?.unbind(preview)
        preview.setSurfaceProvider(null)
    }
}

private class CloseGlyphDrawable(density: Float) : Drawable() {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        style = Paint.Style.STROKE
        strokeWidth = 2.2f * density
        strokeCap = Paint.Cap.ROUND
    }
    private val halfSpan = 8.5f * density

    override fun draw(canvas: Canvas) {
        val cx = bounds.exactCenterX()
        val cy = bounds.exactCenterY()
        canvas.drawLine(cx - halfSpan, cy - halfSpan, cx + halfSpan, cy + halfSpan, paint)
        canvas.drawLine(cx + halfSpan, cy - halfSpan, cx - halfSpan, cy + halfSpan, paint)
    }

    override fun setAlpha(alpha: Int) {
        paint.alpha = alpha
    }

    override fun setColorFilter(colorFilter: ColorFilter?) {
        paint.colorFilter = colorFilter
    }

    @Deprecated("Deprecated in Java")
    override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
}

private enum class ShutterVisual { PHOTO, VIDEO_IDLE, VIDEO_RECORDING }

private class ShutterDrawable(private val density: Float, private val visual: ShutterVisual) : Drawable() {
    private val scrimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = SCRIM_SHUTTER_BG
        style = Paint.Style.FILL
    }
    private val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = Color.WHITE
        style = Paint.Style.STROKE
        strokeWidth = 3f * density
    }
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        color = if (visual == ShutterVisual.PHOTO) Color.WHITE else STUDIO_RECORD_RED
        style = Paint.Style.FILL
    }
    private val stopRect = RectF()

    override fun draw(canvas: Canvas) {
        val cx = bounds.exactCenterX()
        val cy = bounds.exactCenterY()
        val radius = minOf(bounds.width(), bounds.height()) / 2f
        if (radius <= 0f) return
        canvas.drawCircle(cx, cy, radius, scrimPaint)
        val ringStroke = ringPaint.strokeWidth
        val ringRadius = radius - ringStroke / 2f - 1.5f * density
        canvas.drawCircle(cx, cy, ringRadius, ringPaint)
        if (visual == ShutterVisual.VIDEO_RECORDING) {
            val half = 13f * density
            stopRect.set(cx - half, cy - half, cx + half, cy + half)
            canvas.drawRoundRect(stopRect, 6f * density, 6f * density, fillPaint)
        } else {
            val innerRadius = (ringRadius - ringStroke / 2f - 4f * density).coerceAtLeast(1f)
            canvas.drawCircle(cx, cy, innerRadius, fillPaint)
        }
    }

    override fun setAlpha(alpha: Int) {
        scrimPaint.alpha = alpha
        ringPaint.alpha = alpha
        fillPaint.alpha = alpha
    }

    override fun setColorFilter(colorFilter: ColorFilter?) {
        scrimPaint.colorFilter = colorFilter
        ringPaint.colorFilter = colorFilter
        fillPaint.colorFilter = colorFilter
    }

    @Deprecated("Deprecated in Java")
    override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
}

class CaptureActivity : ComponentActivity() {
    companion object {
        const val OUTPUT = "photoOutput"
        const val LIMIT = "captureLimit"
        private const val STATE_VIDEO = "selectedVideo"
        private const val STATE_HD = "highDefinition"
    }

    internal lateinit var root: FrameLayout
    internal lateinit var preview: PreviewView
    internal lateinit var controls: FrameLayout
    internal lateinit var closeButton: ImageButton
    internal lateinit var hdButton: Button
    internal lateinit var statusPill: FrameLayout
    internal lateinit var shutter: ImageButton
    internal lateinit var modes: LinearLayout
    internal lateinit var status: TextView
    internal lateinit var timerRow: LinearLayout
    internal lateinit var timer: Chronometer
    private var provider: ProcessCameraProvider? = null
    private lateinit var photo: File
    private lateinit var orientationListener: OrientationEventListener
    private var displayManager: DisplayManager? = null
    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) = Unit
        override fun onDisplayRemoved(displayId: Int) = Unit
        override fun onDisplayChanged(displayId: Int) = syncDisplayRotation()
    }

    internal var currentCaptureRotation: Int = Surface.ROTATION_0
        private set
    internal var isLandscapeControls: Boolean = false
        private set
    internal var highDefinition: Boolean = false
        private set

    private var lastDisplayRotation: Int = Surface.ROTATION_0
    private var hasSensorRotation = false
    private var selectedMovie = false
    internal var image: ImageCapture? = null
    internal var video: VideoCapture<Recorder>? = null
    private var recording: Recording? = null
    private var saving = false
    private var recordingWanted = false
    private val cameraAccess = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (it) startCamera() else fail("Allow camera access in Android settings to take photos or videos.")
    }
    private val audioAccess = registerForActivityResult(ActivityResultContracts.RequestPermission()) {
        if (it) record() else ready("Allow microphone access to record video.")
    }

    private fun dp(value: Int) = (value * resources.displayMetrics.density).toInt()

    private fun currentDisplayRotation(): Int {
        val activeDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            runCatching { display }.getOrNull()
        } else {
            @Suppress("DEPRECATION")
            runCatching { windowManager.defaultDisplay }.getOrNull()
        } ?: displayManager?.getDisplay(android.view.Display.DEFAULT_DISPLAY)
        return activeDisplay?.rotation ?: Surface.ROTATION_0
    }

    private fun attachPressFeedback(view: View) {
        view.setOnTouchListener { target, event ->
            if (!target.isEnabled || !ValueAnimator.areAnimatorsEnabled()) return@setOnTouchListener false
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN ->
                    target.animate().scaleX(0.94f).scaleY(0.94f).setDuration(90L).start()
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL ->
                    target.animate().scaleX(1f).scaleY(1f).setDuration(120L).start()
            }
            false
        }
    }

    override fun onCreate(state: Bundle?) {
        enableEdgeToEdge(
            statusBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
            navigationBarStyle = SystemBarStyle.dark(Color.TRANSPARENT),
        )
        super.onCreate(state)
        window.setBackgroundDrawable(ColorDrawable(Color.BLACK))
        photo = File(requireNotNull(intent.getStringExtra(OUTPUT)))
        selectedMovie = state?.getBoolean(STATE_VIDEO) == true
        highDefinition = state?.getBoolean(STATE_HD) == true
        displayManager = getSystemService(DisplayManager::class.java)
        currentCaptureRotation = currentDisplayRotation()
        lastDisplayRotation = currentCaptureRotation

        orientationListener = object : OrientationEventListener(this, SensorManager.SENSOR_DELAY_UI) {
            override fun onOrientationChanged(orientation: Int) = onDeviceOrientationDegrees(orientation)
        }

        preview = PreviewView(this).apply {
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
        root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }
        root.addView(
            preview,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )

        controls = FrameLayout(this).apply {
            clipToPadding = false
        }
        ViewCompat.setOnApplyWindowInsetsListener(controls) { v, insets ->
            val bars = insets.getInsets(
                WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout(),
            )
            v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
            insets
        }

        closeButton = ImageButton(this).apply {
            setImageDrawable(CloseGlyphDrawable(resources.displayMetrics.density))
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(SCRIM_CLOSE_BG)
                setStroke(dp(1), SCRIM_CLOSE_STROKE)
            }
            contentDescription = "Discard and close camera"
            tooltipText = contentDescription
            setOnClickListener { finish() }
        }
        attachPressFeedback(closeButton)
        controls.addView(
            closeButton,
            FrameLayout.LayoutParams(dp(48), dp(48), Gravity.TOP or Gravity.START).apply {
                marginStart = dp(12)
                topMargin = dp(12)
            },
        )

        hdButton = Button(this).apply {
            text = "HD"
            isAllCaps = false
            minHeight = dp(48)
            minimumHeight = dp(48)
            minWidth = dp(48)
            minimumWidth = dp(48)
            maxLines = 1
            gravity = Gravity.CENTER
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setPadding(dp(14), 0, dp(14), 0)
            stateListAnimator = null
            setOnClickListener { toggleHighDefinition() }
        }
        attachPressFeedback(hdButton)
        controls.addView(hdButton)

        statusPill = FrameLayout(this).apply {
            visibility = View.GONE
            minimumHeight = dp(36)
            setPadding(dp(14), dp(6), dp(14), dp(6))
            background = GradientDrawable().apply {
                cornerRadius = dp(18).toFloat()
                setColor(SCRIM_STATUS_BG)
            }
        }
        status = TextView(this).apply {
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            accessibilityLiveRegion = View.ACCESSIBILITY_LIVE_REGION_POLITE
        }
        statusPill.addView(
            status,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            ),
        )

        val recordDot = View(this).apply {
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(STUDIO_RECORD_RED)
            }
        }
        timer = Chronometer(this).apply {
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            fontFeatureSettings = "tnum"
        }
        timerRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            visibility = View.GONE
            addView(
                recordDot,
                LinearLayout.LayoutParams(dp(8), dp(8)).apply { marginEnd = dp(8) },
            )
            addView(timer)
        }
        statusPill.addView(
            timerRow,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER,
            ),
        )
        controls.addView(statusPill)

        modes = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER
            setPadding(dp(4), dp(4), dp(4), dp(4))
            background = GradientDrawable().apply {
                cornerRadius = dp(28).toFloat()
                setColor(SCRIM_PILL_BG)
            }
        }
        for (name in listOf("Photo", "Video")) {
            modes.addView(
                Button(this).apply {
                    text = name
                    isAllCaps = false
                    minHeight = dp(48)
                    minimumHeight = dp(48)
                    minWidth = dp(84)
                    minimumWidth = dp(84)
                    maxLines = 1
                    gravity = Gravity.CENTER
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                    setPadding(dp(16), 0, dp(16), 0)
                    stateListAnimator = null
                    setOnClickListener { bind(name == "Video") }
                },
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
        }
        controls.addView(modes)

        shutter = ImageButton(this).apply {
            background = null
            setPadding(0, 0, 0, 0)
            scaleType = ImageView.ScaleType.FIT_XY
            setOnClickListener {
                when {
                    recording != null -> {
                        recordingWanted = true
                        busy("Saving video…")
                        recording?.stop()
                    }
                    image != null -> shoot()
                    checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED -> record()
                    else -> audioAccess.launch(Manifest.permission.RECORD_AUDIO)
                }
            }
        }
        attachPressFeedback(shutter)
        controls.addView(shutter)

        root.addView(
            controls,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            ),
        )
        root.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ ->
            val landscape = isLandscapeViewport(v.width, v.height, resources.configuration.orientation)
            if (landscape != isLandscapeControls) {
                applyControlLayout(landscape)
            }
        }

        setContentView(root)
        applyControlLayout(isLandscapeViewport(0, 0, resources.configuration.orientation))
        updateModeButtons(selectedMovie)
        updateHdButton(highDefinition)
        updateShutterVisual(ShutterVisual.PHOTO)
        busy("Opening camera…")
        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) startCamera()
        else cameraAccess.launch(Manifest.permission.CAMERA)
    }

    override fun onStart() {
        super.onStart()
        syncDisplayRotation()
        if (orientationListener.canDetectOrientation()) {
            orientationListener.enable()
        }
        displayManager?.registerDisplayListener(displayListener, Handler(Looper.getMainLooper()))
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putBoolean(STATE_VIDEO, selectedMovie)
        outState.putBoolean(STATE_HD, highDefinition)
        super.onSaveInstanceState(outState)
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        syncDisplayRotation()
        val landscape = if (newConfig.screenWidthDp > 0 && newConfig.screenHeightDp > 0) {
            newConfig.screenWidthDp > newConfig.screenHeightDp
        } else {
            newConfig.orientation == Configuration.ORIENTATION_LANDSCAPE
        }
        applyControlLayout(landscape)
        ViewCompat.requestApplyInsets(controls)
    }

    internal fun onDeviceOrientationDegrees(orientationDegrees: Int) {
        if (orientationDegrees == OrientationEventListener.ORIENTATION_UNKNOWN) return
        val next = resolveCaptureRotation(
            orientationDegrees,
            if (hasSensorRotation) currentCaptureRotation else null,
        )
        hasSensorRotation = true
        applyCaptureRotation(next)
    }

    private fun syncDisplayRotation() {
        val displayRot = currentDisplayRotation()
        if (displayRot != lastDisplayRotation) {
            lastDisplayRotation = displayRot
            applyCaptureRotation(displayRot)
        }
    }

    internal fun applyCaptureRotation(rotation: Int) {
        currentCaptureRotation = rotation
        image?.targetRotation = rotation
        if (recording == null) {
            video?.targetRotation = rotation
        }
    }

    internal fun applyControlLayout(landscape: Boolean) {
        isLandscapeControls = landscape
        hdButton.layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            Gravity.TOP or Gravity.END,
        ).apply {
            topMargin = dp(12)
            marginEnd = dp(if (landscape) 16 else 12)
        }
        statusPill.layoutParams = FrameLayout.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            Gravity.TOP or Gravity.CENTER_HORIZONTAL,
        ).apply {
            topMargin = dp(18)
            marginStart = dp(72)
            marginEnd = dp(104)
        }
        if (landscape) {
            shutter.layoutParams = FrameLayout.LayoutParams(
                dp(72),
                dp(72),
                Gravity.END or Gravity.CENTER_VERTICAL,
            ).apply {
                marginEnd = dp(16)
            }
            modes.layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            ).apply {
                marginStart = dp(104)
                marginEnd = dp(104)
                bottomMargin = dp(12)
            }
        } else {
            shutter.layoutParams = FrameLayout.LayoutParams(
                dp(72),
                dp(72),
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            ).apply {
                bottomMargin = dp(16)
            }
            modes.layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL,
            ).apply {
                marginStart = dp(16)
                marginEnd = dp(16)
                bottomMargin = dp(104)
            }
        }
    }

    private fun updateModeButtons(movie: Boolean) {
        repeat(2) { index ->
            val selected = movie == (index == 1)
            val button = modes.getChildAt(index) as Button
            button.isSelected = selected
            button.setTextColor(if (selected) STUDIO_SELECTED_FG else STUDIO_UNSELECTED_FG)
            button.background = GradientDrawable().apply {
                cornerRadius = dp(24).toFloat()
                setColor(if (selected) STUDIO_SELECTED_BG else Color.TRANSPARENT)
            }
        }
    }

    internal fun toggleHighDefinition() {
        if (recording != null || saving) return
        highDefinition = !highDefinition
        updateHdButton(highDefinition)
        if (provider != null) {
            bind(selectedMovie)
        }
    }

    private fun updateHdButton(enabled: Boolean) {
        hdButton.isSelected = enabled
        hdButton.setTextColor(if (enabled) STUDIO_SELECTED_FG else STUDIO_UNSELECTED_FG)
        hdButton.setTypeface(null, if (enabled) Typeface.BOLD else Typeface.NORMAL)
        hdButton.contentDescription = if (enabled) "HD quality on" else "HD quality off"
        hdButton.tooltipText = if (enabled) "Turn off HD quality" else "Turn on HD quality"
        hdButton.background = GradientDrawable().apply {
            cornerRadius = dp(24).toFloat()
            setColor(if (enabled) STUDIO_SELECTED_BG else SCRIM_CLOSE_BG)
            setStroke(dp(1), if (enabled) STUDIO_SELECTED_FG else SCRIM_CLOSE_STROKE)
        }
    }

    private fun updateShutterVisual(visual: ShutterVisual) {
        shutter.setImageDrawable(ShutterDrawable(resources.displayMetrics.density, visual))
    }

    private fun startCamera() {
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            if (isFinishing || isDestroyed) return@addListener
            try {
                provider = future.get()
                bind(selectedMovie)
            } catch (_: Exception) {
                fail("Camera unavailable. Close and try again.")
            }
        }, mainExecutor)
    }

    private fun bind(movie: Boolean) {
        if (recording != null || saving) return
        val activeProvider = provider ?: return
        try {
            selectedMovie = movie
            activeProvider.unbindAll()
            val display = Preview.Builder().build().apply { setSurfaceProvider(preview.surfaceProvider) }
            image = if (!movie) buildCaptureImageUseCase(currentCaptureRotation, highDefinition) else null
            video = if (movie) {
                VideoCapture.Builder(buildCaptureVideoRecorder(highDefinition))
                    .setTargetRotation(currentCaptureRotation)
                    .build()
            } else null
            activeProvider.bindToLifecycle(this, activeProvider.lens(), display, image ?: requireNotNull(video))
            updateModeButtons(movie)
            ready()
        } catch (_: Exception) {
            fail("Camera unavailable. Close and try again.")
        }
    }

    private fun busy(message: String) {
        shutter.isEnabled = false
        shutter.alpha = 0.55f
        hdButton.isEnabled = false
        hdButton.alpha = 0.55f
        repeat(2) { modes.getChildAt(it).isEnabled = false }
        status.text = message
        status.visibility = if (message.isNotEmpty()) View.VISIBLE else View.GONE
        timer.stop()
        timerRow.visibility = View.GONE
        statusPill.visibility = if (message.isNotEmpty()) View.VISIBLE else View.GONE
    }

    private fun ready(message: String = "") {
        val active = recording != null
        busy(message)
        shutter.contentDescription = when {
            active -> "Stop recording"
            video != null -> "Record video"
            else -> "Take photo"
        }
        shutter.tooltipText = shutter.contentDescription
        updateShutterVisual(
            when {
                active -> ShutterVisual.VIDEO_RECORDING
                video != null -> ShutterVisual.VIDEO_IDLE
                else -> ShutterVisual.PHOTO
            },
        )
        shutter.isEnabled = true
        shutter.alpha = 1f
        if (active) {
            status.visibility = View.GONE
            timer.base = SystemClock.elapsedRealtime()
            timerRow.visibility = View.VISIBLE
            statusPill.visibility = View.VISIBLE
            timer.start()
        } else {
            hdButton.isEnabled = true
            hdButton.alpha = 1f
            repeat(2) { modes.getChildAt(it).isEnabled = true }
        }
    }

    private fun shoot() {
        val capture = image ?: return
        capture.targetRotation = currentCaptureRotation
        val file = File(photo.parentFile, "taking.jpg")
        saving = true
        busy("Saving photo…")
        capture.takePicture(
            ImageCapture.OutputFileOptions.Builder(file).build(),
            mainExecutor,
            object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(result: ImageCapture.OutputFileResults) = complete(file, photo)
                override fun onError(error: ImageCaptureException) {
                    saving = false
                    ready("Photo failed. Try again.")
                }
            },
        )
    }

    private fun record() {
        val capture = video ?: return
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED ||
            isDestroyed || isFinishing || recording != null
        ) return
        capture.targetRotation = currentCaptureRotation
        val file = File(photo.parentFile, "recording.mp4")
        val options = FileOutputOptions.Builder(file)
            .setFileSizeLimit(intent.getLongExtra(LIMIT, 0)).build()
        busy("Starting video…")
        recordingWanted = false
        try {
            recording = capture.output.prepareRecording(this, options).withAudioEnabled()
                .start(mainExecutor) { event ->
                    if (isFinishing || isDestroyed) return@start
                    when (event) {
                        is VideoRecordEvent.Start -> ready()
                        is VideoRecordEvent.Finalize -> {
                            recording = null
                            if (recordingWanted && !event.hasError() ||
                                event.error == VideoRecordEvent.Finalize.ERROR_FILE_SIZE_LIMIT_REACHED
                            ) {
                                complete(file, File(photo.parentFile, "camera.mp4"))
                            } else {
                                file.delete()
                                ready("Recording interrupted. Try again.")
                            }
                        }
                    }
                }
        } catch (_: Exception) {
            ready("Video could not start. Try again.")
        }
    }

    private fun complete(temp: File, destination: File) {
        if (isFinishing || isDestroyed) return
        if (temp.length() > 0 && temp.renameTo(destination)) {
            setResult(RESULT_OK)
            finish()
        } else {
            saving = false
            ready("Capture failed. Try again.")
        }
    }

    private fun fail(message: String) {
        busy(message)
        Toast.makeText(this, message, Toast.LENGTH_LONG).show()
        finish()
    }

    override fun onStop() {
        orientationListener.disable()
        displayManager?.unregisterDisplayListener(displayListener)
        recording?.stop()
        super.onStop()
    }
}
