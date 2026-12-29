const L = require("./lib.js");
const { wait, adb, say, connect, launch, until, front, shotOf, follow, press, screenTexts, tapText, top, tapOn, setLast } = L;
const { execFileSync } = require("child_process");
const fs = require("fs");
const HOST = "https://cinejoy.pk";
const S = "/series/259909-dexter-resurrection-2025", M = "/movie/1003596-avengers-doomsday-2026";
function screen(name) { adb("shell", "screencap", "-p", "/sdcard/s.png"); adb("pull", "/sdcard/s.png", "s.png"); try { execFileSync("python3", ["-c", "from PIL import Image; i=Image.open('s.png').convert('RGB'); i.thumbnail((860,860)); i.save('s.jpg',quality=45)"]); console.log("PIC", name, fs.readFileSync("s.jpg").toString("base64")); } catch (e) { say("no picture", name, String(e).slice(0, 100)); } }
const notes = () => { const t = adb("shell", "dumpsys", "window", "windows"); return (t.match(/Toast[^\n]*/g) || []).slice(0, 3).join(" "); };
const errors = (label) => { const x = adb("logcat", "-d", "-v", "brief").split("\n").filter((l) => /FATAL|AndroidRuntime|E\/chromium|CONSOLE.*rror|ActivityNotFound|WindowLeaked|cinejoy.*(crash|Exception)/i.test(l)); say(label, "log", JSON.stringify([...new Set(x)].slice(-12).map((l) => l.slice(0, 220)))); adb("logcat", "-c"); };
const WHERE = `(function(){var f=document.querySelector(".cinejoy-tv-focus");return JSON.stringify([location.href.slice(0,90),f?(f.getAttribute("aria-label")||f.innerText||f.tagName).replace(/\\s+/g," ").trim().slice(0,40):null,Math.round(scrollY)])})()`;
async function on(path) { let t = await launch(HOST + path); say("page", !!t, front()); if (!t || (await t.js("1+1")) !== 2) { say("again"); t = await launch(HOST + path); } if (!t) { say("no page", path, front()); screen("nopage"); return null; } await until(t, `document.querySelectorAll("button").length>3`, 40); await wait(3500); return t; }
async function btn(tab, label) {
  const p = JSON.parse(await tab.js(`(function(){var b=[].filter.call(document.querySelectorAll("button,a,[role=button]"),function(b){return ((b.getAttribute("aria-label")||"")+" "+b.innerText).toLowerCase().indexOf(${JSON.stringify(label.toLowerCase())})>=0&&b.getBoundingClientRect().width>8})[0];if(b)b.scrollIntoView({block:"center"});return JSON.stringify(!!b)})()`));
  if (!p) { say("no button", label); return false; }
  await wait(700);
  const r = JSON.parse(await tab.js(`(function(){var b=[].filter.call(document.querySelectorAll("button,a,[role=button]"),function(b){return ((b.getAttribute("aria-label")||"")+" "+b.innerText).toLowerCase().indexOf(${JSON.stringify(label.toLowerCase())})>=0&&b.getBoundingClientRect().width>8})[0];var r=b.getBoundingClientRect();return JSON.stringify([(r.left+r.width/2)*devicePixelRatio,(r.top+r.height/2)*devicePixelRatio])})()`));
  const o = webTop(); adb("shell", "input", "tap", String(Math.round(r[0] + o[0])), String(Math.round(r[1] + o[1])));
  await wait(2200);
  return true;
}
function webTop() { adb("shell", "uiautomator", "dump", "/sdcard/ui.xml"); const m = adb("shell", "cat", "/sdcard/ui.xml").match(/class="android.webkit.WebView"[^>]*?bounds="\[(\d+),(\d+)\]/); return m ? [Number(m[1]), Number(m[2])] : [0, 0]; }
const key = async (k, ms) => { adb("shell", "input", "keyevent", "KEYCODE_" + k); await wait(ms || 1500); };
let LAST = "";
const phone = {
  youtube: async () => {
    const t = await on(S); for (let i = 0; i < 12 && (await t.js("!!document.querySelector('a.recap-card')")) !== true; i++) { await t.js("window.scrollBy(0,500)"); await wait(1500); } say("card", await t.js("(function(){var c=document.querySelector('a.recap-card');return c?c.innerText.slice(0,60):'none'})()")); await btn(t, "Season 1 Recap"); await wait(7000); screen("yt_recap"); const L = `JSON.stringify([].filter.call(document.querySelectorAll("a[target=_blank]"),function(a){return /YouTube/.test(a.innerText)&&!a.getAttribute("aria-haspopup")}).map(function(a){return a.innerText.trim()+" "+a.href}))`; say("links", await t.js(L));
    await btn(t, "YouTube"); await wait(4000); say("after YouTube ->", top(), notes(), front()); screen("yt_after"); await key("BACK", 2500); say("Back ->", top(), front(), await t.js("location.pathname")); errors("youtube");
  },
  look: async () => {
    const file = fs.readdirSync("released").find((f) => /android|mobile|phone/i.test(f) && /apk$/.test(f)); say("released file", file, fs.readdirSync("released").join()); adb("uninstall", "pk.cinejoy.mobile"); say(adb("install", "-g", "released/" + file).trim().split("\n").pop());
    adb("shell", "am", "start", "-W", "-n", "pk.cinejoy.mobile" + "/pk.cinejoy.tv.MainActivity"); await wait(2500); screen("rel_2s"); await wait(12000); screen("rel_14s"); say("after 14 s", front(), top(), "process", adb("shell", "pidof", "pk.cinejoy.tv", "pk.cinejoy.mobile").trim(), JSON.stringify(adb("logcat", "-b", "events", "-d").split("\n").filter((l) => /cinejoy|am_crash|am_proc_died|wm_on_top_resumed/i.test(l)).slice(-14).map((l) => l.slice(6, 170)))); adb("shell", "am", "start", "-W", "-n", (top() || "").includes("cinejoy") ? top() : LAST); await wait(9000); say("second start", front(), top()); screen("rel_second"); say("texts", JSON.stringify(screenTexts().slice(0, 12).map((t) => t.text)), "web view at", webTop().join()); await key("HOME", 2000); adb("shell", "am", "start", "-W", "-n", "pk.cinejoy.mobile" + "/pk.cinejoy.tv.MainActivity"); await wait(3000); screen("rel_again"); adb("shell", "settings", "put", "system", "font_scale", "1.3"); await wait(2500); screen("rel_bigtext"); adb("shell", "settings", "put", "system", "font_scale", "1.0"); await wait(1500); errors("look");
  },
  trailer: async () => {
    let t = await on("/movie/155-the-dark-knight-2008"); const F = `JSON.stringify([].map.call(document.querySelectorAll("iframe"),function(f){return f.src.slice(0,90)+" "+f.clientWidth+"x"+f.clientHeight}))`;
    await btn(t, "Trailer"); await wait(9000); say("trailer", await t.js(F), front()); screen("trailer"); await key("BACK", 1500); say("Back", await t.js("location.pathname"), await t.js(F)); screen("trailer_back");
    errors("trailer");
  },
  links: async () => {
    let t = await on("/settings"); if (!t) return;
    say("page opened", await t.js("location.pathname"));
    if (!/settings/.test(await t.js("location.pathname"))) { await t.js("location.assign('/settings')"); await wait(5000); t = await connect(true); }
    await until(t, `[].some.call(document.querySelectorAll("button"),function(b){return /connect/i.test(b.innerText)})`, 40); await wait(1500);
    await btn(t, "Connect"); await wait(5000); t = await connect(true); say("Trakt Connect ->", await t.js("location.href.slice(0,60)"), front()); screen("trakt"); await key("BACK", 4000); t = await connect(true); say("Back ->", t ? await t.js("location.href.slice(0,60)") : "none", front());
    await t.js(`(function(){var a=document.querySelectorAll('a[href^="mailto:"]');a[a.length-1].scrollIntoView({block:"center"})})()`); await wait(800); await btn(t, "contact@cinejoy.pk"); await wait(1500); say("mail link ->", top(), notes()); screen("mail"); if (!/cinejoy/.test(top() || "")) await key("BACK");
    errors("links");
  },
  lists: async () => {
    let t = await on("/movies"); t = await on(S);
    for (const l of ["Add to list", "Download"]) { await btn(t, l); await wait(1200); screen(l.replace(/ /g, "_")); await key("BACK", 1500); say("Back with", l, "open ->", await t.js("location.pathname"), "windows left", await t.js(`[].filter.call(document.querySelectorAll('div.fixed.inset-0,[role=dialog]'),function(e){return (parseInt(getComputedStyle(e).zIndex)||0)>=100||e.getAttribute("role")==="dialog"}).length`), front()); screen(l.replace(/ /g, "_") + "_back"); }
    errors("lists");
  },
  back: async () => {
    let t = await on(S);
    for (const l of ["View Ratings", "Season 1", "Add to list", "Download"]) { await btn(t, l); await key("BACK", 1500); say("Back with", l, "open ->", await t.js("location.pathname"), "windows left", await t.js(`[].filter.call(document.querySelectorAll('div.fixed.inset-0,[role=dialog]'),function(e){return (parseInt(getComputedStyle(e).zIndex)||0)>=100||e.getAttribute("role")==="dialog"}).length`), front()); if (!/^\/series\//.test(await t.js("location.pathname"))) t = await on(S); }
    await key("BACK", 2500); say("Back on the page itself ->", front(), t ? await t.js("location.pathname").catch(() => "") : ""); errors("back");
  },
  rotate: async () => {
    adb("shell", "settings", "put", "system", "accelerometer_rotation", "0");
    let t = await on("/settings"); adb("shell", "settings", "put", "system", "user_rotation", "1"); await wait(3000); say("turned", await t.js("innerWidth+'x'+innerHeight"), front()); screen("land");
    await btn(t, "English"); await wait(500); say("menu open", await t.js("document.querySelectorAll('.menu-panel').length")); await key("BACK", 1500); say("Back in landscape", await t.js("document.querySelectorAll('.menu-panel').length+' '+location.pathname"), front());
    if (!/settings/.test(await t.js("location.pathname"))) t = await on("/settings");
    await t.js("location.assign('/settings/player')"); await wait(4000); t = await connect(true); await until(t, `document.querySelectorAll("button").length>12`, 40); await wait(2500); screen("land_player"); say("windows on the page", await t.js(`JSON.stringify([].filter.call(document.querySelectorAll('.preview,.login-backdrop,.settings-popover,.episode-popover,.server-panel,[role="dialog"],[aria-modal="true"],[role="menu"],div[class*="fixed"][class*="inset-0"]'),function(e){return e.getBoundingClientRect().width>0}).map(function(e){var s=getComputedStyle(e);return String(e.className).slice(0,60)+"|"+s.position+"|"+s.zIndex+"|"+s.pointerEvents+"|"+!!e.querySelector("button")}))`), "web view at", webTop().join()); await key("BACK", 2500); say("Back from Player Controls", await t.js("location.pathname"));
    adb("shell", "settings", "put", "system", "user_rotation", "0"); await wait(2500); say("turned back", await t.js("innerWidth+'x'+innerHeight"), front()); errors("rotate");
  },
  files: async () => {
    let t = await on("/lists"); await btn(t, "Import a file"); await wait(1500); say("import ->", top()); screen("import"); await key("BACK", 2000); say("Back ->", top()); await btn(t, "Import a file"); await wait(1500); say("import again ->", top()); await key("BACK", 2000);
    await btn(t, "New list"); await wait(500); adb("shell", "input", "text", "abc"); await wait(800); screen("newlist"); await btn(t, "Create list"); await wait(2500); say("after create", await t.js("location.pathname+' '+document.body.innerText.replace(/\\s+/g,' ').slice(0,300)")); screen("list"); errors("files");
    say("list buttons", await t.js(`JSON.stringify([].map.call(document.querySelectorAll("button,a"),function(b){return (b.getAttribute("aria-label")||b.innerText).replace(/\\s+/g," ").slice(0,30)}))`));
  },
  player: async () => {
    let t = await on("/watch/tv/1396/1/1"); const V = `(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused?"paused":"playing",v.currentTime.toFixed(1),(v.error||{}).code].join():"none "+document.body.innerText.slice(0,80)})()`;
    for (let i = 0; i < 30 && !/playing/.test(await t.js(V)); i++) await wait(1500);
    say("video", await t.js(V)); screen("play");
    for (const l of ["Settings", "Subtitles", "Episodes", "Servers"]) { adb("shell", "input", "tap", "500", "700"); await wait(700); await btn(t, l); await wait(700); const open = await t.js(`document.querySelectorAll(".settings-popover,.server-panel,[role=dialog]").length`); await key("BACK", 1500); say("player", l, "open", open, "after Back", await t.js(`document.querySelectorAll(".settings-popover,.server-panel,[role=dialog]").length+" "+location.pathname`), front()); if (!/watch/.test(await t.js("location.pathname"))) { t = await on("/watch/tv/1396/1/1"); for (let i = 0; i < 30 && !/playing/.test(await t.js(V)); i++) await wait(1500); } }
    await key("HOME", 3000); say("after Home", (adb("shell", "dumpsys", "activity", "activities").match(/mode=pinned|windowingMode=pinned|pinned/i) || ["not in a small window"])[0]); screen("pip"); say("video", await t.js(V)); adb("shell", "am", "start", "-n", "pk.cinejoy.mobile/pk.cinejoy.tv.MainActivity"); await wait(3000); say("back in app", front(), await t.js(V)); screen("pipback"); errors("player");
  },
  offline: async () => {
    let t = await on("/movies"); adb("shell", "cmd", "connectivity", "airplane-mode", "enable"); await wait(2500); await btn(t, "Home"); await wait(4000); screen("offline_nav"); say("offline: page", await t.js("location.pathname+' '+document.body.innerText.replace(/\\s+/g,' ').slice(0,160)")); await t.js("location.reload()"); await wait(6000); say("offline reload", JSON.stringify(screenTexts().map((x) => x.text).slice(0, 12)), front()); screen("offline"); adb("shell", "cmd", "connectivity", "airplane-mode", "disable"); await wait(16000); t = await connect(true); say("online again", t ? await t.js("location.pathname+' '+document.querySelectorAll('button').length") : "none", JSON.stringify(screenTexts().map((x) => x.text).slice(0, 6))); screen("online"); errors("offline");
  },
};
const tv = {
  episode: async () => {
    const t = await on(S); for (let i = 0; i < 9 && !/Season 1/.test(JSON.parse(await t.js(WHERE))[1] || ""); i++) await key("DPAD_DOWN", 500); say("at", await t.js(WHERE)); await key("DPAD_DOWN", 700); say("Down ->", await t.js(WHERE)); screen("tv_ep"); await key("DPAD_RIGHT", 600); say("Right ->", await t.js(WHERE)); await key("DPAD_LEFT", 600); await key("DPAD_UP", 600); say("Up ->", await t.js(WHERE)); await key("DPAD_DOWN", 600); await key("DPAD_CENTER", 5000); say("OK ->", await t.js("location.pathname")); await key("BACK", 3000); say("Back ->", await t.js(WHERE), front()); errors("episode");
  },
  youtube: async () => {
    const t = await on(S); for (let i = 0; i < 14 && !/Recaps for/.test(JSON.parse(await t.js(WHERE))[1] || ""); i++) await key("DPAD_DOWN", 500); say("at", await t.js(WHERE)); await key("DPAD_DOWN", 600); for (let i = 0; i < 3 && !/Recap \||Recap|Season/.test(JSON.parse(await t.js(WHERE))[1] || ""); i++) await key("DPAD_UP", 600); say("card", await t.js(WHERE)); await key("DPAD_CENTER", 8000); say("window", await t.js(WHERE)); screen("tv_recap"); await key("DPAD_CENTER", 4000); say("after OK on YouTube ->", top(), notes(), front(), JSON.stringify(screenTexts().slice(0, 6).map((x) => x.text))); screen("tv_yt"); if (!/cinejoy/.test(top() || "")) await key("BACK", 2500); say("Back ->", await t.js(WHERE), front()); errors("youtube");
  },
  look: async () => {
    const file = fs.readdirSync("released").find((f) => /tv|fire/i.test(f) && /apk$/.test(f)); say("released file", file, fs.readdirSync("released").join()); adb("uninstall", "pk.cinejoy.tv"); say(adb("install", "-g", "released/" + file).trim().split("\n").pop());
    adb("shell", "am", "start", "-W", "-n", "pk.cinejoy.tv" + "/pk.cinejoy.tv.MainActivity"); await wait(2500); screen("rel_2s"); await wait(12000); screen("rel_14s"); say("after 14 s", front(), top(), "process", adb("shell", "pidof", "pk.cinejoy.tv", "pk.cinejoy.mobile").trim(), JSON.stringify(adb("logcat", "-b", "events", "-d").split("\n").filter((l) => /cinejoy|am_crash|am_proc_died|wm_on_top_resumed/i.test(l)).slice(-14).map((l) => l.slice(6, 170)))); adb("shell", "am", "start", "-W", "-n", (top() || "").includes("cinejoy") ? top() : LAST); await wait(9000); say("second start", front(), top()); screen("rel_second"); say("texts", JSON.stringify(screenTexts().slice(0, 12).map((t) => t.text)), "web view at", webTop().join()); await key("HOME", 2000); adb("shell", "am", "start", "-W", "-n", "pk.cinejoy.tv" + "/pk.cinejoy.tv.MainActivity"); await wait(3000); screen("rel_again"); adb("shell", "settings", "put", "system", "font_scale", "1.3"); await wait(2500); screen("rel_bigtext"); adb("shell", "settings", "put", "system", "font_scale", "1.0"); await wait(1500); errors("look");
  },
  trailer: async () => {
    let t = await on("/movie/155-the-dark-knight-2008"); const F = `JSON.stringify([].map.call(document.querySelectorAll("iframe"),function(f){return f.src.slice(0,90)+" "+f.clientWidth+"x"+f.clientHeight}))`;
    for (let i = 0; i < 16 && !/Trailer/.test(JSON.parse(await t.js(WHERE))[1] || ""); i++) await key("DPAD_DOWN", 450); say("at", await t.js(WHERE)); await key("DPAD_CENTER", 800); await wait(9000); say("trailer", await t.js(F), front()); screen("trailer"); await key("BACK", 1500); say("Back", await t.js("location.pathname"), await t.js(F)); screen("trailer_back");
    errors("trailer");
  },
  walk: async () => {
    let t = await on("/settings"); await follow(t, "start", 2); const seen = []; for (let i = 0; i < 40; i++) { await key("DPAD_DOWN", 350); seen.push(JSON.parse(await t.js(WHERE)).slice(1).join("@")); } say("down", JSON.stringify(seen)); const up = []; for (let i = 0; i < 44; i++) { await key("DPAD_UP", 350); up.push(JSON.parse(await t.js(WHERE)).slice(1).join("@")); } say("up", JSON.stringify(up)); screen("tv_walk"); errors("walk");
  },
  back: async () => {
    let t = await on("/settings"); const at = async (l) => { await t.js(`(function(){var b=[].filter.call(document.querySelectorAll("button"),function(b){return b.innerText.trim()===${JSON.stringify(l)}})[0];window.scrollTo(0,b.getBoundingClientRect().top+scrollY-300)})()`); };
    for (let i = 0; i < 8; i++) { await key("DPAD_DOWN", 400); }
    say("before", await t.js(WHERE)); for (let i = 0; i < 12 && !/English/.test(await t.js(WHERE)); i++) await key("DPAD_DOWN", 400);
    await key("DPAD_CENTER", 1200); say("menu", await t.js("document.querySelectorAll('.menu-panel').length"), await t.js(WHERE)); await key("BACK", 1200); say("after Back", await t.js("document.querySelectorAll('.menu-panel').length"), await t.js(WHERE), front());
    await t.js("location.assign('/settings/player')"); await wait(7000); t = await connect(true); say("player settings", await t.js(WHERE)); for (const k of ["DPAD_DOWN", "DPAD_UP", "DPAD_UP", "DPAD_UP"]) { await key(k, 500); say(k, await t.js(WHERE)); } await key("BACK", 2500); say("Back", await t.js(WHERE), front()); screen("tv_back"); errors("back");
  },
  trakt: async () => {
    let t = await on("/settings"); for (let i = 0; i < 6 && !/Connect/.test(await t.js(WHERE)); i++) await key("DPAD_DOWN", 500); say("at", await t.js(WHERE)); await key("DPAD_CENTER", 8000); t = await connect(true); say("Trakt ->", await t.js("location.href.slice(0,80)")); screen("tv_trakt"); const A = `(function(){var a=document.activeElement;return a?a.tagName+" "+(a.name||a.id||a.innerText||"").slice(0,40)+" y"+Math.round(scrollY):"none"})()`; for (const k of ["DPAD_DOWN", "DPAD_DOWN", "DPAD_DOWN", "DPAD_RIGHT", "DPAD_DOWN"]) { await key(k, 700); say(k, await t.js(A)); } screen("tv_trakt2"); await key("BACK", 4000); t = await connect(true); say("Back ->", t ? await t.js("location.href.slice(0,80)") : "none", front()); errors("trakt");
    await t.js(`(function(){var a=document.querySelectorAll('a[href^="mailto:"]');a[a.length-1].scrollIntoView({block:"center"})})()`); for (let i = 0; i < 60 && !/contact@/.test(await t.js(WHERE)); i++) await key("DPAD_DOWN", 300); await key("DPAD_CENTER", 2500); say("mail link on TV ->", top(), notes()); screen("tv_mail");
  },
  files: async () => { let t = await on("/lists"); for (let i = 0; i < 12 && !/Import/.test(await t.js(WHERE)); i++) await key(i % 3 === 2 ? "DPAD_RIGHT" : "DPAD_DOWN", 450); say("at", await t.js(WHERE)); await key("DPAD_CENTER", 3000); say("import on TV ->", top(), notes()); screen("tv_import"); errors("files"); },
  player: async () => {
    let t = await on("/watch/tv/1396/1/1"); const V = `(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused?"paused":"playing",v.currentTime.toFixed(1),(v.error||{}).code].join():"none "+document.body.innerText.slice(0,80)})()`;
    for (let i = 0; i < 30 && !/playing/.test(await t.js(V)); i++) await wait(1500);
    say("video", await t.js(V)); for (const k of ["DPAD_DOWN", "DPAD_DOWN", "DPAD_RIGHT", "DPAD_RIGHT", "DPAD_RIGHT", "DPAD_RIGHT", "DPAD_RIGHT"]) { await key(k, 500); say(k, await t.js(WHERE)); }
    await key("DPAD_CENTER", 1200); say("open", await t.js(`document.querySelectorAll(".settings-popover,.server-panel,[role=dialog]").length`), await t.js(WHERE)); screen("tv_panel"); await key("BACK", 1500); say("Back", await t.js(`document.querySelectorAll(".settings-popover,.server-panel,[role=dialog]").length+" "+location.pathname`), await t.js(V)); await key("MEDIA_PLAY_PAUSE", 1500); say("pause", await t.js(V)); await key("MEDIA_PLAY_PAUSE", 1500); say("play", await t.js(V)); await key("BACK", 2500); say("Back again", await t.js("location.pathname"), front()); errors("player");
  },
};
(async () => {
  const [kind, parts] = process.argv.slice(2);
  LAST = (kind === "tv" ? "pk.cinejoy.tv" : "pk.cinejoy.mobile") + "/pk.cinejoy.tv.MainActivity";
  L.use(kind === "tv" ? "pk.cinejoy.tv" : "pk.cinejoy.mobile");
  say(kind, adb("install", "-r", "-g", "apps/" + kind + ".apk").trim().split("\n").pop(), adb("shell", "wm", "size").trim(), adb("shell", "dumpsys", "webviewupdate").match(/Current WebView package[^\n]*/));
  adb("shell", "settings", "put", "secure", "immersive_mode_confirmations", "confirmed"); adb("logcat", "-c");
  for (const p of parts.split(",")) { say("=====", p); try { await (kind === "tv" ? tv : phone)[p](); } catch (e) { say(p, "FAILED", String(e.stack).slice(0, 400)); screen("failed_" + p); } }
  process.exit(0);
})();
