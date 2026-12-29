package pk.cinejoy.tv

import android.app.Activity
import android.app.AlertDialog
import android.app.Dialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.net.http.SslError
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.os.SystemClock
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.webkit.ConsoleMessage
import android.webkit.CookieManager
import android.webkit.GeolocationPermissions
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView

class CineJoyWebChromeClient(
    private val context: Context,
    private val derivedUserAgent: String,
    private val fullscreenContainer: ViewGroup? = null,
    private val onFullscreenChanged: (Boolean) -> Unit = {},
    private val onFlushCookies: () -> Unit = {},
    private val onChooseFile: (ValueCallback<Array<Uri>>, Boolean) -> Boolean = { _, _ -> false },
    private val onVideoPage: (String) -> Unit = {}
) : WebChromeClient() {

    companion object {
        private const val MAX_ACTIVE_POPUPS = 3
        private const val POPUP_RATE_LIMIT_MS = 400L
    }

    private data class PopupRecord(
        val dialog: Dialog,
        val webView: WebView,
        val hostLabel: TextView,
        var isShown: Boolean = false,
        var pendingTimeout: Runnable? = null
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val activePopups = mutableListOf<PopupRecord>()
    private var lastPopupCreatedAtMs = 0L
    private var customView: View? = null
    private var customViewCallback: CustomViewCallback? = null
    private var previousFocusView: View? = null

    fun isCustomViewActive(): Boolean = customView != null

    override fun onShowFileChooser(
        webView: WebView?,
        filePathCallback: ValueCallback<Array<Uri>>?,
        fileChooserParams: FileChooserParams?
    ): Boolean {
        val callback = filePathCallback ?: return false
        return onChooseFile(callback, fileChooserParams?.mode == FileChooserParams.MODE_OPEN_MULTIPLE)
    }

    private fun extractDisplayHost(url: String?): String {
        if (url.isNullOrBlank() || url == "about:blank") {
            return "External page"
        }
        return try {
            Uri.parse(url).host?.takeIf { it.isNotBlank() } ?: "External page"
        } catch (_: Throwable) {
            "External page"
        }
    }

    private fun showJsDialog(
        titleHost: String,
        message: String?,
        isConfirm: Boolean,
        result: JsResult?
    ): Boolean {
        if (result == null) {
            return false
        }
        val activity = context as? Activity
        if (activity == null || activity.isFinishing || activity.isDestroyed) {
            result.cancel()
            return true
        }
        var handled = false
        val safeMsg = (message ?: "").take(600)
        val builder = AlertDialog.Builder(activity)
            .setTitle(titleHost)
            .setMessage(safeMsg)
            .setPositiveButton("OK") { _, _ ->
                if (!handled) {
                    handled = true
                    result.confirm()
                }
            }
            .setOnCancelListener {
                if (!handled) {
                    handled = true
                    result.cancel()
                }
            }
            .setOnDismissListener {
                if (!handled) {
                    handled = true
                    result.cancel()
                }
            }
        if (isConfirm) {
            builder.setNegativeButton("Cancel") { _, _ ->
                if (!handled) {
                    handled = true
                    result.cancel()
                }
            }
        }
        return try {
            builder.show()
            true
        } catch (_: Throwable) {
            if (!handled) {
                handled = true
                result.cancel()
            }
            true
        }
    }

    private fun showJsPromptDialog(
        titleHost: String,
        message: String?,
        defaultValue: String?,
        result: JsPromptResult?
    ): Boolean {
        if (result == null) {
            return false
        }
        val activity = context as? Activity
        if (activity == null || activity.isFinishing || activity.isDestroyed) {
            result.cancel()
            return true
        }
        var handled = false
        val input = EditText(activity).apply {
            setText(defaultValue ?: "")
        }
        return try {
            AlertDialog.Builder(activity)
                .setTitle(titleHost)
                .setMessage((message ?: "").take(600))
                .setView(input)
                .setPositiveButton("OK") { _, _ ->
                    if (!handled) {
                        handled = true
                        result.confirm(input.text?.toString() ?: "")
                    }
                }
                .setNegativeButton("Cancel") { _, _ ->
                    if (!handled) {
                        handled = true
                        result.cancel()
                    }
                }
                .setOnCancelListener {
                    if (!handled) {
                        handled = true
                        result.cancel()
                    }
                }
                .setOnDismissListener {
                    if (!handled) {
                        handled = true
                        result.cancel()
                    }
                }
                .show()
            true
        } catch (_: Throwable) {
            if (!handled) {
                handled = true
                result.cancel()
            }
            true
        }
    }

    override fun onShowCustomView(view: View?, callback: CustomViewCallback?) {
        val host = fullscreenContainer
        if (view == null || host == null) {
            callback?.onCustomViewHidden()
            return
        }
        if (customView != null) {
            onHideCustomView()
        }
        previousFocusView = (context as? Activity)?.currentFocus
        customView = view
        customViewCallback = callback
        view.setBackgroundColor(Color.BLACK)
        view.isFocusable = true
        view.isFocusableInTouchMode = true
        host.addView(
            view,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        )
        view.requestFocus()
        onFullscreenChanged(true)
    }

    override fun onHideCustomView() {
        val view = customView
        val callback = customViewCallback
        if (view == null && callback == null) {
            return
        }
        customView = null
        customViewCallback = null
        if (view != null) {
            try {
                (view.parent as? ViewGroup)?.removeView(view)
            } catch (_: Throwable) {
            }
        }
        try {
            callback?.onCustomViewHidden()
        } catch (_: Throwable) {
        }
        val prevFocus = previousFocusView
        previousFocusView = null
        try {
            if (prevFocus != null && prevFocus.isAttachedToWindow) {
                prevFocus.requestFocus()
            }
        } catch (_: Throwable) {
        }
        onFullscreenChanged(false)
    }

    fun exitCustomViewIfActive(): Boolean {
        if (customView == null) {
            return false
        }
        onHideCustomView()
        return true
    }

    private val defaultPosterBitmap: Bitmap by lazy {
        Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888).apply {
            eraseColor(Color.BLACK)
        }
    }

    override fun getDefaultVideoPoster(): Bitmap = defaultPosterBitmap

    override fun onCreateWindow(
        view: WebView?,
        isDialog: Boolean,
        isUserGesture: Boolean,
        resultMsg: Message?
    ): Boolean {
        val hostActivity = context as? Activity
        if (hostActivity != null && (hostActivity.isFinishing || hostActivity.isDestroyed)) {
            return false
        }
        if (!isUserGesture) {
            return false
        }
        val nowElapsed = SystemClock.elapsedRealtime()
        if (nowElapsed - lastPopupCreatedAtMs < POPUP_RATE_LIMIT_MS) {
            return false
        }
        if (activePopups.size >= MAX_ACTIVE_POPUPS) {
            return false
        }
        val transport = resultMsg?.obj as? WebView.WebViewTransport ?: return false
        val hitUrl = view?.hitTestResult?.extra
        val videoPage = AdBlockerFilter.youTubeVideoPage(hitUrl)
        if (videoPage != null) {
            lastPopupCreatedAtMs = nowElapsed
            onVideoPage(videoPage)
            return false
        }
        if (!hitUrl.isNullOrBlank() && hitUrl != "about:blank") {
            if (!AdBlockerFilter.isAllowedNavigationUrl(hitUrl, isMainFrame = true)) {
                return false
            }
        }

        val popupWebView = WebView(context).apply {
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                0,
                1f
            )
            setBackgroundColor(Color.rgb(5, 5, 5))
            settings.javaScriptEnabled = true
            settings.domStorageEnabled = true
            settings.databaseEnabled = false
            settings.setGeolocationEnabled(false)
            settings.userAgentString = derivedUserAgent
            settings.mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            settings.allowFileAccess = false
            settings.allowContentAccess = false
            @Suppress("DEPRECATION")
            settings.allowFileAccessFromFileURLs = false
            @Suppress("DEPRECATION")
            settings.allowUniversalAccessFromFileURLs = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                settings.safeBrowsingEnabled = true
            }
            settings.setSupportMultipleWindows(false)
            settings.javaScriptCanOpenWindowsAutomatically = false
        }

        try {
            val cm = CookieManager.getInstance()
            cm.setAcceptCookie(true)
            cm.setAcceptThirdPartyCookies(popupWebView, false)
        } catch (_: Throwable) {
        }

        val density = context.resources.displayMetrics.density
        val padH = (12f * density).toInt()
        val padV = (8f * density).toInt()
        val headerBar = LinearLayout(context).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(Color.rgb(20, 20, 26))
            setPadding(padH, padV, padH, padV)
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }
        val hostLabel = TextView(context).apply {
            text = extractDisplayHost(hitUrl)
            setTextColor(Color.rgb(228, 232, 238))
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            layoutParams = LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f)
        }
        val closeButton = Button(context).apply {
            text = "Close"
            isAllCaps = false
            setTextColor(Color.WHITE)
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setBackgroundColor(Color.rgb(42, 44, 54))
            setPadding(padH, (4f * density).toInt(), padH, (4f * density).toInt())
            isFocusable = true
        }
        headerBar.addView(hostLabel)
        headerBar.addView(closeButton)

        val container = LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(5, 5, 5))
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        }
        container.addView(headerBar)
        container.addView(popupWebView)

        val dialog = Dialog(context, android.R.style.Theme_Black_NoTitleBar_Fullscreen)
        dialog.setContentView(container)
        val record = PopupRecord(dialog, popupWebView, hostLabel)
        closeButton.setOnClickListener {
            closePopupRecord(record)
        }
        dialog.setOnDismissListener {
            onFlushCookies()
            removeAndDestroyPopupRecord(record)
        }

        popupWebView.webViewClient = object : WebViewClient() {
            override fun shouldInterceptRequest(
                popup: WebView?,
                request: WebResourceRequest?
            ): WebResourceResponse? {
                val uri = request?.url
                if (uri != null) {
                    if (AdBlockerFilter.isBlocked(uri)) {
                        if (request.isForMainFrame) {
                            mainHandler.post { closePopupRecord(record) }
                        }
                        return AdBlockerFilter.createEmptyResponse()
                    }
                    if (AdBlockerFilter.isSubframeDocumentRequest(request.isForMainFrame, request.requestHeaders) &&
                        !AdBlockerFilter.isAllowedNavigationUrl(uri.toString(), isMainFrame = false)
                    ) {
                        return AdBlockerFilter.createEmptyResponse()
                    }
                    val uriStr = uri.toString()
                    if (request.isForMainFrame && uriStr != "about:blank" &&
                        !AdBlockerFilter.isAllowedNavigationUrl(uriStr, isMainFrame = true)
                    ) {
                        mainHandler.post { closePopupRecord(record) }
                        return AdBlockerFilter.createEmptyResponse()
                    }
                }
                return super.shouldInterceptRequest(popup, request)
            }

            override fun shouldOverrideUrlLoading(
                popup: WebView?,
                request: WebResourceRequest?
            ): Boolean {
                val uri = request?.url ?: return true
                val urlStr = uri.toString()
                val isMain = request.isForMainFrame
                if (!AdBlockerFilter.isAllowedNavigationUrl(urlStr, isMainFrame = isMain)) {
                    if (isMain) {
                        popup?.stopLoading()
                        closePopupRecord(record)
                    }
                    return true
                }
                if (isMain && urlStr != "about:blank") {
                    showPopupIfPending(record, urlStr)
                }
                return false
            }

            @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
            override fun shouldOverrideUrlLoading(popup: WebView?, url: String?): Boolean {
                if (url.isNullOrBlank()) {
                    return true
                }
                if (!AdBlockerFilter.isAllowedNavigationUrl(url, isMainFrame = true)) {
                    popup?.stopLoading()
                    closePopupRecord(record)
                    return true
                }
                if (url != "about:blank") {
                    showPopupIfPending(record, url)
                }
                return false
            }

            override fun onPageStarted(popup: WebView?, url: String?, favicon: Bitmap?) {
                super.onPageStarted(popup, url, favicon)
                if (!url.isNullOrBlank() && url != "about:blank") {
                    if (!AdBlockerFilter.isAllowedNavigationUrl(url, isMainFrame = true)) {
                        popup?.stopLoading()
                        closePopupRecord(record)
                        return
                    }
                    showPopupIfPending(record, url)
                }
                hostLabel.text = extractDisplayHost(url)
            }

            override fun doUpdateVisitedHistory(popup: WebView?, url: String?, isReload: Boolean) {
                super.doUpdateVisitedHistory(popup, url, isReload)
                hostLabel.text = extractDisplayHost(url)
            }

            override fun onReceivedSslError(
                popup: WebView?,
                handler: SslErrorHandler?,
                error: SslError?
            ) {
                handler?.cancel()
                if (CineJoyWebViewClient.shouldReportSslErrorAsFatal(error?.url, popup?.url)) {
                    closePopupRecord(record)
                }
            }

            override fun onRenderProcessGone(
                view: WebView?,
                detail: RenderProcessGoneDetail?
            ): Boolean {
                closePopupRecord(record)
                return true
            }

            override fun onPageFinished(popup: WebView?, url: String?) {
                super.onPageFinished(popup, url)
                hostLabel.text = extractDisplayHost(url)
                onFlushCookies()
            }
        }

        popupWebView.webChromeClient = object : WebChromeClient() {
            override fun onCloseWindow(window: WebView?) {
                closePopupRecord(record)
            }

            override fun onJsAlert(
                view: WebView?,
                url: String?,
                message: String?,
                result: JsResult?
            ): Boolean {
                return showJsDialog(extractDisplayHost(url ?: view?.url), message, isConfirm = false, result = result)
            }

            override fun onJsConfirm(
                view: WebView?,
                url: String?,
                message: String?,
                result: JsResult?
            ): Boolean {
                return showJsDialog(extractDisplayHost(url ?: view?.url), message, isConfirm = true, result = result)
            }

            override fun onJsPrompt(
                view: WebView?,
                url: String?,
                message: String?,
                defaultValue: String?,
                result: JsPromptResult?
            ): Boolean {
                return showJsPromptDialog(extractDisplayHost(url ?: view?.url), message, defaultValue, result)
            }

            override fun onPermissionRequest(request: PermissionRequest?) {
                try {
                    request?.deny()
                } catch (_: Throwable) {
                }
            }

            override fun onGeolocationPermissionsShowPrompt(
                origin: String?,
                callback: GeolocationPermissions.Callback?
            ) {
                callback?.invoke(origin, false, false)
            }
        }

        if (hostActivity != null && (hostActivity.isFinishing || hostActivity.isDestroyed)) {
            popupWebView.destroy()
            return false
        }

        lastPopupCreatedAtMs = nowElapsed
        activePopups.add(record)
        if (!hitUrl.isNullOrBlank() && hitUrl != "about:blank" &&
            AdBlockerFilter.isAllowedNavigationUrl(hitUrl, isMainFrame = true)
        ) {
            if (!showPopupIfPending(record, hitUrl)) {
                return false
            }
        } else {
            val timeoutTask = Runnable {
                if (!record.isShown && activePopups.contains(record)) {
                    closePopupRecord(record)
                }
            }
            record.pendingTimeout = timeoutTask
            mainHandler.postDelayed(timeoutTask, 5_000L)
        }

        transport.webView = popupWebView
        resultMsg.sendToTarget()
        return true
    }

    private fun showPopupIfPending(record: PopupRecord, url: String): Boolean {
        if (!activePopups.contains(record)) {
            return false
        }
        record.pendingTimeout?.let { mainHandler.removeCallbacks(it) }
        record.pendingTimeout = null
        record.hostLabel.text = extractDisplayHost(url)
        if (record.isShown) {
            return true
        }
        val hostActivity = context as? Activity
        if (hostActivity != null && (hostActivity.isFinishing || hostActivity.isDestroyed)) {
            closePopupRecord(record)
            return false
        }
        return try {
            record.isShown = true
            record.dialog.show()
            true
        } catch (_: Throwable) {
            record.isShown = false
            closePopupRecord(record)
            false
        }
    }

    private fun closePopupRecord(record: PopupRecord) {
        record.pendingTimeout?.let { mainHandler.removeCallbacks(it) }
        record.pendingTimeout = null
        try {
            if (record.dialog.isShowing) {
                record.dialog.dismiss()
            }
        } catch (_: Throwable) {
        }
        removeAndDestroyPopupRecord(record)
    }

    private fun removeAndDestroyPopupRecord(record: PopupRecord) {
        record.pendingTimeout?.let { mainHandler.removeCallbacks(it) }
        record.pendingTimeout = null
        if (!activePopups.remove(record)) {
            return
        }
        destroyPopupWebView(record.webView)
    }

    fun dismissPopup() {
        val snapshot = activePopups.toList()
        for (record in snapshot) {
            closePopupRecord(record)
        }
    }

    fun shutdown() {
        exitCustomViewIfActive()
        dismissPopup()
    }

    private fun destroyPopupWebView(popup: WebView) {
        try {
            popup.stopLoading()
            popup.webChromeClient = null
            popup.webViewClient = WebViewClient()
            popup.loadUrl("about:blank")
            (popup.parent as? ViewGroup)?.removeView(popup)
            popup.removeAllViews()
            popup.destroy()
        } catch (_: Throwable) {
        }
    }

    override fun onJsAlert(
        view: WebView?,
        url: String?,
        message: String?,
        result: JsResult?
    ): Boolean {
        return showJsDialog(extractDisplayHost(url ?: view?.url), message, isConfirm = false, result = result)
    }

    override fun onJsConfirm(
        view: WebView?,
        url: String?,
        message: String?,
        result: JsResult?
    ): Boolean {
        return showJsDialog(extractDisplayHost(url ?: view?.url), message, isConfirm = true, result = result)
    }

    override fun onJsPrompt(
        view: WebView?,
        url: String?,
        message: String?,
        defaultValue: String?,
        result: JsPromptResult?
    ): Boolean {
        return showJsPromptDialog(extractDisplayHost(url ?: view?.url), message, defaultValue, result)
    }

    override fun onPermissionRequest(request: PermissionRequest?) {
        if (request == null) {
            return
        }
        val originUrl = request.origin?.toString()
        val wantsProtectedMedia = request.resources?.contains(PermissionRequest.RESOURCE_PROTECTED_MEDIA_ID) == true
        if (wantsProtectedMedia && AdBlockerFilter.isCineJoyHttpsUrl(originUrl)) {
            try {
                request.grant(arrayOf(PermissionRequest.RESOURCE_PROTECTED_MEDIA_ID))
                return
            } catch (_: Throwable) {
            }
        }
        try {
            request.deny()
        } catch (_: Throwable) {
        }
    }

    override fun onGeolocationPermissionsShowPrompt(
        origin: String?,
        callback: GeolocationPermissions.Callback?
    ) {
        callback?.invoke(origin, false, false)
    }

    override fun onConsoleMessage(consoleMessage: ConsoleMessage?): Boolean {
        return true
    }
}
