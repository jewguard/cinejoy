"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const read = (rel) => fs.readFileSync(path.join(repoRoot, rel), "utf8");
const TV = read("app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt");
const PHONE = read("app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt");

function fn(src, name) {
    const at = src.indexOf("function " + name + "(");
    assert.ok(at >= 0, name + " is missing");
    let depth = 0;
    for (let i = src.indexOf("{", at); i < src.length; i++) {
        if (src[i] === "{") depth++;
        if (src[i] === "}" && --depth === 0) return src.slice(at, i + 1);
    }
    throw new Error(name + " never ends");
}

function node(name, style, opts) {
    const o = opts || {};
    const attrs = Object.assign({}, o.attrs);
    const n = {
        nodeType: 1,
        name,
        style: Object.assign({ position: "static", pointerEvents: "auto", zIndex: "auto" }, style),
        id: o.id || "",
        textContent: o.text || name,
        rect: o.rect || { top: 0, bottom: 100, left: 0, right: 100, width: 100, height: 100 },
        parentElement: null,
        children: [],
        events: [],
        classes: new Set(),
        shown: true,
        getAttribute: (k) => (k in attrs ? attrs[k] : null),
        setAttribute: (k, v) => { attrs[k] = String(v); },
        getBoundingClientRect: () => n.rect,
        contains: (other) => { for (let c = other; c; c = c.parentElement) if (c === n) return true; return false; },
        querySelector: (sel) => (o.finds && o.finds(sel)) || null,
        matches: () => !!o.grip,
        dispatchEvent: (e) => { n.events.push(e); if (o.on) o.on(e); return true; },
        click: () => { n.events.push({ type: "click" }); if (o.on) o.on({ type: "click" }); },
        classList: { add: (c) => n.classes.add(c), remove: (c) => n.classes.delete(c) }
    };
    for (const c of o.children || []) { c.parentElement = n; n.children.push(c); }
    return n;
}

class Event { constructor(type, init) { Object.assign(this, init); this.type = type; } }

function page(bySelector, more) {
    const timers = [];
    const body = node("body", {}, { children: Object.values(bySelector).flat().filter((n) => !n.parentElement) });
    const ctx = Object.assign({
        document: {
            body,
            events: [],
            documentElement: { clientWidth: 1280, clientHeight: 720 },
            querySelectorAll: (sel) => bySelector[sel] || [],
            querySelector: (sel) => (bySelector[sel] || [])[0] || null,
            dispatchEvent: (e) => { ctx.document.events.push(e); return true; }
        },
        window: { innerWidth: 1280, innerHeight: 720, pageYOffset: 0, getComputedStyle: (n) => n.style },
        KeyboardEvent: Event,
        MouseEvent: Event,
        setTimeout: (f, ms) => timers.push([f, ms]),
        parseInt, parseFloat, Math, Date,
        isNodeDisplayed: (n) => n.shown,
        isOverlayElementVisible: (n) => n.shown,
        isWatchRoute: () => false
    }, more);
    vm.createContext(ctx);
    return { ctx, body, later: () => { for (const [f] of timers.splice(0)) f(); } };
}

const FULL = 'div[class*="fixed"][class*="inset-0"]';

function phone(bySelector, more) {
    const p = page(bySelector, more);
    vm.runInContext("var escapeProbe = null;" + PHONE.slice(PHONE.indexOf("function findOpenOverlay() {"), PHONE.indexOf("function markHudChrome() {")), p.ctx);
    return p;
}

test("phone: Back closes a window that covers the page and only listens for a tap beside it", () => {
    const ratings = node("Episode Ratings", { position: "fixed", zIndex: "100" }, { finds: (sel) => (sel === "button" ? {} : null) });
    const p = phone({ [FULL]: [ratings] });
    p.body.dispatchEvent = (e) => { if (e.type === "click") ratings.shown = false; };
    assert.equal(p.ctx.dismissActiveOverlay(), "dismissed");
    assert.equal(p.ctx.document.events[0].key, "Escape");
    p.later();
    assert.equal(ratings.shown, false);
    assert.equal(p.ctx.dismissActiveOverlay(), "none", "the next Back leaves the page");
});

test("phone: decorations, the loading cover and the layout sample never take Back", () => {
    const snow = node("snow", { position: "fixed", zIndex: "9999", pointerEvents: "none" }, { finds: () => ({}) });
    const low = node("background", { position: "fixed", zIndex: "-1" }, { finds: () => ({}) });
    const empty = node("cover", { position: "fixed", zIndex: "200" });
    const sample = node("Player Controls sample", {});
    assert.equal(phone({ [FULL]: [snow, low, empty], ".preview": [sample] }).ctx.dismissActiveOverlay(), "none");
    const cover = node("loading", { position: "fixed", zIndex: "200" }, { finds: () => ({}) });
    assert.equal(phone({ [FULL]: [cover] }, { isWatchRoute: () => true }).ctx.dismissActiveOverlay(), "none");
});

test("phone: a panel that first goes back a step still closes on the next Back", () => {
    const panel = node("panel", { position: "absolute" }, { text: "Subtitles" });
    const p = phone({ '[role="dialog"]': [panel] });
    p.body.dispatchEvent = () => { if (panel.textContent === "Subtitles") panel.textContent = "Settings"; else panel.shown = false; };
    assert.equal(p.ctx.dismissActiveOverlay(), "dismissed");
    p.later();
    assert.equal(panel.textContent, "Settings");
    assert.equal(p.ctx.dismissActiveOverlay(), "dismissed", "the movie stays open");
    p.later();
    assert.equal(panel.shown, false);
});

test("phone: a panel that never closes gives Back up", () => {
    const stuck = node("panel", { position: "absolute" });
    const p = phone({ '[role="dialog"]': [stuck] });
    assert.equal(p.ctx.dismissActiveOverlay(), "dismissed");
    p.later();
    assert.equal(p.ctx.dismissActiveOverlay(), "none");
    const clock = node("clock", { position: "absolute" });
    const q = phone({ '[role="dialog"]': [clock] });
    const answers = [];
    for (let i = 0; i < 8; i++) { clock.textContent = "0:0" + i; answers.push(q.ctx.dismissActiveOverlay()); q.later(); }
    assert.ok(answers.includes("none"), "text that keeps changing is no way to trap Back");
});

function tv(names, bySelector, more) {
    const p = page(bySelector || {}, Object.assign({ state: { escapeProbe: null, heldGrip: null, currentElement: null }, SELECTOR: "button" }, more));
    for (const name of names) vm.runInContext(fn(TV, name), p.ctx);
    return p;
}

test("Fire TV: the click after Escape lands on the trailer itself or beside a menu", () => {
    const trailer = node("trailer", { position: "fixed" }, { attrs: { role: "button" } });
    const menu = node("menu", { position: "fixed" });
    const gone = node("closed", { position: "fixed" });
    gone.shown = false;
    const p = tv(["clickAwayFrom"]);
    p.ctx.clickAwayFrom(trailer);
    assert.equal(trailer.events.length, 1);
    assert.equal(p.body.events.length, 0);
    p.ctx.clickAwayFrom(menu);
    assert.equal(menu.events.length, 0);
    assert.equal(p.body.events.length, 1);
    p.ctx.clickAwayFrom(gone);
    assert.equal(p.body.events.length, 1, "nothing is pressed once Escape worked");
});

test("Fire TV: the sample on the Player Controls page is no pop-up", () => {
    const sample = node("sample", {});
    assert.equal(tv(["shownPreviewCard"], { ".preview": [sample] }).ctx.shownPreviewCard(), null);
    const card = node("card", { position: "fixed" });
    assert.equal(tv(["shownPreviewCard"], { ".preview": [card] }).ctx.shownPreviewCard(), card);
});

test("Fire TV: a small note never takes the remote, a dialog does", () => {
    const p = tv(["isPassingNote"]);
    assert.equal(p.ctx.isPassingNote({ width: 320, height: 60 }, 1280, 720), true);
    assert.equal(p.ctx.isPassingNote({ width: 420, height: 260 }, 1280, 720), false);
    assert.equal(p.ctx.isPassingNote({ width: 1280, height: 90 }, 1280, 720), false);
});

test("Fire TV: each settings tab opens the section with its name", () => {
    const tabs = ["Account", "Appearance", "Playback"].map((t) => node(t));
    const cards = [node("Account", {}, { id: "account" }), node("Notifications"), node("Appearance", {}, { id: "appearance" }), node("Playback", {}, { id: "playback" })];
    const sel = { ".settings-tab:not(#cinejoy-settings-tab-updates)": tabs, "section.glass-card:not(#cinejoy-app-updates)": cards };
    const p = tv(["settingsCardFor"], sel);
    assert.deepEqual(tabs.map((t) => p.ctx.settingsCardFor(t).name), ["Account", "Appearance", "Playback"]);
    assert.equal(p.ctx.settingsCardFor(node("other")), null);
    const plain = tv(["settingsCardFor"], Object.assign({}, sel, { "section.glass-card:not(#cinejoy-app-updates)": tabs.map((t) => node(t.name)) }));
    assert.equal(plain.ctx.settingsCardFor(tabs[2]).name, "Playback", "pages without ids keep the old order");
});

test("Fire TV: Down and Up walk past bars that float over the page", () => {
    const filter = node("Genre");
    const bar = node("filters", { position: "sticky", top: "8px", bottom: "auto" }, { children: [filter], rect: { top: 8, bottom: 58, left: 0, right: 1280, width: 1280, height: 50 } });
    const poster = node("poster");
    const from = node("from");
    const top = node("Back to top");
    const corner = node("corner", { position: "fixed" }, { children: [top] });
    node("root", {}, { children: [bar, poster, from, corner] });
    const p = tv(["pinnedBarOf", "barInTheWay", "pickPastBars"], {}, {
        pickBestVerticalCandidate: (curr, direction, a, b, skip) => [{ el: direction === "up" ? filter : top, cy: direction === "up" ? 30 : 690 }, { el: poster, cy: 400 }].find((c) => !skip.some((s) => s.contains(c.el)))
    });
    p.ctx.window.pageYOffset = 900;
    assert.equal(p.ctx.pickPastBars({ el: from }, "up", true).el, poster);
    assert.equal(p.ctx.pickPastBars({ el: from }, "down", true).el, poster);
    bar.style.top = "400px";
    assert.equal(p.ctx.pickPastBars({ el: from }, "up", true).el, filter, "a bar that is not stuck yet is an ordinary stop");
});

function order(p, names) {
    return names.map((n) => node(n, {}, { attrs: { role: "button", "aria-label": "Reorder " + n }, grip: true, on: (e) => p.keys.push([n, e.key, e.altKey]) }));
}

test("Fire TV: OK holds a server, Up and Down move it, OK or another focus lets go", () => {
    const seen = { keys: [] };
    const grips = order(seen, ["Light", "Nebula"]);
    const p = tv(["isOrderGrip", "holdGrip", "moveHeldGrip"], { '[role="button"]': grips }, { HELD_CLASS: "held", applyFocus: (el) => { p.ctx.state.currentElement = el; } });
    p.ctx.state.currentElement = grips[1];
    assert.equal(p.ctx.isOrderGrip(grips[1]), true);
    p.ctx.holdGrip(grips[1]);
    assert.ok(grips[1].classes.has("held"));
    assert.equal(p.ctx.moveHeldGrip("up"), true);
    assert.equal(p.ctx.moveHeldGrip("left"), true, "sideways does nothing while it is held");
    assert.deepEqual(seen.keys, [["Nebula", "ArrowUp", true]]);
    p.later();
    assert.equal(p.ctx.state.currentElement, grips[1]);
    p.ctx.state.currentElement = grips[0];
    assert.equal(p.ctx.moveHeldGrip("down"), false);
    assert.equal(p.ctx.state.heldGrip, null);
    assert.equal(grips[1].classes.has("held"), false);
});

test("Fire TV: a button that wants a file asks for a real press", () => {
    class HTMLInputElement { constructor(type) { this.type = type; this.clicks = 0; } }
    HTMLInputElement.prototype.click = function() { this.clicks++; };
    const p = tv(["clickWatchingForFiles"], {}, { HTMLInputElement });
    const file = new HTMLInputElement("file");
    const box = new HTMLInputElement("checkbox");
    const own = HTMLInputElement.prototype.click;
    assert.equal(p.ctx.clickWatchingForFiles({ click: () => file.click() }), true);
    assert.equal(file.clicks, 0, "the chooser opens once, from the real press");
    assert.equal(p.ctx.clickWatchingForFiles({ click: () => box.click() }), false);
    assert.equal(box.clicks, 1);
    assert.equal(HTMLInputElement.prototype.click, own);
    assert.throws(() => p.ctx.clickWatchingForFiles({ click() { throw new Error("page error"); } }));
    assert.equal(HTMLInputElement.prototype.click, own);
});

test("Fire TV: the Close of something else on the page is never pressed for a window over the page", () => {
    assert.match(fn(TV, "findOverlayCloseButton"), /overlay\.parentElement && window\.getComputedStyle\(overlay\)\.position !== "fixed"/);
});

test("Fire TV: Back on Shorts goes to the page before it and not through the arrow on the page", () => {
    const back = fn(TV, "dismissActiveOverlay");
    assert.match(back, /overlay\.classList\.contains\("shorts-root"\)\) \{\s*return "none";/);
    assert.ok(back.indexOf("shorts-root") < back.indexOf("findOverlayCloseButton(overlay)"));
});

test("Fire TV and Mac: search presses the button in the bar and reloads nothing", () => {
    const search = fn(TV, "jumpToQuickNav");
    assert.ok(search.indexOf('button[aria-label="Search"]') > 0 && search.indexOf('button[aria-label="Search"]') < search.indexOf('location.assign("/search")'));
    const swift = /openSearchJS = "((?:[^"\\]|\\.)*)"/.exec(read("macos/CineJoy/MainWindowController.swift"))[1].replace(/\\(["\\])/g, "$1");
    const pressed = [];
    const box = { focus: () => pressed.push("typing"), select() {}, disabled: false };
    let field = null;
    const barHiddenInNarrowWindow = { getBoundingClientRect: () => ({ width: 0 }), click: () => { pressed.push("button"); field = box; } };
    const timers = [];
    const answer = vm.runInNewContext(swift, {
        location: { pathname: "/movies", assign: (to) => pressed.push("reload " + to) },
        document: {
            querySelector: (sel) => (/input/.test(sel) ? field : sel === 'button[aria-label="Search"]' ? barHiddenInNarrowWindow : null),
            querySelectorAll: () => [barHiddenInNarrowWindow]
        },
        setInterval: (f) => timers.push(f),
        clearInterval() {}
    });
    assert.equal(answer, "clicked");
    timers[0]();
    assert.deepEqual(pressed, ["button", "typing"]);
});
