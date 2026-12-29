const { run, state, press, back, walk, focus, say, wait, FIND, vis } = require("./kit.js");
const { crawl } = require("./web.js");
const S = "/series/259909-dexter-resurrection-2025";
const V = `(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused?"paused":"playing",v.currentTime.toFixed(1)].join():"none"})()`;
const OV = `(function(){var o=window.__cinejoySpatialNav.__overlay();return o?String(o.className).slice(0,60)+"|"+o.innerText.replace(/\\s+/g," ").slice(0,160):null})()`;
const HTML = (sel, n) => `(function(){var e=document.querySelector(${JSON.stringify(sel)});return e?e.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"<svg/>").replace(/<!--[\\s\\S]*?-->/g,"").replace(/\\s+/g," ").slice(0,${n}):"none"})()`;
async function play(a) { for (let i = 0; i < 20 && !/playing/.test(await a.js(V)); i++) await wait(1500); say("video", await a.js(V)); }
async function openPanel(a, name) { await a.move("down"); await wait(400); await press(a, "button::" + name, 0, "panel " + name); }
const parts = {
  ep: () => run("tv", S, { name: "ep" }, async (a) => {
    await focus(a, "button::Season 1"); say("at", await a.at()); await a.shot("ep0");
    say("card", await a.js(`(function(){var e=[].filter.call(document.querySelectorAll('a'),function(x){return /^E1\\b/.test(x.innerText.trim())})[0];if(!e)return "none";var p=e;var o=[];for(var i=0;i<4&&p;i++,p=p.parentElement){var r=p.getBoundingClientRect();o.push(p.tagName+"."+String(p.className).slice(0,60)+" "+[r.left,r.top,r.width,r.height].map(Math.round).join())}var m=[].map.call(document.querySelectorAll('[aria-label="Mark episode as watched"]'),function(x){var r=x.getBoundingClientRect();return [r.left,r.top,r.width,r.height].map(Math.round).join()+" in "+(x.closest("a")?"link":"no link")+" op "+getComputedStyle(x).opacity}).slice(0,3);return JSON.stringify([o,m])})()`));
    await a.move("down"); await wait(500); say("down ->", await a.at()); await a.shot("ep1"); await walk(a, "right", 5, "episodes"); await walk(a, "left", 5, "episodes"); await a.move("up"); say("up", await a.at()); await a.move("down"); say("down", await a.at());
    say("OK", await a.ok()); await wait(2500); say("after OK", await a.path(), await a.at());
    await a.shot("ep2");
  }),
  subs: () => run("tv", "/watch/tv/1396/1/1", { name: "subs", settle: 14000 }, async (a) => {
    await play(a); await openPanel(a, "Subtitles"); await a.shot("sb0"); say("html", await a.js(HTML(".settings-popover", 5000)));
    await walk(a, "down", 12, "subs"); await walk(a, "up", 14, "subs");
    for (const l of ["button::Customize", "button::Sync subtitle", "button::English"]) { await press(a, l, 0, l); await a.shot("sb_" + l.replace(/\W+/g, "_")); await walk(a, "down", 6, l); await back(a, l); await a.shot("sbb_" + l.replace(/\W+/g, "_")); say("ov", await a.js(OV)); if (!(await a.js(OV))) await openPanel(a, "Subtitles"); }
    await press(a, "Translate subtitle", 0, "translate"); await wait(2500); await a.shot("sb_tr"); say("ov", await a.js(OV)); await back(a, "translate");
  }),
  sets: () => run("tv", "/watch/tv/1396/1/1", { name: "sets", settle: 14000 }, async (a) => {
    await play(a); await openPanel(a, "Settings"); await a.shot("st0");
    for (const l of ["Quality", "Audio", "Sleep Timer", "Watch Party", "Playback Settings", "Subtitle Settings"]) { await press(a, l, 0, l); await wait(600); await a.shot("st_" + l.replace(/\W+/g, "_")); say("ov", await a.js(OV)); await walk(a, "down", 9, l); await back(a, l); say("ov after", await a.js(OV)); await a.shot("stb_" + l.replace(/\W+/g, "_")); if (!(await a.js(OV))) await openPanel(a, "Settings"); }
  }),
  party: () => run("tv", "/watch/tv/1396/1/1", { name: "party", settle: 14000 }, async (a) => {
    a.page.on("websocket", (w) => say("WEBSOCKET", w.url().slice(0, 160))); a.page.on("console", (m) => { if (m.type() === "error") say("console", m.text().slice(0, 200)); });
    await play(a); await openPanel(a, "Settings"); await press(a, "Watch Party", 0, "party"); say("html", await a.js(HTML(".settings-popover", 4000))); await crawl(a, "party");
    await press(a, "Create", 0, "create"); await wait(5000); await a.shot("pt1"); say("ov", await a.js(OV)); await crawl(a, "party made"); await back(a, "party"); say("video", await a.js(V)); await wait(4000); await a.shot("pt2"); await state(a, "later");
  }),
  recap: () => run("tv", S, { name: "recap" }, async (a) => {
    a.ctx.on("page", (x) => say("WINDOW", x.url())); await focus(a, "Recaps for the whole show"); await a.move("down"); say("at", await a.at()); await focus(a, "Season 1 Recap"); say("at", await a.at()); say("OK", await a.ok()); await wait(5000); say("ov", await a.js(OV), "at", await a.at()); await a.shot("rc1");
    say("links", await a.js(`JSON.stringify([].map.call(document.querySelectorAll('.fixed a, .fixed button, [role=dialog] a, [role=dialog] button'),function(x){return x.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"").slice(0,260)}).slice(-6))`));
    say("OK on YouTube", await a.ok()); await wait(3000); say("pages", a.ctx.pages().map((p) => p.url()).join(" , "));
  }),
  spoiler: () => run("tv", "/settings", { name: "spoiler" }, async (a) => {
    await press(a, "Spoiler-Free Mode"); say("saved", await a.js(`localStorage.getItem("cinejoy_settings")`)); await a.goto(S); await focus(a, "button::Season 1"); await a.move("down"); await wait(800); await a.shot("sp_tv");
    say("blurred", await a.js(`JSON.stringify([].filter.call(document.querySelectorAll('[class*="blur-"]:not([class*="backdrop-blur"])'),function(e){return true}).map(function(e){return e.tagName+"."+String(e.className).slice(0,120)+" "+getComputedStyle(e).display}).slice(0,12))`));
  }),
  spoilerplain: () => run("tv", "/settings", { name: "spoilerplain", plain: true, settings: { spoilerFree: true, spoilerFreeMode: true } }, async (a) => {
    await a.page.locator('button[role=switch][aria-label="Spoiler-Free Mode"]').first().click().catch((e) => say("no switch", String(e).slice(0, 100))); await wait(500); say("saved", await a.js(`localStorage.getItem("cinejoy_settings")`)); await a.goto(S); await a.js(`(function(){var e=[].filter.call(document.querySelectorAll("button"),function(b){return /Season 1/.test(b.innerText)})[0];e&&e.scrollIntoView()})()`); await wait(1500); await a.shot("sp_plain");
    say("blurred", await a.js(`JSON.stringify([].map.call(document.querySelectorAll('[class*="blur-"]:not([class*="backdrop-blur"])'),function(e){return e.tagName+"."+String(e.className).slice(0,120)+" "+getComputedStyle(e).display}).slice(0,12))`));
  }),
  misc: () => run("tv", S, { name: "misc" }, async (a) => {
    for (const l of ["button::Upvote", "Login to leave a comment", "Mark season as watched", "Sort episodes", "Oldest"]) { await press(a, l, 0, l); await a.shot("ms_" + l.replace(/\W+/g, "_")); say("ov", await a.js(OV)); await back(a, l + " 1"); if (await a.js(OV)) await back(a, l + " 2"); say("ov after", await a.js(OV)); }
    await focus(a, "input::Search episodes"); say("ok", await a.ok()); await a.page.keyboard.type("beating"); await wait(1200); await a.shot("ms_search"); say("typed", await a.at(), await a.js(`document.activeElement.tagName`)); await a.move("down"); say("down", await a.at()); 
  }),
};
(async () => { for (const p of process.argv[2].split(",")) await parts[p](); process.exit(0); })();
