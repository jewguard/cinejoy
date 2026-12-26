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
const NATIVE = async (tab) => (await history(tab)) + " gesture " + (await tab.js("navigator.userActivation?navigator.userActivation.hasBeenActive:null"));
const atWatch = async (tab) => /^\/watch\/movie\/1828066/.test(await tab.js("location.pathname"));
async function play(tab) {
  const ring = ((await tab.js(`(document.querySelector(".cinejoy-tv-focus")||{}).innerText`)) || "").trim();
  if (ring === "Play" && /1828066/.test(await tab.js("location.pathname"))) await press(tab, "DPAD_CENTER", "OK on Play", 2);
  else { say("ring is on", ring, "so a script click"); await tab.js(`/1828066/.test(location.pathname)&&[...document.querySelectorAll("button")].find(b=>b.innerText.trim()==="Play").click()`); }
  say("no source", await until(tab, TEXT("/couldn.t find/i"), 60), await NATIVE(tab));
  await wait(1600);
}
async function back() {
  setup("tv", "pk.cinejoy.tv");
  let tab = await launch(HOME);
  await follow(tab, "home opens", 14);
  await press(tab, "DPAD_DOWN", "home", 2);
  for (let i = 0; i < 6 && !/\d\.\d$/.test((await tab.js(`(document.querySelector(".cinejoy-tv-focus")||{}).innerText`) || "").trim()); i++) await press(tab, "DPAD_DOWN", "home", 1);
  await press(tab, "DPAD_CENTER", "home card", 7);
  say("before Back", await NATIVE(tab));
  await press(tab, "BACK", "movie page from home", 5);
  if (front() === "app open") { say("after Back", await NATIVE(tab)); await press(tab, "BACK", "home again", 4); }
  tab = await launch(NO_SOURCE_PAGE);
  await until(tab, `[...document.querySelectorAll("button")].some(b=>b.innerText.trim()==="Play")`, 40);
  await follow(tab, "movie page opens", 4);
  await play(tab);
  await press(tab, "BACK", "no source", 5);
  say("after Back", await NATIVE(tab));
  if (await atWatch(tab)) { await tab.js("history.go(-1)"); await follow(tab, "history.go from the page", 4); }
  if (/^\/movie\/1828066/.test(await tab.js("location.pathname"))) {
    await wait(1500);
    await play(tab);
    if (await atWatch(tab)) {
      await press(tab, "DPAD_CENTER", "OK on Go Back", 5);
      say("after Go Back", await NATIVE(tab));
      await press(tab, "BACK", "movie page", 4);
    }
  }
  if (front() === "app open") { tab = await connect(); await press(tab, "BACK", "last", 4); }
}
const ringText = async (tab) => ((await tab.js(`(document.querySelector(".cinejoy-tv-focus")||{}).innerText`)) || "").trim().replace(/\s+/g, " ");
async function toCard(tab, label) {
  for (let i = 0; i < 14; i++) {
    const ring = await ringText(tab);
    if (/ \d{4} \d\.\d$/.test(ring)) return ring;
    adb("shell", "input", "keyevent", "KEYCODE_DPAD_DOWN");
    await wait(900);
  }
  return null;
}
function why() {
  say("exit", adb("shell", "dumpsys", "activity", "exit-info", "pk.cinejoy.tv").split("\n").filter((l) => /reason|description|timestamp|importance/.test(l)).slice(0, 8).join(" | "));
  say("activity log", adb("logcat", "-d", "-b", "events", "-v", "time").split("\n").filter((l) => /cinejoy/.test(l) && /wm_|am_/.test(l)).slice(-14).join(" || ").slice(0, 3000));
  say("crash log", adb("logcat", "-d", "-b", "crash", "-v", "time").split("\n").slice(0, 40).join(" || ").slice(0, 3000));
}
async function home() {
  setup("tv", "pk.cinejoy.tv");
  for (let turn = 1; turn <= 3; turn++) {
    adb("logcat", "-c");
    const tab = await launch(HOME);
    await follow(tab, turn + " home opens", 12);
    say(turn, "card", await toCard(tab));
    if (!/ \d{4} \d\.\d$/.test(await ringText(tab))) continue;
    await press(tab, "DPAD_CENTER", turn + " card", 6);
    say(await NATIVE(tab));
    await press(tab, "BACK", turn + " title page", 9);
    say(await NATIVE(tab));
    if (front() !== "app open") { why(); continue; }
    if (turn === 1) { await press(tab, "BACK", turn + " home", 4); continue; }
    say(turn, "second card", await toCard(tab));
    if (!/ \d{4} \d\.\d$/.test(await ringText(tab))) continue;
    await press(tab, "DPAD_CENTER", turn + " second card", 6);
    say(await NATIVE(tab));
    await press(tab, "BACK", turn + " second title page", 6);
    if (front() !== "app open") why();
  }
}
async function lost() {
  setup("tv", "pk.cinejoy.tv");
  const tab = await launch(HOME);
  await wait(12000);
  say("card", await toCard(tab));
  await press(tab, "DPAD_CENTER", "card", 6);
  say(await NATIVE(tab));
  if (/^\/watch/.test(await tab.js("location.pathname"))) return;
  adb("shell", "svc", "wifi", "disable");
  adb("shell", "svc", "data", "disable");
  await wait(2500);
  await tab.js("setTimeout(function(){location.reload()},50)");
  const what = () => front() + " " + (front() === "app open" ? screenTexts().map((t) => t.text).join(" / ").slice(0, 330) : top());
  for (let i = 0; i < 4; i++) {
    await wait(3500);
    say("offline", what());
    say("page", await tab.js(`JSON.stringify([location.href.slice(0,60),document.title,(document.body||{}).innerText?document.body.innerText.length:0,document.readyState,!!navigator.serviceWorker&&!!navigator.serviceWorker.controller])`));
  }
  for (let i = 0; i < 5 && front() === "app open"; i++) { adb("shell", "input", "keyevent", "KEYCODE_BACK"); await wait(5000); say("offline back", what()); }
  adb("shell", "svc", "wifi", "enable");
  adb("shell", "svc", "data", "enable");
  await wait(3000);
  if (front() !== "app open") why();
}
async function loading() {
  setup("tv", "pk.cinejoy.tv");
  for (const slow of [true, true]) {
    const tab = await launch(NO_SOURCE_PAGE);
    await until(tab, `[...document.querySelectorAll("button")].some(b=>b.innerText.trim()==="Play")`, 40);
    adb("shell", "input", "keyevent", "KEYCODE_DPAD_UP");
    await wait(1500);
    adb("shell", "input", "keyevent", "KEYCODE_DPAD_UP");
    await wait(1500);
    for (let i = 0; i < 6 && (await ringText(tab)) !== "Play"; i++) { adb("shell", "input", "keyevent", "KEYCODE_DPAD_DOWN"); await wait(1000); }
    say("ring", await ringText(tab), "slow", slow);
    if ((await ringText(tab)) !== "Play") return;
    if (slow) { await tab.call("Network.enable", {}); await tab.call("Network.emulateNetworkConditions", { offline: false, latency: 4000, downloadThroughput: 60000, uploadThroughput: 60000 }); }
    adb("shell", "input", "keyevent", "KEYCODE_DPAD_CENTER");
    const ready = await until(tab, `/^\\/watch\\/movie\\/1828066/.test(location.pathname)`, 20);
    for (const ms of [1500, 1300, 1300]) {
      await wait(ms);
      say("watch page", ready, "message up", await tab.js(TEXT("/couldn.t find/i")), "ring", await ringText(tab), "video", await tab.js("!!document.querySelector('video')"));
      say("page", await tab.js(`(function(){var b=[...document.querySelectorAll("button,a")].find(b=>/go back/i.test(b.innerText+(b.getAttribute("aria-label")||"")));var up=[];for(var e=b;e&&e!==document.documentElement;e=e.parentElement){var c=getComputedStyle(e),r=e.getBoundingClientRect();up.push(e.tagName+"."+String(e.className).slice(0,90)+" "+c.position+" z"+c.zIndex+" "+[r.left,r.top,r.width,r.height].map(Math.round)+" role "+e.getAttribute("role"))}return JSON.stringify({text:document.body.innerText.slice(0,400),len:document.body.innerText.length,err:window.__cinejoyIsErrorPage&&window.__cinejoyIsErrorPage(),up:up,buttons:[...document.querySelectorAll("button,a")].map(b=>(b.innerText||b.getAttribute("aria-label")||"").trim().slice(0,20)).slice(0,20)})})()`));
      await press(tab, "DPAD_CENTER", "second OK", 2);
      if (!(await atWatch(tab))) break;
    }
    if (await atWatch(tab)) {
      say("no source", await until(tab, TEXT("/couldn.t find/i"), 60));
      await wait(1500);
      await press(tab, "DPAD_CENTER", "OK on Go Back", 4);
    }
  }
}
async function crawl() {
  setup("tv", "pk.cinejoy.tv");
  const tab = await launch(HOME);
  await until(tab, `document.querySelectorAll('a[href^="/provider"]').length>0`, 40);
  await wait(5000);
  const links = JSON.parse(await tab.js(`JSON.stringify([...new Set([...document.querySelectorAll("a[href]")].map(a=>a.getAttribute("href")).filter(h=>/^\\/[a-z]/.test(h)&&!/^\\/(watch|chat|movie\\/|series\\/|tv\\/)/.test(h)))].slice(0,40))`));
  say("links", links.join(" "));
  const kinds = new Set();
  for (const link of links) {
    const kind = link.split("/")[1];
    if (kinds.has(kind) || kinds.size >= 12) continue;
    kinds.add(kind);
    await tab.js(`document.querySelector('a[href="${link}"]').click()`);
    await wait(4500);
    const there = await tab.js("location.pathname+location.search");
    const steps = await history(tab);
    adb("shell", "input", "keyevent", "KEYCODE_BACK");
    await wait(3500);
    say(link, "opened", there, steps, "| Back:", front(), front() === "app open" ? await tab.js("location.pathname") : "", "ring", front() === "app open" ? await ringText(tab) : "");
    if (front() !== "app open") break;
    if ((await tab.js("location.pathname")) !== "/") { adb("shell", "input", "keyevent", "KEYCODE_BACK"); await wait(3000); say("  one more Back:", front(), front() === "app open" ? await tab.js("location.pathname") : ""); }
  }
}
async function phoneback() {
  setup("phone", "pk.cinejoy.mobile");
  let tab = await launch(NO_SOURCE_PAGE);
  await until(tab, `[...document.querySelectorAll("button")].some(b=>b.innerText.trim()==="Play")`, 40);
  await wait(2000);
  for (const way of ["key", "button"]) {
    await tapOn(tab, "play");
    if (!(await atWatch(tab))) { say("not on the player page", await tab.js("location.pathname")); break; }
    say("no source", await until(tab, TEXT("/couldn.t find/i"), 60), await NATIVE(tab));
    await wait(1500);
    if (way === "key") adb("shell", "input", "keyevent", "KEYCODE_BACK"); else await tapOn(tab, "go back");
    await follow(tab, "phone back with the " + way, 4);
    await wait(1500);
  }
  await press(tab, "BACK", "movie page", 3);
}
async function offline() {
  for (const [kind, name] of [["phone", "pk.cinejoy.mobile"], ["tv", "pk.cinejoy.tv"]]) {
    setup(kind, name);
    let tab = await launch(HOME + "/movie/1828066");
    await wait(4000);
    adb("shell", "svc", "wifi", "disable");
    adb("shell", "svc", "data", "disable");
    await wait(2500);
    adb("shell", "am", "force-stop", name);
    require("./lib.js").setLast(HOME + "/movie/1828066");
    adb("logcat", "-c");
    say(adb("shell", "am", "start", "-W", "-n", name + "/pk.cinejoy.tv.MainActivity").replace(/\s+/g, " "));
    for (let i = 0; i < 5; i++) { await wait(2000); say("offline", front(), front() === "app open" ? screenTexts().map((t) => t.text).join(" / ") : top()); }
    say("log", adb("logcat", "-d", "-v", "brief").split("\n").filter((l) => /AndroidRuntime|cinejoy|ActivityTaskManager/i.test(l)).slice(-25).join(" || ").slice(0, 3500));
    for (let i = 0; i < 3 && front() === "app open"; i++) { adb("shell", "input", "keyevent", "KEYCODE_BACK"); await wait(3500); say("offline back", front(), front() === "app open" ? screenTexts().map((t) => t.text).join(" / ") : top()); }
    adb("shell", "svc", "wifi", "enable");
    adb("shell", "svc", "data", "enable");
    await wait(4000);
  }
}
async function phone() {
  setup("phone", "pk.cinejoy.mobile");
  let tab = await launch(HOME + "/lists");
  say("lists open", await until(tab, `[...document.querySelectorAll("button")].some(b=>/import a file/i.test(b.innerText))`, 40));
  await wait(2000);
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
    await tapOn(tab, "more");
    await tapOn(tab, "delete list");
    await tapOn(tab, "delete");
    await wait(1500);
    say("list gone", await tab.js(`!/Nothing in Evening/.test(document.body.innerText)`));
    await tapOn(tab, "import a file");
    say("import opens", top());
    await wait(1500);
    say("picker", screenTexts().map((t) => t.text).slice(0, 14).join(" / "));
    say("picked", tapText(/cinejoy-lists/i));
    await wait(5000);
    say("after import", top(), await tab.js(`JSON.stringify([/Evening/.test(document.body.innerText),document.body.innerText.slice(0,200)])`));
  }
}
({ back, phone, phoneback, offline, home, lost, loading, crawl })[part]().then(() => process.exit(0), (e) => { console.log("RESULT failed", e.stack); process.exit(1); });
