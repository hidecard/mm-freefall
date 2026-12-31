// Mm Freefall docs — language toggle only. No build step, no tracking.
// Dark mode follows the system via CSS (prefers-color-scheme).
(function () {
  "use strict";
  var KEY = "mm-freefall-docs-lang";
  function pick() {
    var q = new URLSearchParams(location.search).get("lang");
    if (q === "en" || q === "mm") return q;
    try {
      var saved = localStorage.getItem(KEY);
      if (saved === "en" || saved === "mm") return saved;
    } catch (e) { /* storage unavailable: fall through */ }
    return (navigator.language || "").toLowerCase().indexOf("my") === 0 ? "mm" : "en";
  }
  function apply(lang) {
    document.documentElement.lang = lang === "mm" ? "my" : "en";
    document.querySelectorAll("[data-lang]").forEach(function (el) {
      el.hidden = el.getAttribute("data-lang") !== lang;
    });
    document.querySelectorAll(".lang button").forEach(function (b) {
      b.setAttribute("aria-pressed", String(b.dataset.setLang === lang));
    });
    try { localStorage.setItem(KEY, lang); } catch (e) { /* ignore */ }
  }
  document.querySelectorAll(".lang button").forEach(function (b) {
    b.addEventListener("click", function () { apply(b.dataset.setLang); });
  });
  // Nav anchors (#modes, #features, ...) point at the visible language's section.
  function goTo(hash) {
    var name = (hash || "").replace("#", "");
    if (!name || name === "top") return;
    var el = document.querySelector('[data-sec="' + name + '"]:not([hidden])') ||
             Array.prototype.find.call(
               document.querySelectorAll('[data-sec="' + name + '"]'),
               function (s) { return s.offsetParent !== null; });
    if (el) el.scrollIntoView();
  }
  document.querySelectorAll('a[href^="#"]').forEach(function (a) {
    a.addEventListener("click", function (e) {
      if (a.getAttribute("href") === "#top") return;
      e.preventDefault();
      history.replaceState(null, "", a.getAttribute("href"));
      goTo(a.getAttribute("href"));
    });
  });
  apply(pick());
  goTo(location.hash);
})();
