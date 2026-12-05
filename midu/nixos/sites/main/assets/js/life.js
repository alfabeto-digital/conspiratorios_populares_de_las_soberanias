// Portada: juego de la vida de Conway corriendo de forma CONTINUA como fondo vivo, y encima unas
// palabras hechas de fichas de vidrio REDONDAS (una por letra, con el aspecto de los botones del menú).
// El canvas es TRANSPARENTE (no pinta fondo): el caldo flota sobre el panel de vidrio temático, así que
// respeta la transparencia y funciona en claro y oscuro. Cada palabra EMERGE en su sitio una letra a la
// vez (réplica del menu-materialize), descansa, y luego se mueve como SERPIENTE que arrastra (la cabeza
// recorre una ruta ortogonal con giros de 90 grados y las letras la siguen); al llegar se rearma legible.
// Las letras no matan células: PINTAN más (siembran vida diversa debajo), y a través del vidrio
// translúcido se ve el caldo más denso bajo cada letra. Carriles fijos: las palabras nunca se cruzan.
// Solo corre si existe #life-canvas. Respeta prefers-reduced-motion (un fotograma estático).
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement;             // #landing-animation
  var overlay = document.getElementById("life-messages");
  var ctx = canvas.getContext("2d");           // alpha por defecto: canvas transparente
  if (!ctx) return;

  // Palabras y su nivel de encabezado (define color, fuente y tamaño, según la identidad visual).
  var WORDS = [
    { text: "alfabeto.digital", level: 1 },
    { text: "midu", level: 2 },
    { text: "soberanías", level: 3 },
    { text: "gobernanzas", level: 3 }
  ];
  var LEVELS = {
    1: { color: "var(--g-peach)",  font: "var(--font-h1)", mul: 1.25 },   // H1 peach, DepartureMono
    2: { color: "var(--g-teal)",   font: "var(--font-h)",  mul: 0.98 },   // H2 teal, DaddyTimeMono
    3: { color: "var(--g-yellow)", font: "var(--font-h)",  mul: 0.80 }    // H3 yellow, DaddyTimeMono
  };

  // Paleta de acentos gruvbox (caos diverso), también para las células que pintan las letras.
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8;                                 // px CSS objetivo por celda del caldo
  var STEP_MS = 90;                             // cadencia del paso de Conway
  var SPEED = 70;                               // px/s a los que avanza la cabeza de la serpiente
  var REST_MS = 6000, REST_JITTER = 4000;       // tiempo quieta entre movimientos (mucho)
  var EMERGE_MS = 520, STAGGER = 110;           // emergencia por letra (como menu-materialize) y su escalonado
  var WORD_STAGGER = 700;                       // separación entre palabras al emerger por primera vez
  var PAINT_P = 0.5;                            // probabilidad de "pintar" una célula bajo una ficha por paso

  var W, H, cols, rows, N, cellW, cellH;
  var cur, next, col, colNext;
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0;
  var words = [];
  var rects = [], paintList = [];               // rects: [cx,cy,half,...] de fichas; paintList: celdas a pintar

  function idx(c, r) { return r * cols + c; }
  function randColor() { return 1 + ((Math.random() * PALETTE.length) | 0); }
  function easeInOut(p) { return p < 0.5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2; }
  function easeOutCubic(p) { return 1 - Math.pow(1 - p, 3); }

  // ---------- Caldo (juego de la vida) ----------
  function resize() {
    var w = Math.max(1, host.clientWidth), h = Math.max(1, host.clientHeight);
    canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
    canvas.style.width = w + "px"; canvas.style.height = h + "px";
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    W = w; H = h;
    var nc = Math.max(8, Math.floor(w / CELL)), nr = Math.max(8, Math.floor(h / CELL));
    cellW = w / nc; cellH = h / nr;
    if (cur && nc === cols && nr === rows) { draw(); return; }  // misma grilla: solo re-pintar
    cols = nc; rows = nr; N = cols * rows;
    cur = new Uint8Array(N); next = new Uint8Array(N);
    col = new Uint8Array(N); colNext = new Uint8Array(N);
    seed();
    if (overlay) initWords();
    draw();
  }

  function seed() {
    for (var i = 0; i < N; i++) {
      if (Math.random() < 0.32) { cur[i] = 1; col[i] = randColor(); } else { cur[i] = 0; col[i] = 0; }
    }
  }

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

  // Un paso de Conway (B3/S23) toroidal; al nacer hereda el color de una vecina viva. Luego las fichas
  // PINTAN: bajo cada letra nacen células nuevas (paleta diversa), así el caldo se densifica (no se borra).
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
    for (var j = 0; j < paintList.length; j++) {              // pintar células bajo las fichas
      var ii = paintList[j];
      if (Math.random() < PAINT_P) { next[ii] = 1; colNext[ii] = randColor(); }
    }
    var t = cur; cur = next; next = t;
    t = col; col = colNext; colNext = t;
  }

  function draw() {
    ctx.clearRect(0, 0, W, H);                   // transparente: deja ver el panel temático detrás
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

  function buildPaint() {
    paintList.length = 0;
    for (var k = 0; k < rects.length; k += 3) {
      var cx = rects[k], cy = rects[k + 1], half = rects[k + 2];
      var c0 = Math.max(0, Math.floor((cx - half) / cellW)), c1 = Math.min(cols - 1, Math.floor((cx + half) / cellW));
      var r0 = Math.max(0, Math.floor((cy - half) / cellH)), r1 = Math.min(rows - 1, Math.floor((cy + half) / cellH));
      for (var r = r0; r <= r1; r++) for (var c = c0; c <= c1; c++) paintList.push(r * cols + c);
    }
  }

  // ---------- Rutas en ángulo recto (Manhattan) ----------
  function cumLen(pts) {
    var cum = [0];
    for (var i = 1; i < pts.length; i++) {
      var dx = pts[i].x - pts[i - 1].x, dy = pts[i].y - pts[i - 1].y;
      cum[i] = cum[i - 1] + Math.sqrt(dx * dx + dy * dy);
    }
    return cum;
  }
  function sampleAt(pts, cum, s) {
    var len = cum[cum.length - 1], e;
    if (s <= 0) return { x: pts[0].x, y: pts[0].y };
    if (s >= len) { e = pts[pts.length - 1]; return { x: e.x, y: e.y }; }
    var i = 1; while (i < cum.length && cum[i] < s) i++;
    var p0 = pts[i - 1], p1 = pts[i], seg = (cum[i] - cum[i - 1]) || 1, f = (s - cum[i - 1]) / seg;
    return { x: p0.x + (p1.x - p0.x) * f, y: p0.y + (p1.y - p0.y) * f };
  }

  function restUntil(t) { return t + REST_MS + Math.random() * REST_JITTER; }

  // Rectángulo de la palabra en reposo (fila recta) con el borde izquierdo en Lx y centro vertical cy.
  function wordRect(w, Lx, cy) { return { x: Lx, y: cy - w.tile / 2, w: w.width, h: w.tile }; }
  function rectOverlap(a, b, gap) {
    return a.x < b.x + b.w + gap && a.x + a.w + gap > b.x && a.y < b.y + b.h + gap && a.y + a.h + gap > b.y;
  }
  function anyGliding() { for (var i = 0; i < words.length; i++) if (words[i].state === "glide") return true; return false; }
  function collidesRect(rect, self, gap) {
    for (var i = 0; i < words.length; i++) { var o = words[i]; if (o === self || !o.rect) continue; if (rectOverlap(rect, o.rect, gap)) return true; } return false;
  }
  // El camino (polilínea) no debe pasar por encima de otra palabra (muestreo a lo largo de los tramos).
  function routeClear(route, w) {
    var pad = w.tile / 2 + 6;
    for (var s = 0; s < route.length - 1; s++) {
      var a = route[s], b = route[s + 1], dx = b.x - a.x, dy = b.y - a.y;
      var steps = Math.max(1, Math.ceil(Math.sqrt(dx * dx + dy * dy) / (w.tile * 0.5)));
      for (var k = 0; k <= steps; k++) {
        var px = a.x + dx * k / steps, py = a.y + dy * k / steps;
        for (var j = 0; j < words.length; j++) {
          var o = words[j]; if (o === w || !o.rect) continue;
          if (px > o.rect.x - pad && px < o.rect.x + o.rect.w + pad && py > o.rect.y - pad && py < o.rect.y + o.rect.h + pad) return false;
        }
      }
    }
    return true;
  }

  // Programa un traslado: la serpiente (cabeza = letra 0) se mueve LIBRE por todo el canvas por una ruta
  // ortogonal (giros de 90) y entra a su fila por un tramo FINAL horizontal de derecha a izquierda, así al
  // detenerse queda recta y en orden. Busca un destino y un camino que NO se solapen con otras palabras
  // (ni consigo misma: elige otra fila), como en snake. Devuelve true si encontró hueco.
  function startGlide(w, t) {
    var mg = w.tile * 0.6, arc = (w.slots - 1) * w.pitch, pad = w.pitch * 0.5, i, a;
    var head0 = { x: w.pos[0].x, y: w.pos[0].y };
    var yMin = mg + w.tile / 2, yMax = H - mg - w.tile / 2;
    var Lmax = Math.max(mg, W - mg - w.tile / 2 - arc - pad);
    for (a = 0; a < 24; a++) {
      var Ry = yMin + Math.random() * Math.max(0, yMax - yMin);
      if (Math.abs(Ry - head0.y) < w.tile + 6) continue;          // otra fila: no se cruza consigo misma
      var Lx = mg + Math.random() * Math.max(0, Lmax - mg);
      var endX = Lx + w.tile / 2, Xr = endX + arc + pad;
      var restRect = wordRect(w, Lx, Ry);
      if (collidesRect(restRect, w, 6)) continue;                 // reposo libre de otras palabras
      var route = [head0, { x: Xr, y: head0.y }, { x: Xr, y: Ry }, { x: endX, y: Ry }];
      if (!routeClear(route, w)) continue;                        // camino libre de otras palabras
      var rev = []; for (i = w.slots - 1; i >= 0; i--) rev.push({ x: w.pos[i].x, y: w.pos[i].y });  // cola -> cabeza
      var path = rev.concat(route.slice(1));
      w.path = path; w.cum = cumLen(path); w.len = w.cum[w.cum.length - 1];
      w.headStart = w.cum[rev.length - 1]; w.headS = w.headStart;
      w.dur = Math.max(600, ((w.len - w.headStart) / SPEED) * 1000);
      w.restRect = restRect; w.state = "glide"; w.t0 = t;
      return true;
    }
    return false;
  }

  // ---------- Fichas / palabras ----------
  function makeLetter(ch, w) {
    var el = document.createElement("span");
    el.className = "life-letter";
    el.textContent = ch;
    el.style.width = w.tile + "px"; el.style.height = w.tile + "px";
    el.style.fontSize = (w.tile * 0.6).toFixed(1) + "px";
    el.style.color = w.color;
    el.style.fontFamily = w.font;
    el.style.display = "none";
    overlay.appendChild(el);
    return el;
  }

  function initWords() {
    overlay.innerHTML = "";
    var baseTile = Math.max(18, Math.min(40, Math.round(Math.min(W, H) * 0.058)));
    words = [];
    WORDS.forEach(function (def, k) {
      var lv = LEVELS[def.level];
      var w = { chars: def.text.split(""), level: def.level,
                tile: Math.round(baseTile * lv.mul), color: lv.color, font: lv.font };
      w.slots = w.chars.length; w.pitch = w.tile * 1.05; w.width = w.slots * w.pitch;
      w.els = w.chars.map(function (ch) { return makeLetter(ch, w); });
      // Posición inicial LIBRE, sin solaparse con las ya colocadas.
      var mg = w.tile * 0.6, yMin = mg + w.tile / 2, yMax = H - mg - w.tile / 2;
      var Lmax = Math.max(mg, W - w.width - mg), best = null;
      for (var a = 0; a < 40; a++) {
        var Lx = mg + Math.random() * Math.max(0, Lmax - mg);
        var Ry = yMin + Math.random() * Math.max(0, yMax - yMin);
        var rect = wordRect(w, Lx, Ry); if (!best) best = { Lx: Lx, Ry: Ry, rect: rect };
        if (!collidesRect(rect, w, 8)) { best = { Lx: Lx, Ry: Ry, rect: rect }; break; }
      }
      w.anchor = { x: best.Lx, y: best.Ry }; w.rect = best.rect;
      w.pos = w.chars.map(function (ch, i) { return { x: w.anchor.x + w.tile / 2 + i * w.pitch, y: w.anchor.y }; });
      if (reduceMotion) { w.state = "rest"; w.restUntil = Infinity; }
      else { w.state = "materialize"; w.t0 = performance.now() + k * WORD_STAGGER; }
      words.push(w);
    });
  }

  function setTile(el, cx, cy, tile, sc, op, bl) {
    el.style.display = ""; el.style.opacity = op;
    el.style.filter = bl > 0.1 ? "blur(" + bl.toFixed(1) + "px)" : "";
    el.style.transform = "translate(" + (cx - tile / 2).toFixed(1) + "px," + (cy - tile / 2).toFixed(1) +
                         "px) scale(" + sc.toFixed(3) + ")";
  }

  function placeWord(w, t) {
    var i, el, cx, cy, sp, pp;
    if (w.state === "glide") {                              // serpiente: las letras siguen la ruta
      for (i = 0; i < w.slots; i++) {
        el = w.els[i]; var s = w.headS - i * w.pitch;
        if (s < 0) { el.style.display = "none"; continue; }
        sp = sampleAt(w.path, w.cum, s); w.pos[i] = { x: sp.x, y: sp.y };
        setTile(el, sp.x, sp.y, w.tile, 1, 1, 0); rects.push(sp.x, sp.y, w.tile * 0.6);
      }
    } else if (w.state === "rest") {                        // quieta: mantiene su forma actual (w.pos)
      for (i = 0; i < w.slots; i++) {
        el = w.els[i]; pp = w.pos[i];
        setTile(el, pp.x, pp.y, w.tile, 1, 1, 0); rects.push(pp.x, pp.y, w.tile * 0.6);
      }
    } else {                                                // materialize: fila recta que emerge en sitio
      for (i = 0; i < w.slots; i++) {
        el = w.els[i]; cx = w.anchor.x + w.tile / 2 + i * w.pitch; cy = w.anchor.y;
        w.pos[i] = { x: cx, y: cy };
        var es = t - (w.t0 + i * STAGGER);
        if (es <= 0) { el.style.display = "none"; continue; }
        var e = easeOutCubic(Math.min(1, es / EMERGE_MS));
        setTile(el, cx, cy, w.tile, 0.55 + 0.45 * e, e, 12 * (1 - e)); rects.push(cx, cy, w.tile * 0.6);
      }
    }
  }

  function updateWord(w, t) {
    if (w.state === "materialize") {
      if (t >= w.t0 + (w.slots - 1) * STAGGER + EMERGE_MS) { w.state = "rest"; w.restUntil = restUntil(t); }
    } else if (w.state === "rest") {
      if (t >= w.restUntil) {
        if (anyGliding()) { w.restUntil = t + 400; }           // una palabra se mueve a la vez
        else if (!startGlide(w, t)) { w.restUntil = t + 900; } // sin hueco libre ahora: reintentar luego
      }
    } else if (w.state === "glide") {
      var p = Math.min(1, (t - w.t0) / w.dur);
      w.headS = w.headStart + easeInOut(p) * (w.len - w.headStart);
      if (p >= 1) {                                         // al llegar: congela la forma recta final, sin reforma
        w.headS = w.len;
        for (var i = 0; i < w.slots; i++) {
          var sp = sampleAt(w.path, w.cum, w.len - i * w.pitch);
          w.pos[i] = { x: sp.x, y: sp.y };
        }
        w.rect = w.restRect; w.state = "rest"; w.restUntil = restUntil(t);
      }
    }
    placeWord(w, t);
  }

  // ---------- Bucle ----------
  function frame(t) {
    requestAnimationFrame(frame);
    if (reduceMotion) return;
    rects.length = 0;
    for (var i = 0; i < words.length; i++) updateWord(words[i], t);
    if (t - lastStep >= STEP_MS) { buildPaint(); step(); lastStep = t; stepCount++; maybeInject(); }
    draw();
  }

  resize();
  if (reduceMotion) {                           // un fotograma: palabras formadas, con caldo denso debajo
    rects.length = 0;
    for (var i = 0; i < words.length; i++) placeWord(words[i], 0);
    buildPaint();
    for (var j = 0; j < paintList.length; j++) { if (Math.random() < PAINT_P) { cur[paintList[j]] = 1; col[paintList[j]] = randColor(); } }
    draw();
  } else {
    requestAnimationFrame(frame);
  }
  if (window.ResizeObserver) new ResizeObserver(resize).observe(host);
})();
