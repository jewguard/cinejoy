const { open, say, wait } = require("./web.js");
const fs = require("fs");
(async () => {
  const js = /openSearchJS = "((?:[^"\\]|\\.)*)"/.exec(fs.readFileSync("macos/CineJoy/MainWindowController.swift", "utf8"))[1].replace(/\\(["\\])/g, "$1");
  for (const from of ["/movies", "/", "/settings", "/lists"]) {
    const a = await open("tv", from, { plain: true });
    await a.goto(from);
    await a.js(`window.__l=[];["focusin","focusout"].forEach(function(n){document.addEventListener(n,function(e){window.__l.push(n+" "+e.target.tagName+"."+(e.target.placeholder||"")+"@"+(performance.now()|0))},true)});window.__t=performance.now()|0`);
    say(from, "search answered", await a.js(js), "at", await a.js("window.__t"));
    for (let i = 0; i < 5; i++) { await wait(700); say(from, "active", await a.js(`document.activeElement.tagName+"."+(document.activeElement.placeholder||"")`)); }
    say(from, "events", await a.js("window.__l.join(' ; ')"));
    say(from, "inputs", await a.js(`JSON.stringify([].map.call(document.querySelectorAll('input'),function(i){var r=i.getBoundingClientRect();return [i.type,i.name,i.placeholder,i.matches('input[type="search"],input[name="q"],input[placeholder*="earch"]'),Math.round(r.width),Math.round(r.top),getComputedStyle(i).visibility,i.disabled]}))`));
    await a.page.keyboard.type("batman", { delay: 60 }); await wait(1500);
    say(from, "typed", await a.path());
    await a.browser.close();
  }
  process.exit(0);
})();
