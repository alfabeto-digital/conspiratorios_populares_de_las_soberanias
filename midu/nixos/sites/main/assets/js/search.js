// Controlador del modal de búsqueda del landing (al estilo del de info). Usa <dialog> nativo
// (ESC cierra gratis), consume window.hextraSearch (search-data.js) y renderiza los resultados
// agrupados por página con breadcrumb, título y fragmento, con el término resaltado. Los
// resultados enlazan a las páginas de la base de conocimientos.
(function () {
  var INFO = location.origin.replace(/^(https?:\/\/)/, "$1info.");

  document.addEventListener("DOMContentLoaded", function () {
    var dialog = document.getElementById("search-dialog");
    var input = document.getElementById("search-input");
    var resultsEl = document.getElementById("search-results");
    var emptyEl = document.getElementById("search-empty");
    if (!dialog || !input || !resultsEl) return;

    function open() {
      if (typeof dialog.showModal === "function" && !dialog.open) dialog.showModal();
      document.documentElement.classList.add("search-open");
      setTimeout(function () { input.focus(); }, 0);
      if (window.hextraSearch) window.hextraSearch.preload();
    }
    function close() {
      if (dialog.open) dialog.close();
      document.documentElement.classList.remove("search-open");
    }

    // Disparadores (el ícono de búsqueda del menú) abren el modal.
    document.querySelectorAll("[data-search-open]").forEach(function (b) {
      b.addEventListener("click", function (e) { e.preventDefault(); e.stopPropagation(); open(); });
    });
    // Botón ESC y click fuera de la caja cierran.
    dialog.querySelectorAll("[data-search-close]").forEach(function (b) {
      b.addEventListener("click", close);
    });
    dialog.addEventListener("click", function (e) { if (e.target === dialog) close(); });
    dialog.addEventListener("close", function () { document.documentElement.classList.remove("search-open"); });

    function escapeHtml(s) {
      return (s || "").replace(/[&<>]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;" }[c]; });
    }
    function highlight(text, q) {
      var safe = escapeHtml(text);
      var words = (q || "").split(/\s+/).filter(Boolean)
        .map(function (w) { return w.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"); });
      if (!words.length) return safe;
      try {
        var re = new RegExp("(" + words.join("|") + ")", "gi");
        return safe.replace(re, "<mark>$1</mark>");
      } catch (e) { return safe; }
    }

    function render(groups, q) {
      resultsEl.innerHTML = "";
      if (!groups.length) { emptyEl.hidden = false; return; }
      emptyEl.hidden = true;

      groups.forEach(function (g) {
        var group = document.createElement("li");
        group.className = "search-group";

        var header = document.createElement("div");
        header.className = "search-group-header";
        if (g.breadcrumbs && g.breadcrumbs.length) {
          var crumb = document.createElement("span");
          crumb.className = "search-crumb";
          crumb.textContent = g.breadcrumbs.join(" > ");
          header.appendChild(crumb);
        }
        var pageTitle = document.createElement("span");
        pageTitle.className = "search-page-title";
        pageTitle.textContent = g.title;
        header.appendChild(pageTitle);
        group.appendChild(header);

        var ul = document.createElement("ul");
        ul.className = "search-matches";
        g.matches.forEach(function (m) {
          var li = document.createElement("li");
          var a = document.createElement("a");
          a.href = INFO + m.route;
          a.target = "_blank";
          a.rel = "noreferrer";
          a.className = "search-match";

          var title = document.createElement("div");
          title.className = "search-match-title";
          title.innerHTML = highlight(m.title, q);

          var excerpt = document.createElement("div");
          excerpt.className = "search-match-excerpt";
          excerpt.innerHTML = highlight(m.content, q);

          a.appendChild(title);
          a.appendChild(excerpt);
          li.appendChild(a);
          ul.appendChild(li);
        });
        group.appendChild(ul);
        resultsEl.appendChild(group);
      });
    }

    var timer;
    input.addEventListener("input", function () {
      clearTimeout(timer);
      var q = input.value.trim();
      if (!q) { resultsEl.innerHTML = ""; emptyEl.hidden = true; return; }
      timer = setTimeout(function () {
        if (!window.hextraSearch) { emptyEl.hidden = false; emptyEl.textContent = "no se pudo iniciar el buscador."; return; }
        window.hextraSearch.search(q).then(function (groups) {
          if (input.value.trim() !== q) return; // descartar respuestas viejas
          render(groups, q);
        }).catch(function () {
          emptyEl.hidden = false;
          emptyEl.textContent = "no se pudo cargar el índice de la base de conocimientos.";
        });
      }, 80);
    });
  });
})();
