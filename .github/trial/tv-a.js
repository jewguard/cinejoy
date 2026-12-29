const { run, state, press, back, walk, focus, say, wait } = require("./kit.js");
const part = process.argv[2];
const parts = {
  movies: () => run("tv", "/movies", {}, async (a) => { await walk(a, "down", 30, "movies"); await a.shot("movies_down"); await walk(a, "right", 8, "movies"); await walk(a, "up", 30, "movies"); await a.shot("movies_up"); }),
  series: () => run("tv", "/series", {}, async (a) => { await walk(a, "down", 12, "series"); await press(a, "Popular", 0, "series menu"); await a.shot("series_menu"); await walk(a, "down", 5, "series menu"); await back(a, "series menu"); await a.shot("series_menu_back"); }),
  home: () => run("tv", "/", {}, async (a) => { await walk(a, "down", 45, "home"); await a.shot("home_down"); await walk(a, "up", 45, "home"); await a.shot("home_up"); }),
  settings: () => run("tv", "/settings", {}, async (a) => { await walk(a, "down", 75, "settings"); await a.shot("settings_down"); }),
  tabs: () => run("tv", "/settings", {}, async (a) => {
    for (const t of ["Account", "Appearance", "Playback", "Servers", "Subtitles", "Ads", "Febbox"]) {
      await a.js("scrollTo(0,0)"); await wait(600);
      const f = await focus(a, "button::" + t); const r = await a.ok(); await wait(1500);
      say("tab", t, f, r, "| at", await a.at(), "| headings on screen", await a.js(`JSON.stringify([].map.call(document.querySelectorAll("h2"),function(h){return [h.innerText.slice(0,24),Math.round(h.getBoundingClientRect().top)]}).filter(function(x){return x[1]>-20&&x[1]<720}))`), "| section", await a.js(`(function(){var c=window.__cinejoySpatialNav.__cur();var s=c&&c.closest("section");return s&&s.querySelector("h2")?s.querySelector("h2").innerText:"no section"})()`));
    }
  }),
  drops: () => run("tv", "/settings", {}, async (a) => {
    for (const t of ["button::English", "button::Default", "button::10 seconds"]) { await press(a, t); await a.shot("drop_" + t.replace(/\W+/g, "")); await walk(a, "down", 3, t); await back(a, t); }
  }),
  signin: () => run("tv", "/settings", {}, async (a) => { await press(a, "button::Sign In"); await a.shot("signin"); await walk(a, "down", 8, "signin"); await walk(a, "up", 8, "signin"); await back(a, "signin"); await press(a, "How to get your token"); await a.shot("febbox"); await walk(a, "down", 6, "febbox"); await back(a, "febbox"); }),
  chat: () => run("tv", "/settings", {}, async (a) => { await press(a, "button::Chat"); await wait(2500); await a.shot("chat"); await state(a, "chat later"); await walk(a, "down", 8, "chat"); await walk(a, "up", 8, "chat"); await walk(a, "left", 5, "chat"); await back(a, "chat"); await a.shot("chat_back"); }),
  servers: () => run("tv", "/settings", {}, async (a) => { await press(a, "Reorder Nebula"); await a.shot("servers"); await walk(a, "down", 3, "servers"); await walk(a, "up", 3, "servers"); say("order", await a.js(`JSON.stringify([].map.call(document.querySelectorAll('button[aria-label^="Reorder"]'),function(b){return b.getAttribute("aria-label").slice(8,16)}))`)); await back(a, "servers"); }),
  player: () => run("tv", "/settings/player", {}, async (a) => { await walk(a, "down", 14, "player"); await walk(a, "up", 14, "player"); await walk(a, "left", 6, "player"); await walk(a, "up", 6, "player"); await press(a, "Cast, in"); await a.shot("player_ok"); await walk(a, "down", 5, "player"); await back(a, "player"); }),
  lists: () => run("tv", "/lists", {}, async (a) => { await press(a, "New list"); await a.shot("newlist"); await walk(a, "down", 6, "newlist"); await back(a, "newlist"); await press(a, "Import a file"); await a.shot("import"); await back(a, "import"); }),
  search: () => run("tv", "/search", {}, async (a) => { await press(a, "Search keywords"); await a.js(`(function(){var i=document.querySelector('input[placeholder^="Search"]');i.focus();return 1})()`); await a.page.keyboard.type("batman", { delay: 60 }); await wait(3500); await state(a, "search typed"); await a.shot("search_typed"); await walk(a, "down", 6, "search"); await walk(a, "right", 5, "search"); await back(a, "search"); await a.shot("search_back"); }),
  movie: () => run("tv", "/movie/1003596-avengers-doomsday-2026", {}, async (a) => { for (const t of ["Add to list", "Download", "Watched", "Collection", "Trailer"]) { await press(a, t, 0, "movie " + t); await a.shot("movie_" + t.replace(/\W+/g, "")); await walk(a, "down", 4, "movie " + t); if ((await a.path()).startsWith("/movie/1003596")) await back(a, "movie " + t); await a.goto("/movie/1003596-avengers-doomsday-2026"); } await walk(a, "down", 30, "movie"); await a.shot("movie_down"); await walk(a, "up", 30, "movie"); }),
  show: () => run("tv", "/series/259909-dexter-resurrection-2025", {}, async (a) => { await walk(a, "down", 30, "show"); await a.shot("show_down"); await walk(a, "up", 30, "show"); await a.shot("show_up"); await walk(a, "right", 12, "show"); await press(a, "View Ratings"); await a.shot("ratings"); await walk(a, "down", 5, "ratings"); await back(a, "ratings"); await press(a, "Season"); await a.shot("season"); await walk(a, "down", 4, "season"); await back(a, "season"); }),
};
(async () => { for (const p of part.split(",")) await parts[p](); process.exit(0); })();
