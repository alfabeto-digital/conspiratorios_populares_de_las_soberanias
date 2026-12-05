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
  var SETTLE_MS = 700;                          // reforma legible al llegar
  var EMERGE_MS = 520, STAGGER = 110;           // emergencia por letra (como menu-materialize) y su escalonado
  var WORD_STAGGER = 700;                       // separación entre palabras al emerger por primera vez
  var PAINT_P = 0.5;                            // probabilidad de "pintar" una célula bajo una ficha por paso

  var W, H, cols, rows, N, cellW, cellH;
  var cur, next, col, colNext;
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0;
  var words = [], NW = 0;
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

  // Rango vertical seguro del carril de una palabra (no invade los carriles vecinos: no se cruzan).
  function laneRange(w) {
    var slice = H / NW, top = w.lane * slice, bot = top + slice;
    return { min: top + w.tile / 2 + 4, max: bot - w.tile / 2 - 4, center: top + slice / 2 };
  }
  function restUntil(t) { return t + REST_MS + Math.random() * REST_JITTER; }

  // Posición de reposo (recta, legible) dentro del carril: borde izquierdo + centro vertical.
  function pickRest(w) {
    var lr = laneRange(w), mg = w.tile * 0.6, x1 = Math.max(mg, W - w.width - mg);
    return { x: mg + Math.random() * Math.max(0, x1 - mg),
             y: lr.min >= lr.max ? lr.center : lr.min + Math.random() * (lr.max - lr.min) };
  }

  // Programa un traslado: la serpiente (cabeza = letra 0) recorre una ruta ortogonal (un giro de 90)
  // dentro del carril, con el cuerpo actual al inicio para que no salte; al llegar reforma legible.
  function startGlide(w, t) {
    var toAnchor = pickRest(w);
    var head0 = { x: w.anchor.x + w.tile / 2, y: w.anchor.y };        // letra 0 actual
    var end = { x: toAnchor.x + w.tile / 2, y: toAnchor.y };          // destino de la cabeza
    var route = Math.random() < 0.5
      ? [head0, { x: end.x, y: head0.y }, { x: end.x, y: end.y }]     // horizontal, luego vertical
      : [head0, { x: head0.x, y: end.y }, { x: end.x, y: end.y }];    // vertical, luego horizontal
    var body = [], i;
    for (i = 0; i < w.slots; i++) body.push({ x: w.anchor.x + w.tile / 2 + i * w.pitch, y: w.anchor.y });
    var rev = []; for (i = w.slots - 1; i >= 0; i--) rev.push(body[i]);   // cola -> cabeza (rev last = head0)
    var path = rev.concat(route.slice(1));
    w.path = path; w.cum = cumLen(path); w.len = w.cum[w.cum.length - 1];
    w.headStart = w.cum[rev.length - 1]; w.headS = w.headStart;
    w.dur = Math.max(600, ((w.len - w.headStart) / SPEED) * 1000);
    w.toAnchor = toAnchor; w.state = "glide"; w.t0 = t;
  }

  // Al terminar la ruta, guardar las posiciones serpenteadas y las rectas destino para interpolar.
  function beginSettle(w, t) {
    w.from = []; w.to = [];
    for (var i = 0; i < w.slots; i++) {
      var sp = sampleAt(w.path, w.cum, w.len - i * w.pitch);
      w.from.push({ x: sp.x, y: sp.y });
      w.to.push({ x: w.toAnchor.x + w.tile / 2 + i * w.pitch, y: w.toAnchor.y });
    }
    w.state = "settle"; w.t0 = t;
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
    NW = WORDS.length;
    var baseTile = Math.max(18, Math.min(40, Math.round(Math.min(W, H) * 0.058)));
    words = WORDS.map(function (def, k) {
      var lv = LEVELS[def.level];
      var w = { chars: def.text.split(""), level: def.level, lane: k,
                tile: Math.round(baseTile * lv.mul), color: lv.color, font: lv.font };
      w.slots = w.chars.length; w.pitch = w.tile * 1.05; w.width = w.slots * w.pitch;
      w.els = w.chars.map(function (ch) { return makeLetter(ch, w); });
      var lr = laneRange(w), mg = w.tile * 0.6, x1 = Math.max(mg, W - w.width - mg);
      w.anchor = { x: mg + Math.random() * Math.max(0, x1 - mg), y: lr.center };
      if (reduceMotion) { w.state = "rest"; w.restUntil = Infinity; }
      else { w.state = "materialize"; w.t0 = performance.now() + k * WORD_STAGGER; }
      return w;
    });
  }

  function setTile(el, cx, cy, tile, sc, op, bl) {
    el.style.display = ""; el.style.opacity = op;
    el.style.filter = bl > 0.1 ? "blur(" + bl.toFixed(1) + "px)" : "";
    el.style.transform = "translate(" + (cx - tile / 2).toFixed(1) + "px," + (cy - tile / 2).toFixed(1) +
                         "px) scale(" + sc.toFixed(3) + ")";
  }

  function placeWord(w, t) {
    var i, el, cx, cy, sp;
    if (w.state === "glide") {                              // serpiente: letras siguen la ruta
      for (i = 0; i < w.slots; i++) {
        el = w.els[i]; var s = w.headS - i * w.pitch;
        if (s < 0) { el.style.display = "none"; continue; }
        sp = sampleAt(w.path, w.cum, s);
        setTile(el, sp.x, sp.y, w.tile, 1, 1, 0); rects.push(sp.x, sp.y, w.tile * 0.6);
      }
    } else if (w.state === "settle") {                      // reforma legible (interpola a la recta)
      var p = easeInOut(Math.min(1, (t - w.t0) / SETTLE_MS));
      for (i = 0; i < w.slots; i++) {
        el = w.els[i]; var f = w.from[i], g = w.to[i];
        cx = f.x + (g.x - f.x) * p; cy = f.y + (g.y - f.y) * p;
        setTile(el, cx, cy, w.tile, 1, 1, 0); rects.push(cx, cy, w.tile * 0.6);
      }
    } else {                                                // materialize o rest (fila recta)
      for (i = 0; i < w.slots; i++) {
        el = w.els[i]; cx = w.anchor.x + w.tile / 2 + i * w.pitch; cy = w.anchor.y;
        var sc = 1, op = 1, bl = 0;
        if (w.state === "materialize") {
          var es = t - (w.t0 + i * STAGGER);
          if (es <= 0) { el.style.display = "none"; continue; }
          var e = easeOutCubic(Math.min(1, es / EMERGE_MS));
          sc = 0.55 + 0.45 * e; op = e; bl = 12 * (1 - e);
        }
        setTile(el, cx, cy, w.tile, sc, op, bl); rects.push(cx, cy, w.tile * 0.6);
      }
    }
  }

  function updateWord(w, t) {
    if (w.state === "materialize") {
      if (t >= w.t0 + (w.slots - 1) * STAGGER + EMERGE_MS) { w.state = "rest"; w.restUntil = restUntil(t); }
    } else if (w.state === "rest") {
      if (t >= w.restUntil) startGlide(w, t);
    } else if (w.state === "glide") {
      var p = Math.min(1, (t - w.t0) / w.dur);
      w.headS = w.headStart + easeInOut(p) * (w.len - w.headStart);
      if (p >= 1) { w.headS = w.len; beginSettle(w, t); }
    } else if (w.state === "settle") {
      if (t - w.t0 >= SETTLE_MS) { w.anchor = w.toAnchor; w.state = "rest"; w.restUntil = restUntil(t); }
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
