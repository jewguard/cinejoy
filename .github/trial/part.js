const { wait, adb, say, connect, launch, until, TEXT, front, shotOf, follow, press, screenTexts, tapText, top, tapOn, use, NO_SOURCE_PAGE } = require("./lib.js");
const [part, code] = process.argv.slice(2);
const HOME = "https://cinejoy.pk";
function setup(kind, name) {
  use(name);
  adb("shell", "settings", "put", "global", "window_animation_scale", "0");
  adb("shell", "svc", "power", "stayon", "true");
  adb("shell", "wm", "size", "1080x1920");
  adb("shell", "wm", "density", "320");
  say("====", part, code, adb("install", "-g", "apps/" + kind + "-" + code + ".apk").trim().split("\n").pop());
}
const history = async (tab) => { const m = await tab.call("Page.getNavigationHistory", {}); return m.result && m.result.result ? "" : JSON.stringify(m.result ? { i: m.result.currentIndex, e: (m.result.entries || []).map((e) => e.url.replace(HOME, "")) } : m); };
async function back() {
  setup("tv", "pk.cinejoy.tv");
  let tab = await launch(NO_SOURCE_PAGE);
  await follow(tab, "movie page opens", 9);
  await shotOf(tab, "movie-" + code);
  for (let i = 0; i < 14; i++) { if ((await tab.js(`(document.querySelector(".cinejoy-tv-focus")||{}).innerText`) || "").trim() === "Play") break; await press(tab, "DPAD_UP", "find Play", 0.9); }
  await press(tab, "DPAD_CENTER", "Play", 2);
  if (!/watch/.test(await tab.js("location.pathname"))) { say("used a script click"); await tab.js(`[...document.querySelectorAll("button")].find(b=>b.innerText.trim()==="Play").click()`); }
  say("no source", await until(tab, TEXT("/couldn.t find/i"), 60), await history(tab));
  await wait(1500);
  await press(tab, "BACK", "no source", 5);
  say("history", await history(tab));
  if (/watch/.test(await tab.js("location.pathname"))) {
    await tab.js("history.back()");
    await follow(tab, "history.back from the page", 4);
    say("history", await history(tab));
  }
  if (/watch/.test(await tab.js("location.pathname"))) {
    await tab.js(`(function(){var b=[...document.querySelectorAll("button")].find(b=>b.innerText.trim()==="Go Back");var k=Object.keys(b).find(k=>k.indexOf("__reactProps")===0);b[k].onClick({preventDefault(){},stopPropagation(){}})})()`);
    await follow(tab, "the site's own Go Back", 4);
    say("history", await history(tab));
  }
  await shotOf(tab, "end-" + code);
}
async function crawl() {
  setup("tv", "pk.cinejoy.tv");
  let tab = await launch(HOME);
  await follow(tab, "home opens", 9);
  await shotOf(tab, "home-" + code);
  for (const k of ["DPAD_DOWN", "DPAD_DOWN", "DPAD_RIGHT"]) await press(tab, k, "home", 1);
  await press(tab, "DPAD_CENTER", "home card", 7);
  await shotOf(tab, "card-" + code);
  await press(tab, "BACK", "card page", 4);
  for (const [name, url, keys] of [
    ["empty lists", "/lists", ["DPAD_DOWN", "DPAD_RIGHT", "DPAD_UP", "DPAD_UP"]],
    ["page that does not exist", "/movie/999999999", ["DPAD_DOWN", "DPAD_RIGHT", "DPAD_CENTER"]],
    ["wrong address", "/nothing-here", ["DPAD_DOWN", "DPAD_RIGHT", "DPAD_CENTER"]],
    ["settings", "/settings", ["DPAD_DOWN", "DPAD_DOWN", "DPAD_RIGHT", "DPAD_DOWN"]]
  ]) {
    tab = await launch(HOME + url);
    if (!tab) { say(name, "has no page", front(), screenTexts().map((t) => t.text).join(" / ")); continue; }
    await follow(tab, name + " opens", 6);
    await shotOf(tab, name.replace(/ /g, "") + "-" + code);
    for (const k of keys) await press(tab, k, name, 1);
    await press(tab, "BACK", name, 4);
    if (front() === "app open") await press(tab, "BACK", name + " second", 3);
  }
  tab = await launch(HOME + "/search");
  await follow(tab, "search opens", 5);
  await tab.js(`document.querySelector("input").focus()`);
  adb("shell", "input", "text", "zzqqxxyyzz");
  await follow(tab, "nothing found", 5);
  await shotOf(tab, "nothingfound-" + code);
  for (const k of ["DPAD_DOWN", "DPAD_DOWN", "DPAD_UP", "DPAD_UP", "BACK", "BACK"]) await press(tab, k, "nothing found", 1.5);
  if (front() === "app open") { tab = await launch(HOME + "/search"); await wait(4000); await tab.js(`document.querySelector("input").focus()`); adb("shell", "input", "text", "office"); await wait(5000); say("results", await tab.js(`JSON.stringify([...document.querySelectorAll("main a[href*='/movie/'],main a[href*='/series/'],a[href*='/movie/'],a[href*='/series/']")].slice(0,6).map(a=>a.getAttribute("href").slice(0,26)))`)); await press(tab, "DPAD_DOWN", "results", 1.5); await press(tab, "DPAD_UP", "results", 1.5); }
}
async function phone() {
  setup("phone", "pk.cinejoy.mobile");
  let tab = await launch(HOME + "/lists");
  await wait(6000);
  say("file inputs", await tab.js(`JSON.stringify([...document.querySelectorAll("input[type=file]")].map(i=>[i.accept,i.multiple]))`));
  await tapOn(tab, "import a file");
  say("import opens", top());
  if (!/cinejoy/.test(top() || "")) { adb("shell", "input", "keyevent", "KEYCODE_BACK"); await wait(2000); say("import cancelled", top()); }
  await tab.js(`window.__clicks=[];(function(){var c=HTMLAnchorElement.prototype.click;var o=EventTarget.prototype.dispatchEvent;EventTarget.prototype.dispatchEvent=function(e){if(this.tagName==="A")window.__clicks.push("dispatch "+this.download+" "+this.isConnected);return o.apply(this,arguments)};HTMLAnchorElement.prototype.click=function(){window.__clicks.push("click "+this.download+" "+this.isConnected+" "+String(this.href).slice(0,8));return c.apply(this,arguments)}})()`);
  await tapOn(tab, "new list");
  await tab.js(`document.querySelector('[role=dialog] input').focus()`);
  adb("shell", "input", "text", "Evening");
  await wait(800);
  adb("shell", "input", "keyevent", "KEYCODE_ENTER");
  await wait(2500);
  say("list made", await tab.js(`/Evening/.test(document.body.innerText)`));
  await tapOn(tab, "more");
  await tapOn(tab, "export lists");
  say("export opens", top(), await tab.js("JSON.stringify(window.__clicks)"), "page says", await tab.js(`(document.body.innerText.match(/Exported[^\\n]*/)||[])[0]`));
  if (/documentsui/.test(top() || "")) {
    say("save screen", screenTexts().map((t) => t.text).join(" / "));
    say("pressed", tapText(/^save$/i));
    await wait(3000);
    say("files", adb("shell", "ls", "-l", "/sdcard/Download", "/sdcard/Documents").trim());
    const name = (adb("shell", "ls", "/sdcard/Download").trim().split("\n")[0] || "").trim();
    say("content", adb("shell", "head", "-c", "300", "/sdcard/Download/" + name));
    tab = await connect();
    await tab.js("localStorage.clear()");
    tab = await launch(HOME + "/lists");
    await wait(6000);
    say("lists cleared", await tab.js(`!/Evening/.test(document.body.innerText)`));
    await tapOn(tab, "import a file");
    say("import opens", top());
    await wait(1500);
    say("picker", screenTexts().map((t) => t.text).slice(0, 12).join(" / "));
    say("picked", tapText(new RegExp(name.slice(0, 8).replace(/[^a-z0-9]/gi, "."), "i")));
    await wait(4000);
    say("after import", top(), await tab.js(`JSON.stringify([/Evening/.test(document.body.innerText),document.body.innerText.slice(0,300)])`));
  }
  adb("shell", "svc", "wifi", "disable");
  adb("shell", "svc", "data", "disable");
  await wait(2500);
  use("pk.cinejoy.mobile");
  adb("shell", "am", "force-stop", "pk.cinejoy.mobile");
  require("./lib.js").setLast(HOME + "/movie/1828066");
  adb("shell", "am", "start", "-W", "-n", "pk.cinejoy.mobile/pk.cinejoy.tv.MainActivity");
  await wait(9000);
  say("offline", front(), screenTexts().map((t) => t.text).join(" / "));
  for (let i = 0; i < 2 && front() === "app open"; i++) { adb("shell", "input", "keyevent", "KEYCODE_BACK"); await wait(3500); say("offline back", front(), front() === "app open" ? screenTexts().map((t) => t.text).join(" / ") : ""); }
}
({ back, crawl, phone })[part]().then(() => process.exit(0), (e) => { console.log("RESULT failed", e.stack); process.exit(1); });
