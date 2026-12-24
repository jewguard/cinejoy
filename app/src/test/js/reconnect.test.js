"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const COPIES = [
    "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt",
    "ios/CineJoy/CineJoyWebScripts.swift",
    "macos/CineJoy/DesktopWebScripts.swift",
    "windows/src/web_scripts.hpp"
];

function source(rel) {
    return fs.readFileSync(path.join(repoRoot, rel), "utf8").replace(/\)CJJS\w+",\s*LR"CJJS\w+\(/g, "");
}

function block(rel) {
    const src = source(rel);
    const start = src.indexOf("window.__cinejoyAttachVideoStallRecovery = function");
    const end = src.indexOf("var manifestExtRe", start);
    assert.ok(start >= 0 && end > start, "reconnect block missing in " + rel);
    return src.slice(start, end) + "\nwindow.__test = { trackFetch: trackFetch, netStart: netStart, netEnd: netEnd, isLoadMethod: isLoadMethod };";
}

function element(tag) {
    return {
        tagName: tag,
        id: "",
        style: {},
        attrs: {},
        kids: [],
        parentNode: null,
        textContent: "",
        setAttribute(name, value) { this.attrs[name] = value; },
        appendChild(kid) {
            if (kid.parentNode) {
                kid.parentNode.removeChild(kid);
            }
            kid.parentNode = this;
            this.kids.push(kid);
        },
        removeChild(kid) {
            this.kids = this.kids.filter((k) => k !== kid);
            kid.parentNode = null;
        },
        contains: () => true
    };
}

function makeWorld(rel, opts = {}) {
    let now = 1000000;
    let nextId = 1;
    const timers = [];
    const store = opts.store || {};
    const world = { reloads: 0, probes: [], store, probeOk: true };
    const body = element("BODY");
    const video = {
        tagName: "VIDEO",
        currentTime: 600,
        duration: 5400,
        paused: false,
        ended: false,
        seeking: false,
        error: null,
        readyState: 4,
        currentSrc: "blob:https://cinejoy.pk/1",
        buffered: { length: 0 },
        played: { length: opts.neverPlayed ? 0 : 1 },
        textTracks: [
            { language: "en", label: "English", mode: "disabled" },
            { language: "fr", label: "French", mode: "showing" }
        ],
        plays: 0,
        listeners: {},
        addEventListener(type, fn) { (this.listeners[type] = this.listeners[type] || []).push(fn); },
        fire(type) { (this.listeners[type] || []).forEach((fn) => fn()); },
        play() { this.plays++; return Promise.resolve(); }
    };
    function add(fn, ms, every) {
        const id = nextId++;
        timers.push({ id, fn, at: now + ms, every: every ? ms : 0 });
        return id;
    }
    function drop(id) {
        const i = timers.findIndex((t) => t.id === id);
        if (i >= 0) {
            timers.splice(i, 1);
        }
    }
    const document = {
        body,
        fullscreenElement: null,
        createElement: (tag) => element(tag.toUpperCase()),
        getElementById(id) {
            const hosts = [body, document.fullscreenElement].filter(Boolean);
            for (const host of hosts) {
                const hit = host.kids && host.kids.find((k) => k.id === id);
                if (hit) {
                    return hit;
                }
            }
            return null;
        },
        querySelectorAll: () => [video],
        querySelector: () => video
    };
    const location = {
        pathname: opts.path || "/watch/movie/1",
        origin: "https://cinejoy.pk",
        reload() { world.reloads++; }
    };
    const navigator = { onLine: true };
    const window = {
        addEventListener() {},
        sessionStorage: {
            getItem: (k) => (k in store ? store[k] : null),
            setItem: (k, v) => { store[k] = String(v); },
            removeItem: (k) => { delete store[k]; }
        },
        fetch(url, init) {
            world.probes.push({ url, init });
            return { then(ok, bad) { (world.probeOk ? ok : bad)(); } };
        }
    };
    const ctx = {
        window, document, location, navigator, Math, JSON, isFinite, String,
        AbortController,
        Date: { now: () => now },
        setTimeout: (fn, ms) => add(fn, ms, false),
        clearTimeout: drop,
        setInterval: (fn, ms) => add(fn, ms, true),
        clearInterval: drop
    };
    vm.createContext(ctx);
    vm.runInContext(block(rel), ctx);
    window.__cinejoyAttachVideoStallRecovery(video);
    world.run = (ms) => {
        const end = now + ms;
        for (;;) {
            const next = timers.filter((t) => t.at <= end).sort((a, b) => a.at - b.at)[0];
            if (!next) {
                break;
            }
            now = Math.max(now, next.at);
            if (next.every) {
                next.at = now + next.every;
            } else {
                drop(next.id);
            }
            next.fn();
        }
        now = end;
    };
    world.note = () => document.getElementById("cinejoy-reconnect");
    world.freeze = () => {
        video.readyState = 2;
        video.fire("waiting");
    };
    return Object.assign(world, { video, document, navigator, location, api: window.__test, body });
}

for (const rel of COPIES) {
    test("a short wait shows nothing, a long one shows reconnecting, playing hides it in " + rel, () => {
        const w = makeWorld(rel);
        w.freeze();
        w.run(3000);
        assert.equal(w.note(), null);
        w.run(2000);
        assert.equal(w.note().textContent, "Reconnecting...");
        assert.equal(w.note().attrs.role, "status");
        w.video.readyState = 4;
        w.video.fire("playing");
        assert.equal(w.note(), null);
        w.run(60000);
        assert.equal(w.reloads, 0);
    });

    test("no connection says so at once and never reloads in " + rel, () => {
        const w = makeWorld(rel);
        w.navigator.onLine = false;
        w.freeze();
        w.run(1000);
        assert.equal(w.note().textContent, "No connection. Reconnecting...");
        w.run(600000);
        assert.equal(w.reloads, 0);
        assert.equal(w.probes.length, 0);
    });

    test("the message sits inside the fullscreen player in " + rel, () => {
        const w = makeWorld(rel);
        const full = element("DIV");
        w.document.fullscreenElement = full;
        w.freeze();
        w.run(5000);
        assert.equal(w.note().parentNode, full);
    });

    test("a dead player is reloaded at the same place with its subtitle in " + rel, () => {
        const w = makeWorld(rel);
        w.freeze();
        w.run(19000);
        assert.equal(w.reloads, 0);
        w.run(2000);
        assert.equal(w.reloads, 1);
        const saved = JSON.parse(w.store.__cj_player_revive);
        assert.equal(Math.floor(saved.time), 600);
        assert.equal(saved.path, "/watch/movie/1");
        assert.deepEqual(saved.sub, { lang: "fr", label: "French" });
    });

    test("a player still loading or waiting for its own retry is left alone in " + rel, () => {
        const busy = makeWorld(rel);
        busy.freeze();
        for (let i = 0; i < 20; i++) {
            busy.api.netStart();
            busy.run(5000);
            busy.api.netEnd(0);
            busy.run(1000);
        }
        assert.equal(busy.reloads, 0);
        const slow = makeWorld(rel);
        slow.freeze();
        slow.api.netStart();
        slow.run(50000);
        assert.equal(slow.reloads, 0);
        const answered = makeWorld(rel);
        answered.freeze();
        answered.run(5000);
        answered.api.trackFetch({ then(ok) { ok(); } });
        answered.run(40000);
        assert.equal(answered.reloads, 0);
        answered.run(10000);
        assert.equal(answered.reloads, 1);
    });

    test("a page that keeps saving its place does not hold back the rescue in " + rel, () => {
        const src = source(rel);
        const at = src.indexOf("window.fetch = function(input, init) {");
        const hook = src.slice(at, src.indexOf("};", at) + 2);
        const w = makeWorld(rel);
        const done = { then(ok) { ok(); } };
        const ctx = { window: {}, routeFetch: () => done, trackFetch: w.api.trackFetch, isLoadMethod: w.api.isLoadMethod };
        vm.runInNewContext(hook, ctx);
        w.freeze();
        for (let i = 0; i < 5 && !w.reloads; i++) {
            ctx.window.fetch("https://cinejoy.pk/place", { method: "POST" });
            ctx.window.fetch({ url: "https://cinejoy.pk/place", method: "put" });
            w.run(5000);
        }
        assert.equal(w.reloads, 1);
        for (const [method, counts] of [["", true], [undefined, true], ["get", true], ["HEAD", true], ["POST", false], ["DELETE", false]]) {
            assert.equal(w.api.isLoadMethod(method), counts, String(method));
        }
        assert.match(src, /if \(isLoadMethod\(this\._cjMethod\)\) \{\s*this\._cjCounted = true;\s*netStart\(\);/);
    });

    test("a page that asks for something now and then still gets its rescue after two minutes in " + rel, () => {
        const w = makeWorld(rel);
        w.api.trackFetch({ then(ok) { ok(); } });
        w.freeze();
        for (let i = 0; i < 5; i++) {
            w.run(20000);
            w.api.trackFetch({ then(ok) { ok(); } });
        }
        assert.equal(w.reloads, 0);
        w.run(40000);
        assert.equal(w.reloads, 1);
    });

    test("a plain video file that stops loading is rescued too, a slow one is left alone in " + rel, () => {
        const dead = makeWorld(rel);
        dead.video.currentSrc = "https://cinejoy.pk/movie.mp4";
        dead.freeze();
        dead.run(44000);
        assert.equal(dead.reloads, 0);
        dead.run(3000);
        assert.equal(dead.reloads, 1);
        const slow = makeWorld(rel);
        slow.video.currentSrc = "https://cinejoy.pk/movie.mp4";
        slow.freeze();
        for (let i = 0; i < 10; i++) {
            slow.run(30000);
            slow.video.fire("progress");
        }
        assert.equal(slow.reloads, 0);
        slow.run(46000);
        assert.equal(slow.reloads, 1);
    });

    test("no reload before the video ever played, while paused, on other pages or without the site in " + rel, () => {
        const fresh = makeWorld(rel, { neverPlayed: true });
        fresh.video.readyState = 1;
        fresh.video.fire("waiting");
        fresh.run(120000);
        assert.equal(fresh.reloads, 0);
        const paused = makeWorld(rel);
        paused.freeze();
        paused.run(5000);
        paused.video.paused = true;
        paused.video.fire("pause");
        assert.equal(paused.note(), null);
        paused.run(120000);
        assert.equal(paused.reloads, 0);
        const home = makeWorld(rel, { path: "/" });
        home.freeze();
        home.run(120000);
        assert.equal(home.note(), null);
        assert.equal(home.reloads, 0);
        const cut = makeWorld(rel);
        cut.probeOk = false;
        cut.freeze();
        cut.run(120000);
        assert.ok(cut.probes.length > 1);
        assert.equal(cut.reloads, 0);
    });

    test("reloads stop after two in five minutes in " + rel, () => {
        const store = {};
        let reloads = 0;
        for (let i = 0; i < 4; i++) {
            const w = makeWorld(rel, { store });
            w.freeze();
            w.run(i === 0 ? 25000 : 65000);
            reloads += Math.min(1, w.reloads);
        }
        assert.ok(reloads >= 1 && reloads <= 2, "got " + reloads);
        assert.ok(JSON.parse(store.__cj_revive_count).count <= 2);
    });

    test("the page comes back at the same second with the same subtitle in " + rel, () => {
        const store = {
            __cj_player_revive: JSON.stringify({ path: "/watch/movie/1", time: 1234, at: 1000000, sub: { lang: "en", label: "English" } })
        };
        const w = makeWorld(rel, { store });
        w.video.currentTime = 0;
        w.video.textTracks[1].mode = "disabled";
        w.run(500);
        assert.equal(w.video.currentTime, 1234);
        assert.equal(w.video.textTracks[0].mode, "showing");
        assert.equal(w.video.plays, 1);
        assert.equal(store.__cj_player_revive, undefined);
    });

    test("a subtitle track that loads late is still switched back on in " + rel, () => {
        const store = {
            __cj_player_revive: JSON.stringify({ path: "/watch/movie/1", time: 1234, at: 1000000, sub: { lang: "fr", label: "French" } })
        };
        const w = makeWorld(rel, { store });
        const late = w.video.textTracks.pop();
        late.mode = "disabled";
        w.run(3000);
        assert.equal(w.video.currentTime, 1234);
        w.video.currentTime = 1237;
        w.video.textTracks.push(late);
        w.run(500);
        assert.equal(late.mode, "showing");
        assert.equal(w.video.currentTime, 1237);
        assert.equal(w.video.plays, 1);
        late.mode = "disabled";
        w.run(5000);
        assert.equal(late.mode, "disabled");
    });

    test("an old or foreign saved place is ignored in " + rel, () => {
        for (const saved of [
            { path: "/watch/movie/2", time: 1234, at: 1000000 },
            { path: "/watch/movie/1", time: 1234, at: 1 },
            { path: "/watch/movie/1", time: 0, at: 1000000 }
        ]) {
            const store = { __cj_player_revive: JSON.stringify(saved) };
            const w = makeWorld(rel, { store });
            w.run(5000);
            assert.equal(w.video.currentTime, 600);
            assert.equal(w.video.plays, 0);
        }
    });

    test("every fetch and request is counted in " + rel, () => {
        const src = source(rel);
        assert.ok(src.includes("return trackFetch(routeFetch(input, init));"));
        assert.ok(src.includes('this.addEventListener("loadend", function() { endCount(this); });'));
    });
}
