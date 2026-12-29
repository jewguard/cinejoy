const { run, say, wait, press, focus } = require("./kit.js");
(async () => {
  await run("tv", "/settings", { name: "settings" }, async (a) => {
    say("nav", await a.js(`document.querySelector(".settings-nav").outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"").slice(0,2500)`));
    say("navstyle", await a.js(`(function(){var o=[];for(var e=document.querySelector(".settings-nav");e&&e!==document.body;e=e.parentElement){var s=getComputedStyle(e);o.push(e.tagName+"."+e.className.slice(0,60)+" "+s.position+" top"+s.top)}return o.join(" < ")})()`));
    say("sections", await a.js(`JSON.stringify([].map.call(document.querySelectorAll("section"),function(s){return [s.id,s.className,(s.querySelector("h2")||{}).innerText,s.parentElement.tagName+"."+s.parentElement.className.slice(0,60)+"#"+s.parentElement.id]}))`));
    for (const t of ["Appearance", "Servers", "Febbox"]) {
      await a.js("scrollTo(0,0)"); await wait(500);
      await a.js(`(function(){var b=[].filter.call(document.querySelectorAll(".settings-tab"),function(x){return x.innerText.trim()===${JSON.stringify(t)}})[0];b.click();return 1})()`);
      const seen = []; for (let i = 0; i < 12; i++) { seen.push(await a.js(`Math.round(scrollY)+":"+[].map.call(document.querySelectorAll("section h2"),function(h){return h.innerText.slice(0,8)+Math.round(h.getBoundingClientRect().top)}).filter(function(x){var n=Number(x.slice(8));return n>-60&&n<300}).join("/")`)); await wait(100); }
      say("site itself, tab", t, JSON.stringify(seen), "active", await a.js(`JSON.stringify([].map.call(document.querySelectorAll(".settings-tab.is-active"),function(x){return x.innerText.trim()}))`));
    }
  });
  await run("tv", "/movies", { name: "bar" }, async (a) => {
    await a.js("scrollTo(0,2000)"); await wait(1500);
    say("bars", await a.js(`(function(){var o=[];document.querySelectorAll('button,[role="radio"],a').forEach(function(b){for(var e=b;e&&e!==document.body;e=e.parentElement){var s=getComputedStyle(e);if(s.position==="fixed"||s.position==="sticky"){var k=e.tagName+"."+String(e.className).slice(0,100)+"|"+s.position+" z"+s.zIndex+" "+Math.round(e.getBoundingClientRect().top);if(o.indexOf(k)<0)o.push(k);break}}});return JSON.stringify(o)})()`));
  });
  await run("tv", "/", { name: "banner" }, async (a) => {
    say("bars", await a.js(`(function(){var o=[];document.querySelectorAll('button,[role="radio"],a').forEach(function(b){for(var e=b;e&&e!==document.body;e=e.parentElement){var s=getComputedStyle(e);if(s.position==="fixed"||s.position==="sticky"){var k=e.tagName+"."+String(e.className).slice(0,100)+"|"+s.position+" z"+s.zIndex+" "+Math.round(e.getBoundingClientRect().top);if(o.indexOf(k)<0)o.push(k);break}}});return JSON.stringify(o)})()`));
  });
  await run("tv", "/movie/1003596-avengers-doomsday-2026", { name: "trailer" }, async (a) => {
    await press(a, "Trailer"); 
    say("trailer html", await a.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();return o?o.outerHTML.slice(0,1500):"none"})()`));
    await a.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();o.click();return 1})()`); await wait(700);
    say("after overlay.click", await a.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();return o?"still open":"closed"})()`));
    await press(a, "Mark as watched"); say("toast", await a.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();return o?o.outerHTML.slice(0,900):"none"})()`));
    for (let i = 0; i < 8; i++) { await wait(1000); say("toast after", i + 2, "s", await a.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();return o?o.innerText:"gone"})()`)); }
  });
  process.exit(0);
})();
