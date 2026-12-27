package pk.cinejoy.tv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StartupAndBackTest {

    private val token = "deadbeef".repeat(8)

    @Test
    fun compactorRemovesOnlyLayout() {
        val raw = "(function() {\n    // note\n\n    var a = \"  keep  \";   \n    return a;\n})();\n"
        assertEquals("(function() {\nvar a = \"  keep  \";\nreturn a;\n})();\n", InjectedScriptCompactor.compact(raw))
        assertTrue(InjectedScriptCompactor.isSafeToCompact(raw))
        assertFalse(InjectedScriptCompactor.isSafeToCompact("var s = `a\n  b`;"))
        assertFalse(InjectedScriptCompactor.isSafeToCompact("var s = \"a\\\n  b\";"))
    }

    @Test
    fun injectedScriptsAreCompactAndSafe() {
        val scripts = listOf(
            SpatialNavigationEngine.buildCoreScript(token),
            PlatformWebEngine.buildScript(token),
            PlatformWebEngine.buildEarlyTvDocumentStartScript()
        ).filter { it.isNotEmpty() }
        for (script in scripts) {
            assertTrue(InjectedScriptCompactor.isSafeToCompact(script))
            assertFalse(script.lineSequence().any { it.startsWith(" ") || it.startsWith("//") })
        }
        assertTrue(SpatialNavigationEngine.buildCoreScript(token).length < 100_000)
        assertTrue(SpatialNavigationEngine.buildCoreScript(token).contains("Installed app version. \u00a9 2026 CineJoy, GPL v3."))
        val platformBudget = if (PlatformWebEngine.IS_TV_ENGINE) 108_000 else 21_000
        assertTrue(PlatformWebEngine.buildScript(token).length < platformBudget)
    }

    @Test
    fun secondInjectionOnlyRefreshesPlatformScript() {
        val probe = SpatialNavigationEngine.buildPlatformRefreshProbeScript()
        assertTrue(probe.contains(SpatialNavigationEngine.platformSyncSlot))
        assertTrue(probe.contains("return true;"))
        assertTrue(probe.contains("return false;"))
        assertTrue(probe.length < 300)
    }

    @Test
    fun backGoesPastRepeatedErrorEntries() {
        val home = "https://cinejoy.pk/"
        val show = "https://cinejoy.pk/tv/1"
        val bad = "https://cinejoy.pk/tv/1/s9"
        assertEquals(-1, SpatialNavigationEngine.backStepsPastCurrent(listOf(home, show, bad), 2))
        assertEquals(-3, SpatialNavigationEngine.backStepsPastCurrent(listOf(home, show, bad, bad, bad), 4))
        assertEquals(0, SpatialNavigationEngine.backStepsPastCurrent(listOf(bad, bad), 1))
        assertEquals(0, SpatialNavigationEngine.backStepsPastCurrent(listOf(bad), 0))
        assertEquals(-2, SpatialNavigationEngine.backStepsPastCurrent(listOf(home, null, bad), 2))
        assertEquals(0, SpatialNavigationEngine.backStepsPastCurrent(emptyList(), 0))
    }

    @Test
    fun onlyTheFrontPageCountsAsHome() {
        for (url in listOf("https://cinejoy.pk", "https://cinejoy.pk/", "https://www.cinejoy.pk/", "https://cinejoy.pk/?a=1#top")) {
            assertTrue(url, MainActivity.isHomeUrl(url))
        }
        for (url in listOf(null, "", "about:blank", "https://cinejoy.pk/movies", "https://cinejoy.pk/watch/movie/1")) {
            assertFalse(url.orEmpty(), MainActivity.isHomeUrl(url))
        }
    }

    @Test
    fun savedFilesKeepAPlainName() {
        assertEquals("my lists.json", MainActivity.safeFileName("my lists.json"))
        assertEquals("_a_b_c.json", MainActivity.safeFileName("../a:b/c.json"))
        assertEquals("cinejoy", MainActivity.safeFileName(" . "))
        assertEquals("cinejoy", MainActivity.safeFileName(null))
        assertEquals(80, MainActivity.safeFileName("x".repeat(300)).length)
    }

    @Test
    fun everyBackAnswerMapsToOneAction() {
        assertEquals("error-page", SpatialNavigationEngine.backResultAction("\"error-page\""))
        assertEquals("dismissed", SpatialNavigationEngine.backResultAction("\"dismissed\""))
        assertEquals("blur-ime", SpatialNavigationEngine.backResultAction("\"blur-ime\""))
        assertEquals("navigate", SpatialNavigationEngine.backResultAction("\"none\""))
        assertEquals("navigate", SpatialNavigationEngine.backResultAction("null"))
        assertEquals("navigate", SpatialNavigationEngine.backResultAction(null))
        assertTrue(SpatialNavigationEngine.BACK_RESPONSE_TIMEOUT_MS in 500L..1500L)
    }

    @Test
    fun backScriptChecksErrorPageBeforeOverlays() {
        val script = SpatialNavigationEngine.buildBackKeyScript()
        assertTrue(script.indexOf("__cinejoyIsErrorPage") < script.indexOf(PlatformWebEngine.dismissOverlayExpression()))
        assertTrue(script.contains("\"error-page\""))
    }

    @Test
    fun coreScriptHandlesSiteErrorPage() {
        val script = SpatialNavigationEngine.buildCoreScript(token)
        assertTrue(script.contains("__cinejoyIsErrorPage"))
        assertTrue(script.contains("navigateBackFromErrorPage"))
        assertTrue(script.contains("ERROR_RETRY_MIN_GAP_MS = 1500"))
        assertFalse(script.contains("cinejoy_blank_reload_at"))
    }

    @Test
    fun errorPageAfterMainFrameErrorIsNotReportedAsReady() {
        val state = CineJoyWebViewClient.MainFrameLoadState()
        state.onStarted()
        assertTrue("a normal load is ready", state.shouldReportReady())
        state.onStarted()
        state.onError()
        assertFalse("WebView's own error page must not hide the retry screen", state.shouldReportReady())
        state.onStarted()
        assertTrue("the retry load is ready again", state.shouldReportReady())
    }

    @Test
    fun splashStaysUntilThePageOrAnErrorShows() {
        assertTrue(MainActivity.shouldKeepSplash(pageCommitted = false, errorVisible = false))
        assertFalse(MainActivity.shouldKeepSplash(pageCommitted = true, errorVisible = false))
        assertFalse(MainActivity.shouldKeepSplash(pageCommitted = false, errorVisible = true))
    }

    @Test
    fun networkReturnRetriesOnlyFromTheErrorScreen() {
        assertTrue(MainActivity.shouldRetryOnNetworkReturn(errorVisible = true, needsWebViewRecreation = false))
        assertFalse(MainActivity.shouldRetryOnNetworkReturn(errorVisible = false, needsWebViewRecreation = false))
        assertFalse(MainActivity.shouldRetryOnNetworkReturn(errorVisible = true, needsWebViewRecreation = true))
    }

    @Test
    fun pictureInPictureStartsFromTheVideoArea() {
        assertEquals(listOf(0, 0, 1920, 1080), MainActivity.centeredVideoBounds(1920, 1080)?.toList())
        assertEquals(listOf(280, 0, 2200, 1080), MainActivity.centeredVideoBounds(2480, 1080)?.toList())
        assertEquals(listOf(0, 896, 1080, 1503), MainActivity.centeredVideoBounds(1080, 2400)?.toList())
        assertEquals(null, MainActivity.centeredVideoBounds(0, 1080))
        assertEquals(listOf(0, 140, 1920, 940), MainActivity.centeredVideoBounds(1920, 1080, 1920, 800)?.toList())
        assertEquals(listOf(240, 0, 1680, 1080), MainActivity.centeredVideoBounds(1920, 1080, 4, 3)?.toList())
    }

    @Test
    fun scriptsAreBuiltOnceAndReused() {
        SpatialNavigationEngine.prewarmScripts()
        assertTrue(SpatialNavigationEngine.buildDocumentStartCoreScript() === SpatialNavigationEngine.buildDocumentStartCoreScript())
        assertTrue(PlatformWebEngine.buildDocumentStartScript() === PlatformWebEngine.buildDocumentStartScript())
    }
}
