const { run, press, say, wait, state, walk, back, focus, FIND } = require("./kit.js");
const parts = {
  preview: () => run("tv", "/settings/player", { name: "preview" }, async (a) => {
    say("preview style", await a.js(`(function(){var e=document.querySelector(".preview");var s=getComputedStyle(e);return [s.position,s.zIndex,e.className,e.getAttribute("role")].join("|")})()`));
    for (let i = 0; i < 6; i++) { const r = await a.back(); say("player settings Back press", i + 1, r, await a.path()); }
  }),
  hover: () => run("tv", "/", { name: "hover" }, async (a) => {
    const b = JSON.parse(await a.js(`(function(){scrollTo(0,600);var e=[].filter.call(document.querySelectorAll('a[href^="/movie/"]'),function(x){var r=x.getBoundingClientRect();return r.width>60&&r.top>60&&r.top<560&&r.left>60&&r.right<1270})[0];var r=e.getBoundingClientRect();return JSON.stringify([r.left+r.width/2,r.top+r.height/2])})()`));
    await a.page.mouse.move(b[0], b[1], { steps: 6 }); await wait(2500);
    say("hover preview", await a.js(`(function(){return JSON.stringify([].map.call(document.querySelectorAll('.preview,[class*="preview"]'),function(e){var s=getComputedStyle(e),r=e.getBoundingClientRect();return [e.tagName,e.className.slice(0,120),s.position,s.zIndex,Math.round(r.width)+"x"+Math.round(r.height)].join("|")}).slice(0,8))})()`));
    await state(a, "hover"); await a.shot("hover");
  }),
  reorder: () => run("tv", "/settings", { name: "reorder" }, async (a) => {
    const order = () => a.js(`JSON.stringify([].map.call(document.querySelectorAll('[aria-label^="Reorder"]'),function(b){return b.getAttribute("aria-label").slice(8,16)}))`);
    say("order", await order(), "html", await a.js(`(function(){var e=document.querySelector('[aria-label^="Reorder"]');return e.outerHTML.slice(0,500)+" PARENT "+e.parentElement.outerHTML.slice(0,300)})()`));
    await focus(a, "Reorder Nebula");
    await a.js(`(function(){var e=document.querySelector('[aria-label^="Reorder Nebula"]');e.focus();e.dispatchEvent(new KeyboardEvent("keydown",{key:"ArrowUp",code:"ArrowUp",keyCode:38,which:38,altKey:true,bubbles:true,cancelable:true}));return 1})()`); await wait(800);
    say("after synthetic alt+up", await order(), "active", await a.js(`document.activeElement.getAttribute("aria-label")`));
    await a.js(`(function(){var e=document.querySelector('[aria-label^="Reorder Nebula"]');e.focus();e.dispatchEvent(new KeyboardEvent("keydown",{key:"ArrowDown",code:"ArrowDown",keyCode:40,which:40,altKey:true,bubbles:true,cancelable:true}));return 1})()`); await wait(800);
    say("after synthetic alt+down", await order(), "storage", await a.js(`(localStorage.getItem("cinejoy_settings")||"").slice(0,900)`));
  }),
  importfile: () => run("tv", "/lists", { name: "import" }, async (a) => { await press(a, "Import a file"); await wait(1500); await a.shot("tv_import"); await back(a, "import"); await a.js(`(function(){var e=${FIND("Import a file", 0)};e&&e.click();return 1})()`); await wait(1000); const el = await a.page.$('text=Import a file'); if (el) { await el.click(); await wait(1500); say("import after real click"); } }),
  modal: () => run("tv", "/", { name: "modal" }, async (a) => {
    await a.goto("/settings"); await press(a, "button::Modal"); await a.goto("/"); await walk(a, "down", 3, "modal"); await a.ok(); await wait(3500); await state(a, "modal open"); await a.shot("modal_open"); await walk(a, "down", 12, "modal inside"); await walk(a, "up", 12, "modal inside"); await back(a, "modal"); await a.shot("modal_back");
  }),
  watch: () => run("tv", "/watch/movie/155", { name: "watch", settle: 15000 }, async (a) => { say("video", await a.js(`(function(){var v=document.querySelector("video");return v?[v.readyState,v.paused,v.currentTime,v.duration,(v.error||{}).code].join():"none "+(document.body.innerText||"").slice(0,200)})()`)); await a.shot("watch1"); await walk(a, "down", 3, "watch"); await wait(300); await walk(a, "right", 10, "watch"); await a.shot("watch2"); }),
  settingsup: () => run("tv", "/settings", { name: "settingsup" }, async (a) => { await focus(a, "Switch to Beta"); await walk(a, "up", 60, "settings"); }),
  chip: () => run("tv", "/settings/player", { name: "chip" }, async (a) => { say("panel", await a.js(`(function(){var o=[].map.call(document.querySelectorAll("h1,h2,h3,button"),function(e){return e.tagName+":"+(e.getAttribute("aria-label")||e.innerText).slice(0,60)});return JSON.stringify(o).slice(0,3000)})()`)); await a.shot("chip"); }),
};
(async () => { for (const p of process.argv[2].split(",")) await parts[p](); process.exit(0); })();
