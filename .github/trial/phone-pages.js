const { run, say, wait } = require("./kit.js");
const PAGES = ["/", "/movies", "/shows", "/lists", "/search", "/settings", "/settings/player", "/shorts", "/calendar", "/history", "/series/259909-dexter-resurrection-2025", "/movie/155-the-dark-knight-2008"];
(async () => {
  const part = process.argv[2].split("-").map(Number);
  for (const p of PAGES.slice(part[0], part[1])) await run("phone", p, { name: "phone " + p, settle: 5000 }, async (a) => {
    say(p, "is", await a.path(), "fixed", await a.js(`JSON.stringify([].filter.call(document.querySelectorAll('div[class*="fixed"][class*="inset-0"],[role=dialog],[role=menu],.preview,.shorts-root'),function(e){return e.getBoundingClientRect().width>0}).map(function(e){var s=getComputedStyle(e);return e.className.toString().slice(0,50)+"|"+s.position+"|"+s.zIndex+"|"+s.pointerEvents+"|"+!!e.querySelector("button")}))`));
    const r = await a.back(); say(p, r === "none" ? "PASS Back leaves at once" : "FAIL Back returned " + r, await a.path());
  });
  process.exit(0);
})();
