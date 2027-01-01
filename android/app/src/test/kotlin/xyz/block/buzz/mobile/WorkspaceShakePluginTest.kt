package xyz.block.buzz.mobile

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WorkspaceShakePluginTest {
    @Test
    fun requiresTwoPeaksWithinWindowAndEnforcesCooldown() {
        val detector = WorkspaceShakeDetector()
        // Mild resting acceleration (~1g) does not trigger.
        assertFalse(detector.onAcceleration(0f, 0f, 9.81f, 100L))
        // First strong peak (~3g) arms the window without firing yet.
        assertFalse(detector.onAcceleration(29.4f, 0f, 0f, 200L))
        // Second strong peak within 500ms fires the shake event.
        assertTrue(detector.onAcceleration(-29.4f, 0f, 0f, 350L))
        // Peaks inside the 1200ms cooldown are ignored.
        assertFalse(detector.onAcceleration(29.4f, 0f, 0f, 600L))
        assertFalse(detector.onAcceleration(-29.4f, 0f, 0f, 900L))
        // After cooldown expires, two new peaks fire again.
        assertFalse(detector.onAcceleration(29.4f, 0f, 0f, 1600L))
        assertTrue(detector.onAcceleration(-29.4f, 0f, 0f, 1750L))
    }

    @Test
    fun expiresSinglePeakOutsideWindow() {
        val detector = WorkspaceShakeDetector()
        assertFalse(detector.onAcceleration(29.4f, 0f, 0f, 100L))
        // More than 500ms later, this starts a fresh window rather than firing.
        assertFalse(detector.onAcceleration(-29.4f, 0f, 0f, 700L))
        assertTrue(detector.onAcceleration(29.4f, 0f, 0f, 900L))
    }
}
