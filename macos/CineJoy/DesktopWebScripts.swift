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

    (function() {
        var moduleErrorPattern = /Failed to fetch dynamically imported module|Importing a module script failed|error loading dynamically imported module/i;
        function extractErrorMessage(event) {
            try {
                if (event && event.message) {
                    return String(event.message);
                }
                if (event && event.reason && event.reason.message) {
                    return String(event.reason.message);
                }
                if (event && event.reason) {
                    return String(event.reason);
                }
                if (event && event.error && event.error.message) {
                    return String(event.error.message);
                }
            } catch (e) {}
            return "";
        }
        function reloadOnceGuarded(key, guardMs) {
            var proceed = false;
            try {
                var now = Date.now();
                var last = parseInt(window.sessionStorage.getItem(key) || "0", 10);
                if (last && now - last < guardMs) {
                    return;
                }
                window.sessionStorage.setItem(key, String(now));
                proceed = true;
            } catch (e) {}
            if (!proceed) {
                return;
            }
            if (key !== "cinejoy_module_reload_at") {
                location.reload();
                return;
            }
            var reloaded = false;
            function reloadNow() {
                if (!reloaded) {
                    reloaded = true;
                    location.reload();
                }
            }
            try {
                setTimeout(reloadNow, 1500);
            } catch (e) {}
            try {
                if (typeof Promise === "undefined") {
                    reloadNow();
                    return;
                }
                var cleanup = Promise.resolve();
                if (window.caches && window.caches.keys) {
                    cleanup = cleanup.then(function() {
                        return window.caches.keys();
                    }).then(function(names) {
                        var chain = Promise.resolve();
                        for (var i = 0; i < names.length; i++) {
                            (function(cacheName) {
                                chain = chain.then(function() {
                                    return window.caches.delete(cacheName);
                                }, function() {});
                            })(names[i]);
                        }
                        return chain;
                    }, function() {});
                }
                if (navigator && navigator.serviceWorker && navigator.serviceWorker.getRegistrations) {
                    cleanup = cleanup.then(function() {
                        return navigator.serviceWorker.getRegistrations();
                    }).then(function(registrations) {
                        var chain = Promise.resolve();
                        for (var j = 0; j < registrations.length; j++) {
                            (function(registration) {
                                chain = chain.then(function() {
                                    return registration.unregister();
                                }, function() {});
                            })(registrations[j]);
                        }
                        return chain;
                    }, function() {});
                }
                cleanup.then(function() {
                    reloadNow();
                }, function() {
                    reloadNow();
                });
            } catch (e) {
                reloadNow();
            }
        }
        function handleModuleError(event) {
            var message = extractErrorMessage(event);
            if (message && moduleErrorPattern.test(message)) {
                reloadOnceGuarded("cinejoy_module_reload_at", 15000);
            }
        }
        try {
            window.addEventListener("error", handleModuleError, true);
        } catch (e) {}
        try {
            window.addEventListener("unhandledrejection", handleModuleError);
        } catch (e) {}
        function checkBlankPage() {
            try {
                if (location.pathname && location.pathname.indexOf("/watch/") !== -1) {
                    return;
                }
                if (!document.body) {
                    return;
                }
                var text = (document.body.innerText || document.body.textContent || "").replace(/^\\s+|\\s+$/g, "");
                if (text) {
                    return;
                }
                if (document.querySelector("video, iframe, canvas, img, svg")) {
                    return;
                }
                reloadOnceGuarded("cinejoy_blank_reload_at", 20000);
            } catch (e) {}
        }
        try {
            if (document.readyState === "loading") {
                document.addEventListener("DOMContentLoaded", function() {
                    setTimeout(checkBlankPage, 12000);
                });
            }
            setTimeout(checkBlankPage, 12000);
        } catch (e) {}
    })();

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
                "https://recaps.wing.st",
                "https://trailers.wing.st",
                "https://api.introdb.app",
                "https://api.theintrodb.org"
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
        var cdn = ["ttcdn-us.com", "/obj/tos-", "lightspeed.st", "nebula.bright67.online", "erebus.cursed.st"];
        for (var j = 0; j < cdn.length; j++) {
            if (lower.indexOf(cdn[j]) !== -1) {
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
        return lower.indexOf("https://server2.wing.st/api/auth/login") === 0;
    }

    function isTransientRetryStatus(status) {
        return status === 408 || status === 429 || (status >= 500 && status <= 599);
    }

    function isGatewayRetryStatus(status) {
        return status === 502 || status === 503 || status === 504;
    }

    function computeBackoffDelay(attempt) {
        var base = Math.min(150 * Math.pow(2, attempt), 600);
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

    function headerHasRange(headers) {
        if (!headers) {
            return false;
        }
        try {
            if (typeof headers.get === "function") {
                var direct = headers.get("range");
                return !!(direct && direct.length);
            }
            if (Object.prototype.toString.call(headers) === "[object Array]") {
                for (var ai = 0; ai < headers.length; ai++) {
                    var pair = headers[ai];
                    if (pair && String(pair[0]).toLowerCase() === "range") {
                        return !!(pair[1] && pair[1].length);
                    }
                }
                return false;
            }
            if (typeof headers === "object") {
                for (var key in headers) {
                    if (Object.prototype.hasOwnProperty.call(headers, key) && String(key).toLowerCase() === "range") {
                        return !!headers[key];
                    }
                }
            }
        } catch (e) {}
        return false;
    }

    function requestHasRangeHeader(input, init) {
        if (headerHasRange(init && init.headers)) {
            return true;
        }
        if (typeof Request !== "undefined" && input instanceof Request && headerHasRange(input.headers)) {
            return true;
        }
        return false;
    }

    function isFetchTimeoutEligible(url, method, hasRange) {
        if (method !== "GET" && method !== "HEAD") {
            return false;
        }
        if (hasRange) {
            return false;
        }
        var parsed = null;
        try {
            parsed = new URL(String(url), location.href);
        } catch (e) {
            return false;
        }
        var host = String(parsed.hostname || "").toLowerCase();
        var path = String(parsed.pathname || "").toLowerCase();
        var allowed = ["api.themoviedb.org", "lists2.wing.st", "server2.wing.st", "api2.wing.st", "imdb2.wing.st", "subs2.wing.st", "recaps.wing.st", "trailers.wing.st", "api.introdb.app", "api.theintrodb.org"];
        if (allowed.indexOf(host) === -1) {
            return false;
        }
        if (host === "server2.wing.st" && (path.indexOf("/api/auth") === 0 || path === "/t/w" || path.indexOf("/t/w/") === 0)) {
            return false;
        }
        if (host === "api2.wing.st" && path.indexOf("/g") === 0) {
            return false;
        }
        return true;
    }

    function isTTFBRetryStatus(status) {
        return status === 408 || status === 429 || status === 502 || status === 503 || status === 504;
    }

    function createAttemptSignal(callerSignal, timeoutMs) {
        var handle = {
            signal: callerSignal,
            timedOut: false,
            callerAborted: false,
            settled: false,
            clear: function() {}
        };
        if (typeof AbortController === "undefined") {
            return handle;
        }
        var controller = new AbortController();
        var timer = null;
        var composed = null;
        var listenerAttached = false;
        var onCallerAbort = function() {
            handle.callerAborted = true;
            try {
                controller.abort();
            } catch (e) {}
        };
        if (callerSignal) {
            if (typeof AbortSignal !== "undefined" && typeof AbortSignal.any === "function") {
                try {
                    composed = AbortSignal.any([callerSignal, controller.signal]);
                } catch (eCompose) {
                    composed = null;
                }
            }
            if (!composed) {
                if (callerSignal.aborted) {
                    onCallerAbort();
                } else {
                    try {
                        callerSignal.addEventListener("abort", onCallerAbort);
                        listenerAttached = true;
                    } catch (e) {}
                }
            }
        }
        if (timeoutMs > 0) {
            timer = setTimeout(function() {
                if (handle.settled) {
                    return;
                }
                handle.timedOut = true;
                try {
                    controller.abort();
                } catch (e) {}
            }, timeoutMs);
        }
        handle.signal = composed || controller.signal;
        handle.clear = function() {
            if (timer) {
                clearTimeout(timer);
                timer = null;
            }
            if (listenerAttached && callerSignal) {
                try {
                    callerSignal.removeEventListener("abort", onCallerAbort);
                } catch (e) {}
                listenerAttached = false;
            }
        };
        return handle;
    }

    if (!window.__cinejoyNetInstalled) {
        window.__cinejoyNetInstalled = true;

        if (typeof window.fetch === "function") {
            var origFetch = window.fetch.bind(window);
            window.fetch = function(input, init) {
                var isReqObj = (typeof Request !== "undefined") && (input instanceof Request);
                var url = (typeof URL !== "undefined" && input instanceof URL) ? input.href : ((typeof input === "string") ? input : (input && input.url ? input.url : ""));
                var method = ((init && init.method) || (input && input.method) || "GET").toUpperCase();
                var mediaRetry = isMediaRetryUrl(url) && (method === "GET" || method === "HEAD");
                var authRetry = isAuthRetryUrl(url) && method === "POST";
                var signal = (init && init.signal) ? init.signal : (input && input.signal ? input.signal : null);
                var ttfbRetry = !mediaRetry && !authRetry && isFetchTimeoutEligible(url, method, requestHasRangeHeader(input, init));
                if (!mediaRetry && !authRetry && !ttfbRetry) {
                    return origFetch(input, init);
                }
                if (ttfbRetry) {
                    return execTTFBAttempt(0);
                }
                var maxRetries = 2;

                function execTTFBAttempt(attempt) {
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
                    var handle = createAttemptSignal(signal, 8000);
                    var callInput = reqInput;
                    var callInit = init;
                    if (handle.signal && handle.signal !== signal) {
                        if (isReqObj && typeof Request !== "undefined") {
                            try {
                                var reqInit = {};
                                if (init) {
                                    for (var rk in init) {
                                        if (Object.prototype.hasOwnProperty.call(init, rk)) {
                                            reqInit[rk] = init[rk];
                                        }
                                    }
                                }
                                reqInit.signal = handle.signal;
                                callInput = new Request(reqInput, reqInit);
                                callInit = undefined;
                            } catch (eRequest) {
                                callInput = reqInput;
                                callInit = init;
                            }
                        } else {
                            var nextInit = {};
                            if (init) {
                                for (var key in init) {
                                    if (Object.prototype.hasOwnProperty.call(init, key)) {
                                        nextInit[key] = init[key];
                                    }
                                }
                            }
                            nextInit.signal = handle.signal;
                            callInput = reqInput;
                            callInit = nextInit;
                        }
                    }
                    var fetchPromise = null;
                    try {
                        fetchPromise = origFetch(callInput, callInit);
                    } catch (syncErr) {
                        var syncTimedOut = handle.timedOut;
                        var syncCallerAborted = handle.callerAborted;
                        handle.settled = true;
                        handle.clear();
                        if (syncTimedOut || syncCallerAborted || (signal && signal.aborted)) {
                            throw createAbortError();
                        }
                        throw syncErr;
                    }
                    return fetchPromise.then(function(response) {
                        var callerAborted = handle.callerAborted;
                        handle.settled = true;
                        handle.clear();
                        if (callerAborted || (signal && signal.aborted)) {
                            throw createAbortError();
                        }
                        var transient = isTTFBRetryStatus(response.status);
                        if (transient && attempt < 1) {
                            if (response && response.body && typeof response.body.cancel === "function") {
                                try {
                                    response.body.cancel();
                                } catch (eBody) {}
                            }
                            return new Promise(function(resolve, reject) {
                                setTimeout(function() {
                                    execTTFBAttempt(attempt + 1).then(resolve, reject);
                                }, 200);
                            });
                        }
                        return response;
                    }, function(err) {
                        var timedOut = handle.timedOut;
                        var callerAborted = handle.callerAborted;
                        handle.settled = true;
                        handle.clear();
                        if (callerAborted || (signal && signal.aborted)) {
                            throw createAbortError();
                        }
                        if (attempt < 1) {
                            return new Promise(function(resolve, reject) {
                                setTimeout(function() {
                                    execTTFBAttempt(attempt + 1).then(resolve, reject);
                                }, 200);
                            });
                        }
                        throw err;
                    });
                }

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
                                var delay = mediaRetry ? computeBackoffDelay(attempt) : (attempt === 0 ? 300 : 700);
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
                                var delay = mediaRetry ? computeBackoffDelay(attempt) : (attempt === 0 ? 300 : 700);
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

    function isSettingsRoute() {
        return location.pathname === "/settings" || location.pathname === "/settings/";
    }

    function syncBodyObserver(onWatch) {
        var needsSettingsCard = isSettingsRoute() && !document.getElementById("cinejoy-app-updates");
        var shouldObserve = !contentReadySent || needsSettingsCard || (onWatch && !boundVid);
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
        dismissedVersion: null,
        applying: false,
        applyingTimer: null,
        checking: false,
        checkTimer: null,
        checkResult: null,
        fixesExpanded: false
    };

    function isAutoUpdateEnabled() {
        try {
            return localStorage.getItem("cinejoy_auto_update") !== "false";
        } catch (e) {
            return true;
        }
    }

    function isVideoUpdatePopupsEnabled() {
        try {
            return localStorage.getItem("cinejoy_update_video_popups") !== "false";
        } catch (e) {
            return true;
        }
    }

    function injectUpdateUiStyles() {
        try {
            if (document.querySelector("style[data-cinejoy-update-styles='true']")) {
                return;
            }
            var target = document.head || document.documentElement;
            if (!target) {
                return;
            }
            var stEl = document.createElement("style");
            stEl.setAttribute("data-cinejoy-update-styles", "true");
            stEl.type = "text/css";
            stEl.textContent =
                "#cinejoy-update-card{position:fixed;z-index:95;color:#fff;font-family:Inter,ui-sans-serif,system-ui,-apple-system,BlinkMacSystemFont,sans-serif;box-sizing:border-box;}" +
                "#cinejoy-update-card[data-layout='full']{right:20px;bottom:20px;max-width:348px;width:calc(100vw - 32px);padding:18px 20px;border-radius:24px;background:rgba(16,16,19,0.78);-webkit-backdrop-filter:blur(24px) saturate(160%);backdrop-filter:blur(24px) saturate(160%);border:1px solid rgba(255,255,255,0.1);box-shadow:inset 0 1px rgba(255,255,255,0.08),0 20px 50px rgba(0,0,0,0.6);}" +
                "#cinejoy-update-card[data-layout='compact']{top:calc(env(safe-area-inset-top,0px) + 88px);right:calc(env(safe-area-inset-right,0px) + 24px);bottom:auto;left:auto;z-index:25;display:inline-flex;align-items:center;gap:8px;padding:6px 8px 6px 12px;border-radius:9999px;background:rgba(15,15,15,0.78);-webkit-backdrop-filter:blur(24px) saturate(160%);backdrop-filter:blur(24px) saturate(160%);border:1px solid rgba(255,255,255,0.12);box-shadow:inset 0 1px rgba(255,255,255,0.08),0 12px 32px rgba(0,0,0,0.55);opacity:0.88;transition:opacity 160ms ease;}" +
                "#cinejoy-update-card[data-layout='compact']:hover,#cinejoy-update-card[data-layout='compact']:focus-within{opacity:1;}" +
                "@media (max-width:640px){#cinejoy-update-card[data-layout='compact']{top:calc(env(safe-area-inset-top,0px) + 68px);left:50%;right:auto;transform:translateX(-50%);max-width:calc(100vw - 24px);}}" +
                "html[data-theme]:not([data-theme='default']) #cinejoy-update-card{background:color-mix(in srgb,var(--theme-global-accentA,#7a6bae) 12%,rgba(16,16,19,0.78));border-color:color-mix(in srgb,var(--theme-global-accentA,#7a6bae) 28%,rgba(255,255,255,0.12));}" +
                "html[data-theme-glass='off'] #cinejoy-update-card,html[data-flat-ui='on'] #cinejoy-update-card{background:rgba(16,16,19,0.96);-webkit-backdrop-filter:none;backdrop-filter:none;}" +
                "html[data-glass-refract='on'] #cinejoy-update-card,html[data-theme-id='aero'] #cinejoy-update-card{box-shadow:inset 0 1px 0 rgba(255,255,255,0.18),inset 0 -1px 0 rgba(255,255,255,0.06),0 20px 50px rgba(0,0,0,0.62);border-color:rgba(255,255,255,0.18);}" +
                ".cj-upd-head{display:flex;align-items:center;justify-content:space-between;gap:10px;margin-bottom:12px;}" +
                ".cj-upd-title{font-size:15px;font-weight:650;letter-spacing:-0.015em;color:#fff;}" +
                ".cj-upd-badge{display:inline-flex;align-items:center;padding:2px 9px;border-radius:9999px;font-size:11.5px;font-weight:600;background:color-mix(in srgb,var(--theme-brand-accent,#95ff50) 14%,transparent);color:var(--theme-brand-accent,#95ff50);white-space:nowrap;}" +
                ".cj-upd-dot{width:7px;height:7px;border-radius:9999px;background:var(--theme-brand-accent,#95ff50);flex-shrink:0;}" +
                ".cj-upd-list{display:flex;flex-direction:column;gap:7px;margin-bottom:16px;max-height:132px;overflow-y:auto;}" +
                ".cj-upd-item{display:flex;align-items:flex-start;gap:8px;font-size:12.5px;line-height:1.42;color:rgba(255,255,255,0.8);}" +
                ".cj-upd-bullet{width:5px;height:5px;border-radius:9999px;margin-top:6px;flex-shrink:0;background:color-mix(in srgb,var(--theme-brand-accent,#95ff50) 72%,rgba(255,255,255,0.45));}" +
                ".cj-upd-actions{display:flex;align-items:center;gap:8px;}" +
                ".cj-upd-btn-primary{height:38px;padding:0 16px;border:none;border-radius:9999px;background:#f2f2f2;color:#0a0a0b;font-size:13px;font-weight:600;cursor:pointer;white-space:nowrap;transition:background-color 140ms ease,opacity 140ms ease;}" +
                ".cj-upd-btn-primary:hover:not(:disabled){background:#fff;}" +
                ".cj-upd-btn-primary:disabled{opacity:0.62;cursor:default;}" +
                "html[data-theme]:not([data-theme='default']) .cj-upd-btn-primary{background:var(--theme-global-accentA,#7a6bae);color:#fff;}" +
                "html[data-theme]:not([data-theme='default']) .cj-upd-btn-primary:hover:not(:disabled){background:var(--theme-global-accentB,#9081c4);}" +
                ".cj-upd-btn-secondary{height:38px;padding:0 14px;border:1px solid rgba(255,255,255,0.1);border-radius:9999px;background:rgba(255,255,255,0.06);color:rgba(255,255,255,0.88);font-size:13px;font-weight:500;cursor:pointer;white-space:nowrap;transition:background-color 140ms ease,opacity 140ms ease;}" +
                ".cj-upd-btn-secondary:hover:not(:disabled){background:rgba(255,255,255,0.12);}" +
                ".cj-upd-btn-secondary:disabled{opacity:0.6;cursor:default;}" +
                "#cinejoy-update-card[data-layout='full'] .cj-upd-btn-primary{flex:1;}" +
                ".cj-upd-compact-label{font-size:13px;font-weight:600;color:#fff;white-space:nowrap;line-height:1;}" +
                ".cj-upd-compact-ver{font-size:11.5px;font-weight:500;color:rgba(255,255,255,0.56);white-space:nowrap;line-height:1;}" +
                "#cinejoy-update-card[data-layout='compact'] .cj-upd-btn-primary{height:28px;padding:0 12px;font-size:12px;}" +
                "#cinejoy-update-card[data-layout='compact'] .cj-upd-btn-secondary{height:28px;padding:0 10px;font-size:12px;}" +
                ".cj-upd-status-wrap{display:flex;align-items:center;flex-wrap:wrap;gap:8px;}" +
                ".cj-upd-fixes-toggle{background:transparent;border:none;padding:0;color:var(--theme-brand-accent,#95ff50);font-size:12px;font-weight:600;cursor:pointer;}" +
                ".cj-upd-fixes-list{display:flex;flex-direction:column;gap:4px;margin-top:8px;padding:8px 10px;border-radius:12px;background:rgba(255,255,255,0.04);border:1px solid rgba(255,255,255,0.08);}" +
                "#cinejoy-app-updates .cj-upd-btn-primary,#cinejoy-app-updates .cj-upd-btn-secondary{height:34px;padding:0 14px;font-size:12.5px;}";
            target.appendChild(stEl);
        } catch (e) {}
    }

    function collectChangelogBullets(payload, limit) {
        var out = [];
        if (!payload) {
            return out;
        }
        var keys = ["fixed", "added", "removed"];
        for (var ki = 0; ki < keys.length; ki++) {
            var arr = Array.isArray(payload[keys[ki]]) ? payload[keys[ki]] : [];
            for (var ai = 0; ai < arr.length; ai++) {
                var txt = String(arr[ai] || "").replace(/\\s+/g, " ").trim();
                if (txt) {
                    out.push(txt);
                    if (out.length >= limit) {
                        return out;
                    }
                }
            }
        }
        return out;
    }

    function applyAutoUpdateSwitchState(btn, enabled, hasScope) {
        if (!btn) {
            return;
        }
        var cls = btn.getAttribute("data-cj-base-class") || "toggle";
        btn.setAttribute("aria-checked", enabled ? "true" : "false");
        btn.className = enabled ? (cls + " toggle-on") : cls;
        if (!hasScope) {
            btn.style.backgroundColor = enabled ? "rgb(63, 138, 29)" : "rgba(255, 255, 255, 0.12)";
            btn.style.borderColor = enabled ? "rgb(63, 138, 29)" : "rgba(255, 255, 255, 0.1)";
            var dot = btn.firstElementChild;
            if (dot) {
                dot.style.transform = enabled ? "translateX(20px)" : "translateX(0px)";
                dot.style.backgroundColor = enabled ? "rgb(255, 255, 255)" : "rgba(255, 255, 255, 0.7)";
            }
        }
    }

    function syncApplyingButtonsLive() {
        var st = window.__cinejoyUpdateBannerState;
        var card = document.getElementById("cinejoy-update-card");
        if (card) {
            var btn = card.querySelector("[data-cj-apply-btn='1']");
            if (btn) {
                var idle = btn.getAttribute("data-cj-idle-label") || "Restart";
                btn.disabled = !!st.applying;
                btn.textContent = st.applying ? "Restarting..." : idle;
            }
        }
        syncCheckForUpdatesRow();
    }

    function triggerApplyUpdate(isDownload) {
        var st = window.__cinejoyUpdateBannerState;
        if (!isDownload) {
            if (st.applying) {
                return;
            }
            st.applying = true;
            if (st.applyingTimer) {
                clearTimeout(st.applyingTimer);
            }
            st.applyingTimer = setTimeout(function() {
                st.applying = false;
                st.applyingTimer = null;
                syncApplyingButtonsLive();
            }, 6000);
            syncApplyingButtonsLive();
        }
        postBridgeMessage({ type: "applyUpdateNow" });
    }

    function getReadyUpdatePayload() {
        var st = window.__cinejoyUpdateBannerState;
        if (st.checkResult && st.checkResult.status === "available" && st.checkResult.payload) {
            return st.checkResult.payload;
        }
        return st.payload || null;
    }

    function syncCheckForUpdatesRow() {
        var sec = document.getElementById("cinejoy-app-updates");
        if (!sec) {
            return;
        }
        var st = window.__cinejoyUpdateBannerState;
        var descWrap = sec.querySelector("[data-cj-check-desc='1']");
        var btn = sec.querySelector("[data-cj-check-btn='1']");
        if (!descWrap || !btn) {
            return;
        }
        var readyPayload = getReadyUpdatePayload();
        descWrap.textContent = "";
        if (st.checking) {
            var chkTxt = document.createElement("span");
            chkTxt.textContent = "Checking for updates...";
            descWrap.appendChild(chkTxt);
            btn.className = "cj-upd-btn-secondary";
            btn.disabled = true;
            btn.textContent = "Checking...";
            return;
        }
        if (readyPayload) {
            var rowWrap = document.createElement("div");
            rowWrap.className = "cj-upd-status-wrap";
            var readyMsg = document.createElement("span");
            readyMsg.textContent = "Update v" + String(readyPayload.version || "") + " ready";
            var verBadge = document.createElement("span");
            verBadge.className = "cj-upd-badge";
            verBadge.textContent = "v" + String(readyPayload.version || "");
            rowWrap.appendChild(readyMsg);
            rowWrap.appendChild(verBadge);
            var bullets = collectChangelogBullets(readyPayload, 4);
            if (bullets.length > 0) {
                var tog = document.createElement("button");
                tog.type = "button";
                tog.className = "cj-upd-fixes-toggle";
                tog.textContent = st.fixesExpanded ? "Hide fixes" : "Show fixes";
                tog.addEventListener("click", function() {
                    st.fixesExpanded = !st.fixesExpanded;
                    syncCheckForUpdatesRow();
                });
                rowWrap.appendChild(tog);
            }
            descWrap.appendChild(rowWrap);
            if (bullets.length > 0 && st.fixesExpanded) {
                var fixesBox = document.createElement("div");
                fixesBox.className = "cj-upd-fixes-list";
                for (var fi = 0; fi < bullets.length; fi++) {
                    var itemEl = document.createElement("div");
                    itemEl.className = "cj-upd-item";
                    var dotEl = document.createElement("span");
                    dotEl.className = "cj-upd-bullet";
                    var spanEl = document.createElement("span");
                    spanEl.textContent = bullets[fi];
                    itemEl.appendChild(dotEl);
                    itemEl.appendChild(spanEl);
                    fixesBox.appendChild(itemEl);
                }
                descWrap.appendChild(fixesBox);
            }
            var isDl = readyPayload.mode === "download";
            btn.className = "cj-upd-btn-primary";
            btn.disabled = !isDl && !!st.applying;
            btn.textContent = (!isDl && st.applying) ? "Restarting..." : (isDl ? "Download" : "Restart?");
            return;
        }
        var res = st.checkResult;
        if (res && res.status === "up_to_date") {
            var upTxt = document.createElement("span");
            upTxt.textContent = res.currentVersion ? ("Up to date (v" + String(res.currentVersion) + ")") : "Up to date";
            descWrap.appendChild(upTxt);
        } else if (res && (res.status === "rate_limited" || res.status === "error")) {
            var errTxt = document.createElement("span");
            if (res.status === "rate_limited" && typeof res.retryAfterSeconds === "number" && res.retryAfterSeconds > 0) {
                var waitSec = Math.ceil(res.retryAfterSeconds);
                errTxt.textContent = "Please wait " + waitSec + "s before checking again.";
            } else {
                errTxt.textContent = String(res.message || "Could not check for updates.");
            }
            descWrap.appendChild(errTxt);
        } else {
            var idleTxt = document.createElement("span");
            idleTxt.textContent = "Manually check GitHub Releases for a newer version.";
            descWrap.appendChild(idleTxt);
        }
        btn.className = "cj-upd-btn-secondary";
        btn.disabled = false;
        btn.textContent = "Check for Updates";
    }

    window.__cinejoyUpdateCheckResult = function(res) {
        try {
            var st = window.__cinejoyUpdateBannerState;
            if (st.checkTimer) {
                clearTimeout(st.checkTimer);
                st.checkTimer = null;
            }
            st.checking = false;
            st.checkResult = res || { status: "error", message: "Could not check for updates." };
            if (st.checkResult.status === "available" && st.checkResult.payload) {
                st.payload = st.checkResult.payload;
                if (st.dismissedVersion === st.payload.version) {
                    st.dismissedVersion = null;
                }
            }
            syncCheckForUpdatesRow();
            if (window.__cinejoyRenderUpdateBanner) {
                window.__cinejoyRenderUpdateBanner();
            }
        } catch (e) {}
    };

    window.__cinejoySyncNativeAutoUpdate = function(enabled) {
        try {
            var next = !!enabled;
            try {
                localStorage.setItem("cinejoy_auto_update", next ? "true" : "false");
            } catch (eSet) {}
            var sec = document.getElementById("cinejoy-app-updates");
            if (sec) {
                var sw = sec.querySelector("button[data-cj-switch='auto-update']");
                if (sw) {
                    applyAutoUpdateSwitchState(sw, next, sec.getAttribute("data-cj-has-scope") === "1");
                }
            }
            if (window.__cinejoyRenderUpdateBanner) {
                window.__cinejoyRenderUpdateBanner();
            }
        } catch (e) {}
    };

    function syncAutoUpdateSettingsCard() {
        try {
            injectUpdateUiStyles();
            var existingSec = document.getElementById("cinejoy-app-updates");
            var existingTab = document.getElementById("cinejoy-settings-tab-updates");
            if (!isSettingsRoute()) {
                if (existingSec && existingSec.parentNode) {
                    existingSec.parentNode.removeChild(existingSec);
                }
                if (existingTab && existingTab.parentNode) {
                    existingTab.parentNode.removeChild(existingTab);
                }
                return;
            }
            var nav = document.querySelector(".settings-nav");
            if (nav && nav.getAttribute("data-cj-nav-bound") !== "1") {
                nav.setAttribute("data-cj-nav-bound", "1");
                nav.addEventListener("click", function(ev) {
                    var clickedTab = ev.target && ev.target.closest ? ev.target.closest(".settings-tab") : null;
                    if (!clickedTab || clickedTab.id === "cinejoy-settings-tab-updates") {
                        return;
                    }
                    var updatesTab = document.getElementById("cinejoy-settings-tab-updates");
                    if (updatesTab) {
                        updatesTab.classList.remove("is-active");
                    }
                    clickedTab.classList.add("is-active");
                });
            }
            var enabled = isAutoUpdateEnabled();
            var videoPopupsEnabled = isVideoUpdatePopupsEnabled();
            if (existingSec) {
                var existingScope = existingSec.getAttribute("data-cj-has-scope") === "1";
                var existingAuBtn = existingSec.querySelector("button[data-cj-switch='auto-update']");
                if (existingAuBtn) {
                    applyAutoUpdateSwitchState(existingAuBtn, enabled, existingScope);
                }
                var existingVpBtn = existingSec.querySelector("button[data-cj-switch='video-popups']");
                if (existingVpBtn) {
                    applyAutoUpdateSwitchState(existingVpBtn, videoPopupsEnabled, existingScope);
                }
                syncCheckForUpdatesRow();
                return;
            }
            var container = document.querySelector(".space-y-6");
            var febboxSec = document.getElementById("febbox");
            var cards = container ? container.querySelectorAll("section.glass-card") : document.querySelectorAll("section.glass-card");
            var anchor = febboxSec || (cards.length > 0 ? cards[cards.length - 1] : null);
            if (!anchor || !anchor.parentNode) {
                return;
            }
            var m = (anchor.className || "").match(/\\bsvelte-[a-z0-9]+\\b/i);
            var sc = m ? (" " + m[0]) : " svelte-1i19ct2";
            var hasScope = !!m;

            if (nav && !document.getElementById("cinejoy-settings-tab-updates")) {
                var sampleTab = nav.querySelector("button.settings-tab");
                var tm = sampleTab && sampleTab.className ? sampleTab.className.match(/\\bsvelte-[a-z0-9]+\\b/i) : null;
                var tsc = tm ? (" " + tm[0]) : sc;
                var tabBtn = document.createElement("button");
                tabBtn.type = "button";
                tabBtn.id = "cinejoy-settings-tab-updates";
                tabBtn.className = "settings-tab" + tsc;
                var svgNs = "http://www.w3.org/2000/svg";
                var svg = document.createElementNS(svgNs, "svg");
                svg.setAttribute("width", "24");
                svg.setAttribute("height", "24");
                svg.setAttribute("viewBox", "0 0 24 24");
                svg.setAttribute("fill", "none");
                svg.setAttribute("stroke", "currentColor");
                svg.setAttribute("stroke-width", "2");
                svg.setAttribute("stroke-linecap", "round");
                svg.setAttribute("stroke-linejoin", "round");
                svg.setAttribute("class", "lucide-icon lucide h-4 w-4 shrink-0");
                svg.setAttribute("aria-hidden", "true");
                var p1 = document.createElementNS(svgNs, "path");
                p1.setAttribute("d", "M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4");
                var p2 = document.createElementNS(svgNs, "polyline");
                p2.setAttribute("points", "7 10 12 15 17 10");
                var p3 = document.createElementNS(svgNs, "line");
                p3.setAttribute("x1", "12");
                p3.setAttribute("x2", "12");
                p3.setAttribute("y1", "15");
                p3.setAttribute("y2", "3");
                svg.appendChild(p1);
                svg.appendChild(p2);
                svg.appendChild(p3);
                tabBtn.appendChild(svg);
                tabBtn.appendChild(document.createTextNode(" Updates"));
                tabBtn.addEventListener("click", function() {
                    var parent = tabBtn.parentNode;
                    if (parent) {
                        var siblings = parent.querySelectorAll(".settings-tab");
                        for (var si = 0; si < siblings.length; si++) {
                            siblings[si].classList.remove("is-active");
                        }
                    }
                    tabBtn.classList.add("is-active");
                    var targetSec = document.getElementById("cinejoy-app-updates");
                    if (targetSec && typeof targetSec.scrollIntoView === "function") {
                        targetSec.scrollIntoView({ behavior: "smooth", block: "start" });
                    }
                });
                nav.appendChild(tabBtn);
            }

            var sec = document.createElement("section");
            sec.id = "cinejoy-app-updates";
            sec.className = "glass-card" + sc;
            sec.setAttribute("data-cj-has-scope", hasScope ? "1" : "0");
            if (!hasScope) {
                sec.style.cssText = "background:rgba(20,20,20,0.6);border:1px solid rgba(255,255,255,0.08);border-radius:20px;padding:24px;margin-bottom:24px;color:rgb(255,255,255);font-family:'Inter',-apple-system,BlinkMacSystemFont,sans-serif;";
            }

            var header = document.createElement("div");
            header.className = "section-header" + sc;
            var headerTextWrap = document.createElement("div");
            var titleEl = document.createElement("h2");
            titleEl.className = "section-title" + sc;
            titleEl.textContent = "App Updates";
            var subEl = document.createElement("p");
            subEl.className = "section-subtitle" + sc;
            subEl.textContent = "Control automatic updates, playback notifications, and manual checks.";
            if (!hasScope) {
                header.style.cssText = "display:flex;align-items:center;gap:14px;margin:0 0 20px;";
                titleEl.style.cssText = "font-size:17.6px;font-weight:600;color:rgba(255,255,255,0.95);margin:0;";
                subEl.style.cssText = "font-size:13.6px;color:rgba(255,255,255,0.65);margin:2px 0 0;";
            }
            headerTextWrap.appendChild(titleEl);
            headerTextWrap.appendChild(subEl);
            header.appendChild(headerTextWrap);

            var list = document.createElement("div");
            list.className = "settings-list" + sc;
            if (!hasScope) {
                list.style.cssText = "display:flex;flex-direction:column;gap:18px;";
            }

            function buildSwitchRow(labelText, descText, switchKey, initialVal, onToggle) {
                var r = document.createElement("div");
                r.className = "setting-row" + sc;
                var mWrap = document.createElement("div");
                mWrap.className = "setting-meta" + sc;
                var tEl = document.createElement("span");
                tEl.className = "setting-title" + sc;
                tEl.textContent = labelText;
                var dEl = document.createElement("span");
                dEl.className = "setting-desc" + sc;
                dEl.textContent = descText;
                if (!hasScope) {
                    r.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:16px;";
                    mWrap.style.cssText = "display:flex;flex-direction:column;gap:2px;";
                    tEl.style.cssText = "font-size:14.4px;font-weight:500;color:rgba(255,255,255,0.95);";
                    dEl.style.cssText = "font-size:12.8px;color:rgba(255,255,255,0.55);";
                }
                mWrap.appendChild(tEl);
                mWrap.appendChild(dEl);

                var cWrap = document.createElement("div");
                cWrap.className = "setting-control" + sc;
                var swBtn = document.createElement("button");
                swBtn.type = "button";
                swBtn.setAttribute("role", "switch");
                swBtn.setAttribute("aria-label", labelText);
                swBtn.setAttribute("data-cj-switch", switchKey);
                swBtn.setAttribute("data-cj-base-class", "toggle" + sc);
                var dotEl = document.createElement("span");
                dotEl.className = "toggle-dot" + sc;
                if (!hasScope) {
                    swBtn.style.cssText = "position:relative;display:block;width:44px;height:24px;border-radius:999px;border:1px solid rgba(255,255,255,0.1);padding:0;cursor:pointer;transition:background-color 160ms ease;";
                    dotEl.style.cssText = "position:absolute;top:2px;left:2px;display:block;width:18px;height:18px;border-radius:999px;transition:transform 160ms ease;";
                }
                swBtn.appendChild(dotEl);
                applyAutoUpdateSwitchState(swBtn, initialVal, hasScope);
                swBtn.addEventListener("click", function() {
                    onToggle(swBtn);
                });
                cWrap.appendChild(swBtn);
                r.appendChild(mWrap);
                r.appendChild(cWrap);
                return r;
            }

            var row1 = buildSwitchRow(
                "Auto Update",
                "Check for new CineJoy releases automatically and keep the app up to date.",
                "auto-update",
                enabled,
                function(btn) {
                    var next = !isAutoUpdateEnabled();
                    try {
                        localStorage.setItem("cinejoy_auto_update", next ? "true" : "false");
                    } catch (eSet) {}
                    applyAutoUpdateSwitchState(btn, next, hasScope);
                    if (window.__cinejoyRenderUpdateBanner) {
                        window.__cinejoyRenderUpdateBanner();
                    }
                    postBridgeMessage({ type: "setAutoUpdateEnabled", enabled: !!next });
                }
            );

            var row2 = buildSwitchRow(
                "Show Popups in Video",
                "Show a compact update popup during playback without interrupting controls.",
                "video-popups",
                videoPopupsEnabled,
                function(btn) {
                    var next = !isVideoUpdatePopupsEnabled();
                    try {
                        localStorage.setItem("cinejoy_update_video_popups", next ? "true" : "false");
                    } catch (eSetVp) {}
                    applyAutoUpdateSwitchState(btn, next, hasScope);
                    if (window.__cinejoyRenderUpdateBanner) {
                        window.__cinejoyRenderUpdateBanner();
                    }
                }
            );

            var row3 = document.createElement("div");
            row3.className = "setting-row" + sc;
            var meta3 = document.createElement("div");
            meta3.className = "setting-meta" + sc;
            var title3 = document.createElement("span");
            title3.className = "setting-title" + sc;
            title3.textContent = "Check for Updates";
            var desc3 = document.createElement("div");
            desc3.className = "setting-desc" + sc;
            desc3.setAttribute("data-cj-check-desc", "1");
            if (!hasScope) {
                row3.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:16px;";
                meta3.style.cssText = "display:flex;flex-direction:column;gap:4px;";
                title3.style.cssText = "font-size:14.4px;font-weight:500;color:rgba(255,255,255,0.95);";
                desc3.style.cssText = "font-size:12.8px;color:rgba(255,255,255,0.55);";
            }
            meta3.appendChild(title3);
            meta3.appendChild(desc3);

            var ctrl3 = document.createElement("div");
            ctrl3.className = "setting-control" + sc;
            var checkBtn = document.createElement("button");
            checkBtn.type = "button";
            checkBtn.setAttribute("data-cj-check-btn", "1");
            checkBtn.className = "cj-upd-btn-secondary";
            checkBtn.textContent = "Check for Updates";
            checkBtn.addEventListener("click", function() {
                var readyPayload = getReadyUpdatePayload();
                if (readyPayload) {
                    triggerApplyUpdate(readyPayload.mode === "download");
                    return;
                }
                var st = window.__cinejoyUpdateBannerState;
                if (st.checking) {
                    return;
                }
                st.checking = true;
                if (st.checkTimer) {
                    clearTimeout(st.checkTimer);
                }
                st.checkTimer = setTimeout(function() {
                    st.checkTimer = null;
                    window.__cinejoyUpdateCheckResult({
                        status: "error",
                        message: "Update check timed out. Please try again."
                    });
                }, 20000);
                syncCheckForUpdatesRow();
                postBridgeMessage({ type: "checkForUpdatesNow" });
            });
            ctrl3.appendChild(checkBtn);
            row3.appendChild(meta3);
            row3.appendChild(ctrl3);

            list.appendChild(row1);
            list.appendChild(row2);
            list.appendChild(row3);
            sec.appendChild(header);
            sec.appendChild(list);

            if (anchor.nextSibling) {
                anchor.parentNode.insertBefore(sec, anchor.nextSibling);
            } else {
                anchor.parentNode.appendChild(sec);
            }
            syncCheckForUpdatesRow();
        } catch (e) {}
    }

    window.__cinejoyRenderUpdateBanner = function() {
        try {
            injectUpdateUiStyles();
            var st = window.__cinejoyUpdateBannerState;
            var existing = document.getElementById("cinejoy-update-card");
            var isWatch = location.pathname.indexOf("/watch/") !== -1;
            if (!st || !st.payload || !isAutoUpdateEnabled() || st.dismissedVersion === st.payload.version || (isWatch && !isVideoUpdatePopupsEnabled())) {
                if (existing && existing.parentNode) {
                    existing.parentNode.removeChild(existing);
                }
                return;
            }
            var payload = st.payload;
            var desiredLayout = isWatch ? "compact" : "full";
            var isDownload = payload.mode === "download";
            if (existing && existing.getAttribute("data-version") === payload.version && existing.getAttribute("data-layout") === desiredLayout) {
                return;
            }
            if (existing && existing.parentNode) {
                existing.parentNode.removeChild(existing);
            }
            var card = document.createElement("div");
            card.id = "cinejoy-update-card";
            card.setAttribute("data-version", payload.version || "");
            card.setAttribute("data-layout", desiredLayout);

            if (isWatch) {
                var dot = document.createElement("span");
                dot.className = "cj-upd-dot";

                var labelEl = document.createElement("span");
                labelEl.className = "cj-upd-compact-label";
                labelEl.textContent = "Update now?";

                var verEl = document.createElement("span");
                verEl.className = "cj-upd-compact-ver";
                verEl.textContent = "v" + String(payload.version || "");

                var idleCompact = isDownload ? "Download" : "Restart";
                var actBtn = document.createElement("button");
                actBtn.type = "button";
                actBtn.className = "cj-upd-btn-primary";
                actBtn.setAttribute("data-cj-apply-btn", "1");
                actBtn.setAttribute("data-cj-idle-label", idleCompact);
                actBtn.textContent = st.applying ? "Restarting..." : idleCompact;
                actBtn.disabled = !!st.applying;
                actBtn.addEventListener("click", function() {
                    triggerApplyUpdate(isDownload);
                });

                var hideBtn = document.createElement("button");
                hideBtn.type = "button";
                hideBtn.className = "cj-upd-btn-secondary";
                hideBtn.setAttribute("aria-label", "Hide update popup");
                hideBtn.textContent = "Hide";
                hideBtn.addEventListener("click", function() {
                    st.dismissedVersion = payload.version;
                    postBridgeMessage({ type: "dismissUpdateBanner" });
                    if (card.parentNode) {
                        card.parentNode.removeChild(card);
                    }
                });

                card.appendChild(dot);
                card.appendChild(labelEl);
                card.appendChild(verEl);
                card.appendChild(actBtn);
                card.appendChild(hideBtn);
                if (document.body) {
                    document.body.appendChild(card);
                }
                return;
            }

            var header = document.createElement("div");
            header.className = "cj-upd-head";
            var title = document.createElement("span");
            title.className = "cj-upd-title";
            title.textContent = "Update available";
            var pill = document.createElement("span");
            pill.className = "cj-upd-badge";
            pill.textContent = "v" + String(payload.version || "");
            header.appendChild(title);
            header.appendChild(pill);
            card.appendChild(header);

            var listWrap = document.createElement("div");
            listWrap.className = "cj-upd-list";
            var bullets = collectChangelogBullets(payload, 3);
            if (bullets.length === 0) {
                bullets.push("Bug fixes and performance improvements.");
            }
            for (var bi = 0; bi < bullets.length; bi++) {
                var row = document.createElement("div");
                row.className = "cj-upd-item";
                var bullet = document.createElement("span");
                bullet.className = "cj-upd-bullet";
                var txt = document.createElement("span");
                txt.textContent = bullets[bi];
                row.appendChild(bullet);
                row.appendChild(txt);
                listWrap.appendChild(row);
            }
            card.appendChild(listWrap);

            var actions = document.createElement("div");
            actions.className = "cj-upd-actions";
            var idleFull = isDownload ? "Download" : "Restart Now";
            var primaryBtn = document.createElement("button");
            primaryBtn.type = "button";
            primaryBtn.className = "cj-upd-btn-primary";
            primaryBtn.setAttribute("data-cj-apply-btn", "1");
            primaryBtn.setAttribute("data-cj-idle-label", idleFull);
            primaryBtn.textContent = st.applying ? "Restarting..." : idleFull;
            primaryBtn.disabled = !!st.applying;
            primaryBtn.addEventListener("click", function() {
                triggerApplyUpdate(isDownload);
            });

            var closeBtn = document.createElement("button");
            closeBtn.type = "button";
            closeBtn.className = "cj-upd-btn-secondary";
            closeBtn.textContent = "Later";
            closeBtn.addEventListener("click", function() {
                st.dismissedVersion = payload.version;
                postBridgeMessage({ type: "dismissUpdateBanner" });
                if (!isDownload && isAutoUpdateEnabled()) {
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
        syncCheckForUpdatesRow();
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
        syncAutoUpdateSettingsCard();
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
        if (!ev || !ev.key || ev.key === "cinejoy_auto_update" || ev.key === "cinejoy_update_video_popups") {
            var sec = document.getElementById("cinejoy-app-updates");
            if (sec) {
                var scope = sec.getAttribute("data-cj-has-scope") === "1";
                var swAu = sec.querySelector("button[data-cj-switch='auto-update']");
                if (swAu) {
                    applyAutoUpdateSwitchState(swAu, isAutoUpdateEnabled(), scope);
                }
                var swVp = sec.querySelector("button[data-cj-switch='video-popups']");
                if (swVp) {
                    applyAutoUpdateSwitchState(swVp, isVideoUpdatePopupsEnabled(), scope);
                }
            }
            if (window.__cinejoyRenderUpdateBanner) {
                window.__cinejoyRenderUpdateBanner();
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

    try {
        if (localStorage.getItem("cinejoy_auto_update") === "false") {
            postBridgeMessage({ type: "setAutoUpdateEnabled", enabled: false });
        }
    } catch (ePref) {}

    refresh();
})();
"""
}
