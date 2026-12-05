package org.moonfin.nativevideo

import android.graphics.Bitmap
import android.graphics.Canvas
import androidx.media3.common.text.Cue
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], manifest = Config.NONE)
class LookupCaptionsTest {
    @Test
    fun japaneseCuesNeverReachNativeDrawingEvenImmediatelyAfterAGap() {
        val policy = LookupCaptions(longArrayOf())
        val english = Cue.Builder().setText("Station").build()
        val image = Cue.Builder().setBitmap(Bitmap.createBitmap(2, 2, Bitmap.Config.ARGB_8888)).build()
        val japanese = Cue.Builder().setText("駅です").build()
        assertEquals(emptyList<Cue>(), policy.nativeCues(listOf(japanese)))
        assertEquals(emptyList<Cue>(), policy.nativeCues(emptyList()))
        assertEquals(listOf(image), policy.nativeCues(listOf(english, image, japanese)))
        assertEquals(listOf(english, image), policy.nativeCues(listOf(english, image)))
        assertTrue(LookupCaptions.drawsText("𠮷"))
    }

    @Test
    fun sidecarLoadedDuringALineTakesOverAtTheNextCueAndWorksAfterSeekingBack() {
        val policy = LookupCaptions(longArrayOf(100, 200, 200, 300, 500, 600))
        policy.keepVisibleSidecar(125)
        assertFalse(policy.drawsSidecar(150))
        assertFalse(policy.drawsSidecar(199))
        policy.updatePosition(200)
        assertTrue(policy.drawsSidecar(200))
        assertFalse(policy.drawsSidecar(300))
        assertTrue(policy.drawsSidecar(500))
        assertTrue(policy.drawsSidecar(100))
    }

    @Test
    fun embeddedAssFirstDrawIsFilteredAndNativeDrawingCanResume() {
        val h = MoonfinAssOverlayTestHarness()
        h.overlay.syncNativeAssTrack(Any())
        h.publishFrame(h.frame(2, 2))
        val canvas = Canvas(Bitmap.createBitmap(32, 32, Bitmap.Config.ARGB_8888))
        var lookedUpTime: Long? = null
        h.overlay.lookupDrawsCaption = { timeMs -> lookedUpTime = timeMs; true }
        h.overlay.draw(canvas)
        assertEquals(0L, lookedUpTime)
        assertFalse(h.overlay.drewNativeCaption)
        h.overlay.lookupDrawsCaption = null
        h.overlay.draw(canvas)
        assertTrue(h.overlay.drewNativeCaption)
    }
}
