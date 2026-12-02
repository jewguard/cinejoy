package pk.cinejoy.tv

import android.net.Uri
import android.webkit.WebResourceResponse
import java.io.ByteArrayInputStream
import java.net.URI
import java.util.Locale

object AdBlockerFilter {

    private val blockedHosts: HashSet<String> = hashSetOf(
        "a.wing.st",
        "plausible.io",
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "google-analytics.com",
        "googletagmanager.com",
        "googletagservices.com",
        "adservice.google.com",
        "adnxs.com",
        "adsrvr.org",
        "amazon-adsystem.com",
        "criteo.com",
        "criteo.net",
        "taboola.com",
        "outbrain.com",
        "mgid.com",
        "revcontent.com",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "casalemedia.com",
        "smartadserver.com",
        "popads.net",
        "popcash.net",
        "propellerads.com",
        "propellerclick.com",
        "exoclick.com",
        "exosrv.com",
        "juicyads.com",
        "trafficjunky.com",
        "trafficstars.com",
        "adsterra.com",
        "highperformanceformat.com",
        "highcpmgate.com",
        "profitablegatecpm.com",
        "effectivegatecpm.com",
        "topcreativeformat.com",
        "acscdn.com",
        "onclickalgo.com",
        "onclickmax.com",
        "onclkds.com",
        "adcash.com",
        "admaven.com",
        "hilltopads.net",
        "clickadu.com",
        "monetag.com",
        "alwingulla.com",
        "dolohen.com",
        "histats.com",
        "mc.yandex.ru",
        "connect.facebook.net",
        "hotjar.com",
        "clarity.ms",
        "sentry.io",
        "mixpanel.com",
        "segment.io",
        "amplitude.com",
        "scorecardresearch.com",
        "quantserve.com",
        "chartbeat.com"
    )

    private val blockedPathFragments = arrayOf(
        "/pagead/",
        "/popunder",
        "/adserver/",
        "popads.js"
    )

    private val mediaExtensions = arrayOf(
        ".m3u8",
        ".mp4",
        ".ts",
        ".vtt",
        ".srt"
    )

    fun isCineJoyHost(host: String?): Boolean {
        if (host.isNullOrBlank()) {
            return false
        }
        val normalized = host.lowercase(Locale.US)
        return normalized == "cinejoy.pk" || normalized.endsWith(".cinejoy.pk")
    }

    fun isAllowedServiceHost(host: String?): Boolean {
        if (host.isNullOrBlank()) {
            return false
        }
        val normalized = host.lowercase(Locale.US)
        if (normalized == "a.wing.st" || normalized.endsWith(".a.wing.st")) {
            return false
        }
        return isCineJoyHost(normalized) ||
            normalized == "server2.wing.st" ||
            normalized == "lists2.wing.st" ||
            normalized == "api2.wing.st" ||
            normalized == "feb2.wing.st" ||
            normalized == "imdb2.wing.st" ||
            normalized == "trailers.wing.st" ||
            normalized == "challenges.cloudflare.com" ||
            normalized.endsWith(".challenges.cloudflare.com") ||
            normalized == "cloudflarecaptcha.com" ||
            normalized.endsWith(".cloudflarecaptcha.com") ||
            normalized == "dnstest.dev" ||
            normalized == "check.ddos-guard.net" ||
            normalized == "tmdb.org" ||
            normalized.endsWith(".tmdb.org")
    }

    fun isCineJoyHttpsUrl(rawUrl: String?): Boolean {
        val parsed = parseJavaUri(rawUrl) ?: return false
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
        val parsed = parseJavaUri(trimmed) ?: return false
        val scheme = parsed.scheme?.lowercase(Locale.US) ?: return false
        val host = parsed.host ?: return false
        if (isBlockedTarget(host, parsed.rawPath, trimmed)) {
            return false
        }
        if (isMainFrame) {
            return scheme == "https" && isAllowedServiceHost(host)
        }
        return scheme == "https"
    }

    fun isAllowedMediaUrl(rawUrl: String?): Boolean {
        val parsed = parseJavaUri(rawUrl) ?: return false
        val scheme = parsed.scheme?.lowercase(Locale.US) ?: return false
        if (scheme != "https") {
            return false
        }
        val host = parsed.host ?: return false
        return !isBlockedTarget(host, parsed.rawPath, rawUrl)
    }

    fun isBlockedUrl(rawUrl: String?): Boolean {
        val parsed = parseJavaUri(rawUrl) ?: return false
        val host = parsed.host ?: return false
        return isBlockedTarget(host, parsed.rawPath, rawUrl)
    }

    fun isBlocked(uri: Uri?): Boolean {
        if (uri == null) {
            return false
        }
        val host = uri.host ?: return false
        return isBlockedTarget(host, uri.path, uri.toString())
    }

    private fun isBlockedTarget(rawHost: String, rawPath: String?, rawFullUrl: String?): Boolean {
        val host = rawHost.lowercase(Locale.US)
        if (isAllowedServiceHost(host)) {
            return false
        }
        val path = (rawPath ?: "").lowercase(Locale.US)
        for (ext in mediaExtensions) {
            if (path.endsWith(ext)) {
                return false
            }
        }
        if (matchesBlockedDomain(host)) {
            return true
        }
        val fullTarget = (rawFullUrl ?: "").lowercase(Locale.US)
        for (fragment in blockedPathFragments) {
            if (fullTarget.contains(fragment)) {
                return true
            }
        }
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

    private fun matchesBlockedDomain(host: String): Boolean {
        var current = host
        while (current.isNotEmpty()) {
            if (blockedHosts.contains(current)) {
                return true
            }
            val dotIndex = current.indexOf('.')
            if (dotIndex < 0) {
                break
            }
            current = current.substring(dotIndex + 1)
        }
        return false
    }
}
