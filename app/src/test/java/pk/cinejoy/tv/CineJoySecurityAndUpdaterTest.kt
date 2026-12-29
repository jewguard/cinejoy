package pk.cinejoy.tv

import android.content.Context
import android.content.ContextWrapper
import android.content.SharedPreferences
import okhttp3.Dns
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.lang.reflect.Proxy
import java.net.InetAddress
import java.net.UnknownHostException
import java.nio.file.Files
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.util.Base64

class CineJoySecurityAndUpdaterTest {

    @Test
    fun signInPagesAndTrailersOpenAndNothingElseDoes() {
        for (page in listOf("https://trakt.tv/oauth/authorize?client_id=1", "https://app.trakt.tv/auth", "https://simkl.com/oauth/authorize?client_id=1")) {
            assertTrue(page, AdBlockerFilter.isAllowedNavigationUrl(page, isMainFrame = true))
            assertFalse(page, AdBlockerFilter.isAllowedNavigationUrl(page, isMainFrame = false))
        }
        for (frame in listOf("https://www.youtube.com/embed/abc?autoplay=1", "https://www.youtube-nocookie.com/embed/abc")) {
            assertTrue(frame, AdBlockerFilter.isAllowedNavigationUrl(frame, isMainFrame = false))
            assertFalse(frame, AdBlockerFilter.isAllowedNavigationUrl(frame, isMainFrame = true))
        }
        for (other in listOf("https://nottrakt.tv/", "https://trakt.tv.example.com/", "https://youtube.com.example.com/embed/abc", "http://trakt.tv/", "https://trakt.tv:8443/")) {
            assertFalse(other, AdBlockerFilter.isAllowedNavigationUrl(other, isMainFrame = true))
            assertFalse(other, AdBlockerFilter.isAllowedNavigationUrl(other, isMainFrame = false))
        }
    }

    @Test
    fun onlyYouTubeVideoLinksOpenOutsideTheApp() {
        val video = "https://www.youtube.com/watch?v=GQo3PsPyMSU"
        for (link in listOf(video, "https://youtube.com/watch?v=GQo3PsPyMSU", "https://m.youtube.com/watch?t=5&v=GQo3PsPyMSU&list=PL1#top")) {
            assertEquals(link, video, AdBlockerFilter.youTubeVideoPage(link))
            assertFalse(link, AdBlockerFilter.isAllowedNavigationUrl(link, isMainFrame = true))
        }
        for (link in listOf(
            null, "", "http://www.youtube.com/watch?v=GQo3PsPyMSU", "https://youtube.com.example.com/watch?v=GQo3PsPyMSU",
            "https://a@www.youtube.com/watch?v=GQo3PsPyMSU", "https://www.youtube.com:8443/watch?v=GQo3PsPyMSU",
            "https://www.youtube.com/redirect?v=GQo3PsPyMSU", "https://www.youtube.com/watch?v=short", "https://www.youtube.com/watch",
            "https://www.youtube.com/watch?v=GQo3PsPyMS%22", "intent://www.youtube.com/watch?v=GQo3PsPyMSU"
        )) {
            assertNull(link.toString(), AdBlockerFilter.youTubeVideoPage(link))
        }
    }

    @Test
    fun onlyTheContactMailLinkOpensTheMailApp() {
        assertTrue(AdBlockerFilter.isContactMail("mailto:contact@cinejoy.pk"))
        assertTrue(AdBlockerFilter.isContactMail("MAILTO:contact@cinejoy.pk"))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("mailto:contact@cinejoy.pk", isMainFrame = true))
        for (link in listOf(null, "", "mailto:contact@cinejoy.pk?bcc=a@example.com", "mailto:a@example.com", "https://cinejoy.pk/", "intent://cinejoy.pk", "file:///sdcard/a.apk")) {
            assertFalse(link.toString(), AdBlockerFilter.isContactMail(link))
        }
    }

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

        assertFalse(AdBlockerFilter.isAllowedServiceHost("a.wing.st"))
        assertFalse(AdBlockerFilter.isAllowedServiceHost("sub.a.wing.st"))
        assertFalse(AdBlockerFilter.isAllowedServiceHost(""))
        assertTrue(AdBlockerFilter.isBlockedUrl("https://a.wing.st/script.js"))
        assertTrue(AdBlockerFilter.isBlockedUrl("https://doubleclick.net/pixel"))
        assertTrue(AdBlockerFilter.isBlockedUrl("https://googlesyndication.com/pagead/js"))
        assertTrue(AdBlockerFilter.isBlockedUrl("https://popads.net/js/p.js"))
        assertTrue(AdBlockerFilter.isBlockedUrl("https://cdn.example.com/popunder/loader.js"))
        assertFalse(AdBlockerFilter.isBlockedUrl("https://api2.wing.st/health"))
        assertFalse(AdBlockerFilter.isBlockedUrl("https://subs2.wing.st/sub/1.vtt"))
        assertFalse(AdBlockerFilter.isBlockedUrl("https://lightspeed.st/hls/x.m3u8"))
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
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://a.wing.st/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://cdn.example/", isMainFrame = true))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://cdn.example/", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedNavigationUrl("https://challenges.cloudflare.com:8443/turnstile", isMainFrame = false))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("https://challenges.cloudflare.com/turnstile", isMainFrame = false))
        assertTrue(AdBlockerFilter.isAllowedNavigationUrl("https://check.ddos-guard.net/challenge", isMainFrame = false))
        assertFalse(AdBlockerFilter.isAllowedMediaUrl("https://cdn.example.net:8443/video/index.m3u8"))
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

        assertTrue(
            GitHubUpdater.isAllowedDownloadUrlForSource(
                "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-android.apk",
                UpdateSource.GITEA
            )
        )
        assertTrue(
            GitHubUpdater.isAllowedDownloadUrlForSource(
                "https://git.jewguard.dev/attachments/42",
                UpdateSource.GITEA
            )
        )
        assertFalse(
            GitHubUpdater.isAllowedDownloadUrlForSource(
                "https://github.com/jewguard/cinejoy/releases/download/v1.0.8/cinejoy-android.apk",
                UpdateSource.GITEA
            )
        )
        assertFalse(
            GitHubUpdater.isAllowedDownloadUrlForSource(
                "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-android.apk",
                UpdateSource.GITHUB
            )
        )

        val validPin = BuildConfig.EXPECTED_SIGNER_SHA256
        val otherPin = "f".repeat(64)
        assertTrue(
            GitHubUpdater.verifySignerDigests(
                installedDigests = listOf(validPin),
                archiveDigests = listOf(validPin),
                installedHasMultipleSigners = false,
                archiveHasMultipleSigners = false,
                expectedReleaseSha256 = validPin,
                enforcePinnedSigner = true,
                archiveSubjectDns = listOf("CN=CineJoy"),
                rejectDebugSigner = true
            )
        )
        assertFalse(
            GitHubUpdater.verifySignerDigests(
                installedDigests = listOf(otherPin),
                archiveDigests = listOf(otherPin),
                installedHasMultipleSigners = false,
                archiveHasMultipleSigners = false,
                expectedReleaseSha256 = validPin,
                enforcePinnedSigner = true,
                archiveSubjectDns = listOf("CN=CineJoy"),
                rejectDebugSigner = true
            )
        )
        assertFalse(
            GitHubUpdater.verifySignerDigests(
                installedDigests = listOf(validPin),
                archiveDigests = listOf(otherPin),
                installedHasMultipleSigners = false,
                archiveHasMultipleSigners = false,
                expectedReleaseSha256 = validPin,
                enforcePinnedSigner = true,
                archiveSubjectDns = listOf("CN=CineJoy"),
                rejectDebugSigner = true
            )
        )
        assertFalse(
            GitHubUpdater.verifySignerDigests(
                installedDigests = listOf(validPin),
                archiveDigests = listOf(validPin),
                installedHasMultipleSigners = false,
                archiveHasMultipleSigners = true,
                expectedReleaseSha256 = validPin,
                enforcePinnedSigner = true,
                archiveSubjectDns = listOf("CN=CineJoy"),
                rejectDebugSigner = true
            )
        )
        assertFalse(
            GitHubUpdater.verifySignerDigests(
                installedDigests = listOf(validPin),
                archiveDigests = listOf(validPin),
                installedHasMultipleSigners = false,
                archiveHasMultipleSigners = false,
                expectedReleaseSha256 = validPin,
                enforcePinnedSigner = true,
                archiveSubjectDns = listOf("CN=Android Debug,O=Android,C=US"),
                rejectDebugSigner = true
            )
        )
        assertTrue(GitHubUpdater.isStrictlyNewerArchiveVersion(20L, 10L, "1.0.8", "1.0.7"))
        assertFalse(GitHubUpdater.isStrictlyNewerArchiveVersion(10L, 10L, "1.0.8", "1.0.7"))
        assertFalse(GitHubUpdater.isStrictlyNewerArchiveVersion(20L, 10L, "1.0.7", "1.0.7"))
        assertFalse(GitHubUpdater.isStrictlyNewerArchiveVersion(20L, 10L, "1.0.6", "1.0.7"))
        assertTrue(GitHubUpdater.isExpectedArchiveVersion("1.0.88", "1.0.88"))
        for (wrong in listOf("1.0.87", "1.0.89", "1.0.8", "", null, "1.0.88.1", "1.0.88-debug")) {
            assertFalse("$wrong", GitHubUpdater.isExpectedArchiveVersion(wrong, "1.0.88"))
        }
        assertFalse(GitHubUpdater.isExpectedArchiveVersion(null, null))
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

        val plain = GitHubUpdater.parseShortChangelog("Fixed\n- Faster loading\n- Fixed Back button\n\nSupport is on the Website.\n")
        assertEquals(listOf("Faster loading", "Fixed Back button"), plain.fixed)
        assertEquals(0, plain.added.size)
        val notHeading = GitHubUpdater.parseShortChangelog("Fixed Back button\n- Not an item\n")
        assertEquals(0, notHeading.fixed.size)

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

        assertTrue(manager.isRecentUserGesture(1000L, nowMs = 2000L))
        assertFalse(manager.isRecentUserGesture(0L, nowMs = 2000L))
        assertFalse(manager.isRecentUserGesture(1000L, nowMs = 4000L))

        val blockedBytesList = listOf(
            byteArrayOf(127, 0, 0, 1),
            byteArrayOf(10, 0, 0, 1),
            byteArrayOf(100, 64, 0, 1),
            byteArrayOf(169.toByte(), 254.toByte(), 169.toByte(), 254.toByte()),
            byteArrayOf(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1),
            byteArrayOf(0xfe.toByte(), 0x80.toByte(), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1),
            byteArrayOf(0xfc.toByte(), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1)
        )
        for (ipBytes in blockedBytesList) {
            assertTrue(AdBlockerFilter.isDisallowedIpBytes(ipBytes))
            val addr = InetAddress.getByAddress("rebind.example", ipBytes)
            assertFalse(AdBlockerFilter.isAllowedResolvedAddresses(listOf(addr)))
            val validatingDns = CineJoyExoPlayerController.createValidatingDns(object : Dns {
                override fun lookup(hostname: String): List<InetAddress> = listOf(addr)
            })
            var threwUnknownHost = false
            try {
                validatingDns.lookup("rebind.example")
            } catch (_: UnknownHostException) {
                threwUnknownHost = true
            }
            assertTrue(threwUnknownHost)
        }
        val publicAddr = InetAddress.getByAddress("cdn.example", byteArrayOf(1, 1, 1, 1))
        assertFalse(AdBlockerFilter.isDisallowedIpBytes(publicAddr.address))
        assertTrue(AdBlockerFilter.isAllowedResolvedAddresses(listOf(publicAddr)))
        val allowedResolved = CineJoyExoPlayerController.createValidatingDns(object : Dns {
            override fun lookup(hostname: String): List<InetAddress> = listOf(publicAddr)
        }).lookup("cdn.example")
        assertEquals(1, allowedResolved.size)

        val hardenedClient = CineJoyExoPlayerController.buildMediaOkHttpClient("https://cdn.example.net/v.m3u8")
        assertFalse(hardenedClient.followRedirects)
        assertFalse(hardenedClient.followSslRedirects)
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
        assertTrue(script.contains("if (vid.seeking) {"))
        assertTrue(script.contains("!nudged && !vid.seeking"))
        assertTrue(script.contains("window.__cinejoyClampResumeTime"))
        assertTrue(script.contains("__cinejoyClampResumeTime(info.time, vid.duration)"))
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
        assertTrue(script.contains("isTrustedUserGesture"))
        assertTrue(script.contains("__cinejoyResetApplyState"))
        assertTrue(script.contains("__cinejoySyncUpdateState"))
        assertTrue(script.contains("msg.token = _tk"))
        assertTrue(script.contains("Mirror (git.jewguard.dev)"))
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
        assertTrue(script.contains("Switch to Beta"))
        assertTrue(script.contains("openBetaSite"))
        assertTrue(script.contains("data-cj-switch-beta-btn"))
        assertEquals("https://beta.jewguard.dev", MainActivity.BETA_SITE_URL)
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
        assertTrue(script.contains("}, 60000);"))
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

    @Test
    fun updaterGiteaMirrorFallbackAndFailClosedVerification() {
        val tempRoot = Files.createTempDirectory("cinejoy-upd-mirror-test").toFile()
        val prefs = createInMemoryPrefs()
        val mockCtx = object : ContextWrapper(null) {
            override fun getApplicationContext(): Context = this
            override fun getFilesDir(): File = tempRoot
            override fun getPackageName(): String = "pk.cinejoy.tv"
            override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = prefs
        }
        try {
            val apkBytes = "mock-signed-apk-payload".toByteArray()
            val apkSha = MessageDigest.getInstance("SHA-256")
                .digest(apkBytes)
                .joinToString("") { b -> "%02x".format(b) }
            val mirrorApkUrl = "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-firestick.apk"
            val mirrorSumsUrl = "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/SHA256SUMS.txt"
            val mirrorSigUrl = "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/SHA256SUMS.txt.sig"
            val validMirrorJson = """{"tag_name":"v1.0.8","draft":false,"prerelease":false,"body":"### Fixed\n- Mirror APK","assets":[{"name":"cinejoy-firestick.apk","browser_download_url":"$mirrorApkUrl"},{"name":"SHA256SUMS.txt","browser_download_url":"$mirrorSumsUrl"},{"name":"SHA256SUMS.txt.sig","browser_download_url":"$mirrorSigUrl"}]}""".toByteArray()
            val unsignedMirrorJson = """{"tag_name":"v1.0.8","draft":false,"prerelease":false,"body":"","assets":[{"name":"cinejoy-firestick.apk","browser_download_url":"$mirrorApkUrl"},{"name":"SHA256SUMS.txt","browser_download_url":"$mirrorSumsUrl"}]}""".toByteArray()
            val validSumsBytes = "$apkSha  cinejoy-firestick.apk\n".toByteArray()
            val keys = testKeyPair()
            val testPublicKey = Base64.getEncoder().encodeToString(keys.public.encoded)
            val validSigBytes = signSums(validSumsBytes, keys.private)

            val triggerCodes = listOf(404, 410, 451, 403, -1, 503, 200)
            for (trigger in triggerCodes) {
                val testDir = File(tempRoot, "case-$trigger").apply { mkdirs() }
                val subCtx = object : ContextWrapper(null) {
                    override fun getApplicationContext(): Context = this
                    override fun getFilesDir(): File = testDir
                    override fun getPackageName(): String = "pk.cinejoy.tv"
                    override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = createInMemoryPrefs()
                }
                val updater = GitHubUpdater(subCtx, "1.0.7", "cinejoy-firestick.apk")
                updater.clockMsProvider = { 1_700_000_000_000L }
                updater.apkSignatureVerifierOverride = { _, _ -> true }
                updater.sumsPublicKey = testPublicKey
                var ghMetaCalls = 0
                var giteaEtagHeader: String? = "unexpected"
                updater.httpFetchExecutor = { url, hdrs ->
                    when (url) {
                        GitHubUpdater.LATEST_RELEASE_URL -> {
                            ghMetaCalls += 1
                            when (trigger) {
                                -1 -> null
                                200 -> HttpFetchResponse(200, emptyMap(), "{}".toByteArray())
                                else -> HttpFetchResponse(trigger, emptyMap(), ByteArray(0))
                            }
                        }
                        GitHubUpdater.LATEST_GITEA_RELEASE_URL -> {
                            giteaEtagHeader = hdrs["If-None-Match"]
                            HttpFetchResponse(200, mapOf("ETag" to "\"gitea-etag\""), validMirrorJson)
                        }
                        mirrorSumsUrl -> HttpFetchResponse(200, emptyMap(), validSumsBytes)
                        mirrorSigUrl -> HttpFetchResponse(200, emptyMap(), validSigBytes)
                        mirrorApkUrl -> HttpFetchResponse(200, emptyMap(), apkBytes)
                        else -> null
                    }
                }
                val result = updater.checkForUpdateBlocking(manual = true)
                assertEquals(UpdateCheckStatus.AVAILABLE, result.status)
                assertEquals(UpdateSource.GITEA, result.source)
                assertEquals("1.0.8", result.staged?.version)
                assertEquals(UpdateSource.GITEA, result.staged?.source)
                assertNull(giteaEtagHeader)
                if (trigger == -1 || trigger >= 500) {
                    assertEquals(2, ghMetaCalls)
                }
                updater.shutdown()
            }

            val offlineUpdater = GitHubUpdater(mockCtx, "1.0.7", "cinejoy-firestick.apk")
            offlineUpdater.httpFetchExecutor = { _, _ -> null }
            val offlineResult = offlineUpdater.checkForUpdateBlocking(manual = true)
            assertEquals(UpdateCheckStatus.OFFLINE, offlineResult.status)
            assertEquals(UpdateSource.OFFLINE, offlineResult.source)
            offlineUpdater.shutdown()

            val badShaDir = File(tempRoot, "case-bad-sha").apply { mkdirs() }
            val badShaCtx = object : ContextWrapper(null) {
                override fun getApplicationContext(): Context = this
                override fun getFilesDir(): File = badShaDir
                override fun getPackageName(): String = "pk.cinejoy.tv"
                override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = createInMemoryPrefs()
            }
            val badSums = ("0".repeat(64) + "  cinejoy-firestick.apk\n").toByteArray()
            val otherKeys = testKeyPair()
            val signedCases = listOf(
                "bad-sha" to Triple(validMirrorJson, badSums, signSums(badSums, keys.private)),
                "tampered" to Triple(validMirrorJson, badSums, validSigBytes),
                "wrong-key" to Triple(validMirrorJson, validSumsBytes, signSums(validSumsBytes, otherKeys.private)),
                "unsigned" to Triple(unsignedMirrorJson, validSumsBytes, validSigBytes),
                "garbage-sig" to Triple(validMirrorJson, validSumsBytes, "bm90IGEgc2lnbmF0dXJl".toByteArray())
            )
            for ((name, case) in signedCases) {
                val caseDir = File(tempRoot, "case-$name").apply { mkdirs() }
                val caseCtx = object : ContextWrapper(null) {
                    override fun getApplicationContext(): Context = this
                    override fun getFilesDir(): File = caseDir
                    override fun getPackageName(): String = "pk.cinejoy.tv"
                    override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = createInMemoryPrefs()
                }
                val caseUpdater = GitHubUpdater(caseCtx, "1.0.7", "cinejoy-firestick.apk")
                caseUpdater.apkSignatureVerifierOverride = { _, _ -> true }
                caseUpdater.sumsPublicKey = testPublicKey
                var apkFetched = false
                caseUpdater.httpFetchExecutor = { url, _ ->
                    when (url) {
                        GitHubUpdater.LATEST_RELEASE_URL -> HttpFetchResponse(404)
                        GitHubUpdater.LATEST_GITEA_RELEASE_URL -> HttpFetchResponse(200, emptyMap(), case.first)
                        mirrorSumsUrl -> HttpFetchResponse(200, emptyMap(), case.second)
                        mirrorSigUrl -> HttpFetchResponse(200, emptyMap(), case.third)
                        mirrorApkUrl -> {
                            apkFetched = true
                            HttpFetchResponse(200, emptyMap(), apkBytes)
                        }
                        else -> null
                    }
                }
                val caseResult = caseUpdater.checkForUpdateBlocking(manual = true)
                assertEquals(name, UpdateCheckStatus.ERROR, caseResult.status)
                assertNull(name, caseResult.staged)
                if (name != "bad-sha") {
                    assertFalse(name, apkFetched)
                    assertEquals(name, "Update verification failed.", caseResult.message)
                }
                caseUpdater.shutdown()
            }

            val pinnedDir = File(tempRoot, "case-pinned-key").apply { mkdirs() }
            val pinnedCtx = object : ContextWrapper(null) {
                override fun getApplicationContext(): Context = this
                override fun getFilesDir(): File = pinnedDir
                override fun getPackageName(): String = "pk.cinejoy.tv"
                override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = createInMemoryPrefs()
            }
            val pinnedUpdater = GitHubUpdater(pinnedCtx, "1.0.7", "cinejoy-firestick.apk")
            assertEquals(StableSumsSignature.PUBLIC_KEY, pinnedUpdater.sumsPublicKey)
            pinnedUpdater.apkSignatureVerifierOverride = { _, _ -> true }
            pinnedUpdater.httpFetchExecutor = { url, _ ->
                when (url) {
                    GitHubUpdater.LATEST_RELEASE_URL -> HttpFetchResponse(404)
                    GitHubUpdater.LATEST_GITEA_RELEASE_URL -> HttpFetchResponse(200, emptyMap(), validMirrorJson)
                    mirrorSumsUrl -> HttpFetchResponse(200, emptyMap(), validSumsBytes)
                    mirrorSigUrl -> HttpFetchResponse(200, emptyMap(), validSigBytes)
                    mirrorApkUrl -> HttpFetchResponse(200, emptyMap(), apkBytes)
                    else -> null
                }
            }
            val pinnedResult = pinnedUpdater.checkForUpdateBlocking(manual = true)
            assertEquals(UpdateCheckStatus.ERROR, pinnedResult.status)
            pinnedUpdater.shutdown()

            val downDir = File(tempRoot, "case-downgrade").apply { mkdirs() }
            val downCtx = object : ContextWrapper(null) {
                override fun getApplicationContext(): Context = this
                override fun getFilesDir(): File = downDir
                override fun getPackageName(): String = "pk.cinejoy.tv"
                override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = createInMemoryPrefs()
            }
            val downUpdater = GitHubUpdater(downCtx, "1.0.7", "cinejoy-firestick.apk")
            downUpdater.httpFetchExecutor = { url, _ ->
                when (url) {
                    GitHubUpdater.LATEST_RELEASE_URL -> HttpFetchResponse(404)
                    GitHubUpdater.LATEST_GITEA_RELEASE_URL -> HttpFetchResponse(
                        200,
                        emptyMap(),
                        """{"tag_name":"v1.0.5","draft":false,"prerelease":false,"body":"","assets":[]}""".toByteArray()
                    )
                    else -> null
                }
            }
            val downResult = downUpdater.checkForUpdateBlocking(manual = true)
            assertEquals(UpdateCheckStatus.UP_TO_DATE, downResult.status)
            assertNull(downResult.staged)
            downUpdater.shutdown()
        } finally {
            tempRoot.deleteRecursively()
        }
    }

    private class UpdaterFeed(
        private val root: File,
        private val prefs: SharedPreferences,
        private val key: java.security.KeyPair,
        private val sign: (ByteArray, java.security.PrivateKey) -> ByteArray
    ) {
        var github: ByteArray? = null
        var gitea: ByteArray? = null
        val fetchedFiles = mutableListOf<String>()
        var broken: (String) -> Boolean = { false }
        var githubEtag: String? = null
        val sentToGithub = mutableListOf<String?>()
        val sentToMirror = mutableListOf<String?>()
        private val apk = "mock-signed-apk-payload".toByteArray()
        private val sums = (
            MessageDigest.getInstance("SHA-256").digest(apk).joinToString("") { "%02x".format(it) } +
                "  cinejoy-firestick.apk\n"
            ).toByteArray()

        fun release(tag: String, onGithub: Boolean = false, signed: Boolean = true): ByteArray {
            val host = if (onGithub) "https://github.com/jewguard/cinejoy" else "https://git.jewguard.dev/admin/cinejoy"
            val names = listOf("cinejoy-firestick.apk", "SHA256SUMS.txt") + if (signed) listOf("SHA256SUMS.txt.sig") else emptyList()
            val assets = names.joinToString(",") {
                """{"name":"$it","browser_download_url":"$host/releases/download/$tag/$it"}"""
            }
            return """{"tag_name":"$tag","draft":false,"prerelease":false,"body":"Fixed\n- Faster loading","assets":[$assets]}""".toByteArray()
        }

        fun updater(current: String, insideVersion: () -> String): GitHubUpdater {
            val context = object : ContextWrapper(null) {
                override fun getApplicationContext(): Context = this
                override fun getFilesDir(): File = root
                override fun getPackageName(): String = "pk.cinejoy.tv"
                override fun getSharedPreferences(name: String?, mode: Int): SharedPreferences = prefs
            }
            return GitHubUpdater(context, current, "cinejoy-firestick.apk").apply {
                apkSignatureVerifierOverride = { _, expected ->
                    GitHubUpdater.isExpectedArchiveVersion(insideVersion(), expected)
                }
                sumsPublicKey = Base64.getEncoder().encodeToString(key.public.encoded)
                httpFetchExecutor = { url, headers ->
                    val sent = headers["If-None-Match"]
                    if (url == GitHubUpdater.LATEST_RELEASE_URL) sentToGithub.add(sent)
                    if (url == GitHubUpdater.LATEST_GITEA_RELEASE_URL) sentToMirror.add(sent)
                    if (broken(url)) {
                        throw java.io.IOException("cut off")
                    }
                    when {
                        url == GitHubUpdater.LATEST_RELEASE_URL && sent != null && sent == githubEtag -> HttpFetchResponse(304)
                        url == GitHubUpdater.LATEST_RELEASE_URL -> {
                            val tag = githubEtag?.let { mapOf("ETag" to it) } ?: emptyMap()
                            github?.let { HttpFetchResponse(200, tag, it) } ?: HttpFetchResponse(404)
                        }
                        url == GitHubUpdater.LATEST_GITEA_RELEASE_URL ->
                            gitea?.let { HttpFetchResponse(200, emptyMap(), it) } ?: HttpFetchResponse(404)
                        url.endsWith("/SHA256SUMS.txt") -> HttpFetchResponse(200, emptyMap(), sums)
                        url.endsWith("/SHA256SUMS.txt.sig") -> HttpFetchResponse(200, emptyMap(), sign(sums, key.private))
                        url.endsWith("/cinejoy-firestick.apk") -> {
                            fetchedFiles.add(url)
                            HttpFetchResponse(200, emptyMap(), apk)
                        }
                        else -> null
                    }
                }
            }
        }
    }

    private fun withUpdaterFeed(block: (UpdaterFeed) -> Unit) {
        val root = Files.createTempDirectory("cinejoy-upd-feed-test").toFile()
        try {
            block(UpdaterFeed(root, createInMemoryPrefs(), testKeyPair(), ::signSums))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun updaterRefusesAnOldSignedBuildUnderANewVersion() = withUpdaterFeed { feed ->
        feed.gitea = feed.release("v1.0.9")
        val updater = feed.updater("1.0.7") { "1.0.8" }
        val result = updater.checkForUpdateBlocking(manual = true)
        assertEquals(1, feed.fetchedFiles.size)
        assertEquals(UpdateCheckStatus.ERROR, result.status)
        assertEquals("Update verification failed.", result.message)
        assertNull(result.staged)
        updater.shutdown()
    }

    @Test
    fun updaterKeepsANewerStagedUpdateWhenASourceLags() {
        for (lagging in listOf("v1.0.7", "v1.0.6", "v1.0.5")) {
            for (restarted in listOf(false, true)) {
                for (manual in listOf(false, true)) {
                    withUpdaterFeed { feed ->
                        val name = "$lagging restarted=$restarted manual=$manual"
                        feed.gitea = feed.release("v1.0.8")
                        val first = feed.updater("1.0.6") { "1.0.8" }
                        val staged = first.checkForUpdateBlocking(manual = false).staged
                        assertNotNull(name, staged)
                        feed.gitea = feed.release(lagging)
                        val second = if (restarted) feed.updater("1.0.6") { "1.0.8" } else first
                        val result = second.checkForUpdateBlocking(manual = manual)
                        assertEquals(name, UpdateCheckStatus.AVAILABLE, result.status)
                        assertEquals(name, "1.0.8", result.staged?.version)
                        assertEquals(name, "1.0.8", result.latestVersion)
                        assertTrue(name, File(staged!!.apkPath).isFile)
                        assertEquals(name, 1, feed.fetchedFiles.size)
                        first.shutdown()
                        second.shutdown()
                    }
                }
            }
        }
    }

    @Test
    fun updaterDropsADamagedStagedUpdateWhenASourceLags() = withUpdaterFeed { feed ->
        feed.gitea = feed.release("v1.0.8")
        val updater = feed.updater("1.0.6") { "1.0.8" }
        val staged = updater.checkForUpdateBlocking(manual = false).staged!!
        File(staged.apkPath).writeText("changed")
        feed.gitea = feed.release("v1.0.6")
        val result = updater.checkForUpdateBlocking(manual = true)
        assertEquals(UpdateCheckStatus.UP_TO_DATE, result.status)
        assertNull(result.staged)
        assertFalse(File(staged.apkPath).exists())
        updater.shutdown()
    }

    @Test
    fun updaterDropsAStagedUpdateThatGithubWithdrew() = withUpdaterFeed { feed ->
        feed.github = feed.release("v1.0.8", onGithub = true)
        val updater = feed.updater("1.0.6") { "1.0.8" }
        val staged = updater.checkForUpdateBlocking(manual = false).staged!!
        feed.github = feed.release("v1.0.6", onGithub = true)
        assertEquals(UpdateCheckStatus.UP_TO_DATE, updater.checkForUpdateBlocking(manual = false).status)
        assertFalse(File(staged.apkPath).exists())
        feed.github = null
        feed.gitea = feed.release("v1.0.6")
        val restarted = feed.updater("1.0.6") { "1.0.8" }
        for (later in listOf(updater, restarted)) {
            val result = later.checkForUpdateBlocking(manual = true)
            assertEquals(UpdateCheckStatus.UP_TO_DATE, result.status)
            assertNull(result.staged)
        }
        updater.shutdown()
        restarted.shutdown()
    }

    @Test
    fun updaterAsksTheMirrorWhenAGithubFileCannotBeFetched() {
        for (file in listOf("SHA256SUMS.txt", "SHA256SUMS.txt.sig", "cinejoy-firestick.apk")) {
            withUpdaterFeed { feed ->
                feed.github = feed.release("v1.0.8", onGithub = true)
                feed.gitea = feed.release("v1.0.8")
                feed.broken = { it.startsWith("https://github.com/") && it.endsWith("/$file") }
                val updater = feed.updater("1.0.6") { "1.0.8" }
                val result = updater.checkForUpdateBlocking(manual = false)
                assertEquals(file, UpdateCheckStatus.AVAILABLE, result.status)
                assertEquals(file, UpdateSource.GITEA, result.source)
                assertTrue(file, File(result.staged!!.apkPath).isFile)
                feed.broken = { true }
                assertEquals(file, UpdateCheckStatus.OFFLINE, updater.checkForUpdateBlocking(manual = true).status)
                updater.shutdown()
            }
        }
    }

    @Test
    fun updaterRemembersWhatGithubShowed() = withUpdaterFeed { feed ->
        feed.github = feed.release("v1.0.7", onGithub = true)
        feed.gitea = feed.release("v1.0.7")
        feed.githubEtag = "seen-1.0.7"
        val first = feed.updater("1.0.7") { "1.0.8" }
        assertEquals(UpdateCheckStatus.UP_TO_DATE, first.checkForUpdateBlocking(manual = false).status)
        assertEquals(UpdateCheckStatus.UP_TO_DATE, first.checkForUpdateBlocking(manual = false).status)
        assertEquals(UpdateCheckStatus.UP_TO_DATE, first.checkForUpdateBlocking(manual = true).status)
        assertEquals(listOf(null, "seen-1.0.7", null), feed.sentToGithub)
        feed.sentToGithub.clear()
        val restarted = feed.updater("1.0.7") { "1.0.8" }
        restarted.checkForUpdateBlocking(manual = false)
        feed.updater("1.0.6") { "1.0.7" }.checkForUpdateBlocking(manual = false)
        assertEquals(listOf("seen-1.0.7", null), feed.sentToGithub)
        feed.sentToGithub.clear()
        feed.github = feed.release("v1.0.8", onGithub = true)
        feed.githubEtag = "seen-1.0.8"
        assertEquals(UpdateCheckStatus.AVAILABLE, restarted.checkForUpdateBlocking(manual = false).status)
        val again = restarted.checkForUpdateBlocking(manual = false)
        assertEquals(UpdateCheckStatus.AVAILABLE, again.status)
        assertEquals("1.0.8", again.latestVersion)
        assertEquals(listOf("seen-1.0.7", "seen-1.0.8"), feed.sentToGithub)
        feed.broken = { it == GitHubUpdater.LATEST_RELEASE_URL }
        assertEquals(UpdateCheckStatus.AVAILABLE, restarted.checkForUpdateBlocking(manual = false).status)
        assertEquals(listOf<String?>(null), feed.sentToMirror)
        first.shutdown()
        restarted.shutdown()
    }

    @Test
    fun updaterTellsTheScreenWhenAReadyUpdateIsWithdrawn() = withUpdaterFeed { feed ->
        feed.github = feed.release("v1.0.8", onGithub = true)
        val updater = feed.updater("1.0.6") { "1.0.8" }
        assertFalse(updater.nothingIsReady(updater.checkForUpdateBlocking(manual = false)))
        feed.github = null
        feed.gitea = feed.release("v1.0.6")
        assertFalse(updater.nothingIsReady(updater.checkForUpdateBlocking(manual = false)))
        assertFalse(updater.nothingIsReady(UpdateCheckResult(UpdateCheckStatus.UP_TO_DATE, null, "Auto update disabled.")))
        feed.gitea = null
        assertFalse(updater.nothingIsReady(updater.checkForUpdateBlocking(manual = true)))
        feed.github = feed.release("v1.0.6", onGithub = true)
        assertTrue(updater.nothingIsReady(updater.checkForUpdateBlocking(manual = false)))
        updater.shutdown()
    }

    @Test
    fun updaterNeverSaysUpToDateAfterAnUnsignedGithubRelease() = withUpdaterFeed { feed ->
        feed.github = feed.release("v1.0.8", onGithub = true, signed = false)
        feed.gitea = feed.release("v1.0.7")
        val updater = feed.updater("1.0.7") { "1.0.8" }
        val hidden = updater.checkForUpdateBlocking(manual = true)
        assertEquals(UpdateCheckStatus.ERROR, hidden.status)
        assertEquals("Update verification failed.", hidden.message)
        assertEquals(UpdateSource.GITHUB, hidden.source)
        feed.gitea = feed.release("v1.0.8")
        val recovered = updater.checkForUpdateBlocking(manual = true)
        assertEquals(UpdateCheckStatus.AVAILABLE, recovered.status)
        assertEquals(UpdateSource.GITEA, recovered.source)
        updater.shutdown()
    }

    @Test
    fun networkLibraryBlocksWithdrawnCertificates() {
        assertEquals("4.12.1", okhttp3.OkHttp.VERSION)
        assertNotNull(Class.forName("okhttp3.internal.tls.CertificateBlocklist"))
    }

    @Test
    fun stableSumsSignatureRefusesDamagedSignatures() {
        val keys = testKeyPair()
        val pub = Base64.getEncoder().encodeToString(keys.public.encoded)
        val sums = "a".repeat(64) + "  cinejoy-firestick.apk\n"
        val good = Base64.getDecoder().decode(String(signSums(sums.toByteArray(), keys.private)).trim())
        val encode = { bytes: ByteArray -> Base64.getEncoder().encodeToString(bytes) }
        assertTrue(StableSumsSignature.verify(sums, encode(good), pub))
        for (i in good.indices) {
            val flipped = good.copyOf()
            flipped[i] = (flipped[i].toInt() xor 1).toByte()
            assertFalse("byte $i", StableSumsSignature.verify(sums, encode(flipped), pub))
        }
        assertFalse(StableSumsSignature.verify(sums, encode(good + byteArrayOf(0)), pub))
        assertFalse(StableSumsSignature.verify(sums, encode(good.copyOf(good.size - 1)), pub))
        assertFalse(StableSumsSignature.verify(sums, encode(good + good), pub))
        assertFalse(StableSumsSignature.verify(sums, "MAYCAQACAQA=", pub))
        assertFalse(StableSumsSignature.verify(sums + "\n", encode(good), pub))
    }

    private fun testKeyPair() = KeyPairGenerator.getInstance("EC").apply {
        initialize(ECGenParameterSpec("secp256r1"))
    }.generateKeyPair()

    private fun signSums(sums: ByteArray, key: java.security.PrivateKey): ByteArray {
        val signer = Signature.getInstance("SHA256withECDSA")
        signer.initSign(key)
        signer.update(sums)
        return (Base64.getEncoder().encodeToString(signer.sign()) + "\n").toByteArray()
    }

    @Test
    fun stableSumsSignatureVerifiesFixedVectors() {
        val pub = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEquE+PyN7oZhSDE8WZ0xeLv/S1MmyrPOm++CuvdPskJNIn8S4LFFpNpktphA7uciMcWr2GvCE5xP4ggF0qaHQ5Q=="
        val sig = "MEYCIQD67wYJquvc8A9iDiFcBqciE9ojJI0B5GoW+ETOMJKv8gIhANmOKFWxK+hTOErtm6LEHTmUK7WlYMKC5p2fxBydQ38i"
        val names = listOf("cinejoy-firestick.apk", "cinejoy-android.apk", "cinejoy-ios.ipa", "cinejoy-macos-arm64.zip", "cinejoy-macos-arm64.dmg", "cinejoy-windows.exe")
        val sums = names.mapIndexed { i, n -> "abcdef"[i].toString().repeat(64) + "  " + n + "\n" }.joinToString("")
        assertTrue(StableSumsSignature.verify(sums, sig, pub))
        assertTrue(StableSumsSignature.verify(sums, sig + "\n", pub))
        assertFalse(StableSumsSignature.verify(sums.replace("aaaa", "aaab"), sig, pub))
        assertFalse(StableSumsSignature.verify(sums, sig, StableSumsSignature.PUBLIC_KEY))
        assertFalse(StableSumsSignature.verify(sums, "", pub))
        assertFalse(StableSumsSignature.verify(sums, "!!!!", pub))
        assertFalse(StableSumsSignature.verify(sums, sig, "MFkw"))
        assertEquals("MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0qnnxw5BjhhHWoI4cPifM263s4VB90dzl+vx8mPC84igyhXqxt6mdsMmOyrTMW9aJbl94kwhZo2PE2bHusyLRw==", StableSumsSignature.PUBLIC_KEY)
    }

    @Test
    fun adBlockerHandlesUnescapedUriCharsAndFailsClosed() {
        assertTrue(AdBlockerFilter.isBlockedUrl("https://a.wing.st/ad?q=[1]"))
        assertTrue(AdBlockerFilter.isBlockedUrl("https://doubleclick.net/track?a=hello world"))
        assertTrue(AdBlockerFilter.isBlockedUrl("https://doubleclick.net\\@cinejoy.pk/ad"))
        assertTrue(AdBlockerFilter.isBlockedUrl("https:///missing-host"))
        assertFalse(AdBlockerFilter.isBlockedUrl("https://cinejoy.pk/watch/123?q=hello world"))
    }

    @Test
    fun pictureInPictureGuardsRespectPlatformSdkAndPlaybackState() {
        assertFalse(MainActivity.shouldEnterPictureInPicture(true, 34, true, true, true))
        assertFalse(MainActivity.shouldEnterPictureInPicture(false, 25, true, true, true))
        assertTrue(MainActivity.shouldEnterPictureInPicture(false, 26, true, false, false))
        assertTrue(MainActivity.shouldEnterPictureInPicture(false, 34, false, true, true))
        assertFalse(MainActivity.shouldEnterPictureInPicture(false, 34, false, true, false))
        assertFalse(MainActivity.shouldEnterPictureInPicture(false, 34, false, false, true))
    }

    @Test
    fun pictureInPictureWindowTakesTheShapeOfTheVideo() {
        assertEquals(listOf(16, 9), MainActivity.pictureInPictureRatio(0, 0).toList())
        assertEquals(listOf(16, 9), MainActivity.pictureInPictureRatio(1920, 0).toList())
        assertEquals(listOf(1920, 1080), MainActivity.pictureInPictureRatio(1920, 1080).toList())
        assertEquals(listOf(640, 480), MainActivity.pictureInPictureRatio(640, 480).toList())
        assertEquals(listOf(235, 100), MainActivity.pictureInPictureRatio(1920, 800).toList())
        assertEquals(listOf(43, 100), MainActivity.pictureInPictureRatio(400, 1200).toList())
        for ((width, height) in listOf(1920 to 800, 2560 to 1080, 1080 to 1920, 300 to 900, 1 to 5000)) {
            val shape = MainActivity.pictureInPictureRatio(width, height)
            val ratio = shape[0].toDouble() / shape[1]
            assertTrue(ratio in 0.4185..2.39)
        }
    }

    @Test
    fun pictureInPicturePageScriptIsOnlyOnPhones() {
        val on = PlatformWebEngine.pictureInPictureScript(true)
        val off = PlatformWebEngine.pictureInPictureScript(false)
        if (PlatformWebEngine.IS_TV_ENGINE) {
            assertTrue(on.isEmpty())
            assertTrue(off.isEmpty())
        } else {
            assertTrue(on.contains("visibility:hidden"))
            assertTrue(on.contains("__cinejoySetPipActive(true)"))
            assertTrue(off.contains("__cinejoySetPipActive(false)"))
        }
    }

    @Test
    fun platformEngineConfiguresPictureInPicturePerFlavor() {
        val mainScript = PlatformWebEngine.buildDocumentStartScript()
        if (PlatformWebEngine.IS_TV_ENGINE) {
            val earlyTv = PlatformWebEngine.buildEarlyTvDocumentStartScript()
            assertTrue(PlatformWebEngine.buildEarlyMobileDocumentStartScript().isEmpty())
            assertTrue(earlyTv.contains("pictureInPictureEnabled"))
            assertTrue(earlyTv.contains("disablePictureInPicture"))
            assertTrue(earlyTv.contains("Picture in Picture"))
            assertTrue(mainScript.contains("Picture in Picture"))
        } else {
            val earlyMobile = PlatformWebEngine.buildEarlyMobileDocumentStartScript()
            assertTrue(PlatformWebEngine.buildEarlyTvDocumentStartScript().isEmpty())
            assertTrue(earlyMobile.contains("pictureInPictureEnabled"))
            assertTrue(earlyMobile.contains("__cinejoyRequestMobilePip"))
            assertTrue(mainScript.contains("width: 320, height: 180"))
            assertTrue(mainScript.contains("reportVideoState()"))
        }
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
