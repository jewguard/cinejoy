const { run, say, wait } = require("./kit.js");
(async () => {
  const seen = {};
  for (const p of ["/", "/movies", "/series/259909-dexter-resurrection-2025", "/movie/1003596-avengers-doomsday-2026", "/movie/155-the-dark-knight-2008", "/settings", "/lists", "/lists/discover", "/search?q=batman", "/watch/tv/1396/1/1"]) await run("phone", p, { name: p, settle: 7000 }, async (a) => {
    for (let y = 0; y < 6; y++) { await a.js(`scrollTo(0,${y * 900})`); await wait(400); }
    say(p, "outside", await a.js(`JSON.stringify([].filter.call(document.querySelectorAll("a[href],iframe[src]"),function(x){var u=x.href||x.src;return !/^https:\\/\\/(www\\.)?cinejoy\\.pk/.test(u)}).map(function(x){return x.tagName+" "+(x.href||x.src).slice(0,110)+" "+(x.target||"")+" "+(x.innerText||x.title||"").replace(/\\s+/g," ").slice(0,40)}))`));
    say(p, "buttons", await a.js(`JSON.stringify([].map.call(document.querySelectorAll("button"),function(x){return (x.getAttribute("aria-label")||x.innerText).replace(/\\s+/g," ").trim().slice(0,28)}).filter(function(x,i,l){return x&&l.indexOf(x)===i}).slice(0,70))`));
  });
  await run("tv", "/series/259909-dexter-resurrection-2025", { name: "recap" }, async (a) => {
    const f = [];
    a.page.on("framenavigated", (x) => f.push(x.url().slice(0, 100)));
    a.ctx.on("page", (x) => f.push("WINDOW " + x.url()));
    await a.js(`(function(){var e=[].filter.call(document.querySelectorAll("a"),function(x){return /Recap/.test(x.innerText)})[0];e.scrollIntoView();return e.outerHTML.slice(0,300)})()`).then((h) => say("recap html", h));
    const el = await a.page.$('a:has-text("Recap")'); if (el) { await el.click(); await wait(2500); } say("recap click", JSON.stringify(f), await a.path(), await a.js(`JSON.stringify([].map.call(document.querySelectorAll("iframe"),function(x){return x.src.slice(0,120)}))`)); await a.shot("recap");
  });
  process.exit(0);
})();
