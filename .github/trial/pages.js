const { run, say, wait, press, walk } = require("./kit.js"); const { crawl } = require("./web.js");
const which = process.argv[2];
(async () => {
  const paths = {};
  if (process.argv[3]) paths[which] = process.argv[3]; else await run("tv", "/movies", { name: "find", settle: 6000 }, async (a) => {
    for (const w of ["Settings", "Watch History", "Calendar", "Shorts"]) {
      await a.js(`(function(){var b=document.querySelector('header button[aria-label="Settings"],nav button[aria-label="Settings"],button[aria-label="Settings"]');if(b)b.click()})()`); await wait(700);
      const r = await a.js(`(function(){var h=[].filter.call(document.querySelectorAll("a,button,[role=menuitem]"),function(x){return x.innerText.trim()===${JSON.stringify(w)}&&x.getBoundingClientRect().width>8})[0];if(!h)return "missing";var o=h.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"").slice(0,200);h.click();return o})()`);
      await wait(4000); paths[w] = await a.path(); say("menu", w, r, "->", paths[w]);
    }
  });
  for (const w of which.split(",")) {
    const p = paths[w] || "/" + w.toLowerCase().replace("watch ", "");
    await run("tv", p, { name: "tv " + w, settle: 7000 }, async (a) => {
      await a.shot("tv_" + w.replace(/ /g, "")); say("start", await a.at()); await crawl(a, "tv " + w);
      await walk(a, "down", 10, "tv " + w); await a.shot("tv2_" + w.replace(/ /g, "")); await walk(a, "up", 10, "tv " + w); await walk(a, "right", 4, "tv " + w);
      say("OK", await a.at(), await a.ok()); await wait(2500); say("after OK", await a.path(), await a.at(), "overlay", await a.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();return o?String(o.className).slice(0,100):null})()`)); await a.shot("tv3_" + w.replace(/ /g, ""));
      say("Back", await a.back(), await a.path()); say("Back", await a.back(), await a.path());
      say("html", await a.js(`document.querySelector("main,#svelte,body").innerText.replace(/\\s+/g," ").slice(0,500)`));
    });
    await run("phone", p, { name: "phone " + w, settle: 7000 }, async (a) => { await a.shot("ph_" + w.replace(/ /g, "")); say("Back", await a.back(), await a.path()); say("frames", JSON.stringify(a.page.frames().map((f) => f.url().slice(0, 100)))); });
  }
  process.exit(0);
})();
