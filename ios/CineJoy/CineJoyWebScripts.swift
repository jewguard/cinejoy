import Foundation

enum CineJoyWebScripts {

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

    window.__cinejoyReleaseMedia = function(preservePos) {
        try {
            var videos = document.querySelectorAll("video");
            var releasedAny = false;
            var savedTime = 0;
            for (var i = 0; i < videos.length; i++) {
                var v = videos[i];
                if (v.webkitPresentationMode === "picture-in-picture" || v.webkitCurrentPlaybackTargetIsWireless) {
                    continue;
                }
                releasedAny = true;
                if (preservePos && !savedTime && v.currentTime && !isNaN(v.currentTime) && v.currentTime > 1) {
                    savedTime = v.currentTime;
                }
                try { v.pause(); } catch (e1) {}
                try { v.removeAttribute("src"); } catch (e2) {}
                try { v.srcObject = null; } catch (e3) {}
                try { v.load(); } catch (e4) {}
            }
            if (preservePos && releasedAny && location.pathname.indexOf("/watch/") !== -1) {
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
    if (window.__cinejoyIosController && window.__cinejoyIosController.initialized) {
        window.__cinejoyIosController.refresh();
        return;
    }

    var WATCH_CLASS = "cinejoy-watch-active";
    var HUD_HIDDEN_CLASS = "cinejoy-hud-hidden";
    var STYLE_ATTR = "data-cinejoy-ios-style";
    var HUD_AUTO_HIDE_MS = 3000;
    var hudTimer = null;
    var refreshTimer = null;
    var boundVid = null;
    var boundClassMo = null;
    var bodyMo = null;
    var viewportChecked = false;
    var stylesInjected = false;
    var lastReportedWatch = null;
    var lastReportedUrl = "";
    var lastPostedFitMode = "";
    var lastReportedWebExternal = null;
    var applyingVideoFit = false;
    var contentReadySent = false;

    function ensureViewportMeta() {
        if (viewportChecked) {
            return;
        }
        var existing = document.querySelector('meta[name="viewport"]');
        if (!existing) {
            var target = document.head || document.documentElement;
            if (target) {
                var meta = document.createElement("meta");
                meta.name = "viewport";
                meta.setAttribute("content", "width=device-width, initial-scale=1, viewport-fit=cover");
                target.appendChild(meta);
                viewportChecked = true;
            }
        } else {
            viewportChecked = true;
        }
    }

    function injectSafeAreaAndHudStyles() {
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
            "html { overflow-x: clip !important; -webkit-text-size-adjust: 100% !important; }" +
            "html, body { background-color: rgb(5, 5, 5) !important; -webkit-tap-highlight-color: transparent; touch-action: manipulation; }" +
            "button, a, input, textarea, select { touch-action: manipulation; }" +
            "input, textarea, select { font-size: 16px !important; }" +
            ".login-backdrop { overflow-y: auto !important; -webkit-overflow-scrolling: touch !important; align-items: flex-start !important; padding-top: max(20px, env(safe-area-inset-top, 20px)) !important; }" +
            "html." + WATCH_CLASS + " .player-root { position: fixed !important; inset: 0 !important; width: 100dvw !important; height: 100dvh !important; max-width: 100dvw !important; max-height: 100dvh !important; overflow: hidden !important; }" +
            ".player-root video { width: 100% !important; height: 100% !important; transform: none !important; }" +
            ".player-root video.object-cover { object-fit: cover !important; }" +
            ".player-root video.object-fill { object-fit: fill !important; }" +
            ".player-root video.object-contain { object-fit: contain !important; }" +
            "[data-cj-hud-chrome='1'] { transition: opacity 180ms ease !important; }" +
            "html." + WATCH_CLASS + "." + HUD_HIDDEN_CLASS + " [data-cj-hud-chrome='1'] { opacity: 0 !important; visibility: hidden !important; pointer-events: none !important; }";
        target.appendChild(style);
        stylesInjected = true;
    }

    function postBridgeMessage(payload) {
        try {
            if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.cinejoyNative) {
                window.webkit.messageHandlers.cinejoyNative.postMessage(payload);
            }
        } catch (e) {}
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
            if (lastPostedFitMode !== mode) {
                lastPostedFitMode = mode;
                postBridgeMessage({ type: "videoFitModeChanged", mode: mode });
            }
        } finally {
            applyingVideoFit = false;
        }
    }

    window.__cinejoyUpdateBannerState = window.__cinejoyUpdateBannerState || {
        payload: null,
        dismissedVersion: null
    };

    function isAutoUpdateEnabled() {
        try {
            return localStorage.getItem("cinejoy_auto_update") !== "false";
        } catch (e) {
            return true;
        }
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

    function isSettingsRoute() {
        return location.pathname === "/settings" || location.pathname === "/settings/";
    }

    window.__cinejoySyncNativeAutoUpdate = function(enabled) {
        try {
            var next = !!enabled;
            try {
                localStorage.setItem("cinejoy_auto_update", next ? "true" : "false");
            } catch (eSet) {}
            var sec = document.getElementById("cinejoy-app-updates");
            if (sec) {
                var sw = sec.querySelector('button[role="switch"]');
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
            var enabled = isAutoUpdateEnabled();
            if (existingSec) {
                var existingBtn = existingSec.querySelector('button[role="switch"]');
                if (existingBtn) {
                    var existingScope = existingSec.getAttribute("data-cj-has-scope") === "1";
                    applyAutoUpdateSwitchState(existingBtn, enabled, existingScope);
                }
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
            var sc = m ? (" " + m[0]) : "";
            var hasScope = !!m;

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
                });
            }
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
            subEl.textContent = "Control automatic update checks for this CineJoy app.";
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
            var row = document.createElement("div");
            row.className = "setting-row" + sc;
            var meta = document.createElement("div");
            meta.className = "setting-meta" + sc;
            var rowTitle = document.createElement("span");
            rowTitle.className = "setting-title" + sc;
            rowTitle.textContent = "Auto Update";
            var rowDesc = document.createElement("span");
            rowDesc.className = "setting-desc" + sc;
            rowDesc.textContent = "Check for new CineJoy releases automatically and notify when an update is ready.";
            if (!hasScope) {
                row.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:16px;";
                meta.style.cssText = "display:flex;flex-direction:column;gap:2px;";
                rowTitle.style.cssText = "font-size:14.4px;font-weight:500;color:rgba(255,255,255,0.95);";
                rowDesc.style.cssText = "font-size:12.8px;color:rgba(255,255,255,0.55);";
            }
            meta.appendChild(rowTitle);
            meta.appendChild(rowDesc);

            var ctrl = document.createElement("div");
            ctrl.className = "setting-control" + sc;
            var sw = document.createElement("button");
            sw.type = "button";
            sw.setAttribute("role", "switch");
            sw.setAttribute("aria-label", "Auto Update");
            sw.setAttribute("data-cj-base-class", "toggle" + sc);
            var dot = document.createElement("span");
            dot.className = "toggle-dot" + sc;
            if (!hasScope) {
                sw.style.cssText = "position:relative;display:block;width:44px;height:24px;border-radius:999px;border:1px solid rgba(255,255,255,0.1);padding:0;cursor:pointer;transition:background-color 160ms ease;";
                dot.style.cssText = "position:absolute;top:2px;left:2px;display:block;width:18px;height:18px;border-radius:999px;transition:transform 160ms ease;";
            }
            sw.appendChild(dot);
            applyAutoUpdateSwitchState(sw, enabled, hasScope);
            sw.addEventListener("click", function() {
                var next = !isAutoUpdateEnabled();
                try {
                    localStorage.setItem("cinejoy_auto_update", next ? "true" : "false");
                } catch (eSet) {}
                applyAutoUpdateSwitchState(sw, next, hasScope);
                if (window.__cinejoyRenderUpdateBanner) {
                    window.__cinejoyRenderUpdateBanner();
                }
                postBridgeMessage({ type: "setAutoUpdateEnabled", enabled: !!next });
            });
            ctrl.appendChild(sw);

            row.appendChild(meta);
            row.appendChild(ctrl);
            list.appendChild(row);
            sec.appendChild(header);
            sec.appendChild(list);

            if (anchor.nextSibling) {
                anchor.parentNode.insertBefore(sec, anchor.nextSibling);
            } else {
                anchor.parentNode.appendChild(sec);
            }
        } catch (e) {}
    }

    window.__cinejoyRenderUpdateBanner = function() {
        try {
            var st = window.__cinejoyUpdateBannerState;
            var existing = document.getElementById("cinejoy-update-card");
            if (!st || !st.payload || !isAutoUpdateEnabled() || st.dismissedVersion === st.payload.version) {
                if (existing && existing.parentNode) {
                    existing.parentNode.removeChild(existing);
                }
                return;
            }
            var payload = st.payload;
            var isWatch = location.pathname.indexOf("/watch/") !== -1;
            var desiredLayout = isWatch ? "compact" : "full";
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
                card.style.cssText = "position:fixed;top:calc(12px + env(safe-area-inset-top, 0px));right:calc(14px + env(safe-area-inset-right, 0px));z-index:95;display:inline-flex;align-items:center;gap:6px;height:30px;padding:0 6px 0 10px;background:rgba(18,18,22,0.74);-webkit-backdrop-filter:blur(16px);backdrop-filter:blur(16px);border:1px solid rgba(255,255,255,0.14);border-radius:9999px;box-shadow:0 8px 24px rgba(0,0,0,0.45);color:rgb(255,255,255);font-family:'Inter',-apple-system,BlinkMacSystemFont,sans-serif;opacity:0.68;transition:opacity 160ms ease;box-sizing:border-box;";
                card.addEventListener("mouseenter", function() { card.style.opacity = "1"; });
                card.addEventListener("focusin", function() { card.style.opacity = "1"; });
                card.addEventListener("mouseleave", function() { card.style.opacity = "0.68"; });
                card.addEventListener("focusout", function() { card.style.opacity = "0.68"; });

                var dot = document.createElement("span");
                dot.style.cssText = "width:6px;height:6px;border-radius:9999px;background:#95ff50;flex-shrink:0;";

                var actBtn = document.createElement("button");
                actBtn.type = "button";
                actBtn.style.cssText = "border:none;background:transparent;padding:0 4px 0 0;color:rgb(255,255,255);font-size:12px;font-weight:600;cursor:pointer;white-space:nowrap;line-height:1;";
                actBtn.textContent = "v" + String(payload.version || "") + " - Update";
                actBtn.addEventListener("click", function() {
                    postBridgeMessage({ type: "openUpdateDownload" });
                });

                var closePillBtn = document.createElement("button");
                closePillBtn.type = "button";
                closePillBtn.setAttribute("aria-label", "Dismiss update");
                closePillBtn.style.cssText = "width:20px;height:20px;border:none;border-radius:9999px;background:rgba(255,255,255,0.1);color:rgba(255,255,255,0.8);font-size:13px;line-height:1;display:inline-flex;align-items:center;justify-content:center;cursor:pointer;padding:0;";
                closePillBtn.textContent = "\u{00d7}";
                closePillBtn.addEventListener("click", function() {
                    st.dismissedVersion = payload.version;
                    postBridgeMessage({ type: "dismissUpdateBanner" });
                    if (card.parentNode) {
                        card.parentNode.removeChild(card);
                    }
                });

                card.appendChild(dot);
                card.appendChild(actBtn);
                card.appendChild(closePillBtn);
                if (document.body) {
                    document.body.appendChild(card);
                }
                return;
            }

            card.style.cssText = "position:fixed;left:50%;transform:translateX(-50%);bottom:calc(74px + env(safe-area-inset-bottom, 0px));z-index:95;max-width:340px;width:calc(100vw - 32px);background:rgba(18,18,22,0.94);-webkit-backdrop-filter:blur(24px);backdrop-filter:blur(24px);border:1px solid rgba(255,255,255,0.08);border-radius:24px;box-shadow:0 24px 64px rgba(0,0,0,0.65);padding:18px 20px;color:rgb(255,255,255);font-family:'Inter',-apple-system,BlinkMacSystemFont,sans-serif;box-sizing:border-box;";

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
            primaryBtn.textContent = "Download";
            primaryBtn.addEventListener("click", function() {
                postBridgeMessage({ type: "openUpdateDownload" });
            });

            var closeBtn = document.createElement("button");
            closeBtn.type = "button";
            closeBtn.style.cssText = "height:40px;padding:0 16px;border:1px solid rgba(255,255,255,0.08);border-radius:9999px;background:rgba(255,255,255,0.06);color:rgba(255,255,255,0.72);font-size:13px;font-weight:500;cursor:pointer;";
            closeBtn.textContent = "Later";
            closeBtn.addEventListener("click", function() {
                st.dismissedVersion = payload.version;
                postBridgeMessage({ type: "dismissUpdateBanner" });
                if (card.parentNode) {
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

    function repositionModalsForKeyboard() {
        var vv = window.visualViewport;
        var active = document.activeElement;
        var keyboardOpen = !!(vv && vv.height < window.innerHeight * 0.78);
        var isTextFocus = !!(active && (active.tagName === "INPUT" || active.tagName === "TEXTAREA"));

        var menu = document.querySelector(".add-menu");
        if (menu) {
            if (isTextFocus && menu.contains(active) && keyboardOpen) {
                var r = menu.getBoundingClientRect();
                var topPx = Math.max(16, (vv.height - r.height) / 2) + (vv.offsetTop || 0);
                menu.style.setProperty("top", Math.round(topPx) + "px", "important");
                menu.style.setProperty("transform", "translateX(-50%)", "important");
            } else {
                menu.style.removeProperty("top");
                menu.style.removeProperty("transform");
            }
        }

        var loginBackdrop = document.querySelector(".login-backdrop");
        if (loginBackdrop) {
            if (isTextFocus && loginBackdrop.contains(active) && keyboardOpen) {
                var kbPad = Math.max(24, Math.round(window.innerHeight - vv.height - (vv.offsetTop || 0) + 24));
                loginBackdrop.style.setProperty("padding-bottom", kbPad + "px", "important");
            } else {
                loginBackdrop.style.removeProperty("padding-bottom");
            }
        }
    }

    function isWatchRoute() {
        return location.pathname.indexOf("/watch/") !== -1;
    }

    function isVideoActivelyPlayable(vid) {
        return !!(vid && !vid.error && (vid.videoWidth > 0 || vid.readyState >= 2));
    }

    function reportWebExternalPlayback(vid) {
        var active = !!(vid && (vid.webkitPresentationMode === "picture-in-picture" || vid.webkitCurrentPlaybackTargetIsWireless));
        if (lastReportedWebExternal === active) {
            return;
        }
        lastReportedWebExternal = active;
        postBridgeMessage({ type: "webExternalPlaybackChanged", active: active });
    }

    function reportRouteState(onWatch) {
        if (lastReportedWatch === onWatch && lastReportedUrl === location.href) {
            return;
        }
        lastReportedWatch = onWatch;
        lastReportedUrl = location.href;
        postBridgeMessage({
            type: "routeChanged",
            url: location.href,
            isWatch: !!onWatch
        });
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

    function detachVideoObserver() {
        if (boundClassMo) {
            boundClassMo.disconnect();
            boundClassMo = null;
        }
        boundVid = null;
    }

    function applyVideoHardwareAttributes(vid) {
        if (!vid) {
            return;
        }
        vid.setAttribute("playsinline", "");
        vid.setAttribute("webkit-playsinline", "");
        vid.setAttribute("x-webkit-airplay", "allow");
        vid.playsInline = true;
        applyVideoFitMode(vid);
        if (boundVid !== vid) {
            detachVideoObserver();
            boundVid = vid;
            vid.addEventListener("loadedmetadata", function() { applyVideoFitMode(vid); });
            vid.addEventListener("loadeddata", refresh);
            vid.addEventListener("error", refresh);
            vid.addEventListener("play", function() {
                refresh();
                scheduleHide();
            });
            vid.addEventListener("playing", function() {
                refresh();
                scheduleHide();
            });
            vid.addEventListener("pause", function() {
                clearTimer();
                document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
            });
            vid.addEventListener("webkitpresentationmodechanged", function() {
                reportWebExternalPlayback(vid);
            });
            vid.addEventListener("webkitcurrentplaybacktargetiswirelesschanged", function() {
                reportWebExternalPlayback(vid);
            });
            reportWebExternalPlayback(vid);
            if (typeof MutationObserver !== "undefined") {
                boundClassMo = new MutationObserver(function() {
                    applyVideoFitMode(vid);
                });
                boundClassMo.observe(vid, { attributes: true, attributeFilter: ["class", "style"] });
            }
        }
    }

    function syncBodyObserver(onWatch) {
        var needsSettingsCard = isSettingsRoute() && !document.getElementById("cinejoy-app-updates");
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
        ensureViewportMeta();
        injectSafeAreaAndHudStyles();
        if (boundVid && (!document.body || !document.body.contains(boundVid))) {
            detachVideoObserver();
            reportWebExternalPlayback(null);
        }
        if (window.__cinejoyRenderUpdateBanner) {
            window.__cinejoyRenderUpdateBanner();
        }
        syncAutoUpdateSettingsCard();
        var onWatch = isWatchRoute();
        if (onWatch) {
            document.documentElement.classList.add(WATCH_CLASS);
            reportRouteState(true);
            var vid = document.querySelector("video");
            if (vid) {
                applyVideoHardwareAttributes(vid);
                markHudChrome();
                if (isVideoActivelyPlayable(vid) && !vid.paused && !hudTimer && !document.documentElement.classList.contains(HUD_HIDDEN_CLASS)) {
                    scheduleHide();
                }
            }
        } else {
            reportRouteState(false);
            reportWebExternalPlayback(null);
            clearTimer();
            lastPostedFitMode = "";
            if (boundVid || boundClassMo) {
                detachVideoObserver();
            }
            document.documentElement.classList.remove(WATCH_CLASS);
            document.documentElement.classList.remove(HUD_HIDDEN_CLASS);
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

    document.addEventListener("focusin", function() {
        setTimeout(repositionModalsForKeyboard, 80);
    }, true);
    document.addEventListener("focusout", function() {
        setTimeout(repositionModalsForKeyboard, 120);
    }, true);

    window.addEventListener("resize", function() {
        var v = document.querySelector("video");
        if (v) {
            applyVideoFitMode(v);
        }
    });
    window.addEventListener("storage", function(ev) {
        if (!ev || !ev.key || ev.key === "cinejoy_settings") {
            var v = document.querySelector("video");
            if (v) {
                applyVideoFitMode(v, true);
            }
        }
        if (!ev || !ev.key || ev.key === "cinejoy_auto_update") {
            var sec = document.getElementById("cinejoy-app-updates");
            if (sec) {
                var sw = sec.querySelector('button[role="switch"]');
                if (sw) {
                    applyAutoUpdateSwitchState(sw, isAutoUpdateEnabled(), sec.getAttribute("data-cj-has-scope") === "1");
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
                    if (v) {
                        applyVideoFitMode(v, true);
                    }
                }
            } catch (eFit) {}
            return ret;
        };
    }

    if (window.visualViewport) {
        window.visualViewport.addEventListener("resize", repositionModalsForKeyboard);
        window.visualViewport.addEventListener("scroll", repositionModalsForKeyboard);
    }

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

    window.__cinejoyIosController = {
        initialized: true,
        refresh: refresh
    };

    try {
        var pendingResumeRaw = sessionStorage.getItem("__cj_bg_resume");
        if (pendingResumeRaw) {
            var pendingInfo = JSON.parse(pendingResumeRaw);
            if (pendingInfo && pendingInfo.path === location.pathname && !pendingInfo.cleared && window.__cinejoyResumeMedia) {
                window.__cinejoyResumeMedia();
            }
        }
    } catch (eResume) {}

    try {
        if (localStorage.getItem("cinejoy_auto_update") === "false") {
            postBridgeMessage({ type: "setAutoUpdateEnabled", enabled: false });
        }
    } catch (ePref) {}

    refresh();
})();
"""
}
