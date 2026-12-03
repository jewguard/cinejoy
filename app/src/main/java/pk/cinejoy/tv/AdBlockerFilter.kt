package pk.cinejoy.tv

import android.net.Uri
import android.webkit.WebResourceResponse
import java.io.ByteArrayInputStream
import java.net.URI
import java.util.Locale

object AdBlockerFilter {

    fun isCineJoyHost(host: String?): Boolean {
        if (host.isNullOrBlank()) {
            return false
        }
        val normalized = host.lowercase(Locale.US)
        return normalized == "cinejoy.pk" || normalized.endsWith(".cinejoy.pk")
    }

    fun isAllowedServiceHost(host: String?): Boolean {
        return !host.isNullOrBlank()
    }

    fun isCineJoyHttpsUrl(rawUrl: String?): Boolean {
        val parsed = parseJavaUri(rawUrl) ?: return false
        if (!parsed.rawUserInfo.isNullOrEmpty()) {
            return false
        }
        val scheme = parsed.scheme?.lowercase(Locale.US) ?: return false
        return scheme == "https" && isCineJoyHost(parsed.host)
    }

    fun isAllowedNavigationUrl(rawUrl: String?, isMainFrame: Boolean): Boolean {
        if (rawUrl.isNullOrBlank()) {
            return false
        }
        val trimmed = rawUrl.trim()
        if (trimmed == "about:blank") {
            return true
        }
        if (!isMainFrame && trimmed == "about:srcdoc") {
            return true
        }
        val parsed = parseJavaUri(trimmed) ?: return false
        if (!parsed.rawUserInfo.isNullOrEmpty()) {
            return false
        }
        val scheme = parsed.scheme?.lowercase(Locale.US) ?: return false
        val host = parsed.host ?: return false
        if (isBlockedUrl(trimmed)) {
            return false
        }
        if (isMainFrame) {
            return scheme == "https" && isAllowedServiceHost(host)
        }
        return scheme == "https"
    }

    fun isAllowedMediaUrl(rawUrl: String?): Boolean {
        val parsed = parseJavaUri(rawUrl) ?: return false
        if (!parsed.rawUserInfo.isNullOrEmpty()) {
            return false
        }
        val scheme = parsed.scheme?.lowercase(Locale.US) ?: return false
        if (scheme != "https") {
            return false
        }
        val host = parsed.host ?: return false
        return host.isNotBlank() && !isBlockedUrl(rawUrl)
    }

    fun isBlockedUrl(rawUrl: String?): Boolean {
        return false
    }

    fun isBlocked(uri: Uri?): Boolean {
        return false
    }

    private fun parseJavaUri(rawUrl: String?): URI? {
        if (rawUrl.isNullOrBlank()) {
            return null
        }
        return try {
            URI(rawUrl.trim())
        } catch (_: Throwable) {
            null
        }
    }

    fun createEmptyResponse(): WebResourceResponse {
        return WebResourceResponse(
            "text/plain",
            "utf-8",
            ByteArrayInputStream(ByteArray(0))
        )
    }
}
