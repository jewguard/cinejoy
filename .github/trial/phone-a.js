const { run, tap, back, say, wait, state } = require("./kit.js");
const M = "/movie/1003596-avengers-doomsday-2026", S = "/series/259909-dexter-resurrection-2025";
const cases = {
  season: [S, "button::Season 1"], ratings: [S, "View Ratings"], oldest: [S, "Oldest"],
  popular: ["/series", "Popular TV"], genre: ["/series", "button::Genre"], filters: ["/series", "filters"],
  language: ["/settings", "button::English"], seek: ["/settings", "button::10 seconds"], signin: ["/settings", "button::Sign In"], chat: ["/settings", "button::Chat"],
  addlist: [M, "Add to list"], download: [M, "Download"], collection: [M, "Collection"], trailer: [M, "Trailer"],
  newlist: ["/lists", "New list"], importfile: ["/lists", "Import a file"], playerpage: ["/settings/player", "Cast, in"],
};
(async () => {
  for (const n of process.argv[2].split(",")) {
    const [path, label] = cases[n];
    await run("phone", path, { name: n }, async (a) => {
      await tap(a, label, 0, n);
      await a.shot("p_" + n);
      const r1 = await back(a, n + " 1st");
      await a.shot("p_" + n + "_b1");
      const r2 = await back(a, n + " 2nd");
      say(n, "SUMMARY", r1, r2);
    });
  }
  process.exit(0);
})();
