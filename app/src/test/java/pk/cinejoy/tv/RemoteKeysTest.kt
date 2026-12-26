package pk.cinejoy.tv

import android.view.KeyEvent
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RemoteKeysTest {

    private val oncePerPress = listOf(
        KeyEvent.KEYCODE_BACK,
        KeyEvent.KEYCODE_DPAD_CENTER,
        KeyEvent.KEYCODE_ENTER,
        KeyEvent.KEYCODE_NUMPAD_ENTER,
        KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
        KeyEvent.KEYCODE_MEDIA_PLAY,
        KeyEvent.KEYCODE_MEDIA_PAUSE,
        KeyEvent.KEYCODE_MENU,
        KeyEvent.KEYCODE_SEARCH
    )

    @Test
    fun arrowsAndOkBelongToThePageOnlyAwayFromTheSite() {
        val arrowsAndOk = listOf(KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_DPAD_CENTER, KeyEvent.KEYCODE_ENTER)
        for (key in arrowsAndOk) {
            assertTrue(RemoteKeys.belongsToOutsidePage(key, "https://trakt.tv/auth/signin"))
            for (url in listOf(null, "", "about:blank", "https://cinejoy.pk/", "https://www.cinejoy.pk/settings")) {
                assertFalse(url.toString(), RemoteKeys.belongsToOutsidePage(key, url))
            }
        }
        for (key in listOf(KeyEvent.KEYCODE_BACK, KeyEvent.KEYCODE_MENU, KeyEvent.KEYCODE_SEARCH, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE)) {
            assertFalse(RemoteKeys.belongsToOutsidePage(key, "https://trakt.tv/auth/signin"))
        }
    }

    @Test
    fun holdingAKeyActsOnceForButtonsThatToggleOrClose() {
        for (key in oncePerPress) {
            assertTrue(RemoteKeys.acts(key, 0))
            assertFalse(RemoteKeys.acts(key, 1))
            assertFalse(RemoteKeys.acts(key, 25))
        }
    }

    @Test
    fun holdingAnArrowOrSeekKeyKeepsMoving() {
        for (key in listOf(KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_DPAD_UP, KeyEvent.KEYCODE_DPAD_DOWN, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD, KeyEvent.KEYCODE_MEDIA_REWIND)) {
            assertTrue(RemoteKeys.acts(key, 0))
            assertTrue(RemoteKeys.acts(key, 12))
        }
    }

    @Test
    fun nativePlayerUsesTheSameRule() {
        val source = listOf("src/main/java/pk/cinejoy/tv/MainActivity.kt", "app/src/main/java/pk/cinejoy/tv/MainActivity.kt")
            .map { java.io.File(it) }.first { it.exists() }.readText()
        val call = source.indexOf("player.handleKeyEvent(keyCode)")
        assertTrue(call > 0)
        assertTrue(source.substring(call - 160, call).contains("RemoteKeys.acts(keyCode, event.repeatCount)"))
    }
}
