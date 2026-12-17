"use strict";

// The shared fetch wrapper that every platform injects. Run with:
// node --test app/src/test/js/*.test.js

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

function extractFunction(src, name) {
    const start = src.indexOf("function " + name + "(");
    assert.ok(start >= 0, name + " missing");
    let depth = 0;
    for (let i = src.indexOf("{", start); i < src.length; i++) {
        if (src[i] === "{") {
            depth++;
        } else if (src[i] === "}") {
            depth--;
            if (depth === 0) {
                return src.slice(start, i + 1);
            }
        }
    }
    throw new Error("unbalanced " + name);
}

test("a slow API call is cut off once, and the second try is never cut off", () => {
    for (const rel of COPIES) {
        const src = fs.readFileSync(path.join(repoRoot, rel), "utf8");
        assert.ok(src.indexOf("createAttemptSignal(signal, attempt === 0 ? 10000 : 0)") >= 0, rel);
        assert.equal(src.indexOf("createAttemptSignal(signal, 8000)"), -1, rel + " still aborts both tries at 8 s");
    }
});

test("a long Retry-After on an API call returns the answer instead of waiting", () => {
    for (const rel of COPIES) {
        const src = fs.readFileSync(path.join(repoRoot, rel), "utf8");
        assert.ok(src.indexOf("if (transient && delay >= 0 && delay <= 3000 && attempt < 1) {") >= 0, rel);
    }
});

test("an attempt signal with no time limit sets no timer", () => {
    const src = fs.readFileSync(path.join(repoRoot, COPIES[0]), "utf8");
    const timers = [];
    const ctx = {
        AbortController,
        AbortSignal,
        setTimeout: (fn, ms) => {
            timers.push(ms);
            return timers.length;
        },
        clearTimeout: () => {}
    };
    vm.createContext(ctx);
    vm.runInContext(extractFunction(src, "createAttemptSignal"), ctx);
    const caller = new AbortController();
    const second = ctx.createAttemptSignal(caller.signal, 0);
    assert.equal(timers.length, 0, "the second try has no timer");
    assert.equal(second.signal.aborted, false);
    caller.abort();
    assert.equal(second.signal.aborted, true, "the page can still cancel it");
    const first = ctx.createAttemptSignal(null, 10000);
    assert.deepEqual(timers, [10000]);
    first.clear();
});
