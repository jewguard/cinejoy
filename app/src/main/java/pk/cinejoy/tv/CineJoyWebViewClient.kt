package pk.cinejoy.tv

import android.graphics.Bitmap
import android.net.Uri
import android.net.http.SslError
import android.os.Build
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import java.util.Locale

class CineJoyWebViewClient(
    private val onPageStart: (WebView, String) -> Unit,
    private val onLoadError: (String, String) -> Unit,
    private val onPageReady: (WebView, String) -> Unit,
    private val onRouteChanged: (WebView, String) -> Unit,
    private val onRenderProcessCrashed: () -> Unit
) : WebViewClient() {

    companion object {
        private const val HOME_URL = "https://cinejoy.pk"
    }

    private var lastVisitedUrl: String = ""

    override fun shouldInterceptRequest(
        view: WebView?,
        request: WebResourceRequest?
    ): WebResourceResponse? {
        val url = request?.url ?: return null
        if (AdBlockerFilter.isBlocked(url)) {
            return AdBlockerFilter.createEmptyResponse()
        }
        return null
    }

    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
        return handleNavigation(request?.url, request?.isForMainFrame ?: true)
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun shouldOverrideUrlLoading(view: WebView?, url: String?): Boolean {
        if (url.isNullOrBlank()) {
            return true
        }
        return handleNavigation(Uri.parse(url), true)
    }

    override fun onPageStarted(view: WebView?, url: String?, favicon: Bitmap?) {
        super.onPageStarted(view, url, favicon)
        if (view != null && url != null && url != "about:blank") {
            lastVisitedUrl = url
            CineJoyApplication.saveLastUrl(view.context, url)
            onPageStart(view, url)
        }
    }

    override fun onPageFinished(view: WebView?, url: String?) {
        super.onPageFinished(view, url)
        if (view != null && url != null && url != "about:blank") {
            lastVisitedUrl = url
            CineJoyApplication.saveLastUrl(view.context, url)
            onPageStart(view, url)
            onPageReady(view, url)
        }
    }

    override fun doUpdateVisitedHistory(view: WebView?, url: String?, isReload: Boolean) {
        super.doUpdateVisitedHistory(view, url, isReload)
        if (view != null && url != null && url != "about:blank") {
            val wasWatch = lastVisitedUrl.contains("/watch/")
            val isWatch = url.contains("/watch/")
            lastVisitedUrl = url
            CineJoyApplication.saveLastUrl(view.context, url)
            if (wasWatch || isWatch) {
                SpatialNavigationEngine.notifyRouteTransition(view)
            }
            onRouteChanged(view, url)
        }
    }

    override fun onReceivedSslError(
        view: WebView?,
        handler: SslErrorHandler?,
        error: SslError?
    ) {
        handler?.cancel()
        val failedUrl = error?.url ?: lastVisitedUrl.ifBlank { HOME_URL }
        onLoadError("Secure connection could not be verified.", failedUrl)
    }

    override fun onReceivedError(
        view: WebView?,
        request: WebResourceRequest?,
        error: WebResourceError?
    ) {
        super.onReceivedError(view, request, error)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M && request?.isForMainFrame == true) {
            val failedUrl = request.url?.toString() ?: HOME_URL
            if (failedUrl != "about:blank") {
                onLoadError(error?.description?.toString() ?: "Network unavailable", failedUrl)
            }
        }
    }

    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onReceivedError(
        view: WebView?,
        errorCode: Int,
        description: String?,
        failingUrl: String?
    ) {
        super.onReceivedError(view, errorCode, description, failingUrl)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M && failingUrl != "about:blank") {
            onLoadError(description ?: "Network unavailable", failingUrl ?: HOME_URL)
        }
    }

    override fun onRenderProcessGone(view: WebView?, detail: RenderProcessGoneDetail?): Boolean {
        onRenderProcessCrashed()
        return true
    }

    private fun handleNavigation(uri: Uri?, isMainFrame: Boolean): Boolean {
        if (uri == null) {
            return true
        }
        val rawUrl = uri.toString()
        if (rawUrl == "about:blank") {
            return false
        }
        val scheme = uri.scheme?.lowercase(Locale.US) ?: ""
        if (AdBlockerFilter.isBlocked(uri)) {
            return true
        }
        if (isMainFrame) {
            return !(scheme == "https" && AdBlockerFilter.isAllowedServiceHost(uri.host))
        }
        return scheme != "https"
    }
}
