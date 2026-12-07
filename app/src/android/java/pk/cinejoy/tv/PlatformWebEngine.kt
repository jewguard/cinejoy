package pk.cinejoy.tv

import android.webkit.WebView

object PlatformWebEngine {

    const val IS_TV_ENGINE: Boolean = false

    fun buildScript(bridgeToken: String): String {
        val safeToken = if (bridgeToken.matches(Regex("^[0-9a-f]{64}$"))) bridgeToken else ""
        return """
(function(_tk) {
    if (window !== window.top) {
        return;
    }
    if (location.protocol !== "https:" || !/(^|\.)cinejoy\.pk$/i.test(location.hostname)) {
        return;
    }

    var syncSlot = "${SpatialNavigationEngine.platformSyncSlot}";
    if (Object.prototype.hasOwnProperty.call(window, syncSlot)) {
        if (typeof window[syncSlot] === "function") {
            window[syncSlot](_tk, true);
        }
        return;
    }

    var WATCH_CLASS = "cinejoy-watch-active";
    var HUD_HIDDEN_CLASS = "cinejoy-hud-hidden";
    var STYLE_ATTR = "data-cinejoy-mobile-hud";
    var HUD_AUTO_HIDE_MS = 3000;
    var hudTimer = null;
    var refreshTimer = null;
    var boundVid = null;
    var bodyMo = null;
    var stylesInjected = false;
    var contentReadySent = false;
    var lastReportedWatch = null;

    function isWatchRoute() {
        return location.pathname.indexOf("/watch/") !== -1;
    }

    function isVideoActivelyPlayable(vid) {
        return !!(vid && !vid.error && (vid.videoWidth > 0 || vid.readyState >= 2));
    }

    function reportTransparency(onWatch) {
        if (lastReportedWatch === onWatch) {
            return;
        }
        lastReportedWatch = onWatch;
        try {
            if (window.__cinejoyNative && window.__cinejoyNative.setWatchSurfaceTransparent) {
                window.__cinejoyNative.setWatchSurfaceTransparent(_tk, !!onWatch);
            }
        } catch (e) {}
    }

    function reportVideoPlaying(playing) {
        try {
            if (window.__cinejoyNative && window.__cinejoyNative.setWebVideoPlaying) {
                window.__cinejoyNative.setWebVideoPlaying(_tk, !!playing);
            }
        } catch (e) {}
    }

    function emitContentReadyOnce() {
        if (contentReadySent) {
            return;
        }
        var readyNodes = document.querySelectorAll('a[href*="/movie/"], a[href*="/tv/"], a[href*="/watch/"], button');
        if (readyNodes.length >= 4) {
            contentReadySent = true;
            try {
                if (window.__cinejoyNative && window.__cinejoyNative.onWebContentRendered) {
                    window.__cinejoyNative.onWebContentRendered(_tk);
                }
            } catch (e) {}
        }
    }

    function injectMobileStyles() {
        if (stylesInjected) {
            return;
        }
        var target = document.head || document.documentElement;
        if (!target) {
            return;
        }
        if (document.querySelector("style[" + STYLE_ATTR + "=\"true\"]")) {
            stylesInjected = true;
            return;
        }
        var style = document.createElement("style");
        style.setAttribute(STYLE_ATTR, "true");
        style.type = "text/css";
        style.textContent =
            ".login-backdrop {" +
            " overflow-y: auto !important;" +
            " align-items: flex-start !important;" +
            " padding-top: max(16px, env(safe-area-inset-top, 16px)) !important;" +
            " }" +
            "html." + WATCH_CLASS + " .player-root {" +
            " position: fixed !important;" +
            " inset: 0 !important;" +
            " width: 100dvw !important;" +
            " height: 100dvh !important;" +
            " max-width: 100dvw !important;" +
            " max-height: 100dvh !important;" +
            " overflow: hidden !important;" +
            " }" +
            "html." + WATCH_CLASS + ", html." + WATCH_CLASS + " > body, html." + WATCH_CLASS + " .app-shell, html." + WATCH_CLASS + " .player-root, html." + WATCH_CLASS + " video {" +
            " background: transparent !important;" +
            " background-color: transparent !important;" +
            " }" +
            "[data-cj-hud-chrome=\"1\"] {" +
            " transition: opacity 180ms ease !important;" +
            " }" +
            "html." + WATCH_CLASS + "." + HUD_HIDDEN_CLASS + " [data-cj-hud-chrome=\"1\"] {" +
            " opacity: 0 !important;" +
            " visibility: hidden !important;" +
            " pointer-events: none !important;" +
            " }";
        target.appendChild(style);
        stylesInjected = true;
    }

    function isProtectedNode(node, vid) {
        if (!node || node.nodeType !== 1) {
            return true;
        }
        if (node === vid || (vid && node.contains(vid))) {
            return true;
        }
        if (node.classList && (node.classList.contains("lp-subtitle") || node.classList.contains("animate-spin") || node.classList.contains("settings-popover"))) {
            return true;
        }
        if (node.getAttribute && (node.getAttribute("role") === "dialog" || node.getAttribute("aria-modal") === "true")) {
            return true;
        }
        if (node.querySelector && node.querySelector('.lp-subtitle, .animate-spin, [role="dialog"], [aria-modal="true"], .settings-popover')) {
            return true;
        }
        return false;
    }

    function hasActiveDialog() {
        var nodes = document.querySelectorAll('[role="dialog"], [aria-modal="true"], [role="menu"], .menu-panel, .settings-popover');
        for (var i = 0; i < nodes.length; i++) {
            var style = window.getComputedStyle(nodes[i]);
            if (style && style.display !== "none" && style.visibility !== "hidden") {
                var r = nodes[i].getBoundingClientRect();
                if (r.width >= 40 && r.height >= 40) {
                    return true;
                }
            }
        }
        return false;
    }

    function hasMountedPlayerControls() {
        var root = document.querySelector(".player-root");
        if (!root) {
            return false;
        }
        if (root.classList && root.classList.contains("cursor-none")) {
            return false;
        }
        return root.querySelectorAll("button").length > 0;
    }

    function markHudChrome() {
        var vid = document.querySelector("video");
        var root = document.querySelector(".player-root") || (vid ? vid.parentElement : null);
        if (!root) {
            return;
        }
        var controls = root.querySelectorAll('button, input[type="range"], [role="slider"]');
        for (var i = 0; i < controls.length; i++) {
            var cur = controls[i];
            var topBar = null;
            while (cur && cur !== root && cur !== document.body && cur !== document.documentElement) {
                if (isProtectedNode(cur, vid)) {
                    break;
                }
                topBar = cur;
                cur = cur.parentElement;
            }
            if (topBar && topBar.getAttribute("data-cj-hud-chrome") !== "1") {
                topBar.setAttribute("data-cj-hud-chrome", "1");
            }
        }
    }

    function clearTimer() {
        if (hudTimer) {
            clearTimeout(hudTimer);
            hudTimer = null;
        }
    }

    function hideHud() {
        clearTimer();
        if (!isWatchRoute() || hasActiveDialog()) {
            return;
        }
        var vid = document.querySelector("video");
        if (!isVideoActivelyPlayable(vid) || vid.paused) {
            return;
        }
        markHudChrome();
        document.documentElement.classList.add(HUD_HIDDEN_CLASS);
    }

    function scheduleHide() {
        clearTimer();
        if (!isWatchRoute() || hasActiveDialog()) {
            return;
        }
        var vid = document.querySelector("video");
        if (!isVideoActivelyPlayable(vid) || vid.paused) {
            return;
        }
        hudTimer = setTimeout(hideHud, HUD_AUTO_HIDE_MS);
    }

    function syncBodyObserver(onWatch) {
        var needsSettingsCard = (location.pathname === "/settings" || location.pathname === "/settings/") && !document.getElementById("cinejoy-app-updates");
        var shouldObserve = !contentReadySent || needsSettingsCard || (onWatch && (!boundVid || !hasMountedPlayerControls()));
        if (shouldObserve && !bodyMo && typeof MutationObserver !== "undefined" && document.body) {
            bodyMo = new MutationObserver(scheduleDebouncedRefresh);
            bodyMo.observe(document.body, { childList: true, subtree: true });
        } else if (!shouldObserve && bodyMo) {
            bodyMo.disconnect();
            bodyMo = null;
        }
    }

    function refresh() {
        injectMobileStyles();
        if (boundVid && (!document.body || !document.body.contains(boundVid))) {
            boundVid = null;
        }
        var onWatch = isWatchRoute();
        if (window.__cinejoyRenderUpdateBanner) {
            window.__cinejoyRenderUpdateBanner();
        }
        if (window.__cinejoySyncAutoUpdateSettings) {
            window.__cinejoySyncAutoUpdateSettings();
        }
        if (onWatch) {
            document.documentElement.classList.add(WATCH_CLASS);
            reportTransparency(true);
            var vid = document.querySelector("video");
            if (vid) {
                if (window.__cinejoyBindVideoFit) {
                    window.__cinejoyBindVideoFit(vid);
                }
                if (boundVid !== vid) {
                    boundVid = vid;
                    vid.addEventListener("loadeddata", refresh);
                    vid.addEventListener("error", function() {
                        reportVideoPlaying(false);
                        refresh();
                    });
                    vid.addEventListener("play", function() {
                        reportVideoPlaying(true);
                        refresh();
                        scheduleHide();
                    });
                    vid.addEventListener("playing", function() {
                        reportVideoPlaying(true);
                        refresh();
                        scheduleHide();
                    });
                    vid.addEventListener("pause", function() {
                        reportVideoPlaying(false);
                        clearTimer();
                        document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
                    });
                    vid.addEventListener("ended", function() {
                        reportVideoPlaying(false);
                    });
                }
                markHudChrome();
                if (isVideoActivelyPlayable(vid) && !vid.paused && !hudTimer && !document.documentElement.classList.contains(HUD_HIDDEN_CLASS)) {
                    scheduleHide();
                }
            }
        } else {
            boundVid = null;
            if (window.__cinejoyBindVideoFit) {
                window.__cinejoyBindVideoFit(null);
            }
            reportTransparency(false);
            reportVideoPlaying(false);
            clearTimer();
            document.documentElement.classList.remove(WATCH_CLASS);
            document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
        }
        emitContentReadyOnce();
        syncBodyObserver(onWatch);
    }

    function scheduleDebouncedRefresh() {
        if (refreshTimer) {
            return;
        }
        refreshTimer = setTimeout(function() {
            refreshTimer = null;
            refresh();
        }, 240);
    }

    document.addEventListener("click", function(e) {
        if (!isWatchRoute()) {
            return;
        }
        if (document.documentElement.classList.contains(HUD_HIDDEN_CLASS)) {
            var mounted = hasMountedPlayerControls();
            document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
            scheduleHide();
            if (mounted) {
                e.preventDefault();
                e.stopPropagation();
            }
            return;
        }
        scheduleHide();
    }, true);

    if (window.history) {
        var origPushState = window.history.pushState;
        if (typeof origPushState === "function") {
            window.history.pushState = function() {
                var ret = origPushState.apply(this, arguments);
                scheduleDebouncedRefresh();
                return ret;
            };
        }
        var origReplaceState = window.history.replaceState;
        if (typeof origReplaceState === "function") {
            window.history.replaceState = function() {
                var ret = origReplaceState.apply(this, arguments);
                scheduleDebouncedRefresh();
                return ret;
            };
        }
    }
    window.addEventListener("popstate", scheduleDebouncedRefresh);

    try {
        Object.defineProperty(window, syncSlot, {
            value: function(nextTk, shouldRefresh) {
                if (typeof nextTk === "string" && /^[0-9a-f]{64}$/.test(nextTk)) {
                    _tk = nextTk;
                }
                if (shouldRefresh) {
                    refresh();
                }
            },
            writable: false,
            enumerable: false,
            configurable: false
        });
    } catch (eSync) {}
    try {
        Object.defineProperty(window, "__cinejoyMobileHud", {
            value: Object.freeze({
                initialized: true,
                refresh: refresh
            }),
            writable: false,
            enumerable: false,
            configurable: false
        });
    } catch (eHud) {
        window.__cinejoyMobileHud = {
            initialized: true,
            refresh: refresh
        };
    }

    try {
        var pendingResumeRaw = sessionStorage.getItem("__cj_bg_resume");
        if (pendingResumeRaw) {
            var pendingInfo = JSON.parse(pendingResumeRaw);
            if (pendingInfo && pendingInfo.path === location.pathname && !pendingInfo.cleared && window.__cinejoyResumeMedia) {
                window.__cinejoyResumeMedia();
            }
        }
    } catch (eResume) {}

    refresh();
})("$safeToken");
"""
    }

    fun refreshMapScript(): String = "if (window.__cinejoyMobileHud) { window.__cinejoyMobileHud.refresh(); }"

    fun routeTransitionScript(): String = "if (window.__cinejoyMobileHud) { window.__cinejoyMobileHud.refresh(); }"

    fun navigateBackCleanlyScript(): String = "if (window.__cinejoyReleaseMedia) { window.__cinejoyReleaseMedia(false); }"

    fun handleBackKey(
        webView: WebView,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        onBlurIme: () -> Unit,
        onNotDismissed: () -> Unit
    ) {
        onNotDismissed()
    }

    fun moveFocus(
        webView: WebView,
        direction: String,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit
    ) {
    }

    fun activateFocusedElement(
        webView: WebView,
        isEnterKey: Boolean = false,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        refreshMap: (WebView) -> Unit,
        onShowIme: () -> Unit = {},
        onHideIme: () -> Unit = {}
    ) {
    }

    fun toggleVideoPlayback(
        webView: WebView,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit
    ) {
    }

    fun seekVideo(
        webView: WebView,
        deltaSeconds: Int,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit
    ) {
    }
}
