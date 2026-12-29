const { run, say, wait } = require("./kit.js");
const [kind, mode] = [process.argv[2], process.argv[3]];
(async () => {
  for (const p of ["/series/259909-dexter-resurrection-2025", "/series/1396-breaking-bad-2008", "/series/66732-stranger-things-2016"]) {
    await run(kind, p, { name: "yt" + mode + p.replace(/\W+/g, ""), settle: 7000, plain: mode === "plain" }, async (a) => {
      await a.js(`window.__msgs=[];window.addEventListener("message",function(e){if(/youtube/.test(e.origin)){var t=typeof e.data==="string"?e.data:JSON.stringify(e.data);if(/onError|onReady|onStateChange/.test(t))window.__msgs.push(t.slice(0,160))}})`);
      const n = JSON.parse(await a.js(`JSON.stringify([].map.call(document.querySelectorAll("a.recap-card,button.recap-card,[class*=recap-card]"),function(x){return x.innerText.replace(/\\s+/g," ").slice(0,60)}))`));
      say("cards", JSON.stringify(n.slice(0, 5)));
      for (let i = 0; i < Math.min(2, n.length); i++) {
        await a.js(`window.__msgs=[];document.querySelectorAll("a.recap-card,button.recap-card,[class*=recap-card]")[${i}].click()`); await wait(6500);
        say("card", i, await a.js(`(function(){var f=[].map.call(document.querySelectorAll("iframe"),function(x){return x.src.slice(0,200)});var o=document.querySelector("[class*=recap-panel]");return JSON.stringify([o?o.innerText.replace(/\\s+/g," ").slice(0,120):"no panel",f.filter(function(x){return /youtube/.test(x)}),window.__msgs.slice(0,6)])})()`));
        await a.shot("yt_" + mode + p.slice(8, 14) + i);
        await a.js(`(function(){var c=document.querySelector("[class*=recap-panel] button[aria-label*=Close i], [class*=recap] button[aria-label*=Close i]");if(c)c.click()})()`); await wait(1200);
      }
      const t = await a.js(`(function(){var b=[].filter.call(document.querySelectorAll("button,a"),function(x){return /trailer/i.test(x.innerText+" "+(x.getAttribute("aria-label")||""))&&x.getBoundingClientRect().width>8})[0];if(!b)return "no trailer";window.__msgs=[];b.click();return b.innerText})()`); await wait(6000);
      say("trailer", t, await a.js(`JSON.stringify([[].map.call(document.querySelectorAll("iframe"),function(x){return x.src.slice(0,120)}).filter(function(x){return /youtube/.test(x)}),window.__msgs.slice(0,6)])`)); await a.shot("tr_" + mode + p.slice(8, 14));
    });
  }
  process.exit(0);
})();
