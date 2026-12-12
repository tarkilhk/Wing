package com.tarkilhk.wing

import android.Manifest
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.os.SystemClock
import android.view.Gravity
import android.view.View
import android.widget.*
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.*
import androidx.camera.view.PreviewView
import androidx.lifecycle.LifecycleOwner
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.File

// Only a finalized file may enter the durable intake queue, even after a restart.
internal fun completedCapture(photo: File): File =
    File(photo.parentFile, "camera.mp4").takeIf { it.isFile } ?: photo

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

class CaptureActivity : ComponentActivity() {
    companion object {
        const val OUTPUT = "photoOutput"
        const val LIMIT = "captureLimit"
    }

    private lateinit var preview: PreviewView
    private lateinit var provider: ProcessCameraProvider
    private lateinit var shutter: ImageButton
    private lateinit var modes: LinearLayout
    private lateinit var status: TextView
    private lateinit var timer: Chronometer
    private lateinit var photo: File
    private var image: ImageCapture? = null
    private var video: VideoCapture<Recorder>? = null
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

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        photo = File(requireNotNull(intent.getStringExtra(OUTPUT)))
        preview = PreviewView(this).apply { scaleType = PreviewView.ScaleType.FIT_CENTER }
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
            setBackgroundColor(Color.BLACK)
            setOnApplyWindowInsetsListener { v, insets ->
                val bars = androidx.core.view.WindowInsetsCompat.toWindowInsetsCompat(insets, v)
                    .getInsets(androidx.core.view.WindowInsetsCompat.Type.systemBars() or
                        androidx.core.view.WindowInsetsCompat.Type.displayCutout())
                v.setPadding(bars.left, bars.top, bars.right, bars.bottom)
                insets
            }
        }
        val top = FrameLayout(this)
        status = TextView(this).apply { gravity = Gravity.CENTER; setTextColor(Color.WHITE) }
        top.addView(status, FrameLayout.LayoutParams(-1, -1).apply { setMargins(dp(48), 0, dp(48), 0) })
        timer = Chronometer(this).apply { gravity = Gravity.CENTER; visibility = View.GONE; setTextColor(Color.WHITE) }
        top.addView(timer, FrameLayout.LayoutParams(-1, -1))
        top.addView(ImageButton(this).apply {
            setImageResource(android.R.drawable.ic_menu_close_clear_cancel)
            setBackgroundColor(Color.TRANSPARENT)
            contentDescription = "Discard and close camera"
            tooltipText = contentDescription
            setOnClickListener { finish() }
        }, dp(48), dp(48))
        layout.addView(top, -1, dp(48))
        layout.addView(preview, LinearLayout.LayoutParams(-1, 0, 1f))
        modes = LinearLayout(this).apply { gravity = Gravity.CENTER }
        for (name in listOf("Photo", "Video")) {
            modes.addView(Button(this).apply {
                text = name
                isAllCaps = false
                setOnClickListener { bind(name == "Video") }
            }, dp(94), dp(48))
        }
        layout.addView(modes)
        shutter = ImageButton(this).apply {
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
        layout.addView(shutter, LinearLayout.LayoutParams(dp(68), dp(68)).apply {
            setMargins(0, dp(8), 0, dp(12))
        })
        setContentView(layout)
        busy("Opening camera…")
        if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) startCamera()
        else cameraAccess.launch(Manifest.permission.CAMERA)
    }

    private fun startCamera() {
        val future = ProcessCameraProvider.getInstance(this)
        future.addListener({
            if (isFinishing || isDestroyed) return@addListener
            try {
                provider = future.get()
                bind(false)
            } catch (_: Exception) {
                fail("Camera unavailable. Close and try again.")
            }
        }, mainExecutor)
    }

    private fun bind(movie: Boolean) {
        if (recording != null || saving) return
        try {
            provider.unbindAll()
            val display = Preview.Builder().build().apply { setSurfaceProvider(preview.surfaceProvider) }
            image = if (!movie) ImageCapture.Builder().build() else null
            video = if (movie) VideoCapture.withOutput(Recorder.Builder()
                .setQualitySelector(QualitySelector.fromOrderedList(listOf(Quality.HD, Quality.SD),
                    FallbackStrategy.higherQualityOrLowerThan(Quality.HD))).build()) else null
            provider.bindToLifecycle(this, provider.lens(), display, image ?: requireNotNull(video))
            repeat(2) { index ->
                val selected = movie == (index == 1)
                val button = modes.getChildAt(index) as Button
                button.isSelected = selected
                button.setTextColor(if (selected) 0xff65c7bc.toInt() else Color.LTGRAY)
                button.background = GradientDrawable().apply {
                    cornerRadius = dp(6).toFloat()
                    setColor(if (selected) 0xff20454a.toInt() else Color.TRANSPARENT)
                }
            }
            ready()
        } catch (_: Exception) {
            fail("Camera unavailable. Close and try again.")
        }
    }

    private fun busy(message: String) {
        shutter.isEnabled = false
        repeat(2) { modes.getChildAt(it).isEnabled = false }
        status.text = message
        timer.stop()
        timer.visibility = View.GONE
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
        shutter.background = GradientDrawable().apply {
            shape = GradientDrawable.OVAL
            setStroke(dp(3), Color.WHITE)
            setColor(if (video != null && !active) 0xffff5555.toInt() else if (active) Color.BLACK else Color.WHITE)
        }
        shutter.setImageDrawable(if (active) GradientDrawable().apply {
            setColor(0xffff5555.toInt()); cornerRadius = dp(5).toFloat(); setSize(dp(26), dp(26))
        } else null)
        shutter.isEnabled = true
        if (active) {
            timer.base = SystemClock.elapsedRealtime()
            timer.visibility = View.VISIBLE
            timer.start()
        } else repeat(2) { modes.getChildAt(it).isEnabled = true }
    }

    private fun shoot() {
        val file = File(photo.parentFile, "taking.jpg")
        saving = true
        busy("Saving photo…")
        image!!.takePicture(ImageCapture.OutputFileOptions.Builder(file).build(), mainExecutor,
            object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(result: ImageCapture.OutputFileResults) = complete(file, photo)
                override fun onError(error: ImageCaptureException) {
                    saving = false
                    ready("Photo failed. Try again.")
                }
            })
    }

    private fun record() {
        if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED ||
            isDestroyed || isFinishing || recording != null) return
        val file = File(photo.parentFile, "recording.mp4")
        val options = FileOutputOptions.Builder(file)
            .setFileSizeLimit(intent.getLongExtra(LIMIT, 0)).build()
        busy("Starting video…")
        recordingWanted = false
        try {
            recording = video!!.output.prepareRecording(this, options).withAudioEnabled()
                .start(mainExecutor) { event ->
                    if (isFinishing || isDestroyed) return@start
                    when (event) {
                        is VideoRecordEvent.Start -> ready()
                        is VideoRecordEvent.Finalize -> {
                            recording = null
                            if (recordingWanted && !event.hasError() ||
                                event.error == VideoRecordEvent.Finalize.ERROR_FILE_SIZE_LIMIT_REACHED) {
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
        recording?.stop()
        super.onStop()
    }
}
