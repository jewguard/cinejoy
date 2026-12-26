package pk.cinejoy.tv

import android.webkit.WebView

object PlatformWebEngine {

    const val IS_TV_ENGINE: Boolean = false

    private val scriptTemplate: String by lazy {
        InjectedScriptCompactor.compact(buildScriptTemplate())
    }

    private val documentStartScript: String by lazy {
        buildScript("")
    }

    fun buildDocumentStartScript(): String = documentStartScript

    fun buildEarlyTvDocumentStartScript(): String = ""

    fun buildEarlyMobileDocumentStartScript(): String {
        return """
(function() {
    if (window !== window.top) {
        return;
    }
    if (location.protocol !== "https:" || !/^(www\.)?cinejoy\.pk$/i.test(location.hostname)) {
        return;
    }
    try {
        if (typeof Document !== "undefined" && Document.prototype) {
            Object.defineProperty(Document.prototype, "pictureInPictureEnabled", {
                get: function() { return true; },
                configurable: true
            });
        }
    } catch (ePipProp) {}
    try {
        if (typeof HTMLVideoElement !== "undefined" && HTMLVideoElement.prototype && !HTMLVideoElement.prototype.__cjPipHooked) {
            HTMLVideoElement.prototype.__cjPipHooked = true;
            HTMLVideoElement.prototype.requestPictureInPicture = function() {
                if (typeof window.__cinejoyRequestMobilePip === "function") {
                    if (!window.__cinejoyRequestMobilePip()) {
                        return Promise.reject(new Error("No video is playing"));
                    }
                } else {
                    try {
                        if (typeof CustomEvent === "function") {
                            document.dispatchEvent(new CustomEvent("__cj_request_pip"));
                        }
                    } catch (eEvt) {}
                }
                return Promise.resolve({ width: 320, height: 180, addEventListener: function(){}, removeEventListener: function(){} });
            };
        }
    } catch (ePipHook) {}
})();
"""
    }

    fun buildScript(bridgeToken: String): String {
        val safeToken = if (bridgeToken.matches(Regex("^[0-9a-f]{64}$"))) bridgeToken else ""
        return scriptTemplate.replace("__CJ_BRIDGE_TOKEN__", safeToken)
    }

    private fun buildScriptTemplate(): String {
        return """
(function(_tk) {
    if (window !== window.top) {
        return;
    }
    if (location.protocol !== "https:" || !/^(www\.)?cinejoy\.pk$/i.test(location.hostname)) {
        return;
    }

    var _pendingNativeActions = [];
    function isValidBridgeToken(tk) {
        return typeof tk === "string" && /^[0-9a-f]{64}$/.test(tk);
    }

    function postNativeAction(name, payload) {
        try {
            if (!isValidBridgeToken(_tk)) {
                _pendingNativeActions.push({ name: name, payload: payload });
                if (_pendingNativeActions.length > 16) {
                    _pendingNativeActions.shift();
                }
                return true;
            }
            if (window.__cinejoyBridge && typeof window.__cinejoyBridge.postMessage === "function") {
                var msg = payload ? payload : {};
                msg.type = name;
                msg.token = _tk;
                window.__cinejoyBridge.postMessage(JSON.stringify(msg));
                return true;
            }
        } catch (eMsg) {}
        return false;
    }

    function flushPendingNativeActions() {
        if (!isValidBridgeToken(_tk) || _pendingNativeActions.length === 0) {
            return;
        }
        var queued = _pendingNativeActions.splice(0, _pendingNativeActions.length);
        for (var qi = 0; qi < queued.length; qi++) {
            var item = queued[qi];
            if (!postNativeAction(item.name, item.payload) && window.__cinejoyNative && window.__cinejoyNative[item.name]) {
                try {
                    if (item.name === "setWatchSurfaceTransparent") {
                        window.__cinejoyNative.setWatchSurfaceTransparent(_tk, !!(item.payload && item.payload.transparent));
                    } else if (item.name === "setWebVideoPlaying") {
                        window.__cinejoyNative.setWebVideoPlaying(_tk, !!(item.payload && item.payload.playing));
                    } else if (item.name === "setVideoFitMode") {
                        window.__cinejoyNative.setVideoFitMode(_tk, (item.payload && item.payload.mode) || "contain");
                    } else {
                        window.__cinejoyNative[item.name](_tk);
                    }
                } catch (eFb) {}
            }
        }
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
    var fingerDown = false;
    var refreshTimer = null;
    var boundVid = null;
    var boundVidCleanup = null;
    var boundTrackMo = null;
    var boundParentMo = null;
    var bodyMo = null;
    var stylesInjected = false;
    var contentReadySent = false;
    var contentReadyRafId = null;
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
            if (!postNativeAction("setWatchSurfaceTransparent", { transparent: !!onWatch }) && window.__cinejoyNative && window.__cinejoyNative.setWatchSurfaceTransparent) {
                window.__cinejoyNative.setWatchSurfaceTransparent(_tk, !!onWatch);
            }
        } catch (e) {}
    }

    function reportVideoPlaying(playing, vid) {
        try {
            var info = { playing: !!playing, width: vid ? vid.videoWidth : 0, height: vid ? vid.videoHeight : 0 };
            if (!postNativeAction("setWebVideoPlaying", info) && window.__cinejoyNative && window.__cinejoyNative.setWebVideoPlaying) {
                window.__cinejoyNative.setWebVideoPlaying(_tk, !!playing);
            }
        } catch (e) {}
    }

    function reportVideoState() {
        var vid = document.querySelector("video");
        var playing = isVideoActivelyPlayable(vid) && !vid.paused && !vid.ended;
        reportVideoPlaying(playing, vid);
        return playing;
    }

    function emitContentReadyOnce() {
        if (contentReadySent) {
            return;
        }
        var readyNodes = document.querySelectorAll('a[href*="/movie/"], a[href*="/tv/"], a[href*="/watch/"], button');
        if (readyNodes.length >= 4) {
            contentReadySent = true;
            if (window.__cinejoyNotifyContentReady) {
                window.__cinejoyNotifyContentReady();
            }
            try {
                if (!postNativeAction("onWebContentRendered") && window.__cinejoyNative && window.__cinejoyNative.onWebContentRendered) {
                    window.__cinejoyNative.onWebContentRendered(_tk);
                }
            } catch (e) {}
        }
    }

    function scheduleContentReadyCheck() {
        if (contentReadySent || contentReadyRafId) {
            return;
        }
        var run = function() {
            contentReadyRafId = null;
            emitContentReadyOnce();
            if (contentReadySent) {
                syncBodyObserver(isWatchRoute());
            }
        };
        if (typeof requestAnimationFrame === "function") {
            contentReadyRafId = requestAnimationFrame(run);
        } else {
            contentReadyRafId = setTimeout(run, 16);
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
            " top: 0 !important;" +
            " left: 0 !important;" +
            " right: 0 !important;" +
            " bottom: 0 !important;" +
            " inset: 0 !important;" +
            " width: 100vw !important;" +
            " height: 100vh !important;" +
            " width: 100dvw !important;" +
            " height: 100dvh !important;" +
            " max-width: 100vw !important;" +
            " max-height: 100vh !important;" +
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
        if (node.classList && (node.classList.contains("lp-subtitle") || node.classList.contains("animate-spin") || node.classList.contains("settings-popover") || node.classList.contains("server-panel"))) {
            return true;
        }
        if (node.id === "cinejoy-update-card" || (node.closest && node.closest("#cinejoy-update-card"))) {
            return true;
        }
        if (node.getAttribute && (node.getAttribute("role") === "dialog" || node.getAttribute("aria-modal") === "true")) {
            return true;
        }
        if (node.querySelector && node.querySelector('.lp-subtitle, .animate-spin, [role="dialog"], [aria-modal="true"], .settings-popover, .server-panel, #cinejoy-update-card')) {
            return true;
        }
        return false;
    }

    function hasActiveDialog() {
        var nodes = document.querySelectorAll('[role="dialog"], [aria-modal="true"], [role="menu"], .menu-panel, .settings-popover, .server-panel');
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
        return root.querySelector("button") !== null;
    }

    function detachVideoObserver() {
        if (boundVidCleanup) {
            boundVidCleanup();
            boundVidCleanup = null;
        }
        if (boundTrackMo) {
            boundTrackMo.disconnect();
            boundTrackMo = null;
        }
        if (boundParentMo) {
            boundParentMo.disconnect();
            boundParentMo = null;
        }
        boundVid = null;
    }

    function isOverlayElementVisible(el) {
        if (!el || !el.getBoundingClientRect) {
            return false;
        }
        var style = window.getComputedStyle(el);
        if (!style || style.display === "none" || style.visibility === "hidden" || parseFloat(style.opacity || "1") <= 0.05) {
            return false;
        }
        var r = el.getBoundingClientRect();
        return r.width > 0 && r.height > 0;
    }

    var escapeProbe = null;

    function findOpenOverlay() {
        var selectors = [
            ".preview",
            ".login-backdrop",
            ".add-menu",
            ".menu-panel",
            ".settings-popover",
            ".server-panel",
            '[role="dialog"]',
            '[aria-modal="true"]',
            '[role="menu"]',
            'div[class*="fixed"][class*="inset-0"]'
        ];
        for (var si = 0; si < selectors.length; si++) {
            var list = document.querySelectorAll(selectors[si]);
            for (var i = list.length - 1; i >= 0; i--) {
                var st = window.getComputedStyle(list[i]);
                if (!isOverlayElementVisible(list[i]) || (si === 0 && !/^(fixed|absolute)$/.test(st.position))) {
                    continue;
                }
                if (si < selectors.length - 1 || (!isWatchRoute() && st.pointerEvents !== "none" && (parseInt(st.zIndex, 10) || 0) >= 100 && list[i].querySelector("button"))) {
                    return list[i];
                }
            }
        }
        return null;
    }

    var ESCAPE_ANSWER_MS = 60;
    var ESCAPE_STEPS_MAX = 4;

    function clickAwayFrom(ov) {
        if (!document.body.contains(ov) || !isOverlayElementVisible(ov)) {
            return;
        }
        var target = ov.getAttribute("role") === "button" ? ov : document.body;
        try {
            target.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, view: window }));
        } catch (eAway) {}
    }

    function dismissActiveOverlay() {
        var ov = findOpenOverlay();
        if (!ov) {
            return "none";
        }
        var closeBtn = ov.querySelector('button[aria-label*="Close" i], button[aria-label*="Dismiss" i], button[data-close], .close-btn, .close');
        if (closeBtn) {
            escapeProbe = null;
            closeBtn.click();
            return "dismissed";
        }
        var nowMs = Date.now();
        if (ov.getAttribute("data-cj-esc-ignored") === "1") {
            return "none";
        }
        var asked = escapeProbe && escapeProbe.el === ov && nowMs - escapeProbe.at < 15000 ? escapeProbe : null;
        if (asked && (asked.steps >= ESCAPE_STEPS_MAX || asked.text === ov.textContent)) {
            escapeProbe = null;
            try {
                ov.setAttribute("data-cj-esc-ignored", "1");
            } catch (eAttr) {}
            return "none";
        }
        escapeProbe = { el: ov, at: nowMs, text: ov.textContent, steps: asked ? asked.steps + 1 : 0 };
        setTimeout(function() {
            if (escapeProbe && escapeProbe.el === ov && (!document.body.contains(ov) || !isOverlayElementVisible(ov))) {
                escapeProbe = null;
            }
        }, 700);
        try {
            document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", code: "Escape", keyCode: 27, which: 27, bubbles: true, cancelable: true }));
        } catch (eEsc) {}
        setTimeout(function() { clickAwayFrom(ov); }, ESCAPE_ANSWER_MS);
        return "dismissed";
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
        if (!isWatchRoute()) {
            return;
        }
        var vid = document.querySelector("video");
        if (!isVideoActivelyPlayable(vid) || vid.paused) {
            return;
        }
        if (hasActiveDialog()) {
            hudTimer = setTimeout(hideHud, HUD_AUTO_HIDE_MS);
            return;
        }
        markHudChrome();
        document.documentElement.classList.add(HUD_HIDDEN_CLASS);
    }

    function scheduleHide() {
        clearTimer();
        if (fingerDown || !isWatchRoute()) {
            return;
        }
        var vid = document.querySelector("video");
        if (!isVideoActivelyPlayable(vid) || vid.paused) {
            return;
        }
        hudTimer = setTimeout(hideHud, HUD_AUTO_HIDE_MS);
    }

    function setFingerDown(down) {
        fingerDown = down;
        if (down) {
            clearTimer();
        } else if (!document.documentElement.classList.contains(HUD_HIDDEN_CLASS)) {
            scheduleHide();
        }
    }

    function showControls() {
        fingerDown = false;
        document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
        scheduleHide();
    }

    function syncBodyObserver(onWatch) {
        var isSettings = location.pathname === "/settings" || location.pathname === "/settings/";
        var needsSettingsCard = isSettings && (!document.getElementById("cinejoy-app-updates") || (document.querySelector(".settings-nav") && !document.getElementById("cinejoy-settings-tab-updates")));
        var shouldObserve = !contentReadySent || needsSettingsCard || (onWatch && !boundVid);
        if (shouldObserve && !bodyMo && typeof MutationObserver !== "undefined" && document.body) {
            bodyMo = new MutationObserver(function() {
                if (!contentReadySent) {
                    scheduleContentReadyCheck();
                }
                scheduleDebouncedRefresh();
            });
            bodyMo.observe(document.body, { childList: true, subtree: true });
        } else if (!shouldObserve && bodyMo) {
            bodyMo.disconnect();
            bodyMo = null;
        }
    }

    function refresh() {
        injectMobileStyles();
        if (boundVid && (!document.body || !document.body.contains(boundVid))) {
            detachVideoObserver();
        }
        var onWatch = isWatchRoute();
        if (window.__cinejoySyncPip) {
            window.__cinejoySyncPip();
        }
        if (window.__cinejoyRenderUpdateBanner) {
            window.__cinejoyRenderUpdateBanner();
        }
        if (window.__cinejoySyncAutoUpdateSettings) {
            window.__cinejoySyncAutoUpdateSettings();
        }
        if (onWatch) {
            if (window.__cinejoyEnsureWatchPreconnects) {
                window.__cinejoyEnsureWatchPreconnects();
            }
            document.documentElement.classList.add(WATCH_CLASS);
            reportTransparency(true);
            var vid = document.querySelector("video");
            if (vid) {
                if (window.__cinejoyBindVideoFit) {
                    window.__cinejoyBindVideoFit(vid);
                }
                if (window.__cinejoyPruneSubtitleTracks) {
                    window.__cinejoyPruneSubtitleTracks(vid);
                }
                if (window.__cinejoyAttachVideoStallRecovery) {
                    window.__cinejoyAttachVideoStallRecovery(vid);
                }
                if (boundVid !== vid) {
                    detachVideoObserver();
                    boundVid = vid;
                    var videoEvents = ["loadeddata", "error", "play", "playing", "pause", "ended", "resize"];
                    var onVideoEvent = function(ev) {
                        reportVideoState();
                        if (ev.type === "pause") {
                            clearTimer();
                            document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
                        } else if (ev.type !== "ended" && ev.type !== "resize") {
                            refresh();
                            if (ev.type.indexOf("play") === 0) {
                                scheduleHide();
                            }
                        }
                    };
                    videoEvents.forEach(function(type) { vid.addEventListener(type, onVideoEvent); });
                    boundVidCleanup = function() {
                        videoEvents.forEach(function(type) { vid.removeEventListener(type, onVideoEvent); });
                    };
                    reportVideoState();
                    if (typeof MutationObserver !== "undefined") {
                        boundTrackMo = new MutationObserver(function() {
                            if (window.__cinejoyPruneSubtitleTracks) {
                                window.__cinejoyPruneSubtitleTracks(vid);
                            }
                        });
                        boundTrackMo.observe(vid, { childList: true, subtree: false });
                        boundParentMo = new MutationObserver(function() {
                            if (!document.body || !document.body.contains(vid)) {
                                detachVideoObserver();
                                syncBodyObserver(isWatchRoute());
                                scheduleImmediateRefresh();
                            }
                        });
                        for (var up = vid.parentElement; up; up = up.parentElement) {
                            boundParentMo.observe(up, { childList: true });
                        }
                    }
                }
                markHudChrome();
                if (isVideoActivelyPlayable(vid) && !vid.paused && !hudTimer && !document.documentElement.classList.contains(HUD_HIDDEN_CLASS)) {
                    scheduleHide();
                }
            } else {
                reportVideoState();
                clearTimer();
                document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
            }
        } else {
            detachVideoObserver();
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

    function scheduleImmediateRefresh() {
        if (refreshTimer) {
            clearTimeout(refreshTimer);
            refreshTimer = null;
        }
        var run = function() {
            refresh();
        };
        if (typeof queueMicrotask === "function") {
            queueMicrotask(run);
        } else if (typeof requestAnimationFrame === "function") {
            requestAnimationFrame(run);
        } else {
            setTimeout(run, 0);
        }
    }

    var lastRoutePath = location.pathname;
    function onHistoryChange() {
        if (location.pathname === lastRoutePath) {
            scheduleDebouncedRefresh();
            return;
        }
        lastRoutePath = location.pathname;
        scheduleImmediateRefresh();
    }

    document.addEventListener("touchstart", function() { setFingerDown(true); }, { capture: true, passive: true });
    document.addEventListener("touchend", function(e) { setFingerDown(!!(e.touches && e.touches.length)); }, { capture: true, passive: true });
    document.addEventListener("touchcancel", function() { setFingerDown(false); }, { capture: true, passive: true });

    document.addEventListener("click", function(e) {
        if (!isWatchRoute()) {
            return;
        }
        if (e && e.target && e.target.closest && e.target.closest("#cinejoy-update-card")) {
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
                onHistoryChange();
                return ret;
            };
        }
        var origReplaceState = window.history.replaceState;
        if (typeof origReplaceState === "function") {
            window.history.replaceState = function() {
                var ret = origReplaceState.apply(this, arguments);
                onHistoryChange();
                return ret;
            };
        }
    }
    window.addEventListener("popstate", onHistoryChange);

    function requestNativePip() {
        if (!isWatchRoute() || !reportVideoState()) {
            return false;
        }
        if (!postNativeAction("enterPictureInPicture", {}) && window.__cinejoyNative && typeof window.__cinejoyNative.enterPictureInPicture === "function") {
            try {
                if (isValidBridgeToken(_tk)) {
                    window.__cinejoyNative.enterPictureInPicture(_tk);
                }
            } catch (ePipNative) {}
        }
        return true;
    }
    window.__cinejoyRequestMobilePip = requestNativePip;
    document.addEventListener("__cj_request_pip", function() {
        requestNativePip();
    });

    try {
        if (typeof Document !== "undefined" && Document.prototype) {
            Object.defineProperty(Document.prototype, "pictureInPictureEnabled", {
                get: function() { return true; },
                configurable: true
            });
        }
    } catch (ePipProp) {}

    try {
        if (typeof HTMLVideoElement !== "undefined" && HTMLVideoElement.prototype && !HTMLVideoElement.prototype.__cjPipHooked) {
            HTMLVideoElement.prototype.__cjPipHooked = true;
            HTMLVideoElement.prototype.requestPictureInPicture = function() {
                if (!requestNativePip()) {
                    return Promise.reject(new Error("No video is playing"));
                }
                return Promise.resolve({ width: 320, height: 180, addEventListener: function(){}, removeEventListener: function(){} });
            };
        }
    } catch (ePipHook) {}

    document.addEventListener("click", function(ev) {
        try {
            if (!isWatchRoute()) {
                return;
            }
            var target = ev && ev.target;
            var btn = target && target.closest
                ? target.closest('button[aria-label*="picture" i], button[title*="picture" i], [data-pip], .pip-button, .vjs-picture-in-picture-control')
                : null;
            if (!btn) {
                return;
            }
            ev.preventDefault();
            ev.stopPropagation();
            requestNativePip();
        } catch (ePipClick) {}
    }, true);

    try {
        Object.defineProperty(window, syncSlot, {
            value: function(nextTk, shouldRefresh) {
                if (typeof nextTk === "string" && /^[0-9a-f]{64}$/.test(nextTk)) {
                    _tk = nextTk;
                    flushPendingNativeActions();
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
                refresh: refresh,
                showControls: showControls,
                dismissActiveOverlay: dismissActiveOverlay
            }),
            writable: false,
            enumerable: false,
            configurable: false
        });
    } catch (eHud) {
        window.__cinejoyMobileHud = {
            initialized: true,
            refresh: refresh,
            showControls: showControls,
            dismissActiveOverlay: dismissActiveOverlay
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
})("__CJ_BRIDGE_TOKEN__");
"""
    }

    private val pictureInPictureTemplate: String by lazy {
        InjectedScriptCompactor.compact(buildPictureInPictureScript())
    }

    fun pictureInPictureScript(active: Boolean): String {
        return if (active) {
            pictureInPictureTemplate
        } else {
            "if (window.__cinejoySetPipActive) { window.__cinejoySetPipActive(false); }"
        }
    }

    private fun buildPictureInPictureScript(): String {
        return """
(function() {
    if (window.__cinejoySetPipActive) {
        window.__cinejoySetPipActive(true);
        return;
    }
    if (window !== window.top || location.protocol !== "https:" || !/^(www\.)?cinejoy\.pk$/i.test(location.hostname)) {
        return;
    }

    function isWatchRoute() {
        return location.pathname.indexOf("/watch/") !== -1;
    }

    var PIP_CLASS = "cinejoy-pip-active";
    var pipOn = false;
    var pipMo = null;
    var pipX = 0;
    var pipY = 0;

    function injectPipStyles() {
        if (document.getElementById("cinejoy-pip-style")) {
            return;
        }
        var on = "html" + ("." + PIP_CLASS).repeat(3);
        var body = on + " body ";
        var sub = body + ".lp-subtitle";
        var text = "font-size:11px;font-size:max(8px,min(5.6vh,22px));line-height:1.2}";
        var st = document.createElement("style");
        st.id = "cinejoy-pip-style";
        st.textContent = [
            on + "," + on + " body{background:#000;overflow:hidden}",
            body + "*{visibility:hidden;transition:none}",
            body + "video{visibility:visible;opacity:1;object-fit:contain;transform:none}",
            body + "video[data-cj-pip]{position:fixed;top:0;left:0;width:100%;height:100%;max-width:none;max-height:none;margin:0}",
            sub + "," + sub + " *{visibility:visible;padding:1px 3px;" + text,
            sub + "{width:max-content;max-width:96vw;text-align:center;text-wrap:balance;translate:var(--cj-pip-x,0px) var(--cj-pip-y,0px)}",
            sub + " .lp-subtitle{translate:none}",
            sub + ":empty{visibility:hidden}",
            sub + "[data-cj-pip]{display:inline-block}",
            on + " video::cue{" + text
        ].join("").replace(/[;}]/g, " !important$&");
        (document.head || document.documentElement).appendChild(st);
    }

    function pipSubtitleBox() {
        var box = null;
        var range = document.createRange();
        document.querySelectorAll(".lp-subtitle").forEach(function(node) {
            if (!node.parentElement.closest(".lp-subtitle") && getComputedStyle(node).display === "inline") {
                node.setAttribute("data-cj-pip", "1");
            }
            var walker = document.createTreeWalker(node, 4);
            while (walker.nextNode()) {
                range.selectNodeContents(walker.currentNode);
                var r = range.getBoundingClientRect();
                if (r.width > 0 && r.height > 0 && walker.currentNode.nodeValue.trim()) {
                    box = box || { left: r.left, right: r.right, bottom: r.bottom };
                    box.left = Math.min(box.left, r.left);
                    box.right = Math.max(box.right, r.right);
                    box.bottom = Math.max(box.bottom, r.bottom);
                }
            }
        });
        return box;
    }

    function pipNeedsPage() {
        var vid = document.querySelector("video");
        if (vid && !vid.error) {
            return false;
        }
        return Array.prototype.some.call(document.querySelectorAll("button, a"), function(el) {
            return /^\s*(go back|try again|retry|go home|back to home)\s*$/i.test(el.textContent || "");
        });
    }

    function layoutPip() {
        var docEl = document.documentElement;
        if (!docEl || !pipMo) {
            return;
        }
        try {
            if (pipNeedsPage()) {
                docEl.classList.remove(PIP_CLASS);
                return;
            }
            docEl.classList.add(PIP_CLASS);
            var w = window.innerWidth;
            var h = window.innerHeight;
            var vid = document.querySelector("video:not([data-cj-pip])");
            var v = vid && vid.getBoundingClientRect();
            if (v && Math.abs(v.left) + Math.abs(v.top) + Math.abs(v.width - w) + Math.abs(v.height - h) > 2) {
                vid.setAttribute("data-cj-pip", "1");
            }
            var box = pipSubtitleBox();
            if (!box) {
                return;
            }
            var x = pipX + (w - box.left - box.right) / 2;
            var y = pipY + h - Math.max(3, h * 0.04) - box.bottom;
            if (Math.abs(x - pipX) + Math.abs(y - pipY) > 0.5) {
                pipX = x;
                pipY = y;
                docEl.style.setProperty("--cj-pip-x", x + "px");
                docEl.style.setProperty("--cj-pip-y", y + "px");
            }
        } catch (ePipLayout) {}
    }

    function syncPip() {
        var docEl = document.documentElement;
        if (!docEl) {
            return;
        }
        if (pipOn && isWatchRoute()) {
            injectPipStyles();
            docEl.classList.add(PIP_CLASS);
            if (!pipMo) {
                pipMo = new MutationObserver(layoutPip);
                pipMo.observe(docEl, { childList: true, subtree: true, characterData: true });
            }
            layoutPip();
        } else if (pipMo) {
            pipMo.disconnect();
            pipMo = null;
            pipX = pipY = 0;
            docEl.classList.remove(PIP_CLASS);
            docEl.style.removeProperty("--cj-pip-x");
            docEl.style.removeProperty("--cj-pip-y");
            document.querySelectorAll("[data-cj-pip]").forEach(function(el) {
                el.removeAttribute("data-cj-pip");
            });
        }
    }

    window.addEventListener("resize", layoutPip);
    window.__cinejoySyncPip = syncPip;
    window.__cinejoySetPipActive = function(active) {
        if (pipOn === !!active) {
            return;
        }
        pipOn = !!active;
        syncPip();
        if (window.__cinejoyMobileHud) {
            window.__cinejoyMobileHud.showControls();
        }
    };
    window.__cinejoySetPipActive(true);
})();
"""
    }

    fun refreshMapScript(): String = "if (window.__cinejoyMobileHud) { window.__cinejoyMobileHud.refresh(); }"

    fun routeTransitionScript(): String = "if (window.__cinejoyMobileHud) { window.__cinejoyMobileHud.refresh(); }"

    fun navigateBackCleanlyScript(): String = "if (window.__cinejoyReleaseMedia) { window.__cinejoyReleaseMedia(false); }"

    fun reconcileInputFocusScript(): String = ""

    fun blurFocusedInputScript(): String = ""

    fun exitInputDownScript(): String = ""

    fun jumpToQuickNav(
        webView: WebView,
        mode: String,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        onShowIme: () -> Unit = {}
    ) {
    }

    fun dismissOverlayExpression(): String =
        "window.__cinejoyMobileHud ? window.__cinejoyMobileHud.dismissActiveOverlay() : 'none'"

    fun moveFocus(
        webView: WebView,
        direction: String,
        isRepeat: Boolean = false,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        onDone: () -> Unit = {}
    ) {
        onDone()
    }

    fun playVideo(
        webView: WebView,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit
    ) {
    }

    fun pauseVideo(
        webView: WebView,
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
        isRepeat: Boolean = false,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        onDone: () -> Unit = {}
    ) {
        onDone()
    }
}
