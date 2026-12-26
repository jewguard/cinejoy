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

function stallBlock(rel) {
    const src = fs.readFileSync(path.join(repoRoot, rel), "utf8").replace(/\)CJJS\d+",\s*LR"CJJS\d+\(/g, "");
    const start = src.indexOf("window.__cinejoyAttachVideoStallRecovery = function");
    const end = src.indexOf("var manifestExtRe", start);
    assert.ok(start >= 0 && end > start, "stall block missing in " + rel);
    return src.slice(start, end);
}

function makeWorld(rel) {
    const timers = [];
    let nextId = 1;
    const winListeners = {};
    const video = {
        currentTime: 100,
        paused: false,
        ended: false,
        seeking: false,
        readyState: 2,
        buffered: { length: 0 },
        plays: 0,
        listeners: {},
        addEventListener(type, fn) {
            (this.listeners[type] = this.listeners[type] || []).push(fn);
        },
        fire(type) {
            (this.listeners[type] || []).forEach((fn) => fn());
        },
        play() {
            this.plays++;
            return Promise.resolve();
        }
    };
    const window = {
        sessionStorage: { getItem: () => null, setItem() {}, removeItem() {} },
        addEventListener(type, fn) {
            (winListeners[type] = winListeners[type] || []).push(fn);
        }
    };
    const ctx = {
        window,
        document: {
            body: { contains: () => true },
            querySelectorAll: () => [video],
            querySelector: () => null,
            getElementById: () => null
        },
        location: { pathname: "/", origin: "https://cinejoy.pk" },
        navigator: { onLine: true },
        setInterval: () => 1,
        clearInterval() {},
        Date,
        JSON,
        setTimeout(fn, ms) {
            const id = nextId++;
            timers.push({ id, fn, ms });
            return id;
        },
        clearTimeout(id) {
            const i = timers.findIndex((t) => t.id === id);
            if (i >= 0) {
                timers.splice(i, 1);
            }
        },
        Math,
        isFinite
    };
    vm.createContext(ctx);
    vm.runInContext(stallBlock(rel), ctx);
    ctx.window.__cinejoyAttachVideoStallRecovery(video);
    function runTimers() {
        const delays = [];
        while (timers.length) {
            timers.sort((a, b) => a.ms - b.ms);
            const t = timers.shift();
            delays.push(t.ms);
            t.fn();
        }
        return delays;
    }
    function fireWindow(type) {
        (winListeners[type] || []).forEach((fn) => fn());
    }
    return { video, timers, runTimers, fireWindow, winListeners };
}

for (const rel of COPIES) {
    test("a long wifi drop keeps nudging past three tries and then slows down in " + rel, () => {
        const w = makeWorld(rel);
        const stallDelays = [];
        for (let i = 0; i < 20; i++) {
            w.video.fire("waiting");
            w.runTimers().filter((ms) => ms !== 1500).forEach((ms) => stallDelays.push(ms));
        }
        assert.equal(w.video.plays, 12, "twelve tries in a long freeze");
        assert.deepEqual(stallDelays.slice(0, 3), [2500, 2500, 2500]);
        assert.ok(stallDelays.slice(3).every((ms) => ms === 10000), "later tries wait 10 seconds");
        assert.ok(w.video.currentTime < 100 + 12 * 0.05 + 0.001, "nudges stay tiny");
    });

    test("coming back online restarts a frozen video in " + rel, () => {
        const w = makeWorld(rel);
        for (let i = 0; i < 20; i++) {
            w.video.fire("waiting");
            w.runTimers();
        }
        const before = w.video.plays;
        w.video.fire("waiting");
        assert.equal(w.timers.length, 0, "no more tries after the cap");
        w.fireWindow("online");
        assert.ok(w.timers.length > 0, "online schedules a try");
        w.runTimers();
        assert.equal(w.video.plays, before + 1);
    });

    test("coming back online leaves a paused or playing video alone in " + rel, () => {
        const w = makeWorld(rel);
        w.video.paused = true;
        w.fireWindow("online");
        assert.equal(w.timers.length, 0);
        w.video.paused = false;
        w.video.readyState = 4;
        w.fireWindow("online");
        assert.equal(w.timers.length, 0);
        assert.equal(w.video.plays, 0);
    });

    test("real progress after a reconnect resets the tries in " + rel, () => {
        const w = makeWorld(rel);
        for (let i = 0; i < 4; i++) {
            w.video.fire("waiting");
            w.runTimers();
        }
        w.video.currentTime += 5;
        w.video.fire("timeupdate");
        w.video.fire("waiting");
        const delays = w.runTimers().filter((ms) => ms !== 1500);
        assert.deepEqual(delays, [2500]);
    });
}

for (const rel of ["ios/CineJoy/CineJoyWebScripts.swift", "macos/CineJoy/DesktopWebScripts.swift"]) {
    test("a movie whose first picture comes a moment after zero can start by itself in " + rel, () => {
        const w = makeWorld(rel);
        Object.assign(w.video, { currentTime: 0, paused: true, readyState: 1 });
        w.video.fire("loadedmetadata");
        w.runTimers();
        assert.equal(w.video.currentTime, 0, "nothing is loaded yet");
        w.video.buffered = { length: 1, start: () => 0.125, end: () => 12 };
        w.video.fire("progress");
        w.video.fire("progress");
        assert.equal(w.timers.length, 1);
        w.runTimers();
        assert.ok(Math.abs(w.video.currentTime - 0.175) < 0.001);
        assert.equal(w.video.plays, 0, "the page decides if it plays");
    });

    test("a movie the person paused stays where it is in " + rel, () => {
        const w = makeWorld(rel);
        Object.assign(w.video, { currentTime: 100, paused: true, readyState: 4, buffered: { length: 2, start: (i) => [90, 101][i], end: (i) => [100.5, 130][i] } });
        ["progress", "stalled", "loadedmetadata"].forEach((name) => w.video.fire(name));
        w.runTimers();
        assert.equal(w.video.currentTime, 100);
        assert.equal(w.video.plays, 0);
    });
}
