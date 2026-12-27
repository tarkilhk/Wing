package com.tarkilhk.wing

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
}
