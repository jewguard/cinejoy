const { run, say, wait, walk } = require("./kit.js");
(async () => {
  const plain = process.argv[2] === "plain";
  await run("tv", "/shorts", { name: "shorts " + (plain ? "plain" : "app"), settle: 5000, plain }, async (a) => {
    a.page.on("console", (m) => { if (m.type() === "error") say("console", m.text().slice(0, 200)); });
    for (let i = 0; i < 4; i++) { say("html", await a.js("document.body.innerHTML.length+' '+document.body.innerText.replace(/\\s+/g,' ').slice(0,120)")); await wait(3000); }
    await a.shot("shorts"); say("body", await a.js(`document.body.innerHTML.replace(/<script[\\s\\S]*?<\\/script>/g,"").replace(/<svg[\\s\\S]*?<\\/svg>/g,"").slice(0,1500)`));
    if (!plain) {
      await a.page.goto("https://cinejoy.pk/movies").catch(() => {}); await wait(6000);
      await a.js(`document.querySelector('button[aria-label="Settings"]').click()`); await wait(700); await a.js(`[].filter.call(document.querySelectorAll("button"),function(b){return b.innerText.trim()==="Shorts"})[0].click()`); await wait(5000);
      say("via menu", await a.path(), await a.at()); await a.shot("shorts_menu");
      const T = `(function(){return document.body.innerText.replace(/\\s+/g," ").slice(0,140)})()`;
      say("text", await a.js(T)); await a.ok(); await wait(1500); say("after OK", await a.at(), await a.js(T));
      for (const d of ["down", "down", "right", "down", "down", "right", "up", "left"]) { await a.move(d); await wait(700); say(d, await a.at()); }
      await a.shot("shorts_moved"); const r = await a.back(); say("Back", r); if (r === "none") { await a.page.goBack(); await wait(1500); } say("ends at", await a.path());
    }
  });
  process.exit(0);
})();
