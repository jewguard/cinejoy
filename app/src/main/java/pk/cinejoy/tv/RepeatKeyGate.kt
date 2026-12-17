package pk.cinejoy.tv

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
