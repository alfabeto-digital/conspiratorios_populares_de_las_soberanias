// Portada: juego de la vida de Conway corriendo de forma CONTINUA (sin actos) como fondo vivo.
// Caldo colorido con reglas B3/S23 toroidales + herencia de color al nacer; se inyectan "blobs"
// aleatorios para que nunca muera. Encima, mensajes que se elevan con glassmorphism (CSS).
// Solo corre si existe #life-canvas. Respeta prefers-reduced-motion (un fotograma estático).
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement; // #landing-animation
  var ctx = canvas.getContext("2d", { alpha: false });
  if (!ctx) return;

  // Paleta de acentos gruvbox (caos diverso) y fondo tipo "pantalla" oscura.
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];
  var BG = "#1d2021";

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8; // px CSS objetivo por celda

  var cols, rows, N, cellW, cellH;
  var cur, next, col, colNext;
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0;

  function idx(c, r) { return r * cols + c; }
  function randColor() { return 1 + ((Math.random() * PALETTE.length) | 0); }

  function resize() {
    var w = Math.max(1, host.clientWidth), h = Math.max(1, host.clientHeight);
    canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
    canvas.style.width = w + "px"; canvas.style.height = h + "px";
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    var nc = Math.max(8, Math.floor(w / CELL)), nr = Math.max(8, Math.floor(h / CELL));
    cellW = w / nc; cellH = h / nr;
    if (cur && nc === cols && nr === rows) { draw(); return; } // misma grilla: solo re-pintar
    cols = nc; rows = nr; N = cols * rows;
    cur = new Uint8Array(N); next = new Uint8Array(N);
    col = new Uint8Array(N); colNext = new Uint8Array(N);
    seed();
    draw();
  }

  function seed() {
    for (var i = 0; i < N; i++) {
      if (Math.random() < 0.32) { cur[i] = 1; col[i] = randColor(); } else { cur[i] = 0; col[i] = 0; }
    }
  }

  // Inyecta `blobs` manchas 3x3 aleatorias (con color propio) para sostener la actividad.
  function inject(blobs) {
    for (var b = 0; b < blobs; b++) {
      var bc = (Math.random() * cols) | 0, br = (Math.random() * rows) | 0, color = randColor();
      for (var dy = -1; dy <= 1; dy++) for (var dx = -1; dx <= 1; dx++) {
        if (Math.random() < 0.6) {
          var i = idx((bc + dx + cols) % cols, (br + dy + rows) % rows);
          cur[i] = 1; col[i] = color;
        }
      }
    }
  }

  // Un paso de Conway (B3/S23), vecindad toroidal; al nacer hereda el color de una vecina viva.
  function step() {
    for (var r = 0; r < rows; r++) {
      var rU = (r - 1 + rows) % rows, rD = (r + 1) % rows;
      for (var c = 0; c < cols; c++) {
        var cL = (c - 1 + cols) % cols, cR = (c + 1) % cols;
        var n = cur[idx(cL, rU)] + cur[idx(c, rU)] + cur[idx(cR, rU)]
              + cur[idx(cL, r)] + cur[idx(cR, r)]
              + cur[idx(cL, rD)] + cur[idx(c, rD)] + cur[idx(cR, rD)];
        var i = idx(c, r);
        if (cur[i]) {
          if (n === 2 || n === 3) { next[i] = 1; colNext[i] = col[i]; }
          else { next[i] = 0; colNext[i] = 0; }
        } else if (n === 3) {
          next[i] = 1;
          var k = 0;
          if (cur[idx(cL, rU)]) cand[k++] = col[idx(cL, rU)];
          if (cur[idx(c, rU)]) cand[k++] = col[idx(c, rU)];
          if (cur[idx(cR, rU)]) cand[k++] = col[idx(cR, rU)];
          if (cur[idx(cL, r)]) cand[k++] = col[idx(cL, r)];
          if (cur[idx(cR, r)]) cand[k++] = col[idx(cR, r)];
          if (cur[idx(cL, rD)]) cand[k++] = col[idx(cL, rD)];
          if (cur[idx(c, rD)]) cand[k++] = col[idx(c, rD)];
          if (cur[idx(cR, rD)]) cand[k++] = col[idx(cR, rD)];
          colNext[i] = k ? cand[(Math.random() * k) | 0] : randColor();
        } else { next[i] = 0; colNext[i] = 0; }
      }
    }
    var t = cur; cur = next; next = t;
    t = col; col = colNext; colNext = t;
  }

  function draw() {
    ctx.fillStyle = BG;
    ctx.fillRect(0, 0, host.clientWidth, host.clientHeight);
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH);
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        var i = idx(c, r);
        if (!cur[i]) continue;
        ctx.fillStyle = PALETTE[(col[i] - 1) % PALETTE.length];
        ctx.fillRect(c * cellW, r * cellH, cw, ch);
      }
    }
  }

  function frame(t) {
    requestAnimationFrame(frame);
    if (reduceMotion) return;
    if (t - lastStep >= 90) {
      step(); lastStep = t; stepCount++;
      if (stepCount % 10 === 0) {              // mantener viva la simulación
        var pop = 0; for (var i = 0; i < N; i++) pop += cur[i];
        if (pop < N * 0.02) inject(26);
        else if (pop < N * 0.16) inject(5);
      }
      draw();
    }
  }

  // ---- Mensajes que se elevan (glassmorphism; la animación de subida es CSS) ----
  var overlay = document.getElementById("life-messages");
  if (overlay) {
    var messages = ["alfabeto.digital"]; // editable: añadir más frases y se van ciclando
    var mi = 0;
    var m = document.createElement("div");
    m.className = "life-message";
    m.textContent = messages[0];
    overlay.appendChild(m);
    m.addEventListener("animationiteration", function () {
      mi = (mi + 1) % messages.length;
      m.textContent = messages[mi];
    });
  }

  resize();
  if (!reduceMotion) requestAnimationFrame(frame);
  if (window.ResizeObserver) new ResizeObserver(resize).observe(host);
})();
