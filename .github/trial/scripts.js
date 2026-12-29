const fs = require("fs");
const path = require("path");
const root = path.resolve(__dirname, "../..");
const read = (p) => fs.readFileSync(path.join(root, p), "utf8");
const CORE = "app/src/main/java/pk/cinejoy/tv/SpatialNavigationEngine.kt";
const TV = "app/src/firestick/java/pk/cinejoy/tv/PlatformWebEngine.kt";
const PHONE = "app/src/android/java/pk/cinejoy/tv/PlatformWebEngine.kt";
function template(file, fn) {
  const src = read(file);
  const at = src.indexOf(fn);
  if (at < 0) throw new Error(fn + " missing");
  const open = src.indexOf('"""', at);
  const close = src.indexOf('"""', open + 3);
  return src.slice(open + 3, close);
}
const TOKEN = "a".repeat(64);
const fill = (s) => s.split("$coreSlot").join("__cj_cs_test").split("$platformSlot").join("__cj_ps_test").split("${SpatialNavigationEngine.platformSyncSlot}").join("__cj_ps_test").split("__CJ_BRIDGE_TOKEN__").join(TOKEN);
const HOOK = "var navApi = { __set: function(el) { applyFocus(el); }, __cur: function() { return state.currentElement; }, __overlay: function() { return computeActiveOverlay(innerWidth, innerHeight); }, __map: function() { return scanElements(false).map(function(i) { return i.el; }); }, __state: function() { return state; },";
module.exports = {
  core: () => fill(template(CORE, "private fun buildCoreScriptTemplate()")),
  tvEarly: () => template(TV, "private fun buildEarlyTvScript()"),
  tv: () => fill(template(TV, "private fun buildScriptTemplate()")).replace("var navApi = {", HOOK),
  phoneEarly: () => { try { return template(PHONE, "private fun buildEarlyMobileScript()"); } catch (e) { return ""; } },
  phone: () => fill(template(PHONE, "private fun buildScriptTemplate()")),
  fill, read, template,
};
