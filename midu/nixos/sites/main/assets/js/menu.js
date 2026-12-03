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
  var navBtn = document.getElementById("menu-button");
  var navFloat = document.getElementById("floating-menu");
  var cfgMenu = document.getElementById("expanded-settings");
  var cfgBtn = document.getElementById("settings-button");
  var cfgFloat = document.getElementById("floating-settings");

  var state = "closed"; // "closed" | "main" | "settings"
  function render() {
    if (navMenu) navMenu.classList.toggle("active", state === "main");
    if (cfgMenu) cfgMenu.classList.toggle("active", state === "settings");
    // El corazón se oculta solo con el menú principal abierto (su esquina pasa a 'próximamente').
    if (navFloat) navFloat.classList.toggle("floating-hidden", state === "main");
    // El engranaje se oculta SOLO con el menú principal (la lupa lo releva). Con ajustes abierto el
    // engranaje queda intacto y los controles emergen hacia arriba.
    if (cfgFloat) cfgFloat.classList.toggle("floating-hidden", state === "main");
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

  // ---- Preferencias de visualización (controles del menú de ajustes) ----
  var themeBtn = document.querySelector("[data-theme-toggle]");
  var a11yBtn = document.querySelector("[data-a11y-toggle]");

  function syncTheme() {
    var dark = root.classList.contains("dark");
    if (meta) meta.setAttribute("content", dark ? "#282828" : "#f9f5d7");
    if (themeBtn) {
      var ic = themeBtn.querySelector(".icon");
      var lb = themeBtn.querySelector(".settings-label");
      if (ic) ic.innerHTML = dark ? String.fromCharCode(0xf186) : String.fromCharCode(0xf522); // luna (oscuro) / sol (claro)
      if (lb) lb.textContent = dark ? "Oscuro" : "Claro";
      if (ic) centerGlyph(ic); // cambió el glifo (sol/luna): re-centrar la tinta en el slot
      themeBtn.setAttribute("aria-label", dark ? "cambiar a modo claro" : "cambiar a modo oscuro");
    }
  }
  function syncA11y() {
    if (a11yBtn) a11yBtn.setAttribute("aria-pressed", root.classList.contains("opendyslexic") ? "true" : "false");
  }

  if (themeBtn) themeBtn.addEventListener("click", function () {
    var dark = root.classList.toggle("dark");
    try { localStorage.setItem("theme", dark ? "dark" : "light"); } catch (e) {}
    syncTheme();
  });
  if (a11yBtn) a11yBtn.addEventListener("click", function () {
    var on = root.classList.toggle("opendyslexic");
    try { localStorage.setItem("a11yFont", on ? "1" : "0"); } catch (e) {}
    syncA11y();
  });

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
  function centerAllGlyphs() {
    // Disparadores + menú principal + píldoras de ajustes. Las píldoras tienen slot fijo, así que el
    // translateX ink-centra el glifo DENTRO del slot (la etiqueta va después de la caja del slot y no
    // se mueve), igual que el engranaje -> los íconos quedan alineados en la misma vertical.
    var icons = document.querySelectorAll("#floating-menu .icon, #floating-settings .icon, #expanded-menu .icon, .settings-item .icon");
    for (var i = 0; i < icons.length; i++) centerGlyph(icons[i]);
  }
  // Medir tras cargar las fuentes (si no, measureText usa la fuente de respaldo y da mal el cálculo).
  if (document.fonts && document.fonts.ready) {
    document.fonts.ready.then(centerAllGlyphs);
  } else {
    setTimeout(centerAllGlyphs, 300);
  }

  syncTheme();
  syncA11y();
  render();
});
