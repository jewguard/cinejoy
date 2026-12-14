package pk.cinejoy.tv

import android.os.SystemClock
import java.security.SecureRandom

class BridgeTokenManager {

    private val random = SecureRandom()

    @Volatile
    private var activeToken: String? = null

    @Synchronized
    fun rotateToken(topFrameUrl: String?): String? {
        if (!AdBlockerFilter.isCineJoyHttpsUrl(topFrameUrl)) {
            activeToken = null
            return null
        }
        val token = generateTokenHex()
        activeToken = token
        return token
    }

    @Synchronized
    fun ensureToken(topFrameUrl: String?): String? {
        if (!AdBlockerFilter.isCineJoyHttpsUrl(topFrameUrl)) {
            activeToken = null
            return null
        }
        val existing = activeToken
        if (existing != null) {
            return existing
        }
        val token = generateTokenHex()
        activeToken = token
        return token
    }

    @Synchronized
    fun invalidate() {
        activeToken = null
    }

    fun currentToken(): String? = activeToken

    fun validateCall(
        providedToken: String?,
        topFrameUrl: String?,
        isMainFrame: Boolean = true
    ): Boolean {
        if (!isMainFrame) {
            return false
        }
        if (!AdBlockerFilter.isCineJoyHttpsUrl(topFrameUrl)) {
            return false
        }
        val expected = activeToken ?: return false
        if (providedToken.isNullOrEmpty()) {
            return false
        }
        return constantTimeEquals(providedToken, expected)
    }

    fun isRecentUserGesture(
        lastInputMs: Long,
        nowMs: Long = SystemClock.uptimeMillis(),
        maxAgeMs: Long = 2500L
    ): Boolean {
        if (lastInputMs <= 0L || maxAgeMs <= 0L) {
            return false
        }
        val elapsed = nowMs - lastInputMs
        return elapsed in 0L..maxAgeMs
    }

    private fun generateTokenHex(): String {
        val bytes = ByteArray(32)
        random.nextBytes(bytes)
        val hex = CharArray(64)
        val digits = "0123456789abcdef"
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            hex[i * 2] = digits[v ushr 4]
            hex[i * 2 + 1] = digits[v and 0x0F]
        }
        return String(hex)
    }

    private fun constantTimeEquals(a: String, b: String): Boolean {
        if (a.length != b.length) {
            return false
        }
        var diff = 0
        for (i in a.indices) {
            diff = diff or (a[i].code xor b[i].code)
        }
        return diff == 0
    }
}
