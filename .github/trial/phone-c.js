const { run, tap, back, say, wait, vis } = require("./kit.js");
const cases = { series: "/series", movies: "/movies", settings: "/settings", home: "/", movie: "/movie/1003596-avengers-doomsday-2026" };
(async () => {
  for (const n of process.argv[2].split(",")) await run("phone", cases[n], { name: n }, async (a) => {
    await a.shot("pc_" + n);
    await a.js("scrollTo(0,500)"); await wait(900);
    say(n, "visible", JSON.stringify(await vis(a)));
    await a.shot("pc_" + n + "_2");
  });
  process.exit(0);
})();
