const { run, say, wait } = require("./kit.js");
const fs = require("fs");
const FILES = { tv: "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt", core: "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt", phone: "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt", win: "windows/src/web_scripts.hpp", mac: "macos/CineJoy/DesktopWebScripts.swift", ios: "ios/CineJoy/CineJoyWebScripts.swift" };
const all = {};
for (const [k, f] of Object.entries(FILES)) {
  const t = fs.readFileSync(f, "utf8");
  for (const m of t.matchAll(/(?:querySelector(?:All)?|closest|matchesSelector|matches)\(\s*(?:[\w.]+,\s*)?(?:"((?:[^"\\\n]|\\.)+)"|'((?:[^'\\\n]|\\.)+)')/g)) {
    const s = (m[1] || m[2]).replace(/\\"/g, '"').replace(/\\'/g, "'");
    (all[s] = all[s] || new Set()).add(k);
  }
}
const list = Object.keys(all);
(async () => {
  const counts = {};
  const pages = ["/", "/movies", "/series/259909-dexter-resurrection-2025", "/movie/1003596-avengers-doomsday-2026", "/settings", "/settings/player", "/search", "/lists", "/watch/movie/155", "/watch/tv/1396/1/1", "/watch/movie/1828066"];
  for (const p of pages) await run("tv", p, { name: p, settle: p.startsWith("/watch") ? 20000 : 5000 }, async (a) => {
    const r = JSON.parse(await a.js(`(function(){var l=${JSON.stringify(list)};return JSON.stringify(l.map(function(s){var parts=s;try{return document.querySelectorAll(parts).length}catch(e){return -1}}))})()`));
    r.forEach((n, i) => { (counts[list[i]] = counts[list[i]] || {})[p.slice(0, 14)] = n; });
    if (p.startsWith("/watch")) { await a.shot("sel" + p.replace(/\W+/g, "_")); say(p, "buttons", await a.js(`JSON.stringify([].map.call(document.querySelectorAll("button,[role=slider],input"),function(e){return (e.getAttribute("aria-label")||e.title||e.innerText||e.className).toString().replace(/\\s+/g," ").slice(0,50)}))`), "video", await a.js(`(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused,v.currentTime,v.duration,v.className,(v.error||{}).code].join():"none "+(document.body.innerText||"").slice(0,200)})()`)); }
  });
  for (const s of list) { const c = counts[s] || {}; const hits = Object.entries(c).filter(([, n]) => n > 0).map(([p, n]) => p + "=" + n).join(" "); if (!hits) say("NEVER MATCHES", [...all[s]].join(), "|", s); }
  for (const s of list) { const c = counts[s] || {}; const hits = Object.entries(c).filter(([, n]) => n > 0).map(([p, n]) => p + "=" + n).join(" "); if (hits) say("matches", [...all[s]].join(), "|", s, "|", hits); }
  process.exit(0);
})();
