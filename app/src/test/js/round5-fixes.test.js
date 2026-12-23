"use strict";


const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const ALL_PLATFORMS = [
    "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt",
    "ios/CineJoy/CineJoyWebScripts.swift",
    "macos/CineJoy/DesktopWebScripts.swift",
    "windows/src/web_scripts.hpp"
];
const FIRESTICK = "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt";

function read(rel) {
    return fs.readFileSync(path.join(repoRoot, rel), "utf8");
}

function extractFunction(rel, name) {
    const src = read(rel).replace(/\)CJJS\d+",\s*LR"CJJS\d+\(/g, "");
    const start = src.indexOf("function " + name + "(");
    assert.ok(start >= 0, name + " missing in " + rel);
    let depth = 0;
    for (let i = src.indexOf("{", start); i < src.length; i++) {
        if (src[i] === "{") depth++;
        if (src[i] === "}") {
            depth--;
            if (depth === 0) return src.slice(start, i + 1);
        }
    }
    assert.fail(name + " has no end in " + rel);
}

function reloadGuard(rel) {
    const store = new Map();
    const ctx = {
        now: 1000000,
        reloads: 0,
        window: {
            sessionStorage: {
                getItem: (k) => (store.has(k) ? store.get(k) : null),
                setItem: (k, v) => { store.set(k, String(v)); }
            }
        },
        location: { reload: () => { ctx.reloads++; } },
        setTimeout: (fn) => { fn(); return 1; },
        navigator: {}
    };
    ctx.Date = { now: () => ctx.now };
    vm.createContext(ctx);
    vm.runInContext(extractFunction(rel, "reloadOnceGuarded") + "\nthis.guard = reloadOnceGuarded;", ctx);
    return ctx;
}

test("a broken site file reloads the page at most twice in 5 minutes on every platform", () => {
    for (const rel of ALL_PLATFORMS) {
        const ctx = reloadGuard(rel);
        ctx.guard("cinejoy_module_reload_at", 15000);
        assert.equal(ctx.reloads, 1, rel + " first error reloads");
        ctx.now += 5000;
        ctx.guard("cinejoy_module_reload_at", 15000);
        assert.equal(ctx.reloads, 1, rel + " no reload inside 15 s");
        ctx.now += 16500;
        ctx.guard("cinejoy_module_reload_at", 15000);
        assert.equal(ctx.reloads, 2, rel + " second reload allowed");
        for (let i = 0; i < 10; i++) {
            ctx.now += 16500;
            ctx.guard("cinejoy_module_reload_at", 15000);
        }
        assert.equal(ctx.reloads, 2, rel + " no endless reload loop");
        ctx.now += 300001;
        ctx.guard("cinejoy_module_reload_at", 15000);
        assert.equal(ctx.reloads, 3, rel + " tries again after 5 minutes");
    }
});

test("media requests only limit the wait for the first byte on every platform", () => {
    for (const rel of ALL_PLATFORMS) {
        const src = read(rel);
        assert.ok(src.indexOf("this._cjAutoTimeoutMs = this._cjIsManifest ? 6000 : 12000;") >= 0, rel);
        assert.ok(src.indexOf("if (self._cjAutoTimeout && self.readyState >= 2) {") >= 0, rel + " lifts the limit once headers arrive");
        assert.ok(src.indexOf("try { self.timeout = self._cjAutoTimeoutMs; self._cjAutoTimeout = true; } catch (eTo2) {}") >= 0, rel + " a retry gets the same first byte limit");
        assert.equal(src.indexOf("try { this.timeout = this._cjIsManifest ? 6000 : 12000; }"), -1, rel + " no limit on the whole download");
    }
});

test("Fire TV Back sends Escape once, so window listeners see it once", () => {
    const src = read(FIRESTICK);
    assert.equal(src.indexOf("window.dispatchEvent(escEvt)"), -1);
    assert.ok(src.indexOf("document.dispatchEvent(escEvt);") >= 0);

    const seen = [];
    const win = { listeners: [], dispatchEvent(ev) { this.listeners.forEach((l) => l(ev)); } };
    const doc = { dispatchEvent(ev) { seen.push("document"); win.dispatchEvent(ev); } };
    win.listeners.push(() => seen.push("window"));
    doc.dispatchEvent({ key: "Escape", bubbles: true });
    assert.deepEqual(seen, ["document", "window"]);
});

test("Android stops treating WebView's own error page as a loaded page", () => {
    const src = read("app/src/main/java/pk/cinejoy/tv/CineJoyWebViewClient.kt");
    const finished = src.slice(src.indexOf("override fun onPageFinished("), src.indexOf("override fun onPageCommitVisible("));
    assert.ok(finished.indexOf("if (loadState.shouldReportReady()) {") >= 0);
    assert.equal((src.match(/loadState\.onError\(\)/g) || []).length, 3, "both error callbacks and the main frame SSL error");
});

test("Windows fixes for fullscreen, the small window, the prompt box and retry are in place", () => {
    const src = read("windows/src/main.cpp");
    const fs = src.slice(src.indexOf("void setBorderlessFullscreen(HWND hwnd, bool enable) {"));
    const fsBody = fs.slice(0, fs.indexOf("\nvoid setPictureInPictureMode(HWND hwnd, bool enable) {"));
    assert.match(fsBody, /if \(enable && gState->isPipMode\) \{\s*setPictureInPictureMode\(hwnd, false\);/);
    assert.ok(src.includes("cinejoy::window_modes::pipWindowStyle(gState->prePipStyle)"));

    const prompt = src.slice(src.indexOf("bool showHostPromptDialog("), src.indexOf("std::wstring extractDialogHostTitle("));
    assert.ok(prompt.includes("while (!st.finished && IsWindow(dlg))"));
    assert.ok(prompt.includes("PostQuitMessage(static_cast<int>(msg.wParam));"));
    const proc = src.slice(src.indexOf("LRESULT CALLBACK promptWndProc("), src.indexOf("bool showHostPromptDialog("));
    assert.match(proc, /case WM_DESTROY:[\s\S]*?st->finished = true;/);

    const trim = src.slice(src.indexOf("void handleMinimizeTrim() {"), src.indexOf("void handleRestoreFromMinimize() {"));
    assert.match(trim, /if \(gState->errorRetryArmed\) \{[\s\S]*?gState->pendingNavRetryOnRestore = true;/);
    assert.ok(src.includes("SetTimer(gState->hwnd, kErrorRetryTimerId, static_cast<UINT>(delaySec * 1000), nullptr);\n            gState->errorRetryArmed = true;"));

    const done = src.slice(src.indexOf("syncNativeAutoUpdateStateToWeb();\n                                if (gState && gState->webview"));
    assert.ok(done.length > 1, "page reload turns the small window layout back on");
    assert.ok(done.slice(0, 700).includes("__cinejoySetPipActive(true)"));
    assert.ok(done.slice(0, 700).includes("__cinejoySetPipActive(false)"));
});
