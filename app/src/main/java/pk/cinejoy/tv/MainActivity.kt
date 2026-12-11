package pk.cinejoy.tv

import android.app.PictureInPictureParams
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Rational
import android.view.Gravity
import android.view.InputDevice
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import android.webkit.CookieManager
import android.webkit.JavascriptInterface
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.activity.OnBackPressedCallback
import androidx.annotation.OptIn
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.core.view.ViewCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import kotlin.math.min

@OptIn(UnstableApi::class)
class MainActivity : AppCompatActivity() {

    companion object {
        private const val NATIVE_BRIDGE_NAME = "__cinejoyNative"
        private const val SPLASH_FALLBACK_TIMEOUT_MS = 3500L
        private const val MAX_WEBVIEW_CRASH_RECOVERIES = 3
        private const val CRASH_WINDOW_MS = 30_000L
        private const val BLANK_WATCHDOG_DELAY_MS = 12_000L
        private const val BLANK_PAGE_JS = "(function(){try{if(!document.body)return \"ready\";var t=(document.body.innerText||document.body.textContent||\"\").replace(/^\\s+|\\s+$/g,\"\");if(t)return \"ready\";if(document.querySelector(\"video, iframe, canvas, img, svg\"))return \"ready\";return \"blank\";}catch(e){return \"ready\";}})()"

        fun deriveUserAgent(defaultUa: String, isTvPlatform: Boolean): String {
            var ua = defaultUa.replace("; wv", "")
            if (isTvPlatform) {
                ua = ua.replace(Regex("\\s+Mobile\\b"), "")
            }
            return ua.replace(Regex("\\s{2,}"), " ").trim()
        }
    }

    private lateinit var rootContainer: FrameLayout
    private lateinit var cinejoyWebView: WebView
    private lateinit var nativePlayerView: PlayerView
    private lateinit var nativeFitToggleButton: Button
    private lateinit var errorOverlay: LinearLayout
    private lateinit var errorMessageText: TextView
    private lateinit var errorRetryStatusText: TextView
    private lateinit var errorRetryButton: Button
    private lateinit var exoPlayerController: CineJoyExoPlayerController
    private lateinit var chromeClient: CineJoyWebChromeClient
    private lateinit var updater: GitHubUpdater
    private lateinit var derivedUserAgent: String

    private var splashOverlayView: FrameLayout? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var isWebViewDestroyed = false
    private var isWatchSurfaceTransparent = false
    private var isInitialContentReady = false
    private var isForegroundPausedForBackground = false
    private var isWebVideoPlaying = false
    private var isWebInputFocused = false
    private var hoverStep = 0
    private var lastMouseHoverPulseMs = 0L
    private var failedNavAttempts = 0
    private var lastFailedUrl: String = CineJoyApplication.HOME_URL
    private var errorRetryRunnable: Runnable? = null
    private var crashRecoveryCount = 0
    private var crashWindowStartMs = 0L
    private var blankWatchdogRunnable: Runnable? = null
    private var blankWatchdogGeneration = 0L
    private var blankReloadAttemptedUrl: String? = null
    private var pendingUpdateBannerJson: String? = null
    private var updatePeriodicRunnable: Runnable? = null
    private var updaterScheduled = false
    private var needsWebViewRecreation = false
    private val bridgeTokenManager = BridgeTokenManager()
    private val cookieFlushExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "CineJoyCookieFlush").apply {
            isDaemon = true
        }
    }
    private val splashFallbackRunnable = Runnable { markInitialContentReady() }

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

    private inner class CineJoyNativeBridge {
        @JavascriptInterface
        fun releaseVideoOverlay(token: String?) {
            runIfTrustedOrigin(token) {
                isWebVideoPlaying = false
            }
        }

        @JavascriptInterface
        fun setWatchSurfaceTransparent(token: String?, transparent: Boolean) {
            runIfTrustedOrigin(token) {
                this@MainActivity.setWatchSurfaceTransparent(transparent)
            }
        }

        @JavascriptInterface
        fun setWebVideoPlaying(token: String?, playing: Boolean) {
            runIfTrustedOrigin(token) {
                isWebVideoPlaying = playing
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
                if (::exoPlayerController.isInitialized) {
                    exoPlayerController.applyFitMode(mode)
                }
            }
        }

        @JavascriptInterface
        fun onWebContentRendered(token: String?) {
            runIfTrustedOrigin(token) {
                this@MainActivity.cancelBlankWatchdog()
                this@MainActivity.blankReloadAttemptedUrl = null
                this@MainActivity.markInitialContentReady()
                syncNativeAutoUpdateStateToWeb()
                pushUpdateBannerIfReady()
            }
        }

        @JavascriptInterface
        fun applyUpdateNow(token: String?) {
            runIfTrustedOrigin(token) {
                if (!isFinishing && !isDestroyed && ::updater.isInitialized) {
                    updater.applyUpdateNowAsync()
                }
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
        }

        @JavascriptInterface
        fun checkForUpdatesNow(token: String?) {
            runIfTrustedOrigin(token) {
                if (isWebViewDestroyed || !::updater.isInitialized) {
                    return@runIfTrustedOrigin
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
                    val currentUrl = cinejoyWebView.url ?: return@checkForUpdateDetailedAsync
                    if (!AdBlockerFilter.isCineJoyHttpsUrl(currentUrl)) {
                        return@checkForUpdateDetailedAsync
                    }
                    SpatialNavigationEngine.deliverUpdateCheckResult(cinejoyWebView, result.toResultJson())
                }
            }
        }

        @JavascriptInterface
        fun openNativePlayer(token: String?, streamUrl: String?, headersJson: String?, startPositionMs: Long) {
            runIfTrustedOrigin(token) {
                if (streamUrl.isNullOrBlank() || !AdBlockerFilter.isAllowedMediaUrl(streamUrl)) {
                    return@runIfTrustedOrigin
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
                if (::exoPlayerController.isInitialized) {
                    exoPlayerController.openStream(streamUrl, safeHeaders, startPositionMs)
                }
            }
        }

        @JavascriptInterface
        fun pulseMouseHover(token: String?) {
            runIfTrustedOrigin(token) {
                val nowElapsed = SystemClock.elapsedRealtime()
                if (nowElapsed - lastMouseHoverPulseMs < 100L) {
                    return@runIfTrustedOrigin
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
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val splashScreen = installSplashScreen()
        super.onCreate(savedInstanceState)

        configureDisplayCutoutMode()

        splashScreen.setKeepOnScreenCondition {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !isInitialContentReady
        }
        splashScreen.setOnExitAnimationListener { splashViewProvider ->
            splashViewProvider.view.animate()
                .alpha(0f)
                .setDuration(220L)
                .withEndAction {
                    splashViewProvider.remove()
                }
                .start()
        }
        mainHandler.postDelayed(splashFallbackRunnable, SPLASH_FALLBACK_TIMEOUT_MS)

        setContentView(R.layout.activity_main)

        rootContainer = findViewById(R.id.rootContainer)
        cinejoyWebView = findViewById(R.id.cinejoyWebView)
        nativePlayerView = findViewById(R.id.nativePlayerView)
        nativeFitToggleButton = findViewById(R.id.nativeFitToggleButton)
        errorOverlay = findViewById(R.id.errorOverlay)
        errorMessageText = findViewById(R.id.errorMessageText)
        errorRetryStatusText = findViewById(R.id.errorRetryStatusText)
        errorRetryButton = findViewById(R.id.errorRetryButton)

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
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            attachBrandedSplashOverlay(opaqueDark)
        }

        val defaultUa = try {
            WebSettings.getDefaultUserAgent(this)
        } catch (_: Throwable) {
            "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
        }
        derivedUserAgent = deriveUserAgent(defaultUa, BuildConfig.IS_TV_PLATFORM)

        exoPlayerController = CineJoyExoPlayerController(
            activity = this,
            playerView = nativePlayerView,
            fitToggleButton = nativeFitToggleButton,
            isInPipProvider = { isInPictureInPictureModeCompat() },
            onStateChanged = { nativeActive ->
                if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
                    cinejoyWebView.visibility = if (nativeActive) View.GONE else View.VISIBLE
                }
                syncOrientationForRoute(nativeActive || isOnWatchRoute())
                enterFullscreenImmersiveMode()
            }
        )
        lifecycle.addObserver(exoPlayerController)

        attachWebViewComponents(cinejoyWebView)

        if (BuildConfig.IS_TV_PLATFORM) {
            configurePreferred4kDisplayMode()
        }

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
                        finish()
                        return
                    }
                    if (::chromeClient.isInitialized && chromeClient.exitCustomViewIfActive()) {
                        return
                    }
                    if (::exoPlayerController.isInitialized && exoPlayerController.isVisible()) {
                        exoPlayerController.handleKeyEvent(KeyEvent.KEYCODE_BACK)
                        return
                    }
                    if (!isWebViewDestroyed && ::cinejoyWebView.isInitialized && cinejoyWebView.canGoBack()) {
                        SpatialNavigationEngine.navigateBackCleanly(cinejoyWebView)
                    } else {
                        finish()
                    }
                }
            })
        }

        val initialUrl = CineJoyApplication.consumeRecoveryUrl(this)
        syncOrientationForRoute(initialUrl.contains("/watch/"))
        enterFullscreenImmersiveMode()
        cinejoyWebView.loadUrl(initialUrl)
    }

    private fun runUpdateCheck() {
        if (isWebViewDestroyed || !::updater.isInitialized || !updater.isAutoUpdateEnabled()) {
            return
        }
        updater.checkForUpdateAsync { info ->
            if (!::updater.isInitialized) {
                return@checkForUpdateAsync
            }
            pendingUpdateBannerJson = info.toBannerJson()
            pushUpdateBannerIfReady()
        }
    }

    private fun schedulePeriodicUpdateChecks() {
        updatePeriodicRunnable?.let { mainHandler.removeCallbacks(it) }
        val runnable = object : Runnable {
            override fun run() {
                if (isWebViewDestroyed) {
                    return
                }
                runUpdateCheck()
                mainHandler.postDelayed(this, GitHubUpdater.UPDATE_CHECK_INTERVAL_MS)
            }
        }
        updatePeriodicRunnable = runnable
        mainHandler.postDelayed(runnable, GitHubUpdater.UPDATE_INITIAL_CHECK_DELAY_MS)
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
        configureWebViewEngine(targetWebView)

        chromeClient = CineJoyWebChromeClient(
            context = this,
            derivedUserAgent = derivedUserAgent,
            fullscreenContainer = rootContainer,
            onFullscreenChanged = { _ ->
                enterFullscreenImmersiveMode()
            }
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
                setWatchSurfaceTransparent(onWatch)
                syncOrientationForRoute(onWatch || exoPlayerController.isVisible())
                val token = if (AdBlockerFilter.isCineJoyHttpsUrl(url)) {
                    bridgeTokenManager.rotateToken(url)
                } else {
                    bridgeTokenManager.invalidate()
                    null
                }
                SpatialNavigationEngine.applyNetworkAndPresets(webView, token)
            },
            onLoadError = { message, failedUrl ->
                markInitialContentReady()
                showNativeErrorOverlay(message, failedUrl)
            },
            onPageReady = { webView, url ->
                hideErrorOverlay()
                failedNavAttempts = 0
                crashRecoveryCount = 0
                isWebInputFocused = false
                val onWatch = url.contains("/watch/")
                setWatchSurfaceTransparent(onWatch)
                syncOrientationForRoute(onWatch || exoPlayerController.isVisible())
                val token = if (AdBlockerFilter.isCineJoyHttpsUrl(url)) {
                    bridgeTokenManager.ensureToken(url)
                } else {
                    bridgeTokenManager.invalidate()
                    null
                }
                SpatialNavigationEngine.injectIntoWebView(webView, token) {
                    syncNativeAutoUpdateStateToWeb()
                    pushUpdateBannerIfReady()
                }
                flushCookiesAsync()
                scheduleBlankWatchdog(url)
            },
            onRouteChanged = { webView, url ->
                cancelBlankWatchdog()
                isWebInputFocused = false
                val onWatch = url.contains("/watch/")
                setWatchSurfaceTransparent(onWatch)
                syncOrientationForRoute(onWatch || exoPlayerController.isVisible())
                if (!onWatch) {
                    isWebVideoPlaying = false
                }
                if (AdBlockerFilter.isCineJoyHttpsUrl(url)) {
                    SpatialNavigationEngine.syncBridgeTokens(webView, bridgeTokenManager.ensureToken(url))
                } else {
                    bridgeTokenManager.invalidate()
                }
                SpatialNavigationEngine.refreshMap(webView)
                pushUpdateBannerIfReady()
            },
            onRenderProcessCrashed = {
                recoverFromWebViewCrash()
            }
        )
        targetWebView.webChromeClient = chromeClient
    }

    private fun cancelBlankWatchdog() {
        blankWatchdogRunnable?.let { mainHandler.removeCallbacks(it) }
        blankWatchdogRunnable = null
        blankWatchdogGeneration++
    }

    private fun isNativePlayerVisibleForWatchdog(): Boolean {
        return ::exoPlayerController.isInitialized && exoPlayerController.isVisible()
    }

    private fun isErrorOverlayVisibleForWatchdog(): Boolean {
        return ::errorOverlay.isInitialized && errorOverlay.visibility == View.VISIBLE
    }

    private fun scheduleBlankWatchdog(url: String) {
        cancelBlankWatchdog()
        if (url.isBlank() || url == "about:blank" || url.contains("/watch/")) {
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
                try {
                    CookieManager.getInstance().flush()
                } catch (_: Throwable) {
                }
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
        if (isWebViewDestroyed || !::cinejoyWebView.isInitialized || !::updater.isInitialized || updater.isAutoUpdateEnabled()) {
            return
        }
        val currentUrl = cinejoyWebView.url ?: return
        if (!AdBlockerFilter.isCineJoyHttpsUrl(currentUrl)) {
            return
        }
        SpatialNavigationEngine.syncNativeAutoUpdateState(cinejoyWebView, false)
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
            if (needsWebViewRecreation || !autoRetry) {
                errorRetryStatusText.text = "Press Retry Now to reload"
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
        }
    }

    private fun retryFailedNavigationNow() {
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

    private fun recoverFromWebViewCrash() {
        runOnUiThread {
            if (isDestroyed || isFinishing || !::rootContainer.isInitialized) {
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
                showNativeErrorOverlay("The page renderer stopped repeatedly. Press Retry Now to reload.", CineJoyApplication.HOME_URL)
                return@runOnUiThread
            }
            recreateWebView(CineJoyApplication.consumeRecoveryUrl(this))
        }
    }

    private fun recreateWebView(urlToLoad: String) {
        bridgeTokenManager.invalidate()
        if (::chromeClient.isInitialized) {
            chromeClient.shutdown()
        }
        val oldWebView = cinejoyWebView
        try {
            oldWebView.removeJavascriptInterface(NATIVE_BRIDGE_NAME)
            rootContainer.removeView(oldWebView)
            oldWebView.stopLoading()
            oldWebView.webChromeClient = null
            oldWebView.webViewClient = WebViewClient()
            oldWebView.removeAllViews()
            oldWebView.destroy()
        } catch (_: Throwable) {
        }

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
        rootContainer.addView(freshWebView, 0)
        isWatchSurfaceTransparent = false
        isWebVideoPlaying = false
        isWebInputFocused = false
        attachWebViewComponents(freshWebView)
        freshWebView.loadUrl(urlToLoad)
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

    private fun markInitialContentReady() {
        val complete = {
            if (!isInitialContentReady) {
                isInitialContentReady = true
                mainHandler.removeCallbacks(splashFallbackRunnable)
                if (!updaterScheduled && ::updater.isInitialized && !isWebViewDestroyed) {
                    updaterScheduled = true
                    schedulePeriodicUpdateChecks()
                }
                if (!isWatchSurfaceTransparent) {
                    window.setBackgroundDrawable(ColorDrawable(Color.rgb(5, 5, 5)))
                }
                val overlay = splashOverlayView
                if (overlay != null) {
                    splashOverlayView = null
                    overlay.animate()
                        .alpha(0f)
                        .setDuration(220L)
                        .withEndAction {
                            if (::rootContainer.isInitialized) {
                                rootContainer.removeView(overlay)
                            }
                        }
                        .start()
                }
            }
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            complete()
        } else {
            runOnUiThread(complete)
        }
    }

    private fun setWatchSurfaceTransparent(transparent: Boolean) {
        val applyBlock = {
            if (!isWebViewDestroyed && ::rootContainer.isInitialized && ::cinejoyWebView.isInitialized) {
                if (isWatchSurfaceTransparent != transparent) {
                    isWatchSurfaceTransparent = transparent
                    if (transparent) {
                        window.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
                        rootContainer.setBackgroundColor(Color.TRANSPARENT)
                        cinejoyWebView.setBackgroundColor(Color.TRANSPARENT)
                    } else {
                        val opaqueDark = Color.rgb(5, 5, 5)
                        window.setBackgroundDrawable(ColorDrawable(opaqueDark))
                        rootContainer.setBackgroundColor(opaqueDark)
                        cinejoyWebView.setBackgroundColor(opaqueDark)
                    }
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

    private fun configurePreferred4kDisplayMode() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return
        }
        val activeDisplay = ContextCompat.getDisplayOrDefault(this)
        val modes = activeDisplay.supportedModes
        if (modes.isEmpty()) {
            return
        }

        var bestMode = modes[0]
        var bestPixels = bestMode.physicalWidth.toLong() * bestMode.physicalHeight.toLong()
        for (mode in modes) {
            val pixels = mode.physicalWidth.toLong() * mode.physicalHeight.toLong()
            val betterResolution = pixels > bestPixels
            val sameResBetterRefresh = pixels == bestPixels &&
                ((mode.refreshRate >= 59.0f && bestMode.refreshRate < 59.0f) ||
                    (mode.refreshRate >= 59.0f && bestMode.refreshRate >= 59.0f && mode.refreshRate > bestMode.refreshRate))
            if (betterResolution || sameResBetterRefresh) {
                bestMode = mode
                bestPixels = pixels
            }
        }

        val params = window.attributes
        params.preferredDisplayModeId = bestMode.modeId
        window.attributes = params
    }

    private fun configureWebViewEngine(targetWebView: WebView) {
        val settings = targetWebView.settings
        settings.javaScriptEnabled = true
        settings.domStorageEnabled = true
        settings.mediaPlaybackRequiresUserGesture = false
        settings.userAgentString = derivedUserAgent
        settings.loadWithOverviewMode = true
        settings.useWideViewPort = true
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
            cookieManager.setAcceptThirdPartyCookies(targetWebView, true)
        } catch (_: Throwable) {
        }

        targetWebView.addJavascriptInterface(CineJoyNativeBridge(), NATIVE_BRIDGE_NAME)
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

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (BuildConfig.IS_TV_PLATFORM || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
            return
        }
        val shouldPip = exoPlayerController.isPlaying() || (isOnWatchRoute() && isWebVideoPlaying)
        if (shouldPip) {
            try {
                val params = PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(16, 9))
                    .build()
                enterPictureInPictureMode(params)
            } catch (_: Throwable) {
            }
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (!isInPictureInPictureMode && !isWebViewDestroyed) {
            enterFullscreenImmersiveMode()
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (isWebViewDestroyed || !::cinejoyWebView.isInitialized) {
            return super.dispatchKeyEvent(event)
        }
        val keyCode = event.keyCode
        val action = event.action

        if (::errorOverlay.isInitialized && errorOverlay.visibility == View.VISIBLE) {
            if (keyCode == KeyEvent.KEYCODE_BACK && action == KeyEvent.ACTION_DOWN) {
                finish()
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

        if (::exoPlayerController.isInitialized && exoPlayerController.isVisible()) {
            if (isHandledRemoteKey(keyCode)) {
                if (action == KeyEvent.ACTION_DOWN) {
                    exoPlayerController.handleKeyEvent(keyCode)
                }
                return true
            }
            return super.dispatchKeyEvent(event)
        }

        if (!BuildConfig.IS_TV_PLATFORM) {
            return super.dispatchKeyEvent(event)
        }

        if (isWebInputFocused && !isHandledRemoteKey(keyCode)) {
            return super.dispatchKeyEvent(event)
        }

        if (isWebInputFocused && (keyCode == KeyEvent.KEYCODE_DPAD_LEFT || keyCode == KeyEvent.KEYCODE_DPAD_RIGHT)) {
            return super.dispatchKeyEvent(event)
        }

        if (isHandledRemoteKey(keyCode)) {
            if (action == KeyEvent.ACTION_DOWN) {
                val shouldDispatch = isRepeatableRemoteKey(keyCode) || event.repeatCount == 0
                if (shouldDispatch) {
                    handleRemoteKeyDown(keyCode)
                }
            }
            return true
        }

        return super.dispatchKeyEvent(event)
    }

    private fun isRepeatableRemoteKey(keyCode: Int): Boolean {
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
            KeyEvent.KEYCODE_BACK -> true
            else -> false
        }
    }

    private fun handleRemoteKeyDown(keyCode: Int) {
        when (keyCode) {
            KeyEvent.KEYCODE_DPAD_UP -> SpatialNavigationEngine.moveFocus(cinejoyWebView, "up")
            KeyEvent.KEYCODE_DPAD_DOWN -> SpatialNavigationEngine.moveFocus(cinejoyWebView, "down")
            KeyEvent.KEYCODE_DPAD_LEFT -> SpatialNavigationEngine.moveFocus(cinejoyWebView, "left")
            KeyEvent.KEYCODE_DPAD_RIGHT -> SpatialNavigationEngine.moveFocus(cinejoyWebView, "right")
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_NUMPAD_ENTER -> SpatialNavigationEngine.activateFocusedElement(
                cinejoyWebView,
                isEnterKey = (keyCode == KeyEvent.KEYCODE_ENTER || keyCode == KeyEvent.KEYCODE_NUMPAD_ENTER),
                onShowIme = { showSoftKeyboard(cinejoyWebView) },
                onHideIme = { hideSoftKeyboard(cinejoyWebView) }
            )
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
            KeyEvent.KEYCODE_MEDIA_PLAY,
            KeyEvent.KEYCODE_MEDIA_PAUSE -> SpatialNavigationEngine.toggleVideoPlayback(cinejoyWebView)
            KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> SpatialNavigationEngine.seekVideo(cinejoyWebView, 10)
            KeyEvent.KEYCODE_MEDIA_REWIND -> SpatialNavigationEngine.seekVideo(cinejoyWebView, -10)
            KeyEvent.KEYCODE_BACK -> {
                if (::chromeClient.isInitialized && chromeClient.exitCustomViewIfActive()) {
                    return
                }
                SpatialNavigationEngine.handleBackKey(
                    cinejoyWebView,
                    onBlurIme = {
                        isWebInputFocused = false
                        hideSoftKeyboard(cinejoyWebView)
                    }
                ) {
                    if (cinejoyWebView.canGoBack()) {
                        SpatialNavigationEngine.navigateBackCleanly(cinejoyWebView)
                    } else {
                        finish()
                    }
                }
            }
        }
    }

    private fun enterFullscreenImmersiveMode() {
        if (isWatchSurfaceTransparent || isOnWatchRoute() || BuildConfig.IS_TV_PLATFORM) {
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
        targetView.requestFocus()
        imm.showSoftInput(targetView, InputMethodManager.SHOW_IMPLICIT)
        targetView.postDelayed({
            if (!isWebViewDestroyed && targetView.isAttachedToWindow) {
                targetView.requestFocus()
                imm.showSoftInput(targetView, InputMethodManager.SHOW_IMPLICIT)
            }
        }, 120L)
    }

    private fun hideSoftKeyboard(targetView: View) {
        val imm = getSystemService(INPUT_METHOD_SERVICE) as? InputMethodManager ?: return
        imm.hideSoftInputFromWindow(targetView.windowToken, 0)
    }

    override fun onStart() {
        super.onStart()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
            cinejoyWebView.setRendererPriorityPolicy(WebView.RENDERER_PRIORITY_IMPORTANT, true)
        }
        if (!isWebViewDestroyed && isForegroundPausedForBackground) {
            isForegroundPausedForBackground = false
            cinejoyWebView.resumeTimers()
            cinejoyWebView.onResume()
            SpatialNavigationEngine.resumeMediaAfterForeground(cinejoyWebView)
        }
    }

    override fun onResume() {
        super.onResume()
        if (!isWebViewDestroyed) {
            cinejoyWebView.resumeTimers()
            cinejoyWebView.onResume()
            enterFullscreenImmersiveMode()
            if (::updater.isInitialized) {
                updater.onHostResumed()
            }
        }
    }

    override fun onPause() {
        flushCookiesAsync()
        if (!isInPictureInPictureModeCompat()) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            if (!isWebViewDestroyed && (BuildConfig.IS_TV_PLATFORM || Build.VERSION.SDK_INT < Build.VERSION_CODES.N)) {
                cinejoyWebView.onPause()
            }
        }
        super.onPause()
    }

    override fun onStop() {
        flushCookiesAsync()
        if (!isInPictureInPictureModeCompat() && !isWebViewDestroyed) {
            isForegroundPausedForBackground = true
            SpatialNavigationEngine.releaseMediaForBackground(cinejoyWebView)
            cinejoyWebView.onPause()
            cinejoyWebView.pauseTimers()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                cinejoyWebView.setRendererPriorityPolicy(WebView.RENDERER_PRIORITY_WAIVED, false)
            }
        }
        super.onStop()
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= TRIM_MEMORY_RUNNING_LOW && !isWebViewDestroyed && ::cinejoyWebView.isInitialized) {
            try {
                cinejoyWebView.clearCache(false)
            } catch (_: Throwable) {
            }
            try {
                ResilientNetworkClient.okHttpClient.connectionPool.evictAll()
            } catch (_: Throwable) {
            }
        }
    }

    override fun onDestroy() {
        cancelBlankWatchdog()
        mainHandler.removeCallbacks(splashFallbackRunnable)
        updatePeriodicRunnable?.let { mainHandler.removeCallbacks(it) }
        updatePeriodicRunnable = null
        cancelErrorRetryTimer()
        cookieFlushExecutor.shutdownNow()
        bridgeTokenManager.invalidate()
        if (::updater.isInitialized) {
            updater.shutdown()
        }
        if (::chromeClient.isInitialized) {
            chromeClient.shutdown()
        }
        if (::exoPlayerController.isInitialized) {
            exoPlayerController.closePlayer()
        }
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (::cinejoyWebView.isInitialized && !isWebViewDestroyed) {
            isWebViewDestroyed = true
            cinejoyWebView.removeJavascriptInterface(NATIVE_BRIDGE_NAME)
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
