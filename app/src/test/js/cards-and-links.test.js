"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const TV = fs.readFileSync(path.join(repoRoot, "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt"), "utf8");

function fn(name) {
    const at = TV.indexOf("function " + name + "(");
    assert.ok(at >= 0, name + " is missing");
    let depth = 0;
    for (let i = TV.indexOf("{", at); i < TV.length; i++) {
        if (TV[i] === "{") depth++;
        if (TV[i] === "}" && --depth === 0) return TV.slice(at, i + 1);
    }
    throw new Error(name + " never ends");
}

function item(name, tag, box, parent, attrs) {
    const [left, top, width, height] = box;
    const el = {
        name,
        tagName: tag,
        nodeType: 1,
        parentElement: parent || null,
        getAttribute: (k) => (attrs && k in attrs ? attrs[k] : null),
        getBoundingClientRect: () => ({ left, top, width, height, right: left + width, bottom: top + height }),
        contains: (other) => { for (let c = other; c; c = c.parentElement) if (c === el) return true; return false; },
        closest: () => { for (let c = el; c; c = c.parentElement) if (c.tagName === "A" || c.getAttribute("role") === "button") return c; return null; }
    };
    return Object.assign({ el, cx: left + width / 2, cy: top + height / 2 }, el.getBoundingClientRect());
}

function remote(items, start) {
    const found = Object.fromEntries(items.map((entry) => [entry.el.name, entry]));
    const state = { spatialMap: items, currentElement: found[start].el };
    const ctx = {
        state,
        window: { innerWidth: 1280, innerHeight: 720, pageYOffset: 0, getComputedStyle: () => ({ position: "static" }) },
        document: { documentElement: {}, body: { contains: () => true } },
        Math, Date, parseFloat,
        reconcileInputFocus() {},
        findActiveOverlay: () => null,
        activeEndChoiceAnchor: () => null,
        isWatchRoute: () => false,
        scanElements() {},
        isInHeaderBar: () => false,
        findHorizontalScroller: () => null,
        applyFocus: (el) => { state.currentElement = el; }
    };
    vm.createContext(ctx);
    const names = ["findEntryForElement", "isSameRowCandidate", "cardAround", "isInsideOtherCard", "stepInsideCard", "pickBestHorizontalCandidate", "pinnedBarOf", "barInTheWay", "pickPastBars", "pickBestVerticalCandidate", "measureCurr", "move"];
    vm.runInContext(names.map(fn).join("\n"), ctx);
    return (direction) => { ctx.move(direction, false); return state.currentElement.name; };
}

function episodes() {
    const items = [item("Season 1", "BUTTON", [60, 100, 110, 36]), item("Season 2", "BUTTON", [180, 100, 110, 36])];
    for (let i = 0; i < 3; i++) {
        const card = item("Episode " + (i + 1), "A", [60 + i * 300, 180, 280, 230], null, { href: "/watch/tv/1/1/" + (i + 1) });
        items.push(card, item("Watched " + (i + 1), "BUTTON", [300 + i * 300, 190, 30, 30], card.el));
    }
    return items;
}

test("down from the seasons lands on the episode and not on its watched button", () => {
    const press = remote(episodes(), "Season 2");
    assert.equal(press("down"), "Episode 1");
});

test("left and right move one episode per press", () => {
    const press = remote(episodes(), "Episode 1");
    assert.equal(press("right"), "Episode 2");
    assert.equal(press("right"), "Episode 3");
    assert.equal(press("left"), "Episode 2");
});

test("up from an episode reaches its watched button and down goes back to the episode", () => {
    const press = remote(episodes(), "Episode 2");
    assert.equal(press("up"), "Watched 2");
    assert.equal(press("down"), "Episode 2");
    assert.equal(press("up"), "Watched 2");
    assert.match(press("up"), /^Season/);
});

test("left and right move between the buttons inside one card", () => {
    const card = item("Card", "DIV", [60, 180, 600, 230], null, { role: "button" });
    const items = [card, item("One", "BUTTON", [80, 360, 60, 30], card.el), item("Two", "BUTTON", [160, 360, 60, 30], card.el)];
    const press = remote(items, "Card");
    assert.equal(press("down"), "One");
    assert.equal(press("right"), "Two");
    assert.equal(press("left"), "One");
    assert.equal(press("up"), "Card");
});

test("links that open a new window get a real tap", () => {
    const press = (el) => {
        const ctx = {
            state: { currentElement: el },
            window: { innerWidth: 1280, innerHeight: 720 },
            document: { documentElement: {}, body: { contains: () => true } },
            Date, setTimeout() {},
            findActiveOverlay: () => null,
            activeEndChoiceAnchor: () => null,
            isPlayerMissing: () => false,
            isWatchRoute: () => false,
            isSeekControlElement: () => false,
            isTextInputControl: () => false,
            isTurnstileElement: () => false,
            isOrderGrip: () => false,
            prepareTapCoords: () => "0.5,0.5",
            markOverlayTransition() {}
        };
        vm.createContext(ctx);
        vm.runInContext(fn("activateOrTap"), ctx);
        return ctx.activateOrTap(false);
    };
    const link = (target, popup) => {
        const el = { tagName: "A", target, clicks: 0, matches: () => false, closest: () => null, querySelector: () => null, getAttribute: (k) => (k === "aria-haspopup" ? popup : null) };
        el.click = () => { el.clicks++; };
        return el;
    };
    const outside = link("_blank", null);
    assert.equal(press(outside), "tap:0.5,0.5");
    assert.equal(outside.clicks, 0);
});

test("white buttons with black text stay white in the flat style and when picked in the player", () => {
    const rule = TV.slice(TV.indexOf("html[data-flat-ui] .bg-white.text-black"));
    assert.match(rule, /^[^{]*, \.player-root \.bg-white\.text-black\." \+ FOCUS_CLASS \+ " \{" \+\s+" background-color: rgb\(255, 255, 255\) !important;/);
});

test("the next episode button stays on screen while the remote can press it", () => {
    const attrs = {};
    const classes = new Set();
    const button = { setAttribute: (k, v) => { attrs[k] = v; }, classList: { add: (c) => classes.add(c) } };
    const ctx = {
        state: { currentElement: button, endCtaRevealed: button, hudHidden: false },
        FOCUS_CLASS: "cinejoy-tv-focus",
        isWatchRoute: () => true,
        isNearPlaybackEnd: () => true,
        findEndOfPlaybackCta: () => button
    };
    vm.createContext(ctx);
    vm.runInContext(fn("revealEndOfPlaybackCta"), ctx);
    assert.equal(ctx.revealEndOfPlaybackCta({ ended: false }), true);
    assert.equal(attrs["data-cj-end-cta"], "1");
    assert.ok(classes.has("cinejoy-tv-focus"));
    const rule = TV.slice(TV.indexOf('[data-cj-end-cta=\\"1\\"] {'));
    assert.match(rule.slice(0, 160), /opacity: 1 !important;[^}]*pointer-events: auto !important;/);
});
