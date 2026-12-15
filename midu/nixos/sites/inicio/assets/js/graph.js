// Portal de servicios como grafo radial: cada capa de la memoria es un nodo central; sus servicios
// cuelgan de ella; y todas las capas están interconectadas entre sí (la red de activación neuronal).
// El dominio se deriva del host (inicio.<dominio> -> <dominio>), así los enlaces no se hardcodean.
(function () {
  var root = document.getElementById("graph");
  if (!root) return;
  var domain = location.hostname.replace(/^inicio\./, "") || "alfabeto.digital";
  function u(sub) { return "https://" + (sub ? sub + "." : "") + domain + "/"; }

  // Capas de la memoria -> servicios desplegados (ver base_de_conocimientos/midu/servicios.md).
  var LAYERS = [
    { name: "Comunicaciones", services: [
      { name: "Correo", href: u("mail") },
      { name: "Matrix", href: u("matrix") },
      { name: "ntfy", href: u("ntfy") } ] },
    { name: "Enrutamiento", services: [
      { name: "Authelia", href: u("auth") },
      { name: "AdGuard", href: u("adguard") } ] },
    { name: "Observabilidad", services: [
      { name: "Grafana", href: u("grafana") },
      { name: "Prometheus", href: u("prometheus") },
      { name: "Alertmanager", href: u("alerts") },
      { name: "Cockpit", href: u("cockpit") } ] },
    { name: "Colaboración", services: [
      { name: "Nextcloud", href: u("cloud") } ] },
    { name: "Descubribilidad", services: [
      { name: "Sitio principal", href: u("") },
      { name: "Base de conocimientos", href: u("info") } ] },
    { name: "Reproducibilidad", services: [
      { name: "Forgejo", href: u("git") } ] },
    { name: "Navegación", services: [
      { name: "Vaultwarden", href: u("warden") },
      { name: "Syncthing", href: u("sync") },
      { name: "Syncthing local", href: "https://localhost:8384/", local: true } ] } ];

  var NS = "http://www.w3.org/2000/svg";

  function service(svc) {
    var el = document.createElement("a");
    el.className = "node node-service" + (svc.local ? " node-local" : "");
    el.href = svc.href;
    el.textContent = svc.name;
    if (svc.local) el.title = "Syncthing en este dispositivo";
    return el;
  }
  function place(el, x, y) { el.style.left = x + "px"; el.style.top = y + "px"; el._cx = x; el._cy = y; root.appendChild(el); }
  function edge(svg, a, b) {
    var l = document.createElementNS(NS, "line");
    l.setAttribute("x1", a._cx); l.setAttribute("y1", a._cy);
    l.setAttribute("x2", b._cx); l.setAttribute("y2", b._cy);
    l.setAttribute("class", "edge");
    svg.appendChild(l);
  }

  function renderRadial() {
    root.innerHTML = "";
    root.className = "graph graph-radial";
    var W = root.clientWidth, H = root.clientHeight, cx = W / 2, cy = H / 2;
    var R = Math.min(cx, cy);
    var Rc = R * 0.42;   // anillo de capas
    var Rs = R * 0.30;   // servicios hacia afuera de su capa

    var svg = document.createElementNS(NS, "svg");
    svg.setAttribute("class", "edges");
    svg.setAttribute("viewBox", "0 0 " + W + " " + H);
    root.appendChild(svg);

    var N = LAYERS.length, cats = [], i, j;
    for (i = 0; i < N; i++) {
      var ang = -Math.PI / 2 + i * 2 * Math.PI / N;
      var el = document.createElement("div");
      el.className = "node node-category";
      el.textContent = LAYERS[i].name;
      place(el, cx + Rc * Math.cos(ang), cy + Rc * Math.sin(ang));
      cats.push({ el: el, ang: ang, svcEls: [] });
    }
    for (i = 0; i < N; i++) {
      var c = cats[i], svcs = LAYERS[i].services, m = svcs.length;
      var spread = Math.min(Math.PI * 0.7, 0.5 + m * 0.20);
      for (j = 0; j < m; j++) {
        var frac = m === 1 ? 0 : (j / (m - 1) - 0.5);
        var sa = c.ang + frac * spread;
        var sel = service(svcs[j]);
        place(sel, c.el._cx + Rs * Math.cos(sa), c.el._cy + Rs * Math.sin(sa));
        c.svcEls.push(sel);
      }
    }
    // todas las capas interconectadas
    for (i = 0; i < N; i++) for (j = i + 1; j < N; j++) edge(svg, cats[i].el, cats[j].el);
    // cada servicio a su capa
    for (i = 0; i < N; i++) for (j = 0; j < cats[i].svcEls.length; j++) edge(svg, cats[i].el, cats[i].svcEls[j]);
  }

  function renderStacked() {
    root.innerHTML = "";
    root.className = "graph graph-stacked";
    for (var i = 0; i < LAYERS.length; i++) {
      var sec = document.createElement("section");
      sec.className = "stack-section";
      var h = document.createElement("h2");
      h.className = "stack-title"; h.textContent = LAYERS[i].name;
      sec.appendChild(h);
      var row = document.createElement("div"); row.className = "stack-row";
      for (var j = 0; j < LAYERS[i].services.length; j++) row.appendChild(service(LAYERS[i].services[j]));
      sec.appendChild(row);
      root.appendChild(sec);
    }
  }

  function render() {
    if (window.matchMedia("(min-width: 900px)").matches && root.clientHeight > 520) renderRadial();
    else renderStacked();
  }

  render();
  var tmo;
  window.addEventListener("resize", function () { clearTimeout(tmo); tmo = setTimeout(render, 200); });
})();
