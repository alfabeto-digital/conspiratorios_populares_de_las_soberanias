// Menús flotantes del landing. Derecha (corazón): navegación por íconos (enlaces reales; navegar
// lo hace el navegador). Izquierda (ajustes): modo claro/oscuro y lectura accesible (OpenDyslexic).
// Aquí solo abrir/cerrar y las preferencias de visualización (persistidas en localStorage). El
// estado inicial (.dark / .opendyslexic) lo aplica un script en <head> para evitar parpadeo.
document.addEventListener("DOMContentLoaded", function () {
  var root = document.documentElement;
  var meta = document.querySelector('meta[name="theme-color"]');

  // Cada menú es un trío { menu, button, floating }.
  var nav = {
    menu: document.getElementById("expanded-menu"),
    button: document.getElementById("menu-button"),
    floating: document.getElementById("floating-menu")
  };
  var cfg = {
    menu: document.getElementById("expanded-settings"),
    button: document.getElementById("settings-button"),
    floating: document.getElementById("floating-settings")
  };

  function close(pair) {
    if (!pair.menu) return;
    pair.menu.classList.remove("active");
    if (pair.floating) pair.floating.style.display = "flex";
  }
  function setOpen(pair, other, open) {
    if (!pair.menu) return;
    if (open) close(other); // abrir uno cierra el otro (en móvil comparten la franja inferior)
    pair.menu.classList.toggle("active", open);
    if (pair.floating) pair.floating.style.display = open ? "none" : "flex";
  }
  function wire(pair, other) {
    if (!pair.button || !pair.menu) return;
    pair.button.addEventListener("click", function (e) {
      e.stopPropagation();
      setOpen(pair, other, !pair.menu.classList.contains("active"));
    });
    pair.button.addEventListener("keydown", function (e) {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        setOpen(pair, other, !pair.menu.classList.contains("active"));
      }
    });
    // Click dentro del menú no lo cierra (para alcanzar un ícono o alternar una preferencia).
    pair.menu.addEventListener("click", function (e) { e.stopPropagation(); });
  }
  wire(nav, cfg);
  wire(cfg, nav);

  // Click fuera cierra ambos.
  document.addEventListener("click", function () { close(nav); close(cfg); });

  // ---- Preferencias de visualización (botones del menú de ajustes) ----
  var themeBtn = document.querySelector("[data-theme-toggle]");
  var a11yBtn = document.querySelector("[data-a11y-toggle]");

  function syncTheme() {
    var dark = root.classList.contains("dark");
    if (meta) meta.setAttribute("content", dark ? "#282828" : "#f9f5d7");
    if (themeBtn) {
      var ic = themeBtn.querySelector(".icon");
      if (ic) ic.innerHTML = dark ? "" : ""; // luna (oscuro) / sol (claro)
      themeBtn.setAttribute("aria-label", dark ? "cambiar a modo claro" : "cambiar a modo oscuro");
      themeBtn.setAttribute("aria-pressed", dark ? "true" : "false");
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
});
