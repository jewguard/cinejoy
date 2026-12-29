const { run, say, wait, walk } = require("./kit.js");
(async () => {
  await run("tv", "/calendar", { name: "calendar", settle: 6000 }, async (a) => {
    await walk(a, "down", 9, "cal"); await walk(a, "up", 9, "cal"); await walk(a, "right", 9, "cal"); await walk(a, "down", 4, "cal"); await walk(a, "left", 3, "cal"); await a.shot("cal");
  });
  process.exit(0);
})();
