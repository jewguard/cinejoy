"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const FIRESTICK = "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt";
const MOBILE = "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt";

const BLOCKS = {
    "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt": {
        "cj-mobile-back-escape": ["var nowMs = Date.now();", "try {\n            document.dispatchEvent(new KeyboardEvent(\"keydown\", { key: \"Escape\", code: \"Escape\", keyCode: 27, which: 27, bubbles: true, cancelable: true }));"],
    },
    "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt": {
        "cj-back-escape": ["var ESCAPE_PROBE_WINDOW_MS = 15000;", "function dismissActiveOverlay() {"],
        "cj-endcard": ["var END_CTA_TEXT_RE = /^(?:next(?:\\s+episode)?|next\\s+ep\\.?|up\\s+next|play\\s+next(?:\\s+episode)?|watch\\s+next(?:\\s+episode)?|skip\\s+(?:credits|outro|to\\s+next(?:\\s+episode)?))(?:\\s|\\W|\\b)/i;", "function endCtaGroup(cta) {"],
        "cj-endchoice": ["function endCtaGroup(cta) {", "function isProtectedPlayerNode(node, vid) {"],
        "cj-input-restore": ["var INPUT_RESTORE_WINDOW_MS = 10000;", "function ensureFocus(knownOverlay) {"],
        "cj-instant-scroll": ["function scrollIntoViewNow(el, block, inline) {", "function clearFocusClass() {"],
        "cj-overlay-close": ["var CLOSE_TEXT_RE = /^(close|done|cancel|back|dismiss|later|hide)$/;", "var SCAN_CACHE_MAX_AGE_MS = 1500;"],
        "cj-scan-cache": ["var SCAN_CACHE_MAX_AGE_MS = 1500;", "function scanElements(useCache, knownOverlay) {"],
        "cj-seek-throttle": ["var SEEK_REPEAT_MIN_GAP_MS = 300;", "function dispatchNativeDirectionalSeek(isRight, isRepeat) {"],
    },
};

function extractBlock(relPath, name) {
    const src = fs.readFileSync(path.join(repoRoot, relPath), "utf8");
    const start = src.indexOf(BLOCKS[relPath][name][0]);
    const end = src.indexOf(BLOCKS[relPath][name][1], start);
    assert.ok(start >= 0 && end > start, name + " block missing in " + relPath);
    const block = src.slice(start, end);
    assert.ok(block.indexOf("${") === -1, name + " block must not use Kotlin templates");
    return block;
}

function run(blockNames, ctx) {
    vm.createContext(ctx);
    for (const name of blockNames) {
        vm.runInContext(extractBlock(FIRESTICK, name), ctx);
    }
    return ctx;
}

function makeNode(opts) {
    const o = opts || {};
    const attrs = Object.assign({}, o.attrs || {});
    const node = {
        nodeType: 1,
        tagName: o.tag || "BUTTON",
        type: o.type || "",
        id: o.id || "",
        innerText: o.text || "",
        children: [],
        parentElement: null,
        rect: o.rect || { left: 100, top: 100, right: 200, bottom: 150, width: 100, height: 50 },
        getAttribute(name) {
            return Object.prototype.hasOwnProperty.call(attrs, name) ? attrs[name] : null;
        },
        setAttribute(name, value) {
            attrs[name] = String(value);
        },
        appendChild(child) {
            child.parentElement = node;
            node.children.push(child);
            return child;
        },
        removeChild(child) {
            node.children = node.children.filter((c) => c !== child);
            child.parentElement = null;
            return child;
        },
        contains(other) {
            if (other === node) {
                return true;
            }
            return node.children.some((c) => c.contains(other));
        },
        descendants() {
            const out = [];
            for (const c of node.children) {
                out.push(c);
                out.push(...c.descendants());
            }
            return out;
        },
        querySelector(sel) {
            return node.querySelectorAll(sel)[0] || null;
        },
        querySelectorAll(sel) {
            return node.descendants().filter((el) => matches(el, sel));
        },
        getBoundingClientRect() {
            return node.rect;
        }
    };
    return node;
}

function matches(el, sel) {
    return sel.split(",").some((raw) => {
        const s = raw.trim();
        if (s === "button" || s === "input" || s === "textarea") {
            return el.tagName.toLowerCase() === s;
        }
        if (s === 'input[type="range"]') {
            return el.tagName === "INPUT" && el.type === "range";
        }
        if (s === "video") {
            return el.tagName === "VIDEO";
        }
        if (s === "a[href]") {
            return el.tagName === "A" && el.getAttribute("href") !== null;
        }
        if (s === '[role="button"]') {
            return el.getAttribute("role") === "button";
        }
        const aria = /^button\[aria-label\*="([^"]+)"\]$/.exec(s);
        if (aria) {
            return el.tagName === "BUTTON" && (el.getAttribute("aria-label") || "").indexOf(aria[1]) !== -1;
        }
        return false;
    });
}

test("held seek key sends at most one seek every 300 ms", () => {
    const ctx = run(["cj-seek-throttle"], { state: { lastDirectionalSeekAt: 0 } });
    assert.equal(ctx.shouldDispatchDirectionalSeek(false, 1000), true);
    assert.equal(ctx.shouldDispatchDirectionalSeek(true, 1100), false);
    assert.equal(ctx.shouldDispatchDirectionalSeek(true, 1250), false);
    assert.equal(ctx.shouldDispatchDirectionalSeek(true, 1300), true);
    assert.equal(ctx.shouldDispatchDirectionalSeek(true, 1400), false);
    assert.equal(ctx.shouldDispatchDirectionalSeek(false, 1401), true);
});

test("playback settings close button beside the panel is reachable with the remote", () => {
    const wrapper = makeNode({ tag: "DIV" });
    const panel = wrapper.appendChild(makeNode({ tag: "DIV" }));
    const option = panel.appendChild(makeNode({ text: "Quality" }));
    const close = wrapper.appendChild(makeNode({ attrs: { "aria-label": "Close settings" }, rect: { left: 1100, top: 40, right: 1140, bottom: 80, width: 40, height: 40 } }));
    const elsewhere = makeNode({ text: "Home" });
    const ctx = run(["cj-overlay-close"], {
        window: { getComputedStyle: () => ({ position: "absolute" }) },
        getVisibleElementRect: (el) => el.rect
    });

    assert.equal(ctx.findOverlayCloseButton(panel), close);
    assert.equal(ctx.isInOverlayScope(panel, close), true);
    assert.equal(ctx.isInOverlayScope(panel, option), true);
    assert.equal(ctx.isInOverlayScope(panel, elsewhere), false);

    const map = [{ el: option }];
    ctx.appendOutsideCloseEntry(map, panel, 1280, 720);
    assert.equal(map.length, 2);
    assert.equal(map[1].el, close);
    assert.equal(map[1].cx, 1120);
    assert.equal(map[1].cy, 60);
    ctx.appendOutsideCloseEntry(map, panel, 1280, 720);
    assert.equal(map.length, 2, "close button is added once");
});

test("a close button inside the overlay is left to the normal scan", () => {
    const panel = makeNode({ tag: "DIV" });
    const close = panel.appendChild(makeNode({ attrs: { "aria-label": "Close" } }));
    const ctx = run(["cj-overlay-close"], { getVisibleElementRect: (el) => el.rect });
    const map = [];
    ctx.appendOutsideCloseEntry(map, panel, 1280, 720);
    assert.equal(map.length, 0);
    assert.equal(ctx.findOverlayCloseButton(panel), close);
});

test("second Back on a layer that ignores Escape goes back", () => {
    const notFound = makeNode({ tag: "DIV" });
    const other = makeNode({ tag: "DIV" });
    const ctx = run(["cj-back-escape"], {
        state: { escapeProbe: null },
        isNodeDisplayed: () => true,
        findActiveOverlay: () => notFound
    });

    assert.equal(ctx.escapeWasIgnoredBy(notFound, 1000), false);
    ctx.rememberEscapeSent(notFound, 1000);
    assert.equal(ctx.escapeWasIgnoredBy(other, 1500), false);
    assert.equal(ctx.escapeWasIgnoredBy(notFound, 2000), true);
    assert.equal(notFound.getAttribute("data-cj-esc-ignored"), "1");
    assert.equal(ctx.escapeWasIgnoredBy(notFound, 60000), true);
});

test("an old Escape or a layer that closed does not count as ignored", () => {
    const dialog = makeNode({ tag: "DIV" });
    let displayed = true;
    const ctx = run(["cj-back-escape"], {
        state: { escapeProbe: null },
        isNodeDisplayed: () => displayed,
        findActiveOverlay: () => (displayed ? dialog : null)
    });

    ctx.rememberEscapeSent(dialog, 1000);
    assert.equal(ctx.escapeWasIgnoredBy(dialog, 1000 + 15000), false);

    ctx.rememberEscapeSent(dialog, 20000);
    ctx.forgetEscapeIfClosed(dialog, 1280, 720);
    assert.notEqual(ctx.state.escapeProbe, null, "still open, probe kept");
    displayed = false;
    ctx.forgetEscapeIfClosed(dialog, 1280, 720);
    assert.equal(ctx.state.escapeProbe, null);
    displayed = true;
    assert.equal(ctx.escapeWasIgnoredBy(dialog, 20500), false);
});

test("mobile Back also stops sending Escape to a layer that ignores it", () => {
    const block = extractBlock(MOBILE, "cj-mobile-back-escape");
    assert.match(block, /data-cj-esc-ignored/);
    assert.match(block, /return "none";/);
    assert.match(block, /escapeProbe = \{ el: ov, at: nowMs, /);
});

function searchHarness() {
    const body = makeNode({ tag: "BODY" });
    const header = body.appendChild(makeNode({ tag: "HEADER" }));
    const calls = { focused: [], reported: [] };
    const ctx = {
        state: { lastTextInput: null, inputRestoreMo: null },
        window: { innerWidth: 1280, innerHeight: 720 },
        document: {
            body,
            activeElement: null,
            documentElement: { clientWidth: 1280, clientHeight: 720 },
            querySelectorAll: (sel) => body.querySelectorAll(sel)
        },
        Date,
        MutationObserver: undefined,
        isTextInputControl: (el) => !!el && (el.tagName === "INPUT" || el.tagName === "TEXTAREA"),
        isVisibleElement: () => true,
        findActiveOverlay: () => null,
        applyFocus(el) {
            calls.focused.push(el);
            ctx.document.activeElement = el;
        },
        reportInputFocused(focused, restoreIme) {
            calls.reported.push([focused, restoreIme]);
        }
    };
    run(["cj-input-restore"], ctx);
    return { ctx, body, header, calls };
}

test("search keeps focus and keyboard when the site swaps the search box", () => {
    const { ctx, header, calls } = searchHarness();
    const first = header.appendChild(makeNode({ tag: "INPUT", type: "search", attrs: { placeholder: "Search movies" } }));
    ctx.noteTextInputActivity(first, Date.now());

    header.removeChild(first);
    const second = header.appendChild(makeNode({ tag: "INPUT", type: "search", attrs: { placeholder: "Search movies" } }));

    assert.equal(ctx.restoreReplacedInput(null), true);
    assert.deepEqual(calls.focused, [second]);
    assert.deepEqual(calls.reported, [[true, true]]);
});

test("a search box with a new label still counts as the replacement", () => {
    const { ctx, header, calls } = searchHarness();
    const first = header.appendChild(makeNode({ tag: "INPUT", type: "text", attrs: { placeholder: "Search" } }));
    ctx.noteTextInputActivity(first, Date.now());
    header.removeChild(first);
    header.appendChild(makeNode({ tag: "INPUT", type: "text", attrs: { name: "email" } }));
    const results = header.appendChild(makeNode({ tag: "INPUT", type: "text", attrs: { "aria-label": "Search results filter" } }));

    assert.equal(ctx.restoreReplacedInput(null), true);
    assert.deepEqual(calls.focused, [results]);
});

test("focus is not pulled back after the user leaves the search box", () => {
    const { ctx, header, calls } = searchHarness();
    const input = header.appendChild(makeNode({ tag: "INPUT", type: "search" }));
    ctx.noteTextInputActivity(input, Date.now());
    assert.equal(ctx.restoreReplacedInput(null), false);
    ctx.forgetTextInput(input);
    header.removeChild(input);
    header.appendChild(makeNode({ tag: "INPUT", type: "search" }));
    assert.equal(ctx.restoreReplacedInput(null), false);
    assert.deepEqual(calls.focused, []);
});

test("an old search box is not restored", () => {
    const { ctx, header, calls } = searchHarness();
    const input = header.appendChild(makeNode({ tag: "INPUT", type: "search" }));
    ctx.noteTextInputActivity(input, Date.now() - 11000);
    header.removeChild(input);
    header.appendChild(makeNode({ tag: "INPUT", type: "search" }));
    assert.equal(ctx.restoreReplacedInput(null), false);
    assert.deepEqual(calls.reported, []);
});

test("remote scrolling is instant and falls back on older WebViews", () => {
    const seen = [];
    const ctx = run(["cj-instant-scroll"], {
        window: { pageXOffset: 0, pageYOffset: 100, scrollTo: (...a) => seen.push(["window", ...a]) },
        document: { documentElement: { scrollTop: 100 } }
    });

    const modern = { scrollIntoView: (o) => seen.push(["into", o.behavior, o.block]) };
    assert.equal(ctx.scrollIntoViewNow(modern, "center", "nearest"), true);
    assert.deepEqual(seen.pop(), ["into", "instant", "center"]);

    const old = {
        scrollIntoView(o) {
            if (o.behavior === "instant") {
                throw new TypeError("unsupported");
            }
            seen.push(["into", o.behavior]);
        }
    };
    assert.equal(ctx.scrollIntoViewNow(old, "nearest", "nearest"), true);
    assert.deepEqual(seen.pop(), ["into", "auto"]);

    ctx.scrollWindowByNow(-360);
    const win = seen.pop();
    assert.equal(win[0], "window");
    assert.equal(win[1].top, 0, "never scrolls above the top");
    assert.equal(win[1].behavior, "instant");

    const row = { scrollLeft: 0, scrollTop: 0 };
    ctx.setNodeScrollNow(row, 480, null);
    assert.equal(row.scrollLeft, 480);
    const modernRow = { scrollTo: (o) => seen.push(["row", o]) };
    ctx.setNodeScrollNow(modernRow, null, 200);
    const rowCall = seen.pop();
    assert.equal(rowCall[0], "row");
    assert.equal(rowCall[1].behavior, "instant");
    assert.equal(rowCall[1].top, 200);
    assert.equal("left" in rowCall[1], false);
});

test("no smooth scrolling is left in remote navigation", () => {
    const src = fs.readFileSync(path.join(repoRoot, FIRESTICK), "utf8");
    assert.equal(/behavior:\s*"smooth"/.test(src), false);
});

test("stall recovery never interrupts a seek in progress", () => {
    const copies = [
        "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt",
        "ios/CineJoy/CineJoyWebScripts.swift",
        "macos/CineJoy/DesktopWebScripts.swift",
        "windows/src/web_scripts.hpp"
    ];
    for (const rel of copies) {
        const src = fs.readFileSync(path.join(repoRoot, rel), "utf8");
        const start = src.indexOf("function tryNudgeGap(nowTime) {");
        assert.ok(start >= 0, rel);
        const head = src.slice(start, start + 120);
        assert.match(head, /if \(vid\.seeking\) \{\s*return false;/, rel);
        assert.ok(src.indexOf("!nudged && !vid.seeking") >= 0, rel);
    }
});

function endChoiceHarness() {
    const body = makeNode({ tag: "BODY" });
    const player = body.appendChild(makeNode({ tag: "DIV" }));
    const seek = player.appendChild(makeNode({ tag: "INPUT", type: "range" }));
    const prompt = player.appendChild(makeNode({ tag: "DIV" }));
    const buttons = prompt.appendChild(makeNode({ tag: "DIV" }));
    const resume = buttons.appendChild(makeNode({ text: "Resume" }));
    const replay = buttons.appendChild(makeNode({ text: "Replay" }));
    const next = buttons.appendChild(makeNode({ text: "Next Episode" }));
    for (const b of [resume, replay, next]) {
        b.textContent = b.innerText;
    }
    const ctx = run(["cj-endcard", "cj-endchoice"], {
        window: { innerWidth: 1280, innerHeight: 720 },
        document: { body, documentElement: body, activeElement: null },
        state: { hudHidden: true, endCtaFocused: null, endCtaRevealed: null }
    });
    return { ctx, seek, resume, replay, next, buttons };
}

function walk(ctx, list, current, direction) {
    return ctx.endChoiceTarget(list, ctx.endChoiceIndex(list, current), direction);
}

test("end of episode choice lists Resume, Replay and Next in page order", () => {
    const { ctx, resume, replay, next, buttons } = endChoiceHarness();
    assert.equal(ctx.endCtaGroup(next), buttons);
    const list = ctx.endChoiceButtons(next);
    assert.equal(list.length, 3);
    assert.equal(list[0], resume);
    assert.equal(list[1], replay);
    assert.equal(list[2], next);
    assert.equal(ctx.endChoiceButtons(null).length, 0);
});

test("end of episode choice: Down goes Resume, Replay, Next Episode", () => {
    const { ctx, seek, resume, replay, next } = endChoiceHarness();
    const list = ctx.endChoiceButtons(next);
    assert.equal(walk(ctx, list, seek, "down"), resume, "first Down from the player enters on Resume");
    assert.equal(walk(ctx, list, resume, "down"), replay);
    assert.equal(walk(ctx, list, replay, "down"), next);
    assert.equal(walk(ctx, list, next, "down"), next, "Down on the last button stays there");
});

test("end of episode choice: Up goes back, then out to the player controls", () => {
    const { ctx, resume, replay, next } = endChoiceHarness();
    const list = ctx.endChoiceButtons(next);
    assert.equal(walk(ctx, list, next, "up"), replay);
    assert.equal(walk(ctx, list, replay, "up"), resume);
    assert.equal(walk(ctx, list, resume, "up"), "leave");
    assert.equal(walk(ctx, list, resume, "left"), resume, "Left on the first button stays");
    assert.equal(walk(ctx, list, resume, "right"), replay);
});

test("end of episode choice: presses away from it are left to the player", () => {
    const { ctx, seek, next } = endChoiceHarness();
    const list = ctx.endChoiceButtons(next);
    assert.equal(walk(ctx, list, seek, "up"), null);
    assert.equal(walk(ctx, list, seek, "left"), null);
    assert.equal(walk(ctx, list, seek, "right"), null);
    assert.equal(ctx.endChoiceTarget([], -1, "down"), null);
});

test("end of episode choice: the page's own focus counts too", () => {
    const { ctx, seek, replay, next } = endChoiceHarness();
    ctx.document.activeElement = replay;
    const list = ctx.endChoiceButtons(next);
    assert.equal(ctx.endChoiceIndex(list, seek), 1);
    assert.equal(walk(ctx, list, seek, "down"), next);
});

test("OK on Resume or Replay stops the choice from coming back for that video", () => {
    const { ctx, resume, replay, next } = endChoiceHarness();
    assert.equal(ctx.isReplayOrResumeLabel(resume), true);
    assert.equal(ctx.isReplayOrResumeLabel(replay), true);
    assert.equal(ctx.isReplayOrResumeLabel(next), false);
});

function videoAt(percent, duration) {
    const d = duration || 2700;
    return { duration: d, currentTime: d * percent / 100, ended: percent >= 100 };
}

test("near end detection at 89, 90, 95 and 100 percent", () => {
    const { ctx } = endChoiceHarness();
    for (const p of [89, 90, 95, 100]) {
        assert.equal(ctx.isNearPlaybackEnd(videoAt(p)), true, p + "% of a 45 minute episode");
        assert.equal(ctx.isNearPlaybackEnd(videoAt(p, 600)), true, p + "% of a 10 minute episode");
    }
    assert.equal(ctx.isNearPlaybackEnd(videoAt(50)), false);
    assert.equal(ctx.isNearPlaybackEnd(videoAt(80, 7200)), false, "a long film at 80% is not near the end");
    assert.equal(ctx.isNearPlaybackEnd(null), false);
});

test("move() and OK route the end of episode choice before the player controls", () => {
    const src = fs.readFileSync(path.join(repoRoot, FIRESTICK), "utf8");
    const move = src.slice(src.indexOf("function move(direction, isRepeat) {"));
    const head = move.slice(0, move.indexOf("var hudWasVisible"));
    assert.ok(head.indexOf("activeEndChoiceAnchor(activeOverlayNow)") >= 0, "the choice is checked in pop-ups too");
    assert.ok(head.indexOf("endChoiceMoveTarget(endButtons, state.currentElement, direction, !!activeOverlayNow)") >= 0);
    assert.ok(head.indexOf('if (endTarget === "leave")') >= 0);
    assert.ok(head.indexOf("applyFocus(endTarget, activeOverlayNow)") >= 0);
    assert.ok(head.indexOf("activeOverlayNow ? null : activeEndOfPlaybackCta()") === -1, "a pop-up no longer hides the choice");
    const ok = src.slice(src.indexOf("function activateOrTap(isEnterKey) {"));
    const okHead = ok.slice(0, ok.indexOf("var hudWasVisible"));
    assert.ok(okHead.indexOf("activeEndChoiceAnchor(okOverlay)") >= 0, "OK checks the choice in pop-ups too");
    assert.ok(okHead.indexOf("pick.click()") >= 0, "OK presses the focused end of episode button");
    assert.ok(okHead.indexOf("clickNativePlayPause") === -1, "OK on the choice never toggles play and pause");
    assert.equal(/focusedInEndCtaGroup|shouldJumpToEndCta/.test(src), false, "old jump logic is gone");
});


function resumePromptHarness(opts) {
    const o = opts || {};
    const body = makeNode({ tag: "BODY" });
    const player = body.appendChild(makeNode({ tag: "DIV" }));
    const hudBar = player.appendChild(makeNode({ tag: "DIV" }));
    const hudRestart = hudBar.appendChild(makeNode({ attrs: { "aria-label": "Restart" } }));
    const hudNext = hudBar.appendChild(makeNode({ attrs: { "aria-label": "Next Episode" } }));
    const hudSeek = hudBar.appendChild(makeNode({ tag: "INPUT", type: "range" }));
    const modal = body.appendChild(makeNode({ tag: "DIV" }));
    const card = modal.appendChild(makeNode({ tag: "DIV" }));
    const row = card.appendChild(makeNode({ tag: "DIV" }));
    const resume = row.appendChild(makeNode({ text: o.resumeText || "Resume" }));
    const replay = row.appendChild(makeNode({ text: "Replay" }));
    const next = row.appendChild(makeNode({ text: "Next Episode" }));
    for (const n of body.descendants()) {
        n.textContent = n.innerText;
    }
    const ctx = run(["cj-endcard", "cj-endchoice"], {
        window: { innerWidth: 1280, innerHeight: 720, getComputedStyle: () => ({ display: "block" }) },
        document: { body, documentElement: body, activeElement: null, querySelectorAll: (sel) => body.querySelectorAll(sel) },
        location: { pathname: o.path || "/watch/tv/1/1/2" },
        state: { hudHidden: true, endCtaFocused: null, endCtaRevealed: null },
        isWatchRoute: () => (o.path || "/watch/tv/1/1/2").indexOf("/watch/") !== -1,
        findActiveVideo: () => o.video || null
    });
    return { ctx, body, modal, resume, replay, next, hudRestart, hudNext, hudSeek };
}

test("90 percent choice is found by its labels, also before the video loads", () => {
    for (const p of [89, 90, 95, 100]) {
        const vid = { duration: 2700, currentTime: 2700 * p / 100, ended: p >= 100 };
        const h = resumePromptHarness({ video: vid });
        assert.equal(h.ctx.activeEndChoiceAnchor(null), h.resume, p + "% on the player");
        assert.equal(h.ctx.activeEndChoiceAnchor(h.modal), h.resume, p + "% inside a pop-up");
    }
    const noVideo = resumePromptHarness({ video: null });
    assert.equal(noVideo.ctx.activeEndChoiceAnchor(noVideo.modal), noVideo.resume, "no video yet");
    const early = resumePromptHarness({ video: { duration: 2700, currentTime: 60, ended: false } });
    assert.equal(early.ctx.activeEndChoiceAnchor(null), early.resume, "near-end is not needed");
});

test("player controls with Restart and Next are never taken for the choice", () => {
    const h = resumePromptHarness({});
    assert.notEqual(h.ctx.findResumeChoice(null), h.hudRestart);
    const lone = resumePromptHarness({});
    lone.modal.children = [];
    assert.equal(lone.ctx.findResumeChoice(null), null, "the control bar holds a seek bar");
    assert.equal(lone.ctx.activeEndChoiceAnchor(lone.modal), null);
});

test("choice in a pop-up off the player is still steered, but not on a plain page", () => {
    const h = resumePromptHarness({ path: "/tv/1" });
    assert.equal(h.ctx.activeEndChoiceAnchor(h.modal), h.resume);
    assert.equal(h.ctx.activeEndChoiceAnchor(null), null);
});

test("90 percent pop-up: Down walks Resume, Replay, Next and Up walks back", () => {
    const h = resumePromptHarness({});
    const list = h.ctx.endChoiceButtons(h.resume);
    assert.deepEqual(Array.from(list, (b) => b.innerText), ["Resume", "Replay", "Next Episode"]);
    const mv = (cur, dir) => h.ctx.endChoiceMoveTarget(list, cur, dir, true);
    assert.equal(mv(h.hudSeek, "up"), h.resume, "stale focus behind the pop-up lands on Resume");
    assert.equal(mv(h.resume, "down"), h.replay);
    assert.equal(mv(h.replay, "down"), h.next);
    assert.equal(mv(h.next, "down"), h.next);
    assert.equal(mv(h.next, "up"), h.replay);
    assert.equal(mv(h.replay, "up"), h.resume);
    assert.equal(mv(h.resume, "up"), h.resume, "Up on Resume stays in the pop-up");
    const onPlayer = (cur, dir) => h.ctx.endChoiceMoveTarget(list, cur, dir, false);
    assert.equal(onPlayer(h.resume, "up"), "leave", "on the player Up from Resume goes to the controls");
    assert.equal(onPlayer(h.hudSeek, "left"), null, "seeking is left alone");
});

test("labels such as Start over and Resume watching count as choices", () => {
    const h = resumePromptHarness({ resumeText: "Resume watching" });
    assert.equal(h.ctx.isReplayOrResumeLabel(h.resume), true);
    assert.equal(h.ctx.activeEndChoiceAnchor(h.modal), h.resume);
    const node = makeNode({ text: "Start over" });
    node.textContent = node.innerText;
    assert.equal(h.ctx.isReplayOrResumeLabel(node), true);
    const icon = makeNode({ attrs: { "aria-label": "Replay" } });
    icon.textContent = "";
    assert.equal(h.ctx.isReplayOrResumeLabel(icon), true);
});

test("pop-up lookup is cached per layout change and per held key", () => {
    const src = fs.readFileSync(path.join(repoRoot, FIRESTICK), "utf8");
    const block = src.slice(src.indexOf("var OVERLAY_REPEAT_MS"), src.indexOf("function scanElements(useCache, knownOverlay) {", src.indexOf("var SCAN_CACHE_MAX_AGE_MS = 1500;")));
    assert.ok(block.indexOf("cached.epoch === state.layoutEpoch") >= 0);
    assert.ok(block.indexOf("nowMs - cached.at < OVERLAY_REPEAT_MS") >= 0);
    assert.ok(block.indexOf("nowMs >= (state.overlayTransitionUntil || 0)") >= 0, "never cached right after a click");
    assert.ok(block.indexOf("document.body.contains(cached.el)") >= 0, "a removed pop-up is never returned");
    const mark = src.slice(src.indexOf("function markOverlayTransition() {"));
    assert.ok(mark.slice(0, 200).indexOf("forgetActiveOverlay()") >= 0);
});

test("typing in search skips the pop-up search and repeated not-typing messages", () => {
    const src = fs.readFileSync(path.join(repoRoot, FIRESTICK), "utf8");
    const obs = src.slice(src.indexOf("var typingNow = reconcileInputFocus(false);"));
    const body = obs.slice(0, obs.indexOf("emitContentReadyOnce();"));
    assert.ok(body.indexOf("if (!typingNow) {") >= 0 && body.indexOf("if (!typingNow) {") < body.indexOf("findActiveOverlay"));
    assert.ok(src.indexOf("if (typingInEl || state.lastInputFocused !== false) {") >= 0);
});

function okHarness(opts) {
    const o = opts || {};
    const src = fs.readFileSync(path.join(repoRoot, FIRESTICK), "utf8");
    const at = src.indexOf("function activateOrTap(isEnterKey) {");
    const pressed = [];
    const body = makeNode({ tag: "BODY" });
    const behind = body.appendChild(makeNode({ text: "Restart" }));
    const dialog = body.appendChild(makeNode({ tag: "DIV" }));
    const answer = dialog.appendChild(makeNode({ text: "Continue watching" }));
    for (const n of [behind, answer]) {
        n.click = () => pressed.push(n.innerText);
        n.textContent = n.innerText;
    }
    const state = { currentElement: behind, spatialMap: [], hudHidden: !!o.hudHidden };
    const ctx = {
        state,
        window: { innerWidth: 1280, innerHeight: 720 },
        document: { body, documentElement: body, activeElement: null, elementFromPoint: () => (o.covered === false ? behind : dialog) },
        findActiveOverlay: () => (o.noDialog ? null : dialog),
        isInOverlayScope: (overlay, el) => !!overlay && !!el && overlay.contains(el),
        activeEndChoiceAnchor: () => null,
        isWatchRoute: () => !!o.watch,
        isPlayerMissing: () => false,
        isHudVisible: () => !o.hudHidden,
        showPlayerControls() {},
        clickNativePlayPause: () => pressed.push("play or pause"),
        focusHudAfterWake() {},
        scanElements: (cache, overlay) => { state.spatialMap = overlay ? [{ el: answer }] : [{ el: behind }]; return state.spatialMap; },
        pickInitialEntry: () => (o.empty ? null : state.spatialMap[0]),
        applyFocus: (el) => { state.currentElement = el; },
        ensureFocus: () => true,
        isSeekControlElement: () => false,
        isTextInputControl: () => false,
        isTurnstileElement: () => false,
        isOrderGrip: () => false,
        HTMLInputElement: class {},
        markOverlayTransition() {},
        setTimeout: () => 0
    };
    vm.createContext(ctx);
    let depth = 0;
    let end = at;
    for (let i = src.indexOf("{", at); i < src.length; i++) {
        if (src[i] === "{") depth++;
        if (src[i] === "}" && --depth === 0) { end = i + 1; break; }
    }
    const helper = src.indexOf("function isCoveredByOverlay(el) {");
    vm.runInContext(src.slice(helper < 0 ? at : helper, end), ctx);
    return { ctx, state, pressed, behind, answer };
}

test("OK never presses what is behind a pop-up that opened by itself", () => {
    for (const opts of [{}, { watch: true }, { watch: true, hudHidden: true, covered: false }]) {
        const h = okHarness(opts);
        h.ctx.activateOrTap(false);
        assert.deepEqual(h.pressed, [], JSON.stringify(opts));
        assert.equal(h.state.currentElement, h.answer);
        h.ctx.activateOrTap(false);
        assert.deepEqual(h.pressed, ["Continue watching"], JSON.stringify(opts));
    }
});

test("OK still presses a button that no pop-up covers", () => {
    for (const opts of [{ noDialog: true }, { covered: false }, { empty: true }]) {
        const h = okHarness(opts);
        h.ctx.activateOrTap(false);
        assert.deepEqual(h.pressed, ["Restart"], JSON.stringify(opts));
    }
});
