"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const CORE = "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt";
const FIRESTICK = "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt";
const MOBILE = "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt";

function read(rel) {
    return fs.readFileSync(path.join(repoRoot, rel), "utf8");
}

const BLOCKS = {
    "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt": {
        "cj-scan-cache": ["var SCAN_CACHE_MAX_AGE_MS = 1500;", "function scanElements(useCache, knownOverlay) {"],
    },
    "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt": {
        "cj-back-timeout": ["const val BACK_RESPONSE_TIMEOUT_MS = 1200L", "fun navigateBackCleanly(webView: WebView) {"],
        "cj-error-page": ["var ERROR_PAGE_ACTION_RE = /^(go back|try again|retry|go home|back to home)$/i;", "try {\n        Object.defineProperty(window, \"__cinejoyIsErrorPage\", {"],
    },
};

function extractBlock(rel, name) {
    const src = read(rel);
    const start = src.indexOf(BLOCKS[rel][name][0]);
    const end = src.indexOf(BLOCKS[rel][name][1], start);
    assert.ok(start >= 0 && end > start, name + " block missing in " + rel);
    const block = src.slice(start, end);
    assert.ok(block.indexOf("${") === -1, name + " block must not use Kotlin templates");
    return block;
}

function compact(script) {
    return script.split("\n").map((l) => l.trim()).filter((l) => l && !l.startsWith("//")).join("\n") + "\n";
}

function rawScripts(rel) {
    const out = [];
    const re = /"""([\s\S]*?)"""/g;
    let m;
    while ((m = re.exec(read(rel)))) {
        if (m[1].length > 2000) {
            out.push(m[1].replace(/\$\{[^}]*\}/g, "KT").replace(/\$([A-Za-z_][A-Za-z0-9_]*)/g, "KT_$1"));
        }
    }
    return out;
}

const BUDGETS = [
    [CORE, 0, 100000],
    [FIRESTICK, 0, 4300],
    [FIRESTICK, 1, 100000],
    [MOBILE, 0, 19500]
];

test("compacted injected scripts still parse and stay inside their size budget", () => {
    for (const [rel, idx, budget] of BUDGETS) {
        const raw = rawScripts(rel)[idx];
        assert.ok(raw, rel + " script " + idx);
        assert.equal(raw.indexOf("`"), -1, "no template literals, so compaction cannot change a string");
        assert.equal(/\\\s*$/m.test(raw), false, "no line continuations");
        const small = compact(raw);
        assert.doesNotThrow(() => new vm.Script(small), rel + " script " + idx + " parses after compaction");
        const bytes = Buffer.byteLength(small);
        assert.ok(bytes < budget, rel + " script " + idx + " is " + bytes + " bytes, budget " + budget);
        assert.ok(bytes < Buffer.byteLength(raw) * 0.8, "compaction saves at least a fifth");
    }
});

test("the second injection on a page only refreshes the platform script", () => {
    const src = read(CORE);
    const fn = src.slice(src.indexOf("fun injectPlatformScript("), src.indexOf("fun injectIntoWebView("));
    assert.ok(fn.indexOf("buildPlatformRefreshProbeScript()") < fn.indexOf("PlatformWebEngine.buildDocumentStartScript()"));
    assert.ok(fn.indexOf('raw?.trim() == "true"') >= 0);
});

test("the duplicate blank page reload no longer runs during startup", () => {
    const src = read(CORE);
    assert.equal(src.indexOf("cinejoy_blank_reload_at"), -1);
    assert.equal(src.indexOf("function scheduleBlankCheck"), -1);
    assert.ok(read("app/src/main/java/pk/cinejoy/tv/MainActivity.kt").indexOf("private fun scheduleBlankWatchdog") >= 0, "native watchdog still covers blank pages");
});

function scanCache(overrides) {
    const listeners = [];
    const observers = [];
    const ctx = Object.assign({
        FOCUS_CLASS: "cinejoy-tv-focus",
        state: { spatialMap: [{}], cacheTime: 1000, layoutEpoch: 0 },
        isWatchRoute: () => false,
        document: { body: {}, hidden: false, addEventListener: (n, fn) => listeners.push([n, fn]) },
        window: { addEventListener: (n, fn) => listeners.push([n, fn]) },
        MutationObserver: function (cb) {
            this.cb = cb;
            this.observe = (target, opts) => { this.opts = opts; };
            this.disconnect = () => { this.off = true; };
            observers.push(this);
        }
    }, overrides || {});
    vm.createContext(ctx);
    vm.runInContext(extractBlock(FIRESTICK, "cj-scan-cache"), ctx);
    return { ctx, listeners, observers };
}

function freshScan(ctx, overlay) {
    ctx.canReuseScan(1000, overlay);
    ctx.state.scanEpoch = ctx.state.layoutEpoch;
    ctx.state.scanOverlay = overlay;
}

test("a single D-pad press reuses the last scan while nothing changed", () => {
    const { ctx } = scanCache();
    freshScan(ctx, null);
    assert.equal(ctx.canReuseScan(1200, null), true);
    assert.equal(ctx.canReuseScan(2600, null), false, "the list expires after 1.5 s");
});

test("scroll, resize, image load and DOM changes all invalidate the scan", () => {
    for (const ev of ["scroll", "resize", "load", "transitionend", "animationend"]) {
        const { ctx, listeners } = scanCache();
        freshScan(ctx, null);
        const hit = listeners.find(([n]) => n === ev);
        assert.ok(hit, ev + " listener installed");
        hit[1]();
        assert.equal(ctx.canReuseScan(1100, null), false, ev);
    }
    const { ctx, observers } = scanCache();
    freshScan(ctx, null);
    observers[0].cb([{ type: "childList" }]);
    assert.equal(ctx.canReuseScan(1100, null), false, "childList");
    assert.ok(observers[0].opts.attributeOldValue);
});

test("moving the focus ring itself does not throw the scan away", () => {
    const { ctx, observers } = scanCache();
    freshScan(ctx, null);
    const target = { getAttribute: () => "card cinejoy-tv-focus" };
    observers[0].cb([{ type: "attributes", attributeName: "class", oldValue: "card", target }]);
    assert.equal(ctx.canReuseScan(1100, null), true);
    observers[0].cb([{ type: "attributes", attributeName: "class", oldValue: "card", target: { getAttribute: () => "card open" } }]);
    assert.equal(ctx.canReuseScan(1100, null), false, "a real class change does");
});

test("a different overlay or the player never reuses the scan", () => {
    const { ctx, observers } = scanCache();
    freshScan(ctx, null);
    assert.equal(ctx.canReuseScan(1100, { overlay: 1 }), false);
    ctx.isWatchRoute = () => true;
    assert.equal(ctx.canReuseScan(1100, null), false);
    assert.equal(observers[0].off, true, "the watcher stops on the player");
});

test("the watcher stops when the app goes to the background", () => {
    const { ctx, listeners, observers } = scanCache();
    freshScan(ctx, null);
    ctx.document.hidden = true;
    listeners.find(([n]) => n === "visibilitychange")[1]();
    assert.equal(observers[0].off, true);
    assert.equal(ctx.state.layoutMo, null);
});

test("move() uses the layout cache only for single presses", () => {
    const src = read(FIRESTICK);
    assert.ok(src.indexOf('scanElements(isRepeat ? true : "layout", activeOverlayNow);') >= 0);
    const fn = src.slice(src.indexOf("function getVisibleElementRect("), src.indexOf("function isVisibleElement("));
    assert.ok(fn.indexOf("rect.bottom < -360") < fn.indexOf("el.innerText"));
    assert.ok(fn.indexOf("rect.bottom < -360") < fn.indexOf("window.getComputedStyle(el)"));
});

function el(tag, text, extra) {
    return Object.assign({
        tagName: tag,
        textContent: text,
        getAttribute: () => null,
        getClientRects: () => [{}],
        closest() { return this; }
    }, extra || {});
}

function errorPage(bodyText, buttons, posted) {
    const body = {
        innerText: bodyText,
        querySelectorAll: () => buttons
    };
    const ctx = {
        location: { pathname: "/tv/1" },
        document: { body, querySelector: () => null },
        Date: { now: () => ctx.now },
        now: 10000,
        window: {},
        _tk: "tok",
        postNativeAction: (name) => { posted.push(name); return true; }
    };
    vm.createContext(ctx);
    vm.runInContext(extractBlock(CORE, "cj-error-page"), ctx);
    return ctx;
}

function click(ctx, target) {
    const ev = { target, prevented: false, stopped: false };
    ev.preventDefault = () => { ev.prevented = true; };
    ev.stopImmediatePropagation = () => { ev.stopped = true; };
    ctx.onErrorPageClick(ev);
    return ev;
}

test("the site's oops page is recognised, a normal page is not", () => {
    const back = el("BUTTON", "Go back");
    const retry = el("BUTTON", " Try again ");
    assert.equal(errorPage("Oops, we could not find this page. Go back Try again", [back, retry], []).isErrorPageNow(), true);
    assert.equal(errorPage("Server error. Try again", [retry], []).isErrorPageNow(), true);
    assert.equal(errorPage("Trending now Popular Try again later", [retry], []).isErrorPageNow(), false, "no error message");
    assert.equal(errorPage("Oops", [el("BUTTON", "Play")], []).isErrorPageNow(), false, "no Go back or Try again");
    assert.equal(errorPage("Oops " + "x".repeat(5000), [back], []).isErrorPageNow(), false, "a full page of content");
    const hidden = el("BUTTON", "Go back", { getClientRects: () => [] });
    assert.equal(errorPage("Oops", [hidden], []).isErrorPageNow(), false, "hidden button");
});

test("Go back on the oops page goes back natively on the first press", () => {
    const posted = [];
    const back = el("BUTTON", "Go back");
    const ctx = errorPage("Oops, we could not find this", [back], posted);
    const ev = click(ctx, back);
    assert.deepEqual(posted.slice(), ["navigateBackFromErrorPage"]);
    assert.equal(ev.prevented, true);
    assert.equal(ev.stopped, true, "the site's own handler does not also run");
});

test("Go back falls back to the site when the native bridge is missing", () => {
    const back = el("BUTTON", "Go back");
    const ctx = errorPage("Oops", [back], []);
    ctx.postNativeAction = () => false;
    const ev = click(ctx, back);
    assert.equal(ev.prevented, false);
});

test("Go back uses the older WebView bridge when the message bridge is missing", () => {
    const back = el("BUTTON", "Go back");
    const ctx = errorPage("Oops", [back], []);
    ctx.postNativeAction = () => false;
    const calls = [];
    ctx.window.__cinejoyNative = { navigateBackFromErrorPage: (tk) => calls.push(tk) };
    const ev = click(ctx, back);
    assert.deepEqual(calls, ["tok"]);
    assert.equal(ev.prevented, true);
    const main = read("app/src/main/java/pk/cinejoy/tv/MainActivity.kt");
    assert.ok(main.indexOf("fun navigateBackFromErrorPage(token: String?)") >= 0, "legacy bridge method exists");
});

test("Try again cannot be stacked: repeats within 1.5 s are ignored", () => {
    const retry = el("BUTTON", "Try again");
    const ctx = errorPage("Server error", [retry], []);
    assert.equal(click(ctx, retry).prevented, false, "first press reaches the site");
    ctx.now += 400;
    assert.equal(click(ctx, retry).prevented, true, "a quick second press is dropped");
    ctx.now += 1600;
    assert.equal(click(ctx, retry).prevented, false, "a later press retries again");
});

test("clicks on a normal page are untouched", () => {
    const posted = [];
    const back = el("BUTTON", "Go back");
    const ctx = errorPage("Episode list", [back], posted);
    assert.equal(click(ctx, back).prevented, false);
    assert.equal(posted.length, 0);
    assert.equal(click(ctx, el("BUTTON", "Play")).prevented, false);
});

test("Back has one native path with a timeout on every platform build", () => {
    const core = read(CORE);
    const fn = core.slice(core.indexOf("const val BACK_RESPONSE_TIMEOUT_MS = 1200L"), core.indexOf("fun navigateBackCleanly(webView: WebView) {", core.indexOf("const val BACK_RESPONSE_TIMEOUT_MS = 1200L")));
    assert.ok(fn.indexOf("webView.postDelayed(fallback, BACK_RESPONSE_TIMEOUT_MS)") >= 0);
    assert.ok(fn.indexOf('"error-page" -> onErrorPage()') >= 0);
    for (const rel of [FIRESTICK, MOBILE]) {
        const src = read(rel);
        assert.equal(src.indexOf("fun handleBackKey("), -1, rel + " no longer has its own copy");
        assert.ok(src.indexOf("fun dismissOverlayExpression()") >= 0, rel);
    }
    const main = read("app/src/main/java/pk/cinejoy/tv/MainActivity.kt");
    assert.equal((main.match(/onErrorPage = \{ navigateBackPastErrorPage\(\) \}/g) || []).length, 2, "Fire TV and phone");
    assert.ok(main.indexOf('"navigateBackFromErrorPage" -> {') >= 0);
});

function swiftScripts(rel) {
    const out = [];
    const re = /compact\("""\n([\s\S]*?)\n"""\)/g;
    let m;
    while ((m = re.exec(read(rel)))) {
        out.push(m[1].replace(/\\(.)/g, (_, c) => (c === "n" ? "\n" : c === "t" ? "\t" : c)));
    }
    return out;
}

function windowsScript() {
    const re = /LR"(CJJS\w+)\(([\s\S]*?)\)\1"/g;
    let m;
    let out = "";
    while ((m = re.exec(read("windows/src/web_scripts.hpp")))) {
        out += m[2];
    }
    return out;
}

test("iOS, macOS and Windows compacted scripts parse, shrink, and drop the injected blank reload", () => {
    const sets = [
        ["iOS", swiftScripts("ios/CineJoy/CineJoyWebScripts.swift"), [50000, 66000]],
        ["macOS", swiftScripts("macos/CineJoy/DesktopWebScripts.swift"), [50000, 54000]],
        ["Windows", [windowsScript()], [101000]]
    ];
    for (const [name, scripts, budgets] of sets) {
        assert.equal(scripts.length, budgets.length, name + " script count");
        scripts.forEach((raw, i) => {
            assert.ok(raw.indexOf("`") === -1, name + " script has no template literals");
            const small = compact(raw);
            assert.doesNotThrow(() => new vm.Script(small), name + " compacted script parses");
            assert.ok(Buffer.byteLength(small) < budgets[i], name + " script " + i + " under budget");
            assert.ok(Buffer.byteLength(small) < Buffer.byteLength(raw) * 0.8, name + " compaction saves 20%");
            assert.ok(small.indexOf("cinejoy_blank_reload_at") === -1, name + " injected blank reload removed");
        });
    }
});

test("Windows close cancels the in-flight update request instead of waiting on it", () => {
    const src = read("windows/src/updater.hpp");
    const cancel = src.slice(src.indexOf("void cancelAndShutdown()"), src.indexOf("void closeSessionAfterJoin()"));
    assert.match(cancel, /WinHttpCloseHandle\(activeRequest\)/);
    assert.match(src, /registerRequest\(hRequest\.get\(\)\)/);
    assert.match(src, /request->release\(\)/);
});
