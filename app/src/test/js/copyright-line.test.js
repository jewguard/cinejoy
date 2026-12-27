"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const crypto = require("node:crypto");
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
const LINE = "\u00a9 2026 CineJoy";

function read(rel) {
    return fs.readFileSync(path.join(repoRoot, rel), "utf8");
}

function versionRow(rel) {
    const src = read(rel).replace(/\)CJJS\d+",\s*LR"CJJS\d+\(/g, "");
    const start = src.indexOf("function makeSettingsMetaRow(");
    const maker = src.slice(start, src.indexOf("function makeSettingsToggleRow(", start));
    const row = src.match(/var curVerRow = makeSettingsMetaRow\(.*\);/);
    assert.ok(start >= 0 && row, "the version row is missing in " + rel);
    const node = () => ({ children: [], style: {}, setAttribute() {}, appendChild(child) { this.children.push(child); } });
    const ctx = { document: { createElement: node }, sc: "", hasScope: true };
    vm.createContext(ctx);
    vm.runInContext(maker + row[0], ctx);
    return ctx.curVerRow.children[0].children.map((child) => child.textContent);
}

test("the version row in settings holds the copyright line on every platform", () => {
    for (const rel of PLATFORMS) {
        assert.deepEqual(versionRow(rel), ["Current Version", "Installed app version. " + LINE + ", GPL v3."], rel);
        assert.equal(read(rel).split(LINE).length, 2, rel);
    }
});

test("the app details name the holder, the year and the license", () => {
    const words = LINE + ". Licensed under GPL v3.";
    for (const rel of ["ios/CineJoy/Info.plist", "macos/CineJoy/Info.plist"]) {
        assert.match(read(rel), new RegExp("<key>NSHumanReadableCopyright</key>\\s*<string>" + words.replace(/\./g, "\\.") + "</string>"), rel);
    }
    assert.ok(read("windows/src/app.rc").includes("VALUE \"LegalCopyright\", L\"" + words.replace("\u00a9", "\\x00A9") + "\""));
});

test("the README and the shipped notices hold the line and the GPL text stays as published", () => {
    assert.ok(read("README.md").includes("## License\n\n" + LINE + "\n\nReleased under the [GNU General Public License v3.0](LICENSE)"));
    assert.ok(read("notices/THIRD_PARTY_NOTICES.txt").includes("The CineJoy app code is " + LINE + ".\n"));
    assert.equal(crypto.createHash("sha256").update(read("LICENSE")).digest("hex"), "3972dc9744f6499f0f9b2dbf76696f2ae7ad8af9b23dde66d6af86c9dfb36986");
});
