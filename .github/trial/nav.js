const { run, say, wait } = require("./kit.js");
(async () => {
  for (const kind of ["tv", "phone"]) for (const from of ["/movies", "/series/259909-dexter-resurrection-2025", "/lists"]) await run(kind, from, { name: kind + from, settle: 6000 }, async (a) => {
    let loads = 0; a.page.on("load", () => loads++);
    say(kind, from, "buttons", await a.js(`JSON.stringify([].filter.call(document.querySelectorAll("header a,header button,nav a,nav button,[class*=nav] button"),function(b){return /search|settings/i.test((b.getAttribute("aria-label")||"")+b.innerText+(b.getAttribute("href")||""))}).map(function(b){return b.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"").slice(0,260)+" @"+Math.round(b.getBoundingClientRect().left)+","+Math.round(b.getBoundingClientRect().top)+"x"+Math.round(b.getBoundingClientRect().width)}))`));
    for (const word of ["Search", "Settings"]) {
      loads = 0; const t0 = Date.now();
      const r = await a.js(`(function(){var b=[].filter.call(document.querySelectorAll('button[aria-label="${word}"],a[aria-label="${word}"]'),function(b){return b.getBoundingClientRect().width>8})[0];if(!b)return "none";b.click();return b.tagName})()`);
      for (let i = 0; i < 60 && !(await a.path()).startsWith("/" + word.toLowerCase()); i++) await wait(100);
      say(kind, from, word, "clicked", r, "path", await a.path(), "ms", Date.now() - t0, "loads", loads, "inputs", await a.js(`JSON.stringify([].map.call(document.querySelectorAll("input"),function(i){return i.type+":"+i.placeholder}))`));
      await wait(1500); say("after", await a.js(`JSON.stringify([].map.call(document.querySelectorAll("input"),function(i){return i.type+":"+i.placeholder}))`)); await a.shot("nav_" + kind + word);
      await a.page.goBack().catch(() => {}); await wait(3000);
    }
    if (kind === "tv") { loads = 0; const t0 = Date.now(); say("search key", await a.js(`window.__cinejoySpatialNav.jumpToQuickNav?window.__cinejoySpatialNav.jumpToQuickNav("search"):Object.keys(window.__cinejoySpatialNav).join()`)); await wait(4500); say("search key path", await a.path(), "loads", loads); }
  });
  process.exit(0);
})();
