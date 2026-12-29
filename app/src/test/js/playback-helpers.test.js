"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");

const BLOCKS = {
    "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt": {
        "cj-endcard": ["var END_CTA_TEXT_RE = /^(?:next(?:\\s+episode)?|next\\s+ep\\.?|up\\s+next|play\\s+next(?:\\s+episode)?|watch\\s+next(?:\\s+episode)?|skip\\s+(?:credits|outro|to\\s+next(?:\\s+episode)?))(?:\\s|\\W|\\b)/i;", "function endCtaGroup(cta) {"],
    },
    "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt": {
        "cj-resume-clamp": ["window.__cinejoyClampResumeTime = function(savedSeconds, durationSeconds) {", "window.__cinejoyResumeMedia = function() {"],
    },
    "ios/CineJoy/CineJoyWebScripts.swift": {
        "cj-resume-clamp": ["window.__cinejoyClampResumeTime = function(savedSeconds, durationSeconds) {", "window.__cinejoyResumeMedia = function() {"],
    },
};

function extractBlock(relPath, name) {
    const src = fs.readFileSync(path.join(repoRoot, relPath), "utf8");
    const start = src.indexOf(BLOCKS[relPath][name][0]);
    const end = src.indexOf(BLOCKS[relPath][name][1], start);
    assert.ok(start >= 0 && end > start, name + " block missing in " + relPath);
    return src.slice(start, end);
}

function makeElement(opts) {
    const attrs = Object.assign({}, opts.attrs || {});
    return {
        nodeType: 1,
        tagName: opts.tag || "BUTTON",
        textContent: opts.text || "",
        className: opts.className || "",
        id: opts.id || "",
        disabled: !!opts.disabled,
        rect: opts.rect || { left: 900, top: 560, right: 1180, bottom: 620, width: 280, height: 60 },
        display: opts.display || "block",
        getAttribute(name) {
            return Object.prototype.hasOwnProperty.call(attrs, name) ? attrs[name] : null;
        },
        setAttribute(name, value) {
            attrs[name] = String(value);
        },
        getBoundingClientRect() {
            return this.rect;
        }
    };
}

function loadEndCard(nodes, video, overrides) {
    const classes = new Set();
    const calls = { shown: 0, hideCleared: 0 };
    const ctx = {
        window: {
            innerWidth: 1280,
            innerHeight: 720,
            getComputedStyle(el) {
                return { display: el.display };
            }
        },
        document: {
            documentElement: {
                clientWidth: 1280,
                clientHeight: 720,
                classList: {
                    contains: (c) => classes.has(c),
                    add: (c) => classes.add(c),
                    remove: (c) => classes.delete(c)
                }
            },
            querySelectorAll() {
                return nodes;
            }
        },
        state: { hudHidden: false, endCtaRevealed: null, cacheTime: 5 },
        HUD_HIDDEN_CLASS: "cinejoy-hud-hidden",
        isWatchRoute: () => true,
        findActiveVideo: () => video,
        showPlayerControls() {
            calls.shown++;
            ctx.state.hudHidden = false;
            classes.delete("cinejoy-hud-hidden");
        },
        clearHudAutoHideTimer() {
            calls.hideCleared++;
        }
    };
    Object.assign(ctx, overrides || {});
    vm.createContext(ctx);
    const code = extractBlock("app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt", "cj-endcard");
    vm.runInContext(code + "\nthis.__api = { isNearPlaybackEnd, isEndOfPlaybackCta, findEndOfPlaybackCta, activeEndOfPlaybackCta, revealEndOfPlaybackCta };", ctx);
    return { api: ctx.__api, ctx, classes, calls };
}

function video(currentTime, duration, ended) {
    return { currentTime, duration, ended: !!ended };
}

test("near-end threshold covers 50/89/90/95/100 percent and natural end", () => {
    const { api } = loadEndCard([], null);
    const d = 2700;
    assert.equal(api.isNearPlaybackEnd(video(d * 0.5, d)), false, "50%");
    assert.equal(api.isNearPlaybackEnd(video(d * 0.84, d)), false, "84%");
    assert.equal(api.isNearPlaybackEnd(video(d * 0.89, d)), true, "89%");
    assert.equal(api.isNearPlaybackEnd(video(d * 0.9, d)), true, "90%");
    assert.equal(api.isNearPlaybackEnd(video(d * 0.95, d)), true, "95%");
    assert.equal(api.isNearPlaybackEnd(video(d, d)), true, "100%");
    assert.equal(api.isNearPlaybackEnd(video(0, d, true)), true, "ended event");
    assert.equal(api.isNearPlaybackEnd(video(d - 100, d)), true, "last two minutes of a long film");
    assert.equal(api.isNearPlaybackEnd(video(100, NaN)), false, "unknown duration (live stream)");
    assert.equal(api.isNearPlaybackEnd(video(100, Infinity)), false, "infinite duration");
    assert.equal(api.isNearPlaybackEnd(null), false, "no video");
});

test("end-of-playback buttons are recognised and ordinary controls are not", () => {
    const { api } = loadEndCard([], null);
    const yes = [
        makeElement({ text: "Next Episode" }),
        makeElement({ text: "  Next  episode  S1 E4 " }),
        makeElement({ text: "Up Next" }),
        makeElement({ text: "Play next" }),
        makeElement({ text: "Skip Credits" }),
        makeElement({ text: "", attrs: { "aria-label": "Next episode" } }),
        makeElement({ text: "", className: "lp-next-episode-btn" }),
        makeElement({ tag: "DIV", attrs: { role: "button" }, text: "Watch next episode" }),
        makeElement({ tag: "A", text: "Next" })
    ];
    for (const el of yes) {
        assert.equal(api.isEndOfPlaybackCta(el), true, JSON.stringify(el.textContent || el.className));
    }
    const no = [
        makeElement({ text: "Play" }),
        makeElement({ text: "Pause" }),
        makeElement({ text: "Settings" }),
        makeElement({ text: "", attrs: { "aria-label": "Seek Video" } }),
        makeElement({ tag: "DIV", text: "Next Episode" }),
        makeElement({ text: "Next Episode", disabled: true }),
        makeElement({ text: "Nextflix originals" }),
        makeElement({ text: "", className: "context-menu" })
    ];
    for (const el of no) {
        assert.equal(api.isEndOfPlaybackCta(el), false, JSON.stringify(el.textContent || el.className));
    }
});

test("only an on-screen, laid-out button counts", () => {
    const off = makeElement({ text: "Next Episode", rect: { left: 0, top: 900, right: 200, bottom: 960, width: 200, height: 60 } });
    const none = makeElement({ text: "Next Episode", display: "none" });
    const tiny = makeElement({ text: "Next Episode", rect: { left: 0, top: 0, right: 4, bottom: 4, width: 4, height: 4 } });
    const good = makeElement({ text: "Next Episode" });
    assert.equal(loadEndCard([off, none, tiny], null).api.findEndOfPlaybackCta(), null);
    assert.equal(loadEndCard([off, none, tiny, good], null).api.findEndOfPlaybackCta(), good);
});

test("button is only active near the end of the video", () => {
    const btn = makeElement({ text: "Next Episode" });
    assert.equal(loadEndCard([btn], video(1000, 2700)).api.activeEndOfPlaybackCta(), null, "37% watched");
    assert.equal(loadEndCard([btn], video(2430, 2700)).api.activeEndOfPlaybackCta(), btn, "90% watched");
    assert.equal(loadEndCard([btn], video(2430, 2700), { isWatchRoute: () => false }).api.activeEndOfPlaybackCta(), null, "not on a watch page");
});

test("hidden player controls are shown again when the end button appears", () => {
    const btn = makeElement({ text: "Next Episode" });
    const vid = video(2430, 2700);
    const h = loadEndCard([btn], vid);
    h.ctx.state.hudHidden = true;
    h.classes.add("cinejoy-hud-hidden");
    assert.equal(h.api.revealEndOfPlaybackCta(vid), true);
    assert.equal(h.calls.shown, 1);
    assert.equal(h.ctx.state.hudHidden, false);
    assert.equal(h.classes.has("cinejoy-hud-hidden"), false);
    assert.equal(h.ctx.state.endCtaRevealed, btn);
    assert.equal(h.ctx.state.cacheTime, 0, "focus map is rebuilt");

    assert.equal(h.api.revealEndOfPlaybackCta(vid), true);
    assert.equal(h.calls.shown, 1);
});

test("visible controls stop their auto-hide timer when the end button appears", () => {
    const btn = makeElement({ text: "Up Next" });
    const vid = video(2650, 2700);
    const h = loadEndCard([btn], vid);
    assert.equal(h.api.revealEndOfPlaybackCta(vid), true);
    assert.equal(h.calls.shown, 0);
    assert.equal(h.calls.hideCleared, 1);
});

test("nothing happens mid-episode or without an end button", () => {
    const btn = makeElement({ text: "Next Episode" });
    const mid = loadEndCard([btn], video(1350, 2700));
    mid.ctx.state.hudHidden = true;
    assert.equal(mid.api.revealEndOfPlaybackCta(video(1350, 2700)), false);
    assert.equal(mid.calls.shown, 0);

    const noBtn = loadEndCard([makeElement({ text: "Pause" })], video(2600, 2700));
    noBtn.ctx.state.hudHidden = true;
    assert.equal(noBtn.api.revealEndOfPlaybackCta(video(2600, 2700)), false);
    assert.equal(noBtn.calls.shown, 0);
});

function loadClamp(relPath) {
    const ctx = { window: {} };
    vm.createContext(ctx);
    vm.runInContext(extractBlock(relPath, "cj-resume-clamp"), ctx);
    return ctx.window.__cinejoyClampResumeTime;
}

for (const rel of ["app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt", "ios/CineJoy/CineJoyWebScripts.swift"]) {
    test("resume position is kept away from the very end (" + path.basename(rel) + ")", () => {
        const clamp = loadClamp(rel);
        const d = 2700;
        assert.equal(clamp(d * 0.5, d), d * 0.5, "50%");
        assert.equal(clamp(d * 0.89, d), d * 0.89, "89%");
        assert.equal(clamp(d * 0.9, d), d * 0.9, "90%");
        assert.equal(clamp(d * 0.95, d), d * 0.95, "95%");
        assert.equal(clamp(d, d), d - 10, "100% resumes 10 s before the end");
        assert.equal(clamp(d + 50, d), d - 10, "saved time past the end");
        assert.equal(clamp(500, NaN), 500, "duration not known yet");
        assert.equal(clamp(0.5, d), 0, "too early to resume");
        assert.equal(clamp(NaN, d), 0, "bad saved time");
        assert.equal(clamp(8, 5), 0, "very short clip");
    });
}
