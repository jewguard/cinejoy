const { run, tap, say, wait } = require("./kit.js");
const M = "/movie/1003596-avengers-doomsday-2026", S = "/series/259909-dexter-resurrection-2025";
const LAND = { width: 915, height: 412 };
const OPEN = `(function(){var n=[];document.querySelectorAll('.menu-panel,.login-backdrop,.add-menu,.settings-popover,.server-panel,[role="dialog"],div[class*="fixed"][class*="inset-0"]').forEach(function(e){var s=getComputedStyle(e),r=e.getBoundingClientRect();if(s.display==="none"||s.visibility==="hidden"||Number(s.opacity)<0.05||r.width<40||r.height<30)return;if(/inset-0/.test(e.className)&&(parseInt(s.zIndex)||0)<100)return;n.push(String(e.className).slice(0,50))});return n.join(" + ")})()`;
const check = (name, good, ...more) => say(good ? "PASS" : "FAIL", name, "|", ...more);
const list = [
  ["ratings", S, "View Ratings"], ["season", S, "button::Season 1"], ["downloads", M, "Download"], ["trailer", M, "Trailer"], ["collection", M, "Collection"], ["add to list", M, "Add to list"],
  ["season sideways", S, "button::Season 1", LAND], ["ratings sideways", S, "View Ratings", LAND], ["language sideways", "/settings", "button::English", LAND], ["theme sideways", "/settings", "button::Default", LAND], ["seek sideways", "/settings", "button::10 seconds", LAND], ["order sideways", "/series", "Popular TV", LAND], ["add to list sideways", M, "Add to list", LAND], ["trailer sideways", M, "Trailer", LAND], ["chat", "/settings", "button::Chat"], ["sign in", "/settings", "button::Sign In"],
];
(async () => {
  const part = process.argv[2];
  if (part === "player") {
    for (const vp of [undefined, LAND]) await run("phone", "/watch/tv/1396/1/1", { name: vp ? "player sideways" : "player", viewport: vp, settle: 14000 }, async (a) => {
      const V = `(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused?"paused":"playing",v.currentTime.toFixed(1)].join():"none"})()`;
      for (let i = 0; i < 20 && !/playing/.test(await a.js(V)); i++) await wait(1500);
      for (const t of ["Servers", "Subtitles", "Settings", "Episodes"]) {
        const n = "player " + t + (vp ? " sideways" : "");
        if (!(await a.js(`(function(){var b=document.querySelector('button[aria-label="${t}"]');return b&&getComputedStyle(b).visibility!=="hidden"&&!document.documentElement.classList.contains("cinejoy-hud-hidden")})()`))) { await a.page.touchscreen.tap(vp ? 300 : 206, vp ? 120 : 250); await wait(500); }
        const box = JSON.parse(await a.js(`(function(){var b=document.querySelector('button[aria-label="${t}"]');if(!b)return "null";var r=b.getBoundingClientRect();return JSON.stringify([r.left+r.width/2,r.top+r.height/2])})()`));
        if (!box) { say(n, "no button"); continue; }
        await a.page.touchscreen.tap(box[0], box[1]); await wait(1200);
        const was = await a.js(OPEN); await a.shot("pf_" + n.replace(/\W+/g, "_")); let r = await a.back(); await wait(700);
        if (t === "Subtitles") { check("Back leaves the subtitle page first", /Quality/.test(await a.js(`(document.querySelector(".settings-popover")||{}).innerText||""`)), r); r = await a.back(); await wait(700); }
        const now = await a.js(OPEN);
        check("Back closes " + n, !!was && !now, "was", was, "returned", r, "now", now, await a.js(V));
        if (now) { await a.js("document.body.click()"); await wait(500); }
      }
      check("Back then leaves", (await a.back()) === "none");
    });
    process.exit(0);
  }
  const [from, to] = part.split("-").map(Number);
  for (const [name, path, label, vp] of list.slice(from, to)) await run("phone", path, { name, viewport: vp }, async (a) => {
    await tap(a, label, 0, name); const was = await a.js(OPEN), p = await a.path(); await a.shot("pf_" + name.replace(/\W+/g, "_"));
    const r = await a.back(); await wait(700); const now = await a.js(OPEN);
    check("Back closes " + name, !!was && !now && (await a.path()) === p, "was", was, "returned", r, "now", now);
    check("Back then leaves " + name, (await a.back()) === "none");
  });
  process.exit(0);
})();
