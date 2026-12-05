// Animación de la portada: juego de la vida de Conway, artístico (no una simulación fiel).
// Arco dirigido: caos diverso -> (muere lo que no es el nombre) -> "alfabeto.digital" en peach ->
// Conway natural (la vida rediversifica en colores) -> al decaer, resiembra (ciclo eterno).
// Solo corre si existe #life-canvas. Respeta prefers-reduced-motion (muestra el nombre estático).
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement; // #landing-animation
  var ctx = canvas.getContext("2d", { alpha: false });
  if (!ctx) return;

  // Paleta de acentos gruvbox para el caos y la vida; el nombre es peach; fondo tipo "pantalla".
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];
  var PEACH = "#d65d0e";
  var BG = "#1d2021";
  var NAME = "alfabeto.digital";

  // Fuente de mapa de bits 5x7 (solo las minúsculas que usa el nombre). 1 = píxel encendido.
  var GW = 5, GH = 7;
  var FONT = {
    "a": [0x00, 0x00, 0x0E, 0x01, 0x0F, 0x11, 0x0F],
    "b": [0x10, 0x10, 0x1E, 0x11, 0x11, 0x11, 0x1E],
    "d": [0x01, 0x01, 0x0F, 0x11, 0x11, 0x11, 0x0F],
    "e": [0x00, 0x00, 0x0E, 0x11, 0x1F, 0x10, 0x0E],
    "f": [0x06, 0x08, 0x08, 0x1C, 0x08, 0x08, 0x08],
    "g": [0x00, 0x00, 0x0F, 0x11, 0x0F, 0x01, 0x0E],
    "i": [0x04, 0x00, 0x0C, 0x04, 0x04, 0x04, 0x0E],
    "l": [0x0C, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E],
    "o": [0x00, 0x00, 0x0E, 0x11, 0x11, 0x11, 0x0E],
    "t": [0x08, 0x08, 0x1E, 0x08, 0x08, 0x08, 0x06],
    ".": [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C]
  };

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8; // px CSS objetivo por celda

  var cols, rows, N, cellW, cellH;
  var cur, next, col, colNext, target;
  var cand = new Uint8Array(8);

  var ST = { CHAOS: 0, CONVERGE: 1, NAME: 2, LIVE: 3 };
  var state, stateStart, lastStep, prevPop, staticCount;

  function idx(c, r) { return r * cols + c; }

  function resize() {
    var w = Math.max(1, host.clientWidth), h = Math.max(1, host.clientHeight);
    canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
    canvas.style.width = w + "px"; canvas.style.height = h + "px";
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    var nc = Math.max(8, Math.floor(w / CELL)), nr = Math.max(8, Math.floor(h / CELL));
    cellW = w / nc; cellH = h / nr;
    if (cur && nc === cols && nr === rows) {        // misma grilla: solo re-pintar al nuevo tamaño
      if (reduceMotion) drawStaticName(); else draw();
      return;
    }
    cols = nc; rows = nr; N = cols * rows;
    cur = new Uint8Array(N); next = new Uint8Array(N);
    col = new Uint8Array(N); colNext = new Uint8Array(N);
    target = new Uint8Array(N);
    buildTarget();
    if (reduceMotion) drawStaticName(); else startChaos();
  }

  // Rasteriza el nombre a `target` (1 = celda del nombre), escalado para caber centrado.
  function buildTarget() {
    target.fill(0);
    var chars = NAME.split("");
    var fpW = chars.length * GW + (chars.length - 1), fpH = GH;
    var sc = Math.max(1, Math.min(Math.floor((cols * 0.92) / fpW), Math.floor((rows * 0.6) / fpH)));
    var ox = Math.floor((cols - fpW * sc) / 2), oy = Math.floor((rows - fpH * sc) / 2);
    var x = ox;
    for (var i = 0; i < chars.length; i++) {
      var g = FONT[chars[i]];
      if (g) {
        for (var gy = 0; gy < GH; gy++) {
          for (var gx = 0; gx < GW; gx++) {
            if (g[gy] & (1 << (GW - 1 - gx))) {
              for (var sy = 0; sy < sc; sy++) for (var sx = 0; sx < sc; sx++) {
                var cc = x + gx * sc + sx, rr = oy + gy * sc + sy;
                if (cc >= 0 && cc < cols && rr >= 0 && rr < rows) target[idx(cc, rr)] = 1;
              }
            }
          }
        }
      }
      x += (GW + 1) * sc;
    }
  }

  // Un paso de Conway (B3/S23) con vecindad toroidal; al nacer hereda el color de una vecina viva.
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
          // hereda de una de las 3 vecinas vivas (look de regiones de color)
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

  function randColor() { return 1 + ((Math.random() * PALETTE.length) | 0); }

  function startChaos() {
    for (var i = 0; i < N; i++) {
      if (Math.random() < 0.35) { cur[i] = 1; col[i] = randColor(); } else { cur[i] = 0; col[i] = 0; }
    }
    setState(ST.CHAOS);
  }
  function setState(s) { state = s; stateStart = performance.now(); lastStep = 0; }

  function stepInterval() {
    return state === ST.CHAOS ? 90 : state === ST.LIVE ? 110 : 1e9;
  }

  // Convergencia: barrido izquierda->derecha; mata lo que no es el nombre, enciende el nombre (peach).
  function convergeTo(progress) {
    var front = Math.floor(progress * cols);
    for (var c = 0; c <= front && c < cols; c++) {
      for (var r = 0; r < rows; r++) {
        var i = idx(c, r);
        if (target[i]) { cur[i] = 1; col[i] = 0; } // col 0 => peach (nombre)
        else if (cur[i]) { cur[i] = 0; }
      }
    }
  }

  // Al soltar el nombre a Conway natural: florece en colores (cada célula toma un color diverso).
  function diversify() { for (var i = 0; i < N; i++) if (cur[i]) col[i] = randColor(); }

  function draw() {
    ctx.fillStyle = BG;
    ctx.fillRect(0, 0, host.clientWidth, host.clientHeight);
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH);
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        var i = idx(c, r);
        if (!cur[i]) continue;
        ctx.fillStyle = col[i] === 0 ? PEACH : PALETTE[(col[i] - 1) % PALETTE.length];
        ctx.fillRect(c * cellW, r * cellH, cw, ch);
      }
    }
  }

  function drawStaticName() {
    ctx.fillStyle = BG; ctx.fillRect(0, 0, host.clientWidth, host.clientHeight);
    ctx.fillStyle = PEACH;
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH);
    for (var r = 0; r < rows; r++) for (var c = 0; c < cols; c++)
      if (target[idx(c, r)]) ctx.fillRect(c * cellW, r * cellH, cw, ch);
  }

  function frame(t) {
    requestAnimationFrame(frame);
    if (reduceMotion) return;
    var el = t - stateStart;
    if (state === ST.CHAOS) {
      if (t - lastStep >= stepInterval()) { step(); lastStep = t; }
      if (el > 5000) setState(ST.CONVERGE);
    } else if (state === ST.CONVERGE) {
      var p = Math.min(1, el / 2000);
      convergeTo(p);
      if (p >= 1) setState(ST.NAME);
    } else if (state === ST.NAME) {
      if (el > 2500) { diversify(); setState(ST.LIVE); prevPop = -1; staticCount = 0; }
    } else if (state === ST.LIVE) {
      if (t - lastStep >= stepInterval()) {
        step(); lastStep = t;
        var pop = 0; for (var i = 0; i < N; i++) pop += cur[i];
        if (pop < N * 0.004) { startChaos(); }
        else {
          staticCount = pop === prevPop ? staticCount + 1 : 0;
          prevPop = pop;
          if (staticCount > 30) startChaos();
        }
      }
      if (el > 20000) startChaos();
    }
    draw();
  }

  resize();
  if (!reduceMotion) requestAnimationFrame(frame);
  if (window.ResizeObserver) new ResizeObserver(resize).observe(host);
})();
