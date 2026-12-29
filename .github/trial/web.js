const { chromium } = require("playwright-core");
const s = require("./scripts.js");
const say = (...a) => console.log("RESULT", ...a);
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const HOME = "https://cinejoy.pk";
const UA_TV = "Mozilla/5.0 (Linux; Android 9; AFTMM Build/PS7704) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/131.0.0.0 Safari/537.36";
const UA_PHONE = "Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Version/4.0 Chrome/131.0.0.0 Mobile Safari/537.36";
const LABEL = `(function(el){if(!el)return null;var t=(el.getAttribute("aria-label")||el.innerText||el.getAttribute("title")||el.getAttribute("placeholder")||el.getAttribute("href")||"").replace(/\\s+/g," ").trim().slice(0,46);return el.tagName.toLowerCase()+":"+(el.getAttribute("role")||"")+":"+t;})`;
async function open(kind, path, opts) {
  const o = opts || {};
  const browser = await chromium.launch({ channel: process.env.LOCAL ? undefined : "chrome", executablePath: process.env.LOCAL || undefined, args: ["--no-sandbox", "--autoplay-policy=no-user-gesture-required"] });
  const tv = kind === "tv";
  const ctx = await browser.newContext({ viewport: o.viewport || (tv ? { width: 1280, height: 720 } : { width: 412, height: 860 }), userAgent: tv ? UA_TV : UA_PHONE, hasTouch: !tv, isMobile: !tv, deviceScaleFactor: 1 });
  await ctx.addInitScript({ content: "window.__bridge=[];window.__cinejoyBridge={postMessage:function(m){window.__bridge.push(m)}};" + (o.settings ? `try{if(!localStorage.getItem('cinejoy_settings')){localStorage.setItem('cinejoy_settings',${JSON.stringify(JSON.stringify(o.settings))})}}catch(e){}` : "") });
  if (!o.plain) await ctx.addInitScript({ content: s.core() });
  if (!o.plain) await ctx.addInitScript({ content: tv ? s.tvEarly() : s.template("app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt", "fun buildEarlyMobileDocumentStartScript()") });
  const page = await ctx.newPage();
  const cdp = await ctx.newCDPSession(page);
  const app = { browser, ctx, page, cdp, kind };
  app.js = async (expression) => {
    const r = await cdp.send("Runtime.evaluate", { expression, returnByValue: true, userGesture: false, awaitPromise: false });
    if (r.exceptionDetails) return "ERR " + (r.exceptionDetails.exception && r.exceptionDetails.exception.description || r.exceptionDetails.text).slice(0, 300);
    return r.result.value;
  };
  const inject = async () => { if (!o.plain) await app.js(tv ? s.tv() : s.phone()); };
  page.on("load", () => inject().catch(() => {}));
  app.goto = async (p) => { await page.goto(p.startsWith("http") ? p : HOME + p, { waitUntil: "load", timeout: 45000 }).catch((e) => say("goto", p, String(e).slice(0, 120))); await inject(); await wait(o.settle || 6000); };
  app.move = async (d) => { await app.js(`window.__cinejoySpatialNav.move(${JSON.stringify(d)},false)`); await wait(120); };
  app.ok = async () => {
    const r = await app.js("window.__cinejoySpatialNav.activateOrTap(false)");
    const m = /^(input-)?tap:([\d.]+),([\d.]+)/.exec(r || "");
    if (m) await page.mouse.click(Number(m[2]) * 1280, Number(m[3]) * 720);
    await wait(700);
    return r;
  };
  app.back = async () => {
    const r = await app.js(`(function(){try{if(typeof window.__cinejoyIsErrorPage==="function"&&window.__cinejoyIsErrorPage()){var a=document.activeElement;if(!a||!/^(INPUT|TEXTAREA)$/.test(a.tagName)){return "error-page";}}}catch(e){}return ${tv ? "window.__cinejoySpatialNav ? window.__cinejoySpatialNav.dismissActiveOverlay() : 'none'" : "window.__cinejoyMobileHud ? window.__cinejoyMobileHud.dismissActiveOverlay() : 'none'"};})()`);
    await wait(800);
    return r;
  };
  app.at = () => app.js(`(${LABEL})(window.__cinejoySpatialNav.__cur())`);
  app.path = () => app.js("location.pathname+location.search");
  app.shot = async (name) => { const b = await page.screenshot({ type: "jpeg", quality: 35, scale: "css" }).catch(() => null); if (b) console.log("PIC", name, b.toString("base64")); };
  return app;
}
const ALL = `(function(){var vw=innerWidth,out=[];var L=${LABEL};document.querySelectorAll('a[href],button,input,select,textarea,[role="button"],[role="switch"],[role="slider"],[tabindex]:not([tabindex="-1"])').forEach(function(el){var r=el.getBoundingClientRect();var st=getComputedStyle(el);if(r.width<12||r.height<12||st.visibility==="hidden"||st.display==="none"||Number(st.opacity)<0.05||st.pointerEvents==="none"||el.disabled)return;if(el.closest("[inert]"))return;out.push(el)});window.__all=out;return out.length})()`;
async function crawl(app, name) {
  const total = await app.js(ALL);
  const labels = JSON.parse(await app.js(`JSON.stringify(window.__all.map(${LABEL}))`));
  const start = await app.js(`window.__all.indexOf(window.__cinejoySpatialNav.__cur())`);
  say(name, "path", await app.path(), "start", start, await app.at(), "of", total, "overlay", await app.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();return o?o.tagName+"."+String(o.className).slice(0,120):null})()`));
  const edges = {};
  const seen = new Set();
  const queue = [];
  if (start >= 0) { queue.push(start); seen.add(start); }
  const limit = 170;
  let steps = 0;
  while (queue.length && steps < limit) {
    const i = queue.shift();
    steps++;
    edges[i] = {};
    for (const d of ["down", "right", "left", "up"]) {
      const ok = await app.js(`(function(){var e=window.__all[${i}];if(!e||!document.body.contains(e))return false;window.__cinejoySpatialNav.__set(e);return true})()`);
      if (!ok) break;
      await wait(15);
      await app.js(`window.__cinejoySpatialNav.move("${d}",false)`);
      await wait(15);
      const t = await app.js(`(function(){var c=window.__cinejoySpatialNav.__cur();var k=window.__all.indexOf(c);if(k<0&&c&&document.body.contains(c)){window.__all.push(c);k=window.__all.length-1;}return k})()`);
      edges[i][d] = t;
      if (t >= 0 && !seen.has(t)) { seen.add(t); queue.push(t); }
    }
  }
  const now = JSON.parse(await app.js(`JSON.stringify(window.__all.map(${LABEL}))`));
  const missing = [];
  for (let i = 0; i < now.length; i++) if (!seen.has(i)) missing.push(now[i]);
  say(name, "reached", seen.size, "of", now.length, "steps", steps, queue.length ? "stopped early" : "");
  if (!queue.length) say(name, "NOT REACHED", JSON.stringify(missing.slice(0, 60)));
  const stuck = Object.entries(edges).filter(([i, e]) => Object.values(e).every((t) => t === Number(i) || t < 0)).map(([i]) => now[i]);
  if (stuck.length) say(name, "NO WAY OUT", JSON.stringify(stuck));
  return { edges, now, seen };
}
const DOM = (sel, max) => `(function(){var e=document.querySelector(${JSON.stringify(sel)});if(!e)return "none";return e.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"<svg/>").replace(/<path[^>]*>/g,"").replace(/ style="[^"]*"/g,"").replace(/<!--[\\s\\S]*?-->/g,"").replace(/\\s+/g," ").slice(0,${max || 3000})})()`;
module.exports = { open, crawl, say, wait, DOM, LABEL, ALL, HOME };
