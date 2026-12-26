"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const CORE = "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt";
const FIRE_TV = "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt";
const PHONE = "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt";
const IPHONE = "ios/CineJoy/CineJoyWebScripts.swift";
const WINDOWS = "windows/src/web_scripts.hpp";
const MAIN = "app/src/main/java/pk/cinejoy/tv/MainActivity.kt";
const HIDDEN = "cinejoy-hud-hidden";

const NO_SOURCE = "Oops! We couldn\u2019t find this Code: No source for this title A release may be out soon. Go Back Try Again";
const NOT_OUT = "This Hasn't Released Yet Releases on December 15, 2027 Go Back";

function read(rel) {
    return fs.readFileSync(path.join(repoRoot, rel), "utf8").replace(/\)CJJS\d+",\s*LR"CJJS\d+\(/g, "");
}

function block(src, signature, optional) {
    const start = src.indexOf(signature);
    if (start < 0 && optional) return "";
    assert.ok(start >= 0, signature + " missing");
    let depth = 0;
    for (let i = src.indexOf("{", start); i < src.length; i++) {
        if (src[i] === "{") depth++;
        if (src[i] === "}" && --depth === 0) return src.slice(start, i + 1);
    }
    assert.fail(signature + " has no end");
}

function classes(...names) {
    const set = new Set(names);
    return { add: (c) => set.add(c), remove: (c) => set.delete(c), contains: (c) => set.has(c) };
}

function siteErrorCheck(options) {
    const src = read(CORE);
    const start = src.indexOf("var ERROR_PAGE_ACTION_RE = ");
    const code = src.slice(start, src.indexOf("try {\n        Object.defineProperty(window, \"__cinejoyIsErrorPage\", {", start));
    const buttons = options.buttons.map((label) => ({
        textContent: label,
        getAttribute: () => null,
        getClientRects: () => [{}]
    }));
    const ctx = {
        location: { pathname: options.path },
        document: {
            body: { innerText: options.text, querySelectorAll: () => buttons },
            querySelector: () => options.video || null
        },
        window: {},
        Date,
        postNativeAction: () => true
    };
    vm.createContext(ctx);
    vm.runInContext(code, ctx);
    return ctx.isErrorPageNow();
}

test("the site's no source and not out yet screens count as screens to back out of", () => {
    const path = "/watch/movie/1";
    assert.equal(siteErrorCheck({ path, text: NO_SOURCE, buttons: ["Go Back", "Try Again"] }), true);
    assert.equal(siteErrorCheck({ path, text: "Couldn\u2019t find this", buttons: ["Go Back"] }), true, "curly apostrophe");
    for (const text of [NOT_OUT, NOT_OUT.replace("'", "\u2019"), "No sources found Go Back", "No streams available Go Back"]) {
        assert.equal(siteErrorCheck({ path, text, buttons: ["Go Back"] }), true, text);
    }
});

test("a movie page or a running player that mentions a release is not an error screen", () => {
    const buttons = ["Go Back"];
    assert.equal(siteErrorCheck({ path: "/movie/1", text: NOT_OUT, buttons }), false);
    assert.equal(siteErrorCheck({ path: "/watch/movie/1", text: NOT_OUT, buttons, video: {} }), false);
    assert.equal(siteErrorCheck({ path: "/watch/movie/1", text: "Finding a source", buttons }), false);
});

function remote(options) {
    const o = Object.assign({ watch: true, video: null, controls: false, error: true, now: 100000 }, options);
    const src = read(FIRE_TV);
    const calls = [];
    const button = (name) => ({
        name,
        tagName: "BUTTON",
        innerText: name,
        textContent: name,
        getAttribute: () => null,
        click: () => calls.push("press " + name),
        dispatchEvent: () => true,
        focus() {},
        getBoundingClientRect: () => ({ left: 0, top: 0, width: 120, height: 44, right: 120, bottom: 44 })
    });
    const back = button("Go Back");
    const again = button("Try Again");
    const state = {
        currentElement: back,
        spatialMap: o.onlyBack ? [{ el: back }] : [{ el: back }, { el: again }],
        hudHidden: !!o.hudHidden,
        choiceReadyAt: o.readyAt || 0,
        waitingSince: o.waitingSince === undefined ? o.now : o.waitingSince
    };
    const ctx = {
        state,
        Math, Date: { now: () => o.now },
        window: { innerWidth: 1280, innerHeight: 720, __cinejoyIsErrorPage: () => o.error },
        document: {
            body: { contains: () => true },
            documentElement: { clientWidth: 1280, clientHeight: 720 },
            activeElement: null,
            elementFromPoint: () => state.currentElement
        },
        location: { pathname: o.watch ? "/watch/movie/1" : "/movie/1" },
        setTimeout: () => 0,
        reconcileInputFocus() {},
        findActiveOverlay: () => o.overlay || null,
        activeEndChoiceAnchor: () => null,
        isWatchRoute: () => o.watch,
        findActiveVideo: () => o.video,
        isVideoActivelyPlayable: (v) => !!v && !v.error,
        findNativeSeekControl: () => (o.controls ? {} : null),
        findNativePlayPauseButton: () => (o.controls ? {} : null),
        isHudVisible: () => o.controls && !state.hudHidden,
        showPlayerControls: () => calls.push("show controls"),
        focusHudAfterWake: () => calls.push("wake"),
        dispatchNativeDirectionalSeek: () => calls.push("seek"),
        clickNativePlayPause: () => calls.push("play or pause"),
        isSeekControlElement: () => false,
        isTextInputControl: () => false,
        isTurnstileElement: () => false,
        isOrderGrip: () => false,
        clickWatchingForFiles: (el) => { el.click(); return false; },
        isCoveredByOverlay: () => false,
        isInOverlayScope: () => !!o.overlay,
        markOverlayTransition() {},
        ensureFocus: () => true,
        scanElements: () => state.spatialMap,
        findEntryForElement: (el) => state.spatialMap.find((e) => e.el === el),
        pickInitialEntry: () => state.spatialMap[0],
        measureCurr: (el) => ({ el }),
        pickBestHorizontalCandidate: (curr, direction) => (direction === "right" ? { el: again } : { el: back }),
        applyFocus: (el) => { state.currentElement = el; }
    };
    vm.createContext(ctx);
    vm.runInContext("var CHOICE_SETTLE_MS = 1200; var PLAYER_WAIT_MS = 30000;", ctx);
    for (const name of ["isPlayerMissing()", "isWayOut(item)", "isPlayerOnItsWay(overlay)", "isPopUp(overlay)", "holdChoices()"]) {
        vm.runInContext(block(src, "function " + name, true), ctx);
    }
    for (const name of ["move(direction, isRepeat)", "activateOrTap(isEnterKey)"]) {
        vm.runInContext(block(src, "function " + name), ctx);
    }
    return { ctx, state, calls, back, again, wait: (ms) => { o.now += ms; } };
}

test("Fire TV: arrows and OK work on the no source screen", () => {
    for (const hudHidden of [false, true]) {
        const r = remote({ hudHidden });
        r.ctx.move("right", false);
        assert.equal(r.state.currentElement, r.again, "right goes to Try Again");
        r.ctx.move("left", false);
        assert.equal(r.state.currentElement, r.back, "left goes back to Go Back");
        r.ctx.activateOrTap(false);
        assert.deepEqual(r.calls, ["press Go Back"], "one press is enough and nothing waits for a player");
    }
});

test("Fire TV: a dead video under the error screen does not block the remote either", () => {
    const r = remote({ video: { error: {} } });
    r.ctx.move("right", false);
    r.ctx.activateOrTap(false);
    assert.deepEqual(r.calls, ["press Try Again"]);
});

test("Fire TV: a second quick OK never presses Go Back by accident", () => {
    const r = remote({ readyAt: 101200 });
    r.ctx.activateOrTap(false);
    assert.deepEqual(r.calls, [], "the press that opened the player is still being repeated");
    r.wait(1300);
    r.ctx.activateOrTap(false);
    assert.deepEqual(r.calls, ["press Go Back"]);
    r.wait(200);
    r.ctx.activateOrTap(false);
    assert.deepEqual(r.calls, ["press Go Back"], "a double press counts once");
    assert.ok(block(read(FIRE_TV), "function handleSpaNavigationChange(").includes("holdChoices();"));
});

test("Fire TV: OK while a movie is still loading does not press Go Back", () => {
    const r = remote({ error: false, onlyBack: true });
    r.wait(1500);
    r.ctx.activateOrTap(false);
    r.wait(3000);
    r.ctx.activateOrTap(false);
    assert.deepEqual(r.calls, []);
    r.wait(26000);
    r.ctx.activateOrTap(false);
    assert.deepEqual(r.calls, ["press Go Back"], "a page that stays empty never locks the remote");
    const cover = remote({ error: false, onlyBack: true, overlay: { matches: () => false } });
    cover.wait(1500);
    cover.ctx.activateOrTap(false);
    assert.deepEqual(cover.calls, [], "the loading page covers the whole screen");
    const popUp = remote({ error: false, onlyBack: true, overlay: { matches: (sel) => sel.includes('[role="dialog"]') } });
    popUp.ctx.activateOrTap(false);
    assert.deepEqual(popUp.calls, ["press Go Back"], "a pop-up answers at once");
    const chosen = remote({ error: false, onlyBack: true });
    chosen.ctx.move("left", false);
    chosen.ctx.activateOrTap(false);
    assert.deepEqual(chosen.calls, ["press Go Back"], "an arrow first means it was meant");
    const message = remote({ error: false, overlay: { matches: () => false } });
    message.state.currentElement = message.again;
    message.ctx.activateOrTap(false);
    assert.deepEqual(message.calls, ["press Try Again"], "a message nobody knows still answers at once when it has more than a way out");
    const src = read(FIRE_TV);
    assert.match(block(src, "function notePageOpened(cameBack)"), /state\.waitingSince = state\.pageOpenedAt;/);
    assert.match(block(src, "function syncWatchPageState()"), /detachBoundVideo\(\);\s*state\.waitingSince = Date\.now\(\);/, "a change of player counts as loading too");
});

test("Android and Fire TV: only the home page that was asked for makes the app forget the way back", () => {
    assert.match(read(MAIN), /if \(forgetHistoryAtHome && isHomeUrl\(url\)\) \{\s*forgetHistoryAtHome = false\s*if \(isHomeUrl\(webView\.url\)\) \{\s*webView\.clearHistory\(\)/);
});

test("Windows: holding Enter on the error screen counts once", () => {
    const key = block(read("windows/src/main.cpp"), "bool handleErrorOverlayKey(MSG& msg)");
    assert.match(key, /msg\.lParam & \(1LL << 30\)[\s\S]*if \(!stillHeld\) \{\s*SendMessageW\(msg\.hwnd, BM_CLICK/);
});

test("Fire TV: a real player keeps its own remote handling", () => {
    const playing = remote({ video: {}, error: false, controls: true, hudHidden: true });
    playing.ctx.move("right", false);
    assert.deepEqual(playing.calls, ["show controls", "seek", "wake"]);
    const loading = remote({ video: { error: {} }, error: false });
    loading.ctx.move("right", false);
    assert.equal(loading.state.currentElement, loading.back, "a player that is still loading is left alone");
});

function refreshed(rel, video) {
    const calls = [];
    const documentElement = { classList: classes("watch", HIDDEN) };
    const ctx = {
        window: {},
        document: { documentElement, body: { contains: () => false }, querySelector: () => video },
        WATCH_CLASS: "watch",
        HUD_HIDDEN_CLASS: HIDDEN,
        boundVid: {},
        boundClassMo: null,
        hudTimer: 1,
        lastPostedFitMode: "",
        isWatchRoute: () => true,
        isVideoActivelyPlayable: () => true,
        clearTimer: () => { calls.push("clear"); ctx.hudTimer = null; }
    };
    for (const name of ["injectMobileStyles", "ensureViewportMeta", "injectSafeAreaAndHudStyles", "detachVideoObserver", "reportWebExternalPlayback", "syncAutoUpdateSettingsCard", "dispatchPageBridgeEvent", "reportRouteState", "reportTransparency", "reportVideoState", "applyVideoHardwareAttributes", "markHudChrome", "scheduleHide", "emitContentReadyOnce", "syncBodyObserver"]) {
        ctx[name] = () => {};
    }
    vm.createContext(ctx);
    vm.runInContext(block(read(rel), "function refresh() {"), ctx);
    ctx.boundVid = video;
    ctx.refresh();
    return { hidden: documentElement.classList.contains(HIDDEN), calls };
}

for (const rel of [PHONE, IPHONE]) {
    test("buttons come back when the player is gone, so the first tap on Go Back counts in " + rel, () => {
        const gone = refreshed(rel, null);
        assert.equal(gone.hidden, false);
        assert.ok(gone.calls.includes("clear"));
    });
}

function smallWindow(rel) {
    const src = read(rel);
    const start = src.indexOf("    var PIP_CLASS = ");
    const page = { video: null, buttons: [], path: "/watch/tv/1/1/2" };
    const documentElement = {
        classList: classes(),
        style: { setProperty() {}, removeProperty() {} },
        appendChild() {}
    };
    let watch = null;
    const listeners = {};
    const ctx = {
        page,
        isWatchRoute: () => page.path.includes("/watch/"),
        document: {
            documentElement,
            head: documentElement,
            getElementById: () => ({}),
            createRange: () => ({}),
            querySelector: () => page.video,
            querySelectorAll: (sel) => (sel === "button, a" ? page.buttons.map((textContent) => ({ textContent })) : [])
        },
        MutationObserver: class {
            constructor(fn) { watch = fn; }
            observe() {}
            disconnect() { watch = null; }
        },
        innerWidth: 480,
        innerHeight: 270,
        postNative() {},
        addEventListener: (type, fn) => { listeners[type] = fn; }
    };
    ctx.window = ctx;
    vm.createContext(ctx);
    vm.runInContext(src.slice(start, src.indexOf("    window.addEventListener(\"resize\", layoutPip);", start)), ctx);
    if (rel === WINDOWS) {
        const from = src.indexOf("    [\"pointerdown\", \"pointerup\"", start);
        vm.runInContext(src.slice(from, src.indexOf("    function triggerWindowsPipToggle", from)), ctx);
    }
    vm.runInContext("pipOn = true; syncPip();", ctx);
    return { page, clean: () => documentElement.classList.contains("cinejoy-pip-active"), change: () => watch(), listeners, ctx };
}

for (const rel of [PHONE, WINDOWS]) {
    test("the small window shows the site's message instead of a black picture in " + rel, () => {
        const w = smallWindow(rel);
        const video = { getBoundingClientRect: () => ({ left: 0, top: 0, width: 480, height: 270 }) };
        w.page.video = video;
        w.change();
        assert.equal(w.clean(), true, "only the picture shows while it plays");
        w.page.video = null;
        w.page.buttons = [""];
        w.change();
        assert.equal(w.clean(), true, "stays clean while the next episode loads");
        w.page.buttons = ["Go Back", " Try Again "];
        w.change();
        assert.equal(w.clean(), false, "the message and its buttons can be seen");
        w.page.video = video;
        w.page.buttons = ["Go Back"];
        w.change();
        assert.equal(w.clean(), true, "clean again once a video is back");
        w.page.path = "/movie/1";
        w.ctx.syncPip();
        assert.equal(w.clean(), false);
    });
}

test("Windows: the message in the small window can be clicked", () => {
    const w = smallWindow(WINDOWS);
    let stopped = 0;
    const click = { isTrusted: true, stopImmediatePropagation: () => stopped++ };
    w.listeners.click(click);
    assert.equal(stopped, 1, "clicks on the picture stay with the app");
    w.page.buttons = ["Go Back"];
    w.change();
    w.listeners.click(click);
    assert.equal(stopped, 1);
});

test("Android and Fire TV: Back on a watch page with no history goes home instead of closing on it", () => {
    const main = read(MAIN);
    const leave = block(main, "private fun goBackHomeOrLeave()");
    assert.ok(leave.indexOf("SpatialNavigationEngine.canGoBack(") >= 0 && leave.indexOf("canGoBack(") < leave.indexOf("isOnWatchRoute() -> startOverAtHome()"));
    assert.equal((main.match(/^\s+goBackHomeOrLeave\(\)$/gm) || []).length, 2, "Fire TV and phone");
    assert.ok(block(main, "private fun navigateBackPastErrorPage()").includes("startOverAtHome()"));
    assert.match(block(main, "private fun startOverAtHome()"), /forgetHistoryAtHome = true[\s\S]*loadUrl\(CineJoyApplication\.HOME_URL\)/);
    const ready = main.slice(main.indexOf("onPageReady = {"), main.indexOf("failedNavAttempts = 0", main.indexOf("onPageReady = {")));
    assert.match(ready, /isHomeUrl\(url\)[\s\S]*webView\.clearHistory\(\)/);
});

test("a page that will not load always has a way out besides trying the same page again", () => {
    const back = block(read(MAIN), "private fun backOutOfNativeErrorOverlay()");
    assert.ok(back.indexOf("canGoBack(") < back.indexOf("needsWebViewRecreation || isHomeUrl(lastFailedUrl)"));
    assert.match(back, /isHomeUrl\(lastFailedUrl\)\) \{\s*finish\(\)\s*\} else \{[\s\S]*startOverAtHome\(\)/);
    for (const rel of ["ios/CineJoy/CineJoyViewController.swift", "macos/CineJoy/MainWindowController.swift"]) {
        const src = read(rel);
        assert.ok(block(src, "private func showErrorOverlay(").includes("errorHomeButton?.isHidden = !StartupPolicy.offersHome(failedURL:"), rel);
        const home = block(src, "@objc private func handleGoHome()");
        assert.match(home, /clearRecoveryURL\(\)|removeObject\(forKey: Self\.lastUrlKey\)/, "the app does not open the broken page again next time");
        assert.ok(home.indexOf("lastFailedURL = ") < home.indexOf("handleManualRetry()"), rel);
    }
    const win = read("windows/src/main.cpp");
    assert.match(win, /LOWORD\(wParam\) == kHomeButtonId && gState\) \{\s*gState->lastFailedUrl = kHomeUrl;[\s\S]{0,160}retryNavigationNow\(hwnd\);/);
    assert.ok(block(win, "void layoutErrorOverlay(HWND hwnd)").includes("startup::offersHome("));
});

function filePage(withBridge) {
    const src = read(CORE);
    const start = src.indexOf("var SAVE_MAX_BYTES = ");
    const code = src.slice(start, src.indexOf("} catch (eSaveHook) {}", start) + "} catch (eSaveHook) {}".length);
    const posts = [];
    const clicks = [];
    let listener = null;
    class Blob { constructor(text, type) { this.text = text; this.type = type; this.size = text.length; } }
    class HTMLElement { click() { clicks.push(this.href); } }
    class HTMLAnchorElement extends HTMLElement {
        constructor(href, download) { super(); this.href = href; this.download = download; }
        hasAttribute(name) { return name === "download" && this.download !== undefined; }
        getAttribute() { return this.download; }
        closest() { return this.download === undefined ? null : this; }
    }
    let made = 0;
    const ctx = {
        Blob, HTMLElement, HTMLAnchorElement,
        URL: { createObjectURL: () => "blob:https://cinejoy.pk/" + ++made },
        FileReader: class { readAsDataURL(file) { this.result = "data:" + file.type + ";base64," + Buffer.from(file.text).toString("base64"); this.onload(); } },
        document: { addEventListener: (type, fn) => { listener = fn; } },
        postNativeAction: (type, message) => { posts.push([type, message.name, message.mime, Buffer.from(message.data, "base64").toString()]); return true; }
    };
    ctx.window = ctx;
    if (withBridge) ctx.__cinejoyBridge = {};
    vm.createContext(ctx);
    vm.runInContext(code, ctx);
    return { ctx, posts, clicks, press: (link) => { const ev = { target: link, preventDefault: () => { ev.stopped = true; } }; if (listener) listener(ev); return !!ev.stopped; } };
}

test("Android: Export lists hands the file to the app, however the page starts it", () => {
    const p = filePage(true);
    const file = new p.ctx.Blob("{\"lists\":1}", "application/json");
    const link = new p.ctx.HTMLAnchorElement(p.ctx.URL.createObjectURL(file), "lists.json");
    link.click();
    assert.deepEqual(p.posts, [["saveFile", "lists.json", "application/json", "{\"lists\":1}"]]);
    assert.deepEqual(p.clicks, []);
    assert.equal(p.press(link), true);
    assert.equal(p.posts.length, 2);
});

test("Android: other links and big files are left to the page, and old files are let go", () => {
    const p = filePage(true);
    const big = new p.ctx.HTMLAnchorElement(p.ctx.URL.createObjectURL(new p.ctx.Blob("x".repeat(4000001), "")), "big");
    const plain = new p.ctx.HTMLAnchorElement("https://cinejoy.pk/movies");
    const first = new p.ctx.HTMLAnchorElement(p.ctx.URL.createObjectURL(new p.ctx.Blob("1", "")), "first");
    for (let i = 0; i < 3; i++) p.ctx.URL.createObjectURL(new p.ctx.Blob("2", ""));
    for (const link of [big, plain, first]) {
        link.click();
        assert.equal(p.press(link), false);
    }
    assert.equal(p.posts.length, 0);
    assert.equal(p.clicks.length, 3);
    const none = filePage(false);
    none.ctx.URL.createObjectURL(new none.ctx.Blob("1", ""));
    assert.equal("click" in Object.getOwnPropertyDescriptors(none.ctx.HTMLAnchorElement.prototype), false, "nothing changes without the app");
});

test("Android: Import a file opens the system file picker and always answers the page", () => {
    const main = read(MAIN);
    const choose = block(main, "private fun chooseFile(");
    assert.ok(choose.indexOf("answerFileChooser(emptyList())") < choose.indexOf("fileChooserCallback = callback"), "an older question is answered first");
    assert.match(choose, /catch \(_: Throwable\) \{\s*answerFileChooser\(emptyList\(\)\)/);
    assert.ok(read("app/src/main/java/pk/cinejoy/tv/CineJoyWebChromeClient.kt").includes("override fun onShowFileChooser("));
    for (const name of ["private fun chooseFile(", "private fun saveFile("]) {
        assert.ok(block(main, name).includes("FLAG_ACTIVITY_NO_USER_ACTION"), "picking a file does not open the small window");
    }
    assert.match(main, /"saveFile" -> \{\s*if \(hasRecentNativeUserGesture\(\)\)/);
});

test("iPhone and Mac save a file the page made", () => {
    for (const rel of ["ios/CineJoy/CineJoyViewController.swift", "macos/CineJoy/MainWindowController.swift"]) {
        const src = read(rel);
        assert.match(src, /PageDownloads\.isFile\([^)]*shouldPerformDownload\) \{\s*decisionHandler\(\.download\)/, rel);
        assert.ok(src.includes("pageDownloads.start(download)"), rel);
    }
    assert.ok(read("macos/project.yml").includes("PageDownloads.swift"));
});

function firstFocus(items, route) {
    const src = read(FIRE_TV);
    const clock = { now: 50000 };
    const scrolls = [];
    const make = (name) => {
        const el = { name, tagName: name === "Horror" ? "A" : "BUTTON", innerText: name, href: "https://cinejoy.pk/" + name, getAttribute: () => null };
        const kinds = { header: ".header-row", footer: "footer", news: "aside" };
        el.closest = (sel) => (sel.includes(kinds[name.split(" ")[0]] || "none") ? el : null);
        return el;
    };
    const state = { spatialMap: [], currentElement: null, lastBrowseElement: null, pageOpenedAt: clock.now, startSpot: null, cameBack: false, leftFrom: {} };
    const ctx = {
        state, Math,
        Date: { now: () => clock.now },
        window: { innerWidth: 1280, innerHeight: 720, pageYOffset: 0 },
        document: { documentElement: {}, activeElement: null, body: { contains: () => true } },
        location: { pathname: route || "/" },
        reconcileInputFocus() {},
        isWatchRoute: () => false,
        findActiveOverlay: () => null,
        isTextInputControl: () => false,
        restoreReplacedInput: () => false,
        isVisibleElement: () => true,
        findEntryForElement: (el) => state.spatialMap.find((e) => e.el === el),
        scanElements: () => state.spatialMap,
        scrollWindowNow: (y) => scrolls.push(y),
        applyFocus: (el) => { state.currentElement = el; el.classList = { contains: () => true }; }
    };
    vm.createContext(ctx);
    for (const line of src.match(/^ +var START_\w+ = \d+;$/gm) || []) vm.runInContext(line, ctx);
    for (const name of ["isInHeaderBar(el)", "isPageFrame(el)", "findPressedLink()", "pickInitialEntry(activeOverlay)", "ensureFocus(knownOverlay)", "mayImproveStart()", "improveStart(activeOverlay)"]) {
        vm.runInContext(block(src, "function " + name, true), ctx);
    }
    const seen = new Map();
    const show = (list) => {
        state.spatialMap = list.map(([name, top, left]) => {
            if (!seen.has(name)) seen.set(name, make(name));
            return { el: seen.get(name), top, left, bottom: top + 40, right: left + 100 };
        });
    };
    show(items);
    const name = () => state.currentElement && state.currentElement.name;
    return { ctx, state, scrolls, show, later: (ms) => { clock.now += ms; }, look: () => { ctx.ensureFocus(); return name(); }, improve: () => { if (ctx.improveStart) ctx.improveStart(null); return name(); } };
}

test("Fire TV: a page that is still loading does not start on its footer", () => {
    const f = firstFocus([["header back", 20, 20], ["footer contact", 600, 500]]);
    assert.equal(f.look(), null);
    f.show([["header back", 20, 20], ["Play", 400, 60], ["footer contact", 2600, 500]]);
    assert.equal(f.look(), "Play");
    assert.match(block(read(FIRE_TV), "function syncBodyObserver()"), /state\.currentElement \? [^:]+ : !isWatchRoute\(\)/, "keeps looking until there is something to start on");
});

test("Fire TV: a page with nothing on it starts on the way back after a moment", () => {
    const f = firstFocus([["header back", 20, 20], ["news Watch Now", 110, 640], ["footer contact", 600, 500]], "/movie/9");
    assert.equal(f.look(), null);
    f.later(4100);
    assert.equal(f.look(), "header back");
    assert.match(block(read(FIRE_TV), "function notePageOpened(cameBack)"), /setTimeout\(refresh, START_WAIT_MS \+ 100\)/);
});

test("Fire TV: a movie page starts on Play", () => {
    const row = [["header back", 20, 20], ["news Watch Now", 110, 640], ["Horror", 354, 60], ["Play", 400, 60]];
    assert.equal(firstFocus(row, "/movie/1-a").look(), "Play");
    assert.equal(firstFocus(row, "/movies").look(), "Horror");
});

test("Fire TV: home goes to the top once the big picture is there, unless a key was pressed", () => {
    const early = [["header home", 20, 100], ["Netflix", 300, 60]];
    const full = [["header home", 20, 100], ["Info", 20, 200], ["Netflix", 300, 60]];
    const f = firstFocus(early);
    assert.equal(f.look(), "Netflix");
    f.ctx.window.pageYOffset = 400;
    f.show(full);
    assert.equal(f.improve(), "Info");
    assert.deepEqual(f.scrolls, [0]);
    assert.equal(f.improve(), "Info");
    assert.equal(f.scrolls.length, 1, "moves once");
    for (const change of [(g) => { g.state.startSpot = null; }, (g) => { g.later(20000); }]) {
        const g = firstFocus(early);
        g.look();
        g.show(full);
        change(g);
        assert.equal(g.improve(), "Netflix");
    }
    const back = firstFocus(early);
    back.state.cameBack = true;
    back.look();
    back.show(full);
    assert.equal(back.improve(), "Netflix", "Back keeps the place on the page");
    for (const name of ["move(direction, isRepeat)", "activateOrTap(isEnterKey)"]) {
        assert.ok(block(read(FIRE_TV), "function " + name).includes("state.startSpot = null;"), name);
    }
});

test("Fire TV: Back returns to the title that was opened, also when its row loads late", () => {
    const early = [["header home", 20, 100], ["Netflix", 300, 60]];
    const full = [["header home", 20, 100], ["Info", 20, 200], ["Netflix", 300, 60], ["Second", 600, 60], ["Third", 600, 200]];
    const now = firstFocus(full);
    now.state.cameBack = true;
    now.state.leftFrom["/"] = "https://cinejoy.pk/Third";
    assert.equal(now.look(), "Third");
    assert.equal(now.improve(), "Third");
    const late = firstFocus(early);
    late.state.cameBack = true;
    late.state.leftFrom["/"] = "https://cinejoy.pk/Third";
    assert.equal(late.look(), "Netflix");
    assert.equal(late.improve(), "Netflix");
    late.show(full);
    assert.equal(late.improve(), "Third");
    assert.deepEqual(late.scrolls, []);
    const fresh = firstFocus(full);
    fresh.state.leftFrom["/"] = "https://cinejoy.pk/Third";
    assert.equal(fresh.look(), "Netflix", "a page opened again from a link starts at its top");
});

test("Android and Fire TV: with no internet, Back tries home once and then leaves", () => {
    const back = block(read(MAIN), "private fun backOutOfNativeErrorOverlay()");
    assert.match(back, /val homeFailedToo = forgetHistoryAtHome && isHomeUrl\(lastFailedUrl\)\s*if \(!homeFailedToo && [^\n]*canGoBack\(/);
    assert.match(block(read(MAIN), "private fun startOverAtHome()"), /forgetHistoryAtHome = true/);
});

test("Fire TV: Down from the search box also stops at shows", () => {
    assert.ok(block(read(FIRE_TV), "function exitInputDown()").includes("a[href*=\"/series/\"]"));
});

function goBack(tv, webViewSays, urls, at, chosen) {
    const src = read(CORE);
    const code = block(src, "fun goBack(webView: WebView, chosenSteps: Int = 0)");
    const whenBody = code.slice(code.indexOf("when {"));
    const rules = [...whenBody.matchAll(/^\s+(.+?) -> (.+)$/gm)].map((m) => [m[1], m[2]]);
    assert.equal(rules.length, 3, "three ways to go back");
    const steps = chosen < 0 ? chosen : (() => { for (let i = at - 1; i >= 0; i--) if (urls[i] !== urls[at]) return i - at; return 0; })();
    const names = { steps, chosenSteps: chosen, webViewMayGoBack: webViewSays, PlatformWebEngine: { IS_TV_ENGINE: tv } };
    for (const [test, action] of rules) {
        if (vm.runInNewContext(test, names)) return action.replace("$steps", String(steps)).replace("chosenSteps", String(chosen));
    }
    return "stay";
}

test("Fire TV: Back goes one page back even when the web view thinks there is none", () => {
    const urls = ["https://cinejoy.pk/", "https://cinejoy.pk/movie/1", "https://cinejoy.pk/watch/movie/1"];
    assert.match(goBack(true, false, urls, 1, 0), /history\.go\(-1\)/, "home, a movie, Back is home again and not the end of the app");
    assert.match(goBack(true, true, urls, 2, 0), /history\.go\(-1\)/, "never two pages at once");
    assert.match(goBack(true, true, [...urls, urls[2]], 3, 0), /history\.go\(-2\)/, "the same page twice counts once");
    assert.match(goBack(false, true, urls, 2, 0), /webView\.goBack\(\)/, "phones keep the system's way");
    assert.match(goBack(false, true, urls, 2, -2), /goBackOrForward\(-2\)/);
    assert.match(goBack(false, false, urls, 1, 0), /history\.go\(-1\)/);
    assert.equal(goBack(true, false, ["https://cinejoy.pk/"], 0, 0), "stay");
    assert.match(block(read(CORE), "fun canGoBack(webView: WebView): Boolean"), /webView\.canGoBack\(\) \|\| backStepsPastCurrent\(webView\) < 0/);
    assert.equal(/cinejoyWebView\.canGoBack\(\)|\bwv\.goBack/.test(read(MAIN)), false, "every Back asks the same way");
});
