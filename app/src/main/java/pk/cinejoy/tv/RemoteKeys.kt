package pk.cinejoy.tv

import android.view.KeyEvent

object RemoteKeys {
    fun repeats(keyCode: Int): Boolean {
        return when (keyCode) {
            KeyEvent.KEYCODE_DPAD_UP,
            KeyEvent.KEYCODE_DPAD_DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT,
            KeyEvent.KEYCODE_DPAD_RIGHT,
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD,
            KeyEvent.KEYCODE_MEDIA_REWIND -> true
            else -> false
        }
    }

    fun belongsToOutsidePage(keyCode: Int, url: String?): Boolean {
        if (url == null || !url.startsWith("https://") || AdBlockerFilter.isCineJoyHttpsUrl(url)) {
            return false
        }
        return when (keyCode) {
            KeyEvent.KEYCODE_DPAD_UP,
            KeyEvent.KEYCODE_DPAD_DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT,
            KeyEvent.KEYCODE_DPAD_RIGHT,
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER -> true
            else -> false
        }
    }

    fun acts(keyCode: Int, repeatCount: Int): Boolean {
        return repeatCount == 0 || repeats(keyCode)
    }
}
