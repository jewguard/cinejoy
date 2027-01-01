(function () {
  if (window.__gsGuard) { return; }
  window.__gsGuard = true;

  // Popups never open.
  try { window.open = function () { return null; }; } catch (e) {}

  // Remove empty, viewport-sized fixed layers that sit on top of the page (click-jacking overlays).
  // Anything with text, media, form controls or an iframe is left alone, so the site's layout and colors stay as they are.
  function isInvisibleOverlay(el) {
    if (!el || el.nodeType !== 1) { return false; }
    var tag = el.tagName;
    if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'LINK' || tag === 'NOSCRIPT') { return false; }
    var style = window.getComputedStyle(el);
    if (style.position !== 'fixed') { return false; }
    var rect = el.getBoundingClientRect();
    if (rect.width < window.innerWidth * 0.9 || rect.height < window.innerHeight * 0.9) { return false; }
    if (el.querySelector('iframe,video,input,textarea,select,button')) { return false; }
    if ((el.innerText || '').trim().length > 0) { return false; }
    return true;
  }

  function sweep() {
    if (!document.body) { return; }
    var kids = document.body.children;
    for (var i = kids.length - 1; i >= 0; i--) {
      if (isInvisibleOverlay(kids[i])) { kids[i].remove(); }
    }
  }

  var queued = false;
  function queueSweep() {
    if (queued) { return; }
    queued = true;
    setTimeout(function () { queued = false; sweep(); }, 400);
  }

  function start() {
    sweep();
    if (document.body) {
      new MutationObserver(queueSweep).observe(document.body, { childList: true });
    }
  }

  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', start);
  } else {
    start();
  }
  setInterval(sweep, 3000);
})();
