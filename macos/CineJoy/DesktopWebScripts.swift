import Foundation

enum DesktopWebScripts {

    static let documentStartSource = """
(function() {
    if (window !== window.top) {
        return;
    }

    function isMediaRetryUrl(url) {
        if (!url) {
            return false;
        }
        var lower = String(url).toLowerCase();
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
            var card = host.querySelector("form") || host.firstElementChild || host;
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
                existing.style.cssText = "margin-top:10px;padding:10px 12px;border-radius:10px;background:rgba(251,191,36,0.14);border:1px solid rgba(251,191,36,0.38);color:rgb(254,243,199);font-size:13px;line-height:1.4;text-align:center;";
                card.appendChild(existing);
            }
            existing.textContent = message;
        } catch (e) {}
    }

    function disableFullscreenApis() {
        try {
            var noopPromise = function() { return Promise.resolve(); };
            if (typeof Element !== "undefined" && Element.prototype) {
                try { Element.prototype.requestFullscreen = noopPromise; } catch (e1) {}
                try { Element.prototype.webkitRequestFullscreen = noopPromise; } catch (e2) {}
                try { Element.prototype.webkitEnterFullscreen = function() {}; } catch (e3) {}
            }
            if (typeof HTMLVideoElement !== "undefined" && HTMLVideoElement.prototype) {
                try { HTMLVideoElement.prototype.webkitEnterFullscreen = function() {}; } catch (e4) {}
                try { HTMLVideoElement.prototype.webkitRequestFullscreen = noopPromise; } catch (e5) {}
            }
        } catch (e) {}
    }

    disableFullscreenApis();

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
    if (window.__cinejoyDesktopController && window.__cinejoyDesktopController.initialized) {
        window.__cinejoyDesktopController.refresh();
        return;
    }

    var WATCH_CLASS = "cinejoy-watch-active";
    var STYLE_ATTR = "data-cinejoy-desktop-style";
    var boundVid = null;
    var refreshTimer = null;
    var lastUrl = "";
    var contentReadySent = false;

    function postBridgeMessage(payload) {
        try {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.cinejoyNative) {
                window.webkit.messageHandlers.cinejoyNative.postMessage(payload);
            }
        } catch (e) {}
    }

    function injectStyles() {
        if (document.querySelector("style[" + STYLE_ATTR + "='true']")) {
            return;
        }
        var style = document.createElement("style");
        style.setAttribute(STYLE_ATTR, "true");
        style.type = "text/css";
        style.textContent =
            "html, body { background-color: rgb(5, 5, 5) !important; }" +
            "button[aria-label*='fullscreen' i], button[aria-label*='full screen' i], button[title*='fullscreen' i], button[title*='full screen' i] { display: none !important; visibility: hidden !important; pointer-events: none !important; }" +
            "html." + WATCH_CLASS + " .player-root { position: fixed !important; inset: 0 !important; width: 100dvw !important; height: 100dvh !important; max-width: 100dvw !important; max-height: 100dvh !important; overflow: hidden !important; }";
        var target = document.head || document.documentElement;
        if (target) {
            target.appendChild(style);
        }
    }

    function applyVideoFitMode(vid) {
        if (!vid) {
            return;
        }
        var mode = "";
        if (vid.classList && vid.classList.contains("object-cover")) {
            mode = "cover";
        } else if (vid.classList && vid.classList.contains("object-fill")) {
            mode = "fill";
        } else if (vid.classList && vid.classList.contains("object-contain")) {
            mode = "contain";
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
        vid.style.setProperty("width", "100%", "important");
        vid.style.setProperty("height", "100%", "important");
        if (mode === "cover") {
            var vw = window.innerWidth || document.documentElement.clientWidth || 0;
            var vh = window.innerHeight || document.documentElement.clientHeight || 0;
            var nw = vid.videoWidth || 0;
            var nh = vid.videoHeight || 0;
            if (vw > 0 && vh > 0 && nw > 0 && nh > 0) {
                var screenRatio = vw / vh;
                var videoRatio = nw / nh;
                var scale = Math.max(screenRatio / videoRatio, videoRatio / screenRatio);
                scale = Math.max(1, Math.min(3, scale));
                vid.style.setProperty("object-fit", "contain", "important");
                vid.style.setProperty("transform-origin", "center center", "important");
                vid.style.setProperty("transform", "scale(" + scale.toFixed(4) + ")", "important");
            } else {
                vid.style.setProperty("object-fit", "cover", "important");
                vid.style.removeProperty("transform");
            }
        } else if (mode === "fill") {
            vid.style.setProperty("object-fit", "fill", "important");
            vid.style.setProperty("transform", "none", "important");
        } else {
            vid.style.setProperty("object-fit", "contain", "important");
            vid.style.setProperty("transform", "none", "important");
        }
    }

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
            card.style.cssText = "position:fixed;right:20px;bottom:20px;z-index:95;max-width:340px;width:calc(100vw - 40px);background:rgba(15,15,19,0.92);-webkit-backdrop-filter:blur(16px);backdrop-filter:blur(16px);border:1px solid rgba(255,255,255,0.12);border-radius:16px;box-shadow:0 12px 32px rgba(0,0,0,0.45);padding:14px 16px;color:rgb(242,244,248);font-family:-apple-system,BlinkMacSystemFont,sans-serif;box-sizing:border-box;";

            var header = document.createElement("div");
            header.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:8px;margin-bottom:8px;";
            var title = document.createElement("span");
            title.style.cssText = "font-size:14px;font-weight:700;letter-spacing:-0.01em;color:rgb(255,255,255);";
            title.textContent = "Update Ready";
            var pill = document.createElement("span");
            pill.style.cssText = "font-size:11px;font-weight:700;padding:2px 8px;border-radius:999px;background:rgba(255,214,10,0.16);color:rgb(255,214,10);";
            pill.textContent = "v" + String(payload.version || "");
            header.appendChild(title);
            header.appendChild(pill);
            card.appendChild(header);

            var groups = [
                { key: "added", label: "Added", color: "rgb(52,211,153)", bg: "rgba(52,211,153,0.14)" },
                { key: "fixed", label: "Fixed", color: "rgb(251,191,36)", bg: "rgba(251,191,36,0.14)" },
                { key: "removed", label: "Removed", color: "rgb(248,113,113)", bg: "rgba(248,113,113,0.14)" }
            ];
            var listWrap = document.createElement("div");
            listWrap.style.cssText = "display:flex;flex-direction:column;gap:5px;margin-bottom:12px;max-height:132px;overflow-y:auto;";
            var totalItems = 0;
            for (var gi = 0; gi < groups.length; gi++) {
                var g = groups[gi];
                var items = Array.isArray(payload[g.key]) ? payload[g.key] : [];
                for (var ii = 0; ii < items.length && ii < 2; ii++) {
                    totalItems++;
                    var row = document.createElement("div");
                    row.style.cssText = "display:flex;align-items:flex-start;gap:6px;font-size:12px;line-height:1.35;color:rgba(235,238,245,0.88);";
                    var tag = document.createElement("span");
                    tag.style.cssText = "flex-shrink:0;font-size:10px;font-weight:700;padding:1px 6px;border-radius:6px;background:" + g.bg + ";color:" + g.color + ";margin-top:1px;";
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
                fallbackRow.style.cssText = "font-size:12px;line-height:1.35;color:rgba(235,238,245,0.78);";
                fallbackRow.textContent = "Bug fixes and performance improvements.";
                listWrap.appendChild(fallbackRow);
            }
            card.appendChild(listWrap);

            var actions = document.createElement("div");
            actions.style.cssText = "display:flex;align-items:center;gap:8px;";
            var primaryBtn = document.createElement("button");
            primaryBtn.type = "button";
            primaryBtn.style.cssText = "flex:1;padding:8px 12px;border:none;border-radius:10px;background:rgb(255,214,10);color:rgb(10,10,14);font-size:12px;font-weight:700;cursor:pointer;";
            primaryBtn.textContent = payload.mode === "download" ? "Download Update" : "Restart Now";
            primaryBtn.addEventListener("click", function() {
                postBridgeMessage({ type: "applyUpdateNow" });
            });

            var closeBtn = document.createElement("button");
            closeBtn.type = "button";
            closeBtn.style.cssText = "padding:8px 12px;border:1px solid rgba(255,255,255,0.16);border-radius:10px;background:rgba(255,255,255,0.06);color:rgb(225,228,236);font-size:12px;font-weight:600;cursor:pointer;";
            closeBtn.textContent = "Close";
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
        var onWatch = location.pathname.indexOf("/watch/") !== -1;
        if (onWatch) {
            document.documentElement.classList.add(WATCH_CLASS);
            var vid = document.querySelector("video");
            if (vid) {
                applyVideoFitMode(vid);
                if (boundVid !== vid) {
                    boundVid = vid;
                    vid.addEventListener("loadedmetadata", function() { applyVideoFitMode(vid); });
                    if (typeof MutationObserver !== "undefined") {
                        var classMo = new MutationObserver(function() { applyVideoFitMode(vid); });
                        classMo.observe(vid, { attributes: true, attributeFilter: ["class"] });
                    }
                }
            }
        } else {
            document.documentElement.classList.remove(WATCH_CLASS);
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
            if (v) { applyVideoFitMode(v); }
        }
    });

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

    if (typeof MutationObserver !== "undefined" && document.body) {
        var observer = new MutationObserver(scheduleRefresh);
        observer.observe(document.body, { childList: true, subtree: true });
    }

    window.__cinejoyDesktopController = {
        initialized: true,
        refresh: refresh
    };

    refresh();
})();
"""
}
