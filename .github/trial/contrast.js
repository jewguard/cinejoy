const { run, press, focus, say, wait, tap } = require("./kit.js");
const LOW = `(function(){function rgb(c){var m=/rgba?\\(([^)]+)\\)/.exec(c);if(!m)return null;var p=m[1].split(/[ ,/]+/).map(Number);return [p[0],p[1],p[2],p.length>3?p[3]:1]}function lum(c){var a=c.slice(0,3).map(function(v){v/=255;return v<=0.03928?v/12.92:Math.pow((v+0.055)/1.055,2.4)});return 0.2126*a[0]+0.7152*a[1]+0.0722*a[2]}
var out={};var w=document.createTreeWalker(document.body,NodeFilter.SHOW_ELEMENT);var e;while(e=w.nextNode()){var own=e.tagName==="svg"||[].some.call(e.childNodes,function(n){return n.nodeType===3&&n.nodeValue.trim()});if(!own)continue;var r=e.getBoundingClientRect();if(r.width<4||r.height<4||r.right<0||r.left>innerWidth)continue;var s=getComputedStyle(e);if(s.visibility==="hidden")continue;var col=rgb(s.color);if(!col||col[3]<0.2)continue;var p=e,bg=null,img=false,op=1;while(p&&p.nodeType===1){var t=getComputedStyle(p);op*=Number(t.opacity);if(t.backgroundImage!=="none"){img=true;break}var b=rgb(t.backgroundColor);if(b&&b[3]>0.6){bg=b;break}p=p.parentElement}if(img||op<0.3)continue;bg=bg||[5,5,5,1];var a=lum(col),c=lum(bg);var k=(Math.max(a,c)+0.05)/(Math.min(a,c)+0.05);if(k<1.6){var b2=e.closest("button,a,[role=button]")||e;var n=(b2.getAttribute("aria-label")||b2.innerText||e.textContent||"").replace(/\\s+/g," ").slice(0,30)+" | "+String(b2.className).slice(0,150)+" | "+s.color+" on "+bg.slice(0,3);out[n]=(out[n]||0)+1}}return JSON.stringify(out,null,0)})()`;
const S = "/series/259909-dexter-resurrection-2025", M = "/movie/1003596-avengers-doomsday-2026";
(async () => {
  const kind = process.argv[2];
  for (const p of [S, M, "/", "/movies", "/series", "/settings", "/settings/player", "/lists", "/lists/discover", "/search?q=batman", "/calendar"]) await run(kind, p, { name: kind + p, settle: 5000 }, async (a) => {
    if (p === S) await a.js(`[].filter.call(document.querySelectorAll('button'),function(b){return /season as/.test(b.getAttribute("aria-label")||"")})[0].click()`);
    if (p === M) await a.js(`[].filter.call(document.querySelectorAll('button'),function(b){return /Mark as/.test(b.getAttribute("aria-label")||"")})[0].click()`);
    await wait(1200); say(kind, p, "LOW", await a.js(LOW)); await a.shot("ct_" + kind + p.replace(/\W+/g, "_"));
    const go = async (l) => { if (kind === "tv") await press(a, l, 0, l); else await tap(a, l, 0, l); await wait(900); say(kind, p, l, "LOW", await a.js(LOW)); await a.shot("ct_" + kind + l.replace(/\W+/g, "_")); await a.back(); await wait(500); };
    if (p === "/movies") for (const l of ["All filters", "change order"]) await go(l);
    if (p === S) for (const l of ["button::Season 1", "View Ratings"]) await go(l);
    if (p === M) for (const l of ["Add to list", "Collection"]) await go(l);
  });
  process.exit(0);
})();
