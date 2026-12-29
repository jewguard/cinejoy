const { open, say, wait, DOM, LABEL } = require("./web.js");
const VIS = `(function(){var L=${LABEL};var out=[];document.querySelectorAll('a[href],button,input,select,textarea,[role="button"],[role="switch"],[role="option"],[role="menuitem"],[role="slider"],[tabindex]:not([tabindex="-1"])').forEach(function(el){var r=el.getBoundingClientRect();var st=getComputedStyle(el);if(r.width<8||r.height<8||r.bottom<0||r.top>innerHeight||r.right<0||r.left>innerWidth||st.visibility==="hidden"||Number(st.opacity)<0.05)return;out.push(L(el))});return JSON.stringify(out)})()`;
const POP = `(function(){var out=[];document.querySelectorAll('[role="dialog"],[role="listbox"],[role="menu"],[aria-modal="true"],dialog[open],.fixed,[class*="modal"],[class*="popover"],[class*="dropdown"],[class*="panel"],[class*="sheet"],[class*="drawer"]').forEach(function(el){var r=el.getBoundingClientRect();var st=getComputedStyle(el);if(r.width<40||r.height<30||st.visibility==="hidden"||st.display==="none"||Number(st.opacity)<0.05)return;out.push(el.tagName+"#"+el.id+"."+String(el.className).slice(0,70)+"|"+(el.getAttribute("role")||"")+"|"+st.position+" z"+st.zIndex+" "+[r.left,r.top,r.width,r.height].map(Math.round).join(","))});return JSON.stringify(out.slice(0,25))})()`;
async function state(app, tag) {
  const o = app.kind === "tv" ? await app.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();return o?o.tagName+"#"+o.id+"."+String(o.className).slice(0,90)+"|"+(o.getAttribute("role")||""):null})()`) : null;
  const at = app.kind === "tv" ? await app.at() : null;
  say(tag, "| path", await app.path(), "| y", await app.js("Math.round(scrollY)"), "| at", at, "| overlay", o, "| active", await app.js(`(${LABEL})(document.activeElement)`));
}
async function vis(app) { return JSON.parse(await app.js(VIS)); }
async function pops(app) { return JSON.parse(await app.js(POP)); }
function diff(a, b) { const m = new Map(); a.forEach((x) => m.set(x, (m.get(x) || 0) + 1)); const add = []; b.forEach((x) => { const n = m.get(x) || 0; if (n) m.set(x, n - 1); else add.push(x); }); const gone = []; m.forEach((n, x) => { for (let i = 0; i < n; i++) gone.push(x); }); return { add, gone }; }
const FIND = (label, nth) => `(function(){var L=${LABEL};var hit=[];document.querySelectorAll('a[href],button,input,select,textarea,[role="button"],[role="switch"],[role="slider"]').forEach(function(el){var r=el.getBoundingClientRect();if(r.width<4||r.height<4)return;var t=L(el);if(t.toLowerCase().indexOf(${JSON.stringify(String(label).toLowerCase())})>=0)hit.push(el)});return hit[${nth || 0}]||null})()`;
async function focus(app, label, nth) {
  const r = await app.js(`(function(){var e=${FIND(label, nth)};if(!e)return "missing";e.scrollIntoView({block:"center"});window.__cinejoySpatialNav.__set(e);return "ok"})()`);
  await wait(400);
  return r;
}
async function press(app, label, nth, tag) {
  const f = await focus(app, label, nth);
  if (f !== "ok") { say(tag || label, "MISSING", f); return null; }
  const before = await vis(app);
  const pb = await pops(app);
  const r = await app.ok();
  await wait(900);
  const after = await vis(app);
  const pa = await pops(app);
  const d = diff(before, after);
  say(tag || label, "OK returned", r, "| new", JSON.stringify(d.add.slice(0, 18)), "| gone", JSON.stringify(d.gone.slice(0, 8)), "| popups", JSON.stringify(diff(pb, pa).add.slice(0, 6)));
  await state(app, (tag || label) + " after OK");
  return d;
}
async function tap(app, label, nth, tag) {
  const r = await app.js(`(function(){var e=${FIND(label, nth)};if(!e)return "";e.scrollIntoView({block:"center"});return "ok"})()`);
  if (r !== "ok") { say(tag || label, "MISSING"); return null; }
  await wait(700);
  const box = JSON.parse(await app.js(`(function(){var e=${FIND(label, nth)};var b=e.getBoundingClientRect();return JSON.stringify([b.left+b.width/2,b.top+b.height/2])})()`));
  const before = await vis(app);
  const pb = await pops(app);
  await app.page.touchscreen.tap(box[0], box[1]);
  await wait(1600);
  const d = diff(before, await vis(app));
  say(tag || label, "tapped", box.map(Math.round).join(), "| new", JSON.stringify(d.add.slice(0, 18)), "| gone", JSON.stringify(d.gone.slice(0, 8)), "| popups", JSON.stringify(diff(pb, await pops(app)).add.slice(0, 6)));
  await state(app, (tag || label) + " after tap");
  return d;
}
async function back(app, tag) {
  const before = await vis(app);
  const p0 = await app.path();
  const r = await app.back();
  await wait(500);
  const d = diff(before, await vis(app));
  say(tag, "BACK returned", r, "| gone", JSON.stringify(d.gone.slice(0, 10)), "| new", JSON.stringify(d.add.slice(0, 8)), "| path", p0, "->", await app.path());
  await state(app, tag + " after BACK");
  return r;
}
async function walk(app, dir, n, tag) {
  const out = [];
  let last = "", same = 0;
  for (let i = 0; i < n; i++) {
    await app.move(dir);
    await wait(180);
    const t = (await app.at()) + "@" + await app.js(`(function(){var c=window.__cinejoySpatialNav.__cur();if(!c)return "none";var r=c.getBoundingClientRect();return Math.round(r.top)+(r.bottom<0||r.top>innerHeight||r.right<0||r.left>innerWidth?" OFFSCREEN":"")})()`);
    out.push(t);
    if (t === last) { if (++same >= 4) break; } else same = 0;
    last = t;
  }
  say(tag, "walk", dir, out.length, JSON.stringify(out));
  await state(app, tag + " end of " + dir);
}
async function run(kind, path, opts, steps) {
  const name = (opts && opts.name) || path;
  const app = await open(kind, path, opts);
  app.page.on("filechooser", () => say(name, "FILE CHOOSER OPENED"));
  app.page.on("dialog", (d) => { say(name, "DIALOG", d.type(), d.message().slice(0, 100)); d.dismiss().catch(() => {}); });
  app.ctx.on("page", (p) => say(name, "NEW WINDOW", p.url()));
  app.page.on("pageerror", (e) => say(name, "PAGE ERROR", String(e).slice(0, 200)));
  app.page.on("framenavigated", (f) => { if (f === app.page.mainFrame()) say(name, "NAVIGATED", f.url().slice(0, 160)); });
  try { await app.goto(path); await steps(app); } catch (e) { say(name, "FAILED", String(e.stack).slice(0, 500)); }
  await app.shot("end" + name.replace(/\W+/g, "_")).catch(() => {});
  await app.browser.close();
}
module.exports = { run, state, vis, pops, press, tap, back, walk, focus, say, wait, DOM, FIND };
