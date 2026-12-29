package pk.cinejoy.tv

import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.SharedPreferences
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.graphics.Rect
import android.graphics.drawable.Icon
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.util.Rational
import android.view.Display
import android.view.Gravity
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewStub
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.ValueCallback
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.annotation.RequiresApi
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.Lifecycle
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.math.min

@OptIn(UnstableApi::class)
class MainActivity : AppCompatActivity() {

    companion object {
        const val BETA_SITE_URL = "https://beta.jewguard.dev"
        private const val NATIVE_BRIDGE_NAME = "__cinejoyNative"
        private const val SPLASH_FALLBACK_TIMEOUT_MS = 3500L
        private const val SLOW_LOAD_LIMIT_MS = 20_000L
        private const val NETWORK_RETURN_DELAY_MS = 600L
        private const val MAX_WEBVIEW_CRASH_RECOVERIES = 3
        private const val CRASH_WINDOW_MS = 30_000L
        private const val BLANK_WATCHDOG_DELAY_MS = 12_000L
        private const val MAX_AUTO_RETRIES = 3
        private const val MANUAL_RETRY_MIN_GAP_MS = 1500L
        private const val ACTION_PIP_CONTROL = "pk.cinejoy.tv.ACTION_PIP_CONTROL"
        private const val EXTRA_PIP_COMMAND = "pip_command"
        private const val PIP_CMD_REWIND = "rewind"
        private const val PIP_CMD_TOGGLE_PLAY = "toggle_play"
        private const val PIP_CMD_FORWARD = "forward"
        private const val PIP_REQ_REWIND = 1001
        private const val PIP_REQ_TOGGLE_PLAY = 1002
        private const val PIP_REQ_FORWARD = 1003
        private const val PIP_SEEK_DELTA_MS = 10_000L
        private const val PIP_SEEK_DELTA_SECONDS = 10
        private const val PIP_OFF_WATCH_CLOSE_MS = 1200L

        fun shouldEnterPictureInPicture(
            isTvPlatform: Boolean,
            sdkInt: Int,
            isExoPlaying: Boolean,
            isOnWatchRoute: Boolean,
            isWebVideoPlaying: Boolean
        ): Boolean {
            if (isTvPlatform || sdkInt < Build.VERSION_CODES.O) {
                return false
            }
            return isExoPlaying || (isOnWatchRoute && isWebVideoPlaying)
        }

        fun isHomeUrl(url: String?): Boolean {
            val page = url.orEmpty().substringBefore('#').substringBefore('?').trimEnd('/')
            return page == CineJoyApplication.HOME_URL || page == "https://www.cinejoy.pk"
        }

        fun safeFileName(name: String?): String {
            return name.orEmpty().replace(Regex("[\\\\/:*?\"<>|\\p{Cntrl}]"), "_").trim(' ', '.').take(80).ifBlank { "cinejoy" }
        }

        fun shouldKeepSplash(pageCommitted: Boolean, errorVisible: Boolean): Boolean {
            return !pageCommitted && !errorVisible
        }

        fun shouldRetryOnNetworkReturn(errorVisible: Boolean, needsWebViewRecreation: Boolean): Boolean {
            return errorVisible && !needsWebViewRecreation
        }

        fun pictureInPictureRatio(videoWidth: Int, videoHeight: Int): IntArray {
            if (videoWidth <= 0 || videoHeight <= 0) {
                return intArrayOf(16, 9)
            }
            val ratio = videoWidth.toDouble() / videoHeight
            return when {
                ratio > 2.35 -> intArrayOf(235, 100)
                ratio < 0.43 -> intArrayOf(43, 100)
                else -> intArrayOf(videoWidth, videoHeight)
            }
        }

        fun centeredVideoBounds(width: Int, height: Int, ratioWidth: Int = 16, ratioHeight: Int = 9): IntArray? {
            if (width <= 0 || height <= 0) {
                return null
            }
            val fitHeight = (width.toLong() * ratioHeight / ratioWidth).toInt()
            if (fitHeight <= height) {
                val top = (height - fitHeight) / 2
                return intArrayOf(0, top, width, top + fitHeight)
            }
            val fitWidth = (height.toLong() * ratioWidth / ratioHeight).toInt()
            val left = (width - fitWidth) / 2
            return intArrayOf(left, 0, left + fitWidth, height)
        }
        private const val BLANK_PAGE_JS = "(function(){try{if(!document.body)return \"ready\";function isCj(el){return !!(el&&typeof el.id===\"string\"&&el.id.indexOf(\"cinejoy-\")===0);}function hasTxt(n){if(!n)return false;if(n.nodeType===3)return !!(n.nodeValue&&n.nodeValue.replace(/^\\s+|\\s+$/g,\"\"));if(n.nodeType!==1)return false;var tg=n.tagName?String(n.tagName).toUpperCase():\"\";if(tg===\"SCRIPT\"||tg===\"STYLE\"||tg===\"NOSCRIPT\"||tg===\"TEMPLATE\"||isCj(n))return false;var hc=false;try{hc=!!(n.querySelector&&n.querySelector('[id^=\"cinejoy-\"]'));}catch(e){hc=true;}if(!hc){var ot=typeof n.innerText===\"string\"?n.innerText.replace(/^\\s+|\\s+$/g,\"\"):\"\";return !!ot;}var ks=n.childNodes;for(var i=0;i<ks.length;i++){if(hasTxt(ks[i]))return true;}return false;}if(hasTxt(document.body))return \"ready\";var ms=document.querySelectorAll(\"video, iframe, canvas, img, svg\");for(var j=0;j<ms.length;j++){var c=ms[j],ic=false;while(c&&c!==document.documentElement){if(isCj(c)){ic=true;break;}c=c.parentElement;}if(!ic)return \"ready\";}return \"blank\";}catch(e){return \"ready\";}})()"

        fun deriveUserAgent(defaultUa: String, isTvPlatform: Boolean): String {
            var ua = defaultUa.replace("; wv", "")
            if (isTvPlatform) {
                ua = ua.replace(Regex("\\s+Mobile\\b"), "")
            }
            return ua.replace(Regex("\\s{2,}"), " ").trim()
        }

        fun resolveCachedUserAgent(
            prefs: SharedPreferences,
            webViewVersion: String,
            isTvPlatform: Boolean,
            defaultUaProvider: () -> String,
            scheduleAsyncRefresh: ((() -> Unit) -> Unit)? = null
        ): String {
            val uaKey = if (isTvPlatform) "derived_ua_tv" else "derived_ua_mobile"
            val verKey = "webview_ver"
            val cachedUa = try {
                prefs.getString(uaKey, null)
            } catch (_: Throwable) {
                null
            }
            val cachedVer = try {
                prefs.getString(verKey, null) ?: ""
            } catch (_: Throwable) {
                ""
            }
            if (!cachedUa.isNullOrBlank()) {
                val versionChanged = webViewVersion.isNotBlank() && cachedVer != webViewVersion
                if (versionChanged && scheduleAsyncRefresh != null) {
                    scheduleAsyncRefresh {
                        val freshUa = deriveUserAgent(defaultUaProvider(), isTvPlatform)
                        try {
                            prefs.edit()
                                .putString(uaKey, freshUa)
                                .putString(verKey, webViewVersion)
                                .apply()
                        } catch (_: Throwable) {
                        }
                    }
                }
                return cachedUa
            }
            val computed = deriveUserAgent(defaultUaProvider(), isTvPlatform)
            try {
                prefs.edit()
                    .putString(uaKey, computed)
                    .putString(verKey, webViewVersion)
                    .apply()
            } catch (_: Throwable) {
            }
            return computed
        }
    }

    private lateinit var rootContainer: FrameLayout
    private lateinit var cinejoyWebView: WebView
    private lateinit var nativePlayerStub: ViewStub
    private var nativePlayerView: PlayerView? = null
    private var nativeFitToggleButton: Button? = null
    private lateinit var errorOverlay: LinearLayout
    private lateinit var errorMessageText: TextView
    private lateinit var errorRetryStatusText: TextView
    private lateinit var errorRetryButton: Button
    private var exoPlayerController: CineJoyExoPlayerController? = null
    private var urlAfterPlayer: String? = null
    private var forgetHistoryAtHome = false
    private var fileToSave: ByteArray? = null
    private val fileSaver = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val bytes = fileToSave
        fileToSave = null
        val target = result.data?.data
        if (result.resultCode == RESULT_OK && target != null) {
            writeFile(target, bytes)
        }
    }
    private var fileChooserCallback: ValueCallback<Array<Uri>>? = null
    private val filePicker = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val data = result.data.takeIf { result.resultCode == RESULT_OK }
        val clip = data?.clipData
        val picked = if (clip != null) (0 until clip.itemCount).map { clip.getItemAt(it).uri } else listOf(data?.data)
        answerFileChooser(picked.filterNotNull().filter { it.scheme == "content" })
    }
    private lateinit var chromeClient: CineJoyWebChromeClient
    private lateinit var updater: GitHubUpdater
    private lateinit var derivedUserAgent: String
    private var pendingVideoFitMode: String? = null
    private var pendingPauseRunnable: Runnable? = null
    private var supportsModernWebViewBridge = false

    private var splashOverlayView: FrameLayout? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var isWebViewDestroyed = false
    private var isWebViewPaused = false
    private var isWatchSurfaceActive = false
    private var isMainFrameCommitted = false
    private var isSystemSplashReleased = false
    private var splashNoticeView: TextView? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var isInitialContentReady = false
    private var isForegroundPausedForBackground = false
    private var isWebVideoPlaying = false
    private var webVideoWidth = 0
    private var webVideoHeight = 0
    private var isWebPipApplied = false
    private var isWebInputFocused = false
    private var isSoftKeyboardRequested = false
    private var hoverStep = 0
    private var lastMouseHoverPulseMs = 0L
    private var failedNavAttempts = 0
    private var lastManualRetryMs = 0L
    private var lastFailedUrl: String = CineJoyApplication.HOME_URL
    private var errorRetryRunnable: Runnable? = null
    private var crashRecoveryCount = 0
    private var crashWindowStartMs = 0L
    private var blankWatchdogRunnable: Runnable? = null
    private var blankWatchdogGeneration = 0L
    private var blankReloadAttemptedUrl: String? = null
    private var pendingUpdateBannerJson: String? = null
    private var updateReachedPage = false
    private var updatePeriodicRunnable: Runnable? = null
    private var updaterScheduled = false
    private var needsWebViewRecreation = false
    private val bridgeTokenManager = BridgeTokenManager()
    private var lastNativeUserInputMs = 0L
    private var activeConfirmDialog: AlertDialog? = null
    private val cookieFlushExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "CineJoyCookieFlush").apply {
            isDaemon = true
        }
    }
    private val splashFallbackRunnable = Runnable { onSplashFallback() }
    private val slowLoadRunnable = Runnable { onSlowInitialLoad() }
    private val networkReturnRunnable = Runnable { retryAfterNetworkReturn() }
    private val closePipRunnable = Runnable { closePictureInPictureWithoutVideo() }

    private fun runIfTrustedOrigin(token: String?, action: () -> Unit) {
        runOnUiThread {
            if (isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
                return@runOnUiThread
            }
            val currentUrl = cinejoyWebView.url
            if (bridgeTokenManager.validateCall(token, currentUrl, isMainFrame = true)) {
                action()
            }
        }
    }

    private fun hasRecentNativeUserGesture(): Boolean {
        return bridgeTokenManager.isRecentUserGesture(lastNativeUserInputMs)
    }

    private fun resetWebApplyState() {
        if (isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        cinejoyWebView.evaluateJavascript(
            "if (window.__cinejoyResetApplyState) { window.__cinejoyResetApplyState(); }",
            null
        )
    }

    private fun showNativeConfirmationDialog(
        title: String,
        message: String,
        positiveLabel: String,
        onConfirm: () -> Unit,
        onCancel: () -> Unit
    ) {
        if (isFinishing || isDestroyed || activeConfirmDialog?.isShowing == true) {
            onCancel()
            return
        }
        isWebInputFocused = false
        var confirmed = false
        val dialog = AlertDialog.Builder(this)
            .setTitle(title)
            .setMessage(message)
            .setCancelable(true)
            .setPositiveButton(positiveLabel) { d, _ ->
                confirmed = true
                activeConfirmDialog = null
                d.dismiss()
                onConfirm()
            }
            .setNegativeButton("Cancel") { d, _ ->
                d.cancel()
            }
            .create()
        dialog.setOnCancelListener {
            if (activeConfirmDialog === dialog) {
                activeConfirmDialog = null
            }
        }
        dialog.setOnDismissListener {
            if (activeConfirmDialog === dialog) {
                activeConfirmDialog = null
            }
            if (!confirmed) {
                onCancel()
            }
        }
        dialog.setOnShowListener {
            val posBtn = dialog.getButton(AlertDialog.BUTTON_POSITIVE)
            val negBtn = dialog.getButton(AlertDialog.BUTTON_NEGATIVE)
            posBtn?.isFocusable = true
            posBtn?.isFocusableInTouchMode = true
            negBtn?.isFocusable = true
            negBtn?.isFocusableInTouchMode = true
            negBtn?.requestFocus()
        }
        activeConfirmDialog = dialog
        dialog.show()
    }

    private fun handleBridgeAction(type: String, obj: JSONObject?) {
        when (type) {
            "releaseVideoOverlay" -> updateWebVideoPlaying(false)
            "setWatchSurfaceTransparent" -> setWatchSurfaceActive(obj?.optBoolean("transparent", false) ?: false)
            "setWebVideoPlaying" -> updateWebVideoPlaying(
                obj?.optBoolean("playing", false) ?: false,
                obj?.optInt("width", 0) ?: 0,
                obj?.optInt("height", 0) ?: 0
            )
            "enterPictureInPicture" -> {
                if (!BuildConfig.IS_TV_PLATFORM && hasRecentNativeUserGesture()) {
                    tryEnterPictureInPicture()
                }
            }
            "setInputFocused" -> {
                isWebInputFocused = obj?.optBoolean("focused", false) ?: false
                if (isWebInputFocused && obj?.optBoolean("restoreIme", false) == true &&
                    isSoftKeyboardRequested && BuildConfig.IS_TV_PLATFORM &&
                    !isWebViewDestroyed && ::cinejoyWebView.isInitialized
                ) {
                    showSoftKeyboard(cinejoyWebView)
                }
            }
            "setVideoFitMode" -> {
                val mode = obj?.optString("mode", "") ?: ""
                pendingVideoFitMode = mode
                exoPlayerController?.applyFitMode(mode)
            }
            "onWebContentRendered" -> handleWebContentRendered()
            "navigateBackFromErrorPage" -> {
                if (hasRecentNativeUserGesture()) {
                    navigateBackPastErrorPage()
                }
            }
            "saveFile" -> {
                if (hasRecentNativeUserGesture()) {
                    saveFile(obj?.optString("name", ""), obj?.optString("mime", ""), obj?.optString("data", ""))
                }
            }
            "applyUpdateNow" -> {
                if (!hasRecentNativeUserGesture()) {
                    resetWebApplyState()
                    return
                }
                showNativeConfirmationDialog(
                    title = "Install Update",
                    message = "Restart CineJoy to install the available update?",
                    positiveLabel = "Restart & Install",
                    onConfirm = {
                        if (!isFinishing && !isDestroyed && ::updater.isInitialized) {
                            updater.applyUpdateNowAsync()
                        }
                    },
                    onCancel = { resetWebApplyState() }
                )
            }
            "dismissUpdateBanner" -> {
                pendingUpdateBannerJson = null
                if (::updater.isInitialized && updater.isAutoUpdateEnabled()) {
                    updater.deferUpdateOnClose()
                }
            }
            "setAutoUpdateEnabled" -> {
                val enabled = obj?.optBoolean("enabled", true) ?: true
                if (!hasRecentNativeUserGesture()) {
                    syncNativeAutoUpdateStateToWeb()
                    return
                }
                val title = if (enabled) "Enable Auto-Update?" else "Disable Auto-Update?"
                val message = if (enabled) {
                    "Allow CineJoy to check for and install app updates automatically?"
                } else {
                    "Turn off automatic app update checks and downloads?"
                }
                showNativeConfirmationDialog(
                    title = title,
                    message = message,
                    positiveLabel = if (enabled) "Enable" else "Disable",
                    onConfirm = { handleSetAutoUpdateEnabled(enabled) },
                    onCancel = { syncNativeAutoUpdateStateToWeb() }
                )
            }
            "checkForUpdatesNow" -> handleCheckForUpdatesNow()
            "openBetaSite" -> {
                if (!hasRecentNativeUserGesture()) {
                    return
                }
                openBetaSite()
            }
            "openNativePlayer" -> {
                val url = obj?.optString("url", "")
                if (url.isNullOrBlank() || !AdBlockerFilter.isAllowedMediaUrl(url) || !hasRecentNativeUserGesture()) {
                    return
                }
                val hdrs = obj?.optString("headersJson", "")
                val startPos = obj?.optLong("startPositionMs", 0L) ?: 0L
                val hostLabel = try {
                    android.net.Uri.parse(url).host?.takeIf { it.isNotBlank() } ?: "media stream"
                } catch (_: Throwable) {
                    "media stream"
                }
                showNativeConfirmationDialog(
                    title = "Open Native Player?",
                    message = "Switch to the native player for $hostLabel?",
                    positiveLabel = "Open Player",
                    onConfirm = { handleOpenNativePlayer(url, hdrs, startPos) },
                    onCancel = {}
                )
            }
            "pulseMouseHover" -> handlePulseMouseHover()
        }
    }

    private fun handleWebBridgeJson(raw: String) {
        runOnUiThread {
            if (isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
                return@runOnUiThread
            }
            val currentUrl = cinejoyWebView.url
            val obj = try {
                JSONObject(raw)
            } catch (_: Throwable) {
                return@runOnUiThread
            }
            val providedToken = if (obj.has("token")) obj.optString("token", "") else null
            if (!bridgeTokenManager.validateCall(providedToken, currentUrl, isMainFrame = true)) {
                return@runOnUiThread
            }
            val type = obj.optString("type", "")
            if (type.isNotBlank()) {
                handleBridgeAction(type, obj)
            }
        }
    }

    private fun handleWebContentRendered() {
        cancelBlankWatchdog()
        blankReloadAttemptedUrl = null
        if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
            dismissSplashAfterRender(cinejoyWebView)
        } else {
            markInitialContentReady()
        }
        syncNativeAutoUpdateStateToWeb()
        pushUpdateBannerIfReady()
    }

    private fun handleSetAutoUpdateEnabled(enabled: Boolean) {
        if (::updater.isInitialized) {
            updater.setAutoUpdateEnabled(enabled)
        }
        if (enabled) {
            if (pendingUpdateBannerJson != null) {
                pushUpdateBannerIfReady()
            } else {
                runUpdateCheck()
            }
        }
    }

    private fun openBetaSite() {
        val intent = Intent(Intent.ACTION_VIEW, android.net.Uri.parse(BETA_SITE_URL)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        try {
            startActivity(intent)
        } catch (_: Throwable) {
            android.widget.Toast.makeText(this, "Open beta.jewguard.dev in a browser to get CineJoy Beta.", android.widget.Toast.LENGTH_LONG).show()
        }
    }

    private fun handleCheckForUpdatesNow() {
        if (isWebViewDestroyed || !::updater.isInitialized) {
            return
        }
        updater.checkForUpdateDetailedAsync(manual = true) { result ->
            if (isWebViewDestroyed) {
                return@checkForUpdateDetailedAsync
            }
            if (result.status == UpdateCheckStatus.AVAILABLE && result.staged != null) {
                pendingUpdateBannerJson = result.staged.toBannerJson()
                pushUpdateBannerIfReady()
            }
            if (!::cinejoyWebView.isInitialized) {
                return@checkForUpdateDetailedAsync
            }
            removeWithdrawnUpdateBanner(result)
            val currentUrl = cinejoyWebView.url ?: return@checkForUpdateDetailedAsync
            if (!AdBlockerFilter.isCineJoyHttpsUrl(currentUrl)) {
                return@checkForUpdateDetailedAsync
            }
            syncNativeAutoUpdateStateToWeb()
            SpatialNavigationEngine.deliverUpdateCheckResult(cinejoyWebView, result.toResultJson())
        }
    }

    private fun handleOpenNativePlayer(streamUrl: String?, headersJson: String?, startPositionMs: Long) {
        if (streamUrl.isNullOrBlank() || !AdBlockerFilter.isAllowedMediaUrl(streamUrl)) {
            return
        }
        val parsedHeaders = mutableMapOf<String, String>()
        if (!headersJson.isNullOrBlank() && headersJson.length <= 4096) {
            try {
                val obj = JSONObject(headersJson)
                val keys = obj.keys()
                while (keys.hasNext()) {
                    val key = keys.next()
                    val value = obj.optString(key, "")
                    if (key.isNotBlank() && value.isNotBlank() && key.length <= 128 && value.length <= 1024) {
                        parsedHeaders[key] = value
                    }
                }
            } catch (_: Throwable) {
            }
        }
        val safeHeaders = AdBlockerFilter.sanitizeMediaHeaders(parsedHeaders)
        ensureExoPlayerController().openStream(streamUrl, safeHeaders, startPositionMs)
    }

    private fun handlePulseMouseHover() {
        val nowElapsed = SystemClock.elapsedRealtime()
        if (nowElapsed - lastMouseHoverPulseMs < 60L) {
            return
        }
        lastMouseHoverPulseMs = nowElapsed
        if (cinejoyWebView.width > 0 && cinejoyWebView.height > 0) {
            hoverStep = (hoverStep + 1) % 7
            val tw = cinejoyWebView.width.toFloat()
            val th = cinejoyWebView.height.toFloat()
            val hx = (tw * 0.45f) + (hoverStep * 7f)
            val hy = (th * 0.45f) + (hoverStep * 5f)
            val now = SystemClock.uptimeMillis()
            val enterEvent = MotionEvent.obtain(now, now, MotionEvent.ACTION_HOVER_ENTER, hx, hy, 0).apply {
                source = InputDevice.SOURCE_MOUSE
            }
            val hoverEvent1 = MotionEvent.obtain(now, now + 4L, MotionEvent.ACTION_HOVER_MOVE, hx, hy, 0).apply {
                source = InputDevice.SOURCE_MOUSE
            }
            val hoverEvent2 = MotionEvent.obtain(now, now + 10L, MotionEvent.ACTION_HOVER_MOVE, hx + 24f, hy + 12f, 0).apply {
                source = InputDevice.SOURCE_MOUSE
            }
            try {
                cinejoyWebView.dispatchGenericMotionEvent(enterEvent)
                cinejoyWebView.dispatchGenericMotionEvent(hoverEvent1)
                cinejoyWebView.dispatchGenericMotionEvent(hoverEvent2)
            } finally {
                enterEvent.recycle()
                hoverEvent1.recycle()
                hoverEvent2.recycle()
            }
        }
    }

    private inner class CineJoyNativeBridge {
        @JavascriptInterface
        fun releaseVideoOverlay(token: String?) {
            runIfTrustedOrigin(token) {
                updateWebVideoPlaying(false)
            }
        }

        @JavascriptInterface
        fun setWatchSurfaceTransparent(token: String?, transparent: Boolean) {
            runIfTrustedOrigin(token) {
                setWatchSurfaceActive(transparent)
            }
        }

        @JavascriptInterface
        fun setWebVideoPlaying(token: String?, playing: Boolean) {
            runIfTrustedOrigin(token) {
                updateWebVideoPlaying(playing)
            }
        }

        @JavascriptInterface
        fun setInputFocused(token: String?, focused: Boolean) {
            runIfTrustedOrigin(token) {
                isWebInputFocused = focused
            }
        }

        @JavascriptInterface
        fun setVideoFitMode(token: String?, mode: String?) {
            runIfTrustedOrigin(token) {
                pendingVideoFitMode = mode
                exoPlayerController?.applyFitMode(mode)
            }
        }

        @JavascriptInterface
        fun onWebContentRendered(token: String?) {
            runIfTrustedOrigin(token) {
                handleWebContentRendered()
            }
        }

        @JavascriptInterface
        fun applyUpdateNow(token: String?) {
            runIfTrustedOrigin(token) {
                handleBridgeAction("applyUpdateNow", null)
            }
        }

        @JavascriptInterface
        fun dismissUpdateBanner(token: String?) {
            runIfTrustedOrigin(token) {
                pendingUpdateBannerJson = null
                if (::updater.isInitialized && updater.isAutoUpdateEnabled()) {
                    updater.deferUpdateOnClose()
                }
            }
        }

        @JavascriptInterface
        fun setAutoUpdateEnabled(token: String?, enabled: Boolean) {
            runIfTrustedOrigin(token) {
                val obj = JSONObject().put("enabled", enabled)
                handleBridgeAction("setAutoUpdateEnabled", obj)
            }
        }

        @JavascriptInterface
        fun checkForUpdatesNow(token: String?) {
            runIfTrustedOrigin(token) {
                handleCheckForUpdatesNow()
            }
        }

        @JavascriptInterface
        fun openBetaSite(token: String?) {
            runIfTrustedOrigin(token) {
                handleBridgeAction("openBetaSite", null)
            }
        }

        @JavascriptInterface
        fun openNativePlayer(token: String?, streamUrl: String?, headersJson: String?, startPositionMs: Long) {
            runIfTrustedOrigin(token) {
                val obj = JSONObject()
                    .put("url", streamUrl ?: "")
                    .put("headersJson", headersJson ?: "")
                    .put("startPositionMs", startPositionMs)
                handleBridgeAction("openNativePlayer", obj)
            }
        }

        @JavascriptInterface
        fun pulseMouseHover(token: String?) {
            runIfTrustedOrigin(token) {
                handlePulseMouseHover()
            }
        }

        @JavascriptInterface
        fun enterPictureInPicture(token: String?) {
            runIfTrustedOrigin(token) {
                handleBridgeAction("enterPictureInPicture", null)
            }
        }

        @JavascriptInterface
        fun navigateBackFromErrorPage(token: String?) {
            runIfTrustedOrigin(token) {
                handleBridgeAction("navigateBackFromErrorPage", null)
            }
        }
    }

    private var pipReceiverRegistered = false
    private val pipControlReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != ACTION_PIP_CONTROL || isFinishing || isDestroyed) {
                return
            }
            val cmd = intent.getStringExtra(EXTRA_PIP_COMMAND) ?: return
            handlePipControlCommand(cmd)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val splashScreen = installSplashScreen()
        super.onCreate(savedInstanceState)

        configureDisplayCutoutMode()

        splashScreen.setKeepOnScreenCondition {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !isInitialContentReady && !isSystemSplashReleased
        }
        splashScreen.setOnExitAnimationListener { splashViewProvider ->
            if (BuildConfig.IS_TV_PLATFORM) {
                splashViewProvider.remove()
            } else {
                splashViewProvider.view.animate()
                    .alpha(0f)
                    .setDuration(100L)
                    .withEndAction {
                        splashViewProvider.remove()
                    }
                    .start()
            }
        }
        mainHandler.postDelayed(splashFallbackRunnable, SPLASH_FALLBACK_TIMEOUT_MS)

        setContentView(R.layout.activity_main)

        rootContainer = findViewById(R.id.rootContainer)
        cinejoyWebView = findViewById(R.id.cinejoyWebView)
        nativePlayerStub = findViewById(R.id.nativePlayerStub)
        errorOverlay = findViewById(R.id.errorOverlay)
        errorMessageText = findViewById(R.id.errorMessageText)
        errorRetryStatusText = findViewById(R.id.errorRetryStatusText)
        errorRetryButton = findViewById(R.id.errorRetryButton)

        supportsModernWebViewBridge = WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) &&
            WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)

        errorRetryButton.setOnClickListener {
            retryFailedNavigationNow()
        }

        val opaqueDark = Color.rgb(5, 5, 5)
        rootContainer.setBackgroundColor(opaqueDark)
        if (!BuildConfig.IS_TV_PLATFORM) {
            ViewCompat.setOnApplyWindowInsetsListener(rootContainer) { view, insets ->
                val imeBottom = insets.getInsets(WindowInsetsCompat.Type.ime()).bottom
                view.setPadding(0, 0, 0, imeBottom)
                insets
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !pipReceiverRegistered) {
                ContextCompat.registerReceiver(
                    this,
                    pipControlReceiver,
                    IntentFilter(ACTION_PIP_CONTROL),
                    ContextCompat.RECEIVER_NOT_EXPORTED
                )
                pipReceiverRegistered = true
            }
        }
        attachBrandedSplashOverlay(opaqueDark)

        val appCtx = applicationContext
        val uaPrefs = getSharedPreferences("cinejoy_ua_cache", Context.MODE_PRIVATE)
        val webViewPkgVer = try {
            WebViewCompat.getCurrentWebViewPackage(this)?.versionName ?: ""
        } catch (_: Throwable) {
            ""
        }
        derivedUserAgent = resolveCachedUserAgent(
            prefs = uaPrefs,
            webViewVersion = webViewPkgVer,
            isTvPlatform = BuildConfig.IS_TV_PLATFORM,
            defaultUaProvider = {
                try {
                    WebSettings.getDefaultUserAgent(appCtx)
                } catch (_: Throwable) {
                    "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
                }
            },
            scheduleAsyncRefresh = { task ->
                Thread({
                    try {
                        task()
                    } catch (_: Throwable) {
                    }
                }, "CineJoyUaRefresh").apply {
                    isDaemon = true
                }.start()
            }
        )

        attachWebViewComponents(cinejoyWebView)

        updater = GitHubUpdater(
            context = this,
            currentVersion = BuildConfig.VERSION_NAME,
            assetName = BuildConfig.UPDATE_ASSET_NAME
        )
        updater.checkPendingDeferredInstallAsync(allowPermissionPrompt = false)

        if (!BuildConfig.IS_TV_PLATFORM) {
            onBackPressedDispatcher.addCallback(this, object : OnBackPressedCallback(true) {
                override fun handleOnBackPressed() {
                    if (::errorOverlay.isInitialized && errorOverlay.visibility == View.VISIBLE) {
                        backOutOfNativeErrorOverlay()
                        return
                    }
                    if (::chromeClient.isInitialized && chromeClient.exitCustomViewIfActive()) {
                        return
                    }
                    val player = exoPlayerController
                    if (player != null && player.isVisible()) {
                        player.handleKeyEvent(KeyEvent.KEYCODE_BACK)
                        return
                    }
                    if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
                        SpatialNavigationEngine.handleBackKey(
                            cinejoyWebView,
                            onBlurIme = {
                                isWebInputFocused = false
                                hideSoftKeyboard(cinejoyWebView)
                            },
                            onErrorPage = { navigateBackPastErrorPage() }
                        ) {
                            goBackHomeOrLeave()
                        }
                    } else {
                        finish()
                    }
                }
            })
        }

        val initialUrl = CineJoyApplication.consumeRecoveryUrl(this)
        lastFailedUrl = initialUrl
        syncOrientationForRoute(initialUrl.contains("/watch/"))
        enterFullscreenImmersiveMode()
        cinejoyWebView.loadUrl(initialUrl)
    }

    private fun ensureExoPlayerController(): CineJoyExoPlayerController {
        exoPlayerController?.let { return it }
        val inflated = nativePlayerStub.inflate()
        val pv = inflated.findViewById<PlayerView>(R.id.nativePlayerView)
        val fitBtn = inflated.findViewById<Button>(R.id.nativeFitToggleButton)
        nativePlayerView = pv
        nativeFitToggleButton = fitBtn
        val controller = CineJoyExoPlayerController(
            activity = this,
            playerView = pv,
            fitToggleButton = fitBtn,
            derivedUserAgent = derivedUserAgent,
            isInPipProvider = { isInPictureInPictureModeCompat() },
            onStateChanged = { nativeActive ->
                if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
                    cinejoyWebView.visibility = if (nativeActive) View.GONE else View.VISIBLE
                    if (!nativeActive) {
                        urlAfterPlayer?.let { cinejoyWebView.loadUrl(it) }
                        urlAfterPlayer = null
                    }
                }
                syncOrientationForRoute(nativeActive || isOnWatchRoute())
                enterFullscreenImmersiveMode()
                syncPictureInPictureParams()
            },
            on4kPlaybackChanged = { is4k ->
                if (BuildConfig.IS_TV_PLATFORM) {
                    apply4kDisplayMode(is4k)
                }
            },
            onPlaybackClosed = { positionMs ->
                reportNativePlayerPositionToWeb(positionMs)
            },
            onIsPlayingChangedCallback = {
                syncPictureInPictureParams()
            }
        )
        controller.applyFitMode(pendingVideoFitMode)
        exoPlayerController = controller
        lifecycle.addObserver(controller)
        return controller
    }

    private fun reportNativePlayerPositionToWeb(positionMs: Long) {
        if (positionMs <= 0L || isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        val seconds = positionMs / 1000.0
        val js = "(function(){try{var v=document.querySelector('video');if(v&&isFinite($seconds)&&$seconds>1){try{v.currentTime=$seconds;}catch(e){}}document.dispatchEvent(new CustomEvent('__cj_native_player_closed',{detail:{positionMs:$positionMs,positionSeconds:$seconds}}));}catch(e){}})();"
        cinejoyWebView.evaluateJavascript(js, null)
    }

    private fun runUpdateCheck() {
        if (isWebViewDestroyed || !::updater.isInitialized || !updater.isAutoUpdateEnabled()) {
            return
        }
        updater.checkForUpdateDetailedAsync(manual = false) { result ->
            if (!::updater.isInitialized || isWebViewDestroyed) {
                return@checkForUpdateDetailedAsync
            }
            syncNativeAutoUpdateStateToWeb()
            if (result.status == UpdateCheckStatus.AVAILABLE && result.staged != null) {
                pendingUpdateBannerJson = result.staged.toBannerJson()
                pushUpdateBannerIfReady()
            } else if (removeWithdrawnUpdateBanner(result)) {
                SpatialNavigationEngine.deliverUpdateCheckResult(cinejoyWebView, result.toResultJson())
            }
        }
    }

    private fun removeWithdrawnUpdateBanner(result: UpdateCheckResult): Boolean {
        if (!updater.nothingIsReady(result)) {
            return false
        }
        pendingUpdateBannerJson = null
        if (!updateReachedPage || !::cinejoyWebView.isInitialized) {
            return false
        }
        updateReachedPage = false
        SpatialNavigationEngine.showUpdateBanner(cinejoyWebView, "null")
        return true
    }

    private fun schedulePeriodicUpdateChecks() {
        updatePeriodicRunnable?.let { mainHandler.removeCallbacks(it) }
        val runnable = object : Runnable {
            override fun run() {
                if (isWebViewDestroyed || isFinishing) {
                    return
                }
                runUpdateCheck()
                mainHandler.postDelayed(this, GitHubUpdater.UPDATE_CHECK_INTERVAL_MS)
            }
        }
        updatePeriodicRunnable = runnable
        mainHandler.postDelayed(runnable, GitHubUpdater.firstCheckDelayMs(System.currentTimeMillis(), updater.getLastCheckedAtMs()))
    }

    private fun configureDisplayCutoutMode() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            }
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes = window.attributes.apply {
                layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
    }

    private fun attachWebViewComponents(targetWebView: WebView) {
        cinejoyWebView = targetWebView
        targetWebView.resumeTimers()
        configureWebViewEngine(targetWebView)

        chromeClient = CineJoyWebChromeClient(
            context = this,
            derivedUserAgent = derivedUserAgent,
            fullscreenContainer = rootContainer,
            onFullscreenChanged = { isFullscreen ->
                syncOrientationForRoute(isFullscreen || exoPlayerController?.isVisible() == true || isOnWatchRoute())
                enterFullscreenImmersiveMode()
            },
            onFlushCookies = {
                flushCookiesAsync()
            },
            onChooseFile = { callback, multiple -> chooseFile(callback, multiple) },
            onVideoPage = { page -> openVideoPage(page) }
        )

        targetWebView.webViewClient = CineJoyWebViewClient(
            onPageStart = { webView, url ->
                cancelBlankWatchdog()
                if (blankReloadAttemptedUrl != null && blankReloadAttemptedUrl != url) {
                    blankReloadAttemptedUrl = null
                }
                hideErrorOverlay()
                isWebInputFocused = false
                val onWatch = url.contains("/watch/")
                setWatchSurfaceActive(onWatch)
                updateWebVideoPlaying(false)
                closePictureInPictureOffWatch(onWatch)
                syncOrientationForRoute(onWatch || exoPlayerController?.isVisible() == true)
                val token = if (AdBlockerFilter.isCineJoyHttpsUrl(url)) {
                    bridgeTokenManager.rotateToken(url)
                } else {
                    bridgeTokenManager.invalidate()
                    null
                }
                if (!supportsModernWebViewBridge) {
                    if (BuildConfig.IS_TV_PLATFORM && AdBlockerFilter.isCineJoyHttpsUrl(url)) {
                        val earlyTv = PlatformWebEngine.buildEarlyTvDocumentStartScript()
                        if (earlyTv.isNotBlank()) {
                            webView.evaluateJavascript(earlyTv, null)
                        }
                    }
                    SpatialNavigationEngine.applyNetworkAndPresets(webView, token)
                } else {
                    SpatialNavigationEngine.syncBridgeTokens(webView, token)
                }
            },
            onLoadError = { message, failedUrl ->
                markInitialContentReady()
                showNativeErrorOverlay(message, failedUrl)
            },
            onPageReady = { webView, url ->
                isMainFrameCommitted = true
                hideErrorOverlay()
                if (forgetHistoryAtHome && isHomeUrl(url)) {
                    forgetHistoryAtHome = false
                    if (isHomeUrl(webView.url)) {
                        webView.clearHistory()
                    }
                }
                failedNavAttempts = 0
                isWebInputFocused = false
                val onWatch = url.contains("/watch/")
                setWatchSurfaceActive(onWatch)
                syncOrientationForRoute(onWatch || exoPlayerController?.isVisible() == true)
                val isCineJoy = AdBlockerFilter.isCineJoyHttpsUrl(url)
                val token = if (isCineJoy) {
                    bridgeTokenManager.ensureToken(url)
                } else {
                    bridgeTokenManager.invalidate()
                    null
                }
                if (supportsModernWebViewBridge) {
                    if (isCineJoy) {
                        SpatialNavigationEngine.syncBridgeTokens(webView, token)
                        SpatialNavigationEngine.injectPlatformScript(webView) {
                            SpatialNavigationEngine.syncBridgeTokens(webView, token)
                            restoreWebPictureInPicture()
                            syncNativeAutoUpdateStateToWeb()
                            pushUpdateBannerIfReady()
                        }
                    } else {
                        dismissSplashAfterRender(webView)
                    }
                } else {
                    SpatialNavigationEngine.injectIntoWebView(webView, token) {
                        restoreWebPictureInPicture()
                        syncNativeAutoUpdateStateToWeb()
                        pushUpdateBannerIfReady()
                    }
                    if (!isCineJoy) {
                        dismissSplashAfterRender(webView)
                    }
                }
                flushCookiesAsync()
                scheduleBlankWatchdog(url)
            },
            onRouteChanged = { webView, url, samePathOnly ->
                cancelBlankWatchdog()
                val onWatch = url.contains("/watch/")
                setWatchSurfaceActive(onWatch)
                syncOrientationForRoute(onWatch || exoPlayerController?.isVisible() == true)
                if (!onWatch) {
                    isWebVideoPlaying = false
                }
                syncPictureInPictureParams()
                closePictureInPictureOffWatch(onWatch)
                val token = if (AdBlockerFilter.isCineJoyHttpsUrl(url)) {
                    bridgeTokenManager.ensureToken(url)
                } else {
                    bridgeTokenManager.invalidate()
                    null
                }
                SpatialNavigationEngine.syncBridgeTokens(webView, token)
                if (samePathOnly) {
                    SpatialNavigationEngine.reconcileInputFocus(webView)
                } else {
                    isWebInputFocused = false
                    SpatialNavigationEngine.refreshMap(webView)
                    pushUpdateBannerIfReady()
                }
            },
            onRenderProcessCrashed = { crashedView, didCrash ->
                recoverFromWebViewCrash(crashedView, didCrash)
            },
            onPageVisible = { webView, url ->
                isMainFrameCommitted = true
                hideErrorOverlay()
                if (isSystemSplashReleased) {
                    dismissSplashAfterRender(webView)
                }
                if (supportsModernWebViewBridge && AdBlockerFilter.isCineJoyHttpsUrl(url)) {
                    val token = bridgeTokenManager.ensureToken(url)
                    SpatialNavigationEngine.syncBridgeTokens(webView, token)
                    SpatialNavigationEngine.injectPlatformScript(webView) {
                        SpatialNavigationEngine.syncBridgeTokens(webView, token)
                        restoreWebPictureInPicture()
                    }
                }
            },
            onContactMail = { openContactMail() }
        )
        targetWebView.webChromeClient = chromeClient
    }

    private fun cancelBlankWatchdog() {
        blankWatchdogRunnable?.let { mainHandler.removeCallbacks(it) }
        blankWatchdogRunnable = null
        blankWatchdogGeneration++
    }

    private fun isNativePlayerVisibleForWatchdog(): Boolean {
        return exoPlayerController?.isVisible() == true
    }

    private fun isErrorOverlayVisibleForWatchdog(): Boolean {
        return ::errorOverlay.isInitialized && errorOverlay.visibility == View.VISIBLE
    }

    private fun scheduleBlankWatchdog(url: String) {
        cancelBlankWatchdog()
        if (!AdBlockerFilter.isCineJoyHttpsUrl(url) || url.contains("/watch/")) {
            return
        }
        if (isFinishing || isDestroyed || isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        if (isNativePlayerVisibleForWatchdog() || isErrorOverlayVisibleForWatchdog()) {
            return
        }
        val generation = blankWatchdogGeneration
        val task = Runnable {
            if (generation != blankWatchdogGeneration) {
                return@Runnable
            }
            blankWatchdogRunnable = null
            checkBlankPage(url, generation)
        }
        blankWatchdogRunnable = task
        mainHandler.postDelayed(task, BLANK_WATCHDOG_DELAY_MS)
    }

    private fun checkBlankPage(expectedUrl: String, generation: Long) {
        if (isFinishing || isDestroyed || isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        if (isNativePlayerVisibleForWatchdog() || isErrorOverlayVisibleForWatchdog()) {
            return
        }
        val currentUrl = cinejoyWebView.url ?: return
        if (currentUrl != expectedUrl || currentUrl == "about:blank" || currentUrl.contains("/watch/")) {
            return
        }
        cinejoyWebView.evaluateJavascript(BLANK_PAGE_JS) { result ->
            if (generation != blankWatchdogGeneration) {
                return@evaluateJavascript
            }
            if (isFinishing || isDestroyed || isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
                return@evaluateJavascript
            }
            if (result != "\"blank\"") {
                if (blankReloadAttemptedUrl == expectedUrl) {
                    blankReloadAttemptedUrl = null
                }
                return@evaluateJavascript
            }
            if (isNativePlayerVisibleForWatchdog() || isErrorOverlayVisibleForWatchdog()) {
                return@evaluateJavascript
            }
            val latestUrl = cinejoyWebView.url ?: return@evaluateJavascript
            if (latestUrl != expectedUrl || latestUrl.contains("/watch/")) {
                return@evaluateJavascript
            }
            if (blankReloadAttemptedUrl == expectedUrl) {
                showNativeErrorOverlay("This page did not finish loading.", expectedUrl, autoRetry = false)
            } else {
                blankReloadAttemptedUrl = expectedUrl
                flushCookiesAsync()
                try {
                    cinejoyWebView.clearCache(true)
                } catch (_: Throwable) {
                }
                cinejoyWebView.loadUrl(expectedUrl)
            }
        }
    }

    private fun flushCookiesAsync() {
        try {
            cookieFlushExecutor.execute {
                try {
                    CookieManager.getInstance().flush()
                } catch (_: Throwable) {
                }
            }
        } catch (_: RejectedExecutionException) {
        }
    }

    private fun syncNativeAutoUpdateStateToWeb() {
        if (isWebViewDestroyed || !::cinejoyWebView.isInitialized || !::updater.isInitialized) {
            return
        }
        val currentUrl = cinejoyWebView.url ?: return
        if (!AdBlockerFilter.isCineJoyHttpsUrl(currentUrl)) {
            return
        }
        SpatialNavigationEngine.syncNativeAutoUpdateState(cinejoyWebView, updater.isAutoUpdateEnabled())
        SpatialNavigationEngine.syncUpdateState(cinejoyWebView, updater.buildSyncStateJson())
    }

    private fun pushUpdateBannerIfReady() {
        if (::updater.isInitialized && !updater.isAutoUpdateEnabled()) {
            return
        }
        val json = pendingUpdateBannerJson ?: return
        if (isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        val currentUrl = cinejoyWebView.url ?: return
        if (!AdBlockerFilter.isCineJoyHttpsUrl(currentUrl)) {
            return
        }
        updateReachedPage = true
        SpatialNavigationEngine.showUpdateBanner(cinejoyWebView, json)
    }

    private fun showNativeErrorOverlay(message: String, failedUrl: String, autoRetry: Boolean = true) {
        runOnUiThread {
            if (isDestroyed || isFinishing || !::errorOverlay.isInitialized) {
                return@runOnUiThread
            }
            lastFailedUrl = if (AdBlockerFilter.isCineJoyHttpsUrl(failedUrl)) {
                failedUrl
            } else {
                CineJoyApplication.HOME_URL
            }
            errorMessageText.text = message.ifBlank { "Network unavailable" }
            cancelErrorRetryTimer()
            if (needsWebViewRecreation) {
                errorRetryStatusText.text = "Press Retry Now to reload"
                errorOverlay.visibility = View.VISIBLE
                errorRetryButton.requestFocus()
            } else if (!autoRetry || failedNavAttempts >= MAX_AUTO_RETRIES) {
                errorRetryStatusText.text = "Press Retry Now to try again, or Back to go back"
                errorOverlay.visibility = View.VISIBLE
                errorRetryButton.requestFocus()
            } else {
                val delaySec = min(3 * (1 shl min(failedNavAttempts, 2)), 12)
                failedNavAttempts++
                errorRetryStatusText.text = "Retrying in ${delaySec}s..."
                errorOverlay.visibility = View.VISIBLE
                errorRetryButton.requestFocus()
                val retryTask = Runnable {
                    if (!isDestroyed && !isFinishing && !isWebViewDestroyed) {
                        cinejoyWebView.loadUrl(lastFailedUrl)
                    }
                }
                errorRetryRunnable = retryTask
                mainHandler.postDelayed(retryTask, delaySec * 1000L)
            }
            syncErrorOverlayLayout(isInPictureInPictureModeCompat())
        }
    }

    private fun syncErrorOverlayLayout(inPip: Boolean) {
        if (BuildConfig.IS_TV_PLATFORM || !::errorOverlay.isInitialized) {
            return
        }
        for (index in 0 until errorOverlay.childCount) {
            val child = errorOverlay.getChildAt(index)
            child.visibility = if (inPip && child !== errorMessageText) View.GONE else View.VISIBLE
        }
        val padding = ((if (inPip) 8 else 32) * resources.displayMetrics.density).toInt()
        errorOverlay.setPadding(padding, padding, padding, padding)
    }

    private fun retryFailedNavigationNow() {
        val now = SystemClock.uptimeMillis()
        if (now - lastManualRetryMs < MANUAL_RETRY_MIN_GAP_MS) {
            return
        }
        lastManualRetryMs = now
        cancelErrorRetryTimer()
        if (needsWebViewRecreation && !isDestroyed && !isFinishing) {
            needsWebViewRecreation = false
            crashRecoveryCount = 0
            crashWindowStartMs = 0L
            hideErrorOverlay()
            recreateWebView(lastFailedUrl)
            return
        }
        if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
            errorRetryStatusText.text = "Retrying..."
            cinejoyWebView.loadUrl(lastFailedUrl)
        }
    }

    private fun backOutOfNativeErrorOverlay() {
        cancelErrorRetryTimer()
        val homeFailedToo = forgetHistoryAtHome && isHomeUrl(lastFailedUrl)
        if (!homeFailedToo && !isWebViewDestroyed && ::cinejoyWebView.isInitialized && SpatialNavigationEngine.canGoBack(cinejoyWebView)) {
            hideErrorOverlay()
            failedNavAttempts = 0
            cinejoyWebView.stopLoading()
            SpatialNavigationEngine.goBack(cinejoyWebView, SpatialNavigationEngine.backStepsPastCurrent(cinejoyWebView))
        } else if (isWebViewDestroyed || !::cinejoyWebView.isInitialized || needsWebViewRecreation || isHomeUrl(lastFailedUrl)) {
            finish()
        } else {
            lastFailedUrl = CineJoyApplication.HOME_URL
            errorRetryStatusText.text = "Opening the home page..."
            startOverAtHome()
        }
    }

    private fun chooseFile(callback: ValueCallback<Array<Uri>>, multiple: Boolean): Boolean {
        answerFileChooser(emptyList())
        fileChooserCallback = callback
        val pick = Intent(Intent.ACTION_GET_CONTENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
            .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, multiple)
            .addFlags(Intent.FLAG_ACTIVITY_NO_USER_ACTION)
        try {
            filePicker.launch(pick)
        } catch (_: Throwable) {
            answerFileChooser(emptyList())
            showNotice("This device has no app to pick a file with.")
        }
        return true
    }

    private fun openContactMail() {
        try {
            startActivity(Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:contact@cinejoy.pk")))
        } catch (_: Throwable) {
            showNotice("This device has no mail app. You can write to contact@cinejoy.pk.")
        }
    }

    private fun openVideoPage(page: String) {
        try {
            startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(page)))
        } catch (_: Throwable) {
            showNotice("This device has no app that opens YouTube.")
        }
    }

    private fun showNotice(text: String) {
        android.widget.Toast.makeText(this, text, android.widget.Toast.LENGTH_LONG).show()
    }

    private fun saveFile(name: String?, mime: String?, data: String?) {
        fileToSave = try {
            Base64.decode(data.orEmpty(), Base64.DEFAULT)
        } catch (_: IllegalArgumentException) {
            return
        }
        val pick = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mime.orEmpty().substringBefore(';').trim().ifBlank { "application/octet-stream" })
            .putExtra(Intent.EXTRA_TITLE, safeFileName(name))
            .addFlags(Intent.FLAG_ACTIVITY_NO_USER_ACTION)
        try {
            fileSaver.launch(pick)
        } catch (_: Throwable) {
            fileToSave = null
            showNotice("This device has no app to save a file with.")
        }
    }

    private fun writeFile(target: Uri, bytes: ByteArray?) {
        Thread({
            val saved = try {
                contentResolver.openOutputStream(target, "wt")?.use { out ->
                    out.write(bytes ?: throw IllegalStateException())
                    true
                } ?: false
            } catch (_: Throwable) {
                false
            }
            runOnUiThread { showNotice(if (saved) "File saved." else "The file could not be saved.") }
        }, "CineJoySaveFile").start()
    }

    private fun answerFileChooser(files: List<Uri>) {
        val callback = fileChooserCallback ?: return
        fileChooserCallback = null
        callback.onReceiveValue(files.toTypedArray().takeIf { it.isNotEmpty() })
    }

    private fun navigateBackPastErrorPage() {
        if (isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            finish()
            return
        }
        val wv = cinejoyWebView
        val steps = SpatialNavigationEngine.backStepsPastCurrent(wv)
        if (steps < 0) {
            wv.stopLoading()
            SpatialNavigationEngine.goBack(wv, steps)
            return
        }
        if (isHomeUrl(wv.url)) {
            finish()
        } else {
            startOverAtHome()
        }
    }

    private fun startOverAtHome() {
        forgetHistoryAtHome = true
        cinejoyWebView.stopLoading()
        cinejoyWebView.loadUrl(CineJoyApplication.HOME_URL)
    }

    private fun goBackHomeOrLeave() {
        when {
            isWebViewDestroyed || !::cinejoyWebView.isInitialized -> finish()
            SpatialNavigationEngine.canGoBack(cinejoyWebView) -> SpatialNavigationEngine.navigateBackCleanly(cinejoyWebView)
            isOnWatchRoute() -> startOverAtHome()
            else -> finish()
        }
    }

    private fun hideErrorOverlay() {
        cancelErrorRetryTimer()
        if (::errorOverlay.isInitialized && errorOverlay.visibility != View.GONE) {
            errorOverlay.visibility = View.GONE
        }
    }

    private fun cancelErrorRetryTimer() {
        errorRetryRunnable?.let { mainHandler.removeCallbacks(it) }
        errorRetryRunnable = null
    }

    private fun detachAndDestroyWebView(targetWebView: WebView) {
        isWebViewPaused = false
        bridgeTokenManager.invalidate()
        cancelPendingBackgroundPause()
        if (::chromeClient.isInitialized) {
            chromeClient.shutdown()
        }
        try {
            if (supportsModernWebViewBridge && WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
                WebViewCompat.removeWebMessageListener(targetWebView, "__cinejoyBridge")
            } else {
                targetWebView.removeJavascriptInterface(NATIVE_BRIDGE_NAME)
            }
            rootContainer.removeView(targetWebView)
            targetWebView.stopLoading()
            targetWebView.webChromeClient = null
            targetWebView.webViewClient = WebViewClient()
            targetWebView.removeAllViews()
            targetWebView.destroy()
        } catch (_: Throwable) {
        }
    }

    private fun recoverFromWebViewCrash(crashedView: WebView?, didCrash: Boolean) {
        runOnUiThread {
            if (isDestroyed || isFinishing || !::rootContainer.isInitialized) {
                return@runOnUiThread
            }
            if (crashedView != null && ::cinejoyWebView.isInitialized && crashedView !== cinejoyWebView) {
                return@runOnUiThread
            }
            cancelBlankWatchdog()
            cancelErrorRetryTimer()
            if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
                isWebViewDestroyed = true
                detachAndDestroyWebView(cinejoyWebView)
            }
            if (!lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
                if (didCrash) {
                    val now = SystemClock.elapsedRealtime()
                    if (now - crashWindowStartMs > CRASH_WINDOW_MS) {
                        crashWindowStartMs = now
                        crashRecoveryCount = 0
                    }
                    crashRecoveryCount++
                }
                if (crashRecoveryCount > MAX_WEBVIEW_CRASH_RECOVERIES) {
                    needsWebViewRecreation = true
                    CineJoyApplication.clearRecoveryUrl(this)
                    showNativeErrorOverlay("The page stopped several times.", CineJoyApplication.HOME_URL)
                } else {
                    needsWebViewRecreation = true
                }
                return@runOnUiThread
            }
            val now = SystemClock.elapsedRealtime()
            if (now - crashWindowStartMs > CRASH_WINDOW_MS) {
                crashWindowStartMs = now
                crashRecoveryCount = 0
            }
            crashRecoveryCount++
            if (crashRecoveryCount > MAX_WEBVIEW_CRASH_RECOVERIES) {
                needsWebViewRecreation = true
                CineJoyApplication.clearRecoveryUrl(this)
                showNativeErrorOverlay("The page stopped several times.", CineJoyApplication.HOME_URL)
                return@runOnUiThread
            }
            recreateWebView(CineJoyApplication.consumeRecoveryUrl(this))
        }
    }

    private fun recreateWebView(urlToLoad: String) {
        if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
            detachAndDestroyWebView(cinejoyWebView)
        }
        isWebViewDestroyed = false
        isWebViewPaused = false
        isForegroundPausedForBackground = false

        val freshWebView = WebView(this).apply {
            id = R.id.cinejoyWebView
            layoutParams = FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            setBackgroundColor(Color.rgb(5, 5, 5))
            isFocusable = true
            isFocusableInTouchMode = true
        }
        val behindPlayer = exoPlayerController?.isVisible() == true
        freshWebView.visibility = if (behindPlayer) View.GONE else View.VISIBLE
        rootContainer.addView(freshWebView, 0)
        isWatchSurfaceActive = false
        isWebVideoPlaying = false
        isWebInputFocused = false
        attachWebViewComponents(freshWebView)
        urlAfterPlayer = urlToLoad.takeIf { behindPlayer }
        if (!behindPlayer) {
            freshWebView.loadUrl(urlToLoad)
        }
    }

    private fun attachBrandedSplashOverlay(backgroundColor: Int) {
        val density = resources.displayMetrics.density
        val overlay = FrameLayout(this).apply {
            setBackgroundColor(backgroundColor)
            isClickable = true
            isFocusable = true
        }
        val stack = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        val logoView = ImageView(this).apply {
            if (BuildConfig.IS_TV_PLATFORM) {
                setImageResource(R.drawable.splash_wordmark)
            } else {
                setImageResource(R.drawable.ic_launcher_foreground)
            }
            scaleType = ImageView.ScaleType.FIT_CENTER
        }
        val logoLp = if (BuildConfig.IS_TV_PLATFORM) {
            LinearLayout.LayoutParams((240f * density).toInt(), (64f * density).toInt())
        } else {
            LinearLayout.LayoutParams((148f * density).toInt(), (148f * density).toInt())
        }
        stack.addView(logoView, logoLp)

        val accentBar = View(this).apply {
            setBackgroundColor(Color.rgb(149, 255, 80))
        }
        val barLp = LinearLayout.LayoutParams((96f * density).toInt(), (3f * density).toInt()).apply {
            topMargin = (14f * density).toInt()
        }
        stack.addView(accentBar, barLp)

        val notice = TextView(this).apply {
            text = "Still connecting. Your connection looks slow."
            setTextColor(Color.rgb(180, 190, 200))
            textSize = 15f
            gravity = Gravity.CENTER
            visibility = View.INVISIBLE
        }
        stack.addView(
            notice,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            ).apply {
                topMargin = (22f * density).toInt()
            }
        )
        splashNoticeView = notice

        overlay.addView(
            stack,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER
            )
        )
        rootContainer.addView(
            overlay,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        )
        splashOverlayView = overlay
    }

    private fun dismissSplashAfterRender(targetWebView: WebView) {
        if (isInitialContentReady) {
            return
        }
        if (WebViewFeature.isFeatureSupported(WebViewFeature.VISUAL_STATE_CALLBACK) && targetWebView.isAttachedToWindow) {
            try {
                WebViewCompat.postVisualStateCallback(targetWebView, 1L) {
                    markInitialContentReady()
                }
                return
            } catch (_: Throwable) {
            }
        }
        markInitialContentReady()
    }

    private fun onSplashFallback() {
        isSystemSplashReleased = true
        if (!shouldKeepSplash(isMainFrameCommitted, isErrorOverlayVisibleForWatchdog())) {
            markInitialContentReady()
            return
        }
        splashNoticeView?.visibility = View.VISIBLE
        if (::rootContainer.isInitialized) {
            rootContainer.invalidate()
        }
        mainHandler.postDelayed(slowLoadRunnable, SLOW_LOAD_LIMIT_MS - SPLASH_FALLBACK_TIMEOUT_MS)
    }

    private fun onSlowInitialLoad() {
        if (isInitialContentReady || isFinishing || isDestroyed) {
            return
        }
        markInitialContentReady()
        if (!isMainFrameCommitted) {
            showNativeErrorOverlay("Still connecting. Your connection looks slow.", lastFailedUrl, autoRetry = false)
        }
    }

    private fun markInitialContentReady() {
        val complete = {
            if (!isInitialContentReady) {
                isInitialContentReady = true
                mainHandler.removeCallbacks(splashFallbackRunnable)
                mainHandler.removeCallbacks(slowLoadRunnable)
                splashNoticeView = null
                try {
                    reportFullyDrawn()
                } catch (_: Throwable) {
                }
                if (!updaterScheduled && ::updater.isInitialized && !isWebViewDestroyed) {
                    updaterScheduled = true
                    schedulePeriodicUpdateChecks()
                }
                window.setBackgroundDrawable(ColorDrawable(Color.rgb(5, 5, 5)))
                val overlay = splashOverlayView
                if (overlay != null) {
                    splashOverlayView = null
                    val underSystemSplash = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !isSystemSplashReleased
                    if (BuildConfig.IS_TV_PLATFORM || underSystemSplash) {
                        if (::rootContainer.isInitialized) {
                            rootContainer.removeView(overlay)
                        }
                    } else {
                        overlay.animate()
                            .alpha(0f)
                            .setDuration(100L)
                            .withEndAction {
                                if (::rootContainer.isInitialized) {
                                    rootContainer.removeView(overlay)
                                }
                            }
                            .start()
                    }
                }
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            complete()
        } else {
            runOnUiThread(complete)
        }
    }

    private fun setWatchSurfaceActive(active: Boolean) {
        val applyBlock = {
            if (!isWebViewDestroyed && ::rootContainer.isInitialized && ::cinejoyWebView.isInitialized) {
                if (isWatchSurfaceActive != active) {
                    isWatchSurfaceActive = active
                    val surface = if (active) Color.BLACK else Color.rgb(5, 5, 5)
                    rootContainer.setBackgroundColor(surface)
                    cinejoyWebView.setBackgroundColor(surface)
                    enterFullscreenImmersiveMode()
                }
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            applyBlock()
        } else {
            runOnUiThread(applyBlock)
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            enterFullscreenImmersiveMode()
        }
    }

    private fun startNetworkReturnWatch() {
        if (networkCallback != null) {
            return
        }
        val manager = getSystemService(CONNECTIVITY_SERVICE) as? ConnectivityManager ?: return
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                mainHandler.removeCallbacks(networkReturnRunnable)
                mainHandler.postDelayed(networkReturnRunnable, NETWORK_RETURN_DELAY_MS)
            }
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                manager.registerDefaultNetworkCallback(callback)
            } else {
                manager.registerNetworkCallback(
                    NetworkRequest.Builder().addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET).build(),
                    callback
                )
            }
            networkCallback = callback
        } catch (_: Throwable) {
        }
    }

    private fun stopNetworkReturnWatch() {
        mainHandler.removeCallbacks(networkReturnRunnable)
        val callback = networkCallback ?: return
        networkCallback = null
        try {
            (getSystemService(CONNECTIVITY_SERVICE) as? ConnectivityManager)?.unregisterNetworkCallback(callback)
        } catch (_: Throwable) {
        }
    }

    private fun retryAfterNetworkReturn() {
        if (isFinishing || isDestroyed || isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        exoPlayerController?.onNetworkReturned()
        if (!shouldRetryOnNetworkReturn(isErrorOverlayVisibleForWatchdog(), needsWebViewRecreation)) {
            return
        }
        cancelErrorRetryTimer()
        failedNavAttempts = 0
        errorRetryStatusText.text = "Back online. Reloading..."
        cinejoyWebView.loadUrl(lastFailedUrl)
    }

    private fun apply4kDisplayMode(enable4k: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M || !BuildConfig.IS_TV_PLATFORM) {
            return
        }
        val params = window.attributes
        if (!enable4k) {
            if (params.preferredDisplayModeId != 0) {
                params.preferredDisplayModeId = 0
                window.attributes = params
            }
            return
        }
        val activeDisplay = ContextCompat.getDisplayOrDefault(this)
        val modes = activeDisplay.supportedModes
        if (modes.isEmpty()) {
            return
        }
        var best4kMode: Display.Mode? = null
        var bestPixels = 0L
        for (mode in modes) {
            val w = mode.physicalWidth
            val h = mode.physicalHeight
            if ((w >= 3840 || h >= 2160) && mode.refreshRate >= 50.0f) {
                val pixels = w.toLong() * h.toLong()
                val prev = best4kMode
                if (prev == null || pixels > bestPixels || (pixels == bestPixels && mode.refreshRate > prev.refreshRate)) {
                    best4kMode = mode
                    bestPixels = pixels
                }
            }
        }
        if (best4kMode != null && params.preferredDisplayModeId != best4kMode.modeId) {
            params.preferredDisplayModeId = best4kMode.modeId
            window.attributes = params
        }
    }

    private fun configureWebViewEngine(targetWebView: WebView) {
        val settings = targetWebView.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.mediaPlaybackRequiresUserGesture = false
        settings.userAgentString = derivedUserAgent
        settings.loadWithOverviewMode = true
        settings.useWideViewPort = true
        if (BuildConfig.IS_TV_PLATFORM) {
            val dm = resources.displayMetrics
            val widthPx = maxOf(dm.widthPixels, dm.heightPixels)
            if (widthPx > 0 && dm.density > 0f && (widthPx / dm.density) < 1280f) {
                targetWebView.setInitialScale(((widthPx * 100f) / 1280f).toInt().coerceIn(50, 400))
            }
        }
        settings.setSupportZoom(false)
        settings.builtInZoomControls = false
        settings.displayZoomControls = false
        settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        settings.cacheMode = WebSettings.LOAD_DEFAULT
        settings.setSupportMultipleWindows(true)
        settings.javaScriptCanOpenWindowsAutomatically = false
        settings.allowContentAccess = false
        settings.allowFileAccess = false
        @Suppress("DEPRECATION")
        settings.allowFileAccessFromFileURLs = false
        @Suppress("DEPRECATION")
        settings.allowUniversalAccessFromFileURLs = false
        settings.databaseEnabled = false
        @Suppress("DEPRECATION")
        settings.setGeolocationEnabled(false)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            settings.offscreenPreRaster = false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            settings.safeBrowsingEnabled = true
            targetWebView.setRendererPriorityPolicy(WebView.RENDERER_PRIORITY_IMPORTANT, true)
        }

        try {
            val cookieManager = CookieManager.getInstance()
            cookieManager.setAcceptCookie(true)
            cookieManager.setAcceptThirdPartyCookies(targetWebView, false)
        } catch (_: Throwable) {
        }

        if (
            supportsModernWebViewBridge &&
            WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER) &&
            WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)
        ) {
            WebViewCompat.addWebMessageListener(
                targetWebView,
                "__cinejoyBridge",
                setOf("https://cinejoy.pk", "https://www.cinejoy.pk")
            ) { _, message, sourceOrigin, isMainFrame, _ ->
                if (!isMainFrame || !AdBlockerFilter.isCineJoyHttpsUrl(sourceOrigin.toString())) {
                    return@addWebMessageListener
                }
                val raw = message.data ?: return@addWebMessageListener
                handleWebBridgeJson(raw)
            }
            WebViewCompat.addDocumentStartJavaScript(
                targetWebView,
                SpatialNavigationEngine.buildDocumentStartCoreScript(),
                setOf("https://cinejoy.pk", "https://www.cinejoy.pk")
            )
            if (BuildConfig.IS_TV_PLATFORM) {
                val earlyTvScript = PlatformWebEngine.buildEarlyTvDocumentStartScript()
                if (earlyTvScript.isNotBlank()) {
                    WebViewCompat.addDocumentStartJavaScript(
                        targetWebView,
                        earlyTvScript,
                        setOf("https://cinejoy.pk", "https://www.cinejoy.pk")
                    )
                }
            } else {
                val earlyMobileScript = PlatformWebEngine.buildEarlyMobileDocumentStartScript()
                if (earlyMobileScript.isNotBlank()) {
                    WebViewCompat.addDocumentStartJavaScript(
                        targetWebView,
                        earlyMobileScript,
                        setOf("https://cinejoy.pk", "https://www.cinejoy.pk")
                    )
                }
            }
        } else {
            targetWebView.addJavascriptInterface(CineJoyNativeBridge(), NATIVE_BRIDGE_NAME)
        }
        targetWebView.setLayerType(View.LAYER_TYPE_NONE, null)
        targetWebView.setBackgroundColor(Color.rgb(5, 5, 5))
        targetWebView.isVerticalScrollBarEnabled = false
        targetWebView.isHorizontalScrollBarEnabled = false
        targetWebView.overScrollMode = View.OVER_SCROLL_NEVER
    }

    private fun isOnWatchRoute(): Boolean {
        return ::cinejoyWebView.isInitialized && cinejoyWebView.url?.contains("/watch/") == true
    }

    private fun syncOrientationForRoute(onWatchOrNative: Boolean) {
        if (BuildConfig.IS_TV_PLATFORM) {
            return
        }
        val target = if (onWatchOrNative) {
            ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
        } else {
            ActivityInfo.SCREEN_ORIENTATION_FULL_USER
        }
        if (requestedOrientation != target) {
            requestedOrientation = target
        }
    }

    private fun isInPictureInPictureModeCompat(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun createPipRemoteAction(
        requestCode: Int,
        command: String,
        iconResId: Int,
        title: String
    ): RemoteAction {
        val intent = Intent(ACTION_PIP_CONTROL)
            .setPackage(packageName)
            .putExtra(EXTRA_PIP_COMMAND, command)
        val pendingIntent = PendingIntent.getBroadcast(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return RemoteAction(Icon.createWithResource(this, iconResId), title, title, pendingIntent)
    }

    @RequiresApi(Build.VERSION_CODES.O)
    private fun buildPictureInPictureParams(): PictureInPictureParams {
        val player = exoPlayerController?.takeIf { it.isVisible() }
        val isPlayingNow = player?.isPlaying() ?: isWebVideoPlaying
        val videoSize = player?.videoSize() ?: intArrayOf(webVideoWidth, webVideoHeight)
        val ratio = pictureInPictureRatio(videoSize[0], videoSize[1])
        val playPauseIcon = if (isPlayingNow) {
            android.R.drawable.ic_media_pause
        } else {
            android.R.drawable.ic_media_play
        }
        val playPauseTitle = if (isPlayingNow) "Pause" else "Play"
        val actions = listOf(
            createPipRemoteAction(PIP_REQ_REWIND, PIP_CMD_REWIND, android.R.drawable.ic_media_rew, "Back 10s"),
            createPipRemoteAction(PIP_REQ_TOGGLE_PLAY, PIP_CMD_TOGGLE_PLAY, playPauseIcon, playPauseTitle),
            createPipRemoteAction(PIP_REQ_FORWARD, PIP_CMD_FORWARD, android.R.drawable.ic_media_ff, "Forward 10s")
        )
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(ratio[0], ratio[1]))
            .setActions(actions)
        if (::rootContainer.isInitialized && !isInPictureInPictureModeCompat()) {
            centeredVideoBounds(rootContainer.width, rootContainer.height, ratio[0], ratio[1])?.let {
                builder.setSourceRectHint(Rect(it[0], it[1], it[2], it[3]))
            }
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(canEnterPictureInPicture())
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    private fun canEnterPictureInPicture(): Boolean {
        return shouldEnterPictureInPicture(
            isTvPlatform = BuildConfig.IS_TV_PLATFORM,
            sdkInt = Build.VERSION.SDK_INT,
            isExoPlaying = exoPlayerController?.isPlaying() == true,
            isOnWatchRoute = isOnWatchRoute(),
            isWebVideoPlaying = isWebVideoPlaying
        )
    }

    private fun updateWebVideoPlaying(playing: Boolean, width: Int = 0, height: Int = 0) {
        val hasSize = width > 0 && height > 0
        if (isWebVideoPlaying == playing && (!hasSize || (webVideoWidth == width && webVideoHeight == height))) {
            return
        }
        isWebVideoPlaying = playing
        if (hasSize) {
            webVideoWidth = width
            webVideoHeight = height
        }
        syncPictureInPictureParams()
    }

    private fun syncPictureInPictureParams() {
        if (BuildConfig.IS_TV_PLATFORM || Build.VERSION.SDK_INT < Build.VERSION_CODES.O || isFinishing || isDestroyed) {
            return
        }
        if (isInPictureInPictureModeCompat() || Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                setPictureInPictureParams(buildPictureInPictureParams())
            } catch (_: Throwable) {
            }
        }
    }

    private fun handlePipControlCommand(command: String) {
        val player = exoPlayerController
        if (player != null && player.isVisible()) {
            when (command) {
                PIP_CMD_REWIND -> player.seekByMs(-PIP_SEEK_DELTA_MS)
                PIP_CMD_TOGGLE_PLAY -> player.togglePlayPause()
                PIP_CMD_FORWARD -> player.seekByMs(PIP_SEEK_DELTA_MS)
            }
            syncPictureInPictureParams()
            return
        }
        if (isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        val js = when (command) {
            PIP_CMD_REWIND -> "(function(){try{var v=document.querySelector('video');if(v){v.currentTime=Math.max(0,(v.currentTime||0)-$PIP_SEEK_DELTA_SECONDS);}}catch(e){}})();"
            PIP_CMD_TOGGLE_PLAY -> "(function(){try{var v=document.querySelector('video');if(v){if(v.paused){v.play();}else{v.pause();}}}catch(e){}})();"
            PIP_CMD_FORWARD -> "(function(){try{var v=document.querySelector('video');if(v){var d=isFinite(v.duration)&&v.duration>0?v.duration:Infinity;v.currentTime=Math.min(d,(v.currentTime||0)+$PIP_SEEK_DELTA_SECONDS);}}catch(e){}})();"
            else -> return
        }
        cinejoyWebView.evaluateJavascript(js, null)
    }

    private fun applyWebPictureInPicture(active: Boolean) {
        if (BuildConfig.IS_TV_PLATFORM || isWebPipApplied == active || isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        isWebPipApplied = active
        SpatialNavigationEngine.setPictureInPicture(cinejoyWebView, active)
    }

    private fun restoreWebPictureInPicture() {
        if (!isWebPipApplied || isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return
        }
        SpatialNavigationEngine.setPictureInPicture(cinejoyWebView, true)
    }

    private fun closePictureInPictureOffWatch(onWatch: Boolean) {
        mainHandler.removeCallbacks(closePipRunnable)
        if (!onWatch && isInPictureInPictureModeCompat()) {
            mainHandler.postDelayed(closePipRunnable, PIP_OFF_WATCH_CLOSE_MS)
        }
    }

    private fun closePictureInPictureWithoutVideo() {
        if (isOnWatchRoute() || !isInPictureInPictureModeCompat() || exoPlayerController?.isVisible() == true) {
            return
        }
        try {
            moveTaskToBack(false)
        } catch (_: Throwable) {
        }
    }

    private fun tryEnterPictureInPicture(): Boolean {
        if (isFinishing || isDestroyed || isInPictureInPictureModeCompat()) {
            return false
        }
        if (!canEnterPictureInPicture() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return false
        }
        applyWebPictureInPicture(true)
        val entered = try {
            enterPictureInPictureMode(buildPictureInPictureParams())
        } catch (_: Throwable) {
            false
        }
        if (!entered) {
            applyWebPictureInPicture(false)
        }
        return entered
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            tryEnterPictureInPicture()
        } else if (canEnterPictureInPicture()) {
            applyWebPictureInPicture(true)
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        exoPlayerController?.setPictureInPicture(isInPictureInPictureMode)
        applyWebPictureInPicture(isInPictureInPictureMode)
        syncErrorOverlayLayout(isInPictureInPictureMode)
        if (isInPictureInPictureMode) {
            try {
                activeConfirmDialog?.cancel()
            } catch (_: Throwable) {
            }
            if (::chromeClient.isInitialized) {
                chromeClient.dismissPopup()
            }
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            syncPictureInPictureParams()
        } else if (!lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
            releaseMediaAfterPipClosed()
        } else if (!isWebViewDestroyed) {
            enterFullscreenImmersiveMode()
            syncPictureInPictureParams()
        }
    }

    private fun releaseMediaAfterPipClosed() {
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        exoPlayerController?.releaseForBackground(evenInPip = true)
        if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
            pauseWebViewForBackground()
        }
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.actionMasked == MotionEvent.ACTION_DOWN || ev.actionMasked == MotionEvent.ACTION_UP) {
            lastNativeUserInputMs = SystemClock.uptimeMillis()
        }
        return super.dispatchTouchEvent(ev)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN) {
            lastNativeUserInputMs = SystemClock.uptimeMillis()
        }
        if (isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return super.dispatchKeyEvent(event)
        }
        val keyCode = event.keyCode
        val action = event.action

        if (::errorOverlay.isInitialized && errorOverlay.visibility == View.VISIBLE) {
            if (keyCode == KeyEvent.KEYCODE_BACK) {
                if (action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    backOutOfNativeErrorOverlay()
                }
                return true
            }
            if ((keyCode == KeyEvent.KEYCODE_DPAD_CENTER || keyCode == KeyEvent.KEYCODE_ENTER || keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER) &&
                action == KeyEvent.ACTION_DOWN
            ) {
                retryFailedNavigationNow()
                return true
            }
            return super.dispatchKeyEvent(event)
        }

        val player = exoPlayerController
        if (player != null && player.isVisible()) {
            val isDpadNavKey = keyCode == KeyEvent.KEYCODE_DPAD_UP ||
                keyCode == KeyEvent.KEYCODE_DPAD_DOWN ||
                keyCode == KeyEvent.KEYCODE_DPAD_LEFT ||
                keyCode == KeyEvent.KEYCODE_DPAD_RIGHT ||
                keyCode == KeyEvent.KEYCODE_DPAD_CENTER ||
                keyCode == KeyEvent.KEYCODE_ENTER ||
                keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER
            if (player.isControllerVisible() && isDpadNavKey) {
                return super.dispatchKeyEvent(event)
            }
            if (isHandledRemoteKey(keyCode)) {
                if (action == KeyEvent.ACTION_DOWN && RemoteKeys.acts(keyCode, event.repeatCount)) {
                    player.handleKeyEvent(keyCode)
                }
                return true
            }
            return super.dispatchKeyEvent(event)
        }

        if (::chromeClient.isInitialized && chromeClient.isCustomViewActive()) {
            if (keyCode == KeyEvent.KEYCODE_BACK) {
                if (action == KeyEvent.ACTION_DOWN) {
                    chromeClient.exitCustomViewIfActive()
                }
                return true
            }
            return super.dispatchKeyEvent(event)
        }

        if (!BuildConfig.IS_TV_PLATFORM || RemoteKeys.belongsToOutsidePage(keyCode, cinejoyWebView.url)) {
            return super.dispatchKeyEvent(event)
        }

        if (isWebInputFocused) {
            if (keyCode == KeyEvent.KEYCODE_DPAD_LEFT ||
                keyCode == KeyEvent.KEYCODE_DPAD_RIGHT ||
                keyCode == KeyEvent.KEYCODE_DEL ||
                keyCode == KeyEvent.KEYCODE_FORWARD_DEL ||
                !isHandledRemoteKey(keyCode)
            ) {
                return super.dispatchKeyEvent(event)
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_DOWN) {
                if (action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    isWebInputFocused = false
                    hideSoftKeyboard(cinejoyWebView)
                    SpatialNavigationEngine.exitInputDown(cinejoyWebView)
                }
                return true
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_UP) {
                if (action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    isWebInputFocused = false
                    hideSoftKeyboard(cinejoyWebView)
                    SpatialNavigationEngine.blurFocusedInput(cinejoyWebView)
                    SpatialNavigationEngine.moveFocus(cinejoyWebView, "up", false)
                }
                return true
            }
            if (keyCode == KeyEvent.KEYCODE_BACK) {
                if (action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    isWebInputFocused = false
                    hideSoftKeyboard(cinejoyWebView)
                    SpatialNavigationEngine.blurFocusedInput(cinejoyWebView)
                }
                return true
            }
            if (keyCode == KeyEvent.KEYCODE_MENU || keyCode == KeyEvent.KEYCODE_SEARCH) {
                if (action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    isWebInputFocused = false
                    hideSoftKeyboard(cinejoyWebView)
                    handleRemoteKeyDown(keyCode, false)
                }
                return true
            }
            if (keyCode == KeyEvent.KEYCODE_DPAD_CENTER ||
                keyCode == KeyEvent.KEYCODE_ENTER ||
                keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER
            ) {
                if (action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
                    handleRemoteKeyDown(keyCode, false)
                }
                return true
            }
        }

        if (isHandledRemoteKey(keyCode)) {
            if (action == KeyEvent.ACTION_DOWN) {
                if (RemoteKeys.acts(keyCode, event.repeatCount)) {
                    handleRemoteKeyDown(keyCode, event.repeatCount > 0)
                }
            }
            return true
        }

        return super.dispatchKeyEvent(event)
    }

    private fun isHandledRemoteKey(keyCode: Int): Boolean {
        return when (keyCode) {
            KeyEvent.KEYCODE_DPAD_UP,
            KeyEvent.KEYCODE_DPAD_DOWN,
            KeyEvent.KEYCODE_DPAD_LEFT,
            KeyEvent.KEYCODE_DPAD_RIGHT,
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY,
            KeyEvent.KEYCODE_MEDIA_PAUSE,
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD,
            KeyEvent.KEYCODE_MEDIA_REWIND,
            KeyEvent.KEYCODE_MENU,
            KeyEvent.KEYCODE_SEARCH,
            KeyEvent.KEYCODE_BACK -> true
            else -> false
        }
    }

    private fun handleRemoteKeyDown(keyCode: Int, isRepeat: Boolean) {
        when (keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> SpatialNavigationEngine.moveFocus(cinejoyWebView, "up", isRepeat)
            KeyEvent.KEYCODE_DPAD_DOWN -> SpatialNavigationEngine.moveFocus(cinejoyWebView, "down", isRepeat)
            KeyEvent.KEYCODE_DPAD_LEFT -> SpatialNavigationEngine.moveFocus(cinejoyWebView, "left", isRepeat)
            KeyEvent.KEYCODE_DPAD_RIGHT -> SpatialNavigationEngine.moveFocus(cinejoyWebView, "right", isRepeat)
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER -> SpatialNavigationEngine.activateFocusedElement(
                cinejoyWebView,
                isEnterKey = (keyCode == KeyEvent.KEYCODE_ENTER || keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER),
                onShowIme = { showSoftKeyboard(cinejoyWebView) },
                onHideIme = {
                    isWebInputFocused = false
                    hideSoftKeyboard(cinejoyWebView)
                }
            )
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> SpatialNavigationEngine.toggleVideoPlayback(cinejoyWebView)
            KeyEvent.KEYCODE_MEDIA_PLAY -> SpatialNavigationEngine.playVideo(cinejoyWebView)
            KeyEvent.KEYCODE_MEDIA_PAUSE -> SpatialNavigationEngine.pauseVideo(cinejoyWebView)
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> SpatialNavigationEngine.seekVideo(cinejoyWebView, 10, isRepeat)
            KeyEvent.KEYCODE_MEDIA_REWIND -> SpatialNavigationEngine.seekVideo(cinejoyWebView, -10, isRepeat)
            KeyEvent.KEYCODE_MENU -> SpatialNavigationEngine.jumpToQuickNav(cinejoyWebView, "menu") {
                showSoftKeyboard(cinejoyWebView)
            }
            KeyEvent.KEYCODE_SEARCH -> SpatialNavigationEngine.jumpToQuickNav(cinejoyWebView, "search") {
                showSoftKeyboard(cinejoyWebView)
            }
            KeyEvent.KEYCODE_BACK -> {
                if (::chromeClient.isInitialized && chromeClient.exitCustomViewIfActive()) {
                    return
                }
                SpatialNavigationEngine.handleBackKey(
                    cinejoyWebView,
                    onBlurIme = {
                        isWebInputFocused = false
                        hideSoftKeyboard(cinejoyWebView)
                    },
                    onErrorPage = { navigateBackPastErrorPage() }
                ) {
                    goBackHomeOrLeave()
                }
            }
        }
    }

    private fun enterFullscreenImmersiveMode() {
        val keepScreenOn = isWatchSurfaceActive || isOnWatchRoute() || BuildConfig.IS_TV_PLATFORM ||
            (::chromeClient.isInitialized && chromeClient.isCustomViewActive()) || exoPlayerController?.isVisible() == true
        if (keepScreenOn) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        val controller = WindowInsetsControllerCompat(window, rootContainer)
        controller.systemBarsBehavior =
            WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        controller.hide(WindowInsetsCompat.Type.systemBars())
    }

    private fun showSoftKeyboard(targetView: View) {
        val imm = getSystemService(INPUT_METHOD_SERVICE) as? InputMethodManager ?: return
        isSoftKeyboardRequested = true
        targetView.requestFocus()
        imm.showSoftInput(targetView, InputMethodManager.SHOW_IMPLICIT)
        targetView.postDelayed({
            if (!isWebViewDestroyed && isWebInputFocused && targetView.isAttachedToWindow) {
                targetView.requestFocus()
                imm.showSoftInput(targetView, InputMethodManager.SHOW_IMPLICIT)
            }
        }, 120L)
    }

    private fun hideSoftKeyboard(targetView: View) {
        isSoftKeyboardRequested = false
        val imm = getSystemService(INPUT_METHOD_SERVICE) as? InputMethodManager ?: return
        imm.hideSoftInputFromWindow(targetView.windowToken, 0)
    }

    private fun cancelPendingBackgroundPause() {
        pendingPauseRunnable?.let { mainHandler.removeCallbacks(it) }
        pendingPauseRunnable = null
    }

    override fun onStart() {
        super.onStart()
        startNetworkReturnWatch()
        cancelPendingBackgroundPause()
        if (needsWebViewRecreation && crashRecoveryCount <= MAX_WEBVIEW_CRASH_RECOVERIES) {
            needsWebViewRecreation = false
            recreateWebView(CineJoyApplication.consumeRecoveryUrl(this))
        } else if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                cinejoyWebView.setRendererPriorityPolicy(WebView.RENDERER_PRIORITY_IMPORTANT, true)
            }
            if (isForegroundPausedForBackground) {
                isForegroundPausedForBackground = false
                cinejoyWebView.resumeTimers()
                if (isWebViewPaused) {
                    isWebViewPaused = false
                    cinejoyWebView.onResume()
                }
                SpatialNavigationEngine.resumeMediaAfterForeground(cinejoyWebView)
            }
        }
        if (isInitialContentReady && !updaterScheduled && ::updater.isInitialized && !isWebViewDestroyed) {
            updaterScheduled = true
            schedulePeriodicUpdateChecks()
        }
    }

    override fun onResume() {
        super.onResume()
        if (!isWebViewDestroyed) {
            if (::cinejoyWebView.isInitialized && isWebViewPaused) {
                isWebViewPaused = false
                cinejoyWebView.onResume()
            }
            enterFullscreenImmersiveMode()
            if (!isInPictureInPictureModeCompat()) {
                applyWebPictureInPicture(false)
            }
            if (BuildConfig.IS_TV_PLATFORM && ::cinejoyWebView.isInitialized) {
                SpatialNavigationEngine.reconcileInputFocus(cinejoyWebView)
            }
            if (::updater.isInitialized) {
                updater.onHostResumed()
            }
        }
    }

    override fun onPause() {
        isWebInputFocused = false
        flushCookiesAsync()
        if (!isInPictureInPictureModeCompat()) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized && (BuildConfig.IS_TV_PLATFORM || Build.VERSION.SDK_INT < Build.VERSION_CODES.N)) {
                isWebViewPaused = true
                cinejoyWebView.onPause()
            }
        }
        super.onPause()
    }

    override fun onStop() {
        stopNetworkReturnWatch()
        isWebInputFocused = false
        flushCookiesAsync()
        updatePeriodicRunnable?.let { mainHandler.removeCallbacks(it) }
        updatePeriodicRunnable = null
        updaterScheduled = false
        if (!isInPictureInPictureModeCompat() && !isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
            applyWebPictureInPicture(false)
            pauseWebViewForBackground()
        }
        super.onStop()
    }

    private fun pauseWebViewForBackground() {
        isForegroundPausedForBackground = true
        cancelPendingBackgroundPause()
        val pauseAction = Runnable {
            pendingPauseRunnable = null
            if (!lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED) &&
                !isInPictureInPictureModeCompat() &&
                !isWebViewDestroyed &&
                ::cinejoyWebView.isInitialized
            ) {
                isWebViewPaused = true
                cinejoyWebView.onPause()
                cinejoyWebView.pauseTimers()
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    cinejoyWebView.setRendererPriorityPolicy(WebView.RENDERER_PRIORITY_WAIVED, false)
                }
            }
        }
        pendingPauseRunnable = pauseAction
        mainHandler.postDelayed(pauseAction, 150L)
        SpatialNavigationEngine.releaseMediaForBackground(cinejoyWebView, hardClear = false) {
            if (pendingPauseRunnable === pauseAction) {
                mainHandler.removeCallbacks(pauseAction)
                pauseAction.run()
            }
        }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level < ComponentCallbacks2.TRIM_MEMORY_BACKGROUND) {
            return
        }
        ResilientNetworkClient.evictIdleConnectionsIfInitialized()
        if (level >= ComponentCallbacks2.TRIM_MEMORY_COMPLETE &&
            isForegroundPausedForBackground &&
            !isInPictureInPictureModeCompat() &&
            !isWebViewDestroyed &&
            ::cinejoyWebView.isInitialized
        ) {
            try {
                cinejoyWebView.clearCache(false)
            } catch (_: Throwable) {
            }
            SpatialNavigationEngine.releaseMediaForBackground(cinejoyWebView, hardClear = true)
        }
    }

    override fun onDestroy() {
        if (pipReceiverRegistered) {
            try {
                unregisterReceiver(pipControlReceiver)
            } catch (_: Throwable) {
            }
            pipReceiverRegistered = false
        }
        try {
            activeConfirmDialog?.dismiss()
        } catch (_: Throwable) {
        }
        activeConfirmDialog = null
        cancelBlankWatchdog()
        cancelPendingBackgroundPause()
        mainHandler.removeCallbacks(splashFallbackRunnable)
        mainHandler.removeCallbacks(slowLoadRunnable)
        mainHandler.removeCallbacks(closePipRunnable)
        updatePeriodicRunnable?.let { mainHandler.removeCallbacks(it) }
        updatePeriodicRunnable = null
        updaterScheduled = false
        cancelErrorRetryTimer()
        cookieFlushExecutor.shutdownNow()
        bridgeTokenManager.invalidate()
        if (::updater.isInitialized) {
            updater.shutdown()
        }
        if (::chromeClient.isInitialized) {
            chromeClient.shutdown()
        }
        exoPlayerController?.closePlayer()
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (::cinejoyWebView.isInitialized && !isWebViewDestroyed) {
            isWebViewDestroyed = true
            if (supportsModernWebViewBridge && WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) {
                try {
                    WebViewCompat.removeWebMessageListener(cinejoyWebView, "__cinejoyBridge")
                } catch (_: Throwable) {
                }
            } else {
                cinejoyWebView.removeJavascriptInterface(NATIVE_BRIDGE_NAME)
            }
            rootContainer.removeView(cinejoyWebView)
            cinejoyWebView.stopLoading()
            cinejoyWebView.webChromeClient = null
            cinejoyWebView.webViewClient = WebViewClient()
            cinejoyWebView.loadUrl("about:blank")
            cinejoyWebView.removeAllViews()
            cinejoyWebView.destroy()
        }
        super.onDestroy()
    }
}
