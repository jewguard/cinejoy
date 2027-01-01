import Foundation

/// Minimal guard injected before each document. It only blocks window.open and removes empty,
/// viewport-sized fixed layers (click-jacking overlays). It never changes the site's layout or colors.
enum WebGuard {
    static let script = #"""
    (function () {
      if (window.__gsGuard) { return; }
      window.__gsGuard = true;
      try { window.open = function () { return null; }; } catch (e) {}

      function isInvisibleOverlay(el) {
        if (!el || el.nodeType !== 1) { return false; }
        var tag = el.tagName;
        if (tag === 'SCRIPT' || tag === 'STYLE' || tag === 'LINK' || tag === 'NOSCRIPT') { return false; }
        if (window.getComputedStyle(el).position !== 'fixed') { return false; }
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
        if (document.body) { new MutationObserver(queueSweep).observe(document.body, { childList: true }); }
      }

      if (document.readyState === 'loading') { document.addEventListener('DOMContentLoaded', start); } else { start(); }
      setInterval(sweep, 3000);
    })();
    """#
}
