package pk.cinejoy.tv

import androidx.media3.common.PlaybackException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.net.UnknownHostException

class PlaybackRetryPolicyTest {
    @Test
    fun networkDropsGetLongerRetriesBeforePlaybackGivesUp() {
        val waits = (0 until 100).map { PlaybackRetryPolicy.delayMs(true, it) }.takeWhile { it >= 0 }
        assertEquals(listOf(1_000L, 2_000L, 4_000L, 8_000L, 8_000L), waits.take(5))
        assertTrue(waits.sum() >= 300_000L)
        assertEquals(-1L, PlaybackRetryPolicy.delayMs(true, PlaybackRetryPolicy.MAX_NETWORK_RETRIES))
    }

    @Test
    fun otherErrorsStillGiveUpQuickly() {
        assertEquals(500L, PlaybackRetryPolicy.delayMs(false, 0))
        assertEquals(1_000L, PlaybackRetryPolicy.delayMs(false, 1))
        assertEquals(-1L, PlaybackRetryPolicy.delayMs(false, 2))
        assertEquals(-1L, PlaybackRetryPolicy.delayMs(true, -1))
    }

    @Test
    fun aBusyServerIsRetriedAndARefusalIsNot() {
        for (status in listOf(408, 425, 429, 500, 502, 503, 504)) {
            assertTrue("$status", PlaybackRetryPolicy.isTemporaryHttpStatus(status))
        }
        for (status in listOf(0, 200, 400, 401, 403, 404, 410, 416)) {
            assertFalse("$status", PlaybackRetryPolicy.isTemporaryHttpStatus(status))
        }
    }

    @Test
    fun blockedAddressesAreNeverRetriedAsNetworkTrouble() {
        val code = PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED
        assertTrue(CineJoyExoPlayerController.isTemporaryFailure(code, IOException("reset")))
        assertTrue(CineJoyExoPlayerController.isTemporaryFailure(code, UnknownHostException("no wifi")))
        assertFalse(CineJoyExoPlayerController.isTemporaryFailure(code, IOException(BlockedMediaException("Blocked media URL"))))
        assertFalse(CineJoyExoPlayerController.isTemporaryFailure(code, BlockedMediaHostException("Blocked")))
        assertFalse(CineJoyExoPlayerController.isTemporaryFailure(PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS, IOException("no status")))
        assertFalse(CineJoyExoPlayerController.isTemporaryFailure(PlaybackException.ERROR_CODE_DECODING_FAILED, null))
    }

    @Test
    fun pauseWorksWhileTheVideoIsStillBufferingOrReconnecting() {
        assertTrue(PlaybackRetryPolicy.shouldPause(playWhenReady = true, ended = false))
        assertFalse(PlaybackRetryPolicy.shouldPause(playWhenReady = false, ended = false))
        assertFalse(PlaybackRetryPolicy.shouldPause(playWhenReady = true, ended = true))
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
