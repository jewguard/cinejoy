package pk.cinejoy.tv

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class PlaybackRetryPolicyTest {
    @Test
    fun networkDropsGetLongerRetriesBeforePlaybackGivesUp() {
        val waits = (0 until 20).map { PlaybackRetryPolicy.delayMs(true, it) }.takeWhile { it >= 0 }
        assertEquals(listOf(1_000L, 2_000L, 4_000L, 8_000L, 8_000L, 8_000L, 8_000L, 8_000L), waits)
        assertTrue(waits.sum() >= 45_000L)
        assertEquals(-1L, PlaybackRetryPolicy.delayMs(true, 8))
    }

    @Test
    fun otherErrorsStillGiveUpQuickly() {
        assertEquals(500L, PlaybackRetryPolicy.delayMs(false, 0))
        assertEquals(1_000L, PlaybackRetryPolicy.delayMs(false, 1))
        assertEquals(-1L, PlaybackRetryPolicy.delayMs(false, 2))
        assertEquals(-1L, PlaybackRetryPolicy.delayMs(true, -1))
    }

    @Test
    fun aPausedVideoStaysPausedWhenARetryReloadsIt() {
        assertFalse(PlaybackRetryPolicy.playWhenReadyForRetry(false, true))
        assertTrue(PlaybackRetryPolicy.playWhenReadyForRetry(true, false))
        assertTrue(PlaybackRetryPolicy.playWhenReadyForRetry(null, true))
        assertFalse(PlaybackRetryPolicy.playWhenReadyForRetry(null, false))
        val source = listOf("src/main/java", "app/src/main/java")
            .map { File(it, "pk/cinejoy/tv/CineJoyExoPlayerController.kt") }
            .first { it.isFile }
            .readText()
        val start = source.indexOf("override fun onPlayerError(")
        val end = source.indexOf("fun isVisible()", start)
        assertTrue(start in 0 until end)
        val lines = source.substring(start, end).lines().map { it.trim() }
        val reloads = lines.indices.filter { lines[it].startsWith("prepareAndPlay(") }
        assertEquals(2, reloads.size)
        for (i in reloads) {
            assertTrue(lines[i - 1].startsWith("resumePlayWhenReady = PlaybackRetryPolicy.playWhenReadyForRetry(exoPlayer?.playWhenReady,"))
        }
    }
}
