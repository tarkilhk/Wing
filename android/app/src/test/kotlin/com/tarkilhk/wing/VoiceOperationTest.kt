package com.tarkilhk.wing

import android.content.pm.ServiceInfo
import org.junit.Assert.*
import org.junit.Test

class VoiceOperationTest {
    @Test fun reusedPublicIdCannotAuthorizeOldRecognizerPlayerOrTtsCallback() {
        val owner = VoiceOperations()
        val old = owner.begin("same")
        val fresh = owner.begin("same")
        assertFalse(owner.owns(old))
        assertTrue(owner.owns(fresh))
        assertNotEquals(old.generation, fresh.generation)
        assertFalse(owner.retire(old))
        assertTrue(owner.owns(fresh))
        assertTrue(owner.retire(fresh))
        assertFalse(owner.owns(fresh))
    }
    @Test fun resultSettlesOnceEvenIfCallbackReentersThenLateSuccessArrives() {
        var calls = 0
        lateinit var reply: VoiceReply<String>
        reply = VoiceReply { value, error ->
            calls++
            assertNull(value)
            assertNotNull(error)
            assertFalse(reply.settle("late"))
        }
        assertTrue(reply.settle(error = IllegalStateException("disposed")))
        assertFalse(reply.settle("encoded"))
        assertEquals(1, calls)
    }
    @Test fun cancelledPermissionDoesNotBindOldSystemCallbackToNewRequest() {
        val requests = VoicePermissionRequests<String>()
        val old = requests.begin("first")
        old.cancel()
        assertNull(old.value)
        try { requests.begin("second"); fail("Android slot is still occupied") } catch (_: IllegalStateException) {}
        assertSame(old, requests.finish())
        assertTrue(old.cancelled)
        val fresh = requests.begin("second")
        assertEquals("second", fresh.value)
        assertNotSame(old, fresh)
        assertSame(fresh, requests.finish())
        assertFalse(fresh.cancelled)
    }
    @Test fun liveVoiceServicePolicyRoutesStopSharingAndPromotesMediaProjectionOnlyWhenSharing() {
        assertTrue(LiveVoiceServicePolicy.isNotificationAction("end"))
        assertTrue(LiveVoiceServicePolicy.isNotificationAction("mute"))
        assertTrue(LiveVoiceServicePolicy.isNotificationAction("stopSharing"))
        assertFalse(LiveVoiceServicePolicy.isNotificationAction(null))
        assertFalse(LiveVoiceServicePolicy.isNotificationAction("unknown"))

        val codes = setOf(
            LiveVoiceServicePolicy.requestCodeForAction("end"),
            LiveVoiceServicePolicy.requestCodeForAction("mute"),
            LiveVoiceServicePolicy.requestCodeForAction("stopSharing"),
        )
        assertEquals(3, codes.size)

        val audioOnly = LiveVoiceServicePolicy.foregroundServiceType(screenSharing = false)
        assertEquals(
            ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            audioOnly,
        )
        assertEquals(0, audioOnly and ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)

        val withScreen = LiveVoiceServicePolicy.foregroundServiceType(screenSharing = true)
        assertEquals(
            audioOnly or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION,
            withScreen,
        )

        assertEquals("Voice · microphone on", LiveVoiceServicePolicy.notificationText(muted = false, screenSharing = false))
        assertEquals("Voice · microphone muted", LiveVoiceServicePolicy.notificationText(muted = true, screenSharing = false))
        assertEquals("Voice · sharing screen", LiveVoiceServicePolicy.notificationText(muted = false, screenSharing = true))
        assertEquals("Voice · sharing screen · muted", LiveVoiceServicePolicy.notificationText(muted = true, screenSharing = true))
    }
}
