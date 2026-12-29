const { run, back, say, wait } = require("./kit.js");
const FOUND = `(function(){var o=[];document.querySelectorAll('.preview,.login-backdrop,.add-menu,.menu-panel,.settings-popover,.server-panel,[role="dialog"],[aria-modal="true"],[role="menu"]').forEach(function(e){var s=getComputedStyle(e),r=e.getBoundingClientRect();o.push(e.tagName+"."+String(e.className).slice(0,90)+"|"+(e.getAttribute("role")||"")+"|"+[s.position,s.display,s.visibility,s.opacity,"z"+s.zIndex].join(" ")+"|"+[r.left,r.top,r.width,r.height].map(Math.round).join(",")+"|"+(e.innerText||"").replace(/\\s+/g," ").slice(0,60))});return JSON.stringify(o)})()`;
(async () => {
  for (const p of ["/", "/movies", "/series", "/series/259909-dexter-resurrection-2025", "/series/259909-dexter-resurrection-2025", "/movie/1003596-avengers-doomsday-2026", "/lists", "/lists/discover", "/search", "/settings", "/settings/player", "/provider/8", "/watch/movie/1828066"]) {
    await run("phone", p, { name: p }, async (a) => {
      say(p, "at 6s", await a.js(FOUND));
      const r = await a.back();
      say(p, "BACK", r, await a.js(`(function(){var e=document.querySelector('[data-cj-esc-ignored]');return e?e.outerHTML.slice(0,300):"no mark"})()`));
      await wait(2500);
      say(p, "later", await a.js(FOUND));
      say(p, "BACK 2", await a.back());
    });
  }
  process.exit(0);
})();
