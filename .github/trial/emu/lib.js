const { execFileSync } = require("child_process");
const http = require("http");
const crypto = require("crypto");
const fs = require("fs");
fs.mkdirSync("pictures", { recursive: true });
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const adb = (...a) => { try { return execFileSync("adb", a, { encoding: "utf8", maxBuffer: 1 << 26, timeout: 25000, killSignal: "SIGKILL", stdio: ["ignore", "pipe", "pipe"] }); } catch (e) { return String(e.stdout || "") + String(e.stderr || ""); } };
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
async function connect(any) {
  for (let i = 0; i < 40; i++) {
    const pid = adb("shell", "pidof", app).trim();
    if (pid) {
      adb("forward", "tcp:9333", "localabstract:webview_devtools_remote_" + pid);
      try {
        const list = await getJson("/json");
        const page = list.find((p) => p.type === "page" && (any ? /^http/.test(p.url) : /cinejoy\.pk/.test(p.url)));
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


async function shotOf(tab, name) {
  const m = await tab.call("Page.captureScreenshot", { format: "jpeg", quality: 30, clip: { x: 0, y: 0, width: await tab.js("innerWidth"), height: await tab.js("innerHeight"), scale: 0.4 } });
  const d = m && m.result && m.result.data;
  console.log("PIC", name, d || "none");
}
const WHERE = `(function(){var f=document.querySelector(".cinejoy-tv-focus");var r=f?f.getBoundingClientRect():null;return JSON.stringify([location.pathname+location.search,f?(f.innerText||f.getAttribute("aria-label")||f.getAttribute("href")||f.tagName).replace(/\\s+/g," ").trim().slice(0,40):null,r?Math.round(r.top):null,Math.round(scrollY)])})()`;
async function follow(tab, label, seconds) {
  let last = ""; const begin = Date.now(); const seen = [];
  while (Date.now() - begin < seconds * 1000) { const v = await tab.js(WHERE); if (v !== last) { seen.push(((Date.now() - begin) / 1000).toFixed(1) + "s " + v); last = v; } await wait(200); }
  say(label, "|", front(), "|", seen.join("  ->  "));
}
async function press(tab, k, label, seconds) { adb("shell", "input", "keyevent", "KEYCODE_" + k); await follow(tab, label + " after " + k, seconds || 1.2); }
function screenTexts() { adb("shell", "uiautomator", "dump", "/sdcard/ui.xml"); const x = adb("shell", "cat", "/sdcard/ui.xml"); return [...x.matchAll(/text="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"/g)].filter((m) => m[1]).map((m) => ({ text: m[1], x: (Number(m[2]) + Number(m[4])) / 2, y: (Number(m[3]) + Number(m[5])) / 2 })); }
function tapText(re) { const hit = screenTexts().find((t) => re.test(t.text)); if (hit) adb("shell", "input", "tap", String(Math.round(hit.x)), String(Math.round(hit.y))); return hit ? hit.text : null; }
const top = () => (adb("shell", "dumpsys", "activity", "activities").match(/(?:topResumedActivity|mResumedActivity)[^\n]*? ([\w.]+\/[\w.$]+)/) || [])[1];
async function tapOn(tab, label) {
  const p = JSON.parse(await tab.js(`(function(){var b=[...document.querySelectorAll("button,a")].find(b=>(b.innerText.trim()||b.getAttribute("aria-label")||"").toLowerCase()===${JSON.stringify(label)});if(b)b.scrollIntoView({block:"center"});var r=b?b.getBoundingClientRect():null;return JSON.stringify(r?{x:(r.left+r.width/2)*devicePixelRatio,y:(r.top+r.height/2)*devicePixelRatio}:null)})()`));
  if (!p) { say("no button", label); return false; }
  adb("shell", "input", "tap", String(Math.round(p.x)), String(Math.round(p.y)));
  await wait(2500);
  return true;
}
module.exports = { wait, adb, say, Tab, connect, launch, until, TEXT, front, shotOf, follow, press, screenTexts, tapText, top, tapOn, setLast, use: (a) => { app = a; }, NO_SOURCE_PAGE, NO_SOURCE_WATCH, NOT_OUT_WATCH };
