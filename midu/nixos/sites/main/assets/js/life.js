// Portada: juego de la vida de Conway corriendo de forma CONTINUA como fondo vivo, y encima el TEXTO de
// cada palabra como texto real, superpuesto al caldo. Cada palabra EMITE células de un color aleatorio y
// su texto es de otro color aleatorio; al reaparecer se re-sortean ambos, evitando pares de bajo contraste
// (tabla EXCLUDED). Los botones del menú (cerrados o desplegados) EMITEN células de acento: blancas en
// tema oscuro, negras en tema claro. Texto con DepartureMono (bold de H2 en adelante) a los tamaños de
// H1..H6 (x2 escritorio, x1 móvil) y outline contrario al tema. Posiciones aleatorias sin solaparse ni
// cortarse ni caer en la franja inferior de los menús; reaparecen con fundido. Respeta reduce-motion.
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement; // #landing-animation
  var ctx = canvas.getContext("2d");               // alpha por defecto: canvas transparente
  if (!ctx) return;

  var WORDS = [
    { text: "alfabeto.digital", level: 1 },
    { text: "midu", level: 2 },
    { text: "soberanías", level: 3 },
    { text: "gobernanzas", level: 3 }
  ];
  var LEVELS = { 1: { bold: false }, 2: { bold: true }, 3: { bold: true } };  // negrita de H2 en adelante
  var FONT_FAM = '"DepartureMono Nerd Font", monospace';                      // fuente de H1 para todas
  var HSCALE = { 1: 2, 2: 1.5, 3: 1.17, 4: 1, 5: 0.83, 6: 0.67 };            // tamaños originales H1..H6 (em)
  var ROOT = 16;
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];
  var MENU = PALETTE.length + 1;                     // centinela: células del menú (blanco/negro según tema)

  // Tabla de pares EXCLUIDOS (bajo contraste): se calcula por distancia RGB, en ambos órdenes, para
  // que el color del texto y el de sus células nunca sean demasiado parecidos.
  var RGB = PALETTE.map(function (h) { return [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)]; });
  var CONTRAST_MIN = 80;
  var EXCLUDED = {};
  (function () {
    for (var i = 0; i < PALETTE.length; i++) for (var j = 0; j < PALETTE.length; j++) {
      if (i === j) continue;
      var a = RGB[i], b = RGB[j], dx = a[0] - b[0], dy = a[1] - b[1], dz = a[2] - b[2];
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) < CONTRAST_MIN) EXCLUDED[i + "," + j] = true;
    }
  })();
  // Elige color de texto y color de células (distintos y con contraste suficiente).
  function pickColors() {
    for (var a = 0; a < 80; a++) {
      var ti = (Math.random() * PALETTE.length) | 0, cj = (Math.random() * PALETTE.length) | 0;
      if (ti === cj || EXCLUDED[ti + "," + cj]) continue;
      return { hex: PALETTE[ti], cellCol: cj + 1 };
    }
    var ti2 = (Math.random() * PALETTE.length) | 0, cj2 = (ti2 + 7) % PALETTE.length;  // respaldo: distintos
    return { hex: PALETTE[ti2], cellCol: cj2 + 1 };
  }

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8;                                     // px CSS objetivo por célula
  var STEP_MS = 280;                                // cadencia del paso de Conway (mitad de velocidad)
  var OUTLINE = 3;                                  // grosor (px) del contorno del texto
  var EMIT_P = 0.22, EMIT_MARGIN = 2;               // emisión alrededor del texto
  var BTN_EMIT_P = 0.30, BTN_MARGIN = 1;            // emisión de acento alrededor de los botones del menú
  var FADE_MS = 900, HOLD_MS = 7000, HOLD_JITTER = 4000, WORD_STAGGER = 600;

  var W, H, cols, rows, N, cellW, cellH, isDesktop = true;
  var cur, next, col, colNext;
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0, started = false;
  var words = [], built = false;

  function idx(c, r) { return r * cols + c; }
  function randColor() { return 1 + ((Math.random() * PALETTE.length) | 0); }
  function easeInOut(p) { return p < 0.5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2; }
  function present(w) { return w.box && w.alpha > 0.03; }
  function fontPx(level) { return Math.round((HSCALE[level] || 1) * ROOT * (isDesktop ? 2 : 1)); }
  function reroll(w) { var p = pickColors(); w.hex = p.hex; w.cellCol = p.cellCol; }

  // ---------- Caldo (juego de la vida) ----------
  function resize() {
    var w = Math.max(1, host.clientWidth), h = Math.max(1, host.clientHeight);
    canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
    canvas.style.width = w + "px"; canvas.style.height = h + "px";
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    W = w; H = h;
    isDesktop = !window.matchMedia || window.matchMedia("(min-width: 768px)").matches;
    var nc = Math.max(8, Math.floor(w / CELL)), nr = Math.max(8, Math.floor(h / CELL));
    cellW = w / nc; cellH = h / nr;
    if (cur && nc === cols && nr === rows) { if (built) { measureAll(); revalidateBoxes(); } draw(); return; }
    var oc = cur, ocol = col, ocols = cols, orows = rows;
    cols = nc; rows = nr; N = cols * rows;
    cur = new Uint8Array(N); next = new Uint8Array(N);
    col = new Uint8Array(N); colNext = new Uint8Array(N);
    if (oc) {                                        // preservar la simulación (sin re-sembrar): evita parpadeos en iOS
      var mr = Math.min(orows, rows), mco = Math.min(ocols, cols), r2, c2;
      for (r2 = 0; r2 < mr; r2++) for (c2 = 0; c2 < mco; c2++) { var ni = r2 * cols + c2, oi = r2 * ocols + c2; cur[ni] = oc[oi]; col[ni] = ocol[oi]; }
      for (var i2 = 0; i2 < N; i2++) { if (((i2 % cols) >= mco || ((i2 / cols) | 0) >= mr) && Math.random() < 0.32) { cur[i2] = 1; col[i2] = randColor(); } }
    } else { seed(); }
    if (built) { measureAll(); revalidateBoxes(); }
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
    if (pop < N * 0.03) inject(28);
    else if (pop < N * 0.18) inject(6);
  }

  // Un paso de Conway (B3/S23) toroidal; al nacer hereda el color de una vecina viva. Reglas intactas.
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

  // Cada palabra EMITE células de su color (aleatorio) en su caja y un margen alrededor.
  function emitWords() {
    for (var wi = 0; wi < words.length; wi++) {
      var w = words[wi]; if (!present(w)) continue;
      var b = w.box, cc = w.cellCol;
      var c0 = b.c0 - EMIT_MARGIN, c1 = b.c0 + b.wc + EMIT_MARGIN, r0 = b.r0 - EMIT_MARGIN, r1 = b.r0 + b.rc + EMIT_MARGIN;
      for (var r = r0; r < r1; r++) {
        if (r < 0 || r >= rows) continue;
        for (var c = c0; c < c1; c++) {
          if (c < 0 || c >= cols) continue;
          if (Math.random() < EMIT_P) { var i = idx(c, r); cur[i] = 1; col[i] = cc; }
        }
      }
    }
  }

  // ---------- Botones del menú: emiten células de acento (blanco/negro según tema) ----------
  function menuButtons() {
    var out = [];
    function push(el) { if (el) out.push(el); }
    var fm = document.getElementById("floating-menu"), fs = document.getElementById("floating-settings");
    if (fm && !fm.classList.contains("floating-hidden")) push(fm.querySelector(".menu-button"));
    if (fs && !fs.classList.contains("floating-hidden")) push(fs.querySelector(".menu-button"));
    var em = document.getElementById("expanded-menu");
    if (em && em.classList.contains("active")) em.querySelectorAll(".icon-box").forEach(push);
    var es = document.getElementById("expanded-settings");
    if (es && es.classList.contains("active")) es.querySelectorAll(".settings-item").forEach(push);
    return out;
  }
  function emitButtons() {
    var btns = menuButtons(); if (!btns.length) return;
    var cr = canvas.getBoundingClientRect();
    for (var k = 0; k < btns.length; k++) {
      var br = btns[k].getBoundingClientRect(); if (!br.width) continue;
      var lx = br.left + br.width / 2 - cr.left, ly = br.top + br.height / 2 - cr.top;
      var cc = lx / cellW, rr = ly / cellH;
      var radc = (Math.max(br.width, br.height) / 2) / Math.min(cellW, cellH) + BTN_MARGIN;
      var c0 = Math.floor(cc - radc), c1 = Math.ceil(cc + radc), r0 = Math.floor(rr - radc), r1 = Math.ceil(rr + radc);
      for (var r = r0; r <= r1; r++) {
        if (r < 0 || r >= rows) continue;
        for (var c = c0; c <= c1; c++) {
          if (c < 0 || c >= cols) continue;
          var dx = c - cc, dy = r - rr; if (dx * dx + dy * dy > radc * radc) continue;  // disco
          if (Math.random() < BTN_EMIT_P) { var i = idx(c, r); cur[i] = 1; col[i] = MENU; }
        }
      }
    }
  }

  // Fila superior de la franja inferior de los menús (disparadores): las palabras no caen por debajo.
  function bandTopRow() {
    var cr = canvas.getBoundingClientRect(), top = Infinity;
    ["floating-menu", "floating-settings"].forEach(function (id) {
      var f = document.getElementById(id); if (!f) return;
      var b = f.querySelector(".menu-button"); if (!b) return;
      var br = b.getBoundingClientRect(); if (!br.height) return;
      var ly = br.top - cr.top; if (ly < top) top = ly;
    });
    if (top === Infinity) return rows;
    return Math.max(0, Math.floor(top / cellH) - 1);
  }

  function draw() {
    ctx.clearRect(0, 0, W, H);                      // transparente: deja ver el panel temático detrás
    var dark = document.documentElement.classList.contains("dark");
    var menuHex = dark ? "#32302f" : "#f9f5d7";     // color de los botones (--btn-bg): café en oscuro, beige en claro
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH), r, c, i, m;
    for (r = 0; r < rows; r++) {                    // caldo (células rellenas)
      for (c = 0; c < cols; c++) {
        i = idx(c, r); m = col[i]; if (!cur[i]) continue;
        ctx.fillStyle = (m === MENU) ? menuHex : PALETTE[(m - 1) % PALETTE.length];
        ctx.fillRect(c * cellW, r * cellH, cw, ch);
      }
    }
    // Texto encima del caldo: contorno (contrario al tema) + relleno de su color aleatorio.
    var outlineColor = dark ? "#fbf1c7" : "#282828";
    ctx.textBaseline = "alphabetic"; ctx.lineJoin = "round"; ctx.lineWidth = OUTLINE * 2;
    for (var wi = 0; wi < words.length; wi++) {
      var w = words[wi]; if (!present(w)) continue;
      ctx.globalAlpha = w.alpha; ctx.font = w.font;
      var x = w.box.c0 * cellW, y = w.box.r0 * cellH + w.asc + 1;
      ctx.strokeStyle = outlineColor; ctx.strokeText(w.text, x, y);
      ctx.fillStyle = w.hex; ctx.fillText(w.text, x, y);
    }
    ctx.globalAlpha = 1;
  }

  // ---------- Medir cada palabra (caja en células) ----------
  function measureWord(w) {
    var lv = LEVELS[w.level];
    w.font = (lv.bold ? "bold " : "") + fontPx(w.level) + "px " + FONT_FAM;
    ctx.font = w.font;
    var mt = ctx.measureText(w.text), px = fontPx(w.level);
    w.asc = mt.actualBoundingBoxAscent || px * 0.8;
    var desc = mt.actualBoundingBoxDescent || px * 0.25;
    w.wPx = Math.ceil(mt.width); w.hPx = Math.ceil(w.asc + desc);
    w.wc = Math.max(1, Math.ceil(w.wPx / cellW)); w.rc = Math.max(1, Math.ceil(w.hPx / cellH));
  }
  function measureAll() { for (var i = 0; i < words.length; i++) measureWord(words[i]); }

  // ---------- Colocación: sin solapar, sin cortar, fuera de la franja de los menús ----------
  function boxOverlap(a, b, m) {
    return a.c0 < b.c0 + b.wc + m && a.c0 + a.wc + m > b.c0 && a.r0 < b.r0 + b.rc + m && a.r0 + a.rc + m > b.r0;
  }
  function findBox(w) {
    var playRows = Math.min(rows, bandTopRow());    // zona utilizable, por encima de la franja de menús
    var maxC = Math.max(0, cols - w.wc), maxR = Math.max(0, playRows - w.rc);
    for (var a = 0; a < 60; a++) {
      var box = { c0: (Math.random() * (maxC + 1)) | 0, r0: (Math.random() * (maxR + 1)) | 0, wc: w.wc, rc: w.rc };
      var clash = false;
      for (var j = 0; j < words.length; j++) {
        var o = words[j]; if (o === w || !o.box) continue;
        if (boxOverlap(box, o.box, 1)) { clash = true; break; }
      }
      if (!clash) return box;
    }
    return null;                                     // sin hueco libre ahora (reintenta luego)
  }
  function placeAll() { for (var i = 0; i < words.length; i++) words[i].box = findBox(words[i]); }
  // Tras un cambio de tamaño: conserva las cajas que siguen cabiendo; reubica (fundido) solo las que no.
  function revalidateBoxes() {
    var playRows = Math.min(rows, bandTopRow()), now = (window.performance && performance.now) ? performance.now() : 0;
    for (var i = 0; i < words.length; i++) {
      var w = words[i], b = w.box; if (!b) continue;
      if (b.wc !== w.wc || b.rc !== w.rc || b.c0 + b.wc > cols || b.r0 + b.rc > playRows) {
        w.box = null; w.phase = "in"; w.pt = now; w.alpha = 0;
      }
    }
  }

  // ---------- Fundido / reaparición ----------
  function updateFade(w, t) {
    if (w.phase === "in") {
      if (!w.box) { w.box = findBox(w); w.alpha = 0; w.pt = t; if (!w.box) return; }  // esperar hueco libre
      var a = Math.max(0, Math.min(1, (t - w.pt) / FADE_MS)); w.alpha = easeInOut(a);
      if (t - w.pt >= FADE_MS) { w.alpha = 1; w.phase = "hold"; w.pt = t; w.hold = HOLD_MS + Math.random() * HOLD_JITTER; }
    } else if (w.phase === "hold") {
      w.alpha = 1; if (t - w.pt >= w.hold) { w.phase = "out"; w.pt = t; }
    } else if (w.phase === "out") {
      var b = Math.max(0, Math.min(1, (t - w.pt) / FADE_MS)); w.alpha = 1 - easeInOut(b);
      if (t - w.pt >= FADE_MS) { w.alpha = 0; w.box = null; reroll(w); w.phase = "in"; w.pt = t; }  // nuevo color + reubica
    }
  }

  function buildWords() {
    words = WORDS.map(function (def) { return { text: def.text, level: def.level, alpha: 0 }; });
    measureAll();
    for (var i = 0; i < words.length; i++) reroll(words[i]);    // color inicial aleatorio (con contraste)
    placeAll();
    var now = (window.performance && performance.now) ? performance.now() : 0;
    words.forEach(function (w, k) {
      if (reduceMotion) { w.alpha = 1; w.phase = "hold"; w.pt = now; w.hold = Infinity; }
      else { w.phase = "in"; w.pt = now + k * WORD_STAGGER; }
    });
    built = true;
  }

  // ---------- Bucle ----------
  function frame(t) {
    requestAnimationFrame(frame);
    if (reduceMotion) return;
    for (var i = 0; i < words.length; i++) updateFade(words[i], t);
    if (t - lastStep >= STEP_MS) { step(); maybeInject(); emitWords(); emitButtons(); lastStep = t; stepCount++; }
    draw();
  }

  function setup() {
    if (started) return; started = true;
    var done = function () { buildWords(); if (reduceMotion) { emitWords(); emitButtons(); draw(); } };
    if (document.fonts && document.fonts.load) {
      Promise.all([document.fonts.load('32px ' + FONT_FAM), document.fonts.load('bold 32px ' + FONT_FAM)]).then(done, done);
    } else done();
  }

  resize();
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(setup);
  else setup();
  setTimeout(setup, 1200);                          // respaldo por si fonts.ready no resuelve

  if (!reduceMotion) requestAnimationFrame(frame);
  var rtimer;                                       // debounce: en iOS el ResizeObserver dispara mucho al mostrar/ocultar barras
  function onResize() { clearTimeout(rtimer); rtimer = setTimeout(resize, 120); }
  if (window.ResizeObserver) new ResizeObserver(onResize).observe(host);
})();
