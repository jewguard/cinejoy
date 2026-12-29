const { open, say, wait } = require("./web.js");
(async () => {
  const app = await open("tv", "/");
  const seen = {};
  app.page.on("response", async (r) => { try { const u = r.url(); if (/cinejoy\.pk.*\.js/.test(u) && !seen[u]) { seen[u] = await r.text(); } } catch (e) {} });
  for (const p of ["/series", "/settings", "/series/259909-dexter-resurrection-2025", "/watch/movie/155", "/lists"]) await app.goto(p);
  const pats = ["wss?://[a-z0-9.-]+","new WebSocket\\(","/party","window\\.open\\(","youtube\\.com/watch","requestPictureInPicture","webkitShowPlaybackTargetPicker","chrome\\.cast","Notification\\.","navigator\\.share","clipboard","mediaSession","requestFullscreen","webkitEnterFullscreen","wakeLock","navigator\\.userAgent","matchMedia\\("].concat(process.argv.slice(2));
  say("files", Object.keys(seen).length);
  for (const p of pats) {
    let n = 0;
    for (const [u, t] of Object.entries(seen)) {
      const re = new RegExp(p, "g"); let m;
      while ((m = re.exec(t)) && n < 14) { n++; say("HIT", p, u.split("/").pop(), JSON.stringify(t.slice(Math.max(0, m.index - 160), m.index + 260))); }
    }
    say("END", p, n);
  }
  await app.browser.close(); process.exit(0);
})();
