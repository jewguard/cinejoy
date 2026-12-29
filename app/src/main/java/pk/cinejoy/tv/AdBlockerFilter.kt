package pk.cinejoy.tv

import android.net.Uri
import android.webkit.WebResourceResponse
import java.io.ByteArrayInputStream
import java.net.InetAddress
import java.net.URI
import java.util.Locale

object AdBlockerFilter {

    private val ALLOWED_WING_HOSTS = setOf(
        "api2.wing.st",
        "server2.wing.st",
        "lists2.wing.st",
        "subs2.wing.st",
        "imdb2.wing.st",
        "trailers.wing.st",
        "recaps.wing.st"
    )

    private val BLOCKED_HOSTS = setOf(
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
        "chartbeat.com",
        "bidgear.com",
        "adskeeper.com",
        "realsrv.com",
        "tsyndicate.com",
        "tsyndicate.net",
        "adtng.com",
        "wpadmngr.com"
    )

    private val BLOCKED_PATH_FRAGMENTS = listOf(
        "/pagead/",
        "/popunder",
        "/adserver/",
        "popads.js",
        "/adframe",
        "/vast.xml"
    )

    private val MEDIA_EXTENSIONS = listOf(
        ".m3u8",
        ".ts",
        ".m4s",
        ".mp4",
        ".vtt",
        ".srt",
        ".aac",
        ".key"
    )

    fun isCineJoyHost(host: String?): Boolean {
        if (host.isNullOrBlank()) {
            return false
        }
        val normalized = host.trim().trimEnd('.').lowercase(Locale.US)
        return normalized == "cinejoy.pk" || normalized == "www.cinejoy.pk"
    }

    private fun hostMatchesDomain(host: String, domain: String): Boolean {
        return host == domain || host.endsWith(".$domain")
    }

    private fun matchesBlockedDomain(host: String): Boolean {
        var current = host
        while (current.isNotEmpty()) {
            if (BLOCKED_HOSTS.contains(current)) {
                return true
            }
            val dotIdx = current.indexOf('.')
            if (dotIdx < 0) {
                break
            }
            current = current.substring(dotIdx + 1)
        }
        return false
    }

    fun isAllowedServiceHost(host: String?): Boolean {
        if (host.isNullOrBlank()) {
            return false
        }
        val normalized = host.trim().trimEnd('.').lowercase(Locale.US)
        if (normalized.isEmpty() || isDisallowedMediaHost(normalized)) {
            return false
        }
        if (hostMatchesDomain(normalized, "a.wing.st")) {
            return false
        }
        return normalized == "cinejoy.pk" ||
            normalized == "www.cinejoy.pk" ||
            ALLOWED_WING_HOSTS.contains(normalized) ||
            hostMatchesDomain(normalized, "themoviedb.org") ||
            hostMatchesDomain(normalized, "tmdb.org") ||
            hostMatchesDomain(normalized, "cloudflare.com") ||
            hostMatchesDomain(normalized, "cloudflarecaptcha.com") ||
            hostMatchesDomain(normalized, "dnstest.dev") ||
            hostMatchesDomain(normalized, "ddos-guard.net") ||
            hostMatchesDomain(normalized, "hcaptcha.com") ||
            hostMatchesDomain(normalized, "recaptcha.net") ||
            hostMatchesDomain(normalized, "trakt.tv") ||
            hostMatchesDomain(normalized, "simkl.com") ||
            normalized == "accounts.google.com" ||
            normalized == "appleid.apple.com" ||
            normalized == "github.com" ||
            normalized == "discord.com" ||
            normalized == "cdn.discordapp.com" ||
            normalized == "api.introdb.app" ||
            normalized == "api.theintrodb.org"
    }

    fun isAllowedSubframeHost(host: String?): Boolean {
        if (host.isNullOrBlank()) {
            return false
        }
        val normalized = host.trim().trimEnd('.').lowercase(Locale.US)
        if (normalized.isEmpty() || isDisallowedMediaHost(normalized)) {
            return false
        }
        return normalized == "cinejoy.pk" ||
            normalized == "www.cinejoy.pk" ||
            hostMatchesDomain(normalized, "challenges.cloudflare.com") ||
            hostMatchesDomain(normalized, "cloudflarecaptcha.com") ||
            hostMatchesDomain(normalized, "ddos-guard.net") ||
            hostMatchesDomain(normalized, "hcaptcha.com") ||
            hostMatchesDomain(normalized, "recaptcha.net") ||
            hostMatchesDomain(normalized, "youtube.com") ||
            hostMatchesDomain(normalized, "youtube-nocookie.com")
    }

    fun isContactMail(rawUrl: String?): Boolean {
        return rawUrl.equals("mailto:contact@cinejoy.pk", ignoreCase = true)
    }

    private val YOUTUBE_PAGE_HOSTS = setOf("youtube.com", "www.youtube.com", "m.youtube.com")
    private val YOUTUBE_VIDEO_ID = Regex("[A-Za-z0-9_-]{11}")

    fun youTubeVideoPage(rawUrl: String?): String? {
        val parsed = parseJavaUri(rawUrl) ?: return null
        if (hasRawUserInfo(parsed) || parsed.port != -1 || parsed.scheme != "https" ||
            parsed.host !in YOUTUBE_PAGE_HOSTS || parsed.rawPath != "/watch"
        ) {
            return null
        }
        val id = parsed.rawQuery.orEmpty().split('&').firstOrNull { it.startsWith("v=") }?.substring(2)
        return if (id != null && YOUTUBE_VIDEO_ID.matches(id)) "https://www.youtube.com/watch?v=$id" else null
    }

    private fun hasRawUserInfo(parsed: URI): Boolean {
        if (!parsed.rawUserInfo.isNullOrEmpty()) {
            return true
        }
        return parsed.rawAuthority?.contains("@") == true
    }

    private fun parseNonStandardIPv4(rawHost: String): Long? {
        val parts = rawHost.split('.')
        if (parts.isEmpty() || parts.size > 4) {
            return null
        }
        val values = LongArray(parts.size)
        for (i in parts.indices) {
            val part = parts[i]
            if (part.isEmpty()) {
                return null
            }
            val parsed: Long? = when {
                part.startsWith("0x", ignoreCase = true) -> {
                    val digits = part.substring(2)
                    if (digits.isEmpty() || !digits.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) {
                        null
                    } else {
                        digits.toLongOrNull(16)
                    }
                }
                part.startsWith("0") && part.length > 1 -> {
                    if (!part.all { it in '0'..'7' }) {
                        null
                    } else {
                        part.toLongOrNull(8)
                    }
                }
                else -> {
                    if (!part.all { it in '0'..'9' }) {
                        null
                    } else {
                        part.toLongOrNull(10)
                    }
                }
            }
            if (parsed == null || parsed < 0L) {
                return null
            }
            values[i] = parsed
        }
        for (i in 0 until values.size - 1) {
            if (values[i] > 255L) {
                return null
            }
        }
        val lastLimit = 1L shl (8 * (5 - values.size))
        if (values[values.size - 1] >= lastLimit) {
            return null
        }
        var ip = 0L
        for (i in 0 until values.size - 1) {
            val shift = 24 - (i * 8)
            ip = ip or (values[i] shl shift)
        }
        ip = ip or values[values.size - 1]
        return if (ip in 0L..0xFFFFFFFFL) ip else null
    }

    private fun isDisallowedIPv4(ip: Long): Boolean {
        val b0 = ((ip ushr 24) and 0xFFL).toInt()
        val b1 = ((ip ushr 16) and 0xFFL).toInt()
        val b2 = ((ip ushr 8) and 0xFFL).toInt()
        return when {
            b0 == 0 -> true
            b0 == 10 -> true
            b0 == 100 && b1 in 64..127 -> true
            b0 == 127 -> true
            b0 == 169 && b1 == 254 -> true
            b0 == 172 && b1 in 16..31 -> true
            b0 == 192 && b1 == 0 && b2 == 0 -> true
            b0 == 192 && b1 == 0 && b2 == 2 -> true
            b0 == 192 && b1 == 168 -> true
            b0 == 198 && b1 in 18..19 -> true
            b0 == 198 && b1 == 51 && b2 == 100 -> true
            b0 == 203 && b1 == 0 && b2 == 113 -> true
            b0 >= 224 -> true
            else -> false
        }
    }

    private fun parseIPv6Hextets(segmentStr: String): List<Int>? {
        if (segmentStr.isEmpty()) {
            return emptyList()
        }
        val parts = segmentStr.split(':')
        val out = ArrayList<Int>(parts.size * 2)
        for (idx in parts.indices) {
            val part = parts[idx]
            if (part.isEmpty()) {
                return null
            }
            if (part.contains('.')) {
                if (idx != parts.size - 1) {
                    return null
                }
                val v4Parts = part.split('.')
                if (v4Parts.size != 4) {
                    return null
                }
                val octets = IntArray(4)
                for (oi in 0 until 4) {
                    val s = v4Parts[oi]
                    if (s.isEmpty() || !s.all { it in '0'..'9' }) {
                        return null
                    }
                    val v = s.toIntOrNull() ?: return null
                    if (v !in 0..255) {
                        return null
                    }
                    octets[oi] = v
                }
                out.add((octets[0] shl 8) or octets[1])
                out.add((octets[2] shl 8) or octets[3])
            } else {
                if (part.length > 4 || !part.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' }) {
                    return null
                }
                val valHex = part.toIntOrNull(16) ?: return null
                out.add(valHex)
            }
        }
        return out
    }

    private fun parseIPv6Bytes(raw: String): IntArray? {
        val dblIdx = raw.indexOf("::")
        val allHextets = IntArray(8)
        if (dblIdx >= 0) {
            if (raw.indexOf("::", dblIdx + 2) >= 0) {
                return null
            }
            val leftStr = raw.substring(0, dblIdx)
            val rightStr = raw.substring(dblIdx + 2)
            val left = parseIPv6Hextets(leftStr) ?: return null
            val right = parseIPv6Hextets(rightStr) ?: return null
            if (left.size + right.size >= 8) {
                return null
            }
            for (i in left.indices) {
                allHextets[i] = left[i]
            }
            val rightStart = 8 - right.size
            for (i in right.indices) {
                allHextets[rightStart + i] = right[i]
            }
        } else {
            val list = parseIPv6Hextets(raw) ?: return null
            if (list.size != 8) {
                return null
            }
            for (i in 0 until 8) {
                allHextets[i] = list[i]
            }
        }
        val bytes = IntArray(16)
        for (i in 0 until 8) {
            bytes[i * 2] = (allHextets[i] ushr 8) and 0xFF
            bytes[i * 2 + 1] = allHextets[i] and 0xFF
        }
        return bytes
    }

    private fun isDisallowedIPv6Bytes(b: IntArray): Boolean {
        if (b.size != 16) {
            return true
        }
        if (b.all { it == 0 }) {
            return true
        }
        val isLoopback = (0 until 15).all { b[it] == 0 } && b[15] == 1
        if (isLoopback) {
            return true
        }
        if ((b[0] and 0xFE) == 0xFC) {
            return true
        }
        if (b[0] == 0xFE && (b[1] and 0xC0) == 0x80) {
            return true
        }
        if (b[0] == 0xFE && (b[1] and 0xC0) == 0xC0) {
            return true
        }
        if (b[0] == 0xFF) {
            return true
        }
        if (b[0] == 0x01 && b[1] == 0x00 && (2 until 8).all { b[it] == 0 }) {
            return true
        }
        if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0D && b[3] == 0xB8) {
            return true
        }
        if (b[0] == 0x20 && b[1] == 0x02) {
            val sixToFourIp = ((b[2].toLong() and 0xFFL) shl 24) or
                ((b[3].toLong() and 0xFFL) shl 16) or
                ((b[4].toLong() and 0xFFL) shl 8) or
                (b[5].toLong() and 0xFFL)
            if (isDisallowedIPv4(sixToFourIp)) {
                return true
            }
        }
        val isV4Mapped = (0 until 10).all { b[it] == 0 } && b[10] == 0xFF && b[11] == 0xFF
        val isV4Compat = (0 until 12).all { b[it] == 0 }
        val isNat64 = b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xFF && b[3] == 0x9B && (4 until 12).all { b[it] == 0 }
        val isLocalNat64 = b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xFF && b[3] == 0x9B && b[4] == 0x00 && b[5] == 0x01 && (6 until 12).all { b[it] == 0 }
        if (isV4Mapped || isV4Compat || isNat64 || isLocalNat64) {
            val mappedIp = ((b[12].toLong() and 0xFFL) shl 24) or
                ((b[13].toLong() and 0xFFL) shl 16) or
                ((b[14].toLong() and 0xFFL) shl 8) or
                (b[15].toLong() and 0xFFL)
            return isDisallowedIPv4(mappedIp)
        }
        return false
    }

    fun isDisallowedIpBytes(bytes: ByteArray): Boolean {
        return when (bytes.size) {
            4 -> {
                val ip = ((bytes[0].toLong() and 0xFFL) shl 24) or
                    ((bytes[1].toLong() and 0xFFL) shl 16) or
                    ((bytes[2].toLong() and 0xFFL) shl 8) or
                    (bytes[3].toLong() and 0xFFL)
                isDisallowedIPv4(ip)
            }
            16 -> {
                val ints = IntArray(16) { idx -> bytes[idx].toInt() and 0xFF }
                isDisallowedIPv6Bytes(ints)
            }
            else -> true
        }
    }

    fun isAllowedResolvedAddresses(addresses: List<InetAddress>): Boolean {
        return addresses.isNotEmpty() && addresses.all { addr -> !isDisallowedIpBytes(addr.address) }
    }

    fun isDisallowedMediaHost(rawHost: String): Boolean {
        var host = rawHost.trim().lowercase(Locale.US)
        if (host.startsWith("[") && host.endsWith("]") && host.length >= 2) {
            host = host.substring(1, host.length - 1)
        }
        host = host.trimEnd('.')
        if (host.isEmpty()) {
            return true
        }
        if (host == "localhost" ||
            host.endsWith(".localhost") ||
            host.endsWith(".local") ||
            host.endsWith(".localdomain") ||
            host.endsWith(".internal") ||
            host.endsWith(".home.arpa")
        ) {
            return true
        }
        val v4 = parseNonStandardIPv4(host)
        if (v4 != null) {
            return isDisallowedIPv4(v4)
        }
        if (host.contains(':')) {
            if (host.contains('%')) {
                return true
            }
            val b = parseIPv6Bytes(host) ?: return true
            return isDisallowedIPv6Bytes(b)
        }
        return false
    }

    private val ALLOWED_MEDIA_HEADER_KEYS = setOf(
        "accept",
        "accept-language",
        "origin",
        "range",
        "referer",
        "user-agent"
    )

    fun sanitizeMediaHeaders(raw: Map<String, String>): Map<String, String> {
        if (raw.isEmpty()) {
            return emptyMap()
        }
        val clean = linkedMapOf<String, String>()
        for ((k, v) in raw) {
            if (clean.size >= 8) {
                break
            }
            val tk = k.trim()
            val tv = v.trim()
            if (tk.isEmpty() || tk.length > 64 || tv.isEmpty() || tv.length > 512) {
                continue
            }
            if (!ALLOWED_MEDIA_HEADER_KEYS.contains(tk.lowercase(Locale.US))) {
                continue
            }
            if (tk.any { it.code <= 0x1F || it.code == 0x7F } || tv.any { it.code <= 0x1F || it.code == 0x7F }) {
                continue
            }
            clean[tk] = tv
        }
        return clean
    }

    fun isCineJoyHttpsUrl(rawUrl: String?): Boolean {
        val parsed = parseJavaUri(rawUrl) ?: return false
        if (hasRawUserInfo(parsed)) {
            return false
        }
        if (parsed.port != -1 && parsed.port != 443) {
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
        if (hasRawUserInfo(parsed)) {
            return false
        }
        if (parsed.port != -1 && parsed.port != 443) {
            return false
        }
        val scheme = parsed.scheme?.lowercase(Locale.US) ?: return false
        val host = parsed.host ?: return false
        if (scheme != "https" || host.isBlank() || isDisallowedMediaHost(host) || isBlockedUrl(trimmed)) {
            return false
        }
        if (isMainFrame) {
            return isAllowedServiceHost(host)
        }
        return isAllowedSubframeHost(host)
    }

    fun isAllowedMediaUrl(rawUrl: String?): Boolean {
        val parsed = parseJavaUri(rawUrl) ?: return false
        if (hasRawUserInfo(parsed)) {
            return false
        }
        if (parsed.port != -1 && parsed.port != 443) {
            return false
        }
        val scheme = parsed.scheme?.lowercase(Locale.US) ?: return false
        if (scheme != "https") {
            return false
        }
        val host = parsed.host ?: return false
        return host.isNotBlank() && !isDisallowedMediaHost(host) && !isBlockedUrl(rawUrl)
    }

    fun isSubframeDocumentRequest(isForMainFrame: Boolean, headers: Map<String, String>?): Boolean {
        if (isForMainFrame || headers.isNullOrEmpty()) {
            return false
        }
        var dest = ""
        var mode = ""
        for ((k, v) in headers) {
            if (k.equals("Sec-Fetch-Dest", ignoreCase = true)) {
                dest = v.trim().lowercase(Locale.US)
            } else if (k.equals("Sec-Fetch-Mode", ignoreCase = true)) {
                mode = v.trim().lowercase(Locale.US)
            }
        }
        if (dest == "iframe" || dest == "frame" || dest == "fencedframe") {
            return true
        }
        return mode == "navigate"
    }

    fun isBlockedUrl(rawUrl: String?): Boolean {
        val trimmed = rawUrl?.trim().orEmpty()
        if (trimmed.isEmpty()) {
            return false
        }
        val parsed = parseJavaUri(trimmed)
        val host: String
        val path: String
        if (parsed != null) {
            host = parsed.host?.trim()?.trimEnd('.')?.lowercase(Locale.US) ?: ""
            path = (parsed.rawPath ?: parsed.path ?: "").lowercase(Locale.US)
        } else {
            val fallback = parseFallbackUrlParts(trimmed)
            if (fallback == null) {
                val lowerRaw = trimmed.lowercase(Locale.US)
                return lowerRaw.startsWith("http://") || lowerRaw.startsWith("https://")
            }
            host = fallback.first
            path = fallback.second
        }
        if (host.isEmpty()) {
            val lowerRaw = trimmed.lowercase(Locale.US)
            return lowerRaw.startsWith("http://") || lowerRaw.startsWith("https://")
        }
        if (hostMatchesDomain(host, "a.wing.st")) {
            return true
        }
        if (isAllowedServiceHost(host)) {
            return false
        }
        if (matchesBlockedDomain(host)) {
            return true
        }
        for (ext in MEDIA_EXTENSIONS) {
            if (path.endsWith(ext)) {
                return false
            }
        }
        val fullTarget = trimmed.lowercase(Locale.US)
        for (fragment in BLOCKED_PATH_FRAGMENTS) {
            if (fullTarget.contains(fragment)) {
                return true
            }
        }
        return false
    }

    fun isBlocked(uri: Uri?): Boolean {
        return isBlockedUrl(uri?.toString())
    }

    private fun parseFallbackUrlParts(trimmed: String): Pair<String, String>? {
        val schemeIdx = trimmed.indexOf("://")
        if (schemeIdx <= 0) {
            return null
        }
        val rest = trimmed.substring(schemeIdx + 3)
        val authorityEnd = rest.indexOfFirst { it == '/' || it == '?' || it == '#' || it == '\\' }
        if (authorityEnd >= 0 && rest[authorityEnd] == '\\') {
            return null
        }
        try {
            val androidUri = Uri.parse(trimmed)
            val uriHost = androidUri?.host?.trim()?.trimEnd('.')?.lowercase(Locale.US)
            if (!uriHost.isNullOrEmpty()) {
                val uriPath = (androidUri.path ?: "").lowercase(Locale.US)
                return Pair(uriHost, uriPath)
            }
        } catch (_: Throwable) {
        }
        val authority = if (authorityEnd >= 0) rest.substring(0, authorityEnd) else rest
        val hostPort = authority.substringAfterLast('@')
        val hostRaw = if (hostPort.startsWith("[")) {
            val endBracket = hostPort.indexOf(']')
            if (endBracket > 0) hostPort.substring(0, endBracket + 1) else hostPort
        } else {
            hostPort.substringBefore(':')
        }
        val host = hostRaw.trim().trimEnd('.').lowercase(Locale.US)
        if (host.isEmpty()) {
            return null
        }
        val pathPart = if (authorityEnd >= 0 && rest[authorityEnd] == '/') {
            val afterSlash = rest.substring(authorityEnd)
            val pathEnd = afterSlash.indexOfFirst { it == '?' || it == '#' }
            if (pathEnd >= 0) afterSlash.substring(0, pathEnd) else afterSlash
        } else {
            ""
        }
        return Pair(host, pathPart.lowercase(Locale.US))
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
