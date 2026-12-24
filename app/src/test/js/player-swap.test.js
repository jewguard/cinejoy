"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const FIRE_TV = "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt";
const COPIES = [
    "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt",
    FIRE_TV,
    "ios/CineJoy/CineJoyWebScripts.swift",
    "macos/CineJoy/DesktopWebScripts.swift",
    "windows/src/web_scripts.hpp"
];

function watchCode(rel) {
    const src = fs.readFileSync(path.join(repoRoot, rel), "utf8").replace(/\)CJJS\w+",\s*LR"CJJS\w+\(/g, "");
    const start = src.indexOf("boundParentMo = new MutationObserver(function() {");
    const loop = src.indexOf("for (var up = vid.parentElement; up; up = up.parentElement) {", start);
    assert.ok(start > 0 && loop > start, "player watch code in " + rel);
    return src.slice(start, src.indexOf("}", src.indexOf(");", loop)) + 1);
}

function node(name, parent) {
    const n = { name, parentElement: parent || null, kids: [] };
    if (parent) parent.kids.push(n);
    n.contains = (other) => {
        for (let up = other; up; up = up.parentElement) if (up === n) return true;
        return false;
    };
    return n;
}

function world(rel) {
    const html = node("html");
    const body = node("body", html);
    const main = node("main", body);
    const root = node("player-root", main);
    const stage = node("stage", root);
    const vid = node("video", stage);
    const watched = new Map();
    const calls = [];
    const say = (name) => () => { calls.push(name); };
    const ctx = {
        vid,
        document: { body, contains: html.contains },
        location: { pathname: "/watch/tv/1/2" },
        state: {},
        boundParentMo: null,
        MutationObserver: class {
            constructor(fn) { this.fn = fn; }
            observe(target, options) { watched.set(target, { fn: this.fn, options }); }
        },
        isWatchRoute: () => true,
        detachVideoObserver: say("detach"),
        reportVideoPlaying: (playing) => calls.push("playing " + playing),
        resetHudAutoHide: say("controls"),
        syncWatchPageState() {
            if (!html.contains(vid)) calls.push("detach");
            calls.push("refresh");
        },
        scheduleImmediateRefresh: say("refresh"),
        syncBodyObserver: say("observer")
    };
    vm.createContext(ctx);
    vm.runInContext((rel === FIRE_TV ? "state." : "") + watchCode(rel), ctx);
    const remove = (n) => {
        const parent = n.parentElement;
        n.parentElement = null;
        const hit = watched.get(parent);
        if (hit) hit.fn();
    };
    return { calls, watched, main, root, stage, vid, remove, add: (parent) => { node("div", parent); const hit = watched.get(parent); if (hit) hit.fn(); } };
}

for (const rel of COPIES) {
    test("a player that is swapped out as a whole is let go and the new one is picked up in " + rel, () => {
        for (const part of ["vid", "stage", "root", "main"]) {
            const w = world(rel);
            w.remove(w[part]);
            assert.ok(w.calls.includes("detach"), part);
            assert.ok(w.calls.includes("refresh"), part);
        }
    });

    test("other changes around the player do nothing, and nothing is watched deeper than needed in " + rel, () => {
        const w = world(rel);
        w.add(w.root);
        w.add(w.main);
        assert.deepEqual(w.calls, []);
        for (const { options } of w.watched.values()) {
            assert.equal(options.childList, true);
            assert.ok(!options.subtree);
        }
    });
}

test("Fire TV shows the controls again and stops counting the old player as playing", () => {
    const w = world(FIRE_TV);
    w.remove(w.root);
    assert.deepEqual(w.calls, ["playing false", "controls", "detach", "refresh", "observer"]);
    const src = fs.readFileSync(path.join(repoRoot, FIRE_TV), "utf8");
    const detach = src.slice(src.indexOf("function detachBoundVideo() {"), src.indexOf("function bindVideoPlaybackEvents(vid) {"));
    assert.ok(detach.includes("state.boundParentMo.disconnect();"));
    assert.match(src, /function syncWatchPageState\(\) \{\s*if \(state\.boundVideoRef && \(!document\.body \|\| !document\.body\.contains\(state\.boundVideoRef\)\)\) \{\s*detachBoundVideo\(\);/);
});
