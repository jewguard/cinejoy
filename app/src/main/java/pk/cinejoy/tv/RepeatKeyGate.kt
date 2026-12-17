package pk.cinejoy.tv

/**
 * Lets a held remote key through only when the page has finished the previous
 * step. Without it every key repeat queues another script run, the queue grows
 * faster than the page can work through it, and focus or seeking keeps moving
 * long after the key is released.
 */
class RepeatKeyGate(private val maxWaitMs: Long = 400L) {

    private var inFlightSinceMs = 0L

    @Synchronized
    fun tryAcquire(isRepeat: Boolean, nowMs: Long): Boolean {
        val since = inFlightSinceMs
        if (isRepeat && since != 0L && (nowMs - since) in 0L until maxWaitMs) {
            return false
        }
        inFlightSinceMs = nowMs
        return true
    }

    @Synchronized
    fun release() {
        inFlightSinceMs = 0L
    }
}
