const { run, say, wait } = require("./kit.js");
(async () => {
  await run("phone", "/watch/tv/1396/1/1", { name: "sub", settle: 14000 }, async (a) => {
    const V = `(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused?"paused":"playing",v.currentTime.toFixed(1)].join():"none"})()`;
    for (let i = 0; i < 20 && !/playing/.test(await a.js(V)); i++) await wait(1500);
    const HTML = `(document.querySelector(".settings-popover")||{outerHTML:"closed"}).outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"").replace(/<!---->/g,"").slice(0,2600)`;
    const show = async () => { if (!(await a.js(`(function(){var b=document.querySelector('button[aria-label="Subtitles"]');return b&&!document.documentElement.classList.contains("cinejoy-hud-hidden")})()`))) { await a.page.touchscreen.tap(206, 250); await wait(500); } const b = JSON.parse(await a.js(`(function(){var r=document.querySelector('button[aria-label="Subtitles"]').getBoundingClientRect();return JSON.stringify([r.left+r.width/2,r.top+r.height/2])})()`)); await a.page.touchscreen.tap(b[0], b[1]); await wait(1200); };
    await show(); say("open", await a.js(HTML));
    await a.js(`document.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",code:"Escape",keyCode:27,which:27,bubbles:true,cancelable:true}))`); await wait(700); say("after Escape", (await a.js(HTML)).slice(0, 700));
    await a.js("document.body.click()"); await wait(700); say("after body click", (await a.js(HTML)).slice(0, 700));
    if ((await a.js(HTML)) === "closed") await show();
    say("back 1", await a.back(), await wait(700), (await a.js(HTML)).slice(0, 500)); say("back 2", await a.back(), await wait(700), (await a.js(HTML)).slice(0, 300)); await a.shot("sub");
  });
  process.exit(0);
})();
