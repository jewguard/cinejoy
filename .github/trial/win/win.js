const { chromium } = require("playwright-core");
const { spawn, execFileSync } = require("child_process");
const fs = require("fs");
const path = require("path");
const say = (...a) => console.log("RESULT", ...a);
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
const ps = (script) => { try { return execFileSync("powershell", ["-NoProfile", "-Command", script], { encoding: "utf8", timeout: 30000 }).trim(); } catch (e) { return "PS ERR " + String(e.message).slice(0, 200); } };
const HEAD = `Add-Type @"
using System; using System.Text; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class W {
  public delegate bool P(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(P p, IntPtr l);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetWindowText(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] public static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr h, int x, int y, int w, int he, bool b);
  [DllImport("user32.dll")] public static extern void keybd_event(byte v, byte s, uint f, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
  [DllImport("user32.dll")] public static extern void mouse_event(uint f, uint x, uint y, uint d, UIntPtr e);
  [DllImport("user32.dll")] public static extern bool ClientToScreen(IntPtr h, ref P2 p);
  public static void Move(IntPtr h, int x, int y) { var p = new P2(); p.X = x; p.Y = y; ClientToScreen(h, ref p); SetCursorPos(p.X - 9, p.Y - 9); System.Threading.Thread.Sleep(60); SetCursorPos(p.X, p.Y); }
  public struct P2 { public int X, Y; }
  public static string Click(IntPtr h, int x, int y) { SetForegroundWindow(h); System.Threading.Thread.Sleep(200); var p = new P2(); p.X = x; p.Y = y; ClientToScreen(h, ref p); SetCursorPos(p.X - 6, p.Y - 6); System.Threading.Thread.Sleep(120); SetCursorPos(p.X, p.Y); System.Threading.Thread.Sleep(350); mouse_event(2, 0, 0, 0, UIntPtr.Zero); System.Threading.Thread.Sleep(60); mouse_event(4, 0, 0, 0, UIntPtr.Zero); return p.X + "," + p.Y; }
  public struct R { public int L, T, Ri, B; }
  public static string List() { var o = new List<string>(); EnumWindows((h, l) => { if (IsWindowVisible(h)) { var t = new StringBuilder(200); GetWindowText(h, t, 200); var c = new StringBuilder(200); GetClassName(h, c, 200); uint p; GetWindowThreadProcessId(h, out p); R r; GetWindowRect(h, out r); if (t.Length > 0 || c.ToString() == "#32770") o.Add(h + "|" + c + "|" + t + "|" + p + "|" + r.L + "," + r.T + "," + (r.Ri - r.L) + "x" + (r.B - r.T)); } return true; }, IntPtr.Zero); return string.Join("\\n", o); }
}
"@
`;
const windows = () => ps(HEAD + "[W]::List()");
const KEYS = { alt: 0x12, left: 0x25, right: 0x27, esc: 0x1b, f11: 0x7a, f5: 0x74, back: 0x08, ctrl: 0x11, r: 0x52, plus: 0xbb, minus: 0xbd, zero: 0x30, p: 0x50, f: 0x46, s: 0x53, enter: 0x0d, bback: 0xa6, bfwd: 0xa7, w: 0x57, tab: 0x09 };
let hwnd = "0";
const keys = (...list) => ps(HEAD + `[void][W]::SetForegroundWindow([IntPtr]${hwnd}); Start-Sleep -Milliseconds 250;` + list.map((k) => `[W]::keybd_event(${KEYS[k]},0,0,[UIntPtr]::Zero);`).join("") + "Start-Sleep -Milliseconds 60;" + list.slice().reverse().map((k) => `[W]::keybd_event(${KEYS[k]},0,2,[UIntPtr]::Zero);`).join("") + "[W]::GetForegroundWindow()");
async function hit(page, sel, text) {
  let l = page.locator(sel); if (text) l = page.locator(sel, { hasText: text });
  const e = l.first(); await e.evaluate((x) => x.scrollIntoView({ block: "center" })); await wait(700); const b = await e.boundingBox(); if (!b) { say("no box", sel, text || ""); return false; }
  say("real click", sel, text || "", ps(HEAD + `[W]::Click([IntPtr]${hwnd},${Math.round(b.x + b.width / 2)},${Math.round(b.y + b.height / 2)})`)); return true;
}
function shot(name) {
  const f = path.join(process.env.RUNNER_TEMP, name + ".jpg");
  ps(`Add-Type -AssemblyName System.Windows.Forms,System.Drawing; $b=[System.Windows.Forms.Screen]::PrimaryScreen.Bounds; $i=New-Object System.Drawing.Bitmap $b.Width,$b.Height; $g=[System.Drawing.Graphics]::FromImage($i); $g.CopyFromScreen(0,0,0,0,$i.Size); $s=New-Object System.Drawing.Bitmap $i,([int]($b.Width*0.6)),([int]($b.Height*0.6)); $e=[System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders()|?{$_.MimeType -eq 'image/jpeg'}; $q=New-Object System.Drawing.Imaging.EncoderParameters 1; $q.Param[0]=New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality),([long]45); $s.Save('${f}',$e,$q)`);
  try { console.log("PIC", name, fs.readFileSync(f).toString("base64")); } catch (e) { say("no picture", name); }
}
(async () => {
  const exe = path.join(__dirname, "cinejoy-windows.exe");
  const app = spawn(exe, [], { stdio: "ignore", env: process.env });
  app.on("exit", (c) => say("APP EXITED", c));
  let browser = null;
  for (let i = 0; i < 60 && !browser; i++) { await wait(1000); browser = await chromium.connectOverCDP("http://127.0.0.1:9222").catch(() => null); }
  if (!browser) { say("no debugging port", windows()); shot("nodebug"); process.exit(0); }
  let page = null;
  for (let i = 0; i < 60 && !page; i++) { page = browser.contexts().flatMap((c) => c.pages()).find((p) => /cinejoy/.test(p.url())); if (!page) await wait(1000); }
  if (!page) { say("no page", JSON.stringify(browser.contexts().map((c) => c.pages().map((p) => p.url()))), windows()); shot("nopage"); process.exit(0); }
  await wait(9000);
  const list = windows(); say("windows", JSON.stringify(list));
  const mine = list.split("\n").find((l) => /\|CineJoy/i.test(l)); hwnd = mine ? mine.split("|")[0] : "0";
  const go = async (p) => { await page.goto("https://cinejoy.pk" + p, { waitUntil: "load", timeout: 40000 }).catch((e) => say("goto", p, String(e).slice(0, 100))); await wait(5000); };
  const where = async () => page.evaluate("location.href").catch((e) => "ERR " + String(e).slice(0, 80));
  page.on("filechooser", () => say("page file chooser event"));
  say("start", await where(), await page.evaluate("navigator.userAgent + ' ' + innerWidth + 'x' + innerHeight + ' dpr ' + devicePixelRatio"));
  shot("w_start");
  const step = async (name, fn) => { try { await fn(); } catch (e) { say(name, "FAILED", String(e.stack).slice(0, 300)); } };
  const mineNow = () => JSON.stringify(windows().split("\n").filter((l) => /CineJoy|icture|Open|#32770/i.test(l)));
  await step("youtube", async () => { ps(HEAD + `[W]::Click([IntPtr]${hwnd},560,20)`); await wait(800); await go("/series/259909-dexter-resurrection-2025"); await hit(page, "a.recap-card"); await wait(7000); shot("w_recap"); const before = windows(); const l = await page.evaluate("JSON.stringify([].filter.call(document.querySelectorAll('a[target=_blank]'),function(a){return /YouTube/.test(a.innerText)&&!a.getAttribute('aria-haspopup')&&a.getBoundingClientRect().width>8}).map(function(a){return a.innerText.trim()+' '+a.href}))"); say("youtube links", l); await page.evaluate("(function(){var a=[].filter.call(document.querySelectorAll('a[target=_blank]'),function(a){return /YouTube/.test(a.innerText)&&!a.getAttribute('aria-haspopup')&&a.getBoundingClientRect().width>8})[0];a.id='yt'})()"); await hit(page, "#yt"); await wait(7000); const after = windows(); say("windows before", JSON.stringify(before.split("\n").map((x) => x.split("|").slice(1, 3).join("|")))); say("windows after", JSON.stringify(after.split("\n").map((x) => x.split("|").slice(1, 3).join("|")))); shot("w_youtube"); say("app page", await where()); });
  app.kill(); process.exit(0);
})();
