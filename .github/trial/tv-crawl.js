const { open, crawl, say, wait, DOM } = require("./web.js");
(async () => {
  const pages = (process.argv[2] || "/,/movies,/series,/lists,/lists/discover,/search,/settings,/settings/player,/provider/8,/movie/1003596-avengers-doomsday-2026,/series/259909-dexter-resurrection-2025,/watch/movie/1828066").split(",");
  for (const p of pages) {
    const app = await open("tv", p);
    try {
      await app.goto(p);
      await app.shot(p.replace(/\W+/g, "_"));
      await crawl(app, p);
    } catch (e) { say(p, "FAILED", String(e.stack).slice(0, 400)); }
    await app.browser.close();
  }
  process.exit(0);
})();
