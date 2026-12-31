package com.tarkilhk.wing

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.hardware.display.DisplayManager
import android.media.AudioManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.cloudwebrtc.webrtc.audio.AudioSwitchManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/** Pure policy helpers for LiveVoiceService notification actions and FGS types. */
internal object LiveVoiceServicePolicy {
    const val ACTION_END = "end"
    const val ACTION_MUTE = "mute"
    const val ACTION_STOP_SHARING = "stopSharing"
    const val ACTION_SCREEN_SHARE_REVOKED = "screenShareRevoked"
    const val WEBRTC_SCREEN_DISPLAY_NAME = "WebRTC_ScreenCapture"

    fun isNotificationAction(action: String?): Boolean =
        action == ACTION_END || action == ACTION_MUTE || action == ACTION_STOP_SHARING

    fun requestCodeForAction(action: String): Int = when (action) {
        ACTION_END -> 1
        ACTION_MUTE -> 2
        ACTION_STOP_SHARING -> 3
        else -> 4
    }

    fun foregroundServiceType(screenSharing: Boolean): Int {
        val base = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        return if (screenSharing) {
            base or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        } else {
            base
        }
    }

    fun notificationText(muted: Boolean, screenSharing: Boolean): String = when {
        screenSharing && muted -> "Voice · sharing screen · muted"
        screenSharing -> "Voice · sharing screen"
        muted -> "Voice · microphone muted"
        else -> "Voice · microphone on"
    }
}

/** Audio and notification lifetime follows the call, independently of monitoring. */
object LiveVoiceRuntime {
    private var channel: MethodChannel? = null
    private var pending: MethodChannel.Result? = null
    private val stopping = mutableListOf<MethodChannel.Result>()
    private var preparing = false
    val audioOwned get() = active || preparing
    var active = false
        private set
    var title = "Voice conversation"
        private set
    var payload = ""
        private set
    var muted = false
        private set
    var screenSharing = false
        internal set

    fun attach(context: Context, engine: FlutterEngine) {
        val app = context.applicationContext
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "com.tarkilhk.wing/live_voice").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "prepare" -> {
                        if (audioOwned) {
                            result.error("voice_busy", "A voice conversation already owns audio.", null)
                            return@setMethodCallHandler
                        }
                        preparing = true
                        AudioSwitchManager.instance?.audioFocusChangeListener = AudioManager.OnAudioFocusChangeListener { focus ->
                            if (active && focus < 0) action("audioInterrupted")
                        }
                        result.success(null)
                    }
                    "start" -> {
                        if (!MonitoringRuntime.activityVisible || active ||
                            ContextCompat.checkSelfPermission(app, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED ||
                            !NotificationManagerCompat.from(app).areNotificationsEnabled()) {
                            result.error("voice_unavailable", "Allow microphone and notifications, then start voice in Wing.", null)
                        } else {
                            title = call.argument<String>("title") ?: "Voice conversation"
                            payload = call.argument<String>("payload").orEmpty()
                            muted = false
                            screenSharing = false
                            pending = result
                            active = true
                            try {
                                ContextCompat.startForegroundService(app, Intent(app, LiveVoiceService::class.java))
                            } catch (_: Exception) { failed() }
                        }
                    }
                    "muted" -> {
                        muted = call.arguments == true
                        LiveVoiceService.instance?.updateNotification()
                        result.success(null)
                    }
                    "setScreenSharing" -> {
                        val enabled = call.arguments == true
                        if (!enabled) {
                            val service = LiveVoiceService.instance
                            if (service != null) {
                                service.setScreenSharing(false)
                            } else {
                                screenSharing = false
                            }
                            result.success(null)
                        } else {
                            val service = LiveVoiceService.instance
                            if (!active || service == null) {
                                result.error(
                                    "voice_unavailable",
                                    "Start a live voice call before sharing your screen.",
                                    null,
                                )
                            } else if (service.setScreenSharing(true)) {
                                result.success(null)
                            } else {
                                result.error(
                                    "screen_share_unavailable",
                                    "Could not promote the voice service for screen sharing.",
                                    null,
                                )
                            }
                        }
                    }
                    "stop" -> {
                        screenSharing = false
                        LiveVoiceService.instance?.stopScreenDisplayWatch()
                        stopping.add(result)
                        if (!app.stopService(Intent(app, LiveVoiceService::class.java))) {
                            active = false
                            preparing = false
                            completeStop()
                            MonitoringRuntime.releaseIfUnused()
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }
    private fun completeStop() {
        val pendingStops = stopping.toList()
        stopping.clear()
        pendingStops.forEach { it.success(null) }
    }
    fun started() { pending?.success(null); pending = null }
    fun failed() {
        pending?.error("voice_service_failed", "Could not keep voice active in the background.", null)
        pending = null
        active = false
        preparing = false
        screenSharing = false
        MonitoringRuntime.releaseIfUnused()
    }
    fun action(action: String) { channel?.invokeMethod("action", action) }
    fun destroyed() {
        screenSharing = false
        action(LiveVoiceServicePolicy.ACTION_END)
        failed()
        completeStop()
    }
    fun detach() {
        preparing = false
        screenSharing = false
        channel?.setMethodCallHandler(null)
        channel = null
    }
}

class LiveVoiceService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private var displayListener: DisplayManager.DisplayListener? = null
    private var screenDisplayId: Int? = null
    private var screenDisplaySeenOn: Boolean = false
    private val mainHandler = Handler(Looper.getMainLooper())
    override fun onBind(intent: Intent?): IBinder? = null

    private fun action(name: String): PendingIntent = PendingIntent.getService(
        this,
        LiveVoiceServicePolicy.requestCodeForAction(name),
        Intent(this, LiveVoiceService::class.java).setAction(name),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun notification() = NotificationCompat.Builder(this, channelId)
        .setSmallIcon(R.drawable.ic_stat_monitoring)
        .setContentTitle(LiveVoiceRuntime.title)
        .setContentText(
            LiveVoiceServicePolicy.notificationText(
                muted = LiveVoiceRuntime.muted,
                screenSharing = LiveVoiceRuntime.screenSharing,
            ),
        )
        .setContentIntent(ChatNotifications.monitoringIntent(this, notificationId, LiveVoiceRuntime.payload))
        .setOngoing(true).setOnlyAlertOnce(true).setShowWhen(false)
        .setCategory(NotificationCompat.CATEGORY_CALL)
        .apply {
            if (LiveVoiceRuntime.screenSharing) {
                addAction(0, "Stop sharing", action(LiveVoiceServicePolicy.ACTION_STOP_SHARING))
            }
            addAction(
                0,
                if (LiveVoiceRuntime.muted) "Unmute" else "Mute",
                action(LiveVoiceServicePolicy.ACTION_MUTE),
            )
            addAction(0, "End voice", action(LiveVoiceServicePolicy.ACTION_END))
        }
        .build()

    fun updateNotification() {
        getSystemService(NotificationManager::class.java).notify(notificationId, notification())
    }

    private fun applyForegroundTypes(screenSharing: Boolean) {
        val currentNotification = notification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            startForeground(
                notificationId,
                currentNotification,
                LiveVoiceServicePolicy.foregroundServiceType(screenSharing),
            )
        } else {
            startForeground(notificationId, currentNotification)
        }
    }

    fun setScreenSharing(enabled: Boolean): Boolean {
        if (!enabled) {
            stopScreenDisplayWatch()
            val wasSharing = LiveVoiceRuntime.screenSharing
            LiveVoiceRuntime.screenSharing = false
            if (wasSharing) {
                try {
                    applyForegroundTypes(false)
                } catch (_: Exception) {
                    updateNotification()
                }
            } else {
                updateNotification()
            }
            return true
        }
        val previous = LiveVoiceRuntime.screenSharing
        LiveVoiceRuntime.screenSharing = true
        return try {
            applyForegroundTypes(true)
            startScreenDisplayWatch()
            true
        } catch (_: Exception) {
            stopScreenDisplayWatch()
            LiveVoiceRuntime.screenSharing = previous
            try {
                applyForegroundTypes(previous)
            } catch (_: Exception) {
                updateNotification()
            }
            false
        }
    }

    private fun handleScreenProjectionRevoked() {
        if (!LiveVoiceRuntime.screenSharing) return
        stopScreenDisplayWatch()
        LiveVoiceRuntime.screenSharing = false
        try {
            applyForegroundTypes(false)
        } catch (_: Exception) {
            updateNotification()
        }
        LiveVoiceRuntime.action(LiveVoiceServicePolicy.ACTION_SCREEN_SHARE_REVOKED)
    }

    private fun startScreenDisplayWatch() {
        stopScreenDisplayWatch()
        val displayManager = getSystemService(DisplayManager::class.java) ?: return
        for (display in displayManager.displays) {
            if (display.name == LiveVoiceServicePolicy.WEBRTC_SCREEN_DISPLAY_NAME) {
                screenDisplayId = display.displayId
                screenDisplaySeenOn = display.state == android.view.Display.STATE_ON
                break
            }
        }
        val listener = object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(displayId: Int) {
                val display = displayManager.getDisplay(displayId) ?: return
                if (display.name == LiveVoiceServicePolicy.WEBRTC_SCREEN_DISPLAY_NAME) {
                    screenDisplayId = displayId
                    if (display.state == android.view.Display.STATE_ON) {
                        screenDisplaySeenOn = true
                    }
                }
            }

            override fun onDisplayChanged(displayId: Int) {
                if (screenDisplayId == null || displayId != screenDisplayId || !LiveVoiceRuntime.screenSharing) {
                    return
                }
                val display = displayManager.getDisplay(displayId) ?: return
                when (display.state) {
                    android.view.Display.STATE_ON -> screenDisplaySeenOn = true
                    android.view.Display.STATE_OFF -> if (screenDisplaySeenOn) {
                        // AOSP 14-16 VirtualDisplayAdapter detaches the surface
                        // (STATE_OFF) on MediaProjection revocation without removing
                        // the virtual display until the app releases it.
                        handleScreenProjectionRevoked()
                    }
                }
            }

            override fun onDisplayRemoved(displayId: Int) {
                if (screenDisplayId != null && displayId == screenDisplayId) {
                    handleScreenProjectionRevoked()
                }
            }
        }
        displayListener = listener
        displayManager.registerDisplayListener(listener, mainHandler)
    }

    fun stopScreenDisplayWatch() {
        val listener = displayListener
        displayListener = null
        screenDisplayId = null
        screenDisplaySeenOn = false
        if (listener != null) {
            getSystemService(DisplayManager::class.java)?.unregisterDisplayListener(listener)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!LiveVoiceRuntime.active || MonitoringRuntime.engine == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (LiveVoiceServicePolicy.isNotificationAction(intent?.action)) {
            LiveVoiceRuntime.action(intent!!.action!!)
            return START_NOT_STICKY
        }
        try {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(channelId, "Voice conversations", NotificationManager.IMPORTANCE_LOW).apply {
                    setShowBadge(false)
                },
            )
            check(manager.getNotificationChannel(channelId).importance != NotificationManager.IMPORTANCE_NONE)
            applyForegroundTypes(LiveVoiceRuntime.screenSharing)
            instance = this
            if (wakeLock == null) {
                wakeLock = getSystemService(PowerManager::class.java)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:live-voice")
                    .apply { setReferenceCounted(false); acquire() }
            }
            LiveVoiceRuntime.started()
        } catch (_: Exception) { LiveVoiceRuntime.failed(); stopSelf() }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopScreenDisplayWatch()
        instance = null
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        LiveVoiceRuntime.destroyed()
        super.onDestroy()
    }

    companion object {
        var instance: LiveVoiceService? = null
            private set
        private const val channelId = "wing_live_voice"
        private const val notificationId = 214602
    }
}
