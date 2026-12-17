package pk.cinejoy.tv

import org.junit.Assert.assertTrue
import org.junit.Test

class FireTvPlaybackScriptTest {

    private val script = PlatformWebEngine.buildScript("deadbeef".repeat(8))

    @Test
    fun endOfPlaybackButtonIsKeptReachable() {
        assertTrue(PlatformWebEngine.IS_TV_ENGINE)
        assertTrue(script.contains("function isNearPlaybackEnd(vid)"))
        assertTrue(script.contains("function findEndOfPlaybackCta()"))
        assertTrue(script.contains("function revealEndOfPlaybackCta(vid)"))
        assertTrue(script.contains("NEAR_END_RATIO = 0.85"))
        assertTrue(script.contains("vid.addEventListener(\"timeupdate\""))
        assertTrue(script.contains("vid.removeEventListener(\"timeupdate\""))
        assertTrue(script.contains("activeEndOfPlaybackCta()"))
    }

    @Test
    fun controlsDoNotAutoHideOverTheEndButton() {
        val hide = script.substringAfter("function hidePlayerControls(", "")
        assertTrue(hide.isNotEmpty())
        assertTrue(hide.substringBefore("function ").contains("findEndOfPlaybackCta()"))
    }

    @Test
    fun scriptHasNoKotlinTemplateLeftovers() {
        assertTrue(!script.contains("\${"))
    }
}
