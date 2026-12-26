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

class CineJoyWebViewClient(
    private val onPageStart: (WebView, String) -> Unit,
    private val onLoadError: (String, String) -> Unit,
    private val onPageReady: (WebView, String) -> Unit,
    private val onRouteChanged: (WebView, String, Boolean) -> Unit,
    private val onRenderProcessCrashed: (WebView?, Boolean) -> Unit,
    private val onPageVisible: (WebView, String) -> Unit = { _, _ -> },
    private val onContactMail: () -> Unit = {}
) : WebViewClient() {

    class MainFrameLoadState {
        private var failed = false

        fun onStarted() {
            failed = false
        }

        fun onError() {
            failed = true
        }

        fun shouldReportReady(): Boolean = !failed
    }

    private val loadState = MainFrameLoadState()

    companion object {
        private const val HOME_URL = "https://cinejoy.pk"
        private const val SAVE_URL_DEBOUNCE_MS = 800L

        fun shouldReportSslErrorAsFatal(errorUrl: String?, currentPageUrl: String?): Boolean {
            return errorUrl == null ||
                errorUrl == currentPageUrl ||
                AdBlockerFilter.isCineJoyHttpsUrl(errorUrl)
        }

        fun extractNormalizedHostAndPath(url: String?): Pair<String, String> {
            val trimmed = url?.trim().orEmpty()
            if (trimmed.isEmpty() || trimmed == "about:blank") {
                return "" to ""
            }
            val uri = try {
                Uri.parse(trimmed)
            } catch (_: Throwable) {
                null
            }
            val uriHost = uri?.host
            if (!uriHost.isNullOrBlank()) {
                val rawPath = uri.path ?: ""
                return uriHost.lowercase() to rawPath.ifEmpty { "/" }
            }
            val noQuery = trimmed.substringBefore('#').substringBefore('?')
            val schemeEnd = noQuery.indexOf("://")
            if (schemeEnd < 0) {
                return "" to noQuery.ifEmpty { "/" }
            }
            val afterScheme = noQuery.substring(schemeEnd + 3)
            val slashIdx = afterScheme.indexOf('/')
            val authority = if (slashIdx >= 0) afterScheme.substring(0, slashIdx) else afterScheme
            val rawPath = if (slashIdx >= 0) afterScheme.substring(slashIdx) else "/"
            val hostPart = authority.substringAfterLast('@')
            val host = if (hostPart.startsWith("[")) {
                val endBracket = hostPart.indexOf(']')
                if (endBracket >= 0) hostPart.substring(0, endBracket + 1) else hostPart
            } else {
                hostPart.substringBefore(':')
            }
            return host.lowercase() to rawPath.ifEmpty { "/" }
        }

        fun isSamePathQueryOnlyUpdate(previousUrl: String?, nextUrl: String?): Boolean {
            if (previousUrl.isNullOrBlank() || nextUrl.isNullOrBlank()) {
                return false
            }
            val prev = extractNormalizedHostAndPath(previousUrl)
            val next = extractNormalizedHostAndPath(nextUrl)
            return prev.first.isNotEmpty() && prev.first == next.first && prev.second == next.second
        }
    }

    private var lastVisitedUrl: String = ""
    private var pendingSaveUrlRunnable: Runnable? = null

    private fun cancelDebouncedSaveLastUrl(view: WebView) {
        pendingSaveUrlRunnable?.let { view.removeCallbacks(it) }
        pendingSaveUrlRunnable = null
    }

    private fun scheduleDebouncedSaveLastUrl(view: WebView, url: String) {
        cancelDebouncedSaveLastUrl(view)
        val appContext = view.context.applicationContext
        val task = Runnable {
            pendingSaveUrlRunnable = null
            CineJoyApplication.saveLastUrl(appContext, url)
        }
        pendingSaveUrlRunnable = task
        view.postDelayed(task, SAVE_URL_DEBOUNCE_MS)
    }

    override fun shouldInterceptRequest(view: WebView?, request: WebResourceRequest?): WebResourceResponse? {
        val uri = request?.url
        if (uri != null) {
            if (AdBlockerFilter.isBlocked(uri)) {
                return AdBlockerFilter.createEmptyResponse()
            }
            if (AdBlockerFilter.isSubframeDocumentRequest(request.isForMainFrame, request.requestHeaders) &&
                !AdBlockerFilter.isAllowedNavigationUrl(uri.toString(), isMainFrame = false)
            ) {
                return AdBlockerFilter.createEmptyResponse()
            }
        }
        return super.shouldInterceptRequest(view, request)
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
        if (view != null && url != null) {
            if (url != "about:blank") {
                cancelDebouncedSaveLastUrl(view)
                lastVisitedUrl = url
                CineJoyApplication.saveLastUrl(view.context, url)
            }
            loadState.onStarted()
            onPageStart(view, url)
        }
    }

    override fun onPageFinished(view: WebView?, url: String?) {
        super.onPageFinished(view, url)
        if (view != null && url != null && url != "about:blank") {
            cancelDebouncedSaveLastUrl(view)
            lastVisitedUrl = url
            CineJoyApplication.saveLastUrl(view.context, url)
            if (loadState.shouldReportReady()) {
                onPageReady(view, url)
            }
        }
    }

    override fun onPageCommitVisible(view: WebView?, url: String?) {
        super.onPageCommitVisible(view, url)
        if (view != null && url != null && url != "about:blank" && loadState.shouldReportReady()) {
            onPageVisible(view, url)
        }
    }

    override fun doUpdateVisitedHistory(view: WebView?, url: String?, isReload: Boolean) {
        super.doUpdateVisitedHistory(view, url, isReload)
        if (view != null && url != null && url != "about:blank") {
            val wasWatch = lastVisitedUrl.contains("/watch/")
            val isWatch = url.contains("/watch/")
            val samePath = !isReload && isSamePathQueryOnlyUpdate(lastVisitedUrl, url)
            lastVisitedUrl = url
            if (samePath) {
                scheduleDebouncedSaveLastUrl(view, url)
            } else {
                cancelDebouncedSaveLastUrl(view)
                CineJoyApplication.saveLastUrl(view.context, url)
                if (wasWatch || isWatch) {
                    SpatialNavigationEngine.notifyRouteTransition(view)
                }
            }
            onRouteChanged(view, url, samePath)
        }
    }

    override fun onReceivedSslError(
        view: WebView?,
        handler: SslErrorHandler?,
        error: SslError?
    ) {
        handler?.cancel()
        if (shouldReportSslErrorAsFatal(error?.url, view?.url)) {
            if (error?.url == null || error.url == view?.url) {
                loadState.onError()
            }
            val failedUrl = error?.url ?: lastVisitedUrl.ifBlank { HOME_URL }
            onLoadError("Secure connection could not be verified.", failedUrl)
        }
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
                loadState.onError()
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
            loadState.onError()
            onLoadError(description ?: "Network unavailable", failingUrl ?: HOME_URL)
        }
    }

    override fun onRenderProcessGone(view: WebView?, detail: RenderProcessGoneDetail?): Boolean {
        val didCrash = Build.VERSION.SDK_INT < Build.VERSION_CODES.O || detail?.didCrash() == true
        onRenderProcessCrashed(view, didCrash)
        return true
    }

    private fun handleNavigation(uri: Uri?, isMainFrame: Boolean): Boolean {
        if (uri == null) {
            return true
        }
        if (isMainFrame && AdBlockerFilter.isContactMail(uri.toString())) {
            onContactMail()
            return true
        }
        return !AdBlockerFilter.isAllowedNavigationUrl(uri.toString(), isMainFrame)
    }
}
