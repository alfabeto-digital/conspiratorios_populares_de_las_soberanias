// Portada: juego de la vida de Conway corriendo de forma CONTINUA (sin actos) como fondo vivo, y
// encima palabras que recorren el caldo "como serpiente" (cadenas de fichas de vidrio, una por letra,
// con el aspecto de los botones del menú). Al avanzar, cada ficha ABRE PASO en el caldo: las células
// bajo y alrededor se apartan (surco), y el vidrio transparenta el caldo borroso de los bordes, así
// fondo y letras se afectan mutuamente. Las palabras quedan visibles conservando la curva de su ruta
// e intercambian posición (orden) cada cierto tiempo, deslizándose sin desaparecer.
// Solo corre si existe #life-canvas. Respeta prefers-reduced-motion (un fotograma estático).
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement;             // #landing-animation
  var overlay = document.getElementById("life-messages");
  var ctx = canvas.getContext("2d", { alpha: false });
  if (!ctx) return;

  // Palabras que recorren el caldo (lista corta y fija: todas quedan visibles, cambian de orden).
  var WORDS = ["alfabeto.digital", "Conspiratorios populares de las soberanías"];

  // Paleta de acentos gruvbox (caos diverso) y fondo tipo "pantalla" oscura.
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];
  var BG = "#1d2021";

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8;                                 // px CSS objetivo por celda del caldo
  var STEP_MS = 90;                             // cadencia del paso de Conway
  var SPEED = 200;                              // px/s a los que serpentea la cabeza de una palabra
  var RESHUFFLE_MS = 9000;                      // cada cuánto se intercambia el orden de las palabras

  var W, H, cols, rows, N, cellW, cellH;
  var cur, next, col, colNext, mask;            // mask: 1 = celda tapada por una ficha (se apaga)
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0;

  var tile, PITCH;                              // tamaño de ficha y separación entre letras
  var words = [], bands = [], nextShuffle = 0;
  var rects = [];                               // centros (x,y) de fichas visibles este frame (para mask)

  function idx(c, r) { return r * cols + c; }
  function randColor() { return 1 + ((Math.random() * PALETTE.length) | 0); }
  function easeInOut(p) { return p < 0.5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2; }

  // ---------- Caldo (juego de la vida) ----------
  function resize() {
    var w = Math.max(1, host.clientWidth), h = Math.max(1, host.clientHeight);
    canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
    canvas.style.width = w + "px"; canvas.style.height = h + "px";
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    W = w; H = h;
    tile = Math.max(18, Math.min(34, Math.round(Math.min(w, h) * 0.05)));
    PITCH = tile;
    var nc = Math.max(8, Math.floor(w / CELL)), nr = Math.max(8, Math.floor(h / CELL));
    cellW = w / nc; cellH = h / nr;
    if (cur && nc === cols && nr === rows) { draw(); return; }  // misma grilla: solo re-pintar
    cols = nc; rows = nr; N = cols * rows;
    cur = new Uint8Array(N); next = new Uint8Array(N);
    col = new Uint8Array(N); colNext = new Uint8Array(N); mask = new Uint8Array(N);
    seed();
    if (overlay) initWords();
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
  function maybeInject() {
    if (stepCount % 10 !== 0) return;
    var pop = 0; for (var i = 0; i < N; i++) pop += cur[i];
    if (pop < N * 0.02) inject(26);
    else if (pop < N * 0.16) inject(5);
  }

  // Un paso de Conway (B3/S23) toroidal; al nacer hereda el color de una vecina viva. Las celdas
  // tapadas por una ficha (mask) se apagan: así el caldo "abre paso" a las palabras.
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
        if (mask[i]) { next[i] = 0; colNext[i] = 0; }
      }
    }
    var t = cur; cur = next; next = t;
    t = col; col = colNext; colNext = t;
  }

  function draw() {
    ctx.fillStyle = BG;
    ctx.fillRect(0, 0, W, H);
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH);
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        var i = idx(c, r);
        if (!cur[i] || mask[i]) continue;        // mask: hueco (surco) bajo las fichas
        ctx.fillStyle = PALETTE[(col[i] - 1) % PALETTE.length];
        ctx.fillRect(c * cellW, r * cellH, cw, ch);
      }
    }
  }

  // ---------- Geometría de rutas (polilíneas suavizadas) ----------
  function d2(a, b) { var dx = a.x - b.x, dy = a.y - b.y; return Math.sqrt(dx * dx + dy * dy); }

  // Catmull-Rom: convierte pocos puntos guía en una polilínea densa y suave.
  function densify(wps, stepPx) {
    if (wps.length <= 2) return wps.slice();
    var pts = [];
    for (var i = 0; i < wps.length - 1; i++) {
      var p0 = wps[i - 1] || wps[i], p1 = wps[i], p2 = wps[i + 1], p3 = wps[i + 2] || wps[i + 1];
      var seg = Math.max(2, Math.ceil(d2(p1, p2) / stepPx));
      for (var j = 0; j < seg; j++) {
        var t = j / seg, t2 = t * t, t3 = t2 * t;
        pts.push({
          x: 0.5 * ((2 * p1.x) + (-p0.x + p2.x) * t + (2 * p0.x - 5 * p1.x + 4 * p2.x - p3.x) * t2 + (-p0.x + 3 * p1.x - 3 * p2.x + p3.x) * t3),
          y: 0.5 * ((2 * p1.y) + (-p0.y + p2.y) * t + (2 * p0.y - 5 * p1.y + 4 * p2.y - p3.y) * t2 + (-p0.y + 3 * p1.y - 3 * p2.y + p3.y) * t3)
        });
      }
    }
    pts.push(wps[wps.length - 1]);
    return pts;
  }

  function cumLen(pts) {
    var cum = [0];
    for (var i = 1; i < pts.length; i++) cum[i] = cum[i - 1] + d2(pts[i - 1], pts[i]);
    return cum;
  }

  // Punto y ángulo (tangente) a lo largo de la polilínea, a distancia de arco s.
  function sampleAt(pts, cum, s) {
    var len = cum[cum.length - 1], a, b;
    if (s <= 0) { a = pts[0]; b = pts[1] || pts[0]; return { x: a.x, y: a.y, angle: Math.atan2(b.y - a.y, b.x - a.x) }; }
    if (s >= len) { a = pts[pts.length - 2] || pts[0]; b = pts[pts.length - 1]; return { x: b.x, y: b.y, angle: Math.atan2(b.y - a.y, b.x - a.x) }; }
    var i = 1; while (i < cum.length && cum[i] < s) i++;
    var p0 = pts[i - 1], p1 = pts[i], segLen = (cum[i] - cum[i - 1]) || 1, f = (s - cum[i - 1]) / segLen;
    return { x: p0.x + (p1.x - p0.x) * f, y: p0.y + (p1.y - p0.y) * f, angle: Math.atan2(p1.y - p0.y, p1.x - p0.x) };
  }

  // Ruta serpenteante (como la del juego snake) que llena una banda horizontal con filas de ida y
  // vuelta, suficientemente larga para que quepa toda la palabra (arc). Devuelve puntos guía.
  function serpentine(bandY, arc, startLeft) {
    var mg = tile * 1.2, x0 = mg, x1 = W - mg, rowH = tile * 2.0;
    var rows_ = Math.max(1, Math.ceil(arc / Math.max(40, x1 - x0)));
    var totalH = (rows_ - 1) * rowH;
    var yStart = Math.max(mg, Math.min(bandY - totalH / 2, H - mg - totalH));
    var wps = [];
    for (var r = 0; r < rows_; r++) {
      var y = yStart + r * rowH;
      var ltr = (r % 2 === 0) === startLeft;      // alterna dirección fila a fila
      var xa = ltr ? x0 : x1, xb = ltr ? x1 : x0, segs = 3;
      for (var k = 0; k <= segs; k++) {
        var fx = xa + (xb - xa) * (k / segs);
        var wig = Math.sin((r * segs + k) * 0.9) * (tile * 0.35);   // ondulación orgánica
        wps.push({ x: fx, y: y + wig });
      }
    }
    return wps;
  }

  // ---------- Palabras (cadenas de fichas que serpentean) ----------
  function makeLetter(ch) {
    var el = document.createElement("span");
    el.className = "life-letter";
    el.textContent = ch;
    el.style.width = tile + "px"; el.style.height = tile + "px";
    el.style.fontSize = (tile * 0.56).toFixed(1) + "px";
    el.style.display = "none";
    overlay.appendChild(el);
    return el;
  }

  function enterWord(w, bandY, startAt) {
    var wps = serpentine(bandY, w.arc, Math.random() < 0.5);
    w.path = densify(wps, 6); w.cum = cumLen(w.path); w.len = w.cum[w.cum.length - 1];
    w.headS = 0; w.state = "wait"; w.startAt = startAt;
    w.dur = (w.len / SPEED) * 1000; w.pendingGlideAt = 0;
  }

  // Desliza la palabra (ya visible) hacia una nueva ruta/banda sin desaparecer: la ruta nueva empieza
  // reproduciendo las posiciones actuales (cuerpo) y continúa hacia una serpentina nueva.
  function startGlide(w, bandY, t) {
    var body = [];
    for (var i = 0; i < w.slots; i++) {
      var s = w.headS - i * PITCH; if (s < 0) break;
      var p = sampleAt(w.path, w.cum, s); body.push({ x: p.x, y: p.y });   // cabeza -> cola
    }
    var rev = []; for (var j = body.length - 1; j >= 0; j--) rev.push(body[j]); // cola -> cabeza
    var headPos = body[0];
    var wps = serpentine(bandY, w.arc, headPos.x < W / 2);
    var route = densify(wps, 6);
    var path = rev.concat(route);
    w.path = path; w.cum = cumLen(path); w.len = w.cum[w.cum.length - 1];
    w.headStart = w.cum[rev.length - 1];
    w.headS = w.headStart; w.state = "glide"; w.t0 = t;
    w.dur = ((w.len - w.headStart) / SPEED) * 1000;
  }

  function placeWord(w) {
    for (var i = 0; i < w.slots; i++) {
      var el = w.els[i], s = w.headS - i * PITCH;
      if (s < 0) { if (el) el.style.display = "none"; continue; }
      var p = sampleAt(w.path, w.cum, s);
      if (el) {
        el.style.display = "";
        el.style.transform = "translate(" + (p.x - tile / 2).toFixed(1) + "px," + (p.y - tile / 2).toFixed(1) +
                             "px) rotate(" + p.angle.toFixed(3) + "rad)";
        rects.push(p.x, p.y);
      }
    }
  }

  function initWords() {
    overlay.innerHTML = "";
    bands = []; var n = WORDS.length;
    for (var k = 0; k < n; k++) bands.push(H * ((k + 0.5) / n));
    words = WORDS.map(function (text, k) {
      var chars = text.split("");
      var els = chars.map(function (ch) { return ch === " " ? null : makeLetter(ch); });
      var w = { chars: chars, els: els, slots: chars.length, arc: (chars.length - 1) * PITCH, band: k };
      enterWord(w, bands[k], (reduceMotion ? 0 : performance.now()) + k * 800);
      if (reduceMotion) { w.state = "dwell"; w.headS = w.len; }   // estático: ya parqueada
      return w;
    });
    nextShuffle = (reduceMotion ? Infinity : performance.now()) + 2500 + RESHUFFLE_MS;
  }

  function updateWord(w, t) {
    if (w.state === "wait") {
      if (t < w.startAt) { for (var i = 0; i < w.slots; i++) if (w.els[i]) w.els[i].style.display = "none"; return; }
      w.state = "enter"; w.t0 = t;
    }
    if (w.state === "enter") {
      var p = Math.min(1, (t - w.t0) / w.dur);
      w.headS = easeInOut(p) * w.len;
      if (p >= 1) { w.state = "dwell"; w.headS = w.len; }
    } else if (w.state === "glide") {
      var p2 = Math.min(1, (t - w.t0) / w.dur);
      w.headS = w.headStart + easeInOut(p2) * (w.len - w.headStart);
      if (p2 >= 1) { w.state = "dwell"; w.headS = w.len; }
    } else if (w.state === "dwell") {
      if (w.pendingGlideAt && t >= w.pendingGlideAt) { w.pendingGlideAt = 0; startGlide(w, bands[w.band], t); }
    }
    placeWord(w);
  }

  // Intercambia el orden (bandas) de las palabras cada RESHUFFLE_MS, solo si todas están parqueadas.
  function maybeShuffle(t) {
    if (t < nextShuffle) return;
    for (var i = 0; i < words.length; i++) if (words[i].state !== "dwell") { nextShuffle = t + 1200; return; }
    nextShuffle = t + RESHUFFLE_MS;
    for (var j = 0; j < words.length; j++) {
      words[j].band = (words[j].band + 1) % bands.length;        // rota las bandas (con 2: se intercambian)
      words[j].pendingGlideAt = t + j * 800;                     // escalonado, para que no se muevan a la vez
    }
  }

  // ---------- Bucle ----------
  function frame(t) {
    requestAnimationFrame(frame);
    if (reduceMotion) return;
    rects.length = 0;
    if (words.length) { maybeShuffle(t); for (var i = 0; i < words.length; i++) updateWord(words[i], t); }
    mask.fill(0);
    var half = tile * 0.95;                                      // ficha + halo: ancho del surco
    for (var k = 0; k < rects.length; k += 2) {
      var cx = rects[k], cy = rects[k + 1];
      var c0 = Math.max(0, Math.floor((cx - half) / cellW)), c1 = Math.min(cols - 1, Math.floor((cx + half) / cellW));
      var r0 = Math.max(0, Math.floor((cy - half) / cellH)), r1 = Math.min(rows - 1, Math.floor((cy + half) / cellH));
      for (var r = r0; r <= r1; r++) for (var c = c0; c <= c1; c++) mask[r * cols + c] = 1;
    }
    if (t - lastStep >= STEP_MS) { step(); lastStep = t; stepCount++; maybeInject(); }
    draw();
  }

  resize();
  if (reduceMotion) {                                           // un fotograma: palabras parqueadas
    rects.length = 0;
    for (var i = 0; i < words.length; i++) placeWord(words[i]);
    mask.fill(0);
    var half = tile * 0.95;
    for (var k = 0; k < rects.length; k += 2) {
      var cx = rects[k], cy = rects[k + 1];
      var c0 = Math.max(0, Math.floor((cx - half) / cellW)), c1 = Math.min(cols - 1, Math.floor((cx + half) / cellW));
      var r0 = Math.max(0, Math.floor((cy - half) / cellH)), r1 = Math.min(rows - 1, Math.floor((cy + half) / cellH));
      for (var r = r0; r <= r1; r++) for (var c = c0; c <= c1; c++) mask[r * cols + c] = 1;
    }
    draw();
  } else {
    requestAnimationFrame(frame);
  }
  if (window.ResizeObserver) new ResizeObserver(resize).observe(host);
})();
