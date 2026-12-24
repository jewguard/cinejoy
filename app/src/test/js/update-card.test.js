"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const repoRoot = path.resolve(__dirname, "../../../..");
const PLATFORMS = [
    "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt",
    "ios/CineJoy/CineJoyWebScripts.swift",
    "macos/CineJoy/DesktopWebScripts.swift",
    "windows/src/web_scripts.hpp"
];

function block(src, opening, rel) {
    const start = src.indexOf(opening);
    assert.ok(start >= 0, opening + " missing in " + rel);
    let depth = 0;
    for (let i = src.indexOf("{", start); i < src.length; i++) {
        if (src[i] === "{") depth++;
        if (src[i] === "}" && --depth === 0) return src.slice(start, i + 1) + ";\n";
    }
    assert.fail(opening + " has no end in " + rel);
}

function page(rel) {
    const src = fs.readFileSync(path.join(repoRoot, rel), "utf8").replace(/\)CJJS\d+",\s*LR"CJJS\d+\(/g, "");
    const card = {
        gone: false,
        parentNode: { removeChild: (node) => { node.gone = true; } },
        getAttribute: () => null
    };
    const ctx = {
        card: card,
        synced: 0,
        document: { getElementById: (id) => (id === "cinejoy-update-card" && !card.gone ? card : null) },
        location: { pathname: "/" },
        setTimeout: () => 1,
        clearTimeout: () => {}
    };
    ctx.window = ctx;
    vm.createContext(ctx);
    vm.runInContext(
        "function injectUpdateStyles() {}\nfunction isAutoUpdateEnabled() { return true; }\nfunction isVideoPopupsEnabled() { return true; }\n" +
        "function syncAppUpdatesUI() { window.synced++; }\nfunction syncAutoUpdateSettingsCard() {}\n" +
        "window.__cinejoyUpdateBannerState = { payload: null, updateSource: \"none\", updateSourceLabel: \"\" };\n" +
        block(src, "function formatUpdateSourceLabel(", rel) +
        block(src, "window.__cinejoyUpdateCheckResult = function(", rel) +
        block(src, "window.__cinejoyRenderUpdateBanner = function(", rel) +
        block(src, "window.__cinejoyShowUpdateBanner = function(", rel),
        ctx
    );
    return ctx;
}

test("pressing Check for Updates again too soon keeps the update source on screen", () => {
    for (const rel of PLATFORMS) {
        for (const status of ["rate_limited", "downloading"]) {
            const ctx = page(rel);
            const st = ctx.__cinejoyUpdateBannerState;
            ctx.__cinejoyUpdateCheckResult({ status: "up_to_date", source: "github", sourceLabel: "GitHub" });
            ctx.__cinejoyUpdateCheckResult({ status: status, source: "", sourceLabel: "Not checked yet", retryAfterSeconds: 9 });
            assert.equal(st.updateSource, "github", rel + " " + status);
            assert.equal(st.updateSourceLabel, "GitHub", rel + " " + status);
            ctx.__cinejoyUpdateCheckResult({ status: "offline", source: "offline", sourceLabel: "Offline" });
            assert.equal(st.updateSourceLabel, "Offline", rel + " " + status);
        }
    }
});

test("an update that was taken back leaves the page", () => {
    for (const rel of PLATFORMS) {
        const ctx = page(rel);
        const st = ctx.__cinejoyUpdateBannerState;
        st.payload = { version: "1.0.8", mode: "apply" };
        ctx.__cinejoyShowUpdateBanner(null, true);
        ctx.__cinejoyUpdateCheckResult({ status: "up_to_date", message: "You're up to date.", source: "github", latestVersion: "1.0.6" });
        assert.equal(st.payload, null, rel);
        assert.equal(ctx.card.gone, true, rel);
        assert.equal(st.checkMessage, "You're up to date.", rel);
        assert.equal(st.latestVersion, "1.0.6", rel);
        assert.ok(ctx.synced >= 2, rel);
    }
});

test("a new update found later replaces the old answer in the settings", () => {
    for (const rel of PLATFORMS) {
        const ctx = page(rel);
        const st = ctx.__cinejoyUpdateBannerState;
        ctx.__cinejoyUpdateCheckResult({ status: "up_to_date", message: "You're up to date.", source: "github" });
        assert.equal(st.checkMessage, "You're up to date.", rel);
        ctx.__cinejoyShowUpdateBanner({ version: "1.0.9", mode: "apply" }, true);
        assert.equal(st.checkMessage, "", rel);
        for (const busy of ["checking", "downloading"]) {
            st.checkStatus = busy;
            st.checkMessage = "Working...";
            ctx.__cinejoyShowUpdateBanner({ version: "1.0.9", mode: "apply" }, true);
            assert.equal(st.checkMessage, "Working...", rel + " " + busy);
        }
    }
});

test("the page waits longer than both update servers together can take", () => {
    const slowest = { github: 18, tries: 2, mirror: 18 };
    const least = (slowest.github * slowest.tries + slowest.mirror) * 1000;
    for (const rel of PLATFORMS) {
        const src = fs.readFileSync(path.join(repoRoot, rel), "utf8");
        const limit = /message: "Update check timed out\. Please try again\."\s*\}\);\s*\}\s*\}, (\d+)\);/.exec(src);
        assert.ok(limit, rel);
        assert.ok(Number(limit[1]) > least, rel + " gives up after " + limit[1]);
    }
    const updater = fs.readFileSync(path.join(repoRoot, "app/src/main/java/pk/cinejoy/tv/GitHubUpdater.kt"), "utf8");
    assert.ok(updater.includes(".callTimeout(" + slowest.github + ", TimeUnit.SECONDS)"));
});
