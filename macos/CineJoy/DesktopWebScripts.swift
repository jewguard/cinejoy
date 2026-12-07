import Foundation

enum DesktopWebScripts {

    static let documentStartSource = """
(function() {
    if (window !== window.top) {
        return;
    }
    if (location.protocol !== "https:" || !/(^|\\.)cinejoy\\.pk$/i.test(location.hostname)) {
        return;
    }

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

    try {
        localStorage.setItem("cinejoy_notice_seen", "2026-10-fixed-4k-no-ads");
    } catch (e) {}
})();
"""

    static let documentEndSource = """
(function() {
    if (window !== window.top) {
        return;
    }
    if (location.protocol !== "https:" || !/(^|\\.)cinejoy\\.pk$/i.test(location.hostname)) {
        return;
    }
    if (window.__cinejoyDesktopController && window.__cinejoyDesktopController.initialized) {
        window.__cinejoyDesktopController.refresh();
        return;
    }

    var WATCH_CLASS = "cinejoy-watch-active";
    var STYLE_ATTR = "data-cinejoy-desktop-style";
    var stylesInjected = false;
    var boundVid = null;
    var boundClassMo = null;
    var bodyMo = null;
    var refreshTimer = null;
    var lastUrl = "";
    var applyingVideoFit = false;
    var contentReadySent = false;

    function postBridgeMessage(payload) {
        try {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.cinejoyNative) {
                window.webkit.messageHandlers.cinejoyNative.postMessage(payload);
            }
        } catch (e) {}
    }

    function injectStyles() {
        if (stylesInjected) {
            return;
        }
        var target = document.head || document.documentElement;
        if (!target) {
            return;
        }
        if (document.querySelector("style[" + STYLE_ATTR + "='true']")) {
            stylesInjected = true;
            return;
        }
        var style = document.createElement("style");
        style.setAttribute(STYLE_ATTR, "true");
        style.type = "text/css";
        style.textContent =
            "html, body { background-color: rgb(5, 5, 5) !important; }" +
            "html." + WATCH_CLASS + " .player-root { position: fixed !important; inset: 0 !important; width: 100dvw !important; height: 100dvh !important; max-width: 100dvw !important; max-height: 100dvh !important; overflow: hidden !important; }" +
            ".player-root video { width: 100% !important; height: 100% !important; transform: none !important; }" +
            ".player-root video.object-cover { object-fit: cover !important; }" +
            ".player-root video.object-fill { object-fit: fill !important; }" +
            ".player-root video.object-contain { object-fit: contain !important; }";
        target.appendChild(style);
        stylesInjected = true;
    }

    function applyVideoFitMode(vid, preferStorage) {
        if (!vid || applyingVideoFit) {
            return;
        }
        applyingVideoFit = true;
        try {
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
            if (boundClassMo && typeof boundClassMo.takeRecords === "function") {
                boundClassMo.takeRecords();
            }
        } finally {
            applyingVideoFit = false;
        }
    }

    function detachVideoObserver() {
        if (boundClassMo) {
            boundClassMo.disconnect();
            boundClassMo = null;
        }
        boundVid = null;
    }

    function syncBodyObserver(onWatch) {
        var shouldObserve = !contentReadySent || (onWatch && !boundVid);
        if (shouldObserve && !bodyMo && typeof MutationObserver !== "undefined" && document.body) {
            bodyMo = new MutationObserver(scheduleRefresh);
            bodyMo.observe(document.body, { childList: true, subtree: true });
        } else if (!shouldObserve && bodyMo) {
            bodyMo.disconnect();
            bodyMo = null;
        }
    }

    function isEditableTarget(el) {
        if (!el) {
            return false;
        }
        var tag = (el.tagName || "").toUpperCase();
        if (tag === "INPUT" || tag === "TEXTAREA" || tag === "SELECT") {
            return true;
        }
        if (el.isContentEditable) {
            return true;
        }
        return !!(el.closest && el.closest("input, textarea, select, [contenteditable='true'], [contenteditable='']"));
    }

    window.addEventListener("keydown", function(ev) {
        if (!ev || ev.repeat || ev.isComposing || ev.ctrlKey || ev.metaKey || ev.altKey) {
            return;
        }
        var key = (ev.key || "").toLowerCase();
        if (key !== "f") {
            return;
        }
        if (isEditableTarget(ev.target) || isEditableTarget(document.activeElement)) {
            return;
        }
        ev.preventDefault();
        ev.stopPropagation();
        ev.stopImmediatePropagation();
        var fsEl = document.fullscreenElement || document.webkitFullscreenElement;
        if (fsEl) {
            if (typeof document.exitFullscreen === "function") {
                try { document.exitFullscreen(); } catch (e1) {}
            } else if (typeof document.webkitExitFullscreen === "function") {
                try { document.webkitExitFullscreen(); } catch (e2) {}
            }
            return;
        }
        var fsVid = document.querySelector("video");
        if (fsVid && fsVid.webkitDisplayingFullscreen && typeof fsVid.webkitExitFullscreen === "function") {
            try { fsVid.webkitExitFullscreen(); } catch (e3) {}
            return;
        }
        postBridgeMessage({ type: "toggleFullscreen" });
    }, true);

    window.__cinejoyUpdateBannerState = window.__cinejoyUpdateBannerState || {
        payload: null,
        dismissedVersion: null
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
            card.style.cssText = "position:fixed;right:20px;bottom:20px;z-index:95;max-width:340px;width:calc(100vw - 40px);background:rgba(18,18,22,0.94);-webkit-backdrop-filter:blur(24px);backdrop-filter:blur(24px);border:1px solid rgba(255,255,255,0.08);border-radius:24px;box-shadow:0 24px 64px rgba(0,0,0,0.65);padding:18px 20px;color:rgb(255,255,255);font-family:'Inter',-apple-system,BlinkMacSystemFont,sans-serif;box-sizing:border-box;";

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
                postBridgeMessage({ type: "applyUpdateNow" });
            });

            var closeBtn = document.createElement("button");
            closeBtn.type = "button";
            closeBtn.style.cssText = "height:40px;padding:0 16px;border:1px solid rgba(255,255,255,0.08);border-radius:9999px;background:rgba(255,255,255,0.06);color:rgba(255,255,255,0.72);font-size:13px;font-weight:500;cursor:pointer;";
            closeBtn.textContent = "Later";
            closeBtn.addEventListener("click", function() {
                st.dismissedVersion = payload.version;
                postBridgeMessage({ type: "dismissUpdateBanner" });
                if (payload.mode !== "download") {
                    card.textContent = "";
                    var note = document.createElement("div");
                    note.style.cssText = "font-size:12px;color:rgba(235,238,245,0.88);text-align:center;padding:2px 0;";
                    note.textContent = "Update will apply automatically when CineJoy closes.";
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

    window.__cinejoyShowUpdateBanner = function(payload) {
        window.__cinejoyUpdateBannerState.payload = payload;
        window.__cinejoyRenderUpdateBanner();
    };

    function refresh() {
        injectStyles();
        if (boundVid && (!document.body || !document.body.contains(boundVid))) {
            detachVideoObserver();
        }
        var onWatch = location.pathname.indexOf("/watch/") !== -1;
        if (onWatch) {
            document.documentElement.classList.add(WATCH_CLASS);
            var vid = document.querySelector("video");
            if (vid) {
                applyVideoFitMode(vid);
                if (boundVid !== vid) {
                    detachVideoObserver();
                    boundVid = vid;
                    vid.addEventListener("loadedmetadata", function() { applyVideoFitMode(vid); });
                    if (typeof MutationObserver !== "undefined") {
                        boundClassMo = new MutationObserver(function() { applyVideoFitMode(vid); });
                        boundClassMo.observe(vid, { attributes: true, attributeFilter: ["class", "style"] });
                    }
                }
            }
        } else {
            document.documentElement.classList.remove(WATCH_CLASS);
            if (boundVid || boundClassMo) {
                detachVideoObserver();
            }
        }
        if (window.__cinejoyRenderUpdateBanner) {
            window.__cinejoyRenderUpdateBanner();
        }
        if (lastUrl !== location.href) {
            lastUrl = location.href;
            postBridgeMessage({ type: "routeChanged", url: location.href, isWatch: onWatch });
        }
        if (!contentReadySent) {
            var readyNodes = document.querySelectorAll('a[href*="/movie/"], a[href*="/tv/"], a[href*="/watch/"], button');
            if (readyNodes.length >= 4) {
                contentReadySent = true;
                postBridgeMessage({ type: "contentReady" });
            }
        }
        syncBodyObserver(onWatch);
    }

    function scheduleRefresh() {
        if (refreshTimer) {
            return;
        }
        refreshTimer = setTimeout(function() {
            refreshTimer = null;
            refresh();
        }, 220);
    }

    window.addEventListener("resize", function() {
        var v = document.querySelector("video");
        if (v) { applyVideoFitMode(v); }
    });
    window.addEventListener("storage", function(ev) {
        if (!ev || !ev.key || ev.key === "cinejoy_settings") {
            var v = document.querySelector("video");
            if (v) { applyVideoFitMode(v, true); }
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
                    if (v) { applyVideoFitMode(v, true); }
                }
            } catch (eFit) {}
            return ret;
        };
    }

    if (window.history) {
        var origPushState = window.history.pushState;
        if (typeof origPushState === "function") {
            window.history.pushState = function() {
                var ret = origPushState.apply(this, arguments);
                scheduleRefresh();
                return ret;
            };
        }
        var origReplaceState = window.history.replaceState;
        if (typeof origReplaceState === "function") {
            window.history.replaceState = function() {
                var ret = origReplaceState.apply(this, arguments);
                scheduleRefresh();
                return ret;
            };
        }
    }
    window.addEventListener("popstate", scheduleRefresh);

    window.__cinejoyDesktopController = {
        initialized: true,
        refresh: refresh
    };

    refresh();
})();
"""
}
