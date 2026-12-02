// Menú flotante del landing: el botón despliega/pliega la barra de íconos. Los íconos son
// enlaces reales, así que navegar lo hace el navegador; aquí solo manejamos abrir/cerrar.
document.addEventListener("DOMContentLoaded", function () {
  var menu = document.getElementById("expanded-menu");
  var button = document.getElementById("menu-button");
  var floating = document.getElementById("floating-menu");
  if (!menu || !button) return;

  function setOpen(open) {
    menu.classList.toggle("active", open);
    if (floating) floating.style.display = open ? "none" : "flex";
  }

  button.addEventListener("click", function (e) {
    e.stopPropagation();
    setOpen(!menu.classList.contains("active"));
  });
  button.addEventListener("keydown", function (e) {
    if (e.key === "Enter" || e.key === " ") { e.preventDefault(); setOpen(!menu.classList.contains("active")); }
  });

  // Click fuera del menú lo cierra; dentro del menú no (para no cerrarlo antes de pulsar un ícono).
  document.addEventListener("click", function () { setOpen(false); });
  menu.addEventListener("click", function (e) { e.stopPropagation(); });
});
