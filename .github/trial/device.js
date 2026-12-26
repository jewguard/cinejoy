const { execFileSync } = require("child_process");
const http = require("http");
const crypto = require("crypto");
const fs = require("fs");
fs.mkdirSync("pictures", { recursive: true });
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const adb = (...a) => { try { return execFileSync("adb", a, { encoding: "utf8", maxBuffer: 1 << 26, stdio: ["ignore", "pipe", "pipe"] }); } catch (e) { return String(e.stdout || "") + String(e.stderr || ""); } };
const say = (...a) => console.log("RESULT", ...a);
const NO_SOURCE_PAGE = "https://cinejoy.pk/movie/1828066-roundhay-garden-scene-the-remake-2026";
const NO_SOURCE_WATCH = "https://cinejoy.pk/watch/movie/1828066";
const NOT_OUT_WATCH = "https://cinejoy.pk/watch/movie/1003598";

function getJson(path) {
  return new Promise((ok, no) => {
    const r = http.get({ host: "127.0.0.1", port: 9333, path, headers: { Host: "localhost" } }, (res) => { let b = ""; res.on("data", (d) => (b += d)); res.on("end", () => { try { ok(JSON.parse(b)); } catch (e) { no(e); } }); });
    r.on("error", no); r.setTimeout(3000, () => r.destroy(new Error("slow")));
  });
}
class Tab {
  static open(wsUrl) {
    const u = new URL(wsUrl);
    return new Promise((ok, no) => {
      const req = http.request({ host: "127.0.0.1", port: 9333, path: u.pathname, headers: { Connection: "Upgrade", Upgrade: "websocket", "Sec-WebSocket-Version": "13", "Sec-WebSocket-Key": crypto.randomBytes(16).toString("base64") } });
      req.on("upgrade", (res, sock, head) => { const t = new Tab(); t.sock = sock; t.buf = head; t.next = 1; t.calls = new Map(); t.parts = []; sock.on("data", (d) => { t.buf = Buffer.concat([t.buf, d]); t.read(); }); sock.on("error", () => {}); ok(t); });
      req.on("error", no); req.on("response", (r) => no(new Error("status " + r.statusCode))); req.end();
    });
  }
  read() {
    for (;;) {
      if (this.buf.length < 2) return;
      let len = this.buf[1] & 127, at = 2;
      if (len === 126) { if (this.buf.length < 4) return; len = this.buf.readUInt16BE(2); at = 4; }
      else if (len === 127) { if (this.buf.length < 10) return; len = Number(this.buf.readBigUInt64BE(2)); at = 10; }
      if (this.buf.length < at + len) return;
      const fin = this.buf[0] & 128; this.parts.push(this.buf.subarray(at, at + len)); this.buf = this.buf.subarray(at + len);
      if (fin) { const text = Buffer.concat(this.parts).toString(); this.parts = []; try { const m = JSON.parse(text); if (m.id && this.calls.has(m.id)) { this.calls.get(m.id)(m); this.calls.delete(m.id); } } catch (e) {} }
    }
  }
  call(method, params) {
    const id = this.next++; const data = Buffer.from(JSON.stringify({ id, method, params })); const mask = crypto.randomBytes(4);
    const head = data.length < 126 ? Buffer.from([129, 128 | data.length]) : Buffer.from([129, 254, data.length >> 8, data.length & 255]);
    for (let i = 0; i < data.length; i++) data[i] ^= mask[i % 4];
    this.sock.write(Buffer.concat([head, mask, data]));
    return new Promise((ok) => { this.calls.set(id, ok); setTimeout(() => ok({ late: true }), 8000); });
  }
  async js(expression) { const m = await this.call("Runtime.evaluate", { expression, returnByValue: true }); return m.late ? "NO ANSWER" : m.result && m.result.result ? m.result.result.value : JSON.stringify(m); }
}
let app = null;
async function connect() {
  for (let i = 0; i < 40; i++) {
    const pid = adb("shell", "pidof", app).trim();
    if (pid) {
      adb("forward", "tcp:9333", "localabstract:webview_devtools_remote_" + pid);
      try {
        const list = await getJson("/json");
        const page = list.find((p) => p.type === "page" && /cinejoy\.pk/.test(p.url));
        if (page) return await Tab.open(page.webSocketDebuggerUrl);
      } catch (e) {}
    }
    await wait(1000);
  }
  return null;
}
function setLast(url) {
  const xml = `<?xml version='1.0' encoding='utf-8' standalone='yes' ?><map><string name="last_url">${url}</string></map>`;
  fs.writeFileSync("prefs.xml", xml);
  adb("push", "prefs.xml", "/data/local/tmp/prefs.xml");
  adb("shell", "chmod", "644", "/data/local/tmp/prefs.xml");
  adb("shell", "run-as", app, "mkdir", "-p", "shared_prefs");
  adb("shell", "run-as", app, "cp", "/data/local/tmp/prefs.xml", "shared_prefs/cinejoy_recovery_state.xml");
}
async function launch(url) {
  adb("shell", "am", "force-stop", app);
  if (url) setLast(url);
  adb("shell", "am", "start", "-W", "-n", app + "/pk.cinejoy.tv.MainActivity");
  return connect();
}
const STATE = `(function(){var f=document.querySelector(".cinejoy-tv-focus");return JSON.stringify({at:location.pathname,steps:history.length,head:(document.querySelector("h2")||{}).innerText,focus:f?(f.innerText||f.getAttribute("aria-label")||f.tagName).trim().slice(0,30):null,html:document.documentElement.className.slice(0,120)})})()`;
const front = () => (/(topResumedActivity|mResumedActivity)[^\n]*pk\.cinejoy/.test(adb("shell", "dumpsys", "activity", "activities")) ? "app open" : "APP CLOSED");
let shot = 0;
function picture(name) { const f = "/sdcard/s.png"; adb("shell", "screencap", "-p", f); adb("pull", f, "pictures/" + String(++shot).padStart(3, "0") + "-" + name + ".png"); }
async function until(tab, test, seconds) { for (let i = 0; i < seconds * 2; i++) { const v = await tab.js(test); if (v === true) return true; await wait(500); } return false; }
const TEXT = (re) => `${re}.test(document.body?document.body.innerText:"")`;
async function look(tab, label) { say(label, "|", front(), "|", tab ? await tab.js(STATE) : "no page"); }
async function key(tab, k, label) { adb("shell", "input", "keyevent", k); await wait(1500); await look(tab, label + " after " + k.replace("KEYCODE_", "")); }

async function tv(code) {
  app = "pk.cinejoy.tv";
  adb("uninstall", app);
  say("==== tv", code, adb("install", "-g", "apps/tv-" + code + ".apk").trim().split("\n").pop());
  let tab = await launch(NO_SOURCE_PAGE);
  if (!tab) { say("no page", front(), adb("logcat", "-d", "-t", "60").slice(-3000)); picture("nopage"); return; }
  say(code, "play button", await until(tab, `[...document.querySelectorAll("button")].some(b=>b.innerText.trim()==="Play")`, 40), await tab.js("navigator.userAgent"));
  await wait(2500);
  await look(tab, code + " movie page");
  picture(code + "-movie");
  await tab.js(`[...document.querySelectorAll("button")].find(b=>b.innerText.trim()==="Play").click()`);
  await wait(700);
  await look(tab, code + " loading");
  say(code, "loading html", await tab.js(`document.body.innerHTML.replace(/<script[\\s\\S]*?<\\/script>/g,"").replace(/ d="[^"]*"/g,"").slice(0,2500)`));
  say(code, "no source shown", await until(tab, TEXT("/couldn.t find/i"), 60));
  await wait(1500);
  await look(tab, code + " no source");
  picture(code + "-nosource");
  if (code === "old") {
    say("html", await tab.js(`document.body.innerHTML.replace(/<script[\\s\\S]*?<\\/script>/g,"").replace(/ d="[^"]*"/g,"").slice(0,5000)`));
    say("parents", await tab.js(`(function(){var b=[...document.querySelectorAll("button")].find(b=>/go back/i.test(b.innerText));var o=[];for(var c=b;c&&c!==document.documentElement;c=c.parentElement){var s=getComputedStyle(c),r=c.getBoundingClientRect();o.push(c.tagName+"."+c.className+" pos="+s.position+" z="+s.zIndex+" vis="+s.visibility+" op="+s.opacity+" pe="+s.pointerEvents+" "+Math.round(r.width)+"x"+Math.round(r.height));}return o.join(" <- ")})()`));
  }
  await key(tab, "KEYCODE_DPAD_RIGHT", code + " no source");
  await key(tab, "KEYCODE_DPAD_LEFT", code + " no source");
  await key(tab, "KEYCODE_DPAD_RIGHT", code + " no source");
  await key(tab, "KEYCODE_DPAD_CENTER", code + " no source");
  await until(tab, TEXT("/couldn.t find/i"), 40);
  await wait(1000);
  await key(tab, "KEYCODE_DPAD_LEFT", code + " tried again");
  await key(tab, "KEYCODE_DPAD_CENTER", code + " tried again");
  picture(code + "-after-ok");
  await wait(1500);
  await look(tab, code + " end of first part");
  if (/watch/.test(await tab.js("location.pathname"))) { await key(tab, "KEYCODE_BACK", code + " no source"); await wait(1500); await look(tab, code + " later"); }

  tab = await launch(NOT_OUT_WATCH);
  if (!tab) { say(code, "second part has no page"); return; }
  say(code, "not out shown", await until(tab, TEXT("/released yet/i"), 60));
  await wait(3000);
  await look(tab, code + " not out");
  picture(code + "-notout");
  await key(tab, "KEYCODE_DPAD_CENTER", code + " not out");
  await wait(2500);
  await look(tab, code + " not out later");

  tab = await launch(NOT_OUT_WATCH);
  await until(tab, TEXT("/released yet/i"), 60);
  await wait(3000);
  await key(tab, "KEYCODE_BACK", code + " not out, second start");
  await wait(4000);
  say(code, "front", front(), "saved", adb("shell", "run-as", app, "cat", "shared_prefs/cinejoy_recovery_state.xml").replace(/\s+/g, " ").slice(0, 300));
  if (front() === "app open") {
    tab = await connect();
    await look(tab, code + " after back");
    await key(tab, "KEYCODE_BACK", code + " second back");
    await wait(2500);
    await look(tab, code + " second back later");
  } else {
    adb("shell", "am", "start", "-W", "-n", app + "/pk.cinejoy.tv.MainActivity");
    tab = await connect();
    await wait(8000);
    await look(tab, code + " started again");
  }
}
async function tapOn(tab, label) {
  const p = JSON.parse(await tab.js(`(function(){var b=[...document.querySelectorAll("button")].find(b=>b.innerText.trim().toLowerCase()===${JSON.stringify(label)});var r=b?b.getBoundingClientRect():null;return JSON.stringify(r?{x:(r.left+r.width/2)*devicePixelRatio,y:(r.top+r.height/2)*devicePixelRatio}:null)})()`));
  if (!p) { say("no button", label); return; }
  adb("shell", "input", "tap", String(Math.round(p.x)), String(Math.round(p.y)));
  await wait(3000);
}
async function phone(code) {
  app = "pk.cinejoy.mobile";
  adb("uninstall", app);
  say("==== phone", code, adb("install", "-g", "apps/phone-" + code + ".apk").trim().split("\n").pop());
  for (const [name, url, re] of [["no source", NO_SOURCE_WATCH, "/couldn.t find/i"], ["not out", NOT_OUT_WATCH, "/released yet/i"]]) {
    let tab = await launch(url);
    if (!tab) { say(code, "phone has no page"); return; }
    say(code, "phone", name, "shown", await until(tab, TEXT(re), 60));
    await wait(1500);
    picture("phone-" + code + "-" + name.replace(" ", ""));
    await tapOn(tab, "go back");
    await look(tab, "phone " + code + " " + name + " after tap on Go Back");
    tab = await launch(url);
    await until(tab, TEXT(re), 60);
    await wait(1500);
    await key(tab, "KEYCODE_BACK", "phone " + code + " " + name);
    await wait(4000);
    say("phone", code, name, "after back:", front());
    if (front() === "app open") { tab = await connect(); await look(tab, "phone " + code + " " + name + " after back"); await key(tab, "KEYCODE_BACK", "phone " + code + " second back"); await wait(2000); say("phone", code, name, "after second back:", front()); }
  }
}
(async () => {
  adb("shell", "settings", "put", "global", "window_animation_scale", "0");
  adb("shell", "svc", "power", "stayon", "true");
  const own = adb("shell", "wm", "size").trim();
  say("screen", own);
  adb("shell", "wm", "size", "1080x1920");
  adb("shell", "wm", "density", "320");
  for (const code of ["old", "new"]) await tv(code);
  for (const code of ["old", "new"]) await phone(code);
  process.exit(0);
})().catch((e) => { console.log("RESULT failed", e.stack); process.exit(1); });
