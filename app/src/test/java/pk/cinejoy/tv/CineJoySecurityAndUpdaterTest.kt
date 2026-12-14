package pk.cinejoy.tv

import android.content.SharedPreferences
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.lang.reflect.Proxy
import java.nio.file.Files

class CineJoySecurityAndUpdaterTest {

    @Test
    fun adBlockerAllowsAuthAndChallengeHostsWhileBlockingAds() {
        assertTrue(AdBlockerFilter.isAllowedServiceHost("cinejoy.pk"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("www.cinejoy.pk"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("server2.wing.st"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("lists2.wing.st"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("challenges.cloudflare.com"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("sub.challenges.cloudflare.com"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("cloudflarecaptcha.com"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("cdn.cloudflarecaptcha.com"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("dnstest.dev"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("check.ddos-guard.net"))
        assertTrue(AdBlockerFilter.isAllowedServiceHost("image.tmdb.org"))

        assertTrue(AdBlockerFilter.isAllowedServiceHost("a.wing.st"))
        assertFalse(AdBlockerFilter.isAllowedServiceHost(""))
        assertFalse(AdBlockerFilter.isBlockedUrl("https://a.wing.st/script.js"))
        assertFalse(AdBlockerFilter.isBlockedUrl("https://server2.wing.st/api/auth/login"))
        assertFalse(AdBlockerFilter.isBlockedUrl("https://challenges.cloudflare.com/turnstile/v0/api.js"))
        assertFalse(AdBlockerFilter.isBlockedUrl("https://cdn.stream.example/master.m3u8"))
    }

    @Test
    fun strictHttpsNavigationAndOriginValidation() {
        assertTrue(AdBlockerFilter.isCineJoyHttpsUrl("https://cinejoy.pk/"))
        assertTrue(AdBlockerFilter.isCineJoyHttpsUrl("https://www.cinejoy.pk/watch/123"))
        assertFalse(AdBlockerFilter.isCineJoyHttpsUrl("http://cinejoy.pk/"))
        assertFalse(AdBlockerFilter.isCineJoyHttpsUrl("https://evilcinejoy.pk/"))
        assertFalse(AdBlockerFilter.isCineJoyHttpsUrl("javascript:alert(1)"))

        assertTrue(AdBlockerFilter.isCineJoyHost("cinejoy.pk"))
        assertTrue(AdBlockerFilter.isCineJoyHost("www.cinejoy.pk"))
        assertFalse(AdBlockerFilter.isCineJoyHost("sub.cinejoy.pk"))
        assertFalse(AdBlockerFilter.isCineJoyHost("evilcinejoy.pk"))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("about:blank", isMainFrame = true))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("https://cinejoy.pk/", isMainFrame = true))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("https://challenges.cloudflare.com/cdn-cgi/challenge", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("http://cinejoy.pk/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("http://server2.wing.st/api/auth/login", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://cdn.example/", isMainFrame = true))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("https://cdn.example/", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("http://cdn.example/frame", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://127.0.0.1/", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://[::1]/", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://[fc00::1]/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://[fe80::1]/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://local.internal/", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://router.local/", isMainFrame = false))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("about:srcdoc", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("about:srcdoc", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://user@cinejoy.pk/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isCineJoyHttpsUrl("https://user@cinejoy.pk/"))
        assertFalse(AdBlockerFilter.isCineJoyHttpsUrl("https://@cinejoy.pk/"))
        assertFalse(AdBlockerFilter.isCineJoyHttpsUrl("https://cinejoy.pk:8443/"))
        assertTrue(AdBlockerFilter.isCineJoyHttpsUrl("https://cinejoy.pk:443/"))

        assertTrue(AdBlockerFilter.isAllowedMediaUrl("https://cdn.example.net/video/index.m3u8"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://@cdn.example.net/video/index.m3u8"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("http://cdn.example.net/video/index.m3u8"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("file:///etc/passwd"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://localhost/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://127.0.0.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://0177.0.0.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://10.0.0.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://172.16.0.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://192.168.1.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://192.0.2.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://198.51.100.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://203.0.113.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://169.254.169.254/latest/meta-data"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://100.64.0.1/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://2130706433/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://[::1]/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://[fd00::1]/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://[fe80::1]/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://[::ffff:127.0.0.1]/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://[::ffff:7f00:1]/video.mp4"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://[64:ff9b::127.0.0.1]/video.mp4"))

        val cleanHeaders = AdBlockerFilter.sanitizeMediaHeaders(
            mapOf(
                "Referer" to "https://cinejoy.pk/",
                "Origin" to "https://cinejoy.pk",
                "Authorization" to "Bearer secret",
                "Accept" to "bad\r\nheader",
                "X-Blank" to "   "
            )
        )
        assertEquals("https://cinejoy.pk/", cleanHeaders["Referer"])
        assertEquals("https://cinejoy.pk", cleanHeaders["Origin"])
        assertNull(cleanHeaders["Authorization"])
        assertNull(cleanHeaders["Accept"])
        assertNull(cleanHeaders["X-Blank"])
    }

    @Test
    fun derivedUserAgentStripsWebViewTokenAndMobileOnTv() {
        val sample = "Mozilla/5.0 (Linux; Android 14; Pixel 8 Build/AP2A; wv) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/133.0.6943.49 Mobile Safari/537.36"
        val mobileUa = MainActivity.deriveUserAgent(sample, isTvPlatform = false)
        assertFalse(mobileUa.contains("; wv"))
        assertTrue(mobileUa.contains("Chrome/133.0.6943.49"))
        assertTrue(mobileUa.contains("Mobile Safari/537.36"))

        val tvUa = MainActivity.deriveUserAgent(sample, isTvPlatform = true)
        assertFalse(tvUa.contains("; wv"))
        assertFalse(tvUa.contains(" Mobile "))
        assertTrue(tvUa.contains("Chrome/133.0.6943.49"))
    }

    @Test
    fun updaterVersionComparisonAndStrictTagValidation() {
        assertEquals(Triple(1, 0, 4), GitHubUpdater.parseReleaseTag("v1.0.4"))
        assertEquals(Triple(1, 0, 4), GitHubUpdater.parseReleaseTag("  v1.0.4\n"))
        assertEquals("downloading", UpdateCheckStatus.DOWNLOADING.wireValue)
        assertNull(GitHubUpdater.parseReleaseTag("1.0.4"))
        assertNull(GitHubUpdater.parseReleaseTag("v1.0.4-beta"))
        assertNull(GitHubUpdater.parseReleaseTag("v1.0"))

        assertTrue(GitHubUpdater.isNewerVersion("v1.0.4", "1.0.3"))
        assertTrue(GitHubUpdater.isNewerVersion("v1.1.0", "1.0.9"))
        assertTrue(GitHubUpdater.isNewerVersion("v2.0.0", "1.9.9"))
        assertFalse(GitHubUpdater.isNewerVersion("v1.0.3", "1.0.3"))
        assertFalse(GitHubUpdater.isNewerVersion("v1.0.2", "1.0.3"))
        assertFalse(GitHubUpdater.isNewerVersion("v1.0.4-rc1", "1.0.3"))
    }

    @Test
    fun updaterRunsEveryTwentyMinutes() {
        assertEquals(1200, GitHubUpdater.UPDATE_CHECK_INTERVAL_SECONDS)
        assertEquals(1_200_000L, GitHubUpdater.UPDATE_CHECK_INTERVAL_MS)
        assertEquals(1_500L, GitHubUpdater.UPDATE_INITIAL_CHECK_DELAY_MS)
        assertEquals(12_000L, GitHubUpdater.MANUAL_CHECK_COOLDOWN_MS)
    }

    @Test
    fun updaterDownloadHostSha256AndBoundedStreamChecks() {
        assertTrue(GitHubUpdater.isAllowedDownloadUrl("https://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))
        assertTrue(GitHubUpdater.isAllowedDownloadUrl("https://objects.githubusercontent.com/github-production-release-asset/123"))
        assertTrue(GitHubUpdater.isAllowedDownloadUrl("https://release-assets.githubusercontent.com/asset/456"))
        assertFalse(GitHubUpdater.isAllowedDownloadUrl("http://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))
        assertFalse(GitHubUpdater.isAllowedDownloadUrl("https://evil.example.com/cinejoy-android.apk"))
        assertFalse(GitHubUpdater.isAllowedDownloadUrl("https://evil@github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))
        assertFalse(GitHubUpdater.isAllowedDownloadUrl("https://@github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))
        assertFalse(GitHubUpdater.isAllowedDownloadUrl("https://github.com:8443/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))
        assertTrue(GitHubUpdater.isAllowedDownloadUrl("https://github.com:443/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))

        val small = GitHubUpdater.readStreamBounded(ByteArrayInputStream("hello".toByteArray()), 10)
        assertNotNull(small)
        assertEquals("hello", String(small!!))
        val tooLarge = GitHubUpdater.readStreamBounded(ByteArrayInputStream(ByteArray(32)), 16)
        assertNull(tooLarge)

        val hashA = "a".repeat(64)
        val hashB = "b".repeat(64)
        val parsed = GitHubUpdater.parseSha256Sums(
            "$hashA  cinejoy-android.apk\n${hashB.uppercase()} *./dist/cinejoy-firestick.apk\ninvalid line\n"
        )
        assertEquals(hashA, parsed["cinejoy-android.apk"])
        assertEquals(hashB, parsed["cinejoy-firestick.apk"])
        assertEquals(2, parsed.size)

        assertTrue(GitHubUpdater.constantTimeEquals(hashA, "a".repeat(64)))
        assertFalse(GitHubUpdater.constantTimeEquals(hashA, hashB))
        assertFalse(GitHubUpdater.constantTimeEquals(hashA, "short"))
    }

    @Test
    fun updaterCanonicalContainmentRejectsTraversalAndSymlinks() {
        val root = Files.createTempDirectory("cinejoy-upd-test").toFile()
        val updatesDir = File(root, "updates").apply { mkdirs() }
        val validApk = File(updatesDir, "cinejoy-1.0.4.apk").apply { writeText("apk") }
        val nonApk = File(updatesDir, "cinejoy-1.0.4.txt").apply { writeText("txt") }
        val outsideApk = File(root, "outside.apk").apply { writeText("out") }
        val linkApk = File(updatesDir, "link.apk")
        Files.createSymbolicLink(linkApk.toPath(), outsideApk.toPath())

        try {
            assertTrue(GitHubUpdater.isContainedRegularFile(validApk, updatesDir))
            assertFalse(GitHubUpdater.isContainedRegularFile(nonApk, updatesDir))
            assertFalse(GitHubUpdater.isContainedRegularFile(outsideApk, updatesDir))
            assertFalse(GitHubUpdater.isContainedRegularFile(File(updatesDir, "../outside.apk"), updatesDir))
            assertFalse(GitHubUpdater.isContainedRegularFile(linkApk, updatesDir))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun updaterParsesShortCategorizedChangelog() {
        val md = """
            ### Added
            - macOS Apple Silicon app
            - Windows native executable
            - Automatic GitHub updater
            - Fourth item ignored

            ### Fixed
            - Login and Turnstile signup
            - Fill screen aspect scaling

            ### Removed
            - Redundant fullscreen button
        """.trimIndent()
        val parsed = GitHubUpdater.parseShortChangelog(md)
        assertEquals(3, parsed.added.size)
        assertEquals("macOS Apple Silicon app", parsed.added[0])
        assertEquals(2, parsed.fixed.size)
        assertEquals("Login and Turnstile signup", parsed.fixed[0])
        assertEquals(1, parsed.removed.size)
        assertEquals("Redundant fullscreen button", parsed.removed[0])

        val staged = StagedUpdateInfo("1.0.4", "/tmp/x.apk", "a".repeat(64), parsed)
        val json = staged.toBannerJson()
        assertNotNull(json)
        assertTrue(json.contains("\"version\":\"1.0.4\""))
        assertTrue(json.contains("\"mode\":\"apply\""))

        val xssStaged = StagedUpdateInfo(
            "1.0.9",
            "/tmp/x.apk",
            "a".repeat(64),
            ChangelogSummary(
                added = listOf("<script>alert(1)&</script>"),
                fixed = listOf("Line\u2028Sep\u2029End"),
                removed = emptyList()
            )
        )
        val xssJson = xssStaged.toBannerJson()
        assertTrue(xssJson.contains("\\u003cscript\\u003e"))
        assertTrue(xssJson.contains("\\u0026"))
        assertTrue(xssJson.contains("\\u2028") && xssJson.contains("\\u2029"))
        assertFalse(xssJson.contains("<") || xssJson.contains(">") || xssJson.contains("&"))
        assertFalse(xssJson.contains("\u2028") || xssJson.contains("\u2029"))

        val checkAvailJson = UpdateCheckResult(
            status = UpdateCheckStatus.AVAILABLE,
            staged = xssStaged,
            message = "Update <ready> & staged"
        ).toResultJson()
        assertTrue(checkAvailJson.contains("\"status\":\"available\""))
        assertTrue(checkAvailJson.contains("\\u003cready\\u003e"))
        assertFalse(checkAvailJson.contains("<") || checkAvailJson.contains(">") || checkAvailJson.contains("&"))
        assertFalse(checkAvailJson.contains("\u2028") || checkAvailJson.contains("\u2029"))

        val rateJson = UpdateCheckResult(
            status = UpdateCheckStatus.RATE_LIMITED,
            staged = null,
            message = "Please wait before checking again.",
            retryAfterSeconds = 7
        ).toResultJson()
        assertTrue(rateJson.contains("\"status\":\"rate_limited\""))
        assertTrue(rateJson.contains("\"retryAfterSeconds\":7"))
    }

    @Test
    fun bridgeTokenManagerEnforcesPerLoadOriginAndRotation() {
        val manager = BridgeTokenManager()
        assertNull(manager.rotateToken("https://evil.example/"))
        assertNull(manager.rotateToken("http://cinejoy.pk/"))
        assertNull(manager.rotateToken("https://user@cinejoy.pk/"))

        val t1 = manager.rotateToken("https://cinejoy.pk/watch/1")
        assertNotNull(t1)
        assertEquals(64, t1!!.length)
        assertTrue(manager.validateCall(t1, "https://cinejoy.pk/watch/1", isMainFrame = true))
        assertFalse(manager.validateCall(null, "https://cinejoy.pk/watch/1", isMainFrame = true))
        assertFalse(manager.validateCall("wrong", "https://cinejoy.pk/watch/1", isMainFrame = true))
        assertFalse(manager.validateCall(t1, "https://cinejoy.pk/watch/1", isMainFrame = false))
        assertFalse(manager.validateCall(t1, "https://evil.example/", isMainFrame = true))
        assertFalse(manager.validateCall(t1, "http://cinejoy.pk/watch/1", isMainFrame = true))

        val t2 = manager.rotateToken("https://www.cinejoy.pk/")
        assertNotNull(t2)
        assertFalse(t1 == t2)
        assertFalse(manager.validateCall(t1, "https://www.cinejoy.pk/", isMainFrame = true))
        assertTrue(manager.validateCall(t2, "https://www.cinejoy.pk/", isMainFrame = true))

        manager.invalidate()
        assertFalse(manager.validateCall(t2, "https://www.cinejoy.pk/", isMainFrame = true))
    }

    @Test
    fun coreScriptGatesOriginAndDoesNotLeakToken() {
        val token = "deadbeef".repeat(8)
        val script = SpatialNavigationEngine.buildCoreScript(token)
        assertTrue(script.contains("window !== window.top"))
        assertTrue(script.contains("location.protocol !== \"https:\""))
        assertTrue(script.contains("cinejoy\\.pk"))
        assertTrue(script.contains("(\"$token\")"))
        assertTrue(script.contains(SpatialNavigationEngine.coreSyncSlot))
        assertTrue(script.contains(SpatialNavigationEngine.platformSyncSlot))
        assertTrue(script.contains("Object.defineProperty"))
        assertTrue(script.contains("https://subs2.wing.st"))
        assertTrue(script.contains("https://recaps.wing.st"))
        assertTrue(script.contains("https://subs2.wing.st/sub/"))
        assertTrue(script.contains(".login-panel"))
        assertTrue(script.contains("Storage.prototype.setItem"))
        assertTrue(script.contains("vid.style.objectFit"))
        assertTrue(script.contains("attributeFilter: [\"class\", \"style\"]"))
        assertTrue(script.contains("preferStorage"))
        assertTrue(script.contains("dns-prefetch"))
        assertTrue(script.contains("__cinejoyEnsureWatchPreconnects"))
        assertTrue(script.contains("__cinejoyPruneSubtitleTracks"))
        assertTrue(script.contains("__cinejoyAttachVideoStallRecovery"))
        assertTrue(script.contains("navigator.serviceWorker"))
        assertTrue(script.contains("pointerover"))
        assertTrue(script.contains("__cjTrackHooked"))
        assertTrue(script.contains("100vw"))
        assertTrue(script.contains("--cj-vid-sx"))
        assertTrue(script.contains("innerText"))
        assertTrue(script.contains("#cinejoy-"))
        assertTrue(script.contains("XMLHttpRequest"))
        assertTrue(script.contains("retry-after"))
        assertTrue(script.contains("data-cj-toast"))
        assertTrue(script.contains("180000"))
        assertFalse(script.contains("syncToken"))
        assertFalse(script.contains("window._tk"))
        assertFalse(script.contains("window.__cinejoyBridgeToken"))

        val syncScript = SpatialNavigationEngine.buildCoreTokenSyncScript(token)
        assertTrue(syncScript.contains("window!==window.top"))
        assertTrue(syncScript.contains("location.protocol!==\"https:\""))
        assertTrue(syncScript.contains("cinejoy\\.pk"))
        assertTrue(syncScript.contains("(\"$token\")"))
        assertTrue(syncScript.contains(SpatialNavigationEngine.coreSyncSlot))
        assertTrue(syncScript.contains(SpatialNavigationEngine.platformSyncSlot))
        assertFalse(syncScript.contains("syncToken"))
        assertFalse(syncScript.contains("window._tk"))
        assertFalse(syncScript.contains("window.__cinejoyBridgeToken"))

        val platformScript = PlatformWebEngine.buildScript(token)
        assertTrue(platformScript.contains("window !== window.top"))
        assertTrue(platformScript.contains("location.protocol !== \"https:\""))
        assertTrue(platformScript.contains("cinejoy\\.pk"))
        assertTrue(platformScript.contains(SpatialNavigationEngine.platformSyncSlot))
        assertTrue(platformScript.contains("Object.defineProperty"))
        assertTrue(platformScript.contains("Object.freeze"))
        assertTrue(platformScript.contains(".settings-popover"))
        assertFalse(platformScript.contains("location.pathname.indexOf(\"/settings\")"))
        if (PlatformWebEngine.IS_TV_ENGINE) {
            assertTrue(platformScript.contains(".bulletin"))
            assertTrue(platformScript.contains("isVerticallyScrollableNode"))
            assertTrue(platformScript.contains("hudWakeFocusRetryTimer"))
            assertTrue(platformScript.contains("cinejoy_tv_presets_v1"))
            assertTrue(platformScript.contains("[role=\\\"switch\\\"]"))
            assertTrue(platformScript.contains("cinejoy-tv-fit"))
            assertTrue(platformScript.contains(".server-panel"))
            assertTrue(platformScript.contains("reconcileInputFocus"))
            assertTrue(platformScript.contains(".snowfall"))
            val earlyTv = PlatformWebEngine.buildEarlyTvDocumentStartScript()
            assertTrue(earlyTv.contains("cinejoy-tv-fit"))
            assertTrue(earlyTv.contains("width=1280"))
        } else {
            assertTrue(platformScript.contains("__cinejoyBindVideoFit(null)"))
            assertTrue(platformScript.contains("location.pathname === \"/settings\""))
            assertTrue(platformScript.contains(".server-panel"))
        }
        assertTrue(platformScript.contains("(\"$token\")"))
        assertFalse(platformScript.contains("syncToken"))
        assertFalse(platformScript.contains("window._tk"))
        assertFalse(platformScript.contains("window.__cinejoyBridgeToken"))
    }

    @Test
    fun sslErrorOnlyFailsForMainPageOrCineJoyOrigin() {
        assertTrue(CineJoyWebViewClient.shouldReportSslErrorAsFatal(null, "https://cinejoy.pk/"))
        assertTrue(CineJoyWebViewClient.shouldReportSslErrorAsFatal("https://cinejoy.pk/watch/1", "https://cinejoy.pk/watch/1"))
        assertTrue(CineJoyWebViewClient.shouldReportSslErrorAsFatal("https://www.cinejoy.pk/api", "https://cinejoy.pk/watch/1"))
        assertFalse(CineJoyWebViewClient.shouldReportSslErrorAsFatal("https://thirdparty.cdn.example/track.js", "https://cinejoy.pk/watch/1"))
    }

    @Test
    fun recoveryUrlConsumesOnceAndClearsOnReset() {
        val prefs = createInMemoryPrefs()
        CineJoyApplication.saveLastUrl(prefs, "https://cinejoy.pk/watch/99")
        assertEquals("https://cinejoy.pk/watch/99", CineJoyApplication.consumeRecoveryUrl(prefs))
        assertEquals(CineJoyApplication.HOME_URL, CineJoyApplication.consumeRecoveryUrl(prefs))

        CineJoyApplication.saveLastUrl(prefs, "https://cinejoy.pk/watch/100")
        CineJoyApplication.clearRecoveryUrl(prefs)
        assertEquals(CineJoyApplication.HOME_URL, CineJoyApplication.consumeRecoveryUrl(prefs))
    }

    @Test
    fun updaterBannerNotSuppressedWhenInstallPermissionMissing() {
        assertTrue(
            GitHubUpdater.shouldSuppressUpdateBanner(
                stagedVersion = "1.0.10",
                dismissedVersion = "1.0.10",
                applyOnNextOpen = true,
                canRequestPackageInstalls = true
            )
        )
        assertFalse(
            GitHubUpdater.shouldSuppressUpdateBanner(
                stagedVersion = "1.0.10",
                dismissedVersion = "1.0.10",
                applyOnNextOpen = true,
                canRequestPackageInstalls = false
            )
        )
        assertFalse(
            GitHubUpdater.shouldSuppressUpdateBanner(
                stagedVersion = "1.0.10",
                dismissedVersion = null,
                applyOnNextOpen = false,
                canRequestPackageInstalls = false
            )
        )
    }

    @Test
    fun coreScriptIncludesAutoUpdateSettingsAndCompactWatchBanner() {
        val script = SpatialNavigationEngine.buildCoreScript("t0k3n")
        assertTrue(script.contains("data-layout"))
        assertTrue(script.contains("\"compact\""))
        assertTrue(script.contains("cinejoy-app-updates"))
        assertTrue(script.contains("cinejoy-settings-tab-updates"))
        assertTrue(script.contains("cinejoy_auto_update"))
        assertTrue(script.contains("setAutoUpdateEnabled"))
        assertTrue(script.contains("__cinejoySyncNativeAutoUpdate"))
        assertTrue(script.contains("data-cj-nav-bound"))
        assertTrue(script.contains("is-active"))
        assertTrue(script.contains("location.pathname !== \"/settings\""))
        assertFalse(script.contains("location.pathname.indexOf(\"/settings\")"))
        assertTrue(script.contains("ev.key === \"cinejoy_auto_update\""))
        assertFalse(script.contains("location.pathname !== \"/\""))
        assertTrue(script.contains("data-cinejoy-update-styles"))
        assertTrue(script.contains("data-theme"))
        assertTrue(script.contains("data-flat-ui"))
        assertTrue(script.contains("data-pos"))
        assertTrue(script.contains("Update now?"))
        assertTrue(script.contains("Hide"))
        assertTrue(script.contains("cinejoy_update_video_popups"))
        assertTrue(script.contains("Show Popups in Video"))
        assertTrue(script.contains("checkForUpdatesNow"))
        assertTrue(script.contains("__cinejoyUpdateCheckResult"))
        assertTrue(script.contains("Show fixes") && script.contains("Hide fixes"))
        assertTrue(script.contains("syncApplyingButtonsLive"))
        assertTrue(script.contains("clickedTab.classList.add(\"is-active\")"))
        assertTrue(script.contains("20000"))
        assertTrue(script.contains("z-index:25"))
        assertTrue(script.contains("var(--theme-global-accentA"))
        assertTrue(script.contains("retryAfterSeconds"))
    }

    @Test
    fun testIsSamePathQueryOnlyUpdate() {
        assertTrue(
            CineJoyWebViewClient.isSamePathQueryOnlyUpdate(
                "https://cinejoy.pk/search?q=a",
                "https://cinejoy.pk/search?q=ab"
            )
        )
        assertTrue(
            CineJoyWebViewClient.isSamePathQueryOnlyUpdate(
                "https://cinejoy.pk/search",
                "https://cinejoy.pk/search?q=test#top"
            )
        )
        assertTrue(
            !CineJoyWebViewClient.isSamePathQueryOnlyUpdate(
                "https://cinejoy.pk/search?q=a",
                "https://cinejoy.pk/movie/123"
            )
        )
        assertTrue(
            !CineJoyWebViewClient.isSamePathQueryOnlyUpdate(
                "https://cinejoy.pk/watch/1",
                "https://auth.example.com/watch/1"
            )
        )
        assertTrue(!CineJoyWebViewClient.isSamePathQueryOnlyUpdate(null, "https://cinejoy.pk/search"))
    }

    @Test
    fun testResolveCachedUserAgentCachesByVersion() {
        val prefs = createInMemoryPrefs()
        var providerCalls = 0
        val first = MainActivity.resolveCachedUserAgent(
            prefs = prefs,
            webViewVersion = "130.0.1",
            isTvPlatform = false,
            defaultUaProvider = {
                providerCalls += 1
                "Mozilla/5.0 (Linux; Android 14) Chrome/130.0.1 Mobile Safari/537.36"
            }
        )
        assertTrue(first.contains("Mobile") && !first.contains("wv"))
        assertTrue(providerCalls == 1)

        val second = MainActivity.resolveCachedUserAgent(
            prefs = prefs,
            webViewVersion = "130.0.1",
            isTvPlatform = false,
            defaultUaProvider = {
                providerCalls += 1
                "SHOULD_NOT_BE_CALLED"
            }
        )
        assertTrue(second == first)
        assertTrue(providerCalls == 1)

        var scheduledTask: (() -> Unit)? = null
        val stale = MainActivity.resolveCachedUserAgent(
            prefs = prefs,
            webViewVersion = "131.0.2",
            isTvPlatform = false,
            defaultUaProvider = {
                providerCalls += 1
                "Mozilla/5.0 (Linux; Android 14) Chrome/131.0.2 Mobile Safari/537.36"
            },
            scheduleAsyncRefresh = { task -> scheduledTask = task }
        )
        assertTrue(stale == first)
        assertTrue(scheduledTask != null)
        scheduledTask?.invoke()
        val refreshed = MainActivity.resolveCachedUserAgent(
            prefs = prefs,
            webViewVersion = "131.0.2",
            isTvPlatform = false,
            defaultUaProvider = { "UNUSED" }
        )
        assertTrue(refreshed.contains("131.0.2"))
    }

    private fun createInMemoryPrefs(): SharedPreferences {
        val backing = mutableMapOf<String, Any?>()
        lateinit var editorProxy: SharedPreferences.Editor
        editorProxy = Proxy.newProxyInstance(
            SharedPreferences.Editor::class.java.classLoader,
            arrayOf(SharedPreferences.Editor::class.java)
        ) { _, method, args ->
            when (method.name) {
                "putString" -> {
                    val k = args?.get(0) as? String
                    val v = args?.get(1) as? String
                    if (k != null) {
                        if (v == null) backing.remove(k) else backing[k] = v
                    }
                    editorProxy
                }
                "remove" -> {
                    val k = args?.get(0) as? String
                    if (k != null) backing.remove(k)
                    editorProxy
                }
                "clear" -> {
                    backing.clear()
                    editorProxy
                }
                "commit" -> true
                "apply" -> Unit
                else -> editorProxy
            }
        } as SharedPreferences.Editor

        return Proxy.newProxyInstance(
            SharedPreferences::class.java.classLoader,
            arrayOf(SharedPreferences::class.java)
        ) { _, method, args ->
            when (method.name) {
                "getString" -> backing[args?.get(0) as? String] as? String ?: args?.get(1) as? String
                "edit" -> editorProxy
                "contains" -> backing.containsKey(args?.get(0) as? String)
                else -> null
            }
        } as SharedPreferences
    }
}
