const { run, say, wait, focus, walk } = require("./kit.js");
const N = `(function(){var m=window.__cinejoySpatialNav.__map();var o={};m.forEach(function(e){var p=e.parentElement&&e.parentElement.closest("a[href],button,[role=button]");while(p&&m.indexOf(p)<0)p=p.parentElement&&p.parentElement.closest("a[href],button,[role=button]");if(!p)return;var r=e.getBoundingClientRect(),q=p.getBoundingClientRect();var k=e.tagName+"["+(e.getAttribute("aria-label")||e.innerText||"").slice(0,40)+"] in "+p.tagName+"."+String(p.className).slice(0,40)+" at "+Math.round(r.left-q.left)+","+Math.round(r.top-q.top)+" "+Math.round(r.width)+"x"+Math.round(r.height)+" of "+Math.round(q.width)+"x"+Math.round(q.height);o[k]=(o[k]||0)+1});return JSON.stringify(o)})()`;
(async () => {
  await run("tv", "/watch/tv/1396/1/2", { name: "watched", settle: 14000 }, async (a) => {
    for (let i = 0; i < 14; i++) { await a.js(`(function(){var v=document.querySelector("video");if(v&&v.currentTime<400)v.currentTime=600})()`); await wait(4000); }
    say("video", await a.js(`(function(){var v=document.querySelector("video");return v?v.currentTime:"none"})()`)); say("keys", await a.js(`JSON.stringify(Object.keys(localStorage))`));
    await a.goto("/"); say("home nested", await a.js(N)); await a.js("scrollTo(0,500)"); await wait(1500); await a.shot("nest_home"); say("home nested", await a.js(N));
    say("rows", await a.js(`JSON.stringify([].map.call(document.querySelectorAll("h2,h3"),function(h){return h.innerText.slice(0,40)}).slice(0,20))`));
    await a.js("scrollTo(0,0)"); await focus(a, "button::Play"); await walk(a, "down", 6, "home"); await walk(a, "right", 5, "home"); await walk(a, "up", 6, "home"); await a.shot("nest_home2");
    for (const p of ["/series/1396-breaking-bad-2008", "/lists/discover", "/movies", "/calendar", "/search?q=batman"]) { await a.goto(p); await a.js("scrollTo(0,500)"); await wait(1200); say(p, "nested", await a.js(N)); await a.shot("nest" + p.replace(/\W+/g, "_")); }
  });
  process.exit(0);
})();
