// Portada: juego de la vida de Conway corriendo de forma CONTINUA como fondo vivo, y encima el TEXTO de
// cada palabra dibujado como texto real (grande), superpuesto al caldo. Cada palabra EMITE células del
// color H+1 a su alrededor (siembra vida contrastante). El texto usa la fuente de su nivel H (bold de H2
// en adelante) con un outline del color contrario al tema (negro en claro, claro en oscuro) para que se
// lea sobre el caldo. Posiciones aleatorias sin solaparse ni cortarse; reaparecen con un fundido en otra
// posición cada cierto tiempo. Canvas transparente (temático). Respeta prefers-reduced-motion.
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
  var LEVELS = {
    1: { hex: "#d65d0e", fam: '"DepartureMono Nerd Font", monospace', bold: false }, // H1 peach (fuente de título)
    2: { hex: "#66981a", fam: '"DaddyTimeMono Nerd Font", monospace', bold: true },  // H2 teal (negrita)
    3: { hex: "#d79921", fam: '"DaddyTimeMono Nerd Font", monospace', bold: true }   // H3 yellow (negrita)
  };
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8;                                     // px CSS objetivo por célula
  var STEP_MS = 90;                                 // cadencia del paso de Conway
  var OUTLINE = 3;                                  // grosor (px) del contorno del texto
  var EMIT_P = 0.22, EMIT_MARGIN = 2;               // emisión de células H+1 alrededor del texto
  var FADE_MS = 900, HOLD_MS = 7000, HOLD_JITTER = 4000, WORD_STAGGER = 600;

  var W, H, cols, rows, N, cellW, cellH, FONT_PX;
  var cur, next, col, colNext;
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0;
  var words = [], built = false;

  function idx(c, r) { return r * cols + c; }
  function randColor() { return 1 + ((Math.random() * PALETTE.length) | 0); }
  function easeInOut(p) { return p < 0.5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2; }
  function present(w) { return w.box && w.alpha > 0.03; }

  // ---------- Caldo (juego de la vida) ----------
  function resize() {
    var w = Math.max(1, host.clientWidth), h = Math.max(1, host.clientHeight);
    canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
    canvas.style.width = w + "px"; canvas.style.height = h + "px";
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    W = w; H = h;
    FONT_PX = Math.max(52, Math.min(130, Math.round(Math.min(w, h) * 0.15)));  // texto grande, según el panel
    var nc = Math.max(8, Math.floor(w / CELL)), nr = Math.max(8, Math.floor(h / CELL));
    cellW = w / nc; cellH = h / nr;
    if (cur && nc === cols && nr === rows) { if (built) { measureAll(); placeAll(); } draw(); return; }
    cols = nc; rows = nr; N = cols * rows;
    cur = new Uint8Array(N); next = new Uint8Array(N);
    col = new Uint8Array(N); colNext = new Uint8Array(N);
    seed();
    if (built) { measureAll(); placeAll(); }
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

  // Cada palabra EMITE células del color H+1 en su caja (y un margen), sembrando vida contrastante.
  function emitWords() {
    for (var wi = 0; wi < words.length; wi++) {
      var w = words[wi]; if (!present(w)) continue;
      var b = w.box, ci1 = w.ci1;
      var c0 = b.c0 - EMIT_MARGIN, c1 = b.c0 + b.wc + EMIT_MARGIN, r0 = b.r0 - EMIT_MARGIN, r1 = b.r0 + b.rc + EMIT_MARGIN;
      for (var r = r0; r < r1; r++) {
        if (r < 0 || r >= rows) continue;
        for (var c = c0; c < c1; c++) {
          if (c < 0 || c >= cols) continue;
          if (Math.random() < EMIT_P) { var i = idx(c, r); cur[i] = 1; col[i] = ci1; }
        }
      }
    }
  }

  function draw() {
    ctx.clearRect(0, 0, W, H);                      // transparente: deja ver el panel temático detrás
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH), r, c, i;
    for (r = 0; r < rows; r++) {                    // caldo (células rellenas)
      for (c = 0; c < cols; c++) {
        i = idx(c, r); if (!cur[i]) continue;
        ctx.fillStyle = PALETTE[(col[i] - 1) % PALETTE.length];
        ctx.fillRect(c * cellW, r * cellH, cw, ch);
      }
    }
    // Texto encima del caldo: contorno (contrario al tema) + relleno del color H.
    var outlineColor = document.documentElement.classList.contains("dark") ? "#fbf1c7" : "#282828";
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
    w.font = (lv.bold ? "bold " : "") + FONT_PX + "px " + lv.fam;
    ctx.font = w.font;
    var mt = ctx.measureText(w.text);
    w.asc = mt.actualBoundingBoxAscent || FONT_PX * 0.8;
    var desc = mt.actualBoundingBoxDescent || FONT_PX * 0.25;
    w.wPx = Math.ceil(mt.width); w.hPx = Math.ceil(w.asc + desc);
    w.wc = Math.max(1, Math.ceil(w.wPx / cellW)); w.rc = Math.max(1, Math.ceil(w.hPx / cellH));
  }
  function measureAll() { for (var i = 0; i < words.length; i++) measureWord(words[i]); }

  // ---------- Colocación sin solapar / sin cortar ----------
  function boxOverlap(a, b, m) {
    return a.c0 < b.c0 + b.wc + m && a.c0 + a.wc + m > b.c0 && a.r0 < b.r0 + b.rc + m && a.r0 + a.rc + m > b.r0;
  }
  function findBox(w, presentOnly) {
    var maxC = Math.max(0, cols - w.wc), maxR = Math.max(0, rows - w.rc), best = null;
    for (var a = 0; a < 48; a++) {
      var box = { c0: (Math.random() * (maxC + 1)) | 0, r0: (Math.random() * (maxR + 1)) | 0, wc: w.wc, rc: w.rc };
      if (!best) best = box;
      var clash = false;
      for (var j = 0; j < words.length; j++) {
        var o = words[j]; if (o === w || !o.box) continue; if (presentOnly && !present(o)) continue;
        if (boxOverlap(box, o.box, 1)) { clash = true; break; }
      }
      if (!clash) { best = box; break; }
    }
    return best;
  }
  function placeAll() { for (var i = 0; i < words.length; i++) words[i].box = findBox(words[i], false); }

  // ---------- Fundido / reaparición ----------
  function updateFade(w, t) {
    if (w.phase === "in") {
      var a = Math.max(0, Math.min(1, (t - w.pt) / FADE_MS)); w.alpha = easeInOut(a);
      if (t - w.pt >= FADE_MS) { w.alpha = 1; w.phase = "hold"; w.pt = t; w.hold = HOLD_MS + Math.random() * HOLD_JITTER; }
    } else if (w.phase === "hold") {
      w.alpha = 1; if (t - w.pt >= w.hold) { w.phase = "out"; w.pt = t; }
    } else if (w.phase === "out") {
      var b = Math.max(0, Math.min(1, (t - w.pt) / FADE_MS)); w.alpha = 1 - easeInOut(b);
      if (t - w.pt >= FADE_MS) { w.alpha = 0; w.box = findBox(w, true); w.phase = "in"; w.pt = t; }
    }
  }

  function buildWords() {
    words = WORDS.map(function (def) {
      var lv = LEVELS[def.level], ci = PALETTE.indexOf(lv.hex) + 1, ciSafe = ci || randColor();
      return { text: def.text, level: def.level, hex: lv.hex, ci: ciSafe,
               ci1: (ciSafe % PALETTE.length) + 1, alpha: 0 };   // ci1 = color H+1 emitido
    });
    measureAll();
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
    if (t - lastStep >= STEP_MS) { step(); maybeInject(); emitWords(); lastStep = t; stepCount++; }
    draw();
  }

  function setup() {
    if (built) return;
    buildWords();
    if (reduceMotion) { emitWords(); draw(); }
  }

  resize();
  // Medir/colocar cuando las fuentes estén listas (si no, measureText usa una fuente de respaldo).
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(setup);
  else setup();
  setTimeout(setup, 1200);                          // respaldo por si fonts.ready no resuelve

  if (!reduceMotion) requestAnimationFrame(frame);
  if (window.ResizeObserver) new ResizeObserver(resize).observe(host);
})();
