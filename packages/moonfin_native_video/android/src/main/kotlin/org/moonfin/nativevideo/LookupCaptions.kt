package org.moonfin.nativevideo

import androidx.media3.common.text.Cue

/** Which primary cues the tappable Flutter caption will draw. */
internal class LookupCaptions(private val assRanges: LongArray) {
    // A sidecar can finish loading while libass is already showing a line.
    // Let that line finish with its original renderer.
    private var nativeInterval = -1

    private fun intervalAt(timeMs: Long): Int {
        var lo = 0
        var hi = assRanges.size / 2
        while (lo < hi) {
            val mid = (lo + hi) ushr 1
            if (assRanges[mid * 2 + 1] <= timeMs) lo = mid + 1 else hi = mid
        }
        return if (lo * 2 < assRanges.size && assRanges[lo * 2] <= timeMs) lo else -1
    }

    fun keepVisibleSidecar(timeMs: Long) {
        nativeInterval = intervalAt(timeMs)
    }

    fun updatePosition(timeMs: Long) {
        if (nativeInterval >= 0 && intervalAt(timeMs) != nativeInterval) nativeInterval = -1
    }

    fun drawsSidecar(timeMs: Long): Boolean =
        intervalAt(timeMs).let { it >= 0 && it != nativeInterval }

    fun nativeCues(cues: List<Cue>): List<Cue> =
        if (cues.any { it.text?.let(::drawsText) == true }) cues.filter { it.text == null } else cues

    companion object {
        // Same script ranges as isJapaneseLookupSentence in Dart.
        private val japanese = Regex("""[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff\x{20000}-\x{2fa1f}]""")

        fun drawsText(text: CharSequence): Boolean = japanese.containsMatchIn(text)
    }
}
