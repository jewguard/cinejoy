package pk.cinejoy.tv

import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.webkit.WebView

object PlatformWebEngine {

    const val IS_TV_ENGINE: Boolean = true

    private val scriptTemplate: String by lazy {
        InjectedScriptCompactor.compact(buildScriptTemplate())
    }

    private val documentStartScript: String by lazy {
        buildScript("")
    }

    private val earlyTvDocumentStartScript: String by lazy {
        InjectedScriptCompactor.compact(buildEarlyTvScript())
    }

    fun buildDocumentStartScript(): String = documentStartScript

    fun buildEarlyTvDocumentStartScript(): String = earlyTvDocumentStartScript

    fun buildEarlyMobileDocumentStartScript(): String = ""

    private fun buildEarlyTvScript(): String {
        return """
(function() {
    if (window !== window.top) {
        return;
    }
    if (location.protocol !== "https:" || !/^(www\.)?cinejoy\.pk$/i.test(location.hostname)) {
        return;
    }
    try {
        var docEl = document.documentElement;
        if (docEl) {
            docEl.setAttribute("data-low-power", "on");
            docEl.setAttribute("data-flat-ui", "on");
            docEl.setAttribute("data-theme-ambient-bleed", "off");
            docEl.setAttribute("data-glass-refract", "off");
            if (docEl.classList) {
                docEl.classList.add("cinejoy-tv-fit");
            }
        }
        localStorage.setItem("cinejoy_notice_seen", "2026-10-fixed-4k-no-ads");
        if (localStorage.getItem("cinejoy_tv_presets_v1") !== "1") {
            var rawSettings = localStorage.getItem("cinejoy_settings");
            var settings = rawSettings ? JSON.parse(rawSettings) : {};
            if (!settings || typeof settings !== "object") {
                settings = {};
            }
            if (typeof settings.trailersEnabled === "undefined") {
                settings.trailersEnabled = false;
            }
            if (typeof settings.reduceMotion === "undefined") {
                settings.reduceMotion = true;
            }
            if (typeof settings.autoplay === "undefined") {
                settings.autoplay = true;
            }
            localStorage.setItem("cinejoy_settings", JSON.stringify(settings));
            localStorage.setItem("cinejoy_tv_presets_v1", "1");
        }
    } catch (ePreset) {}
    function applyEarlyHeadHints() {
        try {
            var target = document.head || document.documentElement;
            if (!target) {
                return;
            }
            if (!document.querySelector('style[data-cinejoy-tv-early="true"]')) {
                var st = document.createElement("style");
                st.setAttribute("data-cinejoy-tv-early", "true");
                st.type = "text/css";
                st.textContent =
                    ".glass-header, .glass-panel, .glass-card, .glass-bg, .bulletin, [class*=\"backdrop-blur\"] { backdrop-filter: none !important; -webkit-backdrop-filter: none !important; }" +
                    "[class*=\"blur-\"]:not([class*=\"backdrop-blur\"]), .ambient-bleed, .snowfall, .snowfall canvas { display: none !important; }" +
                    ".player-root button[aria-label=\"Fullscreen\"], .player-root button[aria-label=\"Exit fullscreen\"], .player-root button[aria-label=\"Exit Fullscreen\"] { display: none !important; }" +
                    ".player-root button[aria-label=\"Picture in Picture\"], .player-root button[title=\"Picture in Picture\"], .player-root button[aria-label*=\"picture in picture\" i], .player-root button[aria-label*=\"picture-in-picture\" i], .player-root button[title*=\"picture in picture\" i], .player-root button[title*=\"picture-in-picture\" i], .player-root [data-pip], .player-root .pip-button, .player-root .vjs-picture-in-picture-control { display: none !important; }" +
                    "html.cinejoy-watch-active .player-root { position: fixed !important; top: 0 !important; left: 0 !important; right: 0 !important; bottom: 0 !important; inset: 0 !important; width: 100vw !important; height: 100vh !important; width: 100dvw !important; height: 100dvh !important; max-width: 100vw !important; max-height: 100vh !important; max-width: 100dvw !important; max-height: 100dvh !important; overflow: hidden !important; }";
                target.appendChild(st);
            }
            if (document.head) {
                var vp = document.querySelector('meta[name="viewport"]');
                if (!vp) {
                    vp = document.createElement("meta");
                    vp.name = "viewport";
                    vp.setAttribute("content", "width=1280, initial-scale=1");
                    document.head.appendChild(vp);
                } else {
                    var vc = vp.getAttribute("content") || "";
                    if (vc.indexOf("1280") === -1) {
                        vp.setAttribute("content", "width=1280, initial-scale=1");
                    }
                }
            }
        } catch (eHead) {}
    }
    applyEarlyHeadHints();
    if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", applyEarlyHeadHints, { once: true });
    }
    try {
        if (typeof Document !== "undefined" && Document.prototype) {
            Object.defineProperty(Document.prototype, "pictureInPictureEnabled", {
                get: function() { return false; },
                configurable: true
            });
        }
        if (typeof HTMLVideoElement !== "undefined" && HTMLVideoElement.prototype) {
            Object.defineProperty(HTMLVideoElement.prototype, "disablePictureInPicture", {
                get: function() { return true; },
                set: function() {},
                configurable: true
            });
            HTMLVideoElement.prototype.requestPictureInPicture = function() {
                return Promise.reject(new Error("Picture-in-Picture is not supported"));
            };
        }
    } catch (eNoPip) {}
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
                    } else if (item.name === "setInputFocused") {
                        window.__cinejoyNative.setInputFocused(_tk, !!(item.payload && item.payload.focused));
                    } else if (item.name === "setVideoFitMode") {
                        window.__cinejoyNative.setVideoFitMode(_tk, (item.payload && item.payload.mode) || "contain");
                    } else {
                        window.__cinejoyNative[item.name](_tk);
                    }
                } catch (eFb) {}
            }
        }
    }

    function ensureTvViewport() {
        try {
            if (!document.head) {
                return;
            }
            var vp = document.querySelector('meta[name="viewport"]');
            if (!vp) {
                vp = document.createElement("meta");
                vp.name = "viewport";
                vp.setAttribute("content", "width=1280, initial-scale=1");
                document.head.appendChild(vp);
            } else {
                var vc = vp.getAttribute("content") || "";
                if (vc.indexOf("1280") === -1) {
                    vp.setAttribute("content", "width=1280, initial-scale=1");
                }
            }
        } catch (eVp) {}
    }

    function applyTvPresets() {
        try {
            localStorage.setItem("cinejoy_notice_seen", "2026-10-fixed-4k-no-ads");
            document.documentElement.setAttribute("data-low-power", "on");
            document.documentElement.setAttribute("data-flat-ui", "on");
            document.documentElement.setAttribute("data-theme-ambient-bleed", "off");
            document.documentElement.setAttribute("data-glass-refract", "off");
            if (document.documentElement.classList) {
                document.documentElement.classList.add("cinejoy-tv-fit");
            }
            ensureTvViewport();

            if (localStorage.getItem("cinejoy_tv_presets_v1") !== "1") {
                var rawSettings = localStorage.getItem("cinejoy_settings");
                var settings = rawSettings ? JSON.parse(rawSettings) : {};
                if (!settings || typeof settings !== "object") {
                    settings = {};
                }
                if (typeof settings.trailersEnabled === "undefined") {
                    settings.trailersEnabled = false;
                }
                if (typeof settings.reduceMotion === "undefined") {
                    settings.reduceMotion = true;
                }
                if (typeof settings.autoplay === "undefined") {
                    settings.autoplay = true;
                }
                localStorage.setItem("cinejoy_settings", JSON.stringify(settings));
                localStorage.setItem("cinejoy_tv_presets_v1", "1");
            }
        } catch (e) {}
    }

    applyTvPresets();

    var syncSlot = "${SpatialNavigationEngine.platformSyncSlot}";
    if (Object.prototype.hasOwnProperty.call(window, syncSlot)) {
        if (typeof window[syncSlot] === "function") {
            window[syncSlot](_tk, true);
        }
        return;
    }

    var FOCUS_CLASS = "cinejoy-tv-focus";
    var HELD_CLASS = "cinejoy-tv-held";
    var STYLE_ATTR = "data-cinejoy-nav";
    var WATCH_CLASS = "cinejoy-watch-active";
    var HUD_HIDDEN_CLASS = "cinejoy-hud-hidden";
    var HUD_AUTO_HIDE_MS = 3000;
    var SELECTOR = "a[href], button, input, select, textarea, summary, [role=\"button\"], [role=\"switch\"], [role=\"link\"], [role=\"tab\"], [role=\"menuitem\"], [role=\"menuitemradio\"], [role=\"menuitemcheckbox\"], [role=\"option\"], [role=\"slider\"], [onclick], [tabindex], .turnstile-slot, [data-sitekey], iframe[src*=\"challenges.cloudflare.com\"]";

    var state = {
        initialized: true,
        spatialMap: [],
        cacheTime: 0,
        currentElement: null,
        lastBrowseElement: null,
        observer: null,
        refreshTimer: null,
        hudWakeTimer: null,
        hudWakeFocusRetryTimer: null,
        hudRetryWakeTimer: null,
        lastWatchReported: null,
        hudHidden: false,
        hudAutoHideTimer: null,
        lastHudElement: null,
        boundVideoRef: null,
        boundVideoCleanup: null,
        boundTrackMo: null,
        wakeStep: 0,
        lastInputFocused: false,
        stylesInjected: false,
        contentReadySent: false,
        contentReadyRafId: null,
        overlayTransitionUntil: 0,
        lastPathname: location.pathname || "",
        focusListenerInstalled: false,
        endCtaCheckAt: 0,
        endCtaRevealed: null,
        endCtaFocused: null,
        escapeProbe: null,
        lastTextInput: null,
        inputRestoreMo: null,
        lastDirectionalSeekAt: 0,
        pageOpenedAt: Date.now(),
        waitingSince: 0,
        startSpot: null,
        cameBack: false,
        leftFrom: {},
        heldGrip: null
    };

    function isWatchRoute() {
        return location.pathname.indexOf("/watch/") !== -1;
    }

    function isVideoActivelyPlayable(vid) {
        return !!(vid && !vid.error && (vid.videoWidth > 0 || vid.readyState >= 2));
    }

    function isInHeaderBar(el) {
        return !!(el && el.closest && el.closest(".header-row, .mobile-nav-bar"));
    }

    function isPageFrame(el) {
        return isInHeaderBar(el) || !!(el && el.closest && el.closest("footer, aside"));
    }

    function isTextInputControl(el) {
        if (!el) {
            return false;
        }
        if (el.tagName === "TEXTAREA") {
            return true;
        }
        if (el.tagName === "INPUT") {
            var t = (el.type || "text").toLowerCase();
            return t !== "range" && t !== "checkbox" && t !== "radio" && t !== "hidden" && t !== "button" && t !== "submit";
        }
        return false;
    }

    function isTurnstileElement(el) {
        if (!el) {
            return false;
        }
        if (el.tagName === "IFRAME") {
            var src = (el.getAttribute("src") || "").toLowerCase();
            if (src.indexOf("challenges.cloudflare.com") !== -1) {
                return true;
            }
        }
        if (el.classList && el.classList.contains("turnstile-slot")) {
            return true;
        }
        if (el.hasAttribute && el.hasAttribute("data-sitekey")) {
            return true;
        }
        return false;
    }

    function reportSurfaceTransparency(onWatch) {
        if (state.lastWatchReported === onWatch) {
            return;
        }
        state.lastWatchReported = onWatch;
        try {
            if (!postNativeAction("setWatchSurfaceTransparent", { transparent: !!onWatch }) && window.__cinejoyNative && window.__cinejoyNative.setWatchSurfaceTransparent) {
                window.__cinejoyNative.setWatchSurfaceTransparent(_tk, !!onWatch);
            }
        } catch (e) {}
    }

    function reportInputFocused(focused, restoreIme) {
        var next = !!focused;
        state.lastInputFocused = next;
        var payload = { focused: next };
        if (next && restoreIme) {
            payload.restoreIme = true;
        }
        try {
            if (!postNativeAction("setInputFocused", payload) && window.__cinejoyNative && window.__cinejoyNative.setInputFocused) {
                window.__cinejoyNative.setInputFocused(_tk, next);
            }
        } catch (e) {}
    }

    function reconcileInputFocus(force) {
        var active = document.activeElement;
        var shouldFocus = !!(active && document.body && document.body.contains(active) && isTextInputControl(active));
        if (force || state.lastInputFocused !== shouldFocus) {
            reportInputFocused(shouldFocus);
        }
        return shouldFocus;
    }

    function reportVideoPlaying(playing) {
        try {
            if (!postNativeAction("setWebVideoPlaying", { playing: !!playing }) && window.__cinejoyNative && window.__cinejoyNative.setWebVideoPlaying) {
                window.__cinejoyNative.setWebVideoPlaying(_tk, !!playing);
            }
        } catch (e) {}
    }

    function emitContentReadyOnce() {
        if (state.contentReadySent) {
            return;
        }
        var nodes = document.querySelectorAll('a[href*="/movie/"], a[href*="/tv/"], a[href*="/watch/"], button');
        if (nodes.length >= 4) {
            state.contentReadySent = true;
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
        if (state.contentReadySent || state.contentReadyRafId) {
            return;
        }
        var run = function() {
            state.contentReadyRafId = null;
            emitContentReadyOnce();
            if (state.contentReadySent) {
                syncBodyObserver();
            }
        };
        if (typeof requestAnimationFrame === "function") {
            state.contentReadyRafId = requestAnimationFrame(run);
        } else {
            state.contentReadyRafId = setTimeout(run, 16);
        }
    }

    function dispatchPointerSweep(root) {
        state.wakeStep = (state.wakeStep || 0) + 1;
        var wx = 280 + ((state.wakeStep % 5) * 40);
        var wy = 220 + ((state.wakeStep % 3) * 30);
        var points = [[wx, wy], [wx + 32, wy + 18]];
        var targets = [root, document];
        for (var i = 0; i < targets.length; i++) {
            var t = targets[i];
            for (var p = 0; p < points.length; p++) {
                var px = points[p][0];
                var py = points[p][1];
                try {
                    t.dispatchEvent(new MouseEvent(p === 0 ? "mouseenter" : "mousemove", { bubbles: true, cancelable: true, view: window, clientX: px, clientY: py }));
                    t.dispatchEvent(new MouseEvent("mousemove", { bubbles: true, cancelable: true, view: window, clientX: px, clientY: py }));
                } catch (e) {}
                try {
                    if (typeof PointerEvent !== "undefined") {
                        t.dispatchEvent(new PointerEvent(p === 0 ? "pointerenter" : "pointermove", { bubbles: true, cancelable: true, view: window, clientX: px, clientY: py, pointerType: "mouse", isPrimary: true }));
                        t.dispatchEvent(new PointerEvent("pointermove", { bubbles: true, cancelable: true, view: window, clientX: px, clientY: py, pointerType: "mouse", isPrimary: true }));
                    }
                } catch (e2) {}
            }
        }
        try {
            if (!postNativeAction("pulseMouseHover") && window.__cinejoyNative && window.__cinejoyNative.pulseMouseHover) {
                window.__cinejoyNative.pulseMouseHover(_tk);
            }
        } catch (e3) {}
    }

    function wakePlayerHud() {
        var root = document.querySelector(".player-root") || document.body;
        if (!root) {
            return;
        }
        dispatchPointerSweep(root);
        if (state.hudRetryWakeTimer) {
            clearTimeout(state.hudRetryWakeTimer);
            state.hudRetryWakeTimer = null;
        }
        if (isWatchRoute()) {
            state.hudRetryWakeTimer = setTimeout(function() {
                state.hudRetryWakeTimer = null;
                var currentRoot = document.querySelector(".player-root");
                if (isWatchRoute() && currentRoot && ((currentRoot.classList && currentRoot.classList.contains("cursor-none")) || currentRoot.querySelectorAll("button").length === 0)) {
                    dispatchPointerSweep(currentRoot);
                }
            }, 110);
        }
    }

    function isSeekControlElement(el) {
        if (!el || !isWatchRoute()) {
            return false;
        }
        if (el.closest && el.closest('.settings-popover, .server-panel, [role="dialog"], [aria-modal="true"], #cinejoy-app-updates, #cinejoy-update-card')) {
            return false;
        }
        var aria = el.getAttribute ? (el.getAttribute("aria-label") || "").toLowerCase() : "";
        if (aria.indexOf("volume") !== -1) {
            return false;
        }
        if (el.getAttribute && el.getAttribute("data-cj-seekbar") === "1") {
            return true;
        }
        var inPlayerRoot = !!(el.closest && el.closest(".player-root"));
        if (!inPlayerRoot) {
            return false;
        }
        if (el.tagName === "INPUT" && el.type === "range") {
            return true;
        }
        if (el.getAttribute && el.getAttribute("role") === "slider") {
            return true;
        }
        return aria.indexOf("seek") !== -1;
    }

    function findNativeSeekControl() {
        var existing = document.querySelector('[data-cj-seekbar="1"]');
        if (existing) {
            return existing;
        }
        var playerRoot = document.querySelector(".player-root");
        if (!playerRoot) {
            return null;
        }
        var seekExact = playerRoot.querySelector('input[aria-label="Seek Video"]');
        if (seekExact && !seekExact.closest(".settings-popover, .server-panel")) {
            return seekExact.parentElement || seekExact;
        }
        var rangeInputs = playerRoot.querySelectorAll('input[type="range"]');
        for (var r = 0; r < rangeInputs.length; r++) {
            var ri = rangeInputs[r];
            var rAria = (ri.getAttribute("aria-label") || "").toLowerCase();
            if (!ri.closest(".settings-popover, .server-panel") && rAria.indexOf("volume") === -1) {
                return ri.parentElement || ri;
            }
        }
        var sliders = playerRoot.querySelectorAll('[role="slider"]');
        for (var i = 0; i < sliders.length; i++) {
            var sAria = (sliders[i].getAttribute("aria-label") || "").toLowerCase();
            if (!sliders[i].closest(".settings-popover, .server-panel") && sAria.indexOf("volume") === -1) {
                return sliders[i];
            }
        }
        return null;
    }

    function findNativePlayPauseButton() {
        return document.querySelector('button[aria-label="Pause"], button[aria-label="Play"]');
    }

    var CHOICE_SETTLE_MS = 1200;

    function isPlayerMissing() {
        if (!isWatchRoute()) {
            return false;
        }
        var vid = findActiveVideo();
        if (!vid) {
            return !findNativeSeekControl() && !findNativePlayPauseButton();
        }
        return !isVideoActivelyPlayable(vid) && typeof window.__cinejoyIsErrorPage === "function" && window.__cinejoyIsErrorPage();
    }

    var PLAYER_WAIT_MS = 30000;

    function isWayOut(item) {
        return /^\s*(go back|back|go home|back to home)\s*$/i.test(item.el.getAttribute("aria-label") || item.el.innerText || "");
    }

    function isPlayerOnItsWay(overlay) {
        if (Date.now() - state.waitingSince >= PLAYER_WAIT_MS || (typeof window.__cinejoyIsErrorPage === "function" && window.__cinejoyIsErrorPage())) {
            return false;
        }
        return scanElements(false, overlay).every(isWayOut);
    }

    function isPopUp(overlay) {
        return !!overlay && !!overlay.matches && overlay.matches('.preview, .add-menu, .login-backdrop, .menu-panel, .settings-popover, .server-panel, #cinejoy-update-card, [role="dialog"], [aria-modal="true"], [role="menu"]');
    }

    function holdChoices() {
        state.choiceReadyAt = Date.now() + CHOICE_SETTLE_MS;
    }

    var SEEK_REPEAT_MIN_GAP_MS = 300;

    function shouldDispatchDirectionalSeek(isRepeat, nowMs) {
        if (isRepeat && nowMs - (state.lastDirectionalSeekAt || 0) < SEEK_REPEAT_MIN_GAP_MS) {
            return false;
        }
        state.lastDirectionalSeekAt = nowMs;
        return true;
    }

    function dispatchNativeDirectionalSeek(isRight, isRepeat) {
        if (!shouldDispatchDirectionalSeek(!!isRepeat, Date.now())) {
            return false;
        }
        var keyName = isRight ? "ArrowRight" : "ArrowLeft";
        var keyCodeNum = isRight ? 39 : 37;
        try {
            var kd = new KeyboardEvent("keydown", {
                key: keyName,
                code: keyName,
                keyCode: keyCodeNum,
                which: keyCodeNum,
                bubbles: true,
                cancelable: true
            });
            document.dispatchEvent(kd);
            var ku = new KeyboardEvent("keyup", {
                key: keyName,
                code: keyName,
                keyCode: keyCodeNum,
                which: keyCodeNum,
                bubbles: true,
                cancelable: true
            });
            document.dispatchEvent(ku);
        } catch (e) {}
        return true;
    }

    function getPlayerRoot(vid) {
        return document.querySelector(".player-root") || (vid ? vid.parentElement : null);
    }

    var END_CTA_TEXT_RE = /^(?:next(?:\s+episode)?|next\s+ep\.?|up\s+next|play\s+next(?:\s+episode)?|watch\s+next(?:\s+episode)?|skip\s+(?:credits|outro|to\s+next(?:\s+episode)?))(?:\s|\W|\b)/i;
    var END_CTA_TOKEN_RE = /(?:^|[^a-z])(?:next-?episode|up-?next|skip-?credits|skip-?outro)(?:[^a-z]|\b)/i;
    var NEAR_END_RATIO = 0.85;
    var NEAR_END_REMAINING_SECONDS = 120;

    function isNearPlaybackEnd(vid) {
        if (!vid) {
            return false;
        }
        if (vid.ended) {
            return true;
        }
        var d = vid.duration;
        var t = vid.currentTime || 0;
        if (!isFinite(d) || d <= 0 || !isFinite(t) || t <= 0) {
            return false;
        }
        return (t / d) >= NEAR_END_RATIO || (d - t) <= NEAR_END_REMAINING_SECONDS;
    }

    function isEndOfPlaybackCta(el) {
        if (!el || el.nodeType !== 1 || !el.getAttribute) {
            return false;
        }
        var tag = el.tagName;
        if (tag !== "BUTTON" && tag !== "A" && el.getAttribute("role") !== "button") {
            return false;
        }
        if (el.disabled || el.getAttribute("aria-disabled") === "true") {
            return false;
        }
        var label = ((el.getAttribute("aria-label") || "") + " " + (el.getAttribute("title") || "")).replace(/\s+/g, " ").trim();
        var txt = (el.textContent || "").replace(/\s+/g, " ").trim();
        if (txt.length > 60) {
            txt = "";
        }
        if ((txt && END_CTA_TEXT_RE.test(txt)) || (label && END_CTA_TEXT_RE.test(label))) {
            return true;
        }
        var cls = (typeof el.className === "string") ? el.className : "";
        return END_CTA_TOKEN_RE.test(cls) || END_CTA_TOKEN_RE.test(el.id || "") || END_CTA_TOKEN_RE.test(el.getAttribute("data-testid") || "");
    }

    function findEndOfPlaybackCta() {
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var nodes = document.querySelectorAll('button, a[href], [role="button"]');
        for (var i = 0; i < nodes.length; i++) {
            var el = nodes[i];
            if (!isEndOfPlaybackCta(el)) {
                continue;
            }
            var r = el.getBoundingClientRect();
            if (r.width < 12 || r.height < 12 || r.bottom <= 0 || r.top >= vh || r.right <= 0 || r.left >= vw) {
                continue;
            }
            var st = window.getComputedStyle(el);
            if (!st || st.display === "none") {
                continue;
            }
            return el;
        }
        return null;
    }

    function activeEndOfPlaybackCta() {
        if (!isWatchRoute()) {
            return null;
        }
        var vid = findActiveVideo();
        if (!isNearPlaybackEnd(vid)) {
            return null;
        }
        return findEndOfPlaybackCta();
    }

    function revealEndOfPlaybackCta(vid) {
        if (vid && state.endRevealSuppressedFor === vid && !vid.ended) {
            return false;
        }
        if (!isWatchRoute() || !isNearPlaybackEnd(vid)) {
            state.endCtaRevealed = null;
            return false;
        }
        var cta = findEndOfPlaybackCta();
        if (!cta) {
            state.endCtaRevealed = null;
            return false;
        }
        cta.setAttribute("data-cj-end-cta", "1");
        if (state.currentElement === cta) {
            cta.classList.add(FOCUS_CLASS);
        }
        if (state.endCtaRevealed === cta && !state.hudHidden) {
            return true;
        }
        state.endCtaRevealed = cta;
        if (state.hudHidden || document.documentElement.classList.contains(HUD_HIDDEN_CLASS)) {
            showPlayerControls(false);
        } else {
            clearHudAutoHideTimer();
        }
        state.cacheTime = 0;
        return true;
    }

    function endCtaGroup(cta) {
        var node = cta ? cta.parentElement : null;
        for (var depth = 0; node && depth < 4; depth++) {
            if (node === document.body || node === document.documentElement) {
                return null;
            }
            if (node.querySelectorAll('button, a[href], [role="button"]').length >= 2) {
                return node;
            }
            node = node.parentElement;
        }
        return null;
    }

    function endChoiceButtons(cta) {
        if (!cta) {
            return [];
        }
        var group = endCtaGroup(cta);
        if (!group) {
            return [cta];
        }
        var nodes = group.querySelectorAll('button, a[href], [role="button"]');
        var out = [];
        for (var i = 0; i < nodes.length; i++) {
            var n = nodes[i];
            if (n.disabled || n.getAttribute("aria-disabled") === "true") {
                continue;
            }
            var r = n.getBoundingClientRect();
            if (r.width < 4 || r.height < 4) {
                continue;
            }
            out.push(n);
        }
        if (out.indexOf(cta) < 0) {
            out.push(cta);
        }
        return out;
    }

    function endChoiceIndex(buttons, current) {
        var candidates = [current, document.activeElement];
        for (var ci = 0; ci < candidates.length; ci++) {
            var c = candidates[ci];
            if (!c) {
                continue;
            }
            for (var bi = 0; bi < buttons.length; bi++) {
                if (buttons[bi] === c || buttons[bi].contains(c)) {
                    return bi;
                }
            }
        }
        return -1;
    }

    function endChoiceTarget(buttons, index, direction) {
        if (!buttons.length) {
            return null;
        }
        if (index < 0) {
            return direction === "down" ? buttons[0] : null;
        }
        if (direction === "down" || direction === "right") {
            return buttons[Math.min(index + 1, buttons.length - 1)];
        }
        if (index > 0) {
            return buttons[index - 1];
        }
        return direction === "up" ? "leave" : buttons[0];
    }

    var RESUME_CHOICE_RE = /^(?:resume(?:\s+watching)?|continue(?:\s+watching)?|replay|restart|start\s+over|watch\s+again|play\s+from\s+(?:the\s+)?(?:start|beginning))$/i;

    function choiceLabelOf(el) {
        if (!el) {
            return "";
        }
        var txt = (el.textContent || "").replace(/\s+/g, " ").trim();
        if (!txt || txt.length > 40) {
            txt = ((el.getAttribute && el.getAttribute("aria-label")) || "").replace(/\s+/g, " ").trim();
        }
        return txt;
    }

    function isReplayOrResumeLabel(el) {
        return RESUME_CHOICE_RE.test(choiceLabelOf(el));
    }

    function findResumeChoice(scope) {
        var root = scope || document;
        if (!root || !root.querySelectorAll) {
            return null;
        }
        var nodes = root.querySelectorAll('button, a[href], [role="button"]');
        for (var i = 0; i < nodes.length; i++) {
            var el = nodes[i];
            if (el.disabled || el.getAttribute("aria-disabled") === "true" || !isReplayOrResumeLabel(el)) {
                continue;
            }
            var r = el.getBoundingClientRect();
            if (r.width < 4 || r.height < 4) {
                continue;
            }
            var group = endCtaGroup(el);
            if (!group || group.querySelector('video, input[type="range"], [role="slider"], [data-cj-seekbar="1"], button[aria-label="Pause"], button[aria-label="Play"]')) {
                continue;
            }
            var others = group.querySelectorAll('button, a[href], [role="button"]');
            for (var j = 0; j < others.length; j++) {
                if (others[j] === el) {
                    continue;
                }
                var label = choiceLabelOf(others[j]);
                if (RESUME_CHOICE_RE.test(label) || END_CTA_TEXT_RE.test(label)) {
                    return el;
                }
            }
        }
        return null;
    }

    function activeEndChoiceAnchor(overlay) {
        if (overlay) {
            return findResumeChoice(overlay);
        }
        if (!isWatchRoute()) {
            return null;
        }
        return findResumeChoice(null) || activeEndOfPlaybackCta();
    }

    function endChoiceMoveTarget(buttons, current, direction, inOverlay) {
        var index = endChoiceIndex(buttons, current);
        if (inOverlay && index < 0) {
            return buttons.length ? buttons[0] : null;
        }
        var target = endChoiceTarget(buttons, index, direction);
        if (target === "leave" && inOverlay) {
            return buttons[0];
        }
        return target;
    }

    function isProtectedPlayerNode(node, vid) {
        if (!node || node.nodeType !== 1) {
            return true;
        }
        if (node === vid || (vid && node.contains(vid))) {
            return true;
        }
        if (node.id === "cinejoy-update-card" || (node.closest && node.closest("#cinejoy-update-card"))) {
            return true;
        }
        if (node.classList && (node.classList.contains("lp-subtitle") || node.classList.contains("animate-spin") || node.classList.contains("settings-popover") || node.classList.contains("server-panel"))) {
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

    function markPlayerControlContainers() {
        if (!isWatchRoute()) {
            return;
        }
        var vid = findActiveVideo();
        var playerRoot = getPlayerRoot(vid);
        if (!playerRoot) {
            return;
        }
        var controls = playerRoot.querySelectorAll('button, input[type="range"], [role="slider"], [data-cj-seekbar="1"]');
        for (var i = 0; i < controls.length; i++) {
            var cur = controls[i];
            var topBar = null;
            while (cur && cur !== playerRoot && cur !== document.body && cur !== document.documentElement) {
                if (isProtectedPlayerNode(cur, vid)) {
                    break;
                }
                topBar = cur;
                cur = cur.parentElement;
            }
            if (topBar && topBar.getAttribute("data-cj-hud-chrome") !== "1") {
                topBar.setAttribute("data-cj-hud-chrome", "1");
            }
        }
        var children = playerRoot.children || [];
        for (var j = 0; j < children.length; j++) {
            var ch = children[j];
            if (isProtectedPlayerNode(ch, vid)) {
                continue;
            }
            var cls = (ch.className && typeof ch.className === "string") ? ch.className.toLowerCase() : "";
            var hasControls = !!(ch.querySelector && ch.querySelector('button, input[type="range"], [role="slider"], [data-cj-seekbar="1"]'));
            var isBarOrGradient = cls.indexOf("gradient") !== -1 || cls.indexOf("scrim") !== -1 || cls.indexOf("control") !== -1 || cls.indexOf("hud") !== -1 || cls.indexOf("bar") !== -1;
            if ((hasControls || isBarOrGradient) && ch.getAttribute("data-cj-hud-chrome") !== "1") {
                ch.setAttribute("data-cj-hud-chrome", "1");
            }
        }
    }

    function clearHudWakeTimers() {
        if (state.hudWakeTimer) {
            clearTimeout(state.hudWakeTimer);
            state.hudWakeTimer = null;
        }
        if (state.hudWakeFocusRetryTimer) {
            clearTimeout(state.hudWakeFocusRetryTimer);
            state.hudWakeFocusRetryTimer = null;
        }
        if (state.hudRetryWakeTimer) {
            clearTimeout(state.hudRetryWakeTimer);
            state.hudRetryWakeTimer = null;
        }
    }

    function clearHudAutoHideTimer() {
        if (state.hudAutoHideTimer) {
            clearTimeout(state.hudAutoHideTimer);
            state.hudAutoHideTimer = null;
        }
    }

    function hidePlayerControls() {
        clearHudAutoHideTimer();
        clearHudWakeTimers();
        if (!isWatchRoute()) {
            return false;
        }
        var vid = findActiveVideo();
        if (!isVideoActivelyPlayable(vid) || vid.paused) {
            return false;
        }
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        if (findActiveOverlay(vw, vh)) {
            state.hudAutoHideTimer = setTimeout(hidePlayerControls, HUD_AUTO_HIDE_MS);
            return false;
        }
        if (isNearPlaybackEnd(vid) && findEndOfPlaybackCta()) {
            return false;
        }
        markPlayerControlContainers();
        state.hudHidden = true;
        if (state.currentElement && document.body.contains(state.currentElement)) {
            state.lastHudElement = state.currentElement;
        }
        clearFocusClass();
        if (document.activeElement && document.activeElement !== document.body && typeof document.activeElement.blur === "function") {
            try {
                document.activeElement.blur();
            } catch (e) {}
        }
        document.documentElement.classList.add(HUD_HIDDEN_CLASS);
        disconnectObserver();
        return true;
    }

    function scheduleHudAutoHide() {
        clearHudAutoHideTimer();
        if (!isWatchRoute()) {
            return;
        }
        var vid = findActiveVideo();
        if (!isVideoActivelyPlayable(vid) || vid.paused) {
            return;
        }
        if (isNearPlaybackEnd(vid) && findEndOfPlaybackCta()) {
            return;
        }
        state.hudAutoHideTimer = setTimeout(hidePlayerControls, HUD_AUTO_HIDE_MS);
    }

    function showPlayerControls(shouldScheduleHide) {
        clearHudAutoHideTimer();
        state.hudHidden = false;
        document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
        wakePlayerHud();
        installObserver();
        if (shouldScheduleHide !== false) {
            scheduleHudAutoHide();
        }
    }

    function resetHudAutoHide() {
        clearHudAutoHideTimer();
        clearHudWakeTimers();
        state.hudHidden = false;
        state.lastHudElement = null;
        document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
        var tagged = document.querySelectorAll('[data-cj-hud-chrome="1"]');
        for (var i = 0; i < tagged.length; i++) {
            tagged[i].removeAttribute("data-cj-hud-chrome");
        }
        installObserver();
    }

    function detachBoundVideo() {
        if (state.boundVideoCleanup) {
            state.boundVideoCleanup();
            state.boundVideoCleanup = null;
        }
        if (state.boundTrackMo) {
            state.boundTrackMo.disconnect();
            state.boundTrackMo = null;
            state.boundParentMo.disconnect();
        }
        state.boundVideoRef = null;
        state.endCtaRevealed = null;
        state.endCtaFocused = null;
        state.endCtaCheckAt = 0;
        state.endRevealSuppressedFor = null;
    }

    function bindVideoPlaybackEvents(vid) {
        if (!vid || state.boundVideoRef === vid) {
            return;
        }
        detachBoundVideo();
        state.boundVideoRef = vid;
        if (window.__cinejoyBindVideoFit) {
            window.__cinejoyBindVideoFit(vid);
        }
        if (window.__cinejoyAttachVideoStallRecovery) {
            window.__cinejoyAttachVideoStallRecovery(vid);
        }
        var onLoaded = function() { syncWatchPageState(); };
        var onErr = function() { reportVideoPlaying(false); syncWatchPageState(); };
        var onPlay = function() { reportVideoPlaying(true); syncWatchPageState(); scheduleHudAutoHide(); };
        var onPlaying = function() { reportVideoPlaying(true); syncWatchPageState(); scheduleHudAutoHide(); };
        var onPause = function() { reportVideoPlaying(false); showPlayerControls(false); };
        var onEnded = function() { reportVideoPlaying(false); showPlayerControls(false); revealEndOfPlaybackCta(vid); };
        var onTimeUpdate = function() {
            var nowMs = Date.now();
            if (nowMs - state.endCtaCheckAt < 1000) {
                return;
            }
            state.endCtaCheckAt = nowMs;
            if (isNearPlaybackEnd(vid)) {
                revealEndOfPlaybackCta(vid);
            } else if (state.endCtaRevealed) {
                state.endCtaRevealed = null;
            }
        };
        vid.addEventListener("loadeddata", onLoaded);
        vid.addEventListener("error", onErr);
        vid.addEventListener("play", onPlay);
        vid.addEventListener("playing", onPlaying);
        vid.addEventListener("pause", onPause);
        vid.addEventListener("ended", onEnded);
        vid.addEventListener("timeupdate", onTimeUpdate);
        state.boundVideoCleanup = function() {
            try { vid.removeEventListener("loadeddata", onLoaded); } catch (e1) {}
            try { vid.removeEventListener("error", onErr); } catch (e2) {}
            try { vid.removeEventListener("play", onPlay); } catch (e3) {}
            try { vid.removeEventListener("playing", onPlaying); } catch (e4) {}
            try { vid.removeEventListener("pause", onPause); } catch (e5) {}
            try { vid.removeEventListener("ended", onEnded); } catch (e6) {}
            try { vid.removeEventListener("timeupdate", onTimeUpdate); } catch (e7) {}
        };
        if (typeof MutationObserver !== "undefined") {
            state.boundTrackMo = new MutationObserver(function() {
                pruneSubtitleTracks(vid);
            });
            state.boundTrackMo.observe(vid, { childList: true, subtree: false });
            state.boundParentMo = new MutationObserver(function() {
                if (!document.contains(vid)) {
                    reportVideoPlaying(false);
                    resetHudAutoHide();
                    syncWatchPageState();
                    syncBodyObserver();
                }
            });
            for (var up = vid.parentElement; up; up = up.parentElement) {
                state.boundParentMo.observe(up, { childList: true });
            }
        }
    }

    function isNodeVisiblyRendered(node, stopRoot) {
        var cur = node;
        while (cur && cur !== document.documentElement) {
            var style = window.getComputedStyle(cur);
            if (!style || style.display === "none" || style.visibility === "hidden" || parseFloat(style.opacity || "1") <= 0.05) {
                return false;
            }
            if (cur === stopRoot) {
                break;
            }
            cur = cur.parentElement;
        }
        return true;
    }

    function isHudVisible() {
        if (state.hudHidden) {
            return false;
        }
        var playerRoot = getPlayerRoot(findActiveVideo());
        if (playerRoot && playerRoot.classList && playerRoot.classList.contains("cursor-none")) {
            return false;
        }
        var nodes = document.querySelectorAll('[data-cj-seekbar="1"], button[aria-label="Pause"], button[aria-label="Play"]');
        for (var i = 0; i < nodes.length; i++) {
            var el = nodes[i];
            if (!el.getBoundingClientRect) {
                continue;
            }
            var r = el.getBoundingClientRect();
            if (r.width <= 0 || r.height <= 0) {
                continue;
            }
            if (isNodeVisiblyRendered(el, playerRoot)) {
                return true;
            }
        }
        return false;
    }

    function releaseOverlaySafely(destroyVideo) {
        if (destroyVideo) {
            try {
                if (window.__cinejoyReleaseMedia) {
                    window.__cinejoyReleaseMedia(false);
                }
            } catch (eRel) {}
            detachBoundVideo();
        }
        try {
            if (!postNativeAction("releaseVideoOverlay") && window.__cinejoyNative && window.__cinejoyNative.releaseVideoOverlay) {
                window.__cinejoyNative.releaseVideoOverlay(_tk);
            }
        } catch (eNat) {}
    }

    function pruneSubtitleTracks(video) {
        if (window.__cinejoyPruneSubtitleTracks) {
            window.__cinejoyPruneSubtitleTracks(video);
        }
    }

    function clearTransparentSurfaceMarks() {
        document.documentElement.classList.remove(WATCH_CLASS);
        var cleaned = document.querySelectorAll('[data-cj-trans="1"]');
        for (var i = 0; i < cleaned.length; i++) {
            cleaned[i].removeAttribute("data-cj-trans");
            cleaned[i].style.removeProperty("background");
            cleaned[i].style.removeProperty("background-color");
            cleaned[i].style.removeProperty("background-image");
        }
    }

    function syncWatchPageState() {
        if (state.boundVideoRef && (!document.body || !document.body.contains(state.boundVideoRef))) {
            detachBoundVideo();
            state.waitingSince = Date.now();
            reportVideoPlaying(false);
            resetHudAutoHide();
        }
        var onWatch = isWatchRoute();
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
            reportSurfaceTransparency(true);
            var seekWrapper = findNativeSeekControl();
            if (seekWrapper && seekWrapper.getAttribute("data-cj-seekbar") !== "1") {
                seekWrapper.setAttribute("role", "slider");
                seekWrapper.setAttribute("tabindex", "0");
                seekWrapper.setAttribute("aria-label", "Timeline Seek Bar");
                seekWrapper.setAttribute("data-cj-seekbar", "1");
                state.cacheTime = 0;
            }
            var vid = findActiveVideo();
            if (vid) {
                bindVideoPlaybackEvents(vid);
                pruneSubtitleTracks(vid);
                if (window.__cinejoyApplyVideoFit) {
                    window.__cinejoyApplyVideoFit(vid);
                }
                var cur = vid;
                while (cur && cur !== document.documentElement) {
                    if (cur.getAttribute("data-cj-trans") !== "1") {
                        cur.setAttribute("data-cj-trans", "1");
                        cur.style.setProperty("background", "transparent", "important");
                        cur.style.setProperty("background-color", "transparent", "important");
                        cur.style.setProperty("background-image", "none", "important");
                    }
                    cur = cur.parentElement;
                }
                markPlayerControlContainers();
                if (isVideoActivelyPlayable(vid) && !vid.paused && !state.hudHidden && !state.hudAutoHideTimer) {
                    scheduleHudAutoHide();
                }
            }
        } else {
            detachBoundVideo();
            if (window.__cinejoyBindVideoFit) {
                window.__cinejoyBindVideoFit(null);
            }
            reportSurfaceTransparency(false);
            reportVideoPlaying(false);
            resetHudAutoHide();
            clearTransparentSurfaceMarks();
            var strayVideos = document.querySelectorAll("video");
            if (strayVideos.length > 0) {
                releaseOverlaySafely(true);
            }
        }
    }

    function injectStyles() {
        if (state.stylesInjected) {
            return;
        }
        var target = document.head || document.documentElement;
        if (!target) {
            return;
        }
        if (document.querySelector("style[" + STYLE_ATTR + "=\"true\"]")) {
            state.stylesInjected = true;
            return;
        }
        var style = document.createElement("style");
        style.setAttribute(STYLE_ATTR, "true");
        style.type = "text/css";
        style.textContent =
            ".glass-header, .glass-panel, .glass-card, .glass-bg, .bulletin, [class*=\"backdrop-blur\"] {" +
            " backdrop-filter: none !important;" +
            " -webkit-backdrop-filter: none !important;" +
            " }" +
            "html .dot-filling, html[data-flat-ui=\"on\"] .dot-filling {" +
            " animation: none !important;" +
            " transform: scaleX(1) !important;" +
            " }" +
            "[class*=\"blur-\"]:not([class*=\"backdrop-blur\"]), .ambient-bleed, .snowfall, .snowfall canvas {" +
            " display: none !important;" +
            " }" +
            ".player-root button[aria-label=\"Fullscreen\"], .player-root button[aria-label=\"Exit fullscreen\"], .player-root button[aria-label=\"Exit Fullscreen\"] {" +
            " display: none !important;" +
            " }" +
            ".player-root button[aria-label=\"Picture in Picture\"], .player-root button[title=\"Picture in Picture\"], .player-root button[aria-label*=\"picture in picture\" i], .player-root button[aria-label*=\"picture-in-picture\" i], .player-root button[title*=\"picture in picture\" i], .player-root button[title*=\"picture-in-picture\" i], .player-root [data-pip], .player-root .pip-button, .player-root .vjs-picture-in-picture-control {" +
            " display: none !important;" +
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
            "html .lp-subtitle {" +
            " text-shadow: 0 2px 4px rgba(0, 0, 0, 0.95) !important;" +
            " background-color: rgba(0, 0, 0, 0.72) !important;" +
            " padding: 2px 8px !important;" +
            " border-radius: 4px !important;" +
            " }" +
            "html." + WATCH_CLASS + ", html." + WATCH_CLASS + " > body, html." + WATCH_CLASS + " .app-shell, html." + WATCH_CLASS + " .player-root, html." + WATCH_CLASS + " video {" +
            " background: transparent !important;" +
            " background-color: transparent !important;" +
            " }" +
            "." + FOCUS_CLASS + " {" +
            " outline: 3px solid rgb(149, 255, 80) !important;" +
            " outline-offset: 2px !important;" +
            " border-radius: 6px !important;" +
            " transform: none !important;" +
            " z-index: 9999 !important;" +
            " }" +
            "html[data-flat-ui] .bg-white.text-black[class*=\"backdrop-blur\"], .player-root .bg-white.text-black." + FOCUS_CLASS + " {" +
            " background-color: rgb(255, 255, 255) !important;" +
            " }" +
            "[role=\"button\"]." + HELD_CLASS + "." + FOCUS_CLASS + " {" +
            " background-color: rgb(149, 255, 80) !important;" +
            " color: rgb(5, 5, 5) !important;" +
            " }" +
            ".player-root button." + FOCUS_CLASS + ", .player-root [role=\"button\"]." + FOCUS_CLASS + " {" +
            " outline: 2px solid rgba(255, 255, 255, 0.9) !important;" +
            " outline-offset: 2px !important;" +
            " background-color: rgba(255, 255, 255, 0.14) !important;" +
            " box-shadow: none !important;" +
            " border-radius: 9999px !important;" +
            " }" +
            ".player-root .settings-popover ." + FOCUS_CLASS + ", .player-root .server-panel ." + FOCUS_CLASS + "," +
            " .player-root .settings-popover button." + FOCUS_CLASS + ", .player-root .server-panel button." + FOCUS_CLASS + " {" +
            " outline: 2px solid rgba(255, 255, 255, 0.9) !important;" +
            " outline-offset: 2px !important;" +
            " background-color: rgba(255, 255, 255, 0.14) !important;" +
            " box-shadow: none !important;" +
            " border-radius: 10px !important;" +
            " }" +
            "[data-cj-seekbar=\"1\"]." + FOCUS_CLASS + " {" +
            " outline: none !important;" +
            " outline-offset: 0 !important;" +
            " background-color: transparent !important;" +
            " box-shadow: none !important;" +
            " border-radius: 0 !important;" +
            " }" +
            "[data-cj-seekbar=\"1\"]." + FOCUS_CLASS + " > div {" +
            " height: 0.375rem !important;" +
            " }" +
            "[data-cj-seekbar=\"1\"]." + FOCUS_CLASS + " > div > div:last-child {" +
            " transform: translate(-50%, -50%) scale(1) !important;" +
            " }" +
            "[data-cj-hud-chrome=\"1\"] {" +
            " transition: opacity 180ms ease !important;" +
            " transition-duration: 180ms !important;" +
            " }" +
            "html." + WATCH_CLASS + "." + HUD_HIDDEN_CLASS + " [data-cj-hud-chrome=\"1\"] {" +
            " opacity: 0 !important;" +
            " visibility: hidden !important;" +
            " pointer-events: none !important;" +
            " }" +
            "html." + WATCH_CLASS + " [data-cj-end-cta=\"1\"] {" +
            " opacity: 1 !important;" +
            " pointer-events: auto !important;" +
            " }" +
            "html." + WATCH_CLASS + "." + HUD_HIDDEN_CLASS + " ." + FOCUS_CLASS + " {" +
            " outline: none !important;" +
            " }";
        target.appendChild(style);
        state.stylesInjected = true;
    }

    function matchesSelector(el, sel) {
        if (!el || el.nodeType !== 1) {
            return false;
        }
        var fn = el.matches || el.webkitMatchesSelector || el.msMatchesSelector;
        if (!fn) {
            return false;
        }
        try {
            return fn.call(el, sel);
        } catch (e) {
            return false;
        }
    }

    function isNodeDisplayed(el) {
        if (!el || !el.getBoundingClientRect || !document.body.contains(el)) {
            return false;
        }
        var style = window.getComputedStyle(el);
        if (!style || style.display === "none" || style.visibility === "hidden" || parseFloat(style.opacity || "1") <= 0.05) {
            return false;
        }
        var r = el.getBoundingClientRect();
        return r.width >= 40 && r.height >= 40;
    }

    function findFixedOverlayAncestor(node, vw, vh) {
        var cur = node;
        while (cur && cur !== document.body && cur !== document.documentElement) {
            if (cur.nodeType === 1) {
                if (cur.id === "cinejoy-update-card") {
                    return null;
                }
                var style = window.getComputedStyle(cur);
                if (style && style.position === "fixed" && style.display !== "none" && style.visibility !== "hidden") {
                    var rect = cur.getBoundingClientRect();
                    if (rect.width >= vw * 0.85 && rect.height >= vh * 0.85) {
                        if (cur.querySelector(SELECTOR) !== null) {
                            return cur;
                        }
                    }
                }
            }
            cur = cur.parentElement;
        }
        return null;
    }

    function shownPreviewCard() {
        var preview = document.querySelector(".preview");
        return preview && isNodeDisplayed(preview) && /^(fixed|absolute)$/.test(window.getComputedStyle(preview).position) ? preview : null;
    }

    function isPassingNote(rect, vw, vh) {
        return rect.width * rect.height < vw * vh * 0.05 && rect.height < vh * 0.16;
    }

    function computeActiveOverlay(vw, vh) {
        var preview = shownPreviewCard();
        if (preview && preview.querySelector(SELECTOR) !== null) {
            return preview;
        }

        var topModals = document.querySelectorAll(".add-menu, .login-backdrop");
        for (var tm = topModals.length - 1; tm >= 0; tm--) {
            if (isNodeDisplayed(topModals[tm]) && topModals[tm].querySelector(SELECTOR) !== null) {
                return topModals[tm];
            }
        }

        var specificModals = document.querySelectorAll(".menu-panel, .settings-popover, .server-panel");
        for (var sm = specificModals.length - 1; sm >= 0; sm--) {
            if (isNodeDisplayed(specificModals[sm]) && specificModals[sm].querySelector(SELECTOR) !== null) {
                return specificModals[sm];
            }
        }

        var updateCard = document.getElementById("cinejoy-update-card");
        if (updateCard &&
            updateCard.getAttribute("data-layout") === "full" &&
            updateCard.getAttribute("data-cj-toast") !== "1" &&
            isNodeDisplayed(updateCard) &&
            updateCard.querySelector(SELECTOR) !== null) {
            return updateCard;
        }

        var dialogs = document.querySelectorAll('[role="dialog"], [aria-modal="true"], [role="menu"]');
        var bestDialog = null;
        var bestZ = -1;
        for (var i = 0; i < dialogs.length; i++) {
            var d = dialogs[i];
            if (d.id === "cinejoy-update-card" && (d.getAttribute("data-layout") !== "full" || d.getAttribute("data-cj-toast") === "1")) {
                continue;
            }
            if (!isNodeDisplayed(d) || d.querySelector(SELECTOR) === null) {
                continue;
            }
            var ds = window.getComputedStyle(d);
            var dz = parseInt(ds.zIndex || "100", 10) || 100;
            if (dz >= bestZ) {
                bestZ = dz;
                bestDialog = d;
            }
        }
        if (bestDialog) {
            return bestDialog;
        }

        var fixedNodes = document.querySelectorAll('div[class*="fixed"]');
        var bestFixed = null;
        var bestFixedZ = 99;
        var hasVisibleFixedCandidate = false;
        for (var j = 0; j < fixedNodes.length; j++) {
            var f = fixedNodes[j];
            if (f.id === "cinejoy-update-card" || !isNodeDisplayed(f)) {
                continue;
            }
            var fs = window.getComputedStyle(f);
            if (!fs || fs.position !== "fixed" || fs.pointerEvents === "none" || isPassingNote(f.getBoundingClientRect(), vw, vh)) {
                continue;
            }
            hasVisibleFixedCandidate = true;
            var fz = parseInt(fs.zIndex || "0", 10) || 0;
            if (fz > bestFixedZ && f.querySelector(SELECTOR) !== null) {
                bestFixedZ = fz;
                bestFixed = f;
            }
        }
        if (bestFixed) {
            return bestFixed;
        }

        if (hasVisibleFixedCandidate) {
            var samples = [
                [8, vh - 8],
                [vw - 8, 8],
                [8, 8]
            ];
            for (var k = 0; k < samples.length; k++) {
                var hit = document.elementFromPoint(samples[k][0], samples[k][1]);
                if (hit) {
                    var modal = findFixedOverlayAncestor(hit, vw, vh);
                    if (modal) {
                        return modal;
                    }
                }
            }
        }
        return null;
    }

    function getVisibleElementRect(el, vw, vh, ignoreCull, watchNow) {
        if (!el || !el.getBoundingClientRect) {
            return null;
        }
        var rect = el.getBoundingClientRect();
        if (rect.width < 12 || rect.height < 2) {
            return null;
        }
        if (!ignoreCull) {
            if (rect.bottom < -360 || rect.top > vh + 360 || rect.right < -40 || rect.left > vw + 40) {
                return null;
            }
        } else {
            if (rect.bottom < -120 || rect.top > vh + 240) {
                return null;
            }
        }
        if (rect.width > vw * 0.92 && rect.height > vh * 0.85) {
            return null;
        }
        var onWatch = (typeof watchNow === "boolean") ? watchNow : isWatchRoute();
        var isSeek = onWatch && isSeekControlElement(el);
        var tag = el.tagName;
        var isRangeInput = tag === "INPUT" && el.type === "range";
        if (rect.height < (isRangeInput ? 2 : (isSeek ? 6 : 12))) {
            return null;
        }
        if (el.disabled || el.getAttribute("aria-disabled") === "true" || el.getAttribute("aria-hidden") === "true") {
            return null;
        }
        if (tag === "INPUT" && (el.type === "hidden" || (isRangeInput && isSeek))) {
            return null;
        }
        if (tag === "BUTTON") {
            var bAria = (el.getAttribute("aria-label") || "").toLowerCase();
            if (bAria === "scroll left" || bAria === "scroll right" || bAria.indexOf("go to slide ") === 0) {
                return null;
            }
            if ((bAria === "fullscreen" || bAria === "exit fullscreen") && onWatch) {
                return null;
            }
        }
        if (el.getAttribute("tabindex") === "-1" && !matchesSelector(el, "a[href], button, input, select, textarea, iframe, .turnstile-slot, [data-sitekey]")) {
            return null;
        }
        if (el.closest && el.closest("[inert]")) {
            return null;
        }
        if (tag === "DIV" && !isTurnstileElement(el)) {
            if (rect.width > vw * 0.70 && rect.height > vh * 0.50 && !isSeek) {
                return null;
            }
            if (!el.getAttribute("aria-label") && !el.getAttribute("title") &&
                el.querySelector("img, picture, svg") && !el.querySelector("button, a, input") &&
                !(el.innerText || "").replace(/\s+/g, "")) {
                return null;
            }
        }
        var style = window.getComputedStyle(el);
        if (!style || style.display === "none" || style.visibility === "hidden" || style.pointerEvents === "none") {
            return null;
        }
        if (parseFloat(style.opacity || "1") <= 0.05 && !isSeek) {
            return null;
        }
        if (el.offsetParent === null && style.position !== "fixed" && style.position !== "sticky" && tag !== "BODY") {
            return null;
        }
        return rect;
    }

    function isVisibleElement(el, vw, vh, ignoreCull) {
        return !!getVisibleElementRect(el, vw, vh, ignoreCull);
    }

    function deduplicateLinks(rawList, inPreview) {
        if (rawList.length <= 1) {
            return rawList;
        }
        var skip = {};
        var hrefBest = {};
        for (var i = 0; i < rawList.length; i++) {
            var item = rawList[i];
            if (item.el.tagName !== "A") {
                continue;
            }
            var href = item.el.getAttribute("href");
            if (!href) {
                continue;
            }
            if (inPreview || item.el.parentElement) {
                if (!hrefBest[href]) {
                    hrefBest[href] = [];
                }
                hrefBest[href].push({ idx: i, parent: item.el.parentElement, area: item.width * item.height, isAction: false, rawTxt: "" });
            }
        }

        for (var k in hrefBest) {
            var group = hrefBest[k];
            if (group.length < 2) {
                continue;
            }
            for (var gt = 0; gt < group.length; gt++) {
                group[gt].rawTxt = (rawList[group[gt].idx].el.innerText || "").replace(/\s+/g, " ").trim();
                group[gt].isAction = /^(resume|play|watch|more info)$/i.test(group[gt].rawTxt);
            }
            if (inPreview) {
                var hasNamed = false;
                for (var g1 = 0; g1 < group.length; g1++) {
                    if (group[g1].rawTxt.length > 0) {
                        hasNamed = true;
                        break;
                    }
                }
                if (hasNamed) {
                    for (var g2 = 0; g2 < group.length; g2++) {
                        if (group[g2].rawTxt.length === 0) {
                            skip[group[g2].idx] = true;
                        }
                    }
                }
            } else {
                for (var a = 0; a < group.length; a++) {
                    var ca = group[a];
                    if (ca.isAction) {
                        continue;
                    }
                    for (var b = 0; b < group.length; b++) {
                        if (a === b) {
                            continue;
                        }
                        var cb = group[b];
                        if (cb.parent === ca.parent && !cb.isAction && cb.area > ca.area * 1.25) {
                            skip[ca.idx] = true;
                            break;
                        }
                    }
                }
            }
        }

        var elemIdx = (typeof Map !== "undefined") ? new Map() : null;
        if (elemIdx) {
            for (var mi = 0; mi < rawList.length; mi++) {
                elemIdx.set(rawList[mi].el, mi);
            }
            for (var bi = 0; bi < rawList.length; bi++) {
                if (skip[bi]) {
                    continue;
                }
                var innerEl = rawList[bi].el;
                if (innerEl.tagName === "BUTTON") {
                    var innerAria = innerEl.getAttribute("aria-label") || "";
                    if (innerAria && innerEl.parentElement && innerEl.parentElement.closest) {
                        var outerBtn = innerEl.parentElement.closest("button");
                        while (outerBtn) {
                            var oIdx = elemIdx.get(outerBtn);
                            if (typeof oIdx === "number" && !skip[oIdx]) {
                                var outerAria = outerBtn.getAttribute("aria-label") || "";
                                if (outerAria && outerAria === innerAria) {
                                    skip[oIdx] = true;
                                }
                            }
                            outerBtn = outerBtn.parentElement && outerBtn.parentElement.closest ? outerBtn.parentElement.closest("button") : null;
                        }
                    }
                }
                if (isTurnstileElement(innerEl) && innerEl.parentElement && innerEl.parentElement.closest) {
                    var outerTs = innerEl.parentElement.closest(".turnstile-slot, [data-sitekey]");
                    while (outerTs) {
                        var tIdx = elemIdx.get(outerTs);
                        if (typeof tIdx === "number" && !skip[tIdx] && isTurnstileElement(outerTs)) {
                            skip[tIdx] = true;
                        }
                        outerTs = outerTs.parentElement && outerTs.parentElement.closest ? outerTs.parentElement.closest(".turnstile-slot, [data-sitekey]") : null;
                    }
                }
            }
        } else {
            for (var bi2 = 0; bi2 < rawList.length; bi2++) {
                var outer = rawList[bi2].el;
                if (skip[bi2]) {
                    continue;
                }
                if (outer.tagName === "BUTTON") {
                    var outerAria2 = outer.getAttribute("aria-label") || "";
                    if (outerAria2) {
                        for (var bj = 0; bj < rawList.length; bj++) {
                            if (bi2 === bj || skip[bj] || rawList[bj].el.tagName !== "BUTTON") {
                                continue;
                            }
                            var inner = rawList[bj].el;
                            if (outer.contains(inner) && outer !== inner) {
                                var innerAria2 = inner.getAttribute("aria-label") || "";
                                if (innerAria2 && outerAria2 === innerAria2) {
                                    skip[bi2] = true;
                                    break;
                                }
                            }
                        }
                    }
                } else if (isTurnstileElement(outer)) {
                    for (var tj = 0; tj < rawList.length; tj++) {
                        if (bi2 === tj || skip[tj]) {
                            continue;
                        }
                        if (outer.contains(rawList[tj].el) && isTurnstileElement(rawList[tj].el)) {
                            skip[bi2] = true;
                            break;
                        }
                    }
                }
            }
        }

        var filtered = [];
        for (var f = 0; f < rawList.length; f++) {
            if (!skip[f]) {
                filtered.push(rawList[f]);
            }
        }
        return filtered;
    }

    var CLOSE_TEXT_RE = /^(close|done|cancel|back|dismiss|later|hide)$/;

    function findOverlayCloseButton(overlay) {
        if (!overlay || !overlay.querySelector) {
            return null;
        }
        var closeBtn = overlay.querySelector('button[aria-label*="Close"], button[aria-label*="Back"], .cj-up-btn-secondary, .cj-up-pill-hide');
        if (closeBtn) {
            return closeBtn;
        }
        var allOverlayBtns = overlay.querySelectorAll('button, [role="button"]');
        for (var bi = 0; bi < allOverlayBtns.length; bi++) {
            var bTxt = (allOverlayBtns[bi].innerText || "").replace(/\s+/g, " ").trim().toLowerCase();
            if (CLOSE_TEXT_RE.test(bTxt)) {
                return allOverlayBtns[bi];
            }
        }
        if (overlay.parentElement && window.getComputedStyle(overlay).position !== "fixed") {
            var parentBtns = overlay.parentElement.querySelectorAll('button, [role="button"]');
            for (var pi = 0; pi < parentBtns.length; pi++) {
                var pTxt = (parentBtns[pi].innerText || "").replace(/\s+/g, " ").trim().toLowerCase();
                var pAria = (parentBtns[pi].getAttribute("aria-label") || "").toLowerCase();
                if (pTxt === "close" || pAria.indexOf("close") !== -1) {
                    return parentBtns[pi];
                }
            }
        }
        return null;
    }

    function appendOutsideCloseEntry(map, overlay, vw, vh) {
        var closeBtn = findOverlayCloseButton(overlay);
        if (!closeBtn || overlay.contains(closeBtn)) {
            return map;
        }
        for (var i = 0; i < map.length; i++) {
            if (map[i].el === closeBtn) {
                return map;
            }
        }
        var rect = getVisibleElementRect(closeBtn, vw, vh, true);
        if (!rect) {
            return map;
        }
        map.push({
            el: closeBtn,
            left: rect.left,
            top: rect.top,
            right: rect.right,
            bottom: rect.bottom,
            width: rect.width,
            height: rect.height,
            cx: rect.left + rect.width * 0.5,
            cy: rect.top + rect.height * 0.5
        });
        return map;
    }

    function isInOverlayScope(overlay, el) {
        if (!overlay || !el) {
            return false;
        }
        return overlay.contains(el) || el === findOverlayCloseButton(overlay);
    }

    var SCAN_CACHE_MAX_AGE_MS = 1500;
    var LAYOUT_ATTRS = ["class", "style", "hidden", "aria-hidden", "aria-expanded", "open", "disabled"];
    var PRESCAN_WINDOW_MS = 4000;
    var PRESCAN_DELAY_MS = 40;
    var PRESCAN_MIN_GAP_MS = 200;
    function markLayoutDirty() {
        state.layoutEpoch = (state.layoutEpoch || 0) + 1;
        schedulePrescan();
    }
    function runPrescan() {
        state.prescanTimer = null;
        state.lastPrescanAt = Date.now();
        if (isWatchRoute() || document.hidden || Date.now() - state.lastMoveAt >= PRESCAN_WINDOW_MS) {
            return;
        }
        scanElements("layout");
    }
    function schedulePrescan(afterScroll) {
        if (state.prescanTimer || !state.lastMoveAt || Date.now() - state.lastMoveAt >= PRESCAN_WINDOW_MS || isWatchRoute()) {
            return;
        }
        var gap = afterScroll ? 0 : PRESCAN_MIN_GAP_MS - (Date.now() - (state.lastPrescanAt || 0));
        state.prescanTimer = setTimeout(runPrescan, Math.max(PRESCAN_DELAY_MS, gap));
    }
    function withoutFocusClass(value) {
        return (" " + String(value || "") + " ").replace(" " + FOCUS_CLASS + " ", " ").replace(/\s+/g, " ").replace(/^\s+|\s+$/g, "");
    }
    function isFocusClassOnlyChange(rec) {
        if (!rec || rec.type !== "attributes" || rec.attributeName !== "class") {
            return false;
        }
        var now = rec.target && rec.target.getAttribute ? rec.target.getAttribute("class") : "";
        return withoutFocusClass(rec.oldValue) === withoutFocusClass(now);
    }
    function onLayoutMutations(records) {
        for (var i = 0; i < records.length; i++) {
            if (!isFocusClassOnlyChange(records[i])) {
                markLayoutDirty();
                return;
            }
        }
    }
    function stopLayoutWatch() {
        if (state.layoutMo) {
            state.layoutMo.disconnect();
            state.layoutMo = null;
        }
        markLayoutDirty();
    }
    function ensureLayoutWatch() {
        if (state.layoutMo || !document.body || typeof MutationObserver === "undefined") {
            return !!state.layoutMo;
        }
        state.layoutMo = new MutationObserver(onLayoutMutations);
        state.layoutMo.observe(document.body, { childList: true, subtree: true, attributes: true, attributeOldValue: true, attributeFilter: LAYOUT_ATTRS });
        if (!state.layoutListenersInstalled) {
            state.layoutListenersInstalled = true;
            var opts = { capture: true, passive: true };
            window.addEventListener("scroll", markLayoutDirty, opts);
            window.addEventListener("resize", markLayoutDirty, opts);
            window.addEventListener("load", markLayoutDirty, opts);
            window.addEventListener("transitionend", markLayoutDirty, opts);
            window.addEventListener("animationend", markLayoutDirty, opts);
            document.addEventListener("visibilitychange", function() {
                if (document.hidden) {
                    if (state.prescanTimer) {
                        clearTimeout(state.prescanTimer);
                        state.prescanTimer = null;
                    }
                    state.lastMoveAt = 0;
                    stopLayoutWatch();
                }
            });
        }
        markLayoutDirty();
        return true;
    }
    function canReuseScan(nowMs, overlay) {
        if (isWatchRoute()) {
            stopLayoutWatch();
            return false;
        }
        if (!ensureLayoutWatch()) {
            return false;
        }
        return state.spatialMap.length > 0 &&
            state.scanEpoch === state.layoutEpoch &&
            state.scanOverlay === overlay &&
            nowMs - state.cacheTime < SCAN_CACHE_MAX_AGE_MS;
    }
    var OVERLAY_REPEAT_MS = 150;
    function findActiveOverlay(vw, vh) {
        var nowMs = Date.now();
        var cached = state.overlayCache;
        var fresh = false;
        if (cached && cached.vw === vw && cached.vh === vh && nowMs >= cached.at &&
            nowMs >= (state.overlayTransitionUntil || 0) &&
            (cached.el === null || (document.body && document.body.contains(cached.el)))) {
            if (isWatchRoute()) {
                fresh = nowMs - cached.at < OVERLAY_REPEAT_MS;
            } else {
                fresh = !!state.layoutMo && cached.epoch === state.layoutEpoch && nowMs - cached.at < SCAN_CACHE_MAX_AGE_MS;
            }
        }
        if (fresh) {
            return cached.el;
        }
        if (!isWatchRoute()) {
            ensureLayoutWatch();
        }
        var el = computeActiveOverlay(vw, vh);
        state.overlayCache = { el: el, at: nowMs, epoch: state.layoutEpoch, vw: vw, vh: vh };
        return el;
    }
    function forgetActiveOverlay() {
        state.overlayCache = null;
    }

    function scanElements(useCache, knownOverlay) {
        var now = Date.now();
        if (useCache === true && state.spatialMap.length > 0 && now - state.cacheTime < 100) {
            return state.spatialMap;
        }
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var activeOverlay = (typeof knownOverlay !== "undefined") ? knownOverlay : findActiveOverlay(vw, vh);
        if (useCache && state.cacheTime > 0 && canReuseScan(now, activeOverlay || null)) {
            return state.spatialMap;
        }
        var scope = activeOverlay || document;
        var inPreview = !!(activeOverlay && activeOverlay.classList && activeOverlay.classList.contains("preview"));
        var nodes = scope.querySelectorAll(SELECTOR);
        var map = [];
        var onWatchNow = isWatchRoute();

        for (var i = 0; i < nodes.length; i++) {
            var el = nodes[i];
            var rect = getVisibleElementRect(el, vw, vh, !!activeOverlay, onWatchNow);
            if (!rect) {
                continue;
            }
            map.push({
                el: el,
                left: rect.left,
                top: rect.top,
                right: rect.right,
                bottom: rect.bottom,
                width: rect.width,
                height: rect.height,
                cx: rect.left + rect.width * 0.5,
                cy: rect.top + rect.height * 0.5
            });
        }
        if (activeOverlay) {
            map = appendOutsideCloseEntry(map, activeOverlay, vw, vh);
        }
        map = deduplicateLinks(map, inPreview);
        state.spatialMap = map;
        state.cacheTime = now;
        state.scanEpoch = state.layoutEpoch;
        state.scanOverlay = activeOverlay || null;
        return map;
    }

    function scrollIntoViewNow(el, block, inline) {
        try {
            el.scrollIntoView({ behavior: "instant", block: block, inline: inline });
            return true;
        } catch (eInstant) {}
        try {
            el.scrollIntoView({ behavior: "auto", block: block, inline: inline });
            return true;
        } catch (eAuto) {}
        return false;
    }

    function scrollWindowNow(top) {
        var y = Math.max(0, top);
        try {
            window.scrollTo({ top: y, left: window.pageXOffset || 0, behavior: "instant" });
            return;
        } catch (eInstant) {}
        window.scrollTo(window.pageXOffset || 0, y);
    }

    function scrollWindowByNow(dy) {
        scrollWindowNow((window.pageYOffset || document.documentElement.scrollTop || 0) + dy);
    }

    function setNodeScrollNow(node, left, top) {
        if (typeof node.scrollTo === "function") {
            try {
                var opts = { behavior: "instant" };
                if (left !== null) {
                    opts.left = left;
                }
                if (top !== null) {
                    opts.top = top;
                }
                node.scrollTo(opts);
                return;
            } catch (eInstant) {}
        }
        if (left !== null) {
            node.scrollLeft = left;
        }
        if (top !== null) {
            node.scrollTop = top;
        }
    }

    function clearFocusClass() {
        var oldFocused = document.querySelectorAll("." + FOCUS_CLASS);
        for (var i = 0; i < oldFocused.length; i++) {
            oldFocused[i].classList.remove(FOCUS_CLASS);
        }
    }

    function applyFocus(el, knownOverlay) {
        if (!el || !document.body.contains(el)) {
            return;
        }
        injectStyles();
        clearFocusClass();
        state.currentElement = el;
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var overlayNow = (typeof knownOverlay !== "undefined") ? knownOverlay : findActiveOverlay(vw, vh);
        if (!isWatchRoute() && !overlayNow && !(el.closest && el.closest("#cinejoy-update-card"))) {
            state.lastBrowseElement = el;
        }
        el.classList.add(FOCUS_CLASS);
        try {
            el.focus({ preventScroll: true });
        } catch (e) {
            try {
                el.focus();
            } catch (e2) {}
        }
        var typingInEl = isTextInputControl(el) && document.activeElement === el;
        if (typingInEl || state.lastInputFocused !== false) {
            reportInputFocused(typingInEl);
        }
        var didScroll = false;
        if (overlayNow) {
            var ovR = overlayNow.getBoundingClientRect();
            var elR = el.getBoundingClientRect();
            if (elR.top < ovR.top + 8 || elR.bottom > ovR.bottom - 8) {
                didScroll = scrollIntoViewNow(el, "nearest", "nearest");
            }
        } else if (!isWatchRoute() && !isInHeaderBar(el)) {
            var r = el.getBoundingClientRect();
            var offEdges = r.top < 84 || r.bottom > vh - 48 || r.left < 24 || r.right > vw - 24;
            if (offEdges) {
                didScroll = scrollIntoViewNow(el, "center", "nearest");
                if (!didScroll) {
                    try {
                        scrollWindowNow((window.pageYOffset || 0) + r.top - (vh * 0.42));
                        didScroll = true;
                    } catch (e4) {}
                }
            }
        }
        if (didScroll) {
            state.cacheTime = 0;
            if (state.prescanTimer) {
                clearTimeout(state.prescanTimer);
                state.prescanTimer = null;
            }
            schedulePrescan(true);
        }
    }

    function findEntryForElement(el) {
        for (var i = 0; i < state.spatialMap.length; i++) {
            if (state.spatialMap[i].el === el) {
                return state.spatialMap[i];
            }
        }
        return null;
    }

    function pickInitialEntry(activeOverlay) {
        if (state.spatialMap.length === 0) {
            return null;
        }
        if (activeOverlay) {
            if (activeOverlay.id === "cinejoy-update-card") {
                for (var u = 0; u < state.spatialMap.length; u++) {
                    var uEl = state.spatialMap[u].el;
                    if (uEl.getAttribute && (uEl.getAttribute("data-cj-apply-btn") === "1" || (uEl.classList && uEl.classList.contains("cj-up-btn-primary")))) {
                        return state.spatialMap[u];
                    }
                }
            }
            for (var p = 0; p < state.spatialMap.length; p++) {
                var pTxt = (state.spatialMap[p].el.innerText || "").replace(/\s+/g, " ").trim();
                if (/^(resume|play|watch now|watch)$/i.test(pTxt)) {
                    return state.spatialMap[p];
                }
            }
            for (var t = 0; t < state.spatialMap.length; t++) {
                if (!isWatchRoute() && isTextInputControl(state.spatialMap[t].el)) {
                    return state.spatialMap[t];
                }
            }
            for (var q = 0; q < state.spatialMap.length; q++) {
                var qEl = state.spatialMap[q].el;
                var qTxt = (qEl.innerText || "").replace(/\s+/g, " ").trim();
                var qAria = (qEl.getAttribute("aria-label") || "").toLowerCase();
                if (!isOrderGrip(qEl) && qAria.indexOf("close") === -1 && (qTxt.length > 0 || qAria.indexOf("back") === -1)) {
                    return state.spatialMap[q];
                }
            }
            return state.spatialMap[0];
        }
        if (isWatchRoute()) {
            var seekBar = findNativeSeekControl();
            if (seekBar) {
                for (var s = 0; s < state.spatialMap.length; s++) {
                    if (state.spatialMap[s].el === seekBar) {
                        return state.spatialMap[s];
                    }
                }
            }
        }
        var pressed = findPressedLink();
        if (pressed) {
            return pressed;
        }
        var vh = window.innerHeight || 720;
        var vw = window.innerWidth || 1280;
        if (/^\/(movie|series|tv)\//.test(location.pathname)) {
            for (var pl = 0; pl < state.spatialMap.length; pl++) {
                var playItem = state.spatialMap[pl];
                if (playItem.el.tagName === "BUTTON" && playItem.bottom > 80 && playItem.top < vh && /^\s*(play|resume|continue)\b/i.test(playItem.el.innerText || "")) {
                    return playItem;
                }
            }
        }
        var best = state.spatialMap[0];
        var bestScore = 1e12;
        for (var i = 0; i < state.spatialMap.length; i++) {
            var item = state.spatialMap[i];
            if (isPageFrame(item.el) || (item.el.closest && item.el.closest("#cinejoy-update-card"))) {
                continue;
            }
            var inView = item.bottom > 80 && item.top < vh && item.right > 0 && item.left < vw;
            var score = (inView ? 0 : 50000) + Math.max(0, item.top) * 2 + Math.max(0, item.left);
            if (score < bestScore) {
                bestScore = score;
                best = item;
            }
        }
        return best;
    }

    var INPUT_RESTORE_WINDOW_MS = 10000;

    function inputSignature(el) {
        if (!el || !el.getAttribute) {
            return "";
        }
        return [
            el.tagName || "",
            (el.type || "").toLowerCase(),
            el.getAttribute("name") || "",
            el.id || "",
            el.getAttribute("placeholder") || "",
            el.getAttribute("aria-label") || ""
        ].join("|");
    }

    function looksLikeSearchInput(el) {
        if (!el || !el.getAttribute) {
            return false;
        }
        if ((el.type || "").toLowerCase() === "search" || el.getAttribute("role") === "searchbox") {
            return true;
        }
        var hint = [el.getAttribute("name"), el.id, el.getAttribute("placeholder"), el.getAttribute("aria-label")].join(" ");
        return /search/i.test(hint);
    }

    function noteTextInputActivity(el, nowMs) {
        if (!isTextInputControl(el)) {
            return;
        }
        var last = state.lastTextInput;
        if (last && last.el === el) {
            last.at = nowMs;
            return;
        }
        state.lastTextInput = { el: el, at: nowMs, sig: inputSignature(el), search: looksLikeSearchInput(el) };
    }

    function forgetTextInput(el) {
        if (state.lastTextInput && (!el || state.lastTextInput.el === el)) {
            state.lastTextInput = null;
        }
        if (state.inputRestoreMo) {
            state.inputRestoreMo.disconnect();
            state.inputRestoreMo = null;
        }
    }

    function findReplacementTextInput(nowMs, vw, vh) {
        var last = state.lastTextInput;
        if (!last || !last.el || !document.body || document.body.contains(last.el)) {
            return null;
        }
        if (nowMs - last.at > INPUT_RESTORE_WINDOW_MS) {
            return null;
        }
        var inputs = document.querySelectorAll("input, textarea");
        var searchLike = null;
        for (var i = 0; i < inputs.length; i++) {
            var cand = inputs[i];
            if (!isTextInputControl(cand) || !isVisibleElement(cand, vw, vh, true)) {
                continue;
            }
            if (inputSignature(cand) === last.sig) {
                return cand;
            }
            if (!searchLike && last.search && looksLikeSearchInput(cand)) {
                searchLike = cand;
            }
        }
        return searchLike;
    }

    function restoreReplacedInput(knownOverlay) {
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var replacement = findReplacementTextInput(Date.now(), vw, vh);
        if (!replacement) {
            return false;
        }
        var overlay = (typeof knownOverlay !== "undefined") ? knownOverlay : findActiveOverlay(vw, vh);
        if (overlay && !overlay.contains(replacement)) {
            return false;
        }
        state.lastTextInput = null;
        applyFocus(replacement, overlay);
        if (document.activeElement !== replacement) {
            return false;
        }
        noteTextInputActivity(replacement, Date.now());
        watchFocusedInputRemoval(replacement);
        reportInputFocused(true, true);
        return true;
    }

    function watchFocusedInputRemoval(el) {
        if (state.inputRestoreMo || typeof MutationObserver === "undefined" || !document.body) {
            return;
        }
        state.inputRestoreMo = new MutationObserver(function() {
            var last = state.lastTextInput;
            if (!last || !last.el) {
                forgetTextInput(null);
                return;
            }
            if (document.body.contains(last.el)) {
                return;
            }
            if (state.inputRestoreMo) {
                state.inputRestoreMo.disconnect();
                state.inputRestoreMo = null;
            }
            restoreReplacedInput();
        });
        state.inputRestoreMo.observe(document.body, { childList: true, subtree: true });
    }

    function ensureFocus(knownOverlay) {
        reconcileInputFocus(false);
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        if (isWatchRoute() && state.hudHidden) {
            return false;
        }
        var activeOverlay = (typeof knownOverlay !== "undefined") ? knownOverlay : findActiveOverlay(vw, vh);
        scanElements(false, activeOverlay);

        var activeEl = document.activeElement;
        if (activeEl && isTextInputControl(activeEl) && document.body.contains(activeEl)) {
            var activeInOverlay = !activeOverlay || activeOverlay.contains(activeEl);
            if (activeInOverlay && findEntryForElement(activeEl) && isVisibleElement(activeEl, vw, vh, true)) {
                injectStyles();
                if (state.currentElement !== activeEl || !activeEl.classList.contains(FOCUS_CLASS)) {
                    clearFocusClass();
                    state.currentElement = activeEl;
                    activeEl.classList.add(FOCUS_CLASS);
                }
                reportInputFocused(true);
                return true;
            }
        }

        if (restoreReplacedInput(activeOverlay)) {
            return true;
        }

        if (state.currentElement && document.body.contains(state.currentElement)) {
            var inOverlay = !activeOverlay || isInOverlayScope(activeOverlay, state.currentElement);
            var inFilteredMap = !!findEntryForElement(state.currentElement);
            if (inOverlay && inFilteredMap && isVisibleElement(state.currentElement, vw, vh, true)) {
                if (!state.currentElement.classList.contains(FOCUS_CLASS)) {
                    applyFocus(state.currentElement, activeOverlay);
                }
                return true;
            }
        }

        if (!activeOverlay && state.lastBrowseElement && document.body.contains(state.lastBrowseElement) &&
            findEntryForElement(state.lastBrowseElement) && isVisibleElement(state.lastBrowseElement, vw, vh, false)) {
            applyFocus(state.lastBrowseElement, null);
            return true;
        }

        var initial = pickInitialEntry(activeOverlay);
        if (initial && (activeOverlay || isWatchRoute() || !isPageFrame(initial.el) || Date.now() - state.pageOpenedAt >= START_WAIT_MS)) {
            applyFocus(initial.el, activeOverlay);
            state.startSpot = activeOverlay || isWatchRoute() || (state.cameBack && (findPressedLink() || !state.leftFrom[location.pathname])) ? null : initial.el;
            return true;
        }
        return false;
    }

    var START_WAIT_MS = 4000;
    var START_WATCH_MS = 20000;

    function findPressedLink() {
        var href = state.cameBack && state.leftFrom[location.pathname];
        for (var i = 0; href && i < state.spatialMap.length; i++) {
            if (state.spatialMap[i].el.href === href && !isPageFrame(state.spatialMap[i].el)) {
                return state.spatialMap[i];
            }
        }
        return null;
    }

    function mayImproveStart() {
        return !!state.startSpot && state.startSpot === state.currentElement && !isWatchRoute() && Date.now() - state.pageOpenedAt < START_WATCH_MS;
    }

    function improveStart(activeOverlay) {
        if (activeOverlay || !mayImproveStart()) {
            return;
        }
        var y = window.pageYOffset || 0;
        var shown = scanElements(false, null);
        state.spatialMap = shown.map(function(item) {
            return { el: item.el, top: item.top + y, bottom: item.bottom + y, left: item.left, right: item.right };
        });
        var pick = state.cameBack ? findPressedLink() : pickInitialEntry(null);
        state.spatialMap = shown;
        if (pick && pick.el !== state.startSpot && !isPageFrame(pick.el)) {
            if (!state.cameBack) {
                scrollWindowNow(0);
            }
            state.startSpot = state.cameBack ? null : pick.el;
            applyFocus(pick.el, null);
        }
    }

    function notePageOpened(cameBack) {
        state.pageOpenedAt = Date.now();
        state.waitingSince = state.pageOpenedAt;
        state.startSpot = null;
        state.cameBack = cameBack;
        setTimeout(refresh, START_WAIT_MS + 100);
    }

    function findHorizontalScroller(el) {
        var cur = el ? el.parentElement : null;
        while (cur && cur !== document.body && cur !== document.documentElement) {
            var st = window.getComputedStyle(cur);
            if (st && (st.overflowX === "auto" || st.overflowX === "scroll") && cur.scrollWidth > cur.clientWidth + 8) {
                return cur;
            }
            cur = cur.parentElement;
        }
        return null;
    }

    function isSameRowCandidate(curr, cand) {
        var overlapY = Math.max(0, Math.min(curr.bottom, cand.bottom) - Math.max(curr.top, cand.top));
        if (overlapY > Math.min(curr.height, cand.height) * 0.2) {
            return true;
        }
        return Math.abs(cand.cy - curr.cy) <= Math.max(curr.height, cand.height) * 0.65;
    }

    function cardAround(el) {
        var card = el.parentElement && el.parentElement.closest('a[href], [role="button"]');
        return card ? findEntryForElement(card) : null;
    }

    function isInsideOtherCard(cand, curr) {
        var card = cardAround(cand.el);
        return !!card && (card.el === curr.el || !card.el.contains(curr.el));
    }

    function stepInsideCard(curr, direction) {
        var isAhead = function(from, to) { return direction === "down" ? to.cy > from.cy : to.cy < from.cy; };
        var card = cardAround(curr.el);
        if (card) {
            return isAhead(curr, card) ? card.el : null;
        }
        var inside = state.spatialMap.filter(function(item) {
            var around = isAhead(curr, item) ? cardAround(item.el) : null;
            return !!around && around.el === curr.el;
        })[0];
        return inside ? inside.el : null;
    }

    function pickBestHorizontalCandidate(curr, direction, allowCrossRow) {
        var best = null;
        var bestScore = 1e12;
        for (var i = 0; i < state.spatialMap.length; i++) {
            var cand = state.spatialMap[i];
            if (cand.el === curr.el || isInsideOtherCard(cand, curr)) {
                continue;
            }
            var primary = direction === "right" ? (cand.cx - curr.cx) : (curr.cx - cand.cx);
            if (primary <= 2) {
                continue;
            }
            var sameRow = isSameRowCandidate(curr, cand);
            if (!sameRow && !allowCrossRow) {
                continue;
            }
            var perp = Math.abs(cand.cy - curr.cy);
            var score = primary + perp * (sameRow ? 1.5 : 4.0) + (sameRow ? 0 : 10000);
            if (score < bestScore) {
                bestScore = score;
                best = cand;
            }
        }
        return best;
    }

    function pinnedBarOf(el) {
        var vh = window.innerHeight || 720;
        for (var cur = el; cur && cur.nodeType === 1 && cur !== document.body; cur = cur.parentElement) {
            var st = window.getComputedStyle(cur);
            if (st.position === "fixed") {
                return { el: cur, fixed: true };
            }
            if (st.position === "sticky") {
                var r = cur.getBoundingClientRect();
                if (Math.abs(r.top - parseFloat(st.top)) <= 2 || Math.abs(vh - r.bottom - parseFloat(st.bottom)) <= 2) {
                    return { el: cur, fixed: false };
                }
            }
        }
        return null;
    }

    function barInTheWay(cand, from, direction) {
        var bar = pinnedBarOf(cand.el);
        if (!bar || bar.el.contains(from)) {
            return null;
        }
        if (direction === "down") {
            return cand.cy > (window.innerHeight || 720) / 2 ? bar.el : null;
        }
        return !bar.fixed || (window.pageYOffset || 0) > 80 ? bar.el : null;
    }

    function pickPastBars(curr, direction, excludeHeader) {
        var bars = [];
        for (var turn = 0; turn < 5; turn++) {
            var cand = pickBestVerticalCandidate(curr, direction, excludeHeader, false, bars);
            var bar = cand && barInTheWay(cand, curr.el, direction);
            if (!bar) {
                return cand;
            }
            bars.push(bar);
        }
        return null;
    }

    function pickBestVerticalCandidate(curr, direction, excludeHeader, onlyHeader, skipBars) {
        var best = null;
        var bestScore = 1e12;
        for (var i = 0; i < state.spatialMap.length; i++) {
            var cand = state.spatialMap[i];
            if (cand.el === curr.el || isInsideOtherCard(cand, curr)) {
                continue;
            }
            var inHdr = isInHeaderBar(cand.el);
            if (excludeHeader && inHdr) {
                continue;
            }
            if (onlyHeader && !inHdr) {
                continue;
            }
            if (skipBars && skipBars.some(function(bar) { return bar.contains(cand.el); })) {
                continue;
            }
            if (isSameRowCandidate(curr, cand)) {
                continue;
            }
            var primary = direction === "down" ? (cand.cy - curr.cy) : (curr.cy - cand.cy);
            if (primary <= 4) {
                continue;
            }
            var overlapX = Math.max(0, Math.min(curr.right, cand.right) - Math.max(curr.left, cand.left));
            var perp = Math.abs(cand.cx - curr.cx);
            var score = primary * 3.0 + perp * 0.8 - (overlapX > 0 ? 120 : 0);
            if (score < bestScore) {
                bestScore = score;
                best = cand;
            }
        }
        return best;
    }

    function measureCurr(el) {
        var found = findEntryForElement(el);
        if (found) {
            return found;
        }
        var r = el.getBoundingClientRect();
        return {
            el: el,
            left: r.left,
            top: r.top,
            right: r.right,
            bottom: r.bottom,
            width: r.width,
            height: r.height,
            cx: r.left + r.width * 0.5,
            cy: r.top + r.height * 0.5
        };
    }

    function stepRangeInput(el, isRight) {
        if (!el || el.tagName !== "INPUT" || el.type !== "range") {
            return false;
        }
        var minVal = parseFloat(el.min || "0");
        var maxVal = parseFloat(el.max || "100");
        var stepVal = parseFloat(el.step || "1");
        var curVal = parseFloat(el.value || String(minVal));
        if (isNaN(minVal)) minVal = 0;
        if (isNaN(maxVal)) maxVal = 100;
        if (isNaN(stepVal) || stepVal <= 0) stepVal = (maxVal - minVal) / 20 || 1;
        if (isNaN(curVal)) curVal = minVal;
        var nextVal = Math.max(minVal, Math.min(maxVal, curVal + (isRight ? stepVal : -stepVal)));
        try {
            var setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value").set;
            if (setter) {
                setter.call(el, String(nextVal));
            } else {
                el.value = String(nextVal);
            }
        } catch (eSet) {
            el.value = String(nextVal);
        }
        try {
            el.dispatchEvent(new Event("input", { bubbles: true }));
            el.dispatchEvent(new Event("change", { bubbles: true }));
        } catch (eEvt) {}
        return true;
    }

    function focusHudAfterWake(vw, vh) {
        if (state.hudWakeTimer) {
            clearTimeout(state.hudWakeTimer);
            state.hudWakeTimer = null;
        }
        if (state.hudWakeFocusRetryTimer) {
            clearTimeout(state.hudWakeFocusRetryTimer);
            state.hudWakeFocusRetryTimer = null;
        }
        state.hudWakeTimer = setTimeout(function() {
            state.hudWakeTimer = null;
            if (!isWatchRoute() || state.hudHidden) {
                return;
            }
            syncWatchPageState();
            var ov1 = findActiveOverlay(vw, vh);
            scanElements(false, ov1);
            var target = (state.lastHudElement && document.body.contains(state.lastHudElement) && isVisibleElement(state.lastHudElement, vw, vh, true))
                ? state.lastHudElement
                : (findNativeSeekControl() || findNativePlayPauseButton());
            if (target) {
                applyFocus(target, ov1);
            } else if (!ensureFocus(ov1)) {
                state.hudWakeFocusRetryTimer = setTimeout(function() {
                    state.hudWakeFocusRetryTimer = null;
                    if (!isWatchRoute() || state.hudHidden) {
                        return;
                    }
                    syncWatchPageState();
                    var ov2 = findActiveOverlay(vw, vh);
                    scanElements(false, ov2);
                    var retryTarget = findNativeSeekControl() || findNativePlayPauseButton();
                    if (retryTarget) {
                        applyFocus(retryTarget, ov2);
                    } else {
                        ensureFocus(ov2);
                    }
                }, 120);
            }
        }, 50);
    }

    function move(direction, isRepeat) {
        state.lastMoveAt = Date.now();
        state.startSpot = null;
        state.waitingSince = 0;
        reconcileInputFocus(false);
        if (state.heldGrip && moveHeldGrip(direction)) {
            return;
        }
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var activeOverlayNow = findActiveOverlay(vw, vh);

        var endCtaNow = activeEndChoiceAnchor(activeOverlayNow);
        if (endCtaNow) {
            var endButtons = endChoiceButtons(endCtaNow);
            var endTarget = endChoiceMoveTarget(endButtons, state.currentElement, direction, !!activeOverlayNow);
            if (endTarget === "leave") {
                state.endCtaFocused = null;
                showPlayerControls(true);
                scanElements(false, null);
                var controls = findNativeSeekControl() || findNativePlayPauseButton();
                if (controls) {
                    applyFocus(controls, null);
                }
                return;
            }
            if (endTarget) {
                if (state.hudHidden && !activeOverlayNow && isWatchRoute()) {
                    showPlayerControls(false);
                }
                state.endCtaRevealed = endCtaNow;
                state.endCtaFocused = endCtaNow;
                scanElements(false, activeOverlayNow);
                applyFocus(endTarget, activeOverlayNow);
                return;
            }
        }

        if (isWatchRoute()) {
            if (!activeOverlayNow && !isPlayerMissing()) {
                var hudWasVisible = isHudVisible();
                showPlayerControls(true);
                if (!hudWasVisible) {
                    if (direction === "left" || direction === "right") {
                        dispatchNativeDirectionalSeek(direction === "right", isRepeat);
                    }
                    focusHudAfterWake(vw, vh);
                    return;
                }
                if (state.currentElement && isSeekControlElement(state.currentElement)) {
                    if (direction === "left" || direction === "right") {
                        dispatchNativeDirectionalSeek(direction === "right", isRepeat);
                        return;
                    }
                }
            }
        }

        if (state.currentElement && state.currentElement.tagName === "INPUT" && state.currentElement.type === "range" && !isSeekControlElement(state.currentElement)) {
            if (direction === "left" || direction === "right") {
                stepRangeInput(state.currentElement, direction === "right");
                return;
            }
        }

        scanElements(isRepeat ? true : "layout", activeOverlayNow);
        if (state.spatialMap.length === 0) {
            return;
        }
        if (!state.currentElement || !document.body.contains(state.currentElement) || !findEntryForElement(state.currentElement)) {
            var first = pickInitialEntry(activeOverlayNow);
            if (first) {
                applyFocus(first.el, activeOverlayNow);
            }
            return;
        }

        var curr = measureCurr(state.currentElement);

        var insideCard = direction === "up" || direction === "down" ? stepInsideCard(curr, direction) : null;
        if (insideCard) {
            applyFocus(insideCard, activeOverlayNow);
            return;
        }

        if (direction === "left" || direction === "right") {
            var candHoriz = pickBestHorizontalCandidate(curr, direction, false);
            if (candHoriz) {
                applyFocus(candHoriz.el, activeOverlayNow);
                return;
            }
            var scroller = findHorizontalScroller(curr.el);
            if (scroller) {
                var prevScrollLeft = scroller.scrollLeft;
                var deltaX = direction === "right" ? 480 : -480;
                var maxScroll = Math.max(0, scroller.scrollWidth - scroller.clientWidth);
                setNodeScrollNow(scroller, Math.max(0, Math.min(maxScroll, prevScrollLeft + deltaX)), null);
                if (Math.abs(scroller.scrollLeft - prevScrollLeft) > 2) {
                    scanElements(false, activeOverlayNow);
                    curr = measureCurr(curr.el);
                    var nextInCarousel = null;
                    var bestInCarouselScore = 1e12;
                    for (var hi = 0; hi < state.spatialMap.length; hi++) {
                        var item = state.spatialMap[hi];
                        if (item.el === curr.el || !scroller.contains(item.el) || isInsideOtherCard(item, curr)) {
                            continue;
                        }
                        var hp = direction === "right" ? (item.cx - curr.cx) : (curr.cx - item.cx);
                        if (hp <= 2 || !isSameRowCandidate(curr, item)) {
                            continue;
                        }
                        if (hp < bestInCarouselScore) {
                            bestInCarouselScore = hp;
                            nextInCarousel = item;
                        }
                    }
                    if (nextInCarousel) {
                        applyFocus(nextInCarousel.el, activeOverlayNow);
                    }
                    return;
                }
            }
            if (activeOverlayNow) {
                var fallbackHoriz = pickBestHorizontalCandidate(curr, direction, true);
                if (fallbackHoriz) {
                    applyFocus(fallbackHoriz.el, activeOverlayNow);
                }
            }
            return;
        }

        function isVerticallyScrollableNode(el) {
            if (!el || el.scrollHeight <= el.clientHeight + 8) {
                return false;
            }
            var st = window.getComputedStyle(el);
            if (!st) {
                return false;
            }
            var ov = (st.overflowY || "").toLowerCase();
            return ov === "auto" || ov === "scroll" || ov === "overlay";
        }

        function tryScrollOverlayVertically(overlay, deltaY) {
            if (!overlay) {
                return false;
            }
            var scrollers = overlay.querySelectorAll("div, ul, section");
            for (var si = 0; si < scrollers.length; si++) {
                var node = scrollers[si];
                if (!isVerticallyScrollableNode(node)) {
                    continue;
                }
                var before = node.scrollTop;
                setNodeScrollNow(node, null, before + deltaY);
                if (Math.abs(node.scrollTop - before) > 1) {
                    setTimeout(function() { scanElements(false, overlay); }, 60);
                    return true;
                }
            }
            if (isVerticallyScrollableNode(overlay)) {
                var beforeOverlay = overlay.scrollTop;
                setNodeScrollNow(overlay, null, beforeOverlay + deltaY);
                if (Math.abs(overlay.scrollTop - beforeOverlay) > 1) {
                    setTimeout(function() { scanElements(false, overlay); }, 60);
                    return true;
                }
            }
            return false;
        }

        if (direction === "down") {
            var currInHdr = isInHeaderBar(curr.el);
            var onPage = !activeOverlayNow && !isWatchRoute();
            var downCand = onPage ? pickPastBars(curr, "down", currInHdr) : pickBestVerticalCandidate(curr, "down", currInHdr, false);
            if (downCand) {
                applyFocus(downCand.el, activeOverlayNow);
                return;
            }
            if (activeOverlayNow) {
                tryScrollOverlayVertically(activeOverlayNow, 200);
            } else if (onPage) {
                scrollWindowByNow(360);
                scanElements(false, null);
                curr = measureCurr(curr.el);
                var revealedDown = pickPastBars(curr, "down", true) || pickBestVerticalCandidate(curr, "down", true, false);
                if (revealedDown) {
                    applyFocus(revealedDown.el, null);
                }
            }
            return;
        }

        if (direction === "up") {
            if (activeOverlayNow || isWatchRoute()) {
                var upOverlayCand = pickBestVerticalCandidate(curr, "up", false, false);
                if (upOverlayCand) {
                    applyFocus(upOverlayCand.el, activeOverlayNow);
                    return;
                }
                if (!activeOverlayNow && isWatchRoute()) {
                    var compactUpdate = document.getElementById("cinejoy-update-card");
                    if (compactUpdate &&
                        compactUpdate.getAttribute("data-layout") === "compact" &&
                        compactUpdate.getAttribute("data-cj-toast") !== "1" &&
                        (!curr.el.closest || !curr.el.closest("#cinejoy-update-card"))) {
                        var pillBtn = compactUpdate.querySelector('[data-cj-apply-btn="1"], button');
                        if (pillBtn && isVisibleElement(pillBtn, vw, vh, true)) {
                            applyFocus(pillBtn, null);
                            return;
                        }
                    }
                }
                if (activeOverlayNow) {
                    tryScrollOverlayVertically(activeOverlayNow, -200);
                }
                return;
            }

            if (isInHeaderBar(curr.el)) {
                var upInHdr = pickBestVerticalCandidate(curr, "up", false, true);
                if (upInHdr) {
                    applyFocus(upInHdr.el, null);
                }
                return;
            }

            var scrollYNow = window.pageYOffset || document.documentElement.scrollTop || 0;
            var upContentCand = pickPastBars(curr, "up", true);
            if (upContentCand) {
                applyFocus(upContentCand.el, null);
                return;
            }
            if (scrollYNow > 80) {
                scrollWindowByNow(-360);
                scanElements(false, null);
                curr = measureCurr(curr.el);
                var revealedUp = pickPastBars(curr, "up", true);
                if (revealedUp) {
                    applyFocus(revealedUp.el, null);
                    return;
                }
                if ((window.pageYOffset || document.documentElement.scrollTop || 0) > 80) {
                    return;
                }
            }
            var headerCand = pickBestVerticalCandidate(curr, "up", false, true);
            if (headerCand) {
                applyFocus(headerCand.el, null);
            }
        }
    }

    function prepareTapCoords(el, useTurnstileCheckboxOffset) {
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var rect = el.getBoundingClientRect();
        if (rect.top < 0 || rect.bottom > vh || rect.left < 0 || rect.right > vw) {
            if (!scrollIntoViewNow(el, "center", "center")) {
                try {
                    el.scrollIntoView(false);
                } catch (e2) {}
            }
            rect = el.getBoundingClientRect();
        }
        var rawCx = useTurnstileCheckboxOffset
            ? (rect.left + Math.min(32, rect.width * 0.14))
            : (rect.left + rect.width * 0.5);
        var cx = Math.max(1, Math.min(vw - 1, rawCx));
        var cy = Math.max(1, Math.min(vh - 1, rect.top + rect.height * 0.5));
        if (isTextInputControl(el)) {
            try {
                el.focus();
            } catch (e3) {}
            reportInputFocused(true);
        }
        return (cx / vw).toFixed(5) + "," + (cy / vh).toFixed(5);
    }

    function isMatchingSubmitLabel(txt) {
        return txt === "sign in" ||
            txt === "log in" ||
            txt === "sign up" ||
            txt === "register" ||
            txt === "create account" ||
            txt === "generate my key" ||
            txt === "create" ||
            txt === "submit" ||
            txt === "continue";
    }

    function submitParentFormAction(inputEl) {
        var container = inputEl.closest ? inputEl.closest(".add-menu, .login-backdrop, form") : null;
        if (!container) {
            var cur = inputEl.parentElement;
            while (cur && cur !== document.body) {
                if (cur.querySelectorAll && cur.querySelectorAll("button").length >= 1) {
                    var btnsCheck = cur.querySelectorAll("button");
                    for (var bc = 0; bc < btnsCheck.length; bc++) {
                        var bTxt = (btnsCheck[bc].innerText || "").replace(/\s+/g, " ").trim().toLowerCase();
                        var bTitle = (btnsCheck[bc].getAttribute("title") || "").toLowerCase();
                        if (btnsCheck[bc].type === "submit" || bTitle === "create & add" || isMatchingSubmitLabel(bTxt)) {
                            container = cur;
                            break;
                        }
                    }
                    if (container) {
                        break;
                    }
                }
                cur = cur.parentElement;
            }
        }
        if (!container) {
            return false;
        }
        var addMenuSubmit = container.querySelector('button[title="Create & Add"]');
        if (addMenuSubmit && !addMenuSubmit.disabled) {
            addMenuSubmit.click();
            return true;
        }
        var typeSubmit = container.querySelector('button[type="submit"]');
        if (typeSubmit && !typeSubmit.disabled) {
            typeSubmit.click();
            return true;
        }
        var allBtns = container.querySelectorAll("button");
        var matched = [];
        for (var i = 0; i < allBtns.length; i++) {
            var b = allBtns[i];
            if (b.disabled) {
                continue;
            }
            var txt = (b.innerText || "").replace(/\s+/g, " ").trim().toLowerCase();
            if (isMatchingSubmitLabel(txt)) {
                matched.push(b);
            }
        }
        if (matched.length > 0) {
            matched[matched.length - 1].click();
            return true;
        }
        return false;
    }

    function findNextVisibleInputInContainer(inputEl) {
        var container = inputEl.closest ? inputEl.closest("form, .login-backdrop, .add-menu") : null;
        if (!container) {
            return null;
        }
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var fields = container.querySelectorAll("input, textarea");
        var visibleFields = [];
        for (var i = 0; i < fields.length; i++) {
            if (isTextInputControl(fields[i]) && isVisibleElement(fields[i], vw, vh, true)) {
                visibleFields.push(fields[i]);
            }
        }
        var idx = visibleFields.indexOf(inputEl);
        if (idx >= 0 && idx < visibleFields.length - 1) {
            return visibleFields[idx + 1];
        }
        return null;
    }

    function clickNativePlayPause() {
        var btn = findNativePlayPauseButton();
        if (btn && typeof btn.click === "function") {
            btn.click();
            return true;
        }
        return toggleVideo();
    }

    function isCoveredByOverlay(el) {
        if (!el || !document.body.contains(el)) {
            return true;
        }
        var r = el.getBoundingClientRect();
        var hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
        return !hit || !(el.contains(hit) || hit.contains(el));
    }

    function isOrderGrip(el) {
        return !!(el && el.matches && el.matches('.order-grip, [role="button"][class*="grip"], [role="button"][aria-label^="Reorder"]'));
    }

    function holdGrip(el) {
        if (state.heldGrip) {
            state.heldGrip.classList.remove(HELD_CLASS);
        }
        state.heldGrip = el;
        if (el) {
            el.classList.add(HELD_CLASS);
        }
    }

    function moveHeldGrip(direction) {
        var grip = state.heldGrip;
        if (!grip || !document.body.contains(grip) || state.currentElement !== grip) {
            holdGrip(null);
            return false;
        }
        if (direction === "up" || direction === "down") {
            var label = grip.getAttribute("aria-label");
            var up = direction === "up";
            grip.dispatchEvent(new KeyboardEvent("keydown", { key: up ? "ArrowUp" : "ArrowDown", code: up ? "ArrowUp" : "ArrowDown", keyCode: up ? 38 : 40, which: up ? 38 : 40, altKey: true, bubbles: true, cancelable: true }));
            setTimeout(function() {
                var moved = Array.prototype.filter.call(document.querySelectorAll('[role="button"]'), function(other) {
                    return isOrderGrip(other) && other.getAttribute("aria-label") === label;
                })[0];
                if (moved && state.heldGrip) {
                    holdGrip(moved);
                    applyFocus(moved);
                }
            }, 40);
        }
        return true;
    }

    function clickWatchingForFiles(el) {
        var proto = HTMLInputElement.prototype;
        var realClick = proto.click;
        var wantsFile = false;
        proto.click = function() {
            if (this.type === "file") {
                wantsFile = true;
                return;
            }
            realClick.apply(this, arguments);
        };
        try {
            el.click();
        } finally {
            proto.click = realClick;
        }
        return wantsFile;
    }

    function settingsCardFor(tab) {
        var tabs = Array.prototype.slice.call(document.querySelectorAll(".settings-tab:not(#cinejoy-settings-tab-updates)"));
        var cards = Array.prototype.slice.call(document.querySelectorAll("section.glass-card:not(#cinejoy-app-updates)"));
        var named = cards.filter(function(card) { return !!card.id; });
        return (named.length === tabs.length ? named : cards)[tabs.indexOf(tab)] || null;
    }

    function activateOrTap(isEnterKey) {
        state.startSpot = null;
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var okOverlay = findActiveOverlay(vw, vh);
        var endCtaOk = activeEndChoiceAnchor(okOverlay);
        if (endCtaOk) {
            var endButtonsOk = endChoiceButtons(endCtaOk);
            var endIndexOk = endChoiceIndex(endButtonsOk, state.currentElement);
            if (endIndexOk >= 0) {
                var pick = endButtonsOk[endIndexOk];
                if (isReplayOrResumeLabel(pick)) {
                    state.endRevealSuppressedFor = findActiveVideo();
                }
                state.endCtaFocused = null;
                markOverlayTransition();
                pick.click();
                setTimeout(function() {
                    state.cacheTime = 0;
                    syncWatchPageState();
                    ensureFocus();
                }, 120);
                return "clicked";
            }
        }
        var hiddenBehind = isWatchRoute() && !isHudVisible();
        if (okOverlay && !isInOverlayScope(okOverlay, state.currentElement) && (hiddenBehind || isCoveredByOverlay(state.currentElement))) {
            scanElements(false, okOverlay);
            var firstChoice = pickInitialEntry(okOverlay);
            if (firstChoice) {
                applyFocus(firstChoice.el, okOverlay);
                return "focused";
            }
        }
        var playerMissing = isPlayerMissing();
        if (playerMissing) {
            if (!isPopUp(okOverlay) && (Date.now() < (state.choiceReadyAt || 0) || isPlayerOnItsWay(okOverlay))) {
                return "none";
            }
            holdChoices();
        } else if (isWatchRoute()) {
            var hudWasVisible = isHudVisible();
            var watchOverlay = okOverlay;
            if (!hudWasVisible && !watchOverlay) {
                showPlayerControls(true);
                clickNativePlayPause();
                focusHudAfterWake(vw, vh);
                return "clicked";
            }
            if (!watchOverlay) {
                showPlayerControls(true);
            }
        }

        if (!state.currentElement || !document.body.contains(state.currentElement)) {
            if (!ensureFocus()) {
                return "none";
            }
        }
        var el = state.currentElement;
        if (!el) {
            return "none";
        }

        if (isSeekControlElement(el)) {
            showPlayerControls(true);
            clickNativePlayPause();
            return "clicked";
        }

        if (isTextInputControl(el)) {
            if (document.activeElement === el) {
                if (!isEnterKey) {
                    reportInputFocused(true);
                    return "show-ime";
                }
                var val = (el.value || "").trim();
                var nextInput = findNextVisibleInputInContainer(el);
                if (nextInput) {
                    applyFocus(nextInput);
                    return "input-tap:" + prepareTapCoords(nextInput, false);
                }
                if (el.id === "account-input") {
                    var digitsOnly = val.replace(/\D/g, "");
                    if (digitsOnly.length !== 16) {
                        return "input-tap:" + prepareTapCoords(el, false);
                    }
                }
                if (val.length > 0) {
                    var submitted = submitParentFormAction(el);
                    if (!submitted) {
                        try {
                            el.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true }));
                        } catch (eKey) {}
                    }
                }
                try {
                    el.blur();
                } catch (eBlur) {}
                reportInputFocused(false);
                setTimeout(function() {
                    scanElements(false);
                }, 140);
                return "hide-ime";
            }
            return "input-tap:" + prepareTapCoords(el, false);
        }

        markOverlayTransition();

        if (isTurnstileElement(el)) {
            return "tap:" + prepareTapCoords(el, true);
        }

        if (el.tagName === "IFRAME") {
            return "tap:" + prepareTapCoords(el, false);
        }

        if (el.closest && (el.closest("#cinejoy-update-card") || el.closest("#cinejoy-app-updates"))) {
            return "tap:" + prepareTapCoords(el, false);
        }

        if (isOrderGrip(el)) {
            holdGrip(state.heldGrip === el ? null : el);
            return "clicked";
        }

        if (el.tagName === "A" && el.target === "_blank" && !el.getAttribute("aria-haspopup")) {
            return "tap:" + prepareTapCoords(el, false);
        }

        var hasParentButton = !!(el.parentElement && el.parentElement.closest && el.parentElement.closest("button"));
        if (typeof el.click === "function") {
            if (hasParentButton) {
                var stopNestedClick = function(ev) {
                    ev.stopPropagation();
                };
                el.addEventListener("click", stopNestedClick, false);
                try {
                    el.click();
                } finally {
                    el.removeEventListener("click", stopNestedClick, false);
                }
            } else if (clickWatchingForFiles(el)) {
                return "tap:" + prepareTapCoords(el, false);
            }
        } else {
            var rect = el.getBoundingClientRect();
            var cx = rect.left + rect.width * 0.5;
            var cy = rect.top + rect.height * 0.5;
            try {
                el.dispatchEvent(new MouseEvent("click", { bubbles: !hasParentButton, cancelable: true, view: window, clientX: cx, clientY: cy }));
            } catch (eClk) {}
        }

        var clickedSettingsTab = (el.closest && el.closest(".settings-tab")) ? el.closest(".settings-tab") : null;
        setTimeout(function() {
            syncWatchPageState();
            scanElements(false);
            if (clickedSettingsTab && document.body && document.body.contains(clickedSettingsTab)) {
                var targetSection = null;
                if (clickedSettingsTab.id === "cinejoy-settings-tab-updates") {
                    targetSection = document.getElementById("cinejoy-app-updates");
                }
                if (!targetSection) {
                    var ctrlId = clickedSettingsTab.getAttribute("aria-controls") || clickedSettingsTab.getAttribute("data-section") || "";
                    if (ctrlId) {
                        targetSection = document.getElementById(ctrlId);
                    }
                }
                if (!targetSection) {
                    targetSection = settingsCardFor(clickedSettingsTab);
                }
                if (targetSection) {
                    scrollIntoViewNow(targetSection, "start", "nearest");
                    var vwS = window.innerWidth || 1280;
                    var vhS = window.innerHeight || 720;
                    scanElements(false);
                    var firstSecCtrl = null;
                    for (var si2 = 0; si2 < state.spatialMap.length; si2++) {
                        if (targetSection.contains(state.spatialMap[si2].el)) {
                            firstSecCtrl = state.spatialMap[si2].el;
                            break;
                        }
                    }
                    if (!firstSecCtrl) {
                        var secInputs = targetSection.querySelectorAll(SELECTOR);
                        for (var sk = 0; sk < secInputs.length; sk++) {
                            if (isVisibleElement(secInputs[sk], vwS, vhS, true)) {
                                firstSecCtrl = secInputs[sk];
                                break;
                            }
                        }
                    }
                    if (firstSecCtrl) {
                        applyFocus(firstSecCtrl, null);
                        return;
                    }
                }
            }
            if (!isTextInputControl(document.activeElement)) {
                ensureFocus();
            }
            if (isWatchRoute()) {
                scheduleHudAutoHide();
            }
        }, 140);
        return "clicked";
    }

    var ESCAPE_PROBE_WINDOW_MS = 15000;
    var ESCAPE_STEPS_MAX = 4;

    function escapeWasIgnoredBy(overlay, nowMs) {
        if (!overlay || !overlay.getAttribute) {
            return false;
        }
        if (overlay.getAttribute("data-cj-esc-ignored") === "1") {
            return true;
        }
        var probe = state.escapeProbe;
        var wentBackAStep = !!probe && probe.steps < ESCAPE_STEPS_MAX && probe.text !== overlay.textContent;
        if (probe && probe.el === overlay && nowMs - probe.at < ESCAPE_PROBE_WINDOW_MS && !wentBackAStep) {
            state.escapeProbe = null;
            try {
                overlay.setAttribute("data-cj-esc-ignored", "1");
            } catch (eAttr) {}
            return true;
        }
        return false;
    }

    function rememberEscapeSent(overlay, nowMs) {
        var last = state.escapeProbe;
        state.escapeProbe = { el: overlay, at: nowMs, text: overlay.textContent, steps: last && last.el === overlay ? last.steps + 1 : 0 };
    }

    function forgetEscapeIfClosed(overlay, vw, vh) {
        var probe = state.escapeProbe;
        if (!probe || probe.el !== overlay) {
            return;
        }
        if (!isNodeDisplayed(overlay) || findActiveOverlay(vw, vh) !== overlay) {
            state.escapeProbe = null;
        }
    }

    var ESCAPE_ANSWER_MS = 60;

    function clickAwayFrom(overlay) {
        if (!isNodeDisplayed(overlay)) {
            return;
        }
        var target = overlay.getAttribute("role") === "button" ? overlay : document.body;
        try {
            target.dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true, view: window }));
        } catch (e) {}
    }

    function dismissActiveOverlay() {
        var activeEl = document.activeElement;
        if (isTextInputControl(activeEl)) {
            try {
                activeEl.blur();
            } catch (e) {}
            reportInputFocused(false);
            return "blur-ime";
        }
        reconcileInputFocus(false);
        if (state.heldGrip) {
            var stillHeld = document.body.contains(state.heldGrip);
            holdGrip(null);
            if (stillHeld) {
                return "dismissed";
            }
        }
        markOverlayTransition();

        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;

        var preview = shownPreviewCard();
        if (preview) {
            var closePreviewBtn = preview.querySelector('button[aria-label="Close preview"], button[aria-label*="Close"]');
            if (closePreviewBtn) {
                closePreviewBtn.click();
            } else {
                var scrim = document.querySelector('div[class*="fixed"][class*="inset-0"]');
                if (scrim) {
                    scrim.click();
                }
            }
            setTimeout(function() {
                state.cacheTime = 0;
                ensureFocus();
                if (isWatchRoute()) {
                    scheduleHudAutoHide();
                }
            }, 90);
            return "dismissed";
        }

        var overlay = findActiveOverlay(vw, vh);
        if (overlay && overlay.classList.contains("shorts-root")) {
            return "none";
        }
        if (overlay) {
            var closeBtn = findOverlayCloseButton(overlay);
            if (closeBtn) {
                state.escapeProbe = null;
                closeBtn.click();
            } else {
                if (escapeWasIgnoredBy(overlay, Date.now())) {
                    return "none";
                }
                try {
                    var escEvt = new KeyboardEvent("keydown", { key: "Escape", code: "Escape", keyCode: 27, which: 27, bubbles: true });
                    document.dispatchEvent(escEvt);
                } catch (e) {}
                rememberEscapeSent(overlay, Date.now());
                setTimeout(function() { clickAwayFrom(overlay); }, ESCAPE_ANSWER_MS);
                setTimeout(function() { forgetEscapeIfClosed(overlay, vw, vh); }, 700);
            }
            setTimeout(function() {
                state.cacheTime = 0;
                if (!closeBtn) {
                    forgetEscapeIfClosed(overlay, vw, vh);
                }
                ensureFocus();
                if (isWatchRoute()) {
                    scheduleHudAutoHide();
                }
            }, 90);
            return "dismissed";
        }

        return "none";
    }

    function findActiveVideo() {
        var videos = document.querySelectorAll("video");
        if (videos.length > 0) {
            return videos[0];
        }
        var frames = document.querySelectorAll("iframe");
        for (var i = 0; i < frames.length; i++) {
            try {
                var doc = frames[i].contentDocument || frames[i].contentWindow.document;
                if (doc) {
                    var innerVideos = doc.querySelectorAll("video");
                    if (innerVideos.length > 0) {
                        return innerVideos[0];
                    }
                }
            } catch (e) {}
        }
        return null;
    }

    function setVideoPausedState(shouldPlay) {
        var vid = findActiveVideo();
        if (!vid) {
            return false;
        }
        try {
            if (shouldPlay) {
                vid.play();
                showPlayerControls(true);
            } else {
                vid.pause();
                showPlayerControls(false);
            }
            return true;
        } catch (e) {
            return false;
        }
    }

    function toggleVideo() {
        var vid = findActiveVideo();
        if (!vid) {
            return false;
        }
        return setVideoPausedState(vid.paused);
    }

    function seekVideo(deltaSeconds, isRepeat) {
        if (!isWatchRoute()) {
            return false;
        }
        showPlayerControls(true);
        return dispatchNativeDirectionalSeek(deltaSeconds >= 0, isRepeat);
    }

    function disconnectObserver() {
        if (state.observer) {
            state.observer.disconnect();
            state.observer = null;
        }
        if (state.refreshTimer) {
            clearTimeout(state.refreshTimer);
            state.refreshTimer = null;
        }
    }

    function markOverlayTransition() {
        state.overlayTransitionUntil = Date.now() + 1200;
        forgetActiveOverlay();
        syncBodyObserver();
    }

    function syncBodyObserver() {
        if (isWatchRoute() && state.hudHidden) {
            disconnectObserver();
            return;
        }
        var isSettings = location.pathname === "/settings" || location.pathname === "/settings/";
        var needsSettingsCard = isSettings && (!document.getElementById("cinejoy-app-updates") || (document.querySelector(".settings-nav") && !document.getElementById("cinejoy-settings-tab-updates")));
        var needsWatchMount = isWatchRoute() && (!state.boundVideoRef || !findNativeSeekControl());
        var inTransition = Date.now() < (state.overlayTransitionUntil || 0);
        var focusLost = state.currentElement ? !(document.body && document.body.contains(state.currentElement)) : !isWatchRoute();
        var shouldObserve = !state.contentReadySent || needsSettingsCard || needsWatchMount || inTransition || focusLost || mayImproveStart();
        if (shouldObserve) {
            installObserver();
        } else {
            disconnectObserver();
        }
    }

    function installObserver() {
        if (!state.focusListenerInstalled) {
            state.focusListenerInstalled = true;
            document.addEventListener("focusin", function(ev) {
                var target = ev && ev.target;
                if (isTextInputControl(target)) {
                    reportInputFocused(true);
                    noteTextInputActivity(target, Date.now());
                    watchFocusedInputRemoval(target);
                }
                if (!target || !isTextInputControl(target) || !document.body || !document.body.contains(target)) {
                    return;
                }
                injectStyles();
                clearFocusClass();
                state.currentElement = target;
                target.classList.add(FOCUS_CLASS);
            }, true);
            document.addEventListener("focusout", function(ev) {
                var target = ev && ev.target;
                if (isTextInputControl(target)) {
                    reportInputFocused(false);
                    if (document.body && document.body.contains(target)) {
                        forgetTextInput(target);
                    } else {
                        setTimeout(function() { restoreReplacedInput(); }, 0);
                    }
                }
            }, true);
            document.addEventListener("input", function(ev) {
                var target = ev && ev.target;
                if (isTextInputControl(target)) {
                    noteTextInputActivity(target, Date.now());
                }
            }, true);
        }
        if (isWatchRoute() && state.hudHidden) {
            return;
        }
        if (state.observer || !document.body || typeof MutationObserver === "undefined") {
            return;
        }
        state.observer = new MutationObserver(function() {
            if (!state.contentReadySent) {
                scheduleContentReadyCheck();
            }
            if (state.refreshTimer) {
                return;
            }
            state.refreshTimer = setTimeout(function() {
                state.refreshTimer = null;
                state.cacheTime = 0;
                var typingNow = reconcileInputFocus(false);
                if (isWatchRoute() && state.hudHidden) {
                    return;
                }
                syncWatchPageState();
                if (!typingNow) {
                    var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
                    var vh = window.innerHeight || document.documentElement.clientHeight || 720;
                    var overlay = findActiveOverlay(vw, vh);
                    if (!state.currentElement ||
                        !document.body.contains(state.currentElement) ||
                        (overlay && !isInOverlayScope(overlay, state.currentElement))) {
                        ensureFocus(overlay);
                    } else {
                        improveStart(overlay);
                    }
                }
                emitContentReadyOnce();
                syncBodyObserver();
            }, 300);
        });
        state.observer.observe(document.body, { childList: true, subtree: true });
    }

    function refresh() {
        applyTvPresets();
        injectStyles();
        syncWatchPageState();
        reconcileInputFocus(true);
        state.cacheTime = 0;
        var typingNow = !!(document.activeElement && isTextInputControl(document.activeElement) && document.body && document.body.contains(document.activeElement));
        if (!typingNow) {
            if (!state.currentElement || !document.body.contains(state.currentElement) || !findEntryForElement(state.currentElement)) {
                ensureFocus();
            }
        }
        emitContentReadyOnce();
        syncBodyObserver();
    }

    function blurFocusedInput() {
        var activeEl = document.activeElement;
        if (isTextInputControl(activeEl)) {
            try {
                activeEl.blur();
            } catch (e) {}
        }
        reportInputFocused(false);
    }

    function exitInputDown() {
        var activeEl = isTextInputControl(document.activeElement) ? document.activeElement : state.currentElement;
        var fromRect = (activeEl && activeEl.getBoundingClientRect) ? activeEl.getBoundingClientRect() : null;
        if (isTextInputControl(activeEl)) {
            try {
                activeEl.blur();
            } catch (e) {}
        }
        reportInputFocused(false);
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var activeOverlay = findActiveOverlay(vw, vh);
        scanElements(false, activeOverlay);
        var minTop = fromRect ? (fromRect.bottom - 4) : 0;
        var firstResult = null;
        var bestResultTop = 1e12;
        for (var i = 0; i < state.spatialMap.length; i++) {
            var item = state.spatialMap[i];
            if (item.el === activeEl || isTextInputControl(item.el)) {
                continue;
            }
            if (item.el.matches && item.el.matches('a[href*="/movie/"], a[href*="/tv/"], a[href*="/series/"], a[href*="/watch/"]') && item.top >= minTop) {
                if (item.top < bestResultTop) {
                    bestResultTop = item.top;
                    firstResult = item.el;
                }
            }
        }
        if (firstResult) {
            applyFocus(firstResult, activeOverlay);
            return true;
        }
        if (activeEl) {
            var curr = measureCurr(activeEl);
            var downCand = pickBestVerticalCandidate(curr, "down", false, false);
            if (downCand) {
                applyFocus(downCand.el, activeOverlay);
                return true;
            }
        }
        return ensureFocus(activeOverlay);
    }

    function onUpdateCardMounted() {
        if (isTextInputControl(document.activeElement)) {
            return false;
        }
        var card = document.getElementById("cinejoy-update-card");
        if (!card || card.getAttribute("data-layout") !== "full" || card.getAttribute("data-cj-toast") === "1" || !isNodeDisplayed(card)) {
            return false;
        }
        scanElements(false, card);
        var btn = card.querySelector('[data-cj-apply-btn="1"], .cj-up-btn-primary, button');
        if (btn) {
            applyFocus(btn, card);
            return true;
        }
        return false;
    }

    function jumpToQuickNav(mode) {
        blurFocusedInput();
        var vw = window.innerWidth || document.documentElement.clientWidth || 1280;
        var vh = window.innerHeight || document.documentElement.clientHeight || 720;
        var card = document.getElementById("cinejoy-update-card");
        if (card && card.getAttribute("data-cj-toast") !== "1" && isNodeDisplayed(card)) {
            var cardBtn = card.querySelector('[data-cj-apply-btn="1"], .cj-up-btn-primary, button');
            if (cardBtn && isVisibleElement(cardBtn, vw, vh, true)) {
                applyFocus(cardBtn, findActiveOverlay(vw, vh));
                return "focused";
            }
        }
        if (mode === "search") {
            if (location.pathname.indexOf("/search") === 0) {
                var inputs = document.querySelectorAll('input[type="search"], input[type="text"], input:not([type])');
                for (var si = 0; si < inputs.length; si++) {
                    if (isTextInputControl(inputs[si]) && isVisibleElement(inputs[si], vw, vh, true)) {
                        applyFocus(inputs[si], findActiveOverlay(vw, vh));
                        return "input-tap:" + prepareTapCoords(inputs[si], false);
                    }
                }
            }
            var searchLink = document.querySelector('a[href="/search"], a[href^="/search"]') ||
                Array.prototype.filter.call(document.querySelectorAll('button[aria-label="Search"]'), isNodeDisplayed)[0];
            if (searchLink && typeof searchLink.click === "function") {
                searchLink.click();
                markOverlayTransition();
                setTimeout(refresh, 140);
                return "navigated";
            }
            try {
                location.assign("/search");
                return "navigated";
            } catch (eNav) {}
            return "none";
        }
        if (isWatchRoute()) {
            showPlayerControls(true);
            var target = findNativePlayPauseButton() || findNativeSeekControl();
            if (target) {
                applyFocus(target, findActiveOverlay(vw, vh));
                return "focused";
            }
            return ensureFocus() ? "focused" : "none";
        }
        try {
            scrollWindowNow(0);
        } catch (eTop) {}
        scanElements(false, null);
        for (var hi = 0; hi < state.spatialMap.length; hi++) {
            if (isInHeaderBar(state.spatialMap[hi].el)) {
                applyFocus(state.spatialMap[hi].el, null);
                return "focused";
            }
        }
        return ensureFocus() ? "focused" : "none";
    }

    function scheduleImmediateRefresh() {
        if (state.refreshTimer) {
            clearTimeout(state.refreshTimer);
            state.refreshTimer = null;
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

    function handleSpaNavigationChange(ev) {
        var nextPath = location.pathname || "";
        if (nextPath !== state.lastPathname) {
            var cameBack = !!ev && ev.type === "popstate";
            if (!cameBack) {
                state.leftFrom[state.lastPathname] = (state.currentElement && state.currentElement.href) || "";
            }
            state.lastPathname = nextPath;
            notePageOpened(cameBack);
            holdChoices();
            markOverlayTransition();
            scheduleImmediateRefresh();
        } else {
            reconcileInputFocus(true);
        }
    }

    if (window.history) {
        var origPushState = window.history.pushState;
        if (typeof origPushState === "function") {
            window.history.pushState = function() {
                var ret = origPushState.apply(this, arguments);
                handleSpaNavigationChange();
                return ret;
            };
        }
        var origReplaceState = window.history.replaceState;
        if (typeof origReplaceState === "function") {
            window.history.replaceState = function() {
                var ret = origReplaceState.apply(this, arguments);
                handleSpaNavigationChange();
                return ret;
            };
        }
    }
    window.addEventListener("popstate", handleSpaNavigationChange);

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
    var navApi = {
        initialized: true,
        refresh: refresh,
        move: move,
        activateOrTap: activateOrTap,
        dismissActiveOverlay: dismissActiveOverlay,
        toggleVideo: toggleVideo,
        setVideoPlaying: setVideoPausedState,
        seekVideo: seekVideo,
        releaseOverlay: releaseOverlaySafely,
        reconcileInputFocus: function() { return reconcileInputFocus(true); },
        blurFocusedInput: blurFocusedInput,
        exitInputDown: exitInputDown,
        onUpdateCardMounted: onUpdateCardMounted,
        jumpToQuickNav: jumpToQuickNav,
        getCount: function() { return state.spatialMap.length; }
    };
    try {
        Object.defineProperty(window, "__cinejoySpatialNav", {
            value: Object.freeze(navApi),
            writable: false,
            enumerable: false,
            configurable: false
        });
    } catch (eNav) {
        window.__cinejoySpatialNav = navApi;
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

    notePageOpened(false);
    refresh();
})("__CJ_BRIDGE_TOKEN__");
"""
    }

    fun pictureInPictureScript(active: Boolean): String = ""

    fun refreshMapScript(): String = "if (window.__cinejoySpatialNav) { window.__cinejoySpatialNav.refresh(); }"

    fun routeTransitionScript(): String = "if (window.__cinejoySpatialNav) { window.__cinejoySpatialNav.releaseOverlay(false); window.__cinejoySpatialNav.refresh(); }"

    fun navigateBackCleanlyScript(): String = "if (window.__cinejoySpatialNav) { window.__cinejoySpatialNav.releaseOverlay(true); } else if (window.__cinejoyReleaseMedia) { window.__cinejoyReleaseMedia(false); }"

    fun reconcileInputFocusScript(): String = "if (window.__cinejoySpatialNav && window.__cinejoySpatialNav.reconcileInputFocus) { window.__cinejoySpatialNav.reconcileInputFocus(); }"

    fun blurFocusedInputScript(): String = "if (window.__cinejoySpatialNav && window.__cinejoySpatialNav.blurFocusedInput) { window.__cinejoySpatialNav.blurFocusedInput(); }"

    fun exitInputDownScript(): String = "if (window.__cinejoySpatialNav && window.__cinejoySpatialNav.exitInputDown) { window.__cinejoySpatialNav.exitInputDown(); }"

    fun jumpToQuickNav(
        webView: WebView,
        mode: String,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        onShowIme: () -> Unit = {}
    ) {
        val safeMode = if (mode == "search") "search" else "menu"
        safeEvaluate(
            webView,
            "window.__cinejoySpatialNav && window.__cinejoySpatialNav.jumpToQuickNav ? window.__cinejoySpatialNav.jumpToQuickNav('$safeMode') : 'none'"
        ) { rawResult ->
            val cleaned = rawResult?.trim()?.trim('"') ?: "none"
            if (cleaned.startsWith("input-tap:")) {
                val coords = cleaned.removePrefix("input-tap:").split(",")
                val rx = coords.getOrNull(0)?.toFloatOrNull()
                val ry = coords.getOrNull(1)?.toFloatOrNull()
                if (rx != null && ry != null && rx in 0.0f..1.0f && ry in 0.0f..1.0f && webView.width > 0 && webView.height > 0) {
                    dispatchTrustedTap(webView, rx * webView.width.toFloat(), ry * webView.height.toFloat())
                    onShowIme()
                }
            }
        }
    }

    fun dismissOverlayExpression(): String =
        "window.__cinejoySpatialNav ? window.__cinejoySpatialNav.dismissActiveOverlay() : 'none'"

    fun moveFocus(
        webView: WebView,
        direction: String,
        isRepeat: Boolean = false,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        onDone: () -> Unit = {}
    ) {
        safeEvaluate(
            webView,
            "if (window.__cinejoySpatialNav) { window.__cinejoySpatialNav.move('$direction', $isRepeat); }"
        ) { onDone() }
    }

    fun playVideo(
        webView: WebView,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit
    ) {
        safeEvaluate(
            webView,
            "if (window.__cinejoySpatialNav && window.__cinejoySpatialNav.setVideoPlaying) { window.__cinejoySpatialNav.setVideoPlaying(true); }"
        ) {}
    }

    fun pauseVideo(
        webView: WebView,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit
    ) {
        safeEvaluate(
            webView,
            "if (window.__cinejoySpatialNav && window.__cinejoySpatialNav.setVideoPlaying) { window.__cinejoySpatialNav.setVideoPlaying(false); }"
        ) {}
    }

    fun activateFocusedElement(
        webView: WebView,
        isEnterKey: Boolean = false,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        refreshMap: (WebView) -> Unit,
        onShowIme: () -> Unit = {},
        onHideIme: () -> Unit = {}
    ) {
        safeEvaluate(
            webView,
            "window.__cinejoySpatialNav ? window.__cinejoySpatialNav.activateOrTap($isEnterKey) : 'none'"
        ) { rawResult ->
            val cleaned = rawResult?.trim()?.trim('"') ?: "none"
            if (cleaned == "show-ime") {
                onShowIme()
                return@safeEvaluate
            }
            if (cleaned == "hide-ime") {
                onHideIme()
                return@safeEvaluate
            }
            val isInputTap = cleaned.startsWith("input-tap:")
            if (cleaned.startsWith("tap:") || isInputTap) {
                val rawCoords = if (isInputTap) {
                    cleaned.removePrefix("input-tap:")
                } else {
                    cleaned.removePrefix("tap:")
                }
                val coords = rawCoords.split(",")
                val rx = coords.getOrNull(0)?.toFloatOrNull()
                val ry = coords.getOrNull(1)?.toFloatOrNull()
                if (rx != null && ry != null && rx in 0.0f..1.0f && ry in 0.0f..1.0f && webView.width > 0 && webView.height > 0) {
                    dispatchTrustedTap(webView, rx * webView.width.toFloat(), ry * webView.height.toFloat())
                    if (isInputTap) {
                        onShowIme()
                    } else {
                        webView.postDelayed({ refreshMap(webView) }, 350L)
                    }
                }
            }
        }
    }

    fun toggleVideoPlayback(
        webView: WebView,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit
    ) {
        safeEvaluate(
            webView,
            "if (window.__cinejoySpatialNav) { window.__cinejoySpatialNav.toggleVideo(); }"
        ) {}
    }

    fun seekVideo(
        webView: WebView,
        deltaSeconds: Int,
        isRepeat: Boolean = false,
        safeEvaluate: (WebView, String, ((String?) -> Unit)?) -> Unit,
        onDone: () -> Unit = {}
    ) {
        safeEvaluate(
            webView,
            "if (window.__cinejoySpatialNav) { window.__cinejoySpatialNav.seekVideo($deltaSeconds, $isRepeat); }"
        ) { onDone() }
    }

    private fun dispatchTrustedTap(targetView: View, x: Float, y: Float) {
        val downTime = SystemClock.uptimeMillis()
        val downEvent = MotionEvent.obtain(
            downTime,
            downTime,
            MotionEvent.ACTION_DOWN,
            x,
            y,
            0
        ).apply {
            source = InputDevice.SOURCE_TOUCHSCREEN
        }
        try {
            targetView.dispatchTouchEvent(downEvent)
        } finally {
            downEvent.recycle()
        }
        targetView.postDelayed({
            val upTime = SystemClock.uptimeMillis()
            val upEvent = MotionEvent.obtain(
                downTime,
                upTime,
                MotionEvent.ACTION_UP,
                x,
                y,
                0
            ).apply {
                source = InputDevice.SOURCE_TOUCHSCREEN
            }
            try {
                if (targetView.isAttachedToWindow) {
                    targetView.dispatchTouchEvent(upEvent)
                }
            } finally {
                upEvent.recycle()
            }
        }, 40L)
    }
}
