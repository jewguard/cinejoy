package pk.cinejoy.tv

import kotlin.math.min

object PlaybackRetryPolicy {
    const val MAX_QUICK_RETRIES = 2
    const val MAX_NETWORK_RETRIES = 40
    const val MAX_NETWORK_DELAY_MS = 8_000L
    const val PROGRESS_MS = 20_000L

    fun retryCountAfterFailure(retryCount: Int, positionMs: Long, lastFailureMs: Long): Int =
        if (positionMs > lastFailureMs.coerceAtLeast(0L) + PROGRESS_MS) 0 else retryCount

    fun delayMs(isNetworkError: Boolean, retryCount: Int): Long {
        val limit = if (isNetworkError) MAX_NETWORK_RETRIES else MAX_QUICK_RETRIES
        if (retryCount < 0 || retryCount >= limit) return -1L
        if (!isNetworkError) return 500L shl min(retryCount, 3)
        return min(1_000L shl min(retryCount, 3), MAX_NETWORK_DELAY_MS)
    }

    fun isTemporaryHttpStatus(status: Int): Boolean =
        status == 408 || status == 425 || status == 429 || status in 500..599

    fun shouldPause(playWhenReady: Boolean, ended: Boolean): Boolean = playWhenReady && !ended

    fun playWhenReadyForRetry(failedPlayerPlayWhenReady: Boolean?, savedPlayWhenReady: Boolean): Boolean =
        failedPlayerPlayWhenReady ?: savedPlayWhenReady
}
