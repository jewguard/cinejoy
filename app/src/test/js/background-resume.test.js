"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const COPIES = [
    "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt",
    "ios/CineJoy/CineJoyWebScripts.swift"
];

function piece(src, name) {
    const start = src.indexOf("window." + name + " = function");
    assert.ok(start >= 0, name);
    return src.slice(start, src.indexOf("\n    };\n", start) + 7);
}

function makeVideo(time, paused) {
    return {
        currentTime: time,
        duration: 5400,
        paused,
        readyState: 4,
        plays: 0,
        listeners: [],
        addEventListener(type, fn) { this.listeners.push(fn); },
        pause() { this.paused = true; },
        play() { this.paused = false; this.plays++; this.listeners.splice(0).forEach((fn) => fn.call(this)); return Promise.resolve(); },
        removeAttribute() {},
        load() { this.currentTime = 0; this.readyState = 0; }
    };
}

function makeWorld(rel, store, video) {
    const src = fs.readFileSync(path.join(repoRoot, rel), "utf8");
    const world = { reloads: 0, ticks: [] };
    const window = {};
    const helper = src.slice(src.indexOf("function pausedByPerson(v)"), src.indexOf("window.__cinejoyReleaseMedia = function"));
    vm.runInNewContext(helper + ["__cinejoyReleaseMedia", "__cinejoyClampResumeTime", "__cinejoyResumeMedia"].map((n) => piece(src, n)).join("\n"), {
        window,
        document: { querySelectorAll: () => [video], querySelector: () => video },
        location: { pathname: "/watch/movie/1", reload() { world.reloads++; } },
        sessionStorage: {
            getItem: (k) => (k in store ? store[k] : null),
            setItem: (k, v) => { store[k] = v; },
            removeItem: (k) => { delete store[k]; }
        },
        detachFitObserver() {},
        lastPostedFitMode: "",
        setInterval(fn) { world.ticks.push(fn); return world.ticks.length; },
        clearInterval() { world.ticks.length = 0; },
        JSON, Math, Date, Number, isFinite, isNaN
    });
    return Object.assign(world, { window });
}

for (const rel of COPIES) {
    test("leaving twice before the video loads keeps the first saved place in " + rel, () => {
        const store = {};
        const video = makeVideo(1500, false);
        const first = makeWorld(rel, store, video);
        first.window.__cinejoyReleaseMedia(false);
        first.window.__cinejoyReleaseMedia(true);
        first.window.__cinejoyResumeMedia();
        assert.equal(first.reloads, 1);
        const loading = makeVideo(0, true);
        loading.readyState = 0;
        const second = makeWorld(rel, store, loading);
        second.window.__cinejoyResumeMedia();
        second.window.__cinejoyReleaseMedia(true);
        assert.equal(JSON.parse(store.__cj_bg_resume).time, 1500);
        second.window.__cinejoyResumeMedia();
        const back = makeVideo(0, true);
        const third = makeWorld(rel, store, back);
        third.window.__cinejoyResumeMedia();
        third.ticks[0]();
        assert.equal(back.currentTime, 1500);
        assert.equal(back.plays, 1);
    });

    test("a video paused by the person stays paused after coming back in " + rel, () => {
        const store = {};
        const video = makeVideo(900, true);
        const w = makeWorld(rel, store, video);
        w.window.__cinejoyReleaseMedia(false);
        w.window.__cinejoyReleaseMedia(true);
        w.window.__cinejoyResumeMedia();
        const back = makeVideo(0, false);
        const again = makeWorld(rel, store, back);
        again.window.__cinejoyResumeMedia();
        again.ticks[0]();
        assert.equal(back.currentTime, 900);
        assert.equal(back.paused, true);
        assert.equal(back.plays, 0);
    });

    test("a video the system paused on the way out still counts as playing in " + rel, () => {
        for (const pausedAt of [0, Date.now() - 500]) {
            const store = {};
            const video = makeVideo(900, true);
            video.__cjPausedAt = pausedAt;
            makeWorld(rel, store, video).window.__cinejoyReleaseMedia(true);
            assert.equal(JSON.parse(store.__cj_bg_resume).paused, false);
        }
        const store = {};
        const video = makeVideo(900, true);
        video.__cjPausedAt = Date.now() - 60000;
        makeWorld(rel, store, video).window.__cinejoyReleaseMedia(true);
        assert.equal(JSON.parse(store.__cj_bg_resume).paused, true);
        assert.match(fs.readFileSync(path.join(repoRoot, rel), "utf8"), /ev\.target\.__cjPausedAt = document\.hidden \? 0 : Date\.now\(\);/);
    });

    test("a playing video continues after coming back in " + rel, () => {
        const store = {};
        const video = makeVideo(900, false);
        const w = makeWorld(rel, store, video);
        w.window.__cinejoyReleaseMedia(false);
        assert.equal(video.paused, true);
        w.window.__cinejoyReleaseMedia(true);
        assert.equal(JSON.parse(store.__cj_bg_resume).paused, false);
        const played = makeVideo(900, false);
        const p = makeWorld(rel, {}, played);
        p.window.__cinejoyReleaseMedia(false);
        played.play();
        played.pause();
        const s2 = {};
        const q = makeWorld(rel, s2, played);
        q.window.__cinejoyReleaseMedia(true);
        assert.equal(JSON.parse(s2.__cj_bg_resume).paused, true);
    });
}
