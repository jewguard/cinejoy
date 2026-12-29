const { open, say, wait } = require("./web.js");
(async () => {
  const seen = new Map();
  const hit = (type, u, frame) => { let k; try { const x = new URL(u); k = type + " " + x.protocol + "//" + x.host + x.pathname.replace(/[0-9a-f]{12,}|[A-Za-z0-9_-]{28,}/g, "*").split("/").slice(0, 5).join("/"); } catch (e) { k = type + " " + u.slice(0, 80); } if (!seen.has(k)) seen.set(k, [0, u.slice(0, 230), frame]); seen.get(k)[0]++; };
  const kind = process.argv[2] || "tv";
  const a = await open(kind, "/", { plain: true });
  a.ctx.on("request", (r) => { let f = ""; try { f = r.frame().parentFrame() ? "sub " + new URL(r.frame().url() || "about:blank").host : ""; } catch (e) {} hit(r.resourceType(), r.url(), f); });
  a.page.on("websocket", (w) => hit("websocket", w.url(), ""));
  a.page.on("pageerror", (e) => say("PAGE ERROR", String(e).slice(0, 160)));
  const click = async (re) => { const r = await a.js(`(function(){var e=[].filter.call(document.querySelectorAll("button,a,[role=button]"),function(x){var r=x.getBoundingClientRect();return r.width>5&&${re}.test((x.getAttribute("aria-label")||"")+" "+x.innerText)})[0];if(!e)return "missing";e.click();return "ok"})()`); say("click", String(re), r); await wait(2500); };
  for (const p of ["/", "/movies", "/series/259909-dexter-resurrection-2025", "/lists/discover", "/settings", "/calendar", "/search?q=batman"]) { await a.goto(p); for (let y = 1; y < 6; y++) { await a.js(`scrollTo(0,${y * 900})`); await wait(300); } }
  await click(/Sign In/); await a.goto("/settings"); await click(/Sign In/); await click(/Register/); await wait(4000); await a.shot("rq_register");
  await a.goto("/movies"); await click(/^\s*Chat/); await wait(3000); await a.shot("rq_chat");
  for (const w of ["/watch/movie/155", "/watch/tv/1396/1/1"]) { await a.goto(w); await wait(14000); await a.page.mouse.move(500, 300); await click(/^\s*Subtitles/); await click(/^\s*English/); await wait(1500); await a.shot("rq_eng"); await click(/English|SDH|subtitle/i); await wait(2500); await a.page.mouse.move(520, 320); await click(/Sync subtitle/); await wait(5000); await a.shot("rq_sync"); }
  for (const s of ["Light", "Nebula", "Solara", "Polaris"]) { await a.page.mouse.move(400 + s.length, 300); await click(/^\s*Servers/); await click(new RegExp("^\\s*" + s)); await wait(9000); say("server", s, await a.js(`(function(){var v=document.querySelector("video");return v?[v.readyState,v.currentTime.toFixed(1),(v.error||{}).code].join():"none"})()`)); }
  await a.goto("/shorts"); await wait(5000);
  await a.goto("/movie/155-the-dark-knight-2008"); await click(/Trailer/); await wait(6000);
  for (const [k, v] of seen) console.log("REQ", v[0], k.split(" ")[0], v[2] || "-", v[1]);
  process.exit(0);
})();
