const { run, press, focus, say, wait } = require("./kit.js");
const S = "/series/259909-dexter-resurrection-2025", M = "/movie/1003596-avengers-doomsday-2026";
const H = (re) => `(function(){return JSON.stringify([].filter.call(document.querySelectorAll('button,[role=button]'),function(b){return ${re}.test((b.getAttribute("aria-label")||"")+" "+b.innerText)&&b.getBoundingClientRect().width>8}).slice(0,2).map(function(b){return b.outerHTML.replace(/<path[^>]*>/g,"").replace(/<!--[\\s\\S]*?-->/g,"").replace(/\\s+/g," ").slice(0,2200)+" ### "+[].map.call(b.querySelectorAll("*"),function(e){var s=getComputedStyle(e);return e.tagName+":"+s.display+":"+s.opacity+":"+s.filter}).join(" ")}))})()`;
const BL = `(function(){var o={};document.querySelectorAll('[class*="blur-"]').forEach(function(e){if(/backdrop-blur/.test(e.className.toString())&&!/(^|[^-])blur-/.test(e.className.toString().replace(/backdrop-blur/g,"")))return;var r=e.getBoundingClientRect();var c=e.className.toString().split(/\\s+/).filter(function(x){return /blur-/.test(x)}).join(" ");var k=e.tagName+" "+c+" "+getComputedStyle(e).display+" op"+getComputedStyle(e).opacity+" "+(e.innerText||"").replace(/\\s+/g," ").slice(0,30);o[k]=(o[k]||0)+1});return JSON.stringify(o)})()`;
(async () => {
  for (const plain of [false, true]) {
    const n = plain ? "browser" : "app";
    const opt = { plain, settings: undefined };
    await run("tv", S, { name: n + " show", ...opt }, async (a) => {
      if (plain) { await a.js(`localStorage.setItem("cinejoy_notice_seen","2026-10-fixed-4k-no-ads")`); await a.goto(S); }
      say(n, "blur", await a.js(BL)); say(n, "before", await a.js(H("/season as/i")));
      await a.js(`[].filter.call(document.querySelectorAll('button'),function(b){return /season as/.test(b.getAttribute("aria-label")||"")})[0].scrollIntoView({block:"center"})`); await a.shot("bl_" + n + "0");
      await a.js(`[].filter.call(document.querySelectorAll('button'),function(b){return /season as/.test(b.getAttribute("aria-label")||"")})[0].click()`); await wait(1500);
      say(n, "after", await a.js(H("/season as/i"))); say(n, "episode", await a.js(H("/Mark episode/i"))); say(n, "blur after", await a.js(BL)); await wait(4000); await a.shot("bl_" + n + "1");
    });
    await run("tv", M, { name: n + " movie", ...opt }, async (a) => { say(n, "movie blur", await a.js(BL)); await a.js(`[].filter.call(document.querySelectorAll('button'),function(b){return /Mark as/.test(b.getAttribute("aria-label")||"")})[0].click()`); await wait(1500); say(n, "movie blur after", await a.js(BL)); await a.shot("bl_" + n + "m"); });
    for (const p of ["/", "/movies", "/settings", "/search?q=batman", "/lists/discover", "/watch/tv/1396/1/1"]) await run("tv", p, { name: n + p, ...opt, settle: /watch/.test(p) ? 14000 : 6000 }, async (a) => { say(n, p, "blur", await a.js(BL)); });
  }
  process.exit(0);
})();
