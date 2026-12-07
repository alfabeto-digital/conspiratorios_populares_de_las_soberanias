// Portada: juego de la vida de Conway de fondo (continuo), con dos actos encima, ambos avanzables con
// click / scroll / touch (y auto-avance lento):
//  1) INTRO: preguntas a pantalla completa; cada una se disuelve para dar paso a la siguiente (texto
//     centrado H1, color aleatorio, outline contrario al tema). La pregunta siembra su color en el caldo.
//  2) PALABRAS: al terminar, las palabras aparecen UNA POR UNA (tamaño H3, colores aleatorios) y se
//     acumulan hasta mostrarse todas; emiten células de su color alrededor.
// Los botones del menú emiten células de acento (beige/café) en todo momento. Canvas transparente
// (temático). Respeta prefers-reduced-motion (estado final estático, sin intro).
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement; // #landing-animation
  var ctx = canvas.getContext("2d");               // alpha por defecto: canvas transparente
  if (!ctx) return;

  var QUESTIONS = [
    "¿Qué es alfabeto.digital?",
    "¿Qué son los Conspiratorios populares de las soberanías?",
    "¿Qué es una midu?",
    "¿Dónde están nuestras memorias?",
    "¿Quién las controla?",
    "¿Cuáles son las interfaces con las que manipulamos nuestras memorias?",
    "¿Cuáles son las infraestructuras en donde existen?",
    "¿Cuáles son las subjetividades que gobiernan nuestras memorias?",
    "¿Cómo recuperamos nuestras soberanías?",
    "¿Qué servicios necesitamos para cuidar nuestras memorias?",
    "¿Qué ejercicios de gobernanzas participativas de las memorias podríamos hacer?",
    "¿En qué contextos?",
    "¿Cómo replicamos nuestras infraestructuras?",
    "¿Cómo construímos un lenguaje común?",
    "¿Qué futuros morales podemos imaginar?",
    "¿Cómo nos conectamos en internet?",
    "¿Cómo construímos un mundo en el que quepan muchos mundos?"
  ];
  var WORDS = ["alfabeto.digital", "conspiratorios", "midu", "memorias", "interfaces", "infraestructuras",
               "subjetividades", "soberanías", "servicios", "gobernanzas", "contextos", "réplicas",
               "cuidados", "lenguaje común", "imaginación moral", "conectarnos"];

  var FONT_FAM = '"DepartureMono Nerd Font", monospace';
  var HSCALE = { 1: 2, 2: 1.5, 3: 1.17, 4: 1, 5: 0.83, 6: 0.67 };  // tamaños originales H1..H6 (em)
  var ROOT = 16;
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];
  var MENU = PALETTE.length + 1;                     // centinela: células del menú (beige/café según tema)

  var RGB = PALETTE.map(function (h) { return [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)]; });
  var CONTRAST_MIN = 80, EXCLUDED = {};
  (function () {
    for (var i = 0; i < PALETTE.length; i++) for (var j = 0; j < PALETTE.length; j++) {
      if (i === j) continue;
      var a = RGB[i], b = RGB[j], dx = a[0] - b[0], dy = a[1] - b[1], dz = a[2] - b[2];
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) < CONTRAST_MIN) EXCLUDED[i + "," + j] = true;
    }
  })();
  function pickColors() {
    for (var a = 0; a < 80; a++) {
      var ti = (Math.random() * PALETTE.length) | 0, cj = (Math.random() * PALETTE.length) | 0;
      if (ti === cj || EXCLUDED[ti + "," + cj]) continue;
      return { hex: PALETTE[ti], cellCol: cj + 1 };
    }
    var ti2 = (Math.random() * PALETTE.length) | 0, cj2 = (ti2 + 7) % PALETTE.length;
    return { hex: PALETTE[ti2], cellCol: cj2 + 1 };
  }

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8;                                     // px CSS objetivo por célula
  var STEP_MS = 560;                                // cadencia del paso de Conway
  var OUTLINE = 3;                                  // grosor (px) del contorno del texto
  var EMIT_P = 0.22, EMIT_MARGIN = 2;               // emisión de células (mismas reglas: palabras y frases)
  var BTN_EMIT_P = 0.30, BTN_MARGIN = 1;            // emisión de acento de los botones del menú
  var FADE_MS = 350;                                // fundido de palabras (rápido)
  // Intro (lenta): retardo inicial, fundido, tiempo auto en pantalla (proporcional al largo).
  var INTRO_DELAY = 700, Q_FADE = 700, Q_HOLD_BASE = 2400, Q_HOLD_PER_CHAR = 50, Q_HOLD_MIN = 3000, Q_HOLD_MAX = 7000;
  var REVEAL_MS = 450, ACTION_THROTTLE = 350;       // auto-revelado de palabras (rápido); antirrebote

  var W, H, cols, rows, N, cellW, cellH, isDesktop = true;
  var cur, next, col, colNext;
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0, started = false, lastFrameT = 0, lastAction = 0;
  var words = [], built = false, shownCount = 0, nextReveal = 0;
  var phase = "intro";                              // "intro" | "words"
  var intro = { inited: false, qi: 0, qphase: "in", qt0: 0, alpha: 0, layout: null, color: "#d65d0e", colorIdx: 13, pendingDir: 1 };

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
    if (!(cur && nc === cols && nr === rows)) {
      var oc = cur, ocol = col, ocols = cols, orows = rows;
      cols = nc; rows = nr; N = cols * rows;
      cur = new Uint8Array(N); next = new Uint8Array(N);
      col = new Uint8Array(N); colNext = new Uint8Array(N);
      if (oc) {                                      // preservar la simulación (sin re-sembrar): evita parpadeos
        var mr = Math.min(orows, rows), mco = Math.min(ocols, cols), r2, c2;
        for (r2 = 0; r2 < mr; r2++) for (c2 = 0; c2 < mco; c2++) { var ni = r2 * cols + c2, oi = r2 * ocols + c2; cur[ni] = oc[oi]; col[ni] = ocol[oi]; }
        for (var i2 = 0; i2 < N; i2++) { if (((i2 % cols) >= mco || ((i2 / cols) | 0) >= mr) && Math.random() < 0.32) { cur[i2] = 1; col[i2] = randColor(); } }
      } else { seed(); }
    }
    if (built) { measureAll(); revalidateBoxes(); if (phase === "intro" && intro.inited) relayout(); }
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
  // La pregunta actual siembra su color en el caldo, línea por línea (mismas reglas que las palabras:
  // EMIT_P + EMIT_MARGIN alrededor de la caja ajustada de cada línea de texto).
  function emitQuestion() {
    if (!intro.layout || intro.alpha < 0.45) return;
    var lay = intro.layout, cc = intro.colorIdx, top = (H - lay.totalH) / 2;
    for (var li = 0; li < lay.lines.length; li++) {
      var lw = lay.lineW[li], lx = (W - lw) / 2, ly = top + li * lay.lineH;
      var c0 = Math.floor(lx / cellW) - EMIT_MARGIN, c1 = Math.ceil((lx + lw) / cellW) + EMIT_MARGIN;
      var r0 = Math.floor(ly / cellH) - EMIT_MARGIN, r1 = Math.ceil((ly + lay.size) / cellH) + EMIT_MARGIN;
      for (var r = r0; r < r1; r++) {
        if (r < 0 || r >= rows) continue;
        for (var c = c0; c < c1; c++) {
          if (c < 0 || c >= cols) continue;
          if (Math.random() < EMIT_P) { var i = idx(c, r); cur[i] = 1; col[i] = cc; }
        }
      }
    }
  }

  // ---------- Botones del menú: emiten células de acento (beige/café según tema) ----------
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
          var dx = c - cc, dy = r - rr; if (dx * dx + dy * dy > radc * radc) continue;
          if (Math.random() < BTN_EMIT_P) { var i = idx(c, r); cur[i] = 1; col[i] = MENU; }
        }
      }
    }
  }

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
    ctx.clearRect(0, 0, W, H);
    var dark = document.documentElement.classList.contains("dark");
    var menuHex = dark ? "#f9f5d7" : "#32302f";
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH), r, c, i, m;
    for (r = 0; r < rows; r++) {
      for (c = 0; c < cols; c++) {
        i = idx(c, r); m = col[i]; if (!cur[i]) continue;
        ctx.fillStyle = (m === MENU) ? menuHex : PALETTE[(m - 1) % PALETTE.length];
        ctx.fillRect(c * cellW, r * cellH, cw, ch);
      }
    }
    var outlineColor = dark ? "#fbf1c7" : "#282828";
    if (phase === "intro") {
      if (intro.layout && intro.alpha > 0.002) drawQuestion(intro.layout, intro.color, intro.alpha, outlineColor);
    } else {
      ctx.textAlign = "left"; ctx.textBaseline = "alphabetic"; ctx.lineJoin = "round"; ctx.lineWidth = OUTLINE * 2;
      for (var wi = 0; wi < words.length; wi++) {
        var w = words[wi]; if (!present(w)) continue;
        ctx.globalAlpha = w.alpha; ctx.font = w.font;
        var x = w.box.c0 * cellW, y = w.box.r0 * cellH + w.asc + 1;
        ctx.strokeStyle = outlineColor; ctx.strokeText(w.text, x, y);
        ctx.fillStyle = w.hex; ctx.fillText(w.text, x, y);
      }
      ctx.globalAlpha = 1;
    }
  }

  // ---------- Intro: preguntas a pantalla completa ----------
  function wrapLines(text, maxW, size) {
    ctx.font = size + "px " + FONT_FAM;
    var ws = text.split(" "), lines = [], line = "";
    for (var i = 0; i < ws.length; i++) {
      var test = line ? line + " " + ws[i] : ws[i];
      if (line && ctx.measureText(test).width > maxW) { lines.push(line); line = ws[i]; }
      else line = test;
    }
    if (line) lines.push(line);
    return lines;
  }
  function layoutQuestion(text) {
    var pad = Math.max(16, Math.round(W * 0.06)), maxWbox = W - 2 * pad, maxH = H - 2 * pad;
    var size = fontPx(1), lines = wrapLines(text, maxWbox, size), lineH = size * 1.18;
    for (var it = 0; it < 6 && lines.length * lineH > maxH; it++) {
      size = Math.max(13, Math.floor(size * (maxH / (lines.length * lineH)) * 0.96));
      lines = wrapLines(text, maxWbox, size); lineH = size * 1.18;
    }
    ctx.font = size + "px " + FONT_FAM;
    var maxW = 0, lineW = [];
    for (var i = 0; i < lines.length; i++) { var ww = ctx.measureText(lines[i]).width; lineW.push(ww); if (ww > maxW) maxW = ww; }
    return { lines: lines, size: size, lineH: lineH, totalH: lines.length * lineH, maxW: maxW, lineW: lineW };
  }
  function drawQuestion(lay, color, alpha, outlineColor) {
    ctx.textAlign = "center"; ctx.textBaseline = "alphabetic"; ctx.lineJoin = "round"; ctx.lineWidth = OUTLINE * 2;
    ctx.font = lay.size + "px " + FONT_FAM; ctx.globalAlpha = alpha;
    var y = (H - lay.totalH) / 2 + lay.size * 0.82;
    for (var i = 0; i < lay.lines.length; i++) {
      ctx.strokeStyle = outlineColor; ctx.strokeText(lay.lines[i], W / 2, y);
      ctx.fillStyle = color; ctx.fillText(lay.lines[i], W / 2, y);
      y += lay.lineH;
    }
    ctx.globalAlpha = 1; ctx.textAlign = "left";
  }
  function startQuestion(i) {
    intro.layout = layoutQuestion(QUESTIONS[i]);
    var ci = (Math.random() * PALETTE.length) | 0; intro.color = PALETTE[ci]; intro.colorIdx = ci + 1;
  }
  function relayout() { if (intro.layout) intro.layout = layoutQuestion(QUESTIONS[intro.qi]); }
  function questionHold(text) { return Math.max(Q_HOLD_MIN, Math.min(Q_HOLD_MAX, Q_HOLD_BASE + text.length * Q_HOLD_PER_CHAR)); }

  function updateIntro(t) {
    if (!intro.inited) { intro.inited = true; intro.qt0 = t + INTRO_DELAY; intro.qphase = "in"; intro.qi = 0; intro.pendingDir = 1; startQuestion(0); }
    if (t < intro.qt0) { intro.alpha = 0; return; }
    var e = t - intro.qt0;
    if (intro.qphase === "in") {
      intro.alpha = easeInOut(Math.min(1, e / Q_FADE));
      if (e >= Q_FADE) { intro.qphase = "hold"; intro.qt0 = t; }
    } else if (intro.qphase === "hold") {
      intro.alpha = 1;
      if (e >= questionHold(QUESTIONS[intro.qi])) { intro.qphase = "out"; intro.qt0 = t; intro.pendingDir = 1; }
    } else {
      intro.alpha = 1 - easeInOut(Math.min(1, e / Q_FADE));
      if (e >= Q_FADE) {
        var ni = intro.qi + (intro.pendingDir || 1); intro.pendingDir = 1;
        if (ni >= QUESTIONS.length) { startWordsPhase(t); return; }
        intro.qi = ni < 0 ? 0 : ni; intro.qphase = "in"; intro.qt0 = t; startQuestion(intro.qi);
      }
    }
  }
  function startWordsPhase(t) { phase = "words"; shownCount = 0; nextReveal = t + 400; lastFrameT = t; }

  // ---------- Palabras: revelado acumulativo (una por una), tamaño H3 ----------
  function updateWords(t) {
    if (shownCount < words.length && t >= nextReveal) { shownCount++; nextReveal = t + REVEAL_MS; }
    var dt = Math.min(100, t - (lastFrameT || t)); lastFrameT = t;
    var st = dt / FADE_MS;
    for (var i = 0; i < words.length; i++) {
      var w = words[i], target = (i < shownCount) ? 1 : 0;
      if (target && !w.box) w.box = findBox(w);
      if (w.alpha < target) w.alpha = Math.min(target, w.alpha + st);
      else if (w.alpha > target) w.alpha = Math.max(target, w.alpha - st);
      if (!target && w.alpha <= 0.02 && w.box) w.box = null;
    }
  }

  // ---------- Medir cada palabra (caja en células, tamaño H3) ----------
  function measureWord(w) {
    w.font = fontPx(3) + "px " + FONT_FAM;
    ctx.font = w.font;
    var mt = ctx.measureText(w.text), px = fontPx(3);
    w.asc = mt.actualBoundingBoxAscent || px * 0.8;
    var desc = mt.actualBoundingBoxDescent || px * 0.25;
    w.wPx = Math.ceil(mt.width); w.hPx = Math.ceil(w.asc + desc);
    w.wc = Math.max(1, Math.ceil(w.wPx / cellW)); w.rc = Math.max(1, Math.ceil(w.hPx / cellH));
  }
  function measureAll() { for (var i = 0; i < words.length; i++) measureWord(words[i]); }

  function boxOverlap(a, b, m) {
    return a.c0 < b.c0 + b.wc + m && a.c0 + a.wc + m > b.c0 && a.r0 < b.r0 + b.rc + m && a.r0 + a.rc + m > b.r0;
  }
  function findBox(w) {
    var playRows = Math.min(rows, bandTopRow());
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
    return null;
  }
  function revalidateBoxes() {
    var playRows = Math.min(rows, bandTopRow());
    for (var i = 0; i < words.length; i++) {
      var w = words[i], b = w.box; if (!b) continue;
      if (b.wc !== w.wc || b.rc !== w.rc || b.c0 + b.wc > cols || b.r0 + b.rc > playRows) w.box = null;
    }
  }

  function buildWords() {
    words = WORDS.map(function (text) { return { text: text, alpha: 0, box: null }; });
    measureAll();
    for (var i = 0; i < words.length; i++) reroll(words[i]);
    if (reduceMotion) {                             // sin intro: todas visibles, estáticas
      phase = "words"; shownCount = words.length;
      for (var j = 0; j < words.length; j++) { words[j].alpha = 1; words[j].box = findBox(words[j]); }
    }
    built = true;
  }

  // ---------- Interacción: avanzar con click / scroll / touch ----------
  function uiOpen() {
    var em = document.getElementById("expanded-menu"), es = document.getElementById("expanded-settings");
    if ((em && em.classList.contains("active")) || (es && es.classList.contains("active"))) return true;
    var sd = document.getElementById("hextra-search-dialog");
    return !!(sd && sd.getClientRects().length);
  }
  function interact(dir) {
    if (uiOpen()) return;
    var now = (window.performance && performance.now) ? performance.now() : Date.now();
    if (now - lastAction < ACTION_THROTTLE) return; lastAction = now;
    if (phase === "intro") {
      if (!intro.inited) return;
      intro.pendingDir = dir < 0 ? -1 : 1;
      if (intro.qphase !== "out") { intro.qphase = "out"; intro.qt0 = now; }
    } else {
      if (dir > 0) { shownCount = Math.min(words.length, shownCount + 1); nextReveal = now + REVEAL_MS; }
      else shownCount = Math.max(0, shownCount - 1);
    }
  }

  // ---------- Bucle ----------
  function frame(t) {
    requestAnimationFrame(frame);
    if (reduceMotion) return;
    if (t - lastStep >= STEP_MS) {
      step(); maybeInject();
      if (phase === "intro") emitQuestion(); else emitWords();
      emitButtons();
      lastStep = t; stepCount++;
    }
    if (phase === "intro") { if (built) updateIntro(t); }
    else updateWords(t);
    draw();
  }

  function setup() {
    if (started) return; started = true;
    var done = function () { buildWords(); if (reduceMotion) { emitWords(); emitButtons(); draw(); } };
    if (document.fonts && document.fonts.load) document.fonts.load('32px ' + FONT_FAM).then(done, done);
    else done();
  }

  resize();
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(setup);
  else setup();
  setTimeout(setup, 1200);

  if (!reduceMotion) {
    requestAnimationFrame(frame);
    // Captura: corre antes que el cierre de menú de menu.js, así clic-afuera cierra el menú sin avanzar.
    document.addEventListener("click", function (e) {
      if (e.target && e.target.closest && e.target.closest("#floating-menu, #floating-settings, #expanded-menu-container, #expanded-settings-container, #hextra-search-dialog")) return;
      interact(1);
    }, true);
    window.addEventListener("wheel", function (e) { interact(e.deltaY > 0 ? 1 : -1); }, { passive: true });
    var tY = null;   // swipe en toda la pantalla (móvil): arriba = siguiente, abajo = anterior
    document.addEventListener("touchstart", function (e) { tY = e.touches[0] ? e.touches[0].clientY : null; }, { passive: true });
    document.addEventListener("touchend", function (e) {
      if (tY == null || !e.changedTouches[0]) return; var dy = e.changedTouches[0].clientY - tY; tY = null;
      if (Math.abs(dy) > 30) interact(dy < 0 ? 1 : -1);
    }, { passive: true });
  }
  var rtimer;
  function onResize() { clearTimeout(rtimer); rtimer = setTimeout(resize, 120); }
  if (window.ResizeObserver) new ResizeObserver(onResize).observe(host);
})();
