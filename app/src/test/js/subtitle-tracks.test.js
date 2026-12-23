"use strict";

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

function prune(rel, list) {
    const src = fs.readFileSync(path.join(repoRoot, rel), "utf8").replace(/\)CJJS\w+",\s*LR"CJJS\w+\(/g, "");
    const start = src.indexOf("window.__cinejoyPruneSubtitleTracks = function");
    const end = src.indexOf("\n    };\n", start) + 7;
    const window = {};
    vm.runInNewContext(src.slice(start, end), { window });
    const video = {
        tracks: [],
        querySelectorAll() { return this.tracks.slice(); },
        removeChild(t) { this.tracks = this.tracks.filter((x) => x !== t); }
    };
    video.tracks = list.map((t) => ({
        src: t.src || "",
        parentNode: video,
        track: { mode: t.mode || "disabled", cues: t.cues ? { length: t.cues } : null },
        getAttribute: (name) => ({ srclang: t.lang, label: t.label, src: t.src }[name] || "")
    }));
    window.__cinejoyPruneSubtitleTracks(video);
    return video.tracks.map((t) => t.getAttribute("label"));
}

for (const rel of COPIES) {
    test("every subtitle language stays selectable, also past eight, in " + rel, () => {
        const list = [];
        for (let i = 0; i < 24; i++) {
            list.push({ src: "data:,WEBVTT", lang: "l" + i, label: "Language " + i });
        }
        assert.equal(prune(rel, list).length, 24);
        assert.equal(prune(rel, list.map((t, i) => ({ ...t, src: "https://cinejoy.pk/subs/" + i + ".vtt" }))).length, 24);
    });

    test("real copies of a subtitle are still removed and the shown one wins in " + rel, () => {
        assert.deepEqual(prune(rel, [
            { src: "https://cinejoy.pk/a.vtt", lang: "en", label: "A" },
            { src: "https://cinejoy.pk/a.vtt", lang: "en", label: "B", mode: "showing" },
            { src: "data:,WEBVTT", lang: "fr", label: "C" },
            { src: "data:,WEBVTT", lang: "fr", label: "C" },
            { src: "blob:https://cinejoy.pk/1", lang: "de", label: "D" },
            { src: "blob:https://cinejoy.pk/2", lang: "de", label: "D" }
        ]), ["B", "C", "D", "D"]);
    });
}
