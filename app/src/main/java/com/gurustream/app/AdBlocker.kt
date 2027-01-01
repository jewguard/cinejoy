package com.gurustream.app

import android.net.Uri
import android.webkit.WebResourceResponse
import java.io.ByteArrayInputStream
import java.util.Locale

/**
 * Network-level ad and tracker blocking plus top-level navigation rules.
 * Embed iframes that are not on the block list load normally.
 */
object AdBlocker {

    private val SITE_DOMAINS = listOf("gurustreams.vercel.app")

    // Embed hosts that may load at top level (for example a redirect-based player page).
    private val EMBED_DOMAINS = listOf("ani.pm")

    // Any host label starting with one of these is treated as an embed host.
    private val EMBED_LABEL_PREFIXES = listOf("bingeapi", "vidsrc")

    private val BLOCKED_DOMAINS = setOf(
        "doubleclick.net", "googlesyndication.com", "googleadservices.com",
        "google-analytics.com", "googletagmanager.com", "googletagservices.com",
        "adservice.google.com", "adnxs.com", "adsrvr.org", "amazon-adsystem.com",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com", "mgid.com",
        "revcontent.com", "rubiconproject.com", "pubmatic.com", "openx.net",
        "casalemedia.com", "smartadserver.com", "popads.net", "popcash.net",
        "propellerads.com", "propellerclick.com", "exoclick.com", "exosrv.com",
        "juicyads.com", "trafficjunky.com", "trafficstars.com", "adsterra.com",
        "highperformanceformat.com", "highcpmgate.com", "profitablegatecpm.com",
        "effectivegatecpm.com", "topcreativeformat.com", "acscdn.com",
        "onclickalgo.com", "onclickmax.com", "onclkds.com", "adcash.com",
        "admaven.com", "hilltopads.net", "clickadu.com", "monetag.com",
        "alwingulla.com", "dolohen.com", "histats.com", "hotjar.com",
        "clarity.ms", "mixpanel.com", "segment.io", "amplitude.com",
        "scorecardresearch.com", "quantserve.com", "chartbeat.com", "bidgear.com",
        "adskeeper.com", "realsrv.com", "tsyndicate.com", "tsyndicate.net",
        "adtng.com", "wpadmngr.com"
    )

    private val BLOCKED_PATH_FRAGMENTS = listOf(
        "/pagead/", "/popunder", "/adserver/", "popads.js", "/adframe", "/vast.xml"
    )

    private fun hostOf(uri: Uri): String =
        uri.host.orEmpty().trimEnd('.').lowercase(Locale.US)

    private fun domainMatch(host: String, domain: String): Boolean =
        host == domain || host.endsWith(".$domain")

    fun isBlockedUrl(uri: Uri): Boolean {
        val host = hostOf(uri)
        if (host.isEmpty()) return false
        if (BLOCKED_DOMAINS.any { domainMatch(host, it) }) return true
        val path = uri.encodedPath.orEmpty().lowercase(Locale.US)
        return BLOCKED_PATH_FRAGMENTS.any { path.contains(it) }
    }

    fun isAllowedTopLevel(uri: Uri): Boolean {
        val host = hostOf(uri)
        if (host.isEmpty()) return false
        if (SITE_DOMAINS.any { domainMatch(host, it) }) return true
        if (EMBED_DOMAINS.any { domainMatch(host, it) }) return true
        return host.split('.').any { label -> EMBED_LABEL_PREFIXES.any { label.startsWith(it) } }
    }

    fun emptyResponse(): WebResourceResponse =
        WebResourceResponse("text/plain", "utf-8", ByteArrayInputStream(ByteArray(0)))
}
