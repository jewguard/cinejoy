"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const FIRESTICK = "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt";
const APPS = [
    "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt",
    "ios/CineJoy/CineJoyWebScripts.swift",
    "macos/CineJoy/DesktopWebScripts.swift",
    "windows/src/web_scripts.hpp"
];

function read(rel) {
    return fs.readFileSync(path.join(repoRoot, rel), "utf8");
}

function jsFunction(src, name) {
    const start = src.indexOf("function " + name + "(");
    assert.ok(start >= 0, name + " missing");
    let depth = 0;
    for (let i = src.indexOf("{", start); i < src.length; i++) {
        if (src[i] === "{") depth++;
        if (src[i] === "}") {
            depth--;
            if (depth === 0) return src.slice(start, i + 1);
        }
    }
    assert.fail(name + " has no end");
}

function historyContext(rel) {
    const ctx = { location: { pathname: "/" }, immediate: 0, debounced: 0 };
    ctx.scheduleImmediateRefresh = () => { ctx.immediate++; };
    ctx.scheduleDebouncedRefresh = () => { ctx.debounced++; };
    ctx.scheduleRefresh = ctx.scheduleDebouncedRefresh;
    vm.createContext(ctx);
    vm.runInContext("var lastRoutePath = location.pathname;\n" + jsFunction(read(rel), "onHistoryChange"), ctx);
    return ctx;
}

for (const rel of APPS) {
    test("a new page refreshes at once and the same page waits in " + rel.split("/")[0] + " " + path.basename(rel), () => {
        const ctx = historyContext(rel);
        for (let i = 0; i < 20; i++) ctx.onHistoryChange();
        assert.equal(ctx.immediate, 0);
        assert.equal(ctx.debounced, 20);
        ctx.location.pathname = "/watch/movie/1";
        ctx.onHistoryChange();
        assert.equal(ctx.immediate, 1);
        ctx.onHistoryChange();
        assert.equal(ctx.immediate, 1);
    });
}

function prescanContext() {
    const src = read(FIRESTICK);
    const ctx = { now: 10000, scans: [], timers: [], watch: false, document: { hidden: false }, state: { prescanTimer: null, lastMoveAt: 0, lastPrescanAt: 0 } };
    ctx.Date = { now: () => ctx.now };
    ctx.isWatchRoute = () => ctx.watch;
    ctx.scanElements = (mode) => { ctx.scans.push(mode); };
    ctx.setTimeout = (fn, ms) => { ctx.timers.push({ fn, ms }); return ctx.timers.length; };
    vm.createContext(ctx);
    const consts = src.match(/var PRESCAN_\w+ = \d+;/g);
    assert.equal(consts.length, 3);
    vm.runInContext(consts.join("\n") + "\n" + jsFunction(src, "runPrescan") + "\n" + jsFunction(src, "schedulePrescan"), ctx);
    return ctx;
}

test("the next remote press is prepared only while the remote is in use", () => {
    const ctx = prescanContext();
    ctx.schedulePrescan();
    assert.equal(ctx.timers.length, 0, "nothing runs before the first press");
    ctx.state.lastMoveAt = ctx.now;
    ctx.schedulePrescan();
    ctx.schedulePrescan();
    assert.equal(ctx.timers.length, 1, "only one is waiting at a time");
    ctx.timers[0].fn();
    assert.deepEqual(ctx.scans, ["layout"]);
    ctx.now += 5000;
    ctx.schedulePrescan();
    assert.equal(ctx.timers.length, 1, "a resting remote costs nothing");
});

test("preparing the next press never runs during playback or in the background", () => {
    const ctx = prescanContext();
    ctx.state.lastMoveAt = ctx.now;
    ctx.schedulePrescan();
    ctx.watch = true;
    ctx.timers[0].fn();
    ctx.watch = false;
    ctx.schedulePrescan();
    ctx.document.hidden = true;
    ctx.timers[1].fn();
    assert.equal(ctx.scans.length, 0);
});

test("a busy page cannot make it run more than five times a second", () => {
    const ctx = prescanContext();
    ctx.state.lastMoveAt = ctx.now;
    ctx.schedulePrescan();
    ctx.timers[0].fn();
    ctx.now += 10;
    ctx.schedulePrescan();
    assert.equal(ctx.timers[1].ms, 190);
});

test("elements off the screen are skipped before their style is read", () => {
    const src = jsFunction(read(FIRESTICK), "getVisibleElementRect");
    assert.ok(src.indexOf("getBoundingClientRect") >= 0);
    assert.ok(src.indexOf("getBoundingClientRect") < src.indexOf("getComputedStyle"), "the position is checked first");
});
