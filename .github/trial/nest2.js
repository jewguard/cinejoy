const { run, say, wait, focus, press, walk, back } = require("./kit.js");
const N = `(function(){var m=window.__cinejoySpatialNav.__map(),o={};m.forEach(function(e){var p=e.parentElement&&e.parentElement.closest('a[href], [role="button"]');if(!p||m.indexOf(p)<0)return;var r=e.getBoundingClientRect(),q=p.getBoundingClientRect(),d=Math.round(r.top+r.height/2-q.top-q.height/2);var k=e.tagName+"["+(e.getAttribute("aria-label")||e.innerText||"").replace(/\\s+/g," ").slice(0,30)+"] in "+p.tagName+" dy "+d+(Math.abs(d)<=4?" SAME ROW":"");o[k]=(o[k]||0)+1});return m.length+" "+JSON.stringify(o)})()`;
const part = process.argv[2];
const Q = `(function(){var m=window.__cinejoySpatialNav.__map();return JSON.stringify([].map.call(document.querySelectorAll('.episode-popover [role="button"], .episode-popover button'),function(e){var r=e.getBoundingClientRect(),p=e.parentElement.closest('a[href], [role="button"]');return (m.indexOf(e)<0?"- ":"+ ")+e.tagName+" "+(e.getAttribute("aria-label")||e.innerText||"").replace(/\\s+/g," ").slice(0,24)+" "+[r.left,r.top,r.width,r.height].map(Math.round).join()+" dis "+e.getAttribute("aria-disabled")+" cur "+e.getAttribute("aria-current")+" tab "+e.getAttribute("tabindex")+" pe "+getComputedStyle(e).pointerEvents+(p?" inside "+(p.getAttribute("aria-label")||""):"")}))})()`;
(async () => {
  if (part === "row") return run("tv", "/watch/tv/1396/1/2", { name: "row", settle: 14000 }, async (a) => {
    await a.move("down"); await wait(400); await press(a, "button::Episodes", 0, "episodes"); say("all", await a.js(Q)); await a.shot("row0");
    const cur = `(function(){var c=window.__cinejoySpatialNav.__cur(),p=c&&c.parentElement&&c.parentElement.closest('a[href], [role="button"]');return (c.getAttribute("aria-label")||c.innerText).slice(0,30)+(p?" of "+p.getAttribute("aria-label"):"")+" @"+Math.round(c.getBoundingClientRect().left)})()`;
    for (const d of ["down", "right", "right", "right", "left", "left", "left", "down", "right", "right", "left", "up", "up", "down"]) { await a.move(d); await wait(250); say(d, "->", await a.js(cur)); }
    await a.shot("row1"); say("all", await a.js(Q)); process.exit(0);
  }).then(() => process.exit(0));
  if (part === "player") await run("tv", "/watch/tv/1396/1/2", { name: "player", settle: 14000 }, async (a) => {
    await a.move("down"); await wait(400); await press(a, "button::Episodes", 0, "episodes"); say("panel", await a.js(N)); await a.shot("np0");
    await walk(a, "down", 5, "panel"); await walk(a, "right", 4, "panel"); await walk(a, "up", 6, "panel"); say("panel", await a.js(N)); await a.shot("np1");
    for (const l of ["Show more"]) { say("focus", await focus(a, l)); say("at", await a.at()); await a.move("down"); say("down", await a.at()); await a.move("up"); say("up", await a.at()); }
    await back(a, "back"); say("path", await a.path());
    for (const l of ["Servers", "Subtitles", "Settings"]) { await a.move("down"); await wait(400); await press(a, "button::" + l, 0, l); say(l, await a.js(N)); await back(a, "back " + l); }
  });
  else for (const p of part.split(",")) await run("tv", p, { name: p, settle: 7000 }, async (a) => { for (let y = 0; y < 4; y++) { say(p, y, await a.js(N)); await a.js("scrollBy(0,650)"); await wait(1300); await a.move("down"); } });
  process.exit(0);
})();
