package org.moonfin.nativevideo

import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.Player

/** Routes MediaSession transport requests through the current playback owner. */
internal class SessionPlaybackIntentPlayer(val rawPlayer: Player) : ForwardingPlayer(rawPlayer) {
    private var isRequestCurrent: () -> Boolean = { false }
    private var onPlaybackRequest: (Boolean) -> Unit = {}
    private var onRewind: (() -> Unit)? = null

    fun updateRequestHandler(
        isCurrent: () -> Boolean,
        onRequest: (Boolean) -> Unit,
        onRewind: (() -> Unit)? = null,
    ) {
        isRequestCurrent = isCurrent
        onPlaybackRequest = onRequest
        this.onRewind = onRewind
    }

    override fun play() = dispatch(true)

    override fun pause() = dispatch(false)

    override fun setPlayWhenReady(playWhenReady: Boolean) = dispatch(playWhenReady)

    override fun seekBack() {
        if (!isRequestCurrent()) return
        // System media controls can bypass Flutter's remote key handler.
        // Delegate exactly once so ExoPlayer doesn't also apply a timed seek.
        onRewind?.invoke() ?: super.seekBack()
    }

    private fun dispatch(playWhenReady: Boolean) {
        if (isRequestCurrent()) onPlaybackRequest(playWhenReady)
    }
}
