const { run, say, wait, press, back, walk, state, tap, vis } = require("./kit.js");
const VID = `(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused?"paused":"playing",v.currentTime.toFixed(1),v.duration].join():"none "+(document.body.innerText||"").slice(0,120)})()`;
const HUD = `document.documentElement.className.slice(0,200)`;
const kind = process.argv[2], path = process.argv[3];
(async () => {
  await run(kind, path, { name: kind + path, settle: 14000 }, async (a) => {
    for (let i = 0; i < 20 && !/playing/.test(await a.js(VID)); i++) await wait(1500);
    say("start", await a.js(VID), await a.js(HUD));
    await a.shot("pl_start");
    const act = kind === "tv" ? press : tap;
    for (const t of ["Servers", "Subtitles", "Settings", "Episodes", "Next"]) {
      if (kind === "tv") { await a.move("down"); await wait(300); } else { const b = 200; await a.page.touchscreen.tap(206, 300); await wait(500); say("hud", await a.js(HUD), JSON.stringify((await vis(a)).slice(0, 30))); }
      if (t === "Next" && kind === "tv") break;
      await act(a, "button::" + t, 0, "player " + t);
      await a.shot("pl_" + t);
      if (kind === "tv") {
        await walk(a, "down", 5, "player " + t);
        if (t === "Settings") { await a.ok(); await wait(900); await state(a, "settings sub"); await a.shot("pl_sub"); await walk(a, "down", 4, "settings sub"); await back(a, "settings sub"); await a.shot("pl_sub_back"); }
      }
      await back(a, "player " + t + " 1"); await a.shot("pl_" + t + "_b");
      say("video", await a.js(VID));
      if (!(await a.path()).startsWith("/watch")) { say("LEFT PLAYER"); await a.goto(path); }
      await wait(600);
    }
    await wait(6000); say("after a while", await a.js(VID), await a.js(HUD)); await a.shot("pl_end");
  });
  process.exit(0);
})();
