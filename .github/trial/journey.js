const { run, state, press, back, walk, focus, say, wait, vis } = require("./kit.js");
const V = `(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused?"paused":"playing",v.currentTime.toFixed(1),(v.duration||0).toFixed(0)].join():"none"})()`;
const SKIP = `(function(){var b=[].filter.call(document.querySelectorAll("button,[role=button]"),function(x){return /skip|next ep|up next|play next/i.test((x.getAttribute("aria-label")||"")+" "+x.innerText)&&x.getBoundingClientRect().width>8});return JSON.stringify(b.map(function(x){var s=getComputedStyle(x),r=x.getBoundingClientRect(),c=x.closest('[data-cj-hud-chrome="1"]');return [(x.getAttribute("aria-label")||"")+"/"+x.innerText.slice(0,30),s.visibility,s.opacity,[r.left,r.top,r.width,r.height].map(Math.round).join(),c?String(c.className).slice(0,60)+" vis "+getComputedStyle(c).visibility:"free",String(x.className).slice(0,80)]}))})()`;
async function play(a) { for (let i = 0; i < 20 && !/playing/.test(await a.js(V)); i++) await wait(1500); say("video", await a.js(V)); }
const kindOf = process.argv[2], parts = {
  intro: async (a) => {
    await play(a); let hit = null; const reqs = [];
    say("introdb", await a.js(`fetch("https://api.theintrodb.org/").then(function(){}).catch(function(){}),1`));
    for (let t = 20; t < 900 && !hit; t += 12) { await a.js(`document.querySelector("video").currentTime=${t}`); await wait(900); const s = await a.js(SKIP); if (s !== "[]") { hit = s; say("at", t, s); } }
    if (!hit) { say("no skip button seen"); return; }
    await a.shot("jr_skip1_" + kindOf); for (let i = 0; i < 6; i++) { await wait(1000); say("after", i + 1, "s", await a.js(SKIP), await a.js("document.documentElement.className.match(/cinejoy-hud-hidden/)?'hud hidden':'hud shown'"), await a.js(V)); }
    await a.shot("jr_skip2_" + kindOf);
    if (kindOf === "tv") { const t0 = await a.js(V); say("at", await a.at()); say("OK", await a.ok()); await wait(1200); say(t0, "->", await a.js(V), "at", await a.at(), await a.js(SKIP)); await a.shot("jr_skip3"); }
  },
  end: async (a) => {
    await play(a); await a.js(`(function(){var v=document.querySelector("video");v.currentTime=v.duration-60})()`); for (let i = 0; i < 12; i++) { await wait(3500); say("end", i, await a.path(), await a.js(V), await a.js(SKIP), await a.js("document.documentElement.className.match(/cinejoy-hud-hidden/)?'hud hidden':'hud shown'"), kindOf === "tv" && process.argv[5] !== "plain" ? await a.at() : ""); if (i === 0 || i === 2) await a.shot("jr_e" + i + kindOf); if (i === 3) await a.shot("jr_end_" + kindOf); }
    await a.shot("jr_end2_" + kindOf); await a.js(`(function(){var v=document.querySelector("video");v.currentTime=v.duration-6})()`); for (let i = 0; i < 6; i++) { await wait(3000); say("last", i, await a.path(), await a.js(V), await a.js(SKIP), kindOf === "tv" && process.argv[5] !== "plain" ? await a.at() : ""); } await a.shot("jr_end3_" + kindOf);
  },
  episodes: async (a) => {
    await play(a); if (kindOf !== "tv") return; await a.move("down"); await wait(400); await press(a, "button::Episodes", 0, "episodes"); await a.move("down"); await wait(400); say("at", await a.at()); await a.move("right"); await wait(400); say("at", await a.at()); say("OK", await a.ok()); await wait(9000); say("now", await a.path(), await a.js(V), "at", await a.at()); await state(a, "after"); await a.shot("jr_ep"); await wait(5000); say("later", await a.js(V), await a.js("document.documentElement.className")); await back(a, "back"); say(await a.path());
  },
};
(async () => { const p = process.argv[3]; await run(kindOf, process.argv[4] || "/watch/tv/1396/1/2", { name: kindOf + p, settle: 12000, plain: process.argv[5] === "plain" }, parts[p]); process.exit(0); })();
