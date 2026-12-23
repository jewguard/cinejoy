"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const repoRoot = path.resolve(__dirname, "../../../..");

function read(rel) {
    return fs.readFileSync(path.join(repoRoot, rel), "utf8");
}

function kotlinFunction(src, signature) {
    const start = src.indexOf(signature);
    assert.ok(start >= 0, signature + " missing");
    let depth = 0;
    for (let i = src.indexOf("{", start); i < src.length; i++) {
        if (src[i] === "{") depth++;
        if (src[i] === "}") {
            depth--;
            if (depth === 0) return src.slice(start, i + 1);
        }
    }
    assert.fail(signature + " has no end");
}

test("closing the picture in picture window stops the native and web video", () => {
    const main = read("app/src/main/java/pk/cinejoy/tv/MainActivity.kt");
    const changed = kotlinFunction(main, "override fun onPictureInPictureModeChanged(");
    const closedBranch = changed.indexOf("!lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)");
    assert.ok(closedBranch >= 0, "a PiP exit after onStop is the close button");
    assert.ok(changed.indexOf("releaseMediaAfterPipClosed()", closedBranch) > closedBranch);
    const release = kotlinFunction(main, "private fun releaseMediaAfterPipClosed()");
    assert.ok(release.indexOf("releaseForBackground(evenInPip = true)") >= 0);
    assert.ok(release.indexOf("pauseWebViewForBackground()") >= 0);
    const webPause = kotlinFunction(main, "private fun pauseWebViewForBackground()");
    assert.ok(webPause.indexOf("SpatialNavigationEngine.releaseMediaForBackground(") >= 0);

    const player = read("app/src/main/java/pk/cinejoy/tv/CineJoyExoPlayerController.kt");
    const background = kotlinFunction(player, "fun releaseForBackground(evenInPip: Boolean = false)");
    assert.ok(background.indexOf("if (!evenInPip && isInPipProvider())") >= 0);
    const stopped = kotlinFunction(player, "override fun onStop(owner: LifecycleOwner)");
    assert.ok(stopped.indexOf("releaseForBackground()") >= 0, "a normal stop still keeps PiP playback going");
});

test("a native video paused before going to the background stays paused when the app returns", () => {
    const player = read("app/src/main/java/pk/cinejoy/tv/CineJoyExoPlayerController.kt");
    const background = kotlinFunction(player, "fun releaseForBackground(evenInPip: Boolean = false)");
    assert.ok(background.indexOf("resumePlayWhenReady = player.playWhenReady") >= 0);
    assert.ok(background.indexOf("resumePlayWhenReady = player.playWhenReady") < background.indexOf("releasePlayerInstance()"));
    const prepare = kotlinFunction(player, "private fun prepareAndPlay(");
    assert.equal((prepare.match(/player\.playWhenReady = true/g) || []).length, 0, "prepare must not force play");
    assert.ok(/player\.playWhenReady = resumePlayWhenReady\s*\n\s*resumePlayWhenReady = true/.test(prepare), "a later retry plays again");
    const open = kotlinFunction(player, "fun openStream(");
    assert.ok(open.indexOf("resumePlayWhenReady = true") >= 0, "a new stream always starts playing");
});

test("the browser's own error page never hides the app's offline screen", () => {
    const client = read("app/src/main/java/pk/cinejoy/tv/CineJoyWebViewClient.kt");
    const visible = kotlinFunction(client, "override fun onPageCommitVisible(");
    assert.ok(/loadState\.shouldReportReady\(\)\) \{\s*onPageVisible\(view, url\)/.test(visible));
});
