const { run, press, say, wait, FIND, DOM } = require("./kit.js");
const WAYS = {
  escDoc: `document.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",code:"Escape",keyCode:27,which:27,bubbles:true}))`,
  escActive: `(document.activeElement||document.body).dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",code:"Escape",keyCode:27,which:27,bubbles:true,cancelable:true}))`,
  pointerBody: `document.body.dispatchEvent(new PointerEvent("pointerdown",{bubbles:true,cancelable:true,pointerType:"mouse",button:0}))`,
  mouseBody: `document.body.dispatchEvent(new MouseEvent("mousedown",{bubbles:true,cancelable:true,button:0}))`,
  clickBody: `document.body.dispatchEvent(new MouseEvent("click",{bubbles:true,cancelable:true,button:0}))`,
};
const cases = [
  ["season", "/series/259909-dexter-resurrection-2025", "button::Season 1", ".menu-panel"],
  ["oldest", "/series/259909-dexter-resurrection-2025", "button::Oldest", ".menu-panel"],
  ["popular", "/series", "Popular TV", ".menu-panel"],
  ["genre", "/series", "button::Genre", ".menu-panel"],
  ["allfilters", "/series", "button::All filters", ".menu-panel"],
  ["language", "/settings", "button::English", ".menu-panel"],
  ["theme", "/settings", "button::Default", ".menu-panel"],
  ["seek", "/settings", "button::10 seconds", ".menu-panel"],
  ["addlist", "/movie/1003596-avengers-doomsday-2026", "button::Add to list", ".menu-panel"],
  ["download", "/movie/1003596-avengers-doomsday-2026", "button::Download", ".menu-panel"],
];
const COUNT = (sel) => `(function(){var n=0;document.querySelectorAll(${JSON.stringify(sel)}+',[role="listbox"],[role="menu"],[role="dialog"]').forEach(function(e){var r=e.getBoundingClientRect(),s=getComputedStyle(e);if(r.width>40&&r.height>30&&s.visibility!=="hidden"&&s.display!=="none"&&Number(s.opacity)>0.2)n++});return n})()`;
(async () => {
  const pick = (process.argv[2] || "").split(",");
  for (const [name, path, label, sel] of cases) {
    if (pick[0] && !pick.includes(name)) continue;
    await run("tv", path, { name }, async (a) => {
      say(name, "opener", await a.js(`(function(){var e=${FIND(label, 0)};return e?e.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"").slice(0,500):"none"})()`));
      const n0 = await a.js(COUNT(sel));
      await press(a, label, 0, name);
      const n1 = await a.js(COUNT(sel));
      say(name, "open count", n0, n1, "expanded", await a.js(`JSON.stringify([].map.call(document.querySelectorAll('[aria-expanded="true"]'),function(e){return e.tagName+":"+(e.getAttribute("aria-label")||e.innerText).slice(0,40)}))`));
      say(name, "panel", await a.js(`(function(){var o=window.__cinejoySpatialNav.__overlay();if(!o)return "no overlay";return o.outerHTML.replace(/<svg[\\s\\S]*?<\\/svg>/g,"<svg/>").replace(/<!--[\\s\\S]*?-->/g,"").slice(0,1500)})()`));
      await a.shot("open_" + name);
      for (const [w, code] of Object.entries(WAYS)) {
        if (await a.js(COUNT(sel)) <= n0) { await a.ok(); await wait(900); }
        const before = await a.js(COUNT(sel));
        await a.js(`(function(){${code};return 1})()`);
        await wait(700);
        say(name, "way", w, "before", before, "after", await a.js(COUNT(sel)), "path", await a.path());
        if (await a.js(COUNT(sel)) <= n0) { await a.js(`(function(){var e=${FIND(label, 0)};if(e)e.click();return 1})()`); await wait(900); }
      }
      if (await a.js(COUNT(sel)) > n0) { await a.js(`(function(){var e=${FIND(label, 0)};if(e)e.click();return 1})()`); await wait(700); say(name, "way opener again after", await a.js(COUNT(sel))); }
    });
  }
  process.exit(0);
})();
