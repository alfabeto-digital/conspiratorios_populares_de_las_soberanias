// Menús flotantes del landing. Estados: "closed" | "main" (menú principal) | "settings" (ajustes).
// - main abierto: ocupa todo el ancho; su 1º ícono (lupa) cae donde está el engranaje y el 5º
//   (próximamente) donde está el corazón, así que ocultamos (desvanecemos) AMBOS disparadores y sus
//   íconos de borde los relevan en el sitio -> se lee como que cambiaron de ícono.
// - settings abierto: solo el engranaje se desvanece (lo releva el control de tema); el corazón queda.
// Cerrar: clic fuera. Las preferencias (tema / lectura accesible) se persisten en localStorage; el
// estado inicial lo aplica un script en <head> para evitar parpadeo.
document.addEventListener("DOMContentLoaded", function () {
  var root = document.documentElement;
  var meta = document.querySelector('meta[name="theme-color"]');

  var navMenu = document.getElementById("expanded-menu");
  var navBar = document.getElementById("floating-nav");   // barra de navegación de la animación (portada)
  var navBtn = document.getElementById("menu-button");
  var navFloat = document.getElementById("floating-menu");
  var cfgMenu = document.getElementById("expanded-settings");
  var cfgBtn = document.getElementById("settings-button");
  var cfgFloat = document.getElementById("floating-settings");

  var state = "closed"; // "closed" | "main" | "settings"
  function render() {
    if (navMenu) navMenu.classList.toggle("active", state === "main");
    if (cfgMenu) cfgMenu.classList.toggle("active", state === "settings");
    // El corazón siempre visible (disparador). El engranaje se desvanece con el menú principal (su esquina
    // la toma 'próximamente'). La barra de navegación (portada) se oculta al abrir el menú principal: su
    // lugar lo toman los enlaces de contenido -> "cambian todos los íconos".
    if (navFloat) navFloat.classList.remove("floating-hidden");
    if (cfgFloat) cfgFloat.classList.toggle("floating-hidden", state === "main");
    if (navBar) navBar.classList.toggle("hidden", state !== "closed");
    // Peach del disparador SOLO mientras su menú está abierto; al cerrar vuelve al color por defecto.
    if (navBtn) navBtn.classList.toggle("open", state === "main");
    if (cfgBtn) cfgBtn.classList.toggle("open", state === "settings");
  }
  function set(next) { state = next; render(); }

  function toggleBtn(btn, target) {
    if (!btn) return;
    btn.addEventListener("click", function (e) { e.stopPropagation(); set(state === target ? "closed" : target); });
    btn.addEventListener("keydown", function (e) {
      if (e.key === "Enter" || e.key === " ") { e.preventDefault(); set(state === target ? "closed" : target); }
    });
  }
  toggleBtn(navBtn, "main");
  toggleBtn(cfgBtn, "settings");

  // Clic dentro de un menú no lo cierra (para alcanzar un ícono o alternar una preferencia); fuera, sí.
  if (navMenu) navMenu.addEventListener("click", function (e) { e.stopPropagation(); });
  if (cfgMenu) cfgMenu.addEventListener("click", function (e) { e.stopPropagation(); });
  document.addEventListener("click", function () { set("closed"); });
  // Móvil: tocar cualquier otra parte de la pantalla cierra los menús. (El clic "fuera" no basta: en la
  // animación, life.js cancela el click sintético del tap, así que lo manejamos con touchstart.)
  document.addEventListener("touchstart", function (e) {
    if (state === "closed") return;
    if (e.target.closest && e.target.closest("#expanded-menu, #expanded-settings, #floating-menu, #floating-settings")) return;
    set("closed");
  }, { passive: true });

  // ---- Preferencias de visualización (controles del menú de ajustes) ----
  var themeBtn = document.querySelector("[data-theme-toggle]");
  var a11yBtn = document.querySelector("[data-a11y-toggle]");
  var mql = window.matchMedia ? window.matchMedia("(prefers-color-scheme: dark)") : null;

  // Tema con 3 estados: "light" | "dark" | "system". El botón cicla claro -> oscuro -> sistema.
  // "system" sigue la preferencia del SO (y reacciona a sus cambios). Glifos: sol / luna / contraste.
  var THEME = {
    light:  { glyph: 0xf522, label: "Claro" },
    dark:   { glyph: 0xf186, label: "Oscuro" },
    system: { glyph: 0xf042, label: "Sistema" }
  };
  var themeState;
  try { themeState = localStorage.getItem("theme"); } catch (e) {}
  if (themeState !== "light" && themeState !== "dark" && themeState !== "system") themeState = "system";

  function applyTheme() {
    var dark = themeState === "dark" || (themeState === "system" && mql && mql.matches);
    root.classList.toggle("dark", dark);
    if (meta) meta.setAttribute("content", dark ? "#282828" : "#f9f5d7");
    if (themeBtn) {
      var ic = themeBtn.querySelector(".icon");
      var lb = themeBtn.querySelector(".settings-label");
      var t = THEME[themeState];
      if (ic) { ic.innerHTML = String.fromCharCode(t.glyph); centerGlyph(ic); } // re-centrar el nuevo glifo
      if (lb) lb.textContent = t.label;
      themeBtn.setAttribute("aria-label", "cambiar tema (actual: " + t.label + ")");
    }
  }
  function syncA11y() {
    if (a11yBtn) a11yBtn.setAttribute("aria-pressed", root.classList.contains("opendyslexic") ? "true" : "false");
  }

  if (themeBtn) themeBtn.addEventListener("click", function () {
    themeState = themeState === "light" ? "dark" : themeState === "dark" ? "system" : "light";
    try { localStorage.setItem("theme", themeState); } catch (e) {}
    applyTheme();
  });
  if (a11yBtn) a11yBtn.addEventListener("click", function () {
    var on = root.classList.toggle("opendyslexic");
    try { localStorage.setItem("a11yFont", on ? "1" : "0"); } catch (e) {}
    syncA11y();
  });
  // En modo "sistema", reaccionar a los cambios de tema del SO.
  if (mql) {
    var onMql = function () { if (themeState === "system") applyTheme(); };
    if (mql.addEventListener) mql.addEventListener("change", onMql);
    else if (mql.addListener) mql.addListener(onMql);
  }

  // ---- Centrado automático del glifo dentro de su botón ----
  // Los glifos de Nerd Font tienen bearings asimétricos: su "tinta" no queda centrada en su caja de
  // avance, así que justify-content:center centra la caja pero no el dibujo. Medimos la caja real del
  // glifo (Canvas measureText -> actualBoundingBoxLeft/Right) y compensamos con translateX. Vale para
  // cualquier glifo y cualquier tamaño (lee el font computado del propio elemento).
  var _glyphCtx = null;
  function centerGlyph(el) {
    if (!el) return;
    var g = (el.textContent || "").trim();
    if (!g) return;
    try {
      var cs = getComputedStyle(el);
      _glyphCtx = _glyphCtx || document.createElement("canvas").getContext("2d");
      _glyphCtx.font = cs.fontWeight + " " + cs.fontSize + " " + cs.fontFamily;
      var m = _glyphCtx.measureText(g);
      var l = m.actualBoundingBoxLeft, r = m.actualBoundingBoxRight;
      if (l == null || r == null) return;                 // navegador sin soporte: no tocar
      if (l === 0 && r === 0 && m.width === 0) return;     // glifo ausente
      var offset = m.width / 2 - (r - l) / 2;              // centrar la tinta en la caja de avance
      el.style.transform = "translateX(" + offset.toFixed(2) + "px)";
    } catch (e) {}
  }
  window.__centerGlyph = centerGlyph;   // life.js lo usa al rotar el glifo del botón central
  function centerAllGlyphs() {
    // Disparadores + menú principal + píldoras de ajustes. Las píldoras tienen slot fijo, así que el
    // translateX ink-centra el glifo DENTRO del slot (la etiqueta va después de la caja del slot y no
    // se mueve), igual que el engranaje -> los íconos quedan alineados en la misma vertical.
    var icons = document.querySelectorAll("#floating-menu .icon, #floating-settings .icon, #floating-nav .icon, #expanded-menu .icon, .settings-item .icon");
    for (var i = 0; i < icons.length; i++) centerGlyph(icons[i]);
  }
  // Tras centrar, el translateX deja en iOS un "fantasma" del glifo en su posición previa, solo en los
  // elementos SIEMPRE visibles (los íconos internos de los menús se repintan al abrirse). Lo limpiamos
  // DESTRUYENDO y recreando su capa (display:none -> reflow -> display), lo mismo que logra la primera
  // interacción. Se aplica a los disparadores y a la barra de navegación (portada); esta última, además,
  // re-centra el glifo del botón central en cada cambio de capítulo (life.js), así que la exponemos para
  // que lo repinte tras cada rotación.
  function repaint(el) {
    if (!el) return;
    var prev = el.style.display; el.style.display = "none"; void el.offsetHeight; el.style.display = prev;
  }
  function forceRepaint() {
    ["floating-menu", "floating-settings", "floating-nav"].forEach(function (id) {
      repaint(document.getElementById(id));
    });
  }
  window.__repaintGlyph = repaint;   // life.js lo usa tras rotar el glifo del botón central
  // Medir tras cargar las fuentes (si no, measureText usa la fuente de respaldo y da mal el cálculo).
  function runCenter() {
    requestAnimationFrame(function () {
      requestAnimationFrame(function () { centerAllGlyphs(); forceRepaint(); });
    });
  }
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(runCenter);
  else setTimeout(runCenter, 300);

  applyTheme();
  syncA11y();
  render();
});
