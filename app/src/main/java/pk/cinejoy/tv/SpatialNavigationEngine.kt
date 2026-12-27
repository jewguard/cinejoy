package pk.cinejoy.tv

import android.os.Looper
import android.os.SystemClock
import android.webkit.WebView
import java.security.SecureRandom

object SpatialNavigationEngine {

    private val moveKeyGate = RepeatKeyGate()
    private val seekKeyGate = RepeatKeyGate()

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

    private val coreScriptTemplate: String by lazy {
        InjectedScriptCompactor.compact(buildCoreScriptTemplate())
    }

    private val documentStartCoreScript: String by lazy {
        buildCoreScript("")
    }

    fun buildDocumentStartCoreScript(): String = documentStartCoreScript

    fun prewarmScripts() {
        buildDocumentStartCoreScript()
        PlatformWebEngine.buildEarlyTvDocumentStartScript()
        PlatformWebEngine.buildDocumentStartScript()
    }

    fun buildCoreScript(bridgeToken: String): String {
        val safeToken = if (bridgeToken.matches(Regex("^[0-9a-f]{64}$"))) bridgeToken else ""
        return coreScriptTemplate.replace("__CJ_BRIDGE_TOKEN__", safeToken)
    }

    private fun buildCoreScriptTemplate(): String {
        val coreSlot = coreSyncSlot
        val platformSlot = platformSyncSlot
        return """
(function(_tk) {
    if (window !== window.top) {
        return;
    }
    if (location.protocol !== "https:" || !/^(www\.)?cinejoy\.pk$/i.test(location.hostname)) {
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

    function postNativeAction(name, payload) {
        try {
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

    function isTrustedUserGesture(ev) {
        try {
            if (!ev || ev.isTrusted !== true) {
                return false;
            }
            if (typeof navigator !== "undefined" && navigator.userActivation && navigator.userActivation.isActive === false) {
                return false;
            }
            return true;
        } catch (eGest) {}
        return false;
    }

    var ERROR_PAGE_ACTION_RE = /^(go back|try again|retry|go home|back to home)$/i;
    var ERROR_PAGE_TEXT_RE = /(oops|could ?n[o'\u2019]?t find|page not found|something went wrong|server error|failed to load)/i;
    var WATCH_EMPTY_TEXT_RE = /(has ?n[o'\u2019]?t (?:been )?released|not released|no sources?\b|no streams?\b)/i;
    var ERROR_PAGE_MAX_TEXT = 4000;
    var ERROR_RETRY_MIN_GAP_MS = 1500;
    var lastErrorRetryAt = 0;
    function errorPageActionLabel(el) {
        var t = "";
        try {
            t = String((el && (el.textContent || (el.getAttribute && el.getAttribute("aria-label")))) || "");
        } catch (eLbl) {}
        return t.replace(/\s+/g, " ").replace(/^\s+|\s+$/g, "");
    }
    function isErrorPageAction(el) {
        return !!el && ERROR_PAGE_ACTION_RE.test(errorPageActionLabel(el));
    }
    function isEmptyWatchPage() {
        return String(location.pathname || "").indexOf("/watch/") !== -1 && !document.querySelector("video");
    }
    function isErrorPageNow() {
        var body = document.body;
        if (!body || !body.querySelectorAll) {
            return false;
        }
        var nodes = body.querySelectorAll('button, a[href], [role="button"]');
        var found = false;
        for (var i = 0; i < nodes.length && i < 300; i++) {
            var n = nodes[i];
            if (isErrorPageAction(n) && (!n.getClientRects || n.getClientRects().length > 0)) {
                found = true;
                break;
            }
        }
        if (!found) {
            return false;
        }
        var text = String(body.innerText || body.textContent || "");
        if (text.length > ERROR_PAGE_MAX_TEXT) {
            return false;
        }
        return ERROR_PAGE_TEXT_RE.test(text) || (isEmptyWatchPage() && WATCH_EMPTY_TEXT_RE.test(text));
    }
    function onErrorPageClick(ev) {
        var t = ev && ev.target;
        var el = t && t.closest ? t.closest('button, a[href], [role="button"]') : null;
        if (!isErrorPageAction(el) || !isErrorPageNow()) {
            return;
        }
        var label = errorPageActionLabel(el).toLowerCase();
        if (label === "go back") {
            var sent = postNativeAction("navigateBackFromErrorPage");
            if (!sent && window.__cinejoyNative && window.__cinejoyNative.navigateBackFromErrorPage) {
                try {
                    window.__cinejoyNative.navigateBackFromErrorPage(_tk);
                    sent = true;
                } catch (eLegacyBack) {}
            }
            if (sent) {
                ev.preventDefault();
                ev.stopImmediatePropagation();
            }
            return;
        }
        if (label === "try again" || label === "retry") {
            var now = Date.now();
            if (now - lastErrorRetryAt < ERROR_RETRY_MIN_GAP_MS) {
                ev.preventDefault();
                ev.stopImmediatePropagation();
                return;
            }
            lastErrorRetryAt = now;
        }
    }
    try {
        Object.defineProperty(window, "__cinejoyIsErrorPage", {
            value: function() {
                try {
                    return isErrorPageNow();
                } catch (eErrPage) {
                    return false;
                }
            },
            writable: false,
            enumerable: false,
            configurable: false
        });
        document.addEventListener("click", onErrorPageClick, true);
    } catch (eErrHook) {}

    var SAVE_MAX_BYTES = 4000000;
    var recentFiles = [];
    function saveFileLink(link) {
        var href = link && link.hasAttribute && link.hasAttribute("download") ? String(link.href || "") : "";
        for (var i = recentFiles.length - 1; href && i >= 0; i--) {
            if (recentFiles[i].url === href) {
                var file = recentFiles[i].file;
                var reader = new FileReader();
                reader.onload = function() {
                    postNativeAction("saveFile", {
                        name: String(link.getAttribute("download") || ""),
                        mime: String(file.type || ""),
                        data: String(reader.result || "").split(",")[1] || ""
                    });
                };
                reader.readAsDataURL(file);
                return true;
            }
        }
        return false;
    }
    try {
        if (window.__cinejoyBridge && window.URL && typeof URL.createObjectURL === "function") {
            var makeObjectUrl = URL.createObjectURL;
            URL.createObjectURL = function(source) {
                var url = makeObjectUrl.apply(URL, arguments);
                if (source instanceof Blob && source.size <= SAVE_MAX_BYTES) {
                    recentFiles.push({ url: url, file: source });
                    if (recentFiles.length > 3) {
                        recentFiles.shift();
                    }
                }
                return url;
            };
            var plainClick = HTMLElement.prototype.click;
            HTMLAnchorElement.prototype.click = function() {
                if (!saveFileLink(this)) {
                    plainClick.call(this);
                }
            };
            document.addEventListener("click", function(ev) {
                var link = ev.target && ev.target.closest ? ev.target.closest("a[download]") : null;
                if (link && saveFileLink(link)) {
                    ev.preventDefault();
                }
            }, true);
        }
    } catch (eSaveHook) {}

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
        function isSameOriginModuleScriptError(event) {
            try {
                var t = event && event.target ? event.target : null;
                if (!t || t.tagName !== "SCRIPT") {
                    return false;
                }
                var tp = String((t.type || (t.getAttribute && t.getAttribute("type")) || "")).toLowerCase().replace(/^\s+|\s+$/g, "");
                if (tp !== "module") {
                    return false;
                }
                var src = t.src || (t.getAttribute ? t.getAttribute("src") : "") || "";
                if (!src) {
                    return false;
                }
                try {
                    return new URL(src, location.href).origin === location.origin;
                } catch (eUrl) {
                    return src.indexOf("/") === 0 && src.indexOf("//") !== 0;
                }
            } catch (e) {}
            return false;
        }
        function reloadOnceGuarded(key, guardMs) {
            var proceed = false;
            try {
                var now = Date.now();
                var last = parseInt(window.sessionStorage.getItem(key) || "0", 10);
                if (last && now - last < guardMs) {
                    return;
                }
                var winStart = parseInt(window.sessionStorage.getItem(key + "_win") || "0", 10);
                var count = parseInt(window.sessionStorage.getItem(key + "_count") || "0", 10);
                if (!winStart || now - winStart > 300000) {
                    winStart = now;
                    count = 0;
                }
                if (count >= 2) {
                    return;
                }
                window.sessionStorage.setItem(key + "_win", String(winStart));
                window.sessionStorage.setItem(key + "_count", String(count + 1));
                window.sessionStorage.setItem(key, String(now));
                proceed = true;
            } catch (e) {}
            if (!proceed) {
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
            if (isSameOriginModuleScriptError(event)) {
                reloadOnceGuarded("cinejoy_module_reload_at", 15000);
                return;
            }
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
    })();

    (function() {
        var swReadyToRegister = false;
        var swContentReady = false;
        var swFlushTimer = null;
        var swPending = [];
        function isOnWatch() {
            return !!(location.pathname && location.pathname.indexOf("/watch/") !== -1);
        }
        function clearPendingSw() {
            while (swPending.length > 0) {
                var item = swPending.shift();
                try { item.resolve(undefined); } catch (e) {}
            }
        }
        if (typeof Promise !== "undefined" && typeof navigator !== "undefined" && navigator.serviceWorker && typeof navigator.serviceWorker.register === "function" && !navigator.serviceWorker.__cjRegisterWrapped) {
            var origSwRegister = navigator.serviceWorker.register;
            function flushPendingSw() {
                swFlushTimer = null;
                if (isOnWatch()) {
                    clearPendingSw();
                    return;
                }
                swReadyToRegister = true;
                while (swPending.length > 0) {
                    var item = swPending.shift();
                    try {
                        origSwRegister.apply(navigator.serviceWorker, item.args).then(item.resolve, item.reject);
                    } catch (eReg) {
                        item.reject(eReg);
                    }
                }
            }
            function scheduleSwFlush() {
                if (swReadyToRegister || swFlushTimer) {
                    return;
                }
                swFlushTimer = setTimeout(function() {
                    if (typeof window.requestIdleCallback === "function") {
                        try {
                            window.requestIdleCallback(function() { flushPendingSw(); }, { timeout: 2000 });
                            return;
                        } catch (eRic) {}
                    }
                    flushPendingSw();
                }, 6000);
            }
            window.__cinejoyNotifyContentReady = function() {
                if (!swContentReady) {
                    swContentReady = true;
                    scheduleSwFlush();
                }
            };
            try {
                window.addEventListener("load", function() {
                    if (!swContentReady) {
                        scheduleSwFlush();
                    }
                }, { once: true });
            } catch (eLoad) {}
            try {
                navigator.serviceWorker.register = function() {
                    if (isOnWatch()) {
                        return Promise.resolve(undefined);
                    }
                    if (swReadyToRegister) {
                        return origSwRegister.apply(this, arguments);
                    }
                    var args = Array.prototype.slice.call(arguments);
                    return new Promise(function(resolve, reject) {
                        swPending.push({ args: args, resolve: resolve, reject: reject });
                    });
                };
                navigator.serviceWorker.__cjRegisterWrapped = true;
            } catch (eWrap) {}
        } else if (!window.__cinejoyNotifyContentReady) {
            window.__cinejoyNotifyContentReady = function() {};
        }
    })();

    var watchHosts = [
        "https://api2.wing.st",
        "https://subs2.wing.st",
        "https://imdb2.wing.st",
        "https://recaps.wing.st",
        "https://trailers.wing.st",
        "https://api.introdb.app",
        "https://api.theintrodb.org"
    ];

    (function injectPreconnectHints() {
        try {
            var target = document.head || document.documentElement;
            if (!target || target.querySelector("link[data-cj-preconnect='1']")) {
                return;
            }
            var homeHosts = [
                { href: "https://api.themoviedb.org", cors: true },
                { href: "https://lists2.wing.st", cors: true },
                { href: "https://server2.wing.st", cors: true },
                { href: "https://image.tmdb.org", cors: false }
            ];
            for (var i = 0; i < homeHosts.length; i++) {
                var link = document.createElement("link");
                link.rel = "preconnect";
                link.href = homeHosts[i].href;
                if (homeHosts[i].cors) {
                    link.crossOrigin = "anonymous";
                }
                link.setAttribute("data-cj-preconnect", "1");
                target.appendChild(link);
            }
            if (location.pathname && location.pathname.indexOf("/watch/") !== -1) {
                for (var w = 0; w < watchHosts.length; w++) {
                    var wLink = document.createElement("link");
                    wLink.rel = "preconnect";
                    wLink.href = watchHosts[w];
                    wLink.crossOrigin = "anonymous";
                    wLink.setAttribute("data-cj-watch-preconnect", "1");
                    target.appendChild(wLink);
                }
            } else {
                for (var d = 0; d < watchHosts.length; d++) {
                    var dLink = document.createElement("link");
                    dLink.rel = "dns-prefetch";
                    dLink.href = watchHosts[d];
                    dLink.setAttribute("data-cj-dns-prefetch", "1");
                    target.appendChild(dLink);
                }
            }
        } catch (e) {}
    })();

    window.__cinejoyEnsureWatchPreconnects = function() {
        try {
            var target = document.head || document.documentElement;
            if (!target || target.querySelector("link[data-cj-watch-preconnect='1']")) {
                return;
            }
            for (var w = 0; w < watchHosts.length; w++) {
                var wLink = document.createElement("link");
                wLink.rel = "preconnect";
                wLink.href = watchHosts[w];
                wLink.crossOrigin = "anonymous";
                wLink.setAttribute("data-cj-watch-preconnect", "1");
                target.appendChild(wLink);
            }
        } catch (e) {}
    };

    (function() {
        if (window.__cinejoyPreconnectHoverBound) {
            return;
        }
        window.__cinejoyPreconnectHoverBound = true;
        function onWatchLinkIntent(ev) {
            var t = ev && ev.target;
            if (t && t.closest && t.closest('a[href*="/movie/"], a[href*="/tv/"], a[href*="/watch/"]')) {
                if (window.__cinejoyEnsureWatchPreconnects) {
                    window.__cinejoyEnsureWatchPreconnects();
                }
                try { document.removeEventListener("pointerover", onWatchLinkIntent, true); } catch (e1) {}
                try { document.removeEventListener("focusin", onWatchLinkIntent, true); } catch (e2) {}
            }
        }
        try {
            document.addEventListener("pointerover", onWatchLinkIntent, true);
            document.addEventListener("focusin", onWatchLinkIntent, true);
        } catch (e) {}
    })();

    window.__cinejoyPruneSubtitleTracks = function(video) {
        try {
            if (!video) {
                return;
            }
            var tracks = video.querySelectorAll("track");
            if (tracks.length <= 1) {
                return;
            }
            var seenKeys = {};
            function trackKey(t) {
                var src = String(t.src || (t.getAttribute && t.getAttribute("src")) || "").trim();
                if (src && src.indexOf("data:") !== 0) {
                    return "s:" + src;
                }
                var lang = String((t.getAttribute && t.getAttribute("srclang")) || "").trim().toLowerCase();
                var label = String((t.getAttribute && t.getAttribute("label")) || "").trim().toLowerCase();
                return "m:" + lang + "|" + label;
            }
            function isLoaded(t) {
                return trackKey(t).indexOf("s:blob:") === 0 || !!(t.track && (t.track.mode === "showing" || (t.track.cues && t.track.cues.length > 0)));
            }
            var i;
            for (i = 0; i < tracks.length; i++) {
                if (isLoaded(tracks[i])) {
                    seenKeys[trackKey(tracks[i])] = true;
                }
            }
            for (i = 0; i < tracks.length; i++) {
                var t = tracks[i];
                if (isLoaded(t)) {
                    continue;
                }
                var key = trackKey(t);
                if (!seenKeys[key]) {
                    seenKeys[key] = true;
                    continue;
                }
                try {
                    if (t.track) {
                        t.track.mode = "disabled";
                    }
                } catch (eTrk) {}
                if (t.parentNode) {
                    t.parentNode.removeChild(t);
                }
            }
        } catch (e) {}
    };

    (function() {
        if (typeof Node === "undefined" || !Node.prototype || Node.prototype.__cjTrackHooked) {
            return;
        }
        Node.prototype.__cjTrackHooked = true;
        function scheduleTrackPrune(video) {
            if (!video || video.__cjTrackPruneQueued) {
                return;
            }
            video.__cjTrackPruneQueued = true;
            var run = function() {
                video.__cjTrackPruneQueued = false;
                if (window.__cinejoyPruneSubtitleTracks) {
                    window.__cinejoyPruneSubtitleTracks(video);
                }
            };
            if (typeof queueMicrotask === "function") {
                queueMicrotask(run);
            } else {
                setTimeout(run, 0);
            }
        }
        var origAppendChild = Node.prototype.appendChild;
        if (typeof origAppendChild === "function") {
            Node.prototype.appendChild = function(child) {
                var ret = origAppendChild.apply(this, arguments);
                if (this && this.tagName === "VIDEO" && child && ((child.nodeType === 1 && child.tagName === "TRACK") || child.nodeType === 11)) {
                    scheduleTrackPrune(this);
                }
                return ret;
            };
        }
        var origInsertBefore = Node.prototype.insertBefore;
        if (typeof origInsertBefore === "function") {
            Node.prototype.insertBefore = function(child) {
                var ret = origInsertBefore.apply(this, arguments);
                if (this && this.tagName === "VIDEO" && child && ((child.nodeType === 1 && child.tagName === "TRACK") || child.nodeType === 11)) {
                    scheduleTrackPrune(this);
                }
                return ret;
            };
        }
    })();

    window.__cinejoyAttachVideoStallRecovery = function(vid) {
        try {
            if (!vid || vid.__cjStallBound) {
                return;
            }
            vid.__cjStallBound = true;
            var stallTimer = null;
            var gapTimer = null;
            var stallAttempts = 0;
            var MAX_STALL_ATTEMPTS = 12;
            var lastProgressTime = vid.currentTime || 0;
            function clearStallTimer() {
                if (gapTimer) {
                    clearTimeout(gapTimer);
                    gapTimer = null;
                }
                if (stallTimer) {
                    clearTimeout(stallTimer);
                    stallTimer = null;
                }
            }
            function tryNudgeGap(nowTime) {
                if (vid.seeking) {
                    return false;
                }
                if (vid.buffered && vid.buffered.length > 0) {
                    for (var bi = 0; bi < vid.buffered.length; bi++) {
                        var bStart = vid.buffered.start(bi);
                        var bEnd = vid.buffered.end(bi);
                        if (bStart > nowTime && (bStart - nowTime) <= 2.0 && bEnd > bStart + 0.1) {
                            vid.currentTime = bStart + 0.05;
                            return true;
                        }
                    }
                }
                return false;
            }
            function scheduleStallRecovery() {
                if (stallTimer || gapTimer || stallAttempts >= MAX_STALL_ATTEMPTS || vid.paused || vid.ended) {
                    return;
                }
                var checkStart = vid.currentTime || 0;
                gapTimer = setTimeout(function() {
                    gapTimer = null;
                    if (!document.body || !document.body.contains(vid) || vid.paused || vid.ended) {
                        clearStallTimer();
                        return;
                    }
                    var nowTime = vid.currentTime || 0;
                    if (Math.abs(nowTime - checkStart) > 0.25 || Math.abs(nowTime - lastProgressTime) > 0.25) {
                        lastProgressTime = nowTime;
                        stallAttempts = 0;
                        clearStallTimer();
                        return;
                    }
                    try {
                        if (tryNudgeGap(nowTime)) {
                            stallAttempts++;
                            clearStallTimer();
                            playQuietly(vid);
                        }
                    } catch (eGap) {}
                }, 1500);
                stallTimer = setTimeout(function() {
                    stallTimer = null;
                    if (gapTimer) {
                        clearTimeout(gapTimer);
                        gapTimer = null;
                    }
                    if (!document.body || !document.body.contains(vid) || vid.paused || vid.ended) {
                        return;
                    }
                    var nowTime = vid.currentTime || 0;
                    if (Math.abs(nowTime - checkStart) > 0.25 || Math.abs(nowTime - lastProgressTime) > 0.25) {
                        lastProgressTime = nowTime;
                        stallAttempts = 0;
                        return;
                    }
                    if (stallAttempts >= MAX_STALL_ATTEMPTS) {
                        return;
                    }
                    stallAttempts++;
                    try {
                        var nudged = tryNudgeGap(nowTime);
                        if (!nudged && !vid.seeking && vid.readyState >= 1 && isFinite(nowTime) && nowTime > 0) {
                            vid.currentTime = nowTime + 0.05;
                            lastProgressTime = vid.currentTime || 0;
                        }
                        playQuietly(vid);
                    } catch (eRec) {}
                }, stallAttempts < 3 ? 2500 : 10000);
            }
            vid.addEventListener("stalled", scheduleStallRecovery);
            vid.addEventListener("waiting", scheduleStallRecovery);
            vid.addEventListener("playing", function() {
                clearStallTimer();
                stallAttempts = 0;
                lastProgressTime = vid.currentTime || 0;
            });
            vid.addEventListener("timeupdate", function() {
                var t = vid.currentTime || 0;
                if (Math.abs(t - lastProgressTime) > 0.25) {
                    lastProgressTime = t;
                    stallAttempts = 0;
                    clearStallTimer();
                }
            });
            vid.addEventListener("pause", clearStallTimer);
            vid.addEventListener("ended", clearStallTimer);
            vid.addEventListener("emptied", function() {
                clearStallTimer();
                stallAttempts = 0;
            });
            var watchTimer = null;
            var frozenSince = 0;
            var loadedAt = 0;
            function hasPlayed() {
                return !!vid.played && vid.played.length > 0;
            }
            function isFrozen() {
                return !vid.paused && !vid.ended && !vid.error && vid.readyState < 3 && !!document.body && document.body.contains(vid);
            }
            function stopFreezeWatch() {
                if (watchTimer) {
                    clearInterval(watchTimer);
                    watchTimer = null;
                    setReconnectNote("");
                }
            }
            function loadingStopped(frozenMs) {
                return String(vid.currentSrc || "").indexOf("blob:") === 0
                    ? netQuietMs(frozenMs >= 120000) >= 12000
                    : Date.now() - Math.max(loadedAt, frozenSince) >= 45000;
            }
            function onFreezeTick() {
                if (!isFrozen()) {
                    stopFreezeWatch();
                    return;
                }
                if (location.pathname.indexOf("/watch/") === -1) {
                    return;
                }
                var offline = navigator.onLine === false;
                var frozenMs = Date.now() - frozenSince;
                if (offline || frozenMs >= 4000) {
                    setReconnectNote(offline ? "No connection. Reconnecting..." : "Reconnecting...");
                }
                if (!offline && hasPlayed() && frozenMs >= 20000 && loadingStopped(frozenMs)) {
                    revivePlayer(vid, isFrozen);
                }
            }
            function startFreezeWatch() {
                if (!watchTimer) {
                    frozenSince = Date.now();
                    watchTimer = setInterval(onFreezeTick, 1000);
                }
            }
            ["waiting", "stalled"].forEach(function(name) { vid.addEventListener(name, startFreezeWatch); });
            vid.addEventListener("progress", function() { loadedAt = Date.now(); });
            ["playing", "pause", "ended", "emptied", "error"].forEach(function(name) { vid.addEventListener(name, stopFreezeWatch); });
            if (vid.readyState > 0 && vid.readyState < 3 && !vid.paused) {
                startFreezeWatch();
            }
            vid.__cjStallKick = function() {
                clearStallTimer();
                stallAttempts = 0;
                lastProgressTime = vid.currentTime || 0;
                if (!vid.paused && !vid.ended && vid.readyState < 3) {
                    scheduleStallRecovery();
                }
            };
            if (!window.__cjStallOnlineBound) {
                window.__cjStallOnlineBound = true;
                window.addEventListener("online", function() {
                    try {
                        var vids = document.querySelectorAll("video");
                        for (var vi = 0; vi < vids.length; vi++) {
                            if (typeof vids[vi].__cjStallKick === "function") {
                                vids[vi].__cjStallKick();
                            }
                        }
                    } catch (eOnline) {}
                });
            }
        } catch (e) {}
    };

    var netActive = 0;
    var netQuietSince = Date.now();
    var netHoldUntil = 0;
    var plainFetch = typeof window.fetch === "function" ? window.fetch.bind(window) : null;
    var reviveBusy = false;
    function playQuietly(vid) {
        var started = vid.play();
        if (started && typeof started.catch === "function") {
            started.catch(function() {});
        }
    }
    function isLoadMethod(method) {
        return /^(GET|HEAD)$/i.test(method || "GET");
    }
    function netStart() {
        netActive++;
        netQuietSince = Date.now();
    }
    function netEnd(holdMs) {
        netActive = Math.max(0, netActive - 1);
        netQuietSince = Date.now();
        if (holdMs) {
            netHoldUntil = Math.max(netHoldUntil, netQuietSince + holdMs);
        }
    }
    function trackFetch(pending) {
        netStart();
        pending.then(function() { netEnd(45000); }, function() { netEnd(0); });
        return pending;
    }
    function netQuietMs(late) {
        var now = Date.now();
        var sinceMs = now - netQuietSince;
        return ((netActive > 0 && sinceMs < 60000) || (!late && now < netHoldUntil)) ? 0 : sinceMs;
    }
    function setReconnectNote(text) {
        try {
            var note = document.getElementById("cinejoy-reconnect");
            if (!text) {
                if (note && note.parentNode) {
                    note.parentNode.removeChild(note);
                }
                return;
            }
            var full = document.fullscreenElement || document.webkitFullscreenElement || null;
            var host = full && full.tagName !== "VIDEO" ? full : document.body;
            if (!host) {
                return;
            }
            if (!note) {
                note = document.createElement("div");
                note.id = "cinejoy-reconnect";
                note.setAttribute("role", "status");
                note.setAttribute("aria-live", "polite");
                note.style.cssText = "position:fixed;left:50%;top:14%;transform:translateX(-50%);z-index:2147483000;pointer-events:none;max-width:86vw;padding:10px 18px;border-radius:999px;background:rgba(16,17,22,0.88);color:#fff;font:600 15px/1.35 -apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;text-align:center;";
            }
            if (note.parentNode !== host) {
                host.appendChild(note);
            }
            if (note.textContent !== text) {
                note.textContent = text;
            }
        } catch (eNote) {}
    }
    function mayRevivePlayer() {
        try {
            var now = Date.now();
            var info = JSON.parse(window.sessionStorage.getItem("__cj_revive_count") || "{}");
            if (!info.start || now - info.start > 300000 || now < info.start) {
                info = { start: now, count: 0, last: 0 };
            }
            if (info.count >= 2 || (info.last && now - info.last < 60000)) {
                return false;
            }
            info.count++;
            info.last = now;
            window.sessionStorage.setItem("__cj_revive_count", JSON.stringify(info));
            return true;
        } catch (eMay) {
            return false;
        }
    }
    function shownSubtitle(vid) {
        try {
            for (var i = 0; vid.textTracks && i < vid.textTracks.length; i++) {
                if (vid.textTracks[i].mode === "showing") {
                    return { lang: vid.textTracks[i].language || "", label: vid.textTracks[i].label || "" };
                }
            }
        } catch (eSub) {}
        return null;
    }
    function revivePlayer(vid, stillStuck) {
        if (reviveBusy || !plainFetch || typeof AbortController === "undefined") {
            return;
        }
        reviveBusy = true;
        var probe = new AbortController();
        var limit = setTimeout(function() { probe.abort(); }, 6000);
        function finish() {
            clearTimeout(limit);
            setTimeout(function() { reviveBusy = false; }, 3000);
        }
        plainFetch(location.origin + "/robots.txt", { method: "HEAD", cache: "no-store", signal: probe.signal }).then(function() {
            finish();
            if (!stillStuck() || !mayRevivePlayer()) {
                return;
            }
            window.sessionStorage.setItem("__cj_player_revive", JSON.stringify({
                path: location.pathname,
                time: vid.currentTime || 0,
                at: Date.now(),
                sub: shownSubtitle(vid)
            }));
            location.reload();
        }, finish);
    }
    (function() {
        var info = null;
        try {
            info = JSON.parse(window.sessionStorage.getItem("__cj_player_revive") || "null");
            window.sessionStorage.removeItem("__cj_player_revive");
        } catch (eInfo) {}
        if (!info || info.path !== location.pathname || !(info.time > 1) || Math.abs(Date.now() - info.at) > 120000) {
            return;
        }
        var deadline = Date.now() + 30000;
        var placed = false;
        var timer = setInterval(function() {
            if (Date.now() >= deadline || location.pathname !== info.path) {
                clearInterval(timer);
                return;
            }
            var vid = document.querySelector("video");
            if (!vid || vid.readyState < 1) {
                return;
            }
            try {
                if (!placed) {
                    placed = true;
                    var target = isFinite(vid.duration) && vid.duration > 0 ? Math.min(info.time, Math.max(0, vid.duration - 10)) : info.time;
                    if (Math.abs((vid.currentTime || 0) - target) > 2) {
                        vid.currentTime = target;
                    }
                    playQuietly(vid);
                }
                var found = !info.sub || !!shownSubtitle(vid);
                for (var i = 0; !found && vid.textTracks && i < vid.textTracks.length; i++) {
                    if ((vid.textTracks[i].language || "") === info.sub.lang && (vid.textTracks[i].label || "") === info.sub.label) {
                        vid.textTracks[i].mode = "showing";
                        found = true;
                    }
                }
                if (found) {
                    clearInterval(timer);
                }
            } catch (eBack) {
                clearInterval(timer);
            }
        }, 250);
    })();

    var manifestExtRe = /\.m3u8(\?|$)/i;
    function isManifestMediaUrl(url) {
        if (!url) {
            return false;
        }
        var pq = "";
        try {
            var u = new URL(String(url), location.href);
            pq = (u.pathname || "") + (u.search || "");
        } catch (eUrl) {
            pq = String(url).replace(/^https?:\/\/[^\/]+/i, "").split("#")[0];
        }
        return manifestExtRe.test(pq);
    }
    var mediaExtRe = /\.(m3u8|ts|m4s|mp4|vtt|srt|aac|key)(\?|$)/i;
    function isMediaRetryUrl(url) {
        if (!url) {
            return false;
        }
        var lower = String(url).toLowerCase();
        if (lower.indexOf("https://subs2.wing.st/sub/") === 0) {
            return true;
        }
        var pathAndQuery = "";
        try {
            var u = new URL(String(url), location.href);
            pathAndQuery = (u.pathname || "") + (u.search || "");
        } catch (eUrl) {
            pathAndQuery = String(url).replace(/^https?:\/\/[^\/]+/i, "").split("#")[0];
        }
        if (mediaExtRe.test(pathAndQuery) || pathAndQuery.toLowerCase().indexOf("/hls/") !== -1) {
            return true;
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

    function parseRetryAfterMs(rawVal) {
        if (!rawVal) {
            return null;
        }
        var s = String(rawVal).replace(/^\s+|\s+$/g, "");
        if (!s) {
            return null;
        }
        if (/^[0-9]+$/.test(s)) {
            var sec = parseInt(s, 10);
            if (isNaN(sec) || sec < 0) {
                return null;
            }
            var ms = sec * 1000;
            return ms > 15000 ? -1 : ms;
        }
        var parsedDate = Date.parse(s);
        if (!isNaN(parsedDate)) {
            var delta = parsedDate - Date.now();
            if (delta <= 0) {
                return 0;
            }
            return delta > 15000 ? -1 : delta;
        }
        return null;
    }

    function getRetryDelayMs(status, retryAfterHeader, defaultDelay) {
        if (status !== 429) {
            return defaultDelay;
        }
        var ra = parseRetryAfterMs(retryAfterHeader);
        if (ra === -1) {
            return -1;
        }
        if (typeof ra === "number" && ra > defaultDelay) {
            return ra;
        }
        return defaultDelay;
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

    function waitWithAbort(delayMs, callerSignal) {
        return new Promise(function(resolve, reject) {
            if (callerSignal && callerSignal.aborted) {
                reject(createAbortError());
                return;
            }
            var timer = null;
            var onAbort = null;
            function cleanup() {
                if (timer) {
                    clearTimeout(timer);
                    timer = null;
                }
                if (onAbort && callerSignal) {
                    try {
                        callerSignal.removeEventListener("abort", onAbort);
                    } catch (e) {}
                    onAbort = null;
                }
            }
            if (callerSignal) {
                onAbort = function() {
                    cleanup();
                    reject(createAbortError());
                };
                try {
                    callerSignal.addEventListener("abort", onAbort);
                } catch (eAdd) {}
            }
            timer = setTimeout(function() {
                cleanup();
                resolve();
            }, Math.max(0, delayMs));
        });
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
            usedAbortSignalAny: false,
            clearTimeout: function() {},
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
            if (listenerAttached && callerSignal) {
                try {
                    callerSignal.removeEventListener("abort", onCallerAbort);
                } catch (eRm) {}
                listenerAttached = false;
            }
        };
        if (callerSignal) {
            if (typeof AbortSignal !== "undefined" && typeof AbortSignal.any === "function") {
                try {
                    composed = AbortSignal.any([callerSignal, controller.signal]);
                    handle.usedAbortSignalAny = true;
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
        handle.clearTimeout = function() {
            if (timer) {
                clearTimeout(timer);
                timer = null;
            }
        };
        handle.clear = function() {
            handle.clearTimeout();
            if (listenerAttached && callerSignal) {
                try {
                    callerSignal.removeEventListener("abort", onCallerAbort);
                } catch (e) {}
                listenerAttached = false;
            }
        };
        return handle;
    }

    function buildCallArgsWithSignal(reqInput, origInit, isReqObj, attemptSignal) {
        var callInput = reqInput;
        var callInit = origInit;
        if (attemptSignal && attemptSignal !== (origInit && origInit.signal ? origInit.signal : (reqInput && reqInput.signal ? reqInput.signal : null))) {
            if (isReqObj && typeof Request !== "undefined") {
                try {
                    var reqInit = {};
                    if (origInit) {
                        for (var rk in origInit) {
                            if (Object.prototype.hasOwnProperty.call(origInit, rk)) {
                                reqInit[rk] = origInit[rk];
                            }
                        }
                    }
                    reqInit.signal = attemptSignal;
                    callInput = new Request(reqInput, reqInit);
                    callInit = undefined;
                } catch (eRequest) {
                    callInput = reqInput;
                    callInit = origInit;
                }
            } else {
                var nextInit = {};
                if (origInit) {
                    for (var key in origInit) {
                        if (Object.prototype.hasOwnProperty.call(origInit, key)) {
                            nextInit[key] = origInit[key];
                        }
                    }
                }
                nextInit.signal = attemptSignal;
                callInput = reqInput;
                callInit = nextInit;
            }
        }
        return { input: callInput, init: callInit };
    }

    function finalizeResponseAbortForwarding(response, handle, callerSignal) {
        if (!handle.usedAbortSignalAny && callerSignal && response && response.body && !response.bodyUsed) {
            handle.clearTimeout();
            var cleaned = false;
            function done() {
                if (!cleaned) {
                    cleaned = true;
                    handle.clear();
                }
            }
            var methods = ["text", "json", "arrayBuffer", "blob"];
            for (var mi = 0; mi < methods.length; mi++) {
                (function(m) {
                    if (typeof response[m] === "function") {
                        var origFn = response[m];
                        try {
                            response[m] = function() {
                                try {
                                    var p = origFn.apply(this, arguments);
                                    if (p && typeof p.then === "function") {
                                        return p.then(function(val) {
                                            done();
                                            return val;
                                        }, function(err) {
                                            done();
                                            throw err;
                                        });
                                    }
                                    done();
                                    return p;
                                } catch (eM) {
                                    done();
                                    throw eM;
                                }
                            };
                        } catch (eWrap) {}
                    }
                })(methods[mi]);
            }
            if (typeof response.body.cancel === "function") {
                var origCancel = response.body.cancel;
                try {
                    response.body.cancel = function() {
                        done();
                        return origCancel.apply(this, arguments);
                    };
                } catch (eCancelWrap) {}
            }
            return;
        }
        handle.clear();
    }

    if (!window.__cinejoyNetInstalled) {
        window.__cinejoyNetInstalled = true;

        if (typeof window.fetch === "function") {
            var origFetch = window.fetch.bind(window);
            var routeFetch = function(input, init) {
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
                    var handle = createAttemptSignal(signal, attempt === 0 ? 10000 : 0);
                    var callArgs = buildCallArgsWithSignal(reqInput, init, isReqObj, handle.signal);
                    var fetchPromise = null;
                    try {
                        fetchPromise = origFetch(callArgs.input, callArgs.init);
                    } catch (syncErr) {
                        var syncCallerAborted = handle.callerAborted;
                        handle.settled = true;
                        handle.clear();
                        if (handle.timedOut || syncCallerAborted || (signal && signal.aborted)) {
                            return Promise.reject(createAbortError());
                        }
                        return Promise.reject(syncErr);
                    }
                    return fetchPromise.then(function(response) {
                        var callerAborted = handle.callerAborted;
                        handle.settled = true;
                        if (callerAborted || (signal && signal.aborted)) {
                            handle.clear();
                            throw createAbortError();
                        }
                        var transient = isTTFBRetryStatus(response.status);
                        var raHdr = null;
                        if (transient && response.status === 429 && response.headers && typeof response.headers.get === "function") {
                            try { raHdr = response.headers.get("retry-after"); } catch (eRa) {}
                        }
                        var delay = transient ? getRetryDelayMs(response.status, raHdr, 200) : 200;
                        if (transient && delay >= 0 && delay <= 3000 && attempt < 1) {
                            handle.clear();
                            if (response && response.body && typeof response.body.cancel === "function") {
                                try {
                                    response.body.cancel();
                                } catch (eBody) {}
                            }
                            return waitWithAbort(delay, signal).then(function() {
                                return execTTFBAttempt(attempt + 1);
                            });
                        }
                        finalizeResponseAbortForwarding(response, handle, signal);
                        return response;
                    }, function(err) {
                        var callerAborted = handle.callerAborted;
                        handle.settled = true;
                        handle.clear();
                        if (callerAborted || (signal && signal.aborted)) {
                            throw createAbortError();
                        }
                        if (attempt < 1) {
                            return waitWithAbort(200, signal).then(function() {
                                return execTTFBAttempt(attempt + 1);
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
                    var timeoutMs = authRetry ? 10000 : 15000;
                    var handle = createAttemptSignal(signal, timeoutMs);
                    var callArgs = buildCallArgsWithSignal(reqInput, init, isReqObj, handle.signal);
                    var fetchPromise = null;
                    try {
                        fetchPromise = origFetch(callArgs.input, callArgs.init);
                    } catch (syncErr) {
                        var syncCallerAborted = handle.callerAborted;
                        handle.settled = true;
                        handle.clear();
                        if (syncCallerAborted || (signal && signal.aborted)) {
                            return Promise.reject(createAbortError());
                        }
                        if (authRetry) {
                            showAuthServerNotice("Account server is temporarily unavailable. Please try again in a moment.");
                        }
                        return Promise.reject(syncErr);
                    }
                    return fetchPromise.then(function(response) {
                        var callerAborted = handle.callerAborted;
                        handle.settled = true;
                        if (callerAborted || (signal && signal.aborted)) {
                            handle.clear();
                            throw createAbortError();
                        }
                        if (authRetry && response && response.status < 500) {
                            showAuthServerNotice("");
                        }
                        var shouldRetry = mediaRetry
                            ? isTransientRetryStatus(response.status)
                            : isGatewayRetryStatus(response.status);
                        var raHdr = null;
                        if (shouldRetry && mediaRetry && response.status === 429 && response.headers && typeof response.headers.get === "function") {
                            try { raHdr = response.headers.get("retry-after"); } catch (eRa) {}
                        }
                        var baseDelay = mediaRetry ? computeBackoffDelay(attempt) : (attempt === 0 ? 300 : 700);
                        var delay = shouldRetry ? getRetryDelayMs(response.status, raHdr, baseDelay) : baseDelay;
                        if (shouldRetry && delay >= 0 && attempt < maxRetries) {
                            handle.clear();
                            if (response && response.body && typeof response.body.cancel === "function") {
                                try {
                                    response.body.cancel();
                                } catch (eBody) {}
                            }
                            return waitWithAbort(delay, signal).then(function() {
                                return execAttempt(attempt + 1);
                            });
                        }
                        if (authRetry && isGatewayRetryStatus(response.status)) {
                            showAuthServerNotice("Account server is temporarily unavailable. Please try again in a moment.");
                        }
                        finalizeResponseAbortForwarding(response, handle, signal);
                        return response;
                    }, function(err) {
                        var callerAborted = handle.callerAborted;
                        handle.settled = true;
                        handle.clear();
                        if (callerAborted || (signal && signal.aborted)) {
                            throw createAbortError();
                        }
                        if (attempt < maxRetries) {
                            var delay = mediaRetry ? computeBackoffDelay(attempt) : (attempt === 0 ? 300 : 700);
                            return waitWithAbort(delay, signal).then(function() {
                                return execAttempt(attempt + 1);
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
            window.fetch = function(input, init) {
                if (!isLoadMethod((init && init.method) || (input && input.method))) {
                    return routeFetch(input, init);
                }
                return trackFetch(routeFetch(input, init));
            };
        }

        if (typeof XMLHttpRequest !== "undefined" && XMLHttpRequest.prototype) {
            var xhrProto = XMLHttpRequest.prototype;
            var origXhrOpen = xhrProto.open;
            var origXhrSetHeader = xhrProto.setRequestHeader;
            var origXhrSend = xhrProto.send;
            var origXhrAbort = xhrProto.abort;

            function endCount(xhr) {
                if (xhr._cjCounted) {
                    xhr._cjCounted = false;
                    netEnd(0);
                }
            }

            xhrProto.open = function(method, url, asyncFlag, user, password) {
                endCount(this);
                this._cjMethod = String(method || "GET").toUpperCase();
                this._cjUrl = url ? String(url) : "";
                this._cjAsync = (asyncFlag !== false);
                this._cjHeaders = [];
                this._cjRetryCount = 0;
                this._cjAborted = false;
                this._cjRetrying = false;
                if (this._cjRetryTimer) {
                    clearTimeout(this._cjRetryTimer);
                    this._cjRetryTimer = null;
                }
                this._cjMediaActive = this._cjAsync && (this._cjMethod === "GET" || this._cjMethod === "HEAD") && isMediaRetryUrl(this._cjUrl);
                this._cjIsManifest = this._cjMediaActive && isManifestMediaUrl(this._cjUrl);
                this._cjSendStartedAt = 0;
                if (this._cjAutoTimeout) {
                    try { this.timeout = 0; } catch (eTo0) {}
                }
                this._cjAutoTimeout = false;
                this._cjAutoTimeoutMs = 0;
                if (this._cjMediaActive && !this._cjHooksBound) {
                    this._cjHooksBound = true;
                    var self = this;
                    function shouldSuppressEvent() {
                        return !!(self._cjRetrying && !self._cjAborted);
                    }
                    function stopProp(ev) {
                        if (ev && typeof ev.stopImmediatePropagation === "function") {
                            ev.stopImmediatePropagation();
                        }
                        if (ev && typeof ev.stopPropagation === "function") {
                            ev.stopPropagation();
                        }
                    }
                    function replayXhr() {
                        if (self._cjAborted) {
                            return;
                        }
                        self._cjRetrying = false;
                        try {
                            var savedRespType = self.responseType;
                            var savedCreds = self.withCredentials;
                            var savedTimeout = self.timeout;
                            origXhrOpen.apply(self, self._cjOpenArgs);
                            if (savedRespType) {
                                try { self.responseType = savedRespType; } catch (eRt) {}
                            }
                            if (savedCreds) {
                                try { self.withCredentials = savedCreds; } catch (eWc) {}
                            }
                            if (savedTimeout) {
                                try { self.timeout = savedTimeout; } catch (eTo) {}
                            }
                            if (self._cjAutoTimeoutMs) {
                                try { self.timeout = self._cjAutoTimeoutMs; self._cjAutoTimeout = true; } catch (eTo2) {}
                            }
                            if (self._cjHeaders) {
                                for (var hi = 0; hi < self._cjHeaders.length; hi++) {
                                    origXhrSetHeader.call(self, self._cjHeaders[hi][0], self._cjHeaders[hi][1]);
                                }
                            }
                            self._cjSendStartedAt = Date.now();
                            origXhrSend.call(self, self._cjBody);
                        } catch (eReplay) {
                            self._cjRetrying = false;
                            self._cjRetryCount = 1;
                            var errEv = null;
                            try {
                                errEv = typeof Event === "function" ? new Event("error") : null;
                            } catch (eEv) {}
                            if (errEv && typeof self.dispatchEvent === "function") {
                                try {
                                    self.dispatchEvent(errEv);
                                } catch (eDisp) {}
                                try {
                                    var endEv = new Event("loadend");
                                    self.dispatchEvent(endEv);
                                } catch (eDispEnd) {}
                            } else {
                                if (typeof self.onerror === "function") {
                                    try {
                                        self.onerror.call(self, eReplay);
                                    } catch (eErr) {}
                                }
                                if (typeof self.onloadend === "function") {
                                    try {
                                        self.onloadend.call(self, eReplay);
                                    } catch (eEnd) {}
                                }
                            }
                        }
                    }
                    this.addEventListener("readystatechange", function(ev) {
                        if (self._cjAutoTimeout && self.readyState >= 2) {
                            self._cjAutoTimeout = false;
                            try { self.timeout = 0; } catch (eTtfb) {}
                        }
                        if (!self._cjMediaActive || self._cjAborted) {
                            return;
                        }
                        if (self._cjRetrying) {
                            stopProp(ev);
                            return;
                        }
                        if (self.readyState === 4) {
                            var st = self.status;
                            var elapsed = self._cjSendStartedAt ? (Date.now() - self._cjSendStartedAt) : 0;
                            var canRetryZero = (st === 0) && !self._cjIsManifest && elapsed >= 500;
                            var canRetryHttp = isTransientRetryStatus(st);
                            if ((canRetryZero || canRetryHttp) && self._cjRetryCount < 1) {
                                var ra = null;
                                if (st === 429 && typeof self.getResponseHeader === "function") {
                                    try { ra = self.getResponseHeader("retry-after"); } catch (eHdr) {}
                                }
                                var delay = getRetryDelayMs(st, ra, computeBackoffDelay(self._cjRetryCount));
                                if (delay >= 0) {
                                    self._cjRetrying = true;
                                    self._cjRetryCount++;
                                    stopProp(ev);
                                    self._cjRetryTimer = setTimeout(function() {
                                        self._cjRetryTimer = null;
                                        replayXhr();
                                    }, delay);
                                }
                            }
                        }
                    });
                    var suppressEvents = ["error", "timeout", "loadend", "load"];
                    for (var si = 0; si < suppressEvents.length; si++) {
                        this.addEventListener(suppressEvents[si], function(ev) {
                            if (self._cjMediaActive && shouldSuppressEvent()) {
                                stopProp(ev);
                            }
                        });
                    }
                }
                this._cjOpenArgs = arguments;
                return origXhrOpen.apply(this, arguments);
            };

            xhrProto.setRequestHeader = function(name, value) {
                if (this._cjMediaActive && this._cjHeaders) {
                    this._cjHeaders.push([name, value]);
                }
                return origXhrSetHeader.apply(this, arguments);
            };

            xhrProto.send = function(body) {
                this._cjBody = (arguments.length > 0) ? body : null;
                this._cjSendStartedAt = Date.now();
                if (this._cjMediaActive && !this.timeout) {
                    this._cjAutoTimeoutMs = this._cjIsManifest ? 6000 : 12000;
                    try { this.timeout = this._cjAutoTimeoutMs; this._cjAutoTimeout = true; } catch (eTo) {}
                }
                if (this._cjMediaActive) {
                    var self = this;
                    var propNames = ["onreadystatechange", "onload", "onerror", "ontimeout", "onloadend"];
                    for (var pi = 0; pi < propNames.length; pi++) {
                        (function(prop) {
                            var handler = self[prop];
                            if (typeof handler === "function" && !handler.__cjWrapped) {
                                var wrapped = function() {
                                    if (self._cjRetrying && !self._cjAborted) {
                                        return;
                                    }
                                    return handler.apply(this, arguments);
                                };
                                wrapped.__cjWrapped = true;
                                self[prop] = wrapped;
                            }
                        })(propNames[pi]);
                    }
                }
                if (!this._cjCountBound) {
                    this._cjCountBound = true;
                    this.addEventListener("loadend", function() { endCount(this); });
                }
                if (isLoadMethod(this._cjMethod)) {
                    this._cjCounted = true;
                    netStart();
                }
                try {
                    return origXhrSend.apply(this, arguments);
                } catch (eSend) {
                    endCount(this);
                    throw eSend;
                }
            };

            xhrProto.abort = function() {
                this._cjAborted = true;
                this._cjRetrying = false;
                if (this._cjRetryTimer) {
                    clearTimeout(this._cjRetryTimer);
                    this._cjRetryTimer = null;
                }
                try {
                    return origXhrAbort.apply(this, arguments);
                } finally {
                    endCount(this);
                }
            };
        }
    }
    var videoFitStylesInjected = false;
    var lastPostedFitMode = "";
    var boundFitVid = null;
    var boundFitMo = null;
    var boundFitCleanup = null;
    var applyingVideoFit = false;

    function detachFitObserver() {
        if (boundFitCleanup) {
            boundFitCleanup();
            boundFitCleanup = null;
        }
        if (boundFitMo) {
            boundFitMo.disconnect();
            boundFitMo = null;
        }
        boundFitVid = null;
        try {
            var docEl = document.documentElement;
            if (docEl) {
                docEl.removeAttribute("data-cj-fit-ready");
                docEl.style.removeProperty("--cj-vid-sx");
                docEl.style.removeProperty("--cj-vid-sy");
            }
        } catch (eClr) {}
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
                ".player-root video.object-contain { object-fit: contain !important; }" +
                "html.cinejoy-tv-fit[data-cj-fit-ready=\"1\"] .player-root video { object-fit: contain !important; transform-origin: center center !important; transform: scale(var(--cj-vid-sx, 1), var(--cj-vid-sy, 1)) !important; }" +
                "html.cinejoy-tv-fit[data-cj-fit-ready=\"1\"] .player-root video.object-contain { object-fit: contain !important; transform: none !important; }";
            target.appendChild(style);
            videoFitStylesInjected = true;
        } catch (e) {}
    }

    ensureVideoFitStyles();

    function applyTvCssVarFit(vid, mode) {
        try {
            var docEl = document.documentElement;
            if (!docEl || !docEl.classList || !docEl.classList.contains("cinejoy-tv-fit")) {
                return;
            }
            var vw = vid && vid.videoWidth ? Number(vid.videoWidth) : 0;
            var vh = vid && vid.videoHeight ? Number(vid.videoHeight) : 0;
            if (!(vw > 0 && vh > 0)) {
                docEl.removeAttribute("data-cj-fit-ready");
                docEl.style.removeProperty("--cj-vid-sx");
                docEl.style.removeProperty("--cj-vid-sy");
                return;
            }
            var host = document.querySelector(".player-root") || (vid ? vid.parentElement : null) || docEl;
            var rect = host && host.getBoundingClientRect ? host.getBoundingClientRect() : null;
            var cw = (rect && rect.width > 10) ? rect.width : (window.innerWidth || docEl.clientWidth || 1280);
            var ch = (rect && rect.height > 10) ? rect.height : (window.innerHeight || docEl.clientHeight || 720);
            if (!(cw > 0 && ch > 0)) {
                return;
            }
            var va = vw / vh;
            var ca = cw / ch;
            var rw = (va > ca) ? cw : (ch * va);
            var rh = (va > ca) ? (cw / va) : ch;
            var sx = 1;
            var sy = 1;
            if (mode === "cover") {
                var s = Math.max(cw / rw, ch / rh);
                sx = s;
                sy = s;
            } else if (mode === "fill") {
                sx = cw / rw;
                sy = ch / rh;
            }
            if (!isFinite(sx) || sx <= 0) sx = 1;
            if (!isFinite(sy) || sy <= 0) sy = 1;
            sx = Math.max(0.25, Math.min(4.0, sx));
            sy = Math.max(0.25, Math.min(4.0, sy));
            docEl.style.setProperty("--cj-vid-sx", sx.toFixed(5));
            docEl.style.setProperty("--cj-vid-sy", sy.toFixed(5));
            docEl.setAttribute("data-cj-fit-ready", "1");
        } catch (eTvFit) {}
    }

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
            applyTvCssVarFit(vid, mode);
            if (boundFitMo && typeof boundFitMo.takeRecords === "function") {
                boundFitMo.takeRecords();
            }
            if (lastPostedFitMode !== mode) {
                lastPostedFitMode = mode;
                try {
                    if (!postNativeAction("setVideoFitMode", { mode: mode }) && window.__cinejoyNative && window.__cinejoyNative.setVideoFitMode) {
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
        window.__cinejoyAttachVideoStallRecovery(vid);
        window.__cinejoyPruneSubtitleTracks(vid);
        var onFitMeta = function() { window.__cinejoyApplyVideoFit(vid); };
        var onFitData = function() { window.__cinejoyApplyVideoFit(vid); };
        var onFitPlaying = function() { window.__cinejoyApplyVideoFit(vid); };
        var onFitResize = function() { window.__cinejoyApplyVideoFit(vid); };
        vid.addEventListener("loadedmetadata", onFitMeta);
        vid.addEventListener("loadeddata", onFitData);
        vid.addEventListener("playing", onFitPlaying);
        vid.addEventListener("resize", onFitResize);
        boundFitCleanup = function() {
            try { vid.removeEventListener("loadedmetadata", onFitMeta); } catch (e1) {}
            try { vid.removeEventListener("loadeddata", onFitData); } catch (e2) {}
            try { vid.removeEventListener("playing", onFitPlaying); } catch (e3) {}
            try { vid.removeEventListener("resize", onFitResize); } catch (e4) {}
        };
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
            if (!ev || !ev.key || ev.key === "cinejoy_auto_update" || ev.key === "cinejoy_update_video_popups") {
                syncAppUpdatesUI();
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
                        if (v && window.__cinejoyApplyVideoFit) {
                            window.__cinejoyApplyVideoFit(v, true);
                        }
                    }
                } catch (eFit) {}
                return ret;
            };
        }
    }

    var applyResetTimer = null;

    window.__cinejoyUpdateBannerState = window.__cinejoyUpdateBannerState || {
        payload: null,
        dismissedVersion: null,
        isBottomCenter: false,
        checkStatus: "idle",
        checkMessage: "",
        fixesOpen: false,
        applyingSince: 0,
        checkTimer: null,
        currentVersion: "",
        latestVersion: null,
        updateSource: "none",
        updateSourceLabel: "Not checked yet",
        lastCheckedAtMs: 0
    };

    window.__cinejoyResetApplyState = function() {
        try {
            if (applyResetTimer) {
                clearTimeout(applyResetTimer);
                applyResetTimer = null;
            }
            if (window.__cinejoyUpdateBannerState) {
                window.__cinejoyUpdateBannerState.applyingSince = 0;
            }
            syncApplyingButtonsLive();
        } catch (e) {}
    };

    function isAutoUpdateEnabled() {
        try {
            return localStorage.getItem("cinejoy_auto_update") !== "false";
        } catch (e) {
            return true;
        }
    }

    function isVideoPopupsEnabled() {
        try {
            return localStorage.getItem("cinejoy_update_video_popups") !== "false";
        } catch (e) {
            return true;
        }
    }

    function injectUpdateStyles() {
        if (document.querySelector("style[data-cinejoy-update-styles='true']")) {
            return;
        }
        var target = document.head || document.documentElement;
        if (!target) {
            return;
        }
        var st = document.createElement("style");
        st.setAttribute("data-cinejoy-update-styles", "true");
        st.type = "text/css";
        st.textContent =
            "#cinejoy-update-card,#cinejoy-app-updates{--cj-up-bg:rgba(16,17,22,0.92);--cj-up-border:rgba(255,255,255,0.1);--cj-up-fg:rgb(255,255,255);--cj-up-muted:rgba(255,255,255,0.68);--cj-up-dim:rgba(255,255,255,0.46);--cj-up-soft:rgba(255,255,255,0.08);--cj-up-soft-border:rgba(255,255,255,0.12);--cj-up-primary-bg:rgb(255,255,255);--cj-up-primary-fg:rgb(5,5,5);--cj-up-accent:var(--theme-brand-accent,#95ff50);font-family:'Inter',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;box-sizing:border-box;color:var(--cj-up-fg);}" +
            "html[data-theme]:not([data-theme='default']) #cinejoy-update-card,html[data-theme]:not([data-theme='default']) #cinejoy-app-updates{--cj-up-bg:color-mix(in srgb,var(--theme-global-accentA,#7a6bae) 12%,rgba(16,16,19,0.78));--cj-up-border:color-mix(in srgb,var(--theme-global-accentA,#7a6bae) 28%,rgba(255,255,255,0.12));--cj-up-primary-bg:var(--theme-global-accentA,#7a6bae);--cj-up-primary-fg:#fff;}" +
            "html[data-theme]:not([data-theme='default']) #cinejoy-update-card .cj-up-btn-primary:hover:not(:disabled),html[data-theme]:not([data-theme='default']) #cinejoy-update-card .cj-up-pill-act:hover:not(:disabled),html[data-theme]:not([data-theme='default']) #cinejoy-app-updates .cj-up-action-btn.is-primary:hover:not(:disabled){background:var(--theme-global-accentB,#9081c4);}" +
            "[data-theme='light'] #cinejoy-update-card,[data-theme='light'] #cinejoy-app-updates{--cj-up-bg:rgba(255,255,255,0.92);--cj-up-border:rgba(15,23,42,0.1);--cj-up-fg:rgb(15,23,42);--cj-up-muted:rgba(15,23,42,0.68);--cj-up-dim:rgba(15,23,42,0.48);--cj-up-soft:rgba(15,23,42,0.06);--cj-up-soft-border:rgba(15,23,42,0.12);--cj-up-primary-bg:rgb(15,23,42);--cj-up-primary-fg:rgb(255,255,255);--cj-up-accent:#3f8a1d;}" +
            "html[data-theme-glass='off'] #cinejoy-update-card,html[data-theme-glass='off'] #cinejoy-app-updates,[data-theme-glass='off'] #cinejoy-update-card,[data-theme-glass='off'] #cinejoy-app-updates{-webkit-backdrop-filter:none !important;backdrop-filter:none !important;--cj-up-bg:rgb(16,16,19);}" +
            "[data-theme='light'][data-theme-glass='off'] #cinejoy-update-card,[data-theme='light'][data-theme-glass='off'] #cinejoy-app-updates{--cj-up-bg:rgb(248,250,252);}" +
            "html[data-flat-ui='on'] #cinejoy-update-card,html[data-flat-ui='on'] #cinejoy-app-updates,[data-flat-ui='on'] #cinejoy-update-card,[data-flat-ui='on'] #cinejoy-app-updates{-webkit-backdrop-filter:none !important;backdrop-filter:none !important;box-shadow:none !important;}" +
            "html[data-glass-refract='on'] #cinejoy-update-card,html[data-glass-refract='on'] #cinejoy-app-updates,html[data-theme-id='aero'] #cinejoy-update-card,html[data-theme-id='aero'] #cinejoy-app-updates,[data-glass-refract='on'] #cinejoy-update-card,[data-glass-refract='on'] #cinejoy-app-updates,[data-theme-id='aero'] #cinejoy-update-card,[data-theme-id='aero'] #cinejoy-app-updates{-webkit-backdrop-filter:blur(26px) saturate(185%) !important;backdrop-filter:blur(26px) saturate(185%) !important;box-shadow:inset 0 1px 0 rgba(255,255,255,0.18),inset 0 -1px 0 rgba(255,255,255,0.06),0 20px 50px rgba(0,0,0,0.62);border-color:rgba(255,255,255,0.18);}" +
            "#cinejoy-update-card[data-layout='full']{position:fixed;z-index:95;max-width:348px;width:calc(100vw - 32px);background:var(--cj-up-bg);-webkit-backdrop-filter:blur(22px) saturate(160%);backdrop-filter:blur(22px) saturate(160%);border:1px solid var(--cj-up-border);border-radius:22px;box-shadow:0 24px 64px rgba(0,0,0,0.62);padding:18px 20px;}" +
            "#cinejoy-update-card[data-layout='full'][data-pos='bottom-center']{left:50%;transform:translateX(-50%);bottom:calc(74px + env(safe-area-inset-bottom,0px));}" +
            "#cinejoy-update-card[data-layout='full'][data-pos='bottom-right']{right:20px;bottom:20px;}" +
            "#cinejoy-update-card[data-layout='compact']{position:fixed;top:calc(env(safe-area-inset-top,0px) + 88px);right:calc(env(safe-area-inset-right,0px) + 24px);bottom:auto;left:auto;z-index:25;display:inline-flex;align-items:center;gap:8px;padding:6px 8px 6px 12px;background:var(--cj-up-bg);-webkit-backdrop-filter:blur(24px) saturate(160%);backdrop-filter:blur(24px) saturate(160%);border:1px solid var(--cj-up-border);border-radius:9999px;box-shadow:inset 0 1px rgba(255,255,255,0.08),0 12px 32px rgba(0,0,0,0.55);opacity:0.88;transition:opacity 160ms ease;}" +
            "#cinejoy-update-card[data-layout='compact']:hover,#cinejoy-update-card[data-layout='compact']:focus-within{opacity:1;}" +
            "#cinejoy-update-card .cj-up-dot{width:7px;height:7px;border-radius:9999px;background:var(--cj-up-accent);flex-shrink:0;}" +
            "#cinejoy-update-card .cj-up-head{display:flex;align-items:baseline;justify-content:space-between;gap:8px;margin-bottom:10px;}" +
            "#cinejoy-update-card .cj-up-title{font-size:15px;font-weight:600;letter-spacing:-0.015em;color:var(--cj-up-fg);}" +
            "#cinejoy-update-card .cj-up-ver{font-size:12px;font-weight:600;color:var(--cj-up-dim);}" +
            "#cinejoy-update-card .cj-up-notes{display:flex;flex-direction:column;gap:6px;margin-bottom:16px;max-height:132px;overflow-y:auto;}" +
            "#cinejoy-update-card .cj-up-note-row{display:flex;align-items:baseline;gap:8px;font-size:12.5px;line-height:1.4;color:var(--cj-up-muted);}" +
            "#cinejoy-update-card .cj-up-tag{flex-shrink:0;font-size:11px;font-weight:600;color:var(--cj-up-dim);min-width:52px;}" +
            "#cinejoy-update-card .cj-up-actions{display:flex;align-items:center;gap:8px;}" +
            "#cinejoy-update-card .cj-up-btn-primary{flex:1;height:40px;padding:0 16px;border:none;border-radius:9999px;background:var(--cj-up-primary-bg);color:var(--cj-up-primary-fg);font-size:13px;font-weight:600;cursor:pointer;}" +
            "#cinejoy-update-card .cj-up-btn-secondary{height:40px;padding:0 16px;border:1px solid var(--cj-up-soft-border);border-radius:9999px;background:var(--cj-up-soft);color:var(--cj-up-muted);font-size:13px;font-weight:500;cursor:pointer;}" +
            "#cinejoy-update-card .cj-up-pill-label{font-size:12px;font-weight:600;color:var(--cj-up-fg);white-space:nowrap;}" +
            "#cinejoy-update-card .cj-up-pill-act{height:24px;padding:0 10px;border:none;border-radius:9999px;background:var(--cj-up-primary-bg);color:var(--cj-up-primary-fg);font-size:11.5px;font-weight:600;cursor:pointer;white-space:nowrap;}" +
            "#cinejoy-update-card .cj-up-pill-hide{height:24px;padding:0 10px;border:1px solid var(--cj-up-soft-border);border-radius:9999px;background:var(--cj-up-soft);color:var(--cj-up-muted);font-size:11.5px;font-weight:500;cursor:pointer;white-space:nowrap;}" +
            "#cinejoy-app-updates .cj-up-list{display:flex;flex-direction:column;gap:14px;}" +
            "#cinejoy-app-updates .cj-up-row{display:flex;align-items:center;justify-content:space-between;gap:16px;}" +
            "#cinejoy-app-updates .cj-up-row-actions{display:flex;align-items:center;gap:8px;flex-shrink:0;}" +
            "#cinejoy-app-updates .cj-up-action-btn{height:34px;padding:0 14px;border-radius:9999px;border:1px solid var(--cj-up-soft-border);background:var(--cj-up-soft);color:var(--cj-up-fg);font-size:12.5px;font-weight:600;cursor:pointer;white-space:nowrap;}" +
            "#cinejoy-app-updates .cj-up-action-btn.is-primary{border:none;background:var(--cj-up-primary-bg);color:var(--cj-up-primary-fg);}" +
            "#cinejoy-app-updates .cj-up-action-btn:disabled{opacity:0.55;cursor:default;}" +
            "#cinejoy-app-updates .cj-up-status{margin-top:4px;font-size:12px;color:var(--cj-up-accent);}" +
            "#cinejoy-app-updates .cj-up-meta-val{font-size:13px;font-weight:600;color:var(--cj-up-fg);white-space:nowrap;}" +
            "#cinejoy-app-updates .cj-up-fixes-panel{margin-top:12px;padding:12px 14px;border-radius:14px;background:var(--cj-up-soft);border:1px solid var(--cj-up-soft-border);display:flex;flex-direction:column;gap:6px;}" +
            "#cinejoy-app-updates .cj-up-fixes-item{display:flex;align-items:baseline;gap:8px;font-size:12.5px;line-height:1.4;color:var(--cj-up-muted);}" +
            "#cinejoy-app-updates .cj-up-fixes-tag{flex-shrink:0;font-size:11px;font-weight:600;color:var(--cj-up-dim);min-width:52px;}" +
            "@media (max-width:640px){#cinejoy-update-card[data-layout='full']{width:calc(100vw - 24px);max-width:340px;padding:16px;}#cinejoy-update-card[data-layout='compact']{top:calc(env(safe-area-inset-top,0px) + 68px);left:50%;right:auto;transform:translateX(-50%);max-width:calc(100vw - 24px);}#cinejoy-app-updates .cj-up-row-actions{flex-wrap:wrap;justify-content:flex-start;}}";
        target.appendChild(st);
    }

    function getUpdatePayloadItems(payload) {
        var list = [];
        if (!payload) {
            return list;
        }
        var groups = [
            { key: "added", label: "Added" },
            { key: "fixed", label: "Fixed" },
            { key: "removed", label: "Removed" }
        ];
        for (var gi = 0; gi < groups.length; gi++) {
            var g = groups[gi];
            var arr = Array.isArray(payload[g.key]) ? payload[g.key] : [];
            for (var ii = 0; ii < arr.length && ii < 2; ii++) {
                list.push({ label: g.label, text: String(arr[ii]) });
            }
        }
        return list;
    }

    function syncApplyingButtonsLive() {
        var st = window.__cinejoyUpdateBannerState;
        var applying = !!(st && st.applyingSince > 0);
        var mode = (st && st.payload && st.payload.mode) ? String(st.payload.mode) : "apply";
        var btns = document.querySelectorAll('#cinejoy-update-card [data-cj-apply-btn="1"], #cinejoy-app-updates [data-cj-apply-btn="1"]');
        for (var i = 0; i < btns.length; i++) {
            var b = btns[i];
            b.disabled = applying;
            if (applying) {
                b.textContent = (mode === "download") ? "Opening..." : "Restarting...";
            } else {
                var idleLabel = b.getAttribute("data-cj-idle-label") || (mode === "download" ? "Download" : "Restart?");
                b.textContent = idleLabel;
            }
        }
    }

    function formatUpdateSourceLabel(source, sourceLabel) {
        if (sourceLabel && typeof sourceLabel === "string") {
            return sourceLabel;
        }
        if (source === "github") {
            return "GitHub";
        }
        if (source === "gitea") {
            return "Mirror (git.jewguard.dev)";
        }
        if (source === "offline") {
            return "Offline";
        }
        return "Not checked yet";
    }

    function formatLastCheckedLabel(tsMs) {
        var n = Number(tsMs || 0);
        if (!isFinite(n) || n <= 0) {
            return "Never";
        }
        try {
            return new Date(n).toLocaleString();
        } catch (eDt) {
            return "Recently";
        }
    }

    function formatBannerSourceBadge(payload, st) {
        var src = (payload && payload.source) ? String(payload.source) : (st && st.updateSource ? String(st.updateSource) : "");
        if (src === "gitea") {
            return "on Mirror (git.jewguard.dev)";
        }
        if (src === "github") {
            return "via GitHub";
        }
        return "";
    }

    function triggerApplyUpdate(ev) {
        if (!isTrustedUserGesture(ev)) {
            return;
        }
        var st = window.__cinejoyUpdateBannerState;
        if (!st || !st.payload) {
            return;
        }
        var isDownload = st.payload.mode === "download";
        if (!isDownload) {
            if (st.applyingSince > 0) {
                return;
            }
            st.applyingSince = Date.now();
            syncApplyingButtonsLive();
            if (applyResetTimer) {
                clearTimeout(applyResetTimer);
            }
            applyResetTimer = setTimeout(function() {
                applyResetTimer = null;
                if (window.__cinejoyUpdateBannerState) {
                    window.__cinejoyUpdateBannerState.applyingSince = 0;
                }
                syncApplyingButtonsLive();
            }, 6000);
        }
        try {
            if (!postNativeAction("applyUpdateNow") && window.__cinejoyNative && window.__cinejoyNative.applyUpdateNow) {
                window.__cinejoyNative.applyUpdateNow(_tk);
            }
        } catch (eAct) {}
    }

    function applyToggleSwitchState(btn, enabled, hasScope) {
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

    function syncAppUpdatesUI() {
        var sec = document.getElementById("cinejoy-app-updates");
        if (!sec) {
            return;
        }
        var hasScope = sec.getAttribute("data-cj-has-scope") === "1";
        var autoSw = sec.querySelector('[data-cj-auto-switch="1"]');
        if (autoSw) {
            applyToggleSwitchState(autoSw, isAutoUpdateEnabled(), hasScope);
        }
        var popupSw = sec.querySelector('[data-cj-video-popup-switch="1"]');
        if (popupSw) {
            applyToggleSwitchState(popupSw, isVideoPopupsEnabled(), hasScope);
        }
        var st = window.__cinejoyUpdateBannerState;
        var payload = st ? st.payload : null;
        var mode = (payload && payload.mode) ? String(payload.mode) : "apply";
        var curVerEl = sec.querySelector('[data-cj-cur-ver="1"]');
        if (curVerEl) {
            curVerEl.textContent = (st && st.currentVersion) ? ("v" + String(st.currentVersion)) : "Unknown";
        }
        var latestVerEl = sec.querySelector('[data-cj-latest-ver="1"]');
        if (latestVerEl) {
            var latestVal = (st && st.latestVersion) ? st.latestVersion : (payload && payload.version ? String(payload.version) : "");
            if (latestVal) {
                latestVerEl.textContent = "v" + latestVal;
            } else if (st && st.lastCheckedAtMs > 0) {
                latestVerEl.textContent = (st.updateSource === "offline") ? "Offline" : "Up to date";
            } else {
                latestVerEl.textContent = "Not checked yet";
            }
        }
        var sourceEl = sec.querySelector('[data-cj-source="1"]');
        if (sourceEl) {
            sourceEl.textContent = formatUpdateSourceLabel(st ? st.updateSource : "none", st ? st.updateSourceLabel : "");
        }
        var lastCheckedEl = sec.querySelector('[data-cj-last-checked="1"]');
        if (lastCheckedEl) {
            lastCheckedEl.textContent = formatLastCheckedLabel(st ? st.lastCheckedAtMs : 0);
        }
        var statusEl = sec.querySelector('[data-cj-check-status="1"]');
        if (statusEl) {
            var msg = "";
            if (st && st.checkMessage) {
                msg = st.checkMessage;
            } else if (payload && payload.version) {
                msg = "Update available: v" + String(payload.version);
            }
            statusEl.textContent = msg;
            statusEl.style.display = msg ? "block" : "none";
        }
        var checkBtn = sec.querySelector('[data-cj-check-btn="1"]');
        if (checkBtn) {
            if (st && (st.checkStatus === "checking" || st.checkStatus === "downloading")) {
                checkBtn.disabled = true;
                checkBtn.textContent = (st.checkStatus === "downloading") ? "Downloading..." : "Checking...";
                checkBtn.removeAttribute("data-cj-apply-btn");
                checkBtn.classList.remove("is-primary");
            } else if (payload && payload.version) {
                var readyLabel = (mode === "download") ? "Download" : "Restart?";
                checkBtn.setAttribute("data-cj-apply-btn", "1");
                checkBtn.setAttribute("data-cj-idle-label", readyLabel);
                checkBtn.classList.add("is-primary");
                syncApplyingButtonsLive();
            } else {
                checkBtn.disabled = false;
                checkBtn.removeAttribute("data-cj-apply-btn");
                checkBtn.classList.remove("is-primary");
                checkBtn.textContent = "Check for Updates";
            }
        }
        var fixesToggle = sec.querySelector('[data-cj-fixes-toggle="1"]');
        var fixesPanel = sec.querySelector('[data-cj-fixes-panel="1"]');
        var items = getUpdatePayloadItems(payload);
        if (fixesToggle && fixesPanel) {
            if (!payload || !payload.version) {
                fixesToggle.style.display = "none";
                fixesPanel.style.display = "none";
            } else {
                fixesToggle.style.display = "inline-flex";
                fixesToggle.style.alignItems = "center";
                fixesToggle.textContent = (st && st.fixesOpen) ? "Hide fixes" : "Show fixes";
                fixesToggle.setAttribute("aria-expanded", (st && st.fixesOpen) ? "true" : "false");
                while (fixesPanel.firstChild) {
                    fixesPanel.removeChild(fixesPanel.firstChild);
                }
                if (items.length === 0) {
                    var fb = document.createElement("div");
                    fb.className = "cj-up-fixes-item";
                    fb.textContent = "Bug fixes and performance improvements.";
                    fixesPanel.appendChild(fb);
                } else {
                    for (var fi = 0; fi < items.length; fi++) {
                        var fRow = document.createElement("div");
                        fRow.className = "cj-up-fixes-item";
                        var fTag = document.createElement("span");
                        fTag.className = "cj-up-fixes-tag";
                        fTag.textContent = items[fi].label;
                        var fTxt = document.createElement("span");
                        fTxt.textContent = items[fi].text;
                        fRow.appendChild(fTag);
                        fRow.appendChild(fTxt);
                        fixesPanel.appendChild(fRow);
                    }
                }
                fixesPanel.style.display = (st && st.fixesOpen) ? "flex" : "none";
            }
        }
    }

    window.__cinejoyUpdateCheckResult = function(res, isBottomCenter) {
        try {
            if (!res || typeof res !== "object") {
                return;
            }
            var st = window.__cinejoyUpdateBannerState;
            if (st.checkTimer) {
                clearTimeout(st.checkTimer);
                st.checkTimer = null;
            }
            if (typeof isBottomCenter === "boolean") {
                st.isBottomCenter = isBottomCenter;
            }
            var banner = res.payload || res.banner || (res.version ? res : null);
            st.checkStatus = String(res.status || "error");
            if (typeof res.currentVersion === "string") {
                st.currentVersion = res.currentVersion;
            }
            if (Object.prototype.hasOwnProperty.call(res, "latestVersion")) {
                st.latestVersion = res.latestVersion ? String(res.latestVersion) : null;
            }
            if (res.source && typeof res.source === "string") {
                st.updateSource = res.source;
                st.updateSourceLabel = formatUpdateSourceLabel(res.source, res.sourceLabel);
            }
            if (typeof res.lastCheckedAtMs === "number" && res.lastCheckedAtMs > 0) {
                st.lastCheckedAtMs = res.lastCheckedAtMs;
            }
            if (res.status === "downloading") {
                st.checkStatus = "downloading";
                st.checkMessage = String(res.message || "Downloading update...");
                st.checkTimer = setTimeout(function() {
                    st.checkTimer = null;
                    if (window.__cinejoyUpdateCheckResult) {
                        window.__cinejoyUpdateCheckResult({
                            status: "error",
                            message: "Update download timed out. Please try again."
                        });
                    }
                }, 180000);
                syncAppUpdatesUI();
                return;
            }
            if (res.status === "rate_limited" && typeof res.retryAfterSeconds === "number" && res.retryAfterSeconds > 0) {
                var waitSec = Math.ceil(res.retryAfterSeconds);
                st.checkMessage = "Please wait " + waitSec + "s before checking again.";
            } else if (res.status === "offline") {
                st.checkMessage = String(res.message || "Unable to reach GitHub or Mirror (git.jewguard.dev). Try again later.");
            } else {
                st.checkMessage = String(res.message || "");
            }
            if (res.status === "available" && banner) {
                st.dismissedVersion = null;
                st.payload = banner;
                if (window.__cinejoyRenderUpdateBanner) {
                    window.__cinejoyRenderUpdateBanner();
                }
            }
            syncAppUpdatesUI();
        } catch (e) {}
    };

    window.__cinejoySyncNativeAutoUpdate = function(enabled) {
        try {
            var next = !!enabled;
            try {
                localStorage.setItem("cinejoy_auto_update", next ? "true" : "false");
            } catch (eSet) {}
            syncAppUpdatesUI();
            if (window.__cinejoyRenderUpdateBanner) {
                window.__cinejoyRenderUpdateBanner();
            }
        } catch (e) {}
    };

    window.__cinejoySyncUpdateState = function(state) {
        try {
            if (!state || typeof state !== "object") {
                return;
            }
            if (typeof state.autoUpdateEnabled === "boolean") {
                try {
                    localStorage.setItem("cinejoy_auto_update", state.autoUpdateEnabled ? "true" : "false");
                } catch (eSet) {}
            }
            var st = window.__cinejoyUpdateBannerState;
            if (typeof state.currentVersion === "string") {
                st.currentVersion = state.currentVersion;
            }
            if (Object.prototype.hasOwnProperty.call(state, "latestVersion")) {
                st.latestVersion = state.latestVersion ? String(state.latestVersion) : null;
            }
            if (typeof state.source === "string") {
                st.updateSource = state.source;
            }
            if (typeof state.sourceLabel === "string") {
                st.updateSourceLabel = state.sourceLabel;
            } else if (typeof state.source === "string") {
                st.updateSourceLabel = formatUpdateSourceLabel(state.source, "");
            }
            if (typeof state.lastCheckedAtMs === "number") {
                st.lastCheckedAtMs = state.lastCheckedAtMs;
            }
            syncAppUpdatesUI();
            if (window.__cinejoyRenderUpdateBanner) {
                window.__cinejoyRenderUpdateBanner();
            }
        } catch (e) {}
    };

    function makeSettingsMetaRow(sc, hasScope, titleText, descText, attrName, valueText) {
        var row = document.createElement("div");
        row.className = "setting-row cj-up-row" + sc;
        var meta = document.createElement("div");
        meta.className = "setting-meta" + sc;
        var rowTitle = document.createElement("span");
        rowTitle.className = "setting-title" + sc;
        rowTitle.textContent = titleText;
        var rowDesc = document.createElement("span");
        rowDesc.className = "setting-desc" + sc;
        rowDesc.textContent = descText;
        if (!hasScope) {
            row.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:16px;";
            meta.style.cssText = "display:flex;flex-direction:column;gap:2px;";
            rowTitle.style.cssText = "font-size:14.4px;font-weight:500;color:var(--cj-up-fg);";
            rowDesc.style.cssText = "font-size:12.8px;color:var(--cj-up-muted);";
        }
        meta.appendChild(rowTitle);
        meta.appendChild(rowDesc);
        var val = document.createElement("span");
        val.className = "cj-up-meta-val";
        val.setAttribute(attrName, "1");
        val.textContent = valueText;
        row.appendChild(meta);
        row.appendChild(val);
        return row;
    }

    function makeSettingsToggleRow(sc, hasScope, titleText, descText, attrName, checked, onToggle) {
        var row = document.createElement("div");
        row.className = "setting-row cj-up-row" + sc;
        var meta = document.createElement("div");
        meta.className = "setting-meta" + sc;
        var rowTitle = document.createElement("span");
        rowTitle.className = "setting-title" + sc;
        rowTitle.textContent = titleText;
        var rowDesc = document.createElement("span");
        rowDesc.className = "setting-desc" + sc;
        rowDesc.textContent = descText;
        if (!hasScope) {
            row.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:16px;";
            meta.style.cssText = "display:flex;flex-direction:column;gap:2px;";
            rowTitle.style.cssText = "font-size:14.4px;font-weight:500;color:var(--cj-up-fg);";
            rowDesc.style.cssText = "font-size:12.8px;color:var(--cj-up-muted);";
        }
        meta.appendChild(rowTitle);
        meta.appendChild(rowDesc);
        var ctrl = document.createElement("div");
        ctrl.className = "setting-control" + sc;
        var sw = document.createElement("button");
        sw.type = "button";
        sw.setAttribute("role", "switch");
        sw.setAttribute("aria-label", titleText);
        sw.setAttribute(attrName, "1");
        sw.setAttribute("data-cj-base-class", "toggle" + sc);
        var dot = document.createElement("span");
        dot.className = "toggle-dot" + sc;
        if (!hasScope) {
            sw.style.cssText = "position:relative;display:block;width:44px;height:24px;border-radius:999px;border:1px solid rgba(255,255,255,0.1);padding:0;cursor:pointer;transition:background-color 160ms ease;";
            dot.style.cssText = "position:absolute;top:2px;left:2px;display:block;width:18px;height:18px;border-radius:999px;transition:transform 160ms ease;";
        }
        sw.appendChild(dot);
        applyToggleSwitchState(sw, checked, hasScope);
        sw.addEventListener("click", onToggle);
        ctrl.appendChild(sw);
        row.appendChild(meta);
        row.appendChild(ctrl);
        return row;
    }

    window.__cinejoySyncAutoUpdateSettings = function() {
        try {
            injectUpdateStyles();
            var existingSec = document.getElementById("cinejoy-app-updates");
            var existingTab = document.getElementById("cinejoy-settings-tab-updates");
            if (location.pathname !== "/settings" && location.pathname !== "/settings/") {
                if (existingSec && existingSec.parentNode) {
                    existingSec.parentNode.removeChild(existingSec);
                }
                if (existingTab && existingTab.parentNode) {
                    existingTab.parentNode.removeChild(existingTab);
                }
                return;
            }
            function ensureNavTab(fallbackSc) {
                var nav = document.querySelector(".settings-nav");
                if (nav && nav.getAttribute("data-cj-nav-bound") !== "1") {
                    nav.setAttribute("data-cj-nav-bound", "1");
                    nav.addEventListener("click", function(ev) {
                        var clickedTab = ev.target && ev.target.closest ? ev.target.closest(".settings-tab") : null;
                        if (!clickedTab || clickedTab.id === "cinejoy-settings-tab-updates") {
                            return;
                        }
                        clickedTab.classList.add("is-active");
                        var updatesTab = document.getElementById("cinejoy-settings-tab-updates");
                        if (updatesTab) {
                            updatesTab.classList.remove("is-active");
                        }
                    });
                }
                if (nav && !document.getElementById("cinejoy-settings-tab-updates")) {
                    var sampleTab = nav.querySelector("button.settings-tab");
                    var tm = sampleTab && sampleTab.className ? sampleTab.className.match(/\bsvelte-[a-z0-9]+\b/i) : null;
                    var tsc = tm ? (" " + tm[0]) : fallbackSc;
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
            }
            if (existingSec) {
                var exM = (existingSec.className || "").match(/\bsvelte-[a-z0-9]+\b/i);
                ensureNavTab(exM ? (" " + exM[0]) : " svelte-1i19ct2");
                syncAppUpdatesUI();
                return;
            }
            var container = document.querySelector(".space-y-6");
            var febboxSec = document.getElementById("febbox");
            var cards = container ? container.querySelectorAll("section.glass-card") : document.querySelectorAll("section.glass-card");
            var anchor = febboxSec || (cards.length > 0 ? cards[cards.length - 1] : null);
            if (!anchor || !anchor.parentNode) {
                return;
            }
            var m = (anchor.className || "").match(/\bsvelte-[a-z0-9]+\b/i);
            var hasScope = !!m;
            var sc = m ? (" " + m[0]) : " svelte-1i19ct2";
            ensureNavTab(sc);
             var sec = document.createElement("section");
            sec.id = "cinejoy-app-updates";
            sec.className = "glass-card" + sc;
            sec.setAttribute("data-cj-has-scope", hasScope ? "1" : "0");
            if (!hasScope) {
                sec.style.cssText = "background:var(--cj-up-bg);border:1px solid var(--cj-up-border);border-radius:20px;padding:24px;margin-bottom:24px;color:var(--cj-up-fg);";
            }

            var header = document.createElement("div");
            header.className = "section-header" + sc;
            var headerTextWrap = document.createElement("div");
            var titleEl = document.createElement("h2");
            titleEl.className = "section-title" + sc;
            titleEl.textContent = "App Updates";
            var subEl = document.createElement("p");
            subEl.className = "section-subtitle" + sc;
            subEl.textContent = "Control updates, popups, and release checks for this CineJoy app.";
            if (!hasScope) {
                header.style.cssText = "display:flex;align-items:center;gap:14px;margin:0 0 20px;";
                titleEl.style.cssText = "font-size:17.6px;font-weight:600;color:var(--cj-up-fg);margin:0;";
                subEl.style.cssText = "font-size:13.6px;color:var(--cj-up-muted);margin:2px 0 0;";
            }
            headerTextWrap.appendChild(titleEl);
            headerTextWrap.appendChild(subEl);
            header.appendChild(headerTextWrap);

            var list = document.createElement("div");
            list.className = "settings-list cj-up-list" + sc;

            var autoRow = makeSettingsToggleRow(
                sc,
                hasScope,
                "Auto Update",
                "Check for new CineJoy releases automatically and keep the app up to date.",
                "data-cj-auto-switch",
                isAutoUpdateEnabled(),
                function(ev) {
                    if (!isTrustedUserGesture(ev)) {
                        return;
                    }
                    var next = !isAutoUpdateEnabled();
                    try {
                        localStorage.setItem("cinejoy_auto_update", next ? "true" : "false");
                    } catch (eSet) {}
                    syncAppUpdatesUI();
                    if (window.__cinejoyRenderUpdateBanner) {
                        window.__cinejoyRenderUpdateBanner();
                    }
                    try {
                        if (!postNativeAction("setAutoUpdateEnabled", { enabled: !!next }) && window.__cinejoyNative && window.__cinejoyNative.setAutoUpdateEnabled) {
                            window.__cinejoyNative.setAutoUpdateEnabled(_tk, !!next);
                        }
                    } catch (eNat) {}
                }
            );

            var popupRow = makeSettingsToggleRow(
                sc,
                hasScope,
                "Show Popups in Video",
                "Show compact update prompt while watching video.",
                "data-cj-video-popup-switch",
                isVideoPopupsEnabled(),
                function() {
                    var next = !isVideoPopupsEnabled();
                    try {
                        localStorage.setItem("cinejoy_update_video_popups", next ? "true" : "false");
                    } catch (ePop) {}
                    syncAppUpdatesUI();
                    if (window.__cinejoyRenderUpdateBanner) {
                        window.__cinejoyRenderUpdateBanner();
                    }
                }
            );

            var checkRow = document.createElement("div");
            checkRow.className = "setting-row cj-up-row" + sc;
            if (!hasScope) {
                checkRow.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:16px;";
            }
            var checkMeta = document.createElement("div");
            checkMeta.className = "setting-meta" + sc;
            if (!hasScope) {
                checkMeta.style.cssText = "display:flex;flex-direction:column;gap:2px;";
            }
            var checkTitle = document.createElement("span");
            checkTitle.className = "setting-title" + sc;
            checkTitle.textContent = "Release Updates";
            if (!hasScope) {
                checkTitle.style.cssText = "font-size:14.4px;font-weight:500;color:var(--cj-up-fg);";
            }
            var checkDesc = document.createElement("span");
            checkDesc.className = "setting-desc" + sc;
            checkDesc.textContent = "Check releases from GitHub or the git.jewguard.dev backup mirror, or review release notes.";
            if (!hasScope) {
                checkDesc.style.cssText = "font-size:12.8px;color:var(--cj-up-muted);";
            }
            var statusEl = document.createElement("span");
            statusEl.className = "cj-up-status";
            statusEl.setAttribute("data-cj-check-status", "1");
            statusEl.style.display = "none";
            checkMeta.appendChild(checkTitle);
            checkMeta.appendChild(checkDesc);
            checkMeta.appendChild(statusEl);

            var checkActions = document.createElement("div");
            checkActions.className = "cj-up-row-actions";
            var fixesToggle = document.createElement("button");
            fixesToggle.type = "button";
            fixesToggle.className = "cj-up-action-btn";
            fixesToggle.setAttribute("data-cj-fixes-toggle", "1");
            fixesToggle.textContent = "Show fixes";
            fixesToggle.style.display = "none";
            fixesToggle.addEventListener("click", function() {
                var st = window.__cinejoyUpdateBannerState;
                st.fixesOpen = !st.fixesOpen;
                syncAppUpdatesUI();
            });

            var checkBtn = document.createElement("button");
            checkBtn.type = "button";
            checkBtn.className = "cj-up-action-btn";
            checkBtn.setAttribute("data-cj-check-btn", "1");
            checkBtn.textContent = "Check for Updates";
            checkBtn.addEventListener("click", function(ev) {
                var st = window.__cinejoyUpdateBannerState;
                if (checkBtn.getAttribute("data-cj-apply-btn") === "1" && st && st.payload) {
                    triggerApplyUpdate(ev);
                    return;
                }
                if (st && (st.checkStatus === "checking" || st.checkStatus === "downloading")) {
                    return;
                }
                st.checkStatus = "checking";
                st.checkMessage = "Checking for updates...";
                if (st.checkTimer) {
                    clearTimeout(st.checkTimer);
                }
                st.checkTimer = setTimeout(function() {
                    st.checkTimer = null;
                    if (window.__cinejoyUpdateCheckResult) {
                        window.__cinejoyUpdateCheckResult({
                            status: "error",
                            message: "Update check timed out. Please try again."
                        });
                    }
                }, 60000);
                syncAppUpdatesUI();
                try {
                    if (!postNativeAction("checkForUpdatesNow") && window.__cinejoyNative && window.__cinejoyNative.checkForUpdatesNow) {
                        window.__cinejoyNative.checkForUpdatesNow(_tk);
                    }
                } catch (eChk) {}
            });
            checkActions.appendChild(fixesToggle);
            checkActions.appendChild(checkBtn);
            checkRow.appendChild(checkMeta);
            checkRow.appendChild(checkActions);

            var fixesPanel = document.createElement("div");
            fixesPanel.className = "cj-up-fixes-panel";
            fixesPanel.setAttribute("data-cj-fixes-panel", "1");
            fixesPanel.style.display = "none";

            var curVerRow = makeSettingsMetaRow(sc, hasScope, "Current Version", "Installed app version. © 2026 CineJoy, GPL v3.", "data-cj-cur-ver", "Unknown");
            var latestVerRow = makeSettingsMetaRow(sc, hasScope, "Latest Version", "Newest detected release.", "data-cj-latest-ver", "Not checked yet");
            var sourceRow = makeSettingsMetaRow(sc, hasScope, "Update Source", "Release feed used for checks and downloads.", "data-cj-source", "Not checked yet");
            var lastCheckedRow = makeSettingsMetaRow(sc, hasScope, "Last Checked", "Most recent update check time.", "data-cj-last-checked", "Never");

            list.appendChild(autoRow);
            list.appendChild(popupRow);
            list.appendChild(curVerRow);
            list.appendChild(latestVerRow);
            list.appendChild(sourceRow);
            list.appendChild(lastCheckedRow);
            list.appendChild(checkRow);
            var channelRow = document.createElement("div");
            channelRow.className = "setting-row cj-up-row" + sc;
            if (!hasScope) {
                channelRow.style.cssText = "display:flex;align-items:center;justify-content:space-between;gap:16px;";
            }
            var channelMeta = document.createElement("div");
            channelMeta.className = "setting-meta" + sc;
            if (!hasScope) {
                channelMeta.style.cssText = "display:flex;flex-direction:column;gap:2px;";
            }
            var channelTitle = document.createElement("span");
            channelTitle.className = "setting-title" + sc;
            channelTitle.textContent = "Switch to Beta";
            if (!hasScope) {
                channelTitle.style.cssText = "font-size:14.4px;font-weight:500;color:var(--cj-up-fg);";
            }
            var channelDesc = document.createElement("span");
            channelDesc.className = "setting-desc" + sc;
            channelDesc.textContent = "Opens beta.jewguard.dev to sign in with your account and download CineJoy Beta.";
            if (!hasScope) {
                channelDesc.style.cssText = "font-size:12.8px;color:var(--cj-up-muted);";
            }
            channelMeta.appendChild(channelTitle);
            channelMeta.appendChild(channelDesc);
            var channelActions = document.createElement("div");
            channelActions.className = "cj-up-row-actions";
            var channelBtn = document.createElement("button");
            channelBtn.type = "button";
            channelBtn.className = "cj-up-action-btn";
            channelBtn.setAttribute("data-cj-switch-beta-btn", "1");
            channelBtn.textContent = "Switch to Beta";
            channelBtn.addEventListener("click", function(ev) {
                if (!isTrustedUserGesture(ev)) {
                    return;
                }
                try {
                    if (!postNativeAction("openBetaSite") && window.__cinejoyNative && window.__cinejoyNative.openBetaSite) {
                        window.__cinejoyNative.openBetaSite(_tk);
                    }
                } catch (eChannel) {}
            });
            channelActions.appendChild(channelBtn);
            channelRow.appendChild(channelMeta);
            channelRow.appendChild(channelActions);
            list.appendChild(channelRow);
            sec.appendChild(header);
            sec.appendChild(list);
            sec.appendChild(fixesPanel);

            if (anchor.nextSibling) {
                anchor.parentNode.insertBefore(sec, anchor.nextSibling);
            } else {
                anchor.parentNode.appendChild(sec);
            }
            syncAppUpdatesUI();
        } catch (e) {}
    };

    window.__cinejoyRenderUpdateBanner = function() {
        try {
            injectUpdateStyles();
            var st = window.__cinejoyUpdateBannerState;
            var existing = document.getElementById("cinejoy-update-card");
            var isWatch = location.pathname.indexOf("/watch/") !== -1;
            if (!st || !st.payload || !isAutoUpdateEnabled() || st.dismissedVersion === st.payload.version || (isWatch && !isVideoPopupsEnabled())) {
                if (existing && existing.getAttribute("data-cj-toast") !== "1" && existing.parentNode) {
                    existing.parentNode.removeChild(existing);
                }
                syncAppUpdatesUI();
                return;
            }
            var payload = st.payload;
            var isDownload = payload.mode === "download";
            var actionLabel = isDownload ? "Download" : "Restart";
            var desiredLayout = isWatch ? "compact" : "full";
            var desiredPos = isWatch ? "top-right" : (st.isBottomCenter ? "bottom-center" : "bottom-right");
            if (existing &&
                existing.getAttribute("data-version") === payload.version &&
                existing.getAttribute("data-layout") === desiredLayout &&
                existing.getAttribute("data-pos") === desiredPos
            ) {
                syncApplyingButtonsLive();
                syncAppUpdatesUI();
                return;
            }
            if (existing && existing.parentNode) {
                existing.parentNode.removeChild(existing);
            }
            var card = document.createElement("div");
            card.id = "cinejoy-update-card";
            card.setAttribute("data-version", payload.version || "");
            card.setAttribute("data-layout", desiredLayout);
            card.setAttribute("data-pos", desiredPos);
            var isTv = !!(window.__cinejoySpatialNav || (document.documentElement && document.documentElement.classList && document.documentElement.classList.contains("cinejoy-tv-fit")));
            if (!isWatch && isTv) {
                card.setAttribute("role", "dialog");
                card.setAttribute("aria-modal", "true");
            }

            if (isWatch) {
                var dot = document.createElement("span");
                dot.className = "cj-up-dot";

                var srcBadge = formatBannerSourceBadge(payload, st);
                var pillText = document.createElement("span");
                pillText.className = "cj-up-pill-label";
                pillText.textContent = srcBadge ? ("Update " + srcBadge + "?") : "Update now?";

                var actBtn = document.createElement("button");
                actBtn.type = "button";
                actBtn.className = "cj-up-pill-act";
                actBtn.setAttribute("data-cj-apply-btn", "1");
                actBtn.setAttribute("data-cj-idle-label", actionLabel);
                actBtn.textContent = actionLabel;
                actBtn.addEventListener("click", triggerApplyUpdate);

                var hideBtn = document.createElement("button");
                hideBtn.type = "button";
                hideBtn.className = "cj-up-pill-hide";
                hideBtn.setAttribute("aria-label", "Hide update popup");
                hideBtn.textContent = "Hide";
                hideBtn.addEventListener("click", function() {
                    st.dismissedVersion = payload.version;
                    try {
                        if (!postNativeAction("dismissUpdateBanner") && window.__cinejoyNative && window.__cinejoyNative.dismissUpdateBanner) {
                            window.__cinejoyNative.dismissUpdateBanner(_tk);
                        }
                    } catch (eDis) {}
                    if (card.parentNode) {
                        card.parentNode.removeChild(card);
                    }
                });

                card.appendChild(dot);
                card.appendChild(pillText);
                card.appendChild(actBtn);
                card.appendChild(hideBtn);
                if (document.body) {
                    document.body.appendChild(card);
                }
                syncApplyingButtonsLive();
                syncAppUpdatesUI();
                return;
            }

            var header = document.createElement("div");
            header.className = "cj-up-head";
            var title = document.createElement("span");
            title.className = "cj-up-title";
            title.textContent = "Update available";
            var fullSrcBadge = formatBannerSourceBadge(payload, st);
            var pill = document.createElement("span");
            pill.className = "cj-up-ver";
            pill.textContent = "v" + String(payload.version || "") + (fullSrcBadge ? (" " + fullSrcBadge) : "");
            header.appendChild(title);
            header.appendChild(pill);
            card.appendChild(header);

            var items = getUpdatePayloadItems(payload);
            var listWrap = document.createElement("div");
            listWrap.className = "cj-up-notes";
            if (items.length === 0) {
                var fallbackRow = document.createElement("div");
                fallbackRow.className = "cj-up-note-row";
                fallbackRow.textContent = "Bug fixes and performance improvements.";
                listWrap.appendChild(fallbackRow);
            } else {
                for (var ii = 0; ii < items.length; ii++) {
                    var row = document.createElement("div");
                    row.className = "cj-up-note-row";
                    var tag = document.createElement("span");
                    tag.className = "cj-up-tag";
                    tag.textContent = items[ii].label;
                    var txt = document.createElement("span");
                    txt.textContent = items[ii].text;
                    row.appendChild(tag);
                    row.appendChild(txt);
                    listWrap.appendChild(row);
                }
            }
            card.appendChild(listWrap);

            var actions = document.createElement("div");
            actions.className = "cj-up-actions";
            var primaryBtn = document.createElement("button");
            primaryBtn.type = "button";
            primaryBtn.className = "cj-up-btn-primary";
            primaryBtn.setAttribute("data-cj-apply-btn", "1");
            primaryBtn.setAttribute("data-cj-idle-label", actionLabel);
            primaryBtn.textContent = actionLabel;
            primaryBtn.addEventListener("click", triggerApplyUpdate);

            var closeBtn = document.createElement("button");
            closeBtn.type = "button";
            closeBtn.className = "cj-up-btn-secondary";
            closeBtn.textContent = "Later";
            closeBtn.addEventListener("click", function() {
                st.dismissedVersion = payload.version;
                try {
                    if (!postNativeAction("dismissUpdateBanner") && window.__cinejoyNative && window.__cinejoyNative.dismissUpdateBanner) {
                        window.__cinejoyNative.dismissUpdateBanner(_tk);
                    }
                } catch (eDis) {}
                if (!isDownload) {
                    card.setAttribute("data-cj-toast", "1");
                    card.removeAttribute("role");
                    card.removeAttribute("aria-modal");
                    card.textContent = "";
                    var note = document.createElement("div");
                    note.style.cssText = "font-size:12px;color:var(--cj-up-muted);text-align:center;padding:2px 0;";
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
            syncApplyingButtonsLive();
            syncAppUpdatesUI();
            if (isTv && window.__cinejoySpatialNav && typeof window.__cinejoySpatialNav.onUpdateCardMounted === "function") {
                window.__cinejoySpatialNav.onUpdateCardMounted();
            }
        } catch (e) {}
    };

    window.__cinejoyShowUpdateBanner = function(payload, isBottomCenter) {
        var st = window.__cinejoyUpdateBannerState;
        st.payload = payload;
        if (payload && st.checkStatus !== "checking" && st.checkStatus !== "downloading") {
            st.checkMessage = "";
        }
        window.__cinejoyUpdateBannerState.isBottomCenter = !!isBottomCenter;
        window.__cinejoyRenderUpdateBanner();
    };

    try {
        document.addEventListener("pause", function(ev) {
            if (ev && ev.target) {
                ev.target.__cjPausedAt = document.hidden ? 0 : Date.now();
            }
        }, true);
    } catch (ePauseSeen) {}

    function pausedByPerson(v) {
        return !!v.paused && !v.__cjAppPaused && !!v.currentTime && v.__cjPausedAt !== 0 && !(Date.now() - v.__cjPausedAt < 3000);
    }

    window.__cinejoyReleaseMedia = function(hardClear) {
        try {
            var videos = document.querySelectorAll("video");
            var hadVideo = videos.length > 0;
            var savedTime = 0;
            var wasPlaying = false;
            for (var i = 0; i < videos.length; i++) {
                var v = videos[i];
                if (hardClear && !savedTime && v.currentTime && !isNaN(v.currentTime) && v.currentTime > 1) {
                    savedTime = v.currentTime;
                }
                if (!v.paused) {
                    v.__cjAppPaused = true;
                    try { v.addEventListener("play", function() { this.__cjAppPaused = false; }, { once: true }); } catch (eOnce) {}
                }
                if (!pausedByPerson(v)) {
                    wasPlaying = true;
                }
                try { v.pause(); } catch (e1) {}
                if (hardClear) {
                    try { v.removeAttribute("src"); } catch (e2) {}
                    try { v.srcObject = null; } catch (e3) {}
                    try { v.load(); } catch (e4) {}
                }
            }
            if (hardClear) {
                detachFitObserver();
                lastPostedFitMode = "";
            }
            if (hardClear && hadVideo && location.pathname.indexOf("/watch/") !== -1) {
                var earlier = null;
                try { earlier = JSON.parse(sessionStorage.getItem("__cj_bg_resume") || "null"); } catch (eOld) {}
                if (!savedTime && earlier && earlier.path === location.pathname && earlier.time > 1) {
                    savedTime = earlier.time;
                    wasPlaying = !earlier.paused;
                }
                sessionStorage.setItem("__cj_bg_resume", JSON.stringify({
                    path: location.pathname,
                    time: savedTime,
                    paused: !wasPlaying,
                    cleared: true
                }));
            }
        } catch (e) {}
    };

    window.__cinejoyClampResumeTime = function(savedSeconds, durationSeconds) {
        var t = Number(savedSeconds);
        if (!isFinite(t) || t <= 1) {
            return 0;
        }
        var d = Number(durationSeconds);
        if (isFinite(d) && d > 0) {
            var latest = Math.max(0, d - 10);
            if (t > latest) {
                return latest;
            }
        }
        return t;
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
                var restoreDeadline = Date.now() + 20000;
                var restoreTimer = setInterval(function() {
                    var vid = document.querySelector("video");
                    if (vid && vid.readyState >= 1) {
                        clearInterval(restoreTimer);
                        sessionStorage.removeItem("__cj_bg_resume");
                        var target = window.__cinejoyClampResumeTime(info.time, vid.duration);
                        try {
                            if (target > 1 && Math.abs((vid.currentTime || 0) - target) > 2) {
                                vid.currentTime = target;
                            }
                            if (info.paused) {
                                vid.pause();
                                return;
                            }
                            var pp = vid.play();
                            if (pp && typeof pp.catch === "function") {
                                pp.catch(function() {});
                            }
                        } catch (eSeek) {}
                    } else if (Date.now() >= restoreDeadline) {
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
    } catch (e) {}
})("__CJ_BRIDGE_TOKEN__");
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
        return "(function(_tk){if(window!==window.top){return;}if(location.protocol!==\"https:\"||!/^(www\\.)?cinejoy\\.pk$/i.test(location.hostname)){return;}if(Object.prototype.hasOwnProperty.call(window,\"$coreSlot\")&&typeof window[\"$coreSlot\"]===\"function\"){window[\"$coreSlot\"](_tk);}if(Object.prototype.hasOwnProperty.call(window,\"$platformSlot\")&&typeof window[\"$platformSlot\"]===\"function\"){window[\"$platformSlot\"](_tk,false);}})(\"$safeToken\");"
    }

    fun syncBridgeTokens(webView: WebView, bridgeToken: String?) {
        val token = bridgeToken ?: return
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, buildCoreTokenSyncScript(token))
        }
    }

    fun buildPlatformRefreshProbeScript(): String {
        val slot = platformSyncSlot
        return "(function(){var s=\"$slot\";if(Object.prototype.hasOwnProperty.call(window,s)&&typeof window[s]===\"function\"){window[s](\"\",true);return true;}return false;})()"
    }

    fun injectPlatformScript(webView: WebView, onInjected: (() -> Unit)? = null) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, buildPlatformRefreshProbeScript()) { raw ->
                if (raw?.trim() == "true") {
                    onInjected?.invoke()
                } else {
                    safeEvaluateJs(webView, PlatformWebEngine.buildDocumentStartScript()) {
                        onInjected?.invoke()
                    }
                }
            }
        }
    }

    fun injectIntoWebView(
        webView: WebView,
        bridgeToken: String?,
        onInjected: (() -> Unit)? = null
    ) {
        val token = bridgeToken ?: return
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, "Object.prototype.hasOwnProperty.call(window,\"$coreSyncSlot\")") { raw ->
                val installed = raw?.trim() == "true"
                if (!installed) {
                    safeEvaluateJs(webView, buildCoreScript(token))
                } else {
                    safeEvaluateJs(webView, buildCoreTokenSyncScript(token))
                }
                safeEvaluateJs(webView, PlatformWebEngine.buildScript(token)) {
                    onInjected?.invoke()
                }
            }
        }
    }

    fun syncNativeAutoUpdateState(webView: WebView, enabled: Boolean) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(
                webView,
                "if (window.__cinejoySyncNativeAutoUpdate) { window.__cinejoySyncNativeAutoUpdate($enabled); }"
            )
        }
    }

    fun syncUpdateState(webView: WebView, stateJson: String) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(
                webView,
                "if (window.__cinejoySyncUpdateState) { window.__cinejoySyncUpdateState($stateJson); }"
            )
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

    fun deliverUpdateCheckResult(webView: WebView, resultJson: String) {
        runOnUiImmediate(webView) {
            val bottomCenter = !PlatformWebEngine.IS_TV_ENGINE
            safeEvaluateJs(
                webView,
                "if (window.__cinejoyUpdateCheckResult) { window.__cinejoyUpdateCheckResult($resultJson, $bottomCenter); }"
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

    fun releaseMediaForBackground(
        webView: WebView,
        hardClear: Boolean = false,
        onDone: (() -> Unit)? = null
    ) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(
                webView,
                "if (window.__cinejoyReleaseMedia) { window.__cinejoyReleaseMedia($hardClear); }"
            ) {
                onDone?.invoke()
            }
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

    fun setPictureInPicture(webView: WebView, active: Boolean) {
        val script = PlatformWebEngine.pictureInPictureScript(active)
        if (script.isEmpty()) {
            return
        }
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, script)
        }
    }

    const val BACK_RESPONSE_TIMEOUT_MS = 1200L

    fun buildBackKeyScript(): String {
        return "(function(){try{if(typeof window.__cinejoyIsErrorPage===\"function\"&&window.__cinejoyIsErrorPage()){" +
            "var a=document.activeElement;if(!a||!/^(INPUT|TEXTAREA)$/.test(a.tagName)){return \"error-page\";}}}catch(e){}" +
            "return " + PlatformWebEngine.dismissOverlayExpression() + ";})()"
    }

    fun backResultAction(raw: String?): String {
        return when (raw?.trim()?.trim('"')) {
            "error-page" -> "error-page"
            "blur-ime" -> "blur-ime"
            "dismissed" -> "dismissed"
            else -> "navigate"
        }
    }

    fun handleBackKey(
        webView: WebView,
        onBlurIme: () -> Unit,
        onErrorPage: () -> Unit,
        onNotDismissed: () -> Unit
    ) {
        runOnUiImmediate(webView) {
            var settled = false
            val fallback = Runnable {
                if (!settled) {
                    settled = true
                    onNotDismissed()
                }
            }
            webView.postDelayed(fallback, BACK_RESPONSE_TIMEOUT_MS)
            safeEvaluateJs(webView, buildBackKeyScript()) { raw ->
                if (settled) {
                    return@safeEvaluateJs
                }
                settled = true
                webView.removeCallbacks(fallback)
                when (backResultAction(raw)) {
                    "error-page" -> onErrorPage()
                    "blur-ime" -> onBlurIme()
                    "dismissed" -> Unit
                    else -> onNotDismissed()
                }
            }
        }
    }

    fun backStepsPastCurrent(urls: List<String?>, currentIndex: Int): Int {
        if (currentIndex <= 0 || currentIndex >= urls.size) {
            return 0
        }
        val current = urls[currentIndex]
        for (i in currentIndex - 1 downTo 0) {
            val candidate = urls[i]
            if (!candidate.isNullOrBlank() && candidate != current) {
                return i - currentIndex
            }
        }
        return 0
    }

    fun backStepsPastCurrent(webView: WebView): Int {
        val list = try {
            webView.copyBackForwardList()
        } catch (_: Throwable) {
            return 0
        }
        val urls = (0 until list.size).map { list.getItemAtIndex(it)?.url }
        return backStepsPastCurrent(urls, list.currentIndex)
    }

    fun canGoBack(webView: WebView): Boolean {
        return webView.canGoBack() || backStepsPastCurrent(webView) < 0
    }

    fun goBack(webView: WebView, chosenSteps: Int = 0) {
        val steps = if (chosenSteps < 0) chosenSteps else backStepsPastCurrent(webView)
        val webViewMayGoBack = webView.canGoBack()
        when {
            steps < 0 && (PlatformWebEngine.IS_TV_ENGINE || !webViewMayGoBack) -> safeEvaluateJs(webView, "history.go($steps)")
            chosenSteps < 0 -> webView.goBackOrForward(chosenSteps)
            webViewMayGoBack -> webView.goBack()
        }
    }

    fun navigateBackCleanly(webView: WebView) {
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, PlatformWebEngine.navigateBackCleanlyScript()) {
                webView.postDelayed({
                    if (webView.isAttachedToWindow) {
                        goBack(webView)
                    }
                }, 90L)
            }
        }
    }

    fun moveFocus(webView: WebView, direction: String, isRepeat: Boolean = false) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            if (!moveKeyGate.tryAcquire(isRepeat, SystemClock.uptimeMillis())) {
                return@runOnUiImmediate
            }
            PlatformWebEngine.moveFocus(webView, direction, isRepeat, ::safeEvaluateJs) {
                moveKeyGate.release()
            }
        }
    }

    fun playVideo(webView: WebView) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            PlatformWebEngine.playVideo(webView, ::safeEvaluateJs)
        }
    }

    fun pauseVideo(webView: WebView) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            PlatformWebEngine.pauseVideo(webView, ::safeEvaluateJs)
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

    fun seekVideo(webView: WebView, deltaSeconds: Int, isRepeat: Boolean = false) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            if (!seekKeyGate.tryAcquire(isRepeat, SystemClock.uptimeMillis())) {
                return@runOnUiImmediate
            }
            PlatformWebEngine.seekVideo(webView, deltaSeconds, isRepeat, ::safeEvaluateJs) {
                seekKeyGate.release()
            }
        }
    }

    fun reconcileInputFocus(webView: WebView) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, PlatformWebEngine.reconcileInputFocusScript())
        }
    }

    fun blurFocusedInput(webView: WebView) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, PlatformWebEngine.blurFocusedInputScript())
        }
    }

    fun exitInputDown(webView: WebView) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            safeEvaluateJs(webView, PlatformWebEngine.exitInputDownScript())
        }
    }

    fun jumpToQuickNav(webView: WebView, mode: String, onShowIme: () -> Unit = {}) {
        if (!PlatformWebEngine.IS_TV_ENGINE) {
            return
        }
        runOnUiImmediate(webView) {
            PlatformWebEngine.jumpToQuickNav(webView, mode, ::safeEvaluateJs, onShowIme)
        }
    }
}
