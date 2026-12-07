package pk.cinejoy.tv

import android.os.Looper
import android.webkit.WebView
import java.security.SecureRandom

object SpatialNavigationEngine {

    private fun generateSlotName(prefix: String): String {
        val bytes = ByteArray(12)
        SecureRandom().nextBytes(bytes)
        val hex = CharArray(24)
        val digits = "0123456789abcdef"
        for (i in bytes.indices) {
            val v = bytes[i].toInt() and 0xFF
            hex[i * 2] = digits[v ushr 4]
            hex[i * 2 + 1] = digits[v and 0x0F]
        }
        return prefix + String(hex)
    }

    internal val coreSyncSlot: String = generateSlotName("__cj_cs_")
    internal val platformSyncSlot: String = generateSlotName("__cj_ps_")

    fun buildCoreScript(bridgeToken: String): String {
        val safeToken = if (bridgeToken.matches(Regex("^[0-9a-f]{64}$"))) bridgeToken else ""
        val coreSlot = coreSyncSlot
        val platformSlot = platformSyncSlot
        return """
(function(_tk) {
    if (window !== window.top) {
        return;
    }
    if (location.protocol !== "https:" || !/(^|\.)cinejoy\.pk$/i.test(location.hostname)) {
        return;
    }
    if (Object.prototype.hasOwnProperty.call(window, "$coreSlot")) {
        if (typeof window["$coreSlot"] === "function") {
            window["$coreSlot"](_tk);
        }
        if (Object.prototype.hasOwnProperty.call(window, "$platformSlot") && typeof window["$platformSlot"] === "function") {
            window["$platformSlot"](_tk, false);
        }
        return;
    }
    try {
        Object.defineProperty(window, "$coreSlot", {
            value: function(nextTk) {
                if (typeof nextTk === "string" && /^[0-9a-f]{64}$/.test(nextTk)) {
                    _tk = nextTk;
                }
            },
            writable: false,
            enumerable: false,
            configurable: false
        });
    } catch (eSync) {}

    (function injectPreconnectHints() {
        try {
            var target = document.head || document.documentElement;
            if (!target || target.querySelector("link[data-cj-preconnect='1']")) {
                return;
            }
            var hosts = [
                "https://api.themoviedb.org",
                "https://image.tmdb.org",
                "https://lists2.wing.st",
                "https://server2.wing.st",
                "https://api2.wing.st",
                "https://imdb2.wing.st",
                "https://subs2.wing.st",
                "https://recaps.wing.st"
            ];
            for (var i = 0; i < hosts.length; i++) {
                var link = document.createElement("link");
                link.rel = "preconnect";
                link.href = hosts[i];
                link.crossOrigin = "anonymous";
                link.setAttribute("data-cj-preconnect", "1");
                target.appendChild(link);
            }
        } catch (e) {}
    })();

    function isMediaRetryUrl(url) {
        if (!url) {
            return false;
        }
        var lower = String(url).toLowerCase();
        if (lower.indexOf("https://subs2.wing.st/sub/") === 0) {
            return true;
        }
        var exts = [".m3u8", ".ts", ".m4s", ".mp4", ".vtt", ".srt", ".aac", ".key", "/hls/", "manifest", "segment", "chunk"];
        for (var i = 0; i < exts.length; i++) {
            if (lower.indexOf(exts[i]) !== -1) {
                return true;
            }
        }
        return false;
    }

    function isAuthRetryUrl(url) {
        if (!url) {
            return false;
        }
        var lower = String(url).toLowerCase();
        return lower.indexOf("https://server2.wing.st/api/auth/login") === 0 ||
            lower.indexOf("https://server2.wing.st/api/auth/register") === 0;
    }

    function isTransientRetryStatus(status) {
        return status === 408 || status === 429 || (status >= 500 && status <= 599);
    }

    function isGatewayRetryStatus(status) {
        return status === 502 || status === 503 || status === 504;
    }

    function computeBackoffDelay(attempt) {
        var base = Math.min(350 * Math.pow(2, attempt), 1400);
        return base + Math.floor(Math.random() * 100);
    }

    function createAbortError() {
        try {
            return new DOMException("The operation was aborted.", "AbortError");
        } catch (e) {
            var err = new Error("The operation was aborted.");
            err.name = "AbortError";
            return err;
        }
    }

    function showAuthServerNotice(message) {
        try {
            var host = document.querySelector(".login-backdrop");
            if (!host) {
                return;
            }
            var card = host.querySelector(".login-panel") || host.firstElementChild || host;
            var existing = document.getElementById("cinejoy-auth-status-notice");
            if (!message) {
                if (existing && existing.parentNode) {
                    existing.parentNode.removeChild(existing);
                }
                return;
            }
            if (!existing) {
                existing = document.createElement("div");
                existing.id = "cinejoy-auth-status-notice";
                existing.setAttribute("role", "status");
                existing.style.cssText = "margin:12px 24px 0;padding:10px 14px;border-radius:14px;background:rgba(255,255,255,0.05);border:1px solid rgba(255,255,255,0.09);color:rgba(255,255,255,0.72);font-size:12.5px;line-height:1.4;text-align:center;";
                card.appendChild(existing);
            }
            existing.textContent = message;
        } catch (e) {}
    }

    if (!window.__cinejoyNetInstalled) {
        window.__cinejoyNetInstalled = true;

        if (typeof window.fetch === "function") {
            var origFetch = window.fetch.bind(window);
            window.fetch = function(input, init) {
                var isReqObj = (typeof Request !== "undefined") && (input instanceof Request);
                var url = (typeof input === "string") ? input : (input && input.url ? input.url : "");
                var method = ((init && init.method) || (input && input.method) || "GET").toUpperCase();
                var mediaRetry = isMediaRetryUrl(url) && (method === "GET" || method === "HEAD");
                var authRetry = isAuthRetryUrl(url) && method === "POST";
                if (!mediaRetry && !authRetry) {
                    return origFetch(input, init);
                }
                var maxRetries = mediaRetry ? 3 : 2;
                var signal = (init && init.signal) ? init.signal : (input && input.signal ? input.signal : null);

                function execAttempt(attempt) {
                    if (signal && signal.aborted) {
                        return Promise.reject(createAbortError());
                    }
                    var reqInput = input;
                    if (isReqObj && typeof input.clone === "function") {
                        try {
                            reqInput = input.clone();
                        } catch (eClone) {
                            reqInput = input;
                        }
                    }
                    return origFetch(reqInput, init).then(function(response) {
                        if (authRetry && response && response.ok) {
                            showAuthServerNotice("");
                        }
                        var shouldRetry = mediaRetry
                            ? isTransientRetryStatus(response.status)
                            : isGatewayRetryStatus(response.status);
                        if (shouldRetry && attempt < maxRetries) {
                            if (response && response.body && typeof response.body.cancel === "function") {
                                try {
                                    response.body.cancel();
                                } catch (eBody) {}
                            }
                            return new Promise(function(resolve, reject) {
                                var delay = mediaRetry ? computeBackoffDelay(attempt) : (attempt === 0 ? 800 : 1600);
                                setTimeout(function() {
                                    execAttempt(attempt + 1).then(resolve, reject);
                                }, delay);
                            });
                        }
                        if (authRetry && isGatewayRetryStatus(response.status)) {
                            showAuthServerNotice("Account server is temporarily unavailable. Please try again in a moment.");
                        }
                        return response;
                    }, function(err) {
                        if (signal && signal.aborted) {
                            throw err;
                        }
                        if (attempt < maxRetries) {
                            return new Promise(function(resolve, reject) {
                                var delay = mediaRetry ? computeBackoffDelay(attempt) : (attempt === 0 ? 800 : 1600);
                                setTimeout(function() {
                                    execAttempt(attempt + 1).then(resolve, reject);
                                }, delay);
                            });
                        }
                        if (authRetry) {
                            showAuthServerNotice("Account server is temporarily unavailable. Please try again in a moment.");
                        }
                        throw err;
                    });
                }

                return execAttempt(0);
            };
        }
    }

    var videoFitStylesInjected = false;
    var lastPostedFitMode = "";
    var boundFitVid = null;
    var boundFitMo = null;
    var applyingVideoFit = false;

    function detachFitObserver() {
        if (boundFitMo) {
            boundFitMo.disconnect();
            boundFitMo = null;
        }
        boundFitVid = null;
    }

    function ensureVideoFitStyles() {
        if (videoFitStylesInjected) {
            return;
        }
        try {
            var target = document.head || document.documentElement;
            if (!target) {
                return;
            }
            if (document.querySelector("style[data-cinejoy-video-fit='true']")) {
                videoFitStylesInjected = true;
                return;
            }
            var style = document.createElement("style");
            style.setAttribute("data-cinejoy-video-fit", "true");
            style.type = "text/css";
            style.textContent =
                ".player-root video { width: 100% !important; height: 100% !important; transform: none !important; }" +
                ".player-root video.object-cover { object-fit: cover !important; }" +
                ".player-root video.object-fill { object-fit: fill !important; }" +
                ".player-root video.object-contain { object-fit: contain !important; }";
            target.appendChild(style);
            videoFitStylesInjected = true;
        } catch (e) {}
    }

    ensureVideoFitStyles();

    window.__cinejoyApplyVideoFit = function(vid, preferStorage) {
        if (!vid || applyingVideoFit) {
            return;
        }
        applyingVideoFit = true;
        try {
            ensureVideoFitStyles();
            var mode = "";
            var hasClass = false;
            var hasInlineFit = false;
            if (!preferStorage) {
                var inlineFit = (vid.style && typeof vid.style.objectFit === "string")
                    ? vid.style.objectFit.trim().toLowerCase()
                    : "";
                if (inlineFit === "cover" || inlineFit === "fill" || inlineFit === "contain") {
                    mode = inlineFit;
                    hasInlineFit = true;
                } else if (vid.classList && vid.classList.contains("object-cover")) {
                    mode = "cover";
                    hasClass = true;
                } else if (vid.classList && vid.classList.contains("object-fill")) {
                    mode = "fill";
                    hasClass = true;
                } else if (vid.classList && vid.classList.contains("object-contain")) {
                    mode = "contain";
                    hasClass = true;
                }
            }
            if (!mode) {
                try {
                    var rawSettings = localStorage.getItem("cinejoy_settings");
                    var parsed = rawSettings ? JSON.parse(rawSettings) : null;
                    if (parsed && typeof parsed.videoFitMode === "string") {
                        mode = parsed.videoFitMode.toLowerCase();
                    }
                } catch (e) {}
            }
            if (mode !== "cover" && mode !== "fill") {
                mode = "contain";
            }
            if (vid.classList) {
                var targetCls = "object-" + mode;
                if ((preferStorage || hasInlineFit) && !vid.classList.contains(targetCls)) {
                    vid.classList.remove("object-cover", "object-fill", "object-contain");
                    vid.classList.add(targetCls);
                } else if (!hasClass && !vid.classList.contains(targetCls)) {
                    vid.classList.add(targetCls);
                }
            }
            if (boundFitMo && typeof boundFitMo.takeRecords === "function") {
                boundFitMo.takeRecords();
            }
            if (lastPostedFitMode !== mode) {
                lastPostedFitMode = mode;
                try {
                    if (window.__cinejoyNative && window.__cinejoyNative.setVideoFitMode) {
                        window.__cinejoyNative.setVideoFitMode(_tk, mode);
                    }
                } catch (eNat) {}
            }
        } finally {
            applyingVideoFit = false;
        }
    };

    window.__cinejoyBindVideoFit = function(vid) {
        if (!vid) {
            detachFitObserver();
            return;
        }
        if (boundFitVid && (!document.body || !document.body.contains(boundFitVid))) {
            detachFitObserver();
        }
        window.__cinejoyApplyVideoFit(vid);
        if (boundFitVid === vid) {
            return;
        }
        detachFitObserver();
        boundFitVid = vid;
        vid.addEventListener("loadedmetadata", function() { window.__cinejoyApplyVideoFit(vid); });
        vid.addEventListener("resize", function() { window.__cinejoyApplyVideoFit(vid); });
        if (typeof MutationObserver !== "undefined") {
            boundFitMo = new MutationObserver(function() {
                window.__cinejoyApplyVideoFit(vid);
            });
            boundFitMo.observe(vid, { attributes: true, attributeFilter: ["class", "style"] });
        }
    };

    if (!window.__cinejoyFitGlobalListeners) {
        window.__cinejoyFitGlobalListeners = true;
        window.addEventListener("resize", function() {
            var v = document.querySelector("video");
            if (v && window.__cinejoyApplyVideoFit) {
                window.__cinejoyApplyVideoFit(v);
            }
        });
        window.addEventListener("storage", function(ev) {
            if (!ev || !ev.key || ev.key === "cinejoy_settings") {
                var v = document.querySelector("video");
                if (v && window.__cinejoyApplyVideoFit) {
                    window.__cinejoyApplyVideoFit(v, true);
                }
            }
        });
        if (typeof Storage !== "undefined" && Storage.prototype && typeof Storage.prototype.setItem === "function" && !Storage.prototype.__cinejoySetItemHooked) {
            try {
                Object.defineProperty(Storage.prototype, "__cinejoySetItemHooked", {
                    value: true,
                    writable: false,
                    enumerable: false,
                    configurable: false
                });
            } catch (eHook) {
                Storage.prototype.__cinejoySetItemHooked = true;
            }
            var origStorageSetItem = Storage.prototype.setItem;
            Storage.prototype.setItem = function(k, val) {
                var ret = origStorageSetItem.apply(this, arguments);
                try {
                    if (this === window.localStorage && k === "cinejoy_settings") {
                        var v = document.querySelector("video");
                        if (v && window.__cinejoyApplyVideoFit) {
                            window.__cinejoyApplyVideoFit(v, true);
                        }
                    }
                } catch (eFit) {}
                return ret;
            };
        }
    }

    window.__cinejoyUpdateBannerState = window.__cinejoyUpdateBannerState || {
        payload: null,
        dismissedVersion: null,
        isBottomCenter: false
    };

    window.__cinejoyRenderUpdateBanner = function() {
        try {
            var st = window.__cinejoyUpdateBannerState;
            var existing = document.getElementById("cinejoy-update-card");
            if (!st || !st.payload || location.pathname !== "/" || st.dismissedVersion === st.payload.version) {
                if (existing && existing.parentNode) {
                    existing.parentNode.removeChild(existing);
                }
                return;
            }
            if (existing && existing.getAttribute("data-version") === st.payload.version) {
                return;
            }
            if (existing && existing.parentNode) {
                existing.parentNode.removeChild(existing);
            }
            var payload = st.payload;
            var card = document.createElement("div");
            card.id = "cinejoy-update-card";
            card.setAttribute("data-version", payload.version || "");
            var posCss = st.isBottomCenter
                ? "left:50%;transform:translateX(-50%);bottom:calc(74px + env(safe-area-inset-bottom, 0px));"
                : "right:20px;bottom:20px;";
            card.style.cssText = "position:fixed;" + posCss + "z-index:95;max-width:340px;width:calc(100vw - 32px);background:rgba(18,18,22,0.94);border:1px solid rgba(255,255,255,0.08);border-radius:24px;box-shadow:0 24px 64px rgba(0,0,0,0.65);padding:18px 20px;color:rgb(255,255,255);font-family:'Inter',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;box-sizing:border-box;";

            var header = document.createElement("div");
            header.style.cssText = "display:flex;align-items:baseline;justify-content:space-between;gap:8px;margin-bottom:10px;";
            var title = document.createElement("span");
            title.style.cssText = "font-size:15px;font-weight:600;letter-spacing:-0.015em;color:rgb(255,255,255);";
            title.textContent = "Update available";
            var pill = document.createElement("span");
            pill.style.cssText = "font-size:12px;font-weight:500;color:rgba(255,255,255,0.45);";
            pill.textContent = "v" + String(payload.version || "");
            header.appendChild(title);
            header.appendChild(pill);
            card.appendChild(header);

            var groups = [
                { key: "added", label: "Added" },
                { key: "fixed", label: "Fixed" },
                { key: "removed", label: "Removed" }
            ];
            var listWrap = document.createElement("div");
            listWrap.style.cssText = "display:flex;flex-direction:column;gap:6px;margin-bottom:16px;max-height:132px;overflow-y:auto;";
            var totalItems = 0;
            for (var gi = 0; gi < groups.length; gi++) {
                var g = groups[gi];
                var items = Array.isArray(payload[g.key]) ? payload[g.key] : [];
                for (var ii = 0; ii < items.length && ii < 2; ii++) {
                    totalItems++;
                    var row = document.createElement("div");
                    row.style.cssText = "display:flex;align-items:baseline;gap:8px;font-size:12.5px;line-height:1.4;color:rgba(255,255,255,0.72);";
                    var tag = document.createElement("span");
                    tag.style.cssText = "flex-shrink:0;font-size:11px;font-weight:600;color:rgba(255,255,255,0.42);min-width:46px;";
                    tag.textContent = g.label;
                    var txt = document.createElement("span");
                    txt.textContent = String(items[ii]);
                    row.appendChild(tag);
                    row.appendChild(txt);
                    listWrap.appendChild(row);
                }
            }
            if (totalItems === 0) {
                var fallbackRow = document.createElement("div");
                fallbackRow.style.cssText = "font-size:12.5px;line-height:1.4;color:rgba(255,255,255,0.62);";
                fallbackRow.textContent = "Bug fixes and performance improvements.";
                listWrap.appendChild(fallbackRow);
            }
            card.appendChild(listWrap);

            var actions = document.createElement("div");
            actions.style.cssText = "display:flex;align-items:center;gap:8px;";
            var primaryBtn = document.createElement("button");
            primaryBtn.type = "button";
            primaryBtn.style.cssText = "flex:1;height:40px;padding:0 16px;border:none;border-radius:9999px;background:rgb(255,255,255);color:rgb(0,0,0);font-size:13px;font-weight:600;cursor:pointer;";
            primaryBtn.textContent = payload.mode === "download" ? "Download" : "Restart Now";
            primaryBtn.addEventListener("click", function() {
                try {
                    if (window.__cinejoyNative && window.__cinejoyNative.applyUpdateNow) {
                        window.__cinejoyNative.applyUpdateNow(_tk);
                    }
                } catch (eAct) {}
            });

            var closeBtn = document.createElement("button");
            closeBtn.type = "button";
            closeBtn.style.cssText = "height:40px;padding:0 16px;border:1px solid rgba(255,255,255,0.08);border-radius:9999px;background:rgba(255,255,255,0.06);color:rgba(255,255,255,0.72);font-size:13px;font-weight:500;cursor:pointer;";
            closeBtn.textContent = "Later";
            closeBtn.addEventListener("click", function() {
                st.dismissedVersion = payload.version;
                try {
                    if (window.__cinejoyNative && window.__cinejoyNative.dismissUpdateBanner) {
                        window.__cinejoyNative.dismissUpdateBanner(_tk);
                    }
                } catch (eDis) {}
                if (payload.mode !== "download") {
                    card.textContent = "";
                    var note = document.createElement("div");
                    note.style.cssText = "font-size:12px;color:rgba(235,238,245,0.88);text-align:center;padding:2px 0;";
                    note.textContent = "Update will apply automatically on restart.";
                    card.appendChild(note);
                    setTimeout(function() {
                        if (card.parentNode) {
                            card.parentNode.removeChild(card);
                        }
                    }, 2200);
                } else if (card.parentNode) {
                    card.parentNode.removeChild(card);
                }
            });

            actions.appendChild(primaryBtn);
            actions.appendChild(closeBtn);
            card.appendChild(actions);

            if (document.body) {
                document.body.appendChild(card);
            }
        } catch (e) {}
    };

    window.__cinejoyShowUpdateBanner = function(payload, isBottomCenter) {
        window.__cinejoyUpdateBannerState.payload = payload;
        window.__cinejoyUpdateBannerState.isBottomCenter = !!isBottomCenter;
        window.__cinejoyRenderUpdateBanner();
    };

    window.__cinejoyReleaseMedia = function(preservePos) {
        try {
            detachFitObserver();
            lastPostedFitMode = "";
            var videos = document.querySelectorAll("video");
            var hadVideo = videos.length > 0;
            var savedTime = 0;
            for (var i = 0; i < videos.length; i++) {
                var v = videos[i];
                if (preservePos && !savedTime && v.currentTime && !isNaN(v.currentTime) && v.currentTime > 1) {
                    savedTime = v.currentTime;
                }
                try { v.pause(); } catch (e1) {}
                try { v.removeAttribute("src"); } catch (e2) {}
                try { v.srcObject = null; } catch (e3) {}
                try { v.load(); } catch (e4) {}
            }
            if (preservePos && hadVideo && location.pathname.indexOf("/watch/") !== -1) {
                sessionStorage.setItem("__cj_bg_resume", JSON.stringify({
                    path: location.pathname,
                    time: savedTime,
                    cleared: true
                }));
            }
        } catch (e) {}
    };

    window.__cinejoyResumeMedia = function() {
        try {
            var raw = sessionStorage.getItem("__cj_bg_resume");
            if (!raw) {
                return;
            }
            var info = JSON.parse(raw);
            if (!info || info.path !== location.pathname) {
                sessionStorage.removeItem("__cj_bg_resume");
                return;
            }
            if (info.cleared) {
                info.cleared = false;
                sessionStorage.setItem("__cj_bg_resume", JSON.stringify(info));
                location.reload();
                return;
            }
            if (info.time && info.time > 1) {
                var tries = 0;
                var restoreTimer = setInterval(function() {
                    tries++;
                    var vid = document.querySelector("video");
                    if (vid && vid.readyState >= 1) {
                        try {
                            vid.currentTime = info.time;
                            vid.play();
                        } catch (eSeek) {}
                        sessionStorage.removeItem("__cj_bg_resume");
                        clearInterval(restoreTimer);
                    } else if (tries >= 25) {
                        sessionStorage.removeItem("__cj_bg_resume");
                        clearInterval(restoreTimer);
                    }
                }, 250);
            } else {
                sessionStorage.removeItem("__cj_bg_resume");
            }
        } catch (e) {}
    };

    try {
        localStorage.setItem("cinejoy_notice_seen", "2026-10-fixed-4k-no-ads");
        var userQuality = sessionStorage.getItem("__cj_user_quality");
        var rawPlayer = localStorage.getItem("cinejoy_player_local");
        var playerCfg = rawPlayer ? JSON.parse(rawPlayer) : {};
        if (userQuality && /^[0-9]+$/.test(userQuality)) {
            playerCfg.quality = parseInt(userQuality, 10);
            playerCfg.mp4Quality = userQuality;
        } else {
            delete playerCfg.quality;
            playerCfg.mp4Quality = "auto";
        }
        localStorage.setItem("cinejoy_player_local", JSON.stringify(playerCfg));
    } catch (e) {}
})("$safeToken");
"""
    }

    private fun safeEvaluateJs(
        webView: WebView,
        script: String,
        callback: ((String?) -> Unit)? = null
    ) {
        if (!webView.isAttachedToWindow) {
            callback?.invoke(null)
            return
        }
        try {
            webView.evaluateJavascript(script, callback)
        } catch (_: Throwable) {
            callback?.invoke(null)
        }
    }

    private fun runOnUiImmediate(webView: WebView, action: () -> Unit) {
        if (Looper.myLooper() == Looper.getMainLooper()) {
            action()
        } else {
            webView.post(action)
        }
    }

    fun applyNetworkAndPresets(webView: WebView, bridgeToken: String?) {
        val token = bridgeToken ?: return
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, buildCoreScript(token))
        }
    }

    fun buildCoreTokenSyncScript(bridgeToken: String): String {
        val safeToken = if (bridgeToken.matches(Regex("^[0-9a-f]{64}$"))) bridgeToken else ""
        val coreSlot = coreSyncSlot
        val platformSlot = platformSyncSlot
        return "(function(_tk){if(window!==window.top){return;}if(location.protocol!==\"https:\"||!/(^|\\.)cinejoy\\.pk$/i.test(location.hostname)){return;}if(Object.prototype.hasOwnProperty.call(window,\"$coreSlot\")&&typeof window[\"$coreSlot\"]===\"function\"){window[\"$coreSlot\"](_tk);}if(Object.prototype.hasOwnProperty.call(window,\"$platformSlot\")&&typeof window[\"$platformSlot\"]===\"function\"){window[\"$platformSlot\"](_tk,false);}})(\"$safeToken\");"
    }

    fun syncBridgeTokens(webView: WebView, bridgeToken: String?) {
        val token = bridgeToken ?: return
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, buildCoreTokenSyncScript(token))
        }
    }

    fun injectIntoWebView(webView: WebView, bridgeToken: String?) {
        val token = bridgeToken ?: return
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, "Object.prototype.hasOwnProperty.call(window,\"$coreSyncSlot\")") { raw ->
                val installed = raw?.trim() == "true"
                if (!installed) {
                    safeEvaluateJs(webView, buildCoreScript(token))
                } else {
                    safeEvaluateJs(webView, buildCoreTokenSyncScript(token))
                }
                safeEvaluateJs(webView, PlatformWebEngine.buildScript(token))
            }
        }
    }

    fun showUpdateBanner(webView: WebView, payloadJson: String) {
        runOnUiImmediate(webView) {
            val bottomCenter = !PlatformWebEngine.IS_TV_ENGINE
            safeEvaluateJs(
                webView,
                "if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner($payloadJson, $bottomCenter); }"
            )
        }
    }

    fun refreshMap(webView: WebView) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, PlatformWebEngine.refreshMapScript())
        }
    }

    fun notifyRouteTransition(webView: WebView) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, PlatformWebEngine.routeTransitionScript())
        }
    }

    fun releaseMediaForBackground(webView: WebView) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(
                webView,
                "if (window.__cinejoyReleaseMedia) { window.__cinejoyReleaseMedia(true); }"
            )
        }
    }

    fun resumeMediaAfterForeground(webView: WebView) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(
                webView,
                "if (window.__cinejoyResumeMedia) { window.__cinejoyResumeMedia(); }"
            )
        }
    }

    fun handleBackKey(
        webView: WebView,
        onBlurIme: () -> Unit,
        onNotDismissed: () -> Unit
    ) {
        runOnUiImmediate(webView) {
            PlatformWebEngine.handleBackKey(webView, ::safeEvaluateJs, onBlurIme, onNotDismissed)
        }
    }

    fun navigateBackCleanly(webView: WebView) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, PlatformWebEngine.navigateBackCleanlyScript()) {
                webView.postDelayed({
                    if (webView.isAttachedToWindow && webView.canGoBack()) {
                        webView.goBack()
                    }
                }, 90L)
            }
        }
    }

    fun moveFocus(webView: WebView, direction: String) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            PlatformWebEngine.moveFocus(webView, direction, ::safeEvaluateJs)
        }
    }

    fun activateFocusedElement(
        webView: WebView,
        isEnterKey: Boolean = false,
        onShowIme: () -> Unit = {},
        onHideIme: () -> Unit = {}
    ) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            PlatformWebEngine.activateFocusedElement(
                webView,
                isEnterKey,
                ::safeEvaluateJs,
                ::refreshMap,
                onShowIme,
                onHideIme
            )
        }
    }

    fun toggleVideoPlayback(webView: WebView) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            PlatformWebEngine.toggleVideoPlayback(webView, ::safeEvaluateJs)
        }
    }

    fun seekVideo(webView: WebView, deltaSeconds: Int) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            PlatformWebEngine.seekVideo(webView, deltaSeconds, ::safeEvaluateJs)
        }
    }
}
