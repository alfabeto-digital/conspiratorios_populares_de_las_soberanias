// Portada: juego de la vida de Conway corriendo de forma CONTINUA (sin actos) como fondo vivo, y
// encima unas palabras hechas de fichas de vidrio REDONDAS (una por letra, con el aspecto de los
// botones del menú). Cada palabra EMERGE en su sitio una letra a la vez (réplica del menu-materialize:
// desenfoque->nitidez + escala), y luego el bloque formado se MUEVE despacio en ángulos de 90 grados
// hasta otra posición de su carril, descansando mucho entre movimientos. Las fichas abren paso en el
// caldo (surco de células que se apartan) y su vidrio transparenta el caldo borroso: fondo y letras se
// afectan. Cada palabra vive en un carril fijo, así nunca se cruzan.
// Solo corre si existe #life-canvas. Respeta prefers-reduced-motion (un fotograma estático).
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement;             // #landing-animation
  var overlay = document.getElementById("life-messages");
  var ctx = canvas.getContext("2d", { alpha: false });
  if (!ctx) return;

  // Palabras y su nivel de encabezado (define color, fuente y tamaño, según la identidad visual).
  var WORDS = [
    { text: "alfabeto.digital", level: 1 },
    { text: "midu", level: 2 },
    { text: "soberanías", level: 3 },
    { text: "gobernanzas", level: 3 }
  ];
  var LEVELS = {
    1: { color: "var(--g-peach)",  font: "var(--font-h1)", mul: 1.30 },   // H1 peach, DepartureMono
    2: { color: "var(--g-teal)",   font: "var(--font-h)",  mul: 1.00 },   // H2 teal, DaddyTimeMono
    3: { color: "var(--g-yellow)", font: "var(--font-h)",  mul: 0.78 }    // H3 yellow, DaddyTimeMono
  };

  // Paleta de acentos gruvbox (caos diverso) y fondo tipo "pantalla" oscura.
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];
  var BG = "#1d2021";

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8;                                 // px CSS objetivo por celda del caldo
  var STEP_MS = 90;                             // cadencia del paso de Conway
  var SPEED = 45;                               // px/s a los que se mueve una palabra (lento)
  var REST_MS = 7000, REST_JITTER = 4000;       // tiempo quieta entre movimientos (mucho)
  var EMERGE_MS = 520, STAGGER = 110;           // emergencia por letra (como menu-materialize) y su escalonado
  var WORD_STAGGER = 700;                       // separación entre palabras al emerger por primera vez

  var W, H, cols, rows, N, cellW, cellH;
  var cur, next, col, colNext, mask;            // mask: 1 = celda tapada por una ficha (se apaga)
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0;
  var words = [], NW = 0;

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

  function stampMask(cx, cy, half) {
    var c0 = Math.max(0, Math.floor((cx - half) / cellW)), c1 = Math.min(cols - 1, Math.floor((cx + half) / cellW));
    var r0 = Math.max(0, Math.floor((cy - half) / cellH)), r1 = Math.min(rows - 1, Math.floor((cy + half) / cellH));
    for (var r = r0; r <= r1; r++) for (var c = c0; c <= c1; c++) mask[r * cols + c] = 1;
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

  // Programa un movimiento del bloque (ya formado) a otra posición del carril, por una ruta en L
  // (horizontal-luego-vertical o al revés): cambios de dirección en ángulos de 90 grados.
  function startMove(w, t) {
    var lr = laneRange(w), mg = w.tile * 0.6;
    var ax = w.anchor.x, ay = w.anchor.y;
    var x1 = Math.max(mg, W - w.width - mg);
    var tx = mg + Math.random() * Math.max(0, x1 - mg);
    var ty = lr.min >= lr.max ? lr.center : (lr.min + Math.random() * (lr.max - lr.min));
    w.pts = Math.random() < 0.5
      ? [{ x: ax, y: ay }, { x: tx, y: ay }, { x: tx, y: ty }]   // horizontal, luego vertical
      : [{ x: ax, y: ay }, { x: ax, y: ty }, { x: tx, y: ty }];  // vertical, luego horizontal
    w.cum = cumLen(w.pts); w.len = w.cum[w.cum.length - 1];
    w.target = { x: tx, y: ty };
    w.state = "move"; w.t0 = t; w.dur = Math.max(500, (w.len / SPEED) * 1000);
  }

  // ---------- Fichas / palabras ----------
  function makeLetter(ch, w) {
    var el = document.createElement("span");
    el.className = "life-letter";
    el.textContent = ch;
    el.style.width = w.tile + "px"; el.style.height = w.tile + "px";
    el.style.fontSize = (w.tile * 0.56).toFixed(1) + "px";
    el.style.color = w.color;
    el.style.fontFamily = w.font;
    el.style.display = "none";
    overlay.appendChild(el);
    return el;
  }

  function initWords() {
    overlay.innerHTML = "";
    NW = WORDS.length;
    var baseTile = Math.max(16, Math.min(30, Math.round(Math.min(W, H) * 0.045)));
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

  function placeWord(w, t) {
    for (var i = 0; i < w.slots; i++) {
      var el = w.els[i];
      var cx = w.anchor.x + w.tile / 2 + i * w.pitch, cy = w.anchor.y;
      var scale = 1, opacity = 1, blur = 0;
      if (w.state === "materialize") {
        var es = t - (w.t0 + i * STAGGER);
        if (es <= 0) { el.style.display = "none"; continue; }   // aún no emerge esta letra
        var e = easeOutCubic(Math.min(1, es / EMERGE_MS));
        scale = 0.55 + 0.45 * e; opacity = e; blur = 12 * (1 - e);
      }
      el.style.display = "";
      el.style.opacity = opacity;
      el.style.filter = blur > 0.1 ? "blur(" + blur.toFixed(1) + "px)" : "";
      el.style.transform = "translate(" + (cx - w.tile / 2).toFixed(1) + "px," + (cy - w.tile / 2).toFixed(1) +
                           "px) scale(" + scale.toFixed(3) + ")";
      stampMask(cx, cy, w.tile * 0.95);
    }
  }

  function updateWord(w, t) {
    if (w.state === "materialize") {
      if (t >= w.t0 + (w.slots - 1) * STAGGER + EMERGE_MS) { w.state = "rest"; w.restUntil = restUntil(t); }
    } else if (w.state === "rest") {
      if (t >= w.restUntil) startMove(w, t);
    } else if (w.state === "move") {
      var p = Math.min(1, (t - w.t0) / w.dur);
      var a = sampleAt(w.pts, w.cum, easeInOut(p) * w.len);
      w.anchor.x = a.x; w.anchor.y = a.y;
      if (p >= 1) { w.anchor.x = w.target.x; w.anchor.y = w.target.y; w.state = "rest"; w.restUntil = restUntil(t); }
    }
    placeWord(w, t);
  }

  // ---------- Bucle ----------
  function frame(t) {
    requestAnimationFrame(frame);
    if (reduceMotion) return;
    mask.fill(0);
    for (var i = 0; i < words.length; i++) updateWord(words[i], t);
    if (t - lastStep >= STEP_MS) { step(); lastStep = t; stepCount++; maybeInject(); }
    draw();
  }

  resize();
  if (reduceMotion) {                           // un fotograma: palabras formadas y quietas
    mask.fill(0);
    for (var i = 0; i < words.length; i++) placeWord(words[i], 0);
    draw();
  } else {
    requestAnimationFrame(frame);
  }
  if (window.ResizeObserver) new ResizeObserver(resize).observe(host);
})();
