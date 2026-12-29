const { run, state, press, back, walk, focus, say, wait, FIND } = require("./kit.js");
const { crawl } = require("./web.js");
const M = "/movie/1003596-avengers-doomsday-2026", S = "/series/259909-dexter-resurrection-2025";
const OV = `(function(){var o=window.__cinejoySpatialNav.__overlay();return o?String(o.className).slice(0,60):null})()`;
const check = (name, good, ...more) => say(good ? "PASS" : "FAIL", name, "|", ...more);
async function closes(a, label, name) {
  await press(a, label, 0, name);
  const open = await a.js(OV), p = await a.path();
  const r = await a.back(); await wait(700);
  check("Back closes " + name, !!open && !(await a.js(OV)) && (await a.path()) === p, "was", open, "returned", r, "now", await a.js(OV), "focus", await a.at());
}
const parts = {
  tabs: () => run("tv", "/settings", { name: "tabs" }, async (a) => {
    for (const [t, h] of [["Account", "Account"], ["Appearance", "Appearance"], ["Playback", "Playback"], ["Servers", "Server Order"], ["Subtitles", "Subtitles"], ["Ads", "Advertisements"], ["Febbox", "Febbox Integration"], ["Updates", "App Updates"]]) {
      await focus(a, "button::" + t); await a.ok(); await wait(1500);
      const got = await a.js(`(function(){var c=window.__cinejoySpatialNav.__cur();var s=c&&c.closest("section");return s&&s.querySelector("h2")?s.querySelector("h2").innerText.split("\\n")[0].trim():"none"})()`);
      check("tab " + t, got.startsWith(h), got, await a.at());
    }
    await a.shot("fx_tabs");
  }),
  menus: () => run("tv", "/settings", { name: "menus" }, async (a) => { for (const [l, n] of [["button::English", "language"], ["button::Default", "theme"], ["button::10 seconds", "seek time"], ["button::Sign In", "sign in"], ["button::Chat", "chat"]]) await closes(a, l, n); }),
  menus2: () => run("tv", S, { name: "menus2" }, async (a) => { await closes(a, "button::Season 1", "season"); await closes(a, "View Ratings", "ratings"); await a.goto("/series"); for (const [l, n] of [["Popular TV", "order"], ["button::Genre", "genre"], ["button::All filters", "all filters"]]) await closes(a, l, n); }),
  menus3: () => run("tv", M, { name: "menus3" }, async (a) => { for (const [l, n] of [["Add to list", "add to list"], ["Download", "downloads"], ["Collection", "collection"], ["Trailer", "trailer"]]) await closes(a, l, n); await press(a, "Mark as watched"); check("note does not take the focus", !(await a.js(OV)) && /watched/.test(await a.at()), await a.at()); }),
  player: () => run("tv", "/settings/player", { name: "player" }, async (a) => { check("page is no pop-up", !(await a.js(OV))); await crawl(a, "/settings/player"); await press(a, "Cast, in"); await walk(a, "down", 2, "chip"); const r = await a.back(); await wait(600); check("Back closes the chip menu", !(await a.js(OV)), r); check("Back then leaves", (await a.back()) === "none"); }),
  grid: () => run("tv", "/movies", { name: "grid" }, async (a) => { await walk(a, "down", 16, "movies"); await a.shot("fx_grid"); await walk(a, "right", 8, "movies"); await walk(a, "up", 24, "movies"); }),
  settings: () => run("tv", "/settings", { name: "settings" }, async (a) => { await walk(a, "down", 60, "settings"); await walk(a, "up", 70, "settings"); await a.shot("fx_settings"); }),
  home: () => run("tv", "/", { name: "home" }, async (a) => { await walk(a, "down", 45, "home"); await walk(a, "up", 45, "home"); }),
  show: () => run("tv", S, { name: "show" }, async (a) => { await walk(a, "down", 25, "show"); await walk(a, "up", 25, "show"); }),
  order: () => run("tv", "/settings", { name: "order" }, async (a) => {
    const order = () => a.js(`[].map.call(document.querySelectorAll('[aria-label^="Reorder"]'),function(b){return b.getAttribute("aria-label").split(" ")[1]}).join()`);
    await focus(a, "Reorder Solara"); const o0 = await order(); await a.ok(); await a.shot("fx_held"); await a.move("up"); await wait(400); const o1 = await order(); const f1 = await a.at(); await a.move("up"); await wait(400); const o2 = await order(); await a.ok(); await a.move("down"); await wait(400);
    check("server order", o0 === "Light,Nebula,Solara,Polaris" && o1 === "Light,Solara,Nebula,Polaris" && o2 === "Solara,Light,Nebula,Polaris" && (await order()) === o2, o0, o1, f1, o2, await order(), await a.at(), "saved", await a.js(`JSON.parse(localStorage.getItem("cinejoy_settings")).serverOrder.join()`));
    await a.ok(); check("Back lets go", (await a.back()) === "dismissed" && (await a.back()) === "none");
  }),
  importfile: () => run("tv", "/lists", { name: "import" }, async (a) => { let got = 0; a.page.on("filechooser", () => got++); await press(a, "Import a file"); await wait(1500); check("import opens the chooser", got === 1, got); }),
  panels: () => run("tv", "/watch/tv/1396/1/1", { name: "panels", settle: 14000 }, async (a) => {
    const V = `(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused?"paused":"playing",v.currentTime.toFixed(1)].join():"none"})()`;
    for (let i = 0; i < 20 && !/playing/.test(await a.js(V)); i++) await wait(1500);
    for (const t of ["Servers", "Subtitles", "Settings", "Episodes"]) {
      await a.move("down"); await wait(400); await press(a, "button::" + t, 0, "panel " + t);
      if (t === "Settings") { await walk(a, "down", 5, "panel"); await a.ok(); await wait(900); await a.shot("fx_sub"); say("sub html", await a.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();return o?o.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"<svg/>").slice(0,900):"none"})()`)); }
      if (t === "Episodes") { await a.shot("fx_ep"); await crawl(a, "episodes panel"); }
      let r = await a.back(); await wait(800);
      if (t === "Subtitles") { check("Back leaves the subtitle page first", /Quality/.test(await a.js(`(document.querySelector(".settings-popover")||{}).innerText||""`)), r); r = await a.back(); await wait(800); }
      check("Back closes " + t, !(await a.js(OV)) && (await a.path()).startsWith("/watch"), r, await a.js(OV), await a.js(V)); await wait(600);
      if (await a.js(OV)) { await a.js(`document.body.click()`); await wait(600); say("body click", await a.js(OV)); }
    }
    check("Back leaves the player", (await a.back()) === "none");
  }),
};
(async () => { for (const p of process.argv[2].split(",")) await parts[p](); process.exit(0); })();
