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
    fun heldSeekKeyIsThrottled() {
        assertTrue(script.contains("SEEK_REPEAT_MIN_GAP_MS = 300"))
        assertTrue(script.contains("if (!shouldDispatchDirectionalSeek(!!isRepeat, Date.now())) {"))
        assertTrue(script.contains("function seekVideo(deltaSeconds, isRepeat)"))
    }

    @Test
    fun settingsCloseButtonIsInTheRemoteScan() {
        assertTrue(script.contains("map = appendOutsideCloseEntry(map, activeOverlay, vw, vh);"))
        assertTrue(script.contains("isInOverlayScope(activeOverlay, state.currentElement)"))
        val dismiss = script.substringAfter("function dismissActiveOverlay()", "")
        assertTrue(dismiss.substringBefore("function ").contains("findOverlayCloseButton(overlay)"))
    }

    @Test
    fun backLeavesALayerThatIgnoresEscape() {
        val dismiss = script.substringAfter("function dismissActiveOverlay()", "").substringBefore("\n    function ")
        assertTrue(dismiss.contains("if (escapeWasIgnoredBy(overlay, Date.now())) {"))
        assertTrue(dismiss.contains("rememberEscapeSent(overlay"))
    }

    @Test
    fun searchFocusSurvivesTheSiteReplacingTheBox() {
        assertTrue(script.contains("if (restoreReplacedInput(activeOverlay)) {"))
        assertTrue(script.contains("reportInputFocused(true, true);"))
        assertTrue(script.contains("payload.restoreIme = true;"))
    }

    @Test
    fun remoteScrollingIsInstant() {
        assertTrue(script.contains("behavior: \"instant\""))
        assertTrue(!script.contains("behavior: \"smooth\""))
    }

    @Test
    fun scriptHasNoKotlinTemplateLeftovers() {
        assertTrue(!script.contains("\${"))
    }
}
