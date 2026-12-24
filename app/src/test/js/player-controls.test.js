"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const FILES = [
    "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt",
    "ios/CineJoy/CineJoyWebScripts.swift"
];

function hud(rel) {
    const src = fs.readFileSync(path.join(repoRoot, rel), "utf8");
    const start = src.indexOf("function clearTimer() {");
    const end = src.indexOf("\n    }\n", src.indexOf("function setFingerDown(down) {")) + 7;
    assert.ok(start > 0 && end > start, "control hide code in " + rel);
    const timers = [];
    const classes = new Set();
    const ctx = {
        HUD_AUTO_HIDE_MS: 3000,
        HUD_HIDDEN_CLASS: "hidden",
        hudTimer: null,
        fingerDown: false,
        isWatchRoute: () => true,
        hasActiveDialog: () => false,
        isVideoActivelyPlayable: () => true,
        markHudChrome: () => {},
        document: {
            querySelector: () => ({ paused: false }),
            documentElement: { classList: { add: (c) => classes.add(c), remove: (c) => classes.delete(c), contains: (c) => classes.has(c) } }
        },
        setTimeout: (fn, ms) => { timers.push({ fn, ms, on: true }); return timers.length; },
        clearTimeout: (id) => { if (timers[id - 1]) timers[id - 1].on = false; }
    };
    vm.createContext(ctx);
    vm.runInContext(src.slice(start, end), ctx);
    const fire = () => timers.filter((t) => t.on).forEach((t) => { t.on = false; t.fn(); });
    return { ctx, classes, fire, src };
}

for (const rel of FILES) {
    test("player controls stay up while a finger drags the seek bar in " + rel, () => {
        const h = hud(rel);
        h.ctx.scheduleHide();
        h.ctx.setFingerDown(true);
        h.fire();
        assert.equal(h.classes.has("hidden"), false);
        h.ctx.scheduleHide();
        h.fire();
        assert.equal(h.classes.has("hidden"), false);
        h.ctx.setFingerDown(false);
        h.fire();
        assert.equal(h.classes.has("hidden"), true);
    });

    test("lifting a finger does not bring back or rearm hidden controls in " + rel, () => {
        const h = hud(rel);
        h.classes.add("hidden");
        h.ctx.setFingerDown(true);
        h.ctx.setFingerDown(false);
        assert.equal(h.ctx.hudTimer, null);
        assert.equal(h.classes.has("hidden"), true);
    });

    test("touch listeners never block scrolling in " + rel, () => {
        const src = hud(rel).src;
        for (const type of ["touchstart", "touchend", "touchcancel"]) {
            const line = src.split("\n").find((l) => l.includes("addEventListener(\"" + type + "\"") && l.includes("setFingerDown"));
            assert.ok(line && line.includes("passive: true"), type);
        }
    });
}

for (const rel of FILES) {
    test("closing a menu during playback still lets the player controls hide in " + rel, () => {
        const h = hud(rel);
        let open = true;
        h.ctx.hasActiveDialog = () => open;
        h.ctx.setFingerDown(true);
        h.ctx.setFingerDown(false);
        h.ctx.scheduleHide();
        h.fire();
        h.fire();
        assert.equal(h.classes.has("hidden"), false, "never under an open menu");
        open = false;
        h.fire();
        assert.equal(h.classes.has("hidden"), true);
    });
}

test("closing a menu during playback still lets the Fire TV controls hide", () => {
    const src = fs.readFileSync(path.join(repoRoot, "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt"), "utf8");
    const start = src.indexOf("function clearHudAutoHideTimer() {");
    const end = src.indexOf("function showPlayerControls(shouldScheduleHide) {");
    assert.ok(start > 0 && end > start);
    const timers = [];
    const classes = new Set();
    let menu = {};
    const video = { paused: false };
    const ctx = {
        HUD_AUTO_HIDE_MS: 3000,
        HUD_HIDDEN_CLASS: "hidden",
        state: { hudAutoHideTimer: null, hudHidden: false, currentElement: null },
        window: { innerWidth: 1280, innerHeight: 720 },
        document: { activeElement: null, documentElement: { classList: { add: (c) => classes.add(c) } } },
        clearHudWakeTimers() {},
        isWatchRoute: () => true,
        findActiveOverlay: () => menu,
        findActiveVideo: () => video,
        isVideoActivelyPlayable: () => true,
        isNearPlaybackEnd: () => false,
        findEndOfPlaybackCta: () => null,
        markPlayerControlContainers() {},
        clearFocusClass() {},
        disconnectObserver() {},
        setTimeout: (fn, ms) => { timers.push({ fn, ms, on: true }); return timers.length; },
        clearTimeout: (id) => { if (timers[id - 1]) timers[id - 1].on = false; }
    };
    vm.createContext(ctx);
    vm.runInContext(src.slice(start, end), ctx);
    const fire = () => timers.filter((t) => t.on).forEach((t) => { t.on = false; t.fn(); });
    ctx.scheduleHudAutoHide();
    fire();
    fire();
    assert.equal(classes.has("hidden"), false, "never under an open menu");
    menu = null;
    fire();
    assert.equal(classes.has("hidden"), true);
    menu = {};
    video.paused = true;
    timers.length = 0;
    ctx.scheduleHudAutoHide();
    assert.equal(timers.length, 0, "a paused video keeps its controls and costs nothing");
});
