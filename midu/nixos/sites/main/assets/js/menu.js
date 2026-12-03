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
      if (ic) ic.innerHTML = dark ? "" : ""; // luna (oscuro) / sol (claro)
      if (lb) lb.textContent = dark ? "Oscuro" : "Claro";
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

  syncTheme();
  syncA11y();
  render();
});
