"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const ANDROID = "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt";
const WINDOWS = "windows/src/web_scripts.hpp";
const MAIN = "app/src/main/java/pk/cinejoy/tv/MainActivity.kt";
const PLAYER = "app/src/main/java/pk/cinejoy/tv/CineJoyExoPlayerController.kt";
const APPLE = ["ios/CineJoy/CineJoyWebScripts.swift", "macos/CineJoy/DesktopWebScripts.swift"];

function read(rel) {
    return fs.readFileSync(path.join(repoRoot, rel), "utf8").replace(/\)CJJS\d+",\s*LR"CJJS\d+\(/g, "");
}

function block(src, signature) {
    const start = src.indexOf(signature);
    assert.ok(start >= 0, signature + " missing");
    let depth = 0;
    for (let i = src.indexOf("{", start); i < src.length; i++) {
        if (src[i] === "{") depth++;
        if (src[i] === "}") {
            depth--;
            if (depth === 0) return src.slice(start, i + 1);
        }
    }
    assert.fail(signature + " has no end");
}

function shared(rel) {
    const src = read(rel);
    const start = src.indexOf("    var PIP_CLASS = ");
    const end = src.indexOf("    window.addEventListener(\"resize\", layoutPip);", start);
    assert.ok(start > 0 && end > start, "small window code in " + rel);
    return src.slice(start, end);
}

function classList(list) {
    return {
        add: (c) => list.add(c),
        remove: (c) => list.delete(c),
        contains: (c) => list.has(c)
    };
}

function page(rel, options = {}) {
    const classes = new Set();
    const style = new Map();
    const attrs = new Map();
    const styles = [];
    const calls = { observe: 0, disconnect: 0, controls: 0, posts: [], play: 0, pause: 0 };
    const state = {
        path: "/watch/1",
        text: { left: 60, right: 100, bottom: 70, width: 40, height: 12 },
        videoBox: { left: 0, top: 0, width: 192, height: 108 }
    };
    const shift = () => ({ x: parseFloat(style.get("--cj-pip-x") || "0"), y: parseFloat(style.get("--cj-pip-y") || "0") });
    const video = {
        paused: false, ended: false, error: null, videoWidth: 1920, videoHeight: 1080, readyState: 4,
        getBoundingClientRect: () => (attrs.has(video) ? { left: 0, top: 0, width: 192, height: 108 } : state.videoBox),
        setAttribute: (name) => attrs.set(video, name),
        removeAttribute: () => attrs.delete(video),
        play() { calls.play++; this.paused = false; return Promise.resolve(); },
        pause() { calls.pause++; this.paused = true; }
    };
    const subtitle = {
        parentElement: { closest: () => null },
        setAttribute: (name) => attrs.set(subtitle, name),
        removeAttribute: () => attrs.delete(subtitle)
    };
    const listeners = {};
    const listen = (type, fn) => { (listeners[type] = listeners[type] || []).push(fn); };
    const store = new Map(options.store || []);
    const documentElement = {
        classList: classList(classes),
        style: { setProperty: (k, v) => style.set(k, v), removeProperty: (k) => style.delete(k) },
        appendChild: (el) => styles.push(el)
    };
    const ctx = {
        location: { get pathname() { return state.path; }, protocol: "https:", hostname: "cinejoy.pk" },
        document: {
            documentElement,
            head: documentElement,
            getElementById: (id) => styles.find((s) => s.id === id) || null,
            createElement: () => ({}),
            createRange: () => ({
                selectNodeContents() {},
                getBoundingClientRect: () => {
                    const s = shift();
                    const t = state.text;
                    return { left: t.left + s.x, right: t.right + s.x, bottom: t.bottom + s.y, width: t.width, height: t.height };
                }
            }),
            createTreeWalker: () => {
                let left = state.text ? 1 : 0;
                return { currentNode: { nodeValue: "Hello" }, nextNode: () => left-- > 0 };
            },
            querySelector: (sel) => (sel === "video" || !attrs.has(video) ? video : null),
            querySelectorAll: (sel) => (sel === ".lp-subtitle" ? [subtitle] : [...attrs.keys()]),
            addEventListener: listen
        },
        getComputedStyle: () => ({ display: options.display || "block" }),
        MutationObserver: class {
            constructor(fn) { state.mutate = fn; }
            observe() { calls.observe++; }
            disconnect() { calls.disconnect++; }
        },
        sessionStorage: { getItem: (k) => store.get(k) || null, setItem: (k, v) => store.set(k, v) },
        postNative: (msg) => calls.posts.push(msg.type),
        innerWidth: 192,
        innerHeight: 108,
        addEventListener: listen,
        setTimeout: () => 0,
        Promise, Math, Error
    };
    ctx.window = ctx;
    ctx.top = ctx;
    ctx.__cinejoyMobileHud = { showControls: () => calls.controls++ };
    vm.createContext(ctx);
    const src = read(rel);
    if (rel === ANDROID) {
        const at = src.indexOf("return \"\"\"", src.indexOf("private fun buildPictureInPictureScript")) + 10;
        state.script = src.slice(at, src.indexOf("\"\"\"", at));
        ctx.run = () => vm.runInContext(state.script, ctx);
    } else {
        const at = src.indexOf("    var _cjPipHandled = false;");
        vm.runInContext(src.slice(at, src.indexOf("    try {\n        if (typeof Document", at)), ctx);
        ctx.run = () => ctx.__cinejoySetPipActive(true);
    }
    const fire = (type, ev) => (listeners[type] || []).forEach((fn) => fn(ev));
    return { ctx, classes, style, attrs, styles, calls, state, video, subtitle, store, fire, shift };
}

const ON = "cinejoy-pip-active";

test("Android and Windows use the same small window page code", () => {
    assert.equal(shared(ANDROID), shared(WINDOWS));
});

for (const rel of [ANDROID, WINDOWS]) {
    test("every button and overlay is hidden and only video and subtitles stay in " + rel, () => {
        const p = page(rel);
        p.ctx.run();
        assert.ok(p.classes.has(ON));
        assert.equal(p.styles.length, 1);
        const css = p.styles[0].textContent;
        const on = "html" + ("." + ON).repeat(3);
        assert.ok(css.includes(on + " body *{visibility:hidden !important;"), css);
        assert.ok(css.includes(on + " body video{visibility:visible !important;"));
        assert.ok(css.includes("object-fit:contain !important"));
        assert.ok(css.includes(on + " body .lp-subtitle *{visibility:visible !important;"));
        assert.ok(css.includes(on + " video::cue{font-size:11px !important;"));
        for (const rule of css.split("}").filter(Boolean)) {
            for (const part of rule.slice(rule.indexOf("{") + 1).split(";")) {
                assert.ok(/^[a-z-]+:.+ !important$/.test(part), part);
            }
        }
    });

    test("subtitles sit centered at the bottom and follow every new line in " + rel, () => {
        const p = page(rel);
        p.ctx.run();
        const bottom = () => p.state.text.bottom + p.shift().y;
        const middle = () => (p.state.text.left + p.state.text.right) / 2 + p.shift().x;
        assert.ok(Math.abs(bottom() - (108 - 108 * 0.04)) < 0.5);
        assert.ok(Math.abs(middle() - 96) < 0.5);
        p.state.text = { left: 0, right: 180, bottom: 20, width: 180, height: 24 };
        p.state.mutate();
        assert.ok(Math.abs(bottom() - (108 - 108 * 0.04)) < 0.5);
        assert.ok(Math.abs(middle() - 96) < 0.5);
        const kept = JSON.stringify([...p.style]);
        p.state.mutate();
        assert.equal(JSON.stringify([...p.style]), kept, "nothing moves when nothing changed");
        p.ctx.innerWidth = 400;
        p.ctx.innerHeight = 225;
        p.fire("resize");
        assert.ok(Math.abs(bottom() - 216) < 0.5);
        assert.ok(Math.abs(middle() - 200) < 0.5);
    });

    test("a video that does not fill the window is stretched to it and put back after in " + rel, () => {
        const p = page(rel, { display: "inline" });
        p.state.videoBox = { left: 0, top: 30, width: 120, height: 60 };
        p.ctx.run();
        assert.ok(p.attrs.has(p.video));
        assert.ok(p.attrs.has(p.subtitle), "inline subtitles can be moved");
        p.ctx.__cinejoySetPipActive(false);
        assert.equal(p.attrs.size, 0);
        const fine = page(rel);
        fine.ctx.run();
        assert.equal(fine.attrs.size, 0, "a video that fits is left alone");
    });

    test("leaving puts the page back once, also after many rounds in " + rel, () => {
        const p = page(rel);
        for (let i = 1; i <= 5; i++) {
            p.ctx.run();
            p.ctx.run();
            assert.ok(p.classes.has(ON));
            p.ctx.__cinejoySetPipActive(false);
            p.ctx.__cinejoySetPipActive(false);
            assert.deepEqual([...p.classes], []);
            assert.equal(p.style.size, 0);
            assert.equal(p.calls.observe, i);
            assert.equal(p.calls.disconnect, i);
            if (rel === ANDROID) assert.equal(p.calls.controls, i * 2);
        }
        assert.equal(p.styles.length, 1);
    });

    test("only the player page is hidden, and the next episode stays clean in " + rel, () => {
        const p = page(rel);
        p.ctx.run();
        p.state.path = "/movie/1";
        p.ctx.syncPip ? p.ctx.syncPip() : p.ctx.__cinejoySyncPip();
        assert.equal(p.classes.has(ON), false);
        p.state.path = "/watch/2";
        p.ctx.syncPip ? p.ctx.syncPip() : p.ctx.__cinejoySyncPip();
        assert.ok(p.classes.has(ON));
    });
}

test("the Android player page checks the small window on every route change", () => {
    const refresh = block(read(ANDROID), "function refresh() {");
    assert.ok(refresh.includes("window.__cinejoySyncPip();"));
    const controls = block(read(ANDROID), "function showControls() {");
    assert.ok(controls.includes("fingerDown = false;") && controls.includes("classList.remove(HUD_HIDDEN_CLASS)") && controls.includes("scheduleHide();"));
});

function androidButton(video, route = true) {
    const src = read(ANDROID);
    const posts = [];
    const ctx = {
        posts,
        document: { querySelector: () => video },
        window: {},
        isWatchRoute: () => route,
        isValidBridgeToken: () => true,
        postNativeAction: (name, payload) => { posts.push([name, JSON.parse(JSON.stringify(payload))]); return true; }
    };
    vm.createContext(ctx);
    for (const name of ["isVideoActivelyPlayable(vid)", "reportVideoPlaying(playing, vid)", "reportVideoState()", "requestNativePip()"]) {
        vm.runInContext(block(src, "function " + name), ctx);
    }
    return { started: ctx.requestNativePip(), posts };
}

const VIDEO = { paused: false, ended: false, error: null, videoWidth: 1920, videoHeight: 800, readyState: 4 };

test("the Android button opens the small window only for a video that is playing", () => {
    const ok = androidButton(VIDEO);
    assert.equal(ok.started, true);
    assert.deepEqual(ok.posts, [["setWebVideoPlaying", { playing: true, width: 1920, height: 800 }], ["enterPictureInPicture", {}]]);
    assert.equal(androidButton({ ...VIDEO, readyState: 1 }).started, true, "a video that is loading more still counts");
    for (const [name, video] of Object.entries({
        none: null,
        paused: { ...VIDEO, paused: true },
        ended: { ...VIDEO, ended: true },
        broken: { ...VIDEO, error: {} },
        empty: { ...VIDEO, videoWidth: 0, videoHeight: 0, readyState: 0 }
    })) {
        const off = androidButton(video);
        assert.equal(off.started, false, name);
        assert.deepEqual(off.posts.map((x) => x[0]), ["setWebVideoPlaying"], name);
        assert.equal(off.posts[0][1].playing, false, name);
    }
    assert.equal(androidButton(VIDEO, false).started, false);
});

test("Android tells the app about every change of the video", () => {
    const src = read(ANDROID);
    for (const type of ["loadeddata", "error", "play", "playing", "pause", "ended", "resize"]) {
        assert.ok(src.slice(src.indexOf("var videoEvents = ["), src.indexOf("];", src.indexOf("var videoEvents = ["))).includes("\"" + type + "\""), type);
    }
    assert.equal((src.match(/Promise\.reject\(new Error\("No video is playing"\)\)/g) || []).length, 2);
});

test("Android hides the page buttons before the small window opens and brings them back if it does not", () => {
    const main = read(MAIN);
    const enter = block(main, "private fun tryEnterPictureInPicture(): Boolean");
    const hide = enter.indexOf("applyWebPictureInPicture(true)");
    assert.ok(hide > enter.indexOf("canEnterPictureInPicture()"));
    assert.ok(hide < enter.indexOf("enterPictureInPictureMode("));
    assert.match(enter, /if \(!entered\) \{\s*applyWebPictureInPicture\(false\)/);
    assert.match(block(main, "override fun onUserLeaveHint()"), /else if \(canEnterPictureInPicture\(\)\) \{\s*applyWebPictureInPicture\(true\)/);
    assert.match(block(main, "override fun onResume()"), /if \(!isInPictureInPictureModeCompat\(\)\) \{\s*applyWebPictureInPicture\(false\)/);
    assert.ok(block(main, "override fun onStop()").includes("applyWebPictureInPicture(false)"));
    const changed = block(main, "override fun onPictureInPictureModeChanged(");
    assert.ok(changed.includes("applyWebPictureInPicture(isInPictureInPictureMode)"));
    assert.ok(changed.includes("exoPlayerController?.setPictureInPicture(isInPictureInPictureMode)"));
    assert.ok(changed.includes("syncErrorOverlayLayout(isInPictureInPictureMode)"));
    assert.ok(changed.includes("chromeClient.dismissPopup()"));
});

test("Android keeps the small window clean after the page reloads itself", () => {
    const main = read(MAIN);
    assert.equal((main.match(/^\s+restoreWebPictureInPicture\(\)$/gm) || []).length, 3);
    const started = main.slice(main.indexOf("onPageStart = {"), main.indexOf("onLoadError = {"));
    assert.ok(started.includes("updateWebVideoPlaying(false)"), "a new page is not playing yet");
});

test("Android closes the small window when the player page is gone", () => {
    const main = read(MAIN);
    const close = block(main, "private fun closePictureInPictureWithoutVideo()");
    assert.match(close, /if \(isOnWatchRoute\(\) \|\| !isInPictureInPictureModeCompat\(\) \|\| exoPlayerController\?\.isVisible\(\) == true\) \{\s*return/);
    assert.ok(close.includes("moveTaskToBack(false)"));
    assert.ok(main.slice(main.indexOf("onRouteChanged = {"), main.indexOf("onRenderProcessCrashed = {")).includes("closePictureInPictureOffWatch(onWatch)"));
});

test("the native Android player shows only video and subtitles in the small window", () => {
    const player = read(PLAYER);
    const set = block(player, "fun setPictureInPicture(active: Boolean)");
    assert.ok(set.includes("playerView.useController = !active"));
    assert.ok(set.includes("hideImmediately()"));
    assert.ok(set.includes("fitToggleButton?.visibility = View.GONE"));
    assert.match(set, /if \(!active && isVisible\(\)\) \{\s*playerView\.showController\(\)/);
    assert.match(block(player, "fun applyFitMode(mode: String?)"), /inPip -> AspectRatioFrameLayout\.RESIZE_MODE_FIT/);
    assert.ok(block(player, "private fun showReconnecting()").includes("if (inPip) null else RECONNECTING_TEXT"));
    assert.ok(Number(/PIP_TEXT_SIZE_FRACTION = ([\d.]+)f/.exec(player)[1]) > 0.0533, "subtitles are not smaller than normal");
});

test("Windows needs a playing video to open the small window, but can always close it", () => {
    const p = page(WINDOWS);
    p.video.paused = true;
    assert.equal(p.ctx.triggerWindowsPipToggle(), false);
    assert.deepEqual(p.calls.posts, []);
    p.video.paused = false;
    assert.equal(p.ctx.triggerWindowsPipToggle(), true);
    p.ctx.run();
    p.video.paused = true;
    assert.equal(p.ctx.triggerWindowsPipToggle(), true);
    assert.deepEqual(p.calls.posts, ["togglePictureInPicture", "togglePictureInPicture"]);
});

test("Windows small window: a click pauses, a double click goes back, the page sees neither", () => {
    const p = page(WINDOWS);
    let stopped = 0;
    const ev = () => ({ isTrusted: true, stopImmediatePropagation: () => stopped++ });
    p.fire("click", ev());
    assert.equal(p.calls.pause, 0, "normal clicks are left alone");
    assert.equal(stopped, 0);
    p.ctx.run();
    p.fire("click", ev());
    assert.equal(p.calls.pause, 1);
    p.fire("click", ev());
    assert.equal(p.calls.play, 1);
    p.fire("dblclick", ev());
    assert.deepEqual(p.calls.posts, ["exitPictureInPicture"]);
    assert.equal(stopped, 3);
});

test("Windows small window stays clean through a page reload", () => {
    const first = page(WINDOWS);
    first.ctx.run();
    const second = page(WINDOWS, { store: first.store });
    assert.ok(second.classes.has(ON));
    second.ctx.__cinejoySetPipActive(false);
    assert.equal(page(WINDOWS, { store: second.store }).classes.has(ON), false);
});

test("Fire TV has no picture in picture", () => {
    assert.equal(read("app/src/firestick/AndroidManifest.xml").includes("supportsPictureInPicture"), false);
    const tv = read("app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt");
    assert.ok(tv.includes("fun pictureInPictureScript(active: Boolean): String = \"\""));
    assert.ok(block(read(MAIN), "fun shouldEnterPictureInPicture(").includes("if (isTvPlatform"));
});

function applePip(rel) {
    const src = read(rel).replace(/\\\\/g, "\\");
    const start = src.indexOf("        function isWatchPipRoute() {");
    const end = src.indexOf("        try {\n            if (typeof Document", start);
    const listeners = {};
    const watchers = [];
    const page = { text: "First line", display: "block" };
    const node = { parentElement: { closest: () => null }, get innerText() { return page.text; } };
    const makeTrack = (label) => ({
        label, mode: "disabled", cues: [],
        addCue(c) { this.cues.push(c); },
        removeCue(c) { this.cues = this.cues.filter((x) => x !== c); }
    });
    const video = {
        ...VIDEO,
        webkitPresentationMode: "inline",
        textTracks: [],
        addTextTrack(kind, label) { const t = makeTrack(label); this.textTracks.push(t); return t; },
        webkitSetPresentationMode(mode) {
            this.webkitPresentationMode = mode;
            listeners.webkitpresentationmodechanged({ target: this });
        }
    };
    const ctx = {
        _cjPipHandled: false,
        setTimeout: () => 0,
        String,
        VTTCue: class { constructor(start, end, text) { Object.assign(this, { start, end, text }); } },
        MutationObserver: class {
            constructor(fn) { this.fn = fn; }
            observe() { watchers.push(this); }
            disconnect() { watchers.splice(watchers.indexOf(this), 1); }
        },
        document: {
            documentElement: {},
            addEventListener: (type, fn) => { listeners[type] = fn; },
            querySelectorAll: () => (page.text === null ? [] : [node])
        },
        location: { pathname: "/watch/1" }
    };
    ctx.window = ctx;
    ctx.getComputedStyle = () => ({ display: page.display, visibility: "visible" });
    vm.createContext(ctx);
    vm.runInContext(src.slice(start, end), ctx);
    return { ctx, video, page, watchers, makeTrack, change: () => watchers.forEach((w) => w.fn()) };
}

for (const rel of APPLE) {
    test("the system small window shows the page subtitles once and in time in " + rel, () => {
        const p = applePip(rel);
        const shown = () => p.video.textTracks.filter((t) => t.mode === "showing").flatMap((t) => t.cues.map((c) => c.text));
        p.ctx.toggleWebKitPip(p.video);
        assert.deepEqual(shown(), ["First line"]);
        p.page.text = "Tom & Jerry <3";
        p.change();
        assert.deepEqual(shown(), ["Tom &amp; Jerry &lt;3"]);
        p.page.text = null;
        p.change();
        assert.deepEqual(shown(), []);
        p.page.text = "Hidden";
        p.page.display = "none";
        p.change();
        assert.deepEqual(shown(), []);
        p.page.display = "block";
        p.change();
        assert.deepEqual(shown(), ["Hidden"]);
        const own = p.makeTrack("English");
        own.mode = "showing";
        own.cues = [{ text: "Hidden" }];
        p.video.textTracks.push(own);
        p.change();
        assert.deepEqual(shown(), ["Hidden"], "not doubled when the video has its own subtitles on");
        p.ctx.toggleWebKitPip(p.video);
        assert.equal(p.watchers.length, 0);
        assert.equal(p.video.textTracks[0].mode, "disabled");
        assert.equal(p.video.textTracks[0].cues.length, 0);
        own.mode = "disabled";
        p.ctx.toggleWebKitPip(p.video);
        assert.equal(p.video.textTracks.length, 2, "the same track is used again");
        assert.deepEqual(shown(), ["Hidden"]);
    });

    test("subtitles still show in the small window after the player in it was replaced in " + rel, () => {
        const p = applePip(rel);
        const shown = (v) => v.textTracks.filter((t) => t.mode === "showing").flatMap((t) => t.cues.map((c) => c.text));
        p.ctx.toggleWebKitPip(p.video);
        const next = { ...p.video, textTracks: [], __cjPipTrack: undefined, webkitPresentationMode: "inline" };
        p.ctx.toggleWebKitPip(next);
        assert.deepEqual(shown(next), ["First line"]);
        assert.equal(p.watchers.length, 1);
        p.page.text = "Second line";
        p.change();
        assert.deepEqual(shown(next), ["Second line"]);
        p.ctx.toggleWebKitPip(next);
        assert.equal(p.watchers.length, 0);
    });

    test("the system small window opens only for a playing video and always closes in " + rel, () => {
        const { ctx, video } = applePip(rel);
        assert.equal(ctx.mayTogglePip(video), true);
        for (const off of [{ paused: true }, { ended: true }, { readyState: 0 }, { error: {} }]) {
            assert.equal(ctx.mayTogglePip({ ...video, ...off }), false);
            assert.equal(ctx.mayTogglePip({ ...video, ...off, webkitPresentationMode: "picture-in-picture" }), true);
        }
        const src = read(rel);
        assert.ok(src.includes("if (vid && mayTogglePip(vid)) {"));
        assert.ok(src.includes("if (!mayTogglePip(this)) {"));
    });
}

test("the iPhone player keeps its small window through a reconnect and never thinks it is still open", () => {
    const src = read("ios/CineJoy/NativePlayerOverlayController.swift");
    const build = block(src, "private func buildAndPresentPlayer(");
    assert.ok(build.includes("tearDownPlayerResources(keepingView: pipPlayer != nil)"));
    assert.ok(build.includes("avPlayer.replaceCurrentItem(with: playerItem)"));
    const down = block(src, "private func tearDownPlayerResources(keepingView: Bool = false)");
    assert.ok(down.indexOf("if keepingView {") < down.indexOf("isPictureInPictureActive = false"));
    assert.ok(down.indexOf("isPictureInPictureActive = false") < down.indexOf("playerViewController = nil"));
});
