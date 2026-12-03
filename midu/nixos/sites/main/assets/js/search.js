// Buscador integrado del landing: consulta en vivo el índice de la base de conocimientos
// (info.<dominio>/search-data.json, con CORS), construye un índice FlexSearch en el cliente y
// enlaza los resultados a las páginas de info. Como el índice se re-publica en cada build del
// KB, el buscador se mantiene al día solo.
(function () {
  var input = document.getElementById("q");
  var results = document.getElementById("resultados");
  var estado = document.getElementById("buscador-estado");
  if (!input || !results || typeof FlexSearch === "undefined") {
    if (estado) estado.textContent = "no se pudo iniciar el buscador.";
    return;
  }

  // URL del KB a partir del propio origen: https://<dominio> -> https://info.<dominio>
  var INFO = location.origin.replace(/^(https?:\/\/)/, "$1info.");

  // Plegado acento-insensible (como la búsqueda de Hextra).
  function fold(s) {
    return (s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
  }
  function tokenize(str) {
    return fold(str).split(/[^a-z0-9]+/).filter(Boolean);
  }

  var index = new FlexSearch.Document({
    tokenize: "forward",
    encode: tokenize,
    document: { id: "id", index: ["title", "content"] }
  });

  var titles = {};
  var ready = false;

  // El campo "data" del índice puede ser texto, lista u objeto de fragmentos; lo aplanamos a texto.
  function textOf(d) {
    if (typeof d === "string") return d;
    if (Array.isArray(d)) return d.map(textOf).join(" ");
    if (d && typeof d === "object") return Object.keys(d).map(function (k) { return textOf(d[k]); }).join(" ");
    return "";
  }

  estado.textContent = "cargando índice…";
  fetch(INFO + "/search-data.json")
    .then(function (r) {
      if (!r.ok) throw new Error("HTTP " + r.status);
      return r.json();
    })
    .then(function (data) {
      Object.keys(data).forEach(function (url) {
        var entry = data[url] || {};
        titles[url] = entry.title || url;
        index.add({ id: url, title: entry.title || "", content: textOf(entry.data) });
      });
      ready = true;
      estado.textContent = "";
      if (input.value) run(input.value);
    })
    .catch(function () {
      estado.textContent = "no se pudo cargar el índice de la base de conocimientos.";
    });

  function run(q) {
    results.innerHTML = "";
    q = (q || "").trim();
    if (!q) { estado.textContent = ""; return; }
    if (!ready) return;

    var hits = index.search(q, { limit: 20, enrich: true });
    var seen = {}, urls = [];
    hits.forEach(function (field) {
      (field.result || []).forEach(function (item) {
        var id = (item && item.id !== undefined) ? item.id : item;
        if (!seen[id]) { seen[id] = true; urls.push(id); }
      });
    });

    if (!urls.length) { estado.textContent = "sin resultados."; return; }
    estado.textContent = "";
    urls.forEach(function (url) {
      var li = document.createElement("li");
      var a = document.createElement("a");
      a.href = INFO + url;
      a.target = "_blank";
      a.rel = "noreferrer";
      a.textContent = titles[url] || url;
      li.appendChild(a);
      results.appendChild(li);
    });
  }

  input.addEventListener("input", function () { run(input.value); });
})();
