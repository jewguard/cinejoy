package pk.cinejoy.tv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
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

        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("about:blank", isMainFrame = true))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("https://cinejoy.pk/", isMainFrame = true))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("https://challenges.cloudflare.com/cdn-cgi/challenge", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("http://cinejoy.pk/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("http://server2.wing.st/api/auth/login", isMainFrame = true))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("https://cdn.example/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("http://cdn.example/frame", isMainFrame = false))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("about:srcdoc", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("about:srcdoc", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://user@cinejoy.pk/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isCineJoyHttpsUrl("https://user@cinejoy.pk/"))

        assertTrue(AdBlockerFilter.isAllowedMediaUrl("https://cdn.example.net/video/index.m3u8"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("http://cdn.example.net/video/index.m3u8"))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("file:///etc/passwd"))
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
    fun updaterRunsEveryFortyFiveMinutes() {
        assertEquals(2700, GitHubUpdater.UPDATE_CHECK_INTERVAL_SECONDS)
        assertEquals(2_700_000L, GitHubUpdater.UPDATE_CHECK_INTERVAL_MS)
        assertEquals(1_500L, GitHubUpdater.UPDATE_INITIAL_CHECK_DELAY_MS)
    }

    @Test
    fun updaterDownloadHostSha256AndBoundedStreamChecks() {
        assertTrue(GitHubUpdater.isAllowedDownloadUrl("https://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))
        assertTrue(GitHubUpdater.isAllowedDownloadUrl("https://objects.githubusercontent.com/github-production-release-asset/123"))
        assertTrue(GitHubUpdater.isAllowedDownloadUrl("https://release-assets.githubusercontent.com/asset/456"))
        assertFalse(GitHubUpdater.isAllowedDownloadUrl("http://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))
        assertFalse(GitHubUpdater.isAllowedDownloadUrl("https://evil.example.com/cinejoy-android.apk"))
        assertFalse(GitHubUpdater.isAllowedDownloadUrl("https://evil@github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-android.apk"))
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
        assertTrue(script.contains("__cinejoyCoreSyncToken"))
        assertTrue(script.contains("Object.defineProperty"))
        assertTrue(script.contains("https://subs2.wing.st"))
        assertTrue(script.contains("https://subs2.wing.st/sub/"))
        assertTrue(script.contains("preferStorage"))
        assertFalse(script.contains("window._tk"))
        assertFalse(script.contains("window.__cinejoyBridgeToken"))

        val syncScript = SpatialNavigationEngine.buildCoreTokenSyncScript(token)
        assertTrue(syncScript.contains("window!==window.top"))
        assertTrue(syncScript.contains("location.protocol!==\"https:\""))
        assertTrue(syncScript.contains("cinejoy\\.pk"))
        assertTrue(syncScript.contains("(\"$token\")"))
        assertTrue(syncScript.contains("__cinejoyCoreSyncToken"))
        assertFalse(syncScript.contains("window._tk"))
        assertFalse(syncScript.contains("window.__cinejoyBridgeToken"))

        val platformScript = PlatformWebEngine.buildScript(token)
        assertTrue(platformScript.contains("window !== window.top"))
        assertTrue(platformScript.contains("location.protocol !== \"https:\""))
        assertTrue(platformScript.contains("cinejoy\\.pk"))
        assertTrue(platformScript.contains("syncToken"))
        assertTrue(platformScript.contains("Object.defineProperty"))
        assertTrue(platformScript.contains("__cinejoyBindVideoFit(null)"))
        assertTrue(platformScript.contains("(\"$token\")"))
        assertFalse(platformScript.contains("window._tk"))
        assertFalse(platformScript.contains("window.__cinejoyBridgeToken"))
    }
}
