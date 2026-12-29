const { run, say, wait } = require("./kit.js");
(async () => {
  for (const [kind, from] of [["phone", "/movie/155-the-dark-knight-2008"], ["tv", "/movie/155-the-dark-knight-2008"]]) await run(kind, from, { name: kind + " dl", settle: 7000 }, async (a) => {
    const ev = []; a.page.on("download", (d) => { ev.push("DOWNLOAD " + d.url().slice(0, 120) + " as " + d.suggestedFilename()); d.cancel().catch(() => {}); }); a.ctx.on("page", (p) => { ev.push("WINDOW " + p.url().slice(0, 120)); setTimeout(() => ev.push("WINDOW LATER " + p.url().slice(0, 120)), 3000); }); a.page.on("framenavigated", (f) => ev.push("NAV " + (f === a.page.mainFrame() ? "main " : "frame ") + f.url().slice(0, 120))); a.page.on("request", (r) => { if (r.isNavigationRequest() || /download|dl|file/i.test(r.url())) ev.push("REQ " + r.method() + " " + r.url().slice(0, 140) + (r.isNavigationRequest() ? " navigation" : "")); });
    await a.js(`(function(){var o=window.open;window.open=function(){window.__opened=(window.__opened||[]).concat([[].slice.call(arguments).join(" , ").slice(0,200)]);return o.apply(this,arguments)};var c=HTMLAnchorElement.prototype.click;HTMLAnchorElement.prototype.click=function(){window.__opened=(window.__opened||[]).concat(["A.click "+this.href.slice(0,160)+" download="+this.getAttribute("download")+" target="+this.target]);return c.apply(this,arguments)}})()`);
    await a.js(`(function(){var b=[].filter.call(document.querySelectorAll('button'),function(b){return /download/i.test((b.getAttribute("aria-label")||"")+b.innerText)&&b.getBoundingClientRect().width>8})[0];b.scrollIntoView({block:"center"});b.click()})()`);
    for (let i = 0; i < 40 && !(await a.js(`!!document.querySelector('.dl-panel section')`)); i++) await wait(500);
    await wait(800); await a.shot("dl_" + kind);
    say(kind, "rows", await a.js(`(function(){var s=document.querySelector(".dl-panel section");return s?s.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"<svg/>").replace(/<!---->/g,"").slice(0,2600):document.querySelector(".dl-panel").innerText.slice(0,300)})()`));
    say(kind, "controls", await a.js(`JSON.stringify([].map.call(document.querySelectorAll(".dl-panel section a,.dl-panel section button"),function(b){return b.tagName+"|"+(b.getAttribute("aria-label")||b.innerText).replace(/\\s+/g," ").slice(0,50)+"|"+(b.getAttribute("href")||"").slice(0,100)+"|"+(b.target||"")+"|"+b.hasAttribute("download")}).slice(0,16))`));
    for (let i = 0; i < 2; i++) {
      const hit = await a.js(`(function(){var e=document.querySelectorAll(".dl-panel section a,.dl-panel section button")[${i}];if(!e)return "";e.scrollIntoView({block:"center"});var r=e.getBoundingClientRect();return JSON.stringify([r.left+r.width/2,r.top+r.height/2])})()`);
      if (!hit) break; const h = JSON.parse(hit); ev.length = 0; await wait(500);
      if (kind === "tv") { await a.js(`(function(){var e=document.querySelectorAll(".dl-panel section a,.dl-panel section button")[${i}];window.__cinejoySpatialNav.__set(e)})()`); say("OK", await a.ok()); } else await a.page.touchscreen.tap(h[0], h[1]);
      await wait(7000); say(kind, "pressed", i, "->", JSON.stringify(ev.slice(0, 12)), "path", await a.path(), "opened", await a.js("JSON.stringify(window.__opened||[])")); await a.shot("dl_" + kind + i);
      say("panel text", await a.js(`((document.querySelector(".dl-panel")||{}).innerText||"closed").replace(/\\s+/g," ").slice(0,400)`));
    }
  });
  process.exit(0);
})();
