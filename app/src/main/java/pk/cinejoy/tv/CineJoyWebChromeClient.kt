package pk.cinejoy.tv

import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.net.http.SslError
import android.os.Build
import android.os.Message
import android.view.View
import android.view.ViewGroup
import android.webkit.ConsoleMessage
import android.webkit.CookieManager
import android.webkit.GeolocationPermissions
import android.webkit.PermissionRequest
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import java.util.concurrent.Executors

class CineJoyWebChromeClient(
    private val context: Context,
    private val derivedUserAgent: String,
    private val fullscreenContainer: ViewGroup? = null,
    private val onFullscreenChanged: (Boolean) -> Unit = {}
) : WebChromeClient() {

    private var activePopupDialog: Dialog? = null
    private var activePopupWebView: WebView? = null
    private var customView: View? = null
    private var customViewCallback: CustomViewCallback? = null
    private val cookieExecutor = Executors.newSingleThreadExecutor { r ->
        Thread(r, "cinejoy-popup-cookie").apply { isDaemon = true }
    }

    private fun flushCookiesAsync() {
        try {
            cookieExecutor.execute {
                try {
                    CookieManager.getInstance().flush()
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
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
        customView = view
        customViewCallback = callback
        view.setBackgroundColor(Color.BLACK)
        host.addView(
            view,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        )
        onFullscreenChanged(true)
    }

    override fun onHideCustomView() {
        val view = customView
        val callback = customViewCallback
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
        val transport = resultMsg?.obj as? WebView.WebViewTransport ?: return false
        val hitUrl = view?.hitTestResult?.extra
        if (!hitUrl.isNullOrBlank() && hitUrl != "about:blank") {
            if (!AdBlockerFilter.isAllowedNavigationUrl(hitUrl, isMainFrame = true)) {
                return false
            }
        }

        dismissPopup()

        val popupWebView = WebView(context).apply {
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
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
            cm.setAcceptThirdPartyCookies(popupWebView, true)
        } catch (_: Throwable) {
        }

        val dialog = Dialog(context, android.R.style.Theme_Black_NoTitleBar_Fullscreen)
        dialog.setContentView(popupWebView)
        dialog.setOnDismissListener {
            flushCookiesAsync()
            if (activePopupDialog === dialog) {
                destroyPopupWebView()
                activePopupDialog = null
            }
        }

        popupWebView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                popup: WebView?,
                request: WebResourceRequest?
            ): Boolean {
                val uri = request?.url ?: return true
                val isMain = request.isForMainFrame
                if (!AdBlockerFilter.isAllowedNavigationUrl(uri.toString(), isMainFrame = isMain)) {
                    if (isMain) {
                        dismissPopup()
                    }
                    return true
                }
                return false
            }

            @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
            override fun shouldOverrideUrlLoading(popup: WebView?, url: String?): Boolean {
                if (url.isNullOrBlank()) {
                    return true
                }
                if (!AdBlockerFilter.isAllowedNavigationUrl(url, isMainFrame = true)) {
                    dismissPopup()
                    return true
                }
                return false
            }

            override fun onReceivedSslError(
                popup: WebView?,
                handler: SslErrorHandler?,
                error: SslError?
            ) {
                handler?.cancel()
                if (CineJoyWebViewClient.shouldReportSslErrorAsFatal(error?.url, popup?.url)) {
                    dismissPopup()
                }
            }

            override fun onRenderProcessGone(
                view: WebView?,
                detail: RenderProcessGoneDetail?
            ): Boolean {
                dismissPopup()
                return true
            }

            override fun onPageFinished(popup: WebView?, url: String?) {
                super.onPageFinished(popup, url)
                flushCookiesAsync()
            }
        }

        popupWebView.webChromeClient = object : WebChromeClient() {
            override fun onCloseWindow(window: WebView?) {
                dismissPopup()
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

        activePopupWebView = popupWebView
        activePopupDialog = dialog
        try {
            dialog.show()
        } catch (_: Throwable) {
            dismissPopup()
            return false
        }

        transport.webView = popupWebView
        resultMsg.sendToTarget()
        return true
    }

    fun dismissPopup() {
        val dlg = activePopupDialog
        activePopupDialog = null
        try {
            if (dlg != null && dlg.isShowing) {
                dlg.dismiss()
            }
        } catch (_: Throwable) {
        }
        destroyPopupWebView()
    }

    fun shutdown() {
        exitCustomViewIfActive()
        dismissPopup()
        cookieExecutor.shutdownNow()
    }

    private fun destroyPopupWebView() {
        val popup = activePopupWebView ?: return
        activePopupWebView = null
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

    override fun onPermissionRequest(request: PermissionRequest?) {
        if (request == null) {
            return
        }
        val originUrl = request.origin?.toString()
        val wantsProtectedMedia = request.resources?.contains(PermissionRequest.RESOURCE_PROTECTED_MEDIA_ID) == true
        if (wantsProtectedMedia && AdBlockerFilter.isAllowedNavigationUrl(originUrl, isMainFrame = false)) {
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
