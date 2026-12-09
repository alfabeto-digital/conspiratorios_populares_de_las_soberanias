// Portada: juego de la vida de Conway de fondo (continuo), con tres actos encima unidos por un índice
// global de navegación `nav`:
//   Acto 1 (preguntas): cada pregunta a pantalla completa se disuelve para dar paso a la siguiente.
//   Acto 2 (revelado): las palabras aparecen UNA POR UNA y se acumulan hasta mostrarse todas.
//   Acto 3 (ciclo): ya reveladas, las palabras desaparecen y reaparecen aleatoriamente en el canvas.
// Avanza solo (auto) hasta la primera interacción; luego se controla manualmente, adelante o atrás:
//   desktop -> rueda del mouse y flechas arriba/abajo; móvil -> touch a la izquierda (atrás) o derecha
//   (adelante). Scroll up permite devolverse hasta el principio (incluidas las preguntas).
// Texto y células inyectadas nunca comparten color (tabla de contraste), para frases y palabras.
// Los botones del menú emiten células de acento (beige/café). Canvas transparente (temático).
// Respeta prefers-reduced-motion (estado final estático, sin recorrido).
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement; // #landing-animation
  var ctx = canvas.getContext("2d");
  if (!ctx) return;

  var QUESTIONS = [
    "¿Qué es alfabeto.digital?",
    "¿Qué son los conspiratorios populares de las soberanías?",
    "¿Qué es una midu?",
    "¿Dónde están nuestras memorias?",
    "¿Quién las gobierna?",
    "¿Cuáles son las interfaces con las que interactuamos con ellas?",
    "¿Cuáles son las infraestructuras en donde existen?",
    "¿Cuáles son las subjetividades que se transfieren a nuestras memorias?",
    "¿Cómo recuperamos la soberanía sobre nuestras memorias?",
    "¿Cómo las cuidamos?",
    "¿Qué servicios soberanos necesitamos?",
    "¿Qué acuerdos de gobernanza participativa de las memorias podríamos hacer?",
    "¿En qué contextos?",
    "¿Cómo replicamos nuestras propias infraestructuras?",
    "¿Cómo construímos un lenguaje común?",
    "¿Qué futuros morales podemos imaginar?",
    "¿Cómo nos conectamos en internet?",
    "¿Cómo construímos un mundo en el que quepan muchos mundos?"
  ];
  var WORDS = ["alfabeto.digital", "conspiratorios", "midu", "memorias", "interfaces", "infraestructuras",
               "subjetividades", "soberanías", "servicios", "gobernanza", "contexto", "réplicas",
               "cuidados", "lenguaje común", "imaginación moral", "conectarnos"];
  // Algunas palabras buscan en el KB un término distinto al que muestran (una raíz que arroja resultados).
  var SEARCH_OVERRIDE = { "conectarnos": "conectar", "réplicas": "replica", "alfabeto.digital": "alfabet" };
  function searchTerm(w) { return SEARCH_OVERRIDE[w.text] || w.text; }
  var NQ = QUESTIONS.length, NW = WORDS.length, NAV_MAX = NQ + NW;   // nav: 0..NAV_MAX (==act3)

  // Fuente del texto de la animación (preguntas y palabras). En modo de lectura accesible
  // (html.opendyslexic) se reemplaza por OpenDyslexic; en el modo normal, DepartureMono (H1).
  var FONT_BASE = '"DepartureMono Nerd Font", monospace';
  var FONT_DYS = '"OpenDyslexic", "DepartureMono Nerd Font", monospace';
  function fontFam() { return document.documentElement.classList.contains("opendyslexic") ? FONT_DYS : FONT_BASE; }
  var HSCALE = { 1: 2, 2: 1.5, 3: 1.17, 4: 1, 5: 0.83, 6: 0.67 };    // tamaños originales H1..H6 (em)
  var ROOT = 16, Q_SCALE = 1.2;                                      // preguntas: H1 +20%
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];
  var MENU = PALETTE.length + 1;                     // células del menú (contraste con el fondo)
  var QCELL = PALETTE.length + 2;                    // células de las preguntas (mismo tono del tema)

  var RGB = PALETTE.map(function (h) { return [parseInt(h.slice(1, 3), 16), parseInt(h.slice(3, 5), 16), parseInt(h.slice(5, 7), 16)]; });
  var CONTRAST_MIN = 80, EXCLUDED = {};
  (function () {
    for (var i = 0; i < PALETTE.length; i++) for (var j = 0; j < PALETTE.length; j++) {
      if (i === j) continue;
      var a = RGB[i], b = RGB[j], dx = a[0] - b[0], dy = a[1] - b[1], dz = a[2] - b[2];
      if (Math.sqrt(dx * dx + dy * dy + dz * dz) < CONTRAST_MIN) EXCLUDED[i + "," + j] = true;
    }
  })();
  // Elige color de texto y color de células DISTINTOS y con contraste (texto ≠ células inyectadas).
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
  var CELL = 8, STEP_MS = 560, OUTLINE = 3;
  var EMIT_P = 0.22, EMIT_MARGIN = 2, BTN_EMIT_P = 0.30, BTN_MARGIN = 1;
  var FADE_MS = 350;                                 // fundido de palabras (acto 2, rápido)
  var Q_FADE = 700, Q_HOLD_BASE = 2400, Q_HOLD_PER_CHAR = 50, Q_HOLD_MIN = 3000, Q_HOLD_MAX = 7000;
  var REVEAL_MS = 625, ACTION_THROTTLE = 300;        // 16 palabras * 625ms ≈ 10s de revelado (acto 2)
  var ACT3_INTERVAL = 2000, ACT3_FADE_MS = 800;      // acto 3 (estado permanente): una palabra cada 2s
  var ACT2_END_DELAY = 10000;                        // espera del acto 3 antes de subir la home (10 s)
  var HOVER_ZOOM = 1.22;                             // escala de la palabra al hacer hover (afordancia de clic)
  var WHEEL_GAP = 160;                               // rueda calibrada a 1 paso por gesto: ms de silencio para rearmar
  var FF_HOLD_DELAY = 320, FF_INTERVAL = 160;        // fast-forward: ms de mantener antes de arrancar y ms entre pasos
  var EDGE_CELLS = 2;                                // borde invisible: las palabras no tocan los bordes (salvo el inferior)

  var W, H, cols, rows, N, cellW, cellH, isDesktop = true;
  var cur, next, col, colNext;
  var cand = new Uint8Array(8);
  var stepCount = 0, lastStep = 0, started = false, lastFrameT = 0, lastAction = 0;
  var mouseX = -1, mouseY = -1;                      // última posición del ratón (hover de palabras en desktop)
  var words = [], built = false, act3Inited = false, act3Next = 0;
  var nav = 0, autoAt = Infinity;
  var panel = 0, autoPanelFired = false, act2EndAt = 0;   // 0 = animación pantalla completa, 1 = home
  var phase = "intro";                               // "intro" | "words"
  var iq = 0, ialpha = 0, istate = "in", it0 = 0, ilayout = null, icolor = "#d65d0e";

  function idx(c, r) { return r * cols + c; }
  function randColor() { return 1 + ((Math.random() * PALETTE.length) | 0); }
  function easeInOut(p) { return p < 0.5 ? 2 * p * p : 1 - Math.pow(-2 * p + 2, 2) / 2; }
  function present(w) { return w.box && w.alpha > 0.03; }
  function fontPx(level) { return Math.round((HSCALE[level] || 1) * ROOT * (isDesktop ? 2 : 1)); }
  function reroll(w) { var p = pickColors(); w.hex = p.hex; w.cellCol = p.cellCol; }
  function now() { return (window.performance && performance.now) ? performance.now() : Date.now(); }

  // ---------- Caldo ----------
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
      if (oc) {
        var mr = Math.min(orows, rows), mco = Math.min(ocols, cols), r2, c2;
        for (r2 = 0; r2 < mr; r2++) for (c2 = 0; c2 < mco; c2++) { var ni = r2 * cols + c2, oi = r2 * ocols + c2; cur[ni] = oc[oi]; col[ni] = ocol[oi]; }
        for (var i2 = 0; i2 < N; i2++) { if (((i2 % cols) >= mco || ((i2 / cols) | 0) >= mr) && Math.random() < 0.32) { cur[i2] = 1; col[i2] = randColor(); } }
      } else { seed(); }
    }
    if (built) { measureAll(); revalidateBoxes(); if (phase === "intro" && ilayout) ilayout = layoutQuestion(QUESTIONS[iq]); }
    draw();
  }
  function seed() { for (var i = 0; i < N; i++) { if (Math.random() < 0.32) { cur[i] = 1; col[i] = randColor(); } else { cur[i] = 0; col[i] = 0; } } }
  function inject(blobs) {
    for (var b = 0; b < blobs; b++) {
      var bc = (Math.random() * cols) | 0, br = (Math.random() * rows) | 0, color = randColor();
      for (var dy = -1; dy <= 1; dy++) for (var dx = -1; dx <= 1; dx++) {
        if (Math.random() < 0.6) { var i = idx((bc + dx + cols) % cols, (br + dy + rows) % rows); cur[i] = 1; col[i] = color; }
      }
    }
  }
  function maybeInject() {
    if (stepCount % 10 !== 0) return;
    var pop = 0; for (var i = 0; i < N; i++) pop += cur[i];
    if (pop < N * 0.03) inject(28); else if (pop < N * 0.18) inject(6);
  }
  function step() {
    for (var r = 0; r < rows; r++) {
      var rU = (r - 1 + rows) % rows, rD = (r + 1) % rows;
      for (var c = 0; c < cols; c++) {
        var cL = (c - 1 + cols) % cols, cR = (c + 1) % cols;
        var n = cur[idx(cL, rU)] + cur[idx(c, rU)] + cur[idx(cR, rU)] + cur[idx(cL, r)] + cur[idx(cR, r)] + cur[idx(cL, rD)] + cur[idx(c, rD)] + cur[idx(cR, rD)];
        var i = idx(c, r);
        if (cur[i]) { if (n === 2 || n === 3) { next[i] = 1; colNext[i] = col[i]; } else { next[i] = 0; colNext[i] = 0; } }
        else if (n === 3) {
          next[i] = 1; var k = 0;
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
    var t = cur; cur = next; next = t; t = col; col = colNext; colNext = t;
  }

  function emitBox(c0, c1, r0, r1, cc) {
    for (var r = r0; r < r1; r++) { if (r < 0 || r >= rows) continue;
      for (var c = c0; c < c1; c++) { if (c < 0 || c >= cols) continue;
        if (Math.random() < EMIT_P) { var i = idx(c, r); cur[i] = 1; col[i] = cc; } } }
  }
  function emitWords() {
    for (var wi = 0; wi < words.length; wi++) {
      var w = words[wi]; if (!present(w)) continue; var b = w.box;
      emitBox(b.c0 - EMIT_MARGIN, b.c0 + b.wc + EMIT_MARGIN, b.r0 - EMIT_MARGIN, b.r0 + b.rc + EMIT_MARGIN, w.cellCol);
    }
  }
  // Las preguntas siembran QCELL: mismo tono del tema (claro en claro, oscuro en oscuro). El texto es de
  // la paleta, así que texto y células nunca coinciden.
  function emitQuestion() {   // mismas reglas de inyección que las palabras: por línea, EMIT_P + EMIT_MARGIN
    if (!ilayout || ialpha < 0.45) return;
    var lay = ilayout, top = (H - lay.totalH) / 2;
    for (var li = 0; li < lay.lines.length; li++) {
      var lw = lay.lineW[li], lx = (W - lw) / 2, ly = top + li * lay.lineH;
      emitBox(Math.floor(lx / cellW) - EMIT_MARGIN, Math.ceil((lx + lw) / cellW) + EMIT_MARGIN,
              Math.floor(ly / cellH) - EMIT_MARGIN, Math.ceil((ly + lay.size) / cellH) + EMIT_MARGIN, QCELL);
    }
  }

  function menuButtons() {
    var out = []; function push(el) { if (el) out.push(el); }
    var fm = document.getElementById("floating-menu"), fs = document.getElementById("floating-settings");
    if (fm && !fm.classList.contains("floating-hidden")) push(fm.querySelector(".menu-button"));
    if (fs && !fs.classList.contains("floating-hidden")) push(fs.querySelector(".menu-button"));
    var nb = document.getElementById("floating-nav");   // barra de navegación (siempre visible salvo menú principal)
    if (nb && !nb.classList.contains("hidden")) nb.querySelectorAll(".icon-box").forEach(push);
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
      var cc = lx / cellW, rr = ly / cellH, radc = (Math.max(br.width, br.height) / 2) / Math.min(cellW, cellH) + BTN_MARGIN;
      var c0 = Math.floor(cc - radc), c1 = Math.ceil(cc + radc), r0 = Math.floor(rr - radc), r1 = Math.ceil(rr + radc);
      for (var r = r0; r <= r1; r++) { if (r < 0 || r >= rows) continue;
        for (var c = c0; c <= c1; c++) { if (c < 0 || c >= cols) continue;
          var dx = c - cc, dy = r - rr; if (dx * dx + dy * dy > radc * radc) continue;
          if (Math.random() < BTN_EMIT_P) { var i = idx(c, r); cur[i] = 1; col[i] = MENU; } } }
    }
  }
  function bandTopRow() {
    var cr = canvas.getBoundingClientRect(), top = Infinity;
    ["floating-menu", "floating-settings"].forEach(function (id) {
      var f = document.getElementById(id); if (!f) return; var b = f.querySelector(".menu-button"); if (!b) return;
      var br = b.getBoundingClientRect(); if (!br.height) return; var ly = br.top - cr.top; if (ly < top) top = ly;
    });
    if (top === Infinity) return rows;
    return Math.max(0, Math.floor(top / cellH) - 1);
  }

  function draw() {
    ctx.clearRect(0, 0, W, H);
    var dark = document.documentElement.classList.contains("dark");
    var menuHex = dark ? "#f9f5d7" : "#32302f";       // menú: contrasta con el fondo (claro en oscuro...)
    var qcellHex = dark ? "#32302f" : "#f9f5d7";       // preguntas: mismo tono del tema (oscuro en oscuro...)
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH), r, c, i, m;
    for (r = 0; r < rows; r++) for (c = 0; c < cols; c++) {
      i = idx(c, r); m = col[i]; if (!cur[i]) continue;
      ctx.fillStyle = (m === MENU) ? menuHex : (m === QCELL) ? qcellHex : PALETTE[(m - 1) % PALETTE.length];
      ctx.fillRect(c * cellW, r * cellH, cw, ch);
    }
    if (phase === "intro") {
      if (ilayout && ialpha > 0.002) drawQuestion(ilayout, icolor, ialpha, dark ? "#fbf1c7" : "#282828");
    } else {
      // Palabras: color de texto ALEATORIO (w.hex); el contraste lo garantizan la tabla EXCLUDED (texto ≠
      // células que emite) y el contorno temático (claro en oscuro, oscuro en claro).
      var outlineColor = dark ? "#fbf1c7" : "#282828";
      ctx.textAlign = "left"; ctx.textBaseline = "alphabetic"; ctx.lineJoin = "round"; ctx.lineWidth = OUTLINE * 2;
      ctx.strokeStyle = outlineColor;
      for (var wi = 0; wi < words.length; wi++) {
        var w = words[wi]; if (!present(w)) continue;
        ctx.globalAlpha = w.alpha; ctx.font = w.font;
        var x = w.box.c0 * cellW, y = w.box.r0 * cellH + w.asc + 1;
        // Afordancia de "clickeable": la palabra hace ZOOM. Dos fuentes de hover que se suman: rhover = 3
        // palabras al azar por ciclo del acto 3 (desktop y móvil); mhover = la palabra bajo el ratón (desktop).
        var hov = w.rhover || w.mhover;
        if (hov) {
          ctx.save();
          var cx = x + w.wPx / 2, cy = y - w.asc + w.hPx / 2;
          ctx.translate(cx, cy); ctx.scale(HOVER_ZOOM, HOVER_ZOOM); ctx.translate(-cx, -cy);
        }
        ctx.strokeText(w.text, x, y);
        ctx.fillStyle = w.hex; ctx.fillText(w.text, x, y);
        if (hov) ctx.restore();
      }
      ctx.globalAlpha = 1;
    }
  }

  // ---------- Acto 1: preguntas ----------
  function wrapLines(text, maxW, size) {
    ctx.font = size + "px " + fontFam();
    var ws = text.split(" "), lines = [], line = "";
    for (var i = 0; i < ws.length; i++) {
      var test = line ? line + " " + ws[i] : ws[i];
      if (line && ctx.measureText(test).width > maxW) { lines.push(line); line = ws[i]; } else line = test;
    }
    if (line) lines.push(line); return lines;
  }
  function layoutQuestion(text) {
    var pad = Math.max(16, Math.round(W * 0.06)), maxWbox = W - 2 * pad, maxH = H - 2 * pad;
    var size = Math.round(fontPx(1) * Q_SCALE), lines, lineH;
    // Encoge la fuente hasta que quepa por ALTO y por ANCHO. El ancho importa porque una palabra larga sin
    // espacios (p. ej. "alfabeto.digital?") no se parte y, si no, se desbordaría en pantallas angostas.
    for (var it = 0; it < 12; it++) {
      lines = wrapLines(text, maxWbox, size); lineH = size * 1.18;
      ctx.font = size + "px " + fontFam();
      var maxLW = 0;
      for (var i = 0; i < lines.length; i++) { var lw = ctx.measureText(lines[i]).width; if (lw > maxLW) maxLW = lw; }
      var scale = 1;
      if (lines.length * lineH > maxH) scale = Math.min(scale, maxH / (lines.length * lineH));
      if (maxLW > maxWbox) scale = Math.min(scale, maxWbox / maxLW);
      if (scale >= 1) break;                                   // cabe por alto y por ancho
      var newSize = Math.max(10, Math.floor(size * scale * 0.98));
      if (newSize >= size) break;                              // no se puede reducir más
      size = newSize;
    }
    ctx.font = size + "px " + fontFam();
    var maxW = 0, lineW = [];
    for (var j = 0; j < lines.length; j++) { var ww = ctx.measureText(lines[j]).width; lineW.push(ww); if (ww > maxW) maxW = ww; }
    return { lines: lines, size: size, lineH: lineH, totalH: lines.length * lineH, maxW: maxW, lineW: lineW };
  }
  function drawQuestion(lay, color, alpha, outlineColor) {
    ctx.textAlign = "center"; ctx.textBaseline = "alphabetic"; ctx.lineJoin = "round"; ctx.lineWidth = OUTLINE * 2;
    ctx.font = lay.size + "px " + fontFam(); ctx.globalAlpha = alpha;
    var y = (H - lay.totalH) / 2 + lay.size * 0.82;
    for (var i = 0; i < lay.lines.length; i++) {
      ctx.strokeStyle = outlineColor; ctx.strokeText(lay.lines[i], W / 2, y);
      ctx.fillStyle = color; ctx.fillText(lay.lines[i], W / 2, y); y += lay.lineH;
    }
    ctx.globalAlpha = 1; ctx.textAlign = "left";
  }
  function startQuestion(i) { ilayout = layoutQuestion(QUESTIONS[i]); icolor = PALETTE[(Math.random() * PALETTE.length) | 0]; }   // texto: color de la paleta (células: MENU)
  function questionHold(text) { return Math.max(Q_HOLD_MIN, Math.min(Q_HOLD_MAX, Q_HOLD_BASE + text.length * Q_HOLD_PER_CHAR)); }

  function updateIntro(t) {
    var targetQ = Math.min(nav, NQ);                 // NQ => pasar a palabras
    if (istate === "in") {
      ialpha = easeInOut(Math.min(1, (t - it0) / Q_FADE));
      if (t - it0 >= Q_FADE) { istate = "hold"; it0 = t; }
    } else if (istate === "hold") {
      ialpha = 1;
      if (iq !== targetQ) { istate = "out"; it0 = t; }
    } else {
      ialpha = 1 - easeInOut(Math.min(1, (t - it0) / Q_FADE));
      if (t - it0 >= Q_FADE) {
        if (iq < targetQ) iq++; else if (iq > targetQ) iq--;
        if (iq >= NQ) { phase = "words"; iq = NQ - 1; lastFrameT = t; }   // entrar a palabras
        else { startQuestion(iq); istate = "in"; it0 = t; }
      }
    }
  }

  // ---------- Actos 2 y 3: palabras ----------
  // Cada ciclo del acto 3 resaltamos con ZOOM 3 palabras presentes al azar (rhover), excluyendo la que
  // empieza a desaparecer ese ciclo, para que se entienda que son clickeables. Corre en desktop y móvil;
  // en desktop se suma al hover del ratón (mhover).
  function assignRandomHover(excludeIdx) {
    var pool = [];
    for (var i = 0; i < words.length; i++) { words[i].rhover = false; if (i !== excludeIdx && present(words[i])) pool.push(i); }
    for (var n = 0; n < 3 && pool.length; n++) { var k = (Math.random() * pool.length) | 0; words[pool[k]].rhover = true; pool.splice(k, 1); }
  }
  function cycleWord(w, st) {                         // acto 3: aparece/desaparece; el disparo lo hace un timer global
    if (w.a3phase === "hold") { if (w.alpha < 1) w.alpha = Math.min(1, w.alpha + st); }
    else if (w.a3phase === "out") { w.alpha = Math.max(0, w.alpha - st); if (w.alpha <= 0.02) { w.box = null; reroll(w); w.a3phase = "wait"; } }
    else if (w.a3phase === "wait") { w.box = findBox(w); if (w.box) w.a3phase = "in"; }
    else { w.alpha = Math.min(1, w.alpha + st); if (w.alpha >= 1) w.a3phase = "hold"; }
  }
  function initAct3(t) {
    act3Inited = true; act3Next = t + ACT3_INTERVAL;
    for (var i = 0; i < words.length; i++) { var w = words[i]; if (!w.box) w.box = findBox(w); w.alpha = Math.max(w.alpha, 0.6); w.a3phase = "hold"; }
  }
  function updateWords(t) {
    if (nav < NQ) { phase = "intro"; iq = Math.min(nav, NQ - 1); startQuestion(iq); istate = "in"; ialpha = 0; it0 = t; act3Inited = false; autoPanelFired = false; act2EndAt = 0; resetPanel(); return; }
    var dt = Math.min(100, t - (lastFrameT || t)); lastFrameT = t;
    // Transición automática (una vez): tras revelarse las 16 palabras se programa act2EndAt; al vencer el
    // delay, la home sube. Corre en acto 2 y 3 (el delay puede vencer ya empezado el acto 3).
    if (act2EndAt && t >= act2EndAt && panel === 0) slide(1);
    if (nav >= NAV_MAX) {                             // acto 3 permanente: lento, ~1 palabra/segundo
      if (!act3Inited) initAct3(t);
      if (t >= act3Next) {                            // cada ACT3_INTERVAL: una palabra "hold" empieza a desaparecer
        var holds = [];
        for (var h = 0; h < words.length; h++) if (words[h].a3phase === "hold" && words[h].alpha > 0.9) holds.push(h);
        var outIdx = -1;
        if (holds.length) { outIdx = holds[(Math.random() * holds.length) | 0]; words[outIdx].a3phase = "out"; }
        assignRandomHover(outIdx);                     // 3 palabras con zoom por ciclo (no la que se va), desktop y móvil
        act3Next = t + ACT3_INTERVAL;
      }
      var st3 = dt / ACT3_FADE_MS;
      for (var i = 0; i < words.length; i++) cycleWord(words[i], st3);
    } else {
      act3Inited = false;
      var st = dt / FADE_MS, shownCount = nav - NQ + 1;
      for (var j = 0; j < words.length; j++) {
        var w = words[j], target = (j < shownCount) ? 1 : 0;
        w.rhover = false;                               // el zoom aleatorio es solo del acto 3, no del revelado

        if (target && !w.box) w.box = findBox(w);
        if (w.alpha < target) w.alpha = Math.min(target, w.alpha + st);
        else if (w.alpha > target) w.alpha = Math.max(target, w.alpha - st);
        if (!target && w.alpha <= 0.02 && w.box) w.box = null;
      }
      // Fin del acto 2: al revelarse la última palabra entra YA al acto 3 (escena dinámica, sin pausa
      // estática) y programa la subida de la home tras ACT2_END_DELAY (una sola vez).
      if (!autoPanelFired && act2EndAt === 0 && shownCount >= NW) {
        var allIn = true;
        for (var m = 0; m < words.length; m++) if (words[m].alpha < 0.95) { allIn = false; break; }
        if (allIn) { act2EndAt = t + ACT2_END_DELAY; nav = NAV_MAX; }
      }
    }
  }

  // ---------- Medición / colocación de palabras (tamaño H4) ----------
  function measureWord(w) {
    var lvl = isDesktop ? 4 : 3;                      // palabras: H4 en desktop, H3 en móvil (un nivel más)
    w.font = fontPx(lvl) + "px " + fontFam(); ctx.font = w.font;
    var mt = ctx.measureText(w.text), px = fontPx(lvl);
    w.asc = mt.actualBoundingBoxAscent || px * 0.8; var desc = mt.actualBoundingBoxDescent || px * 0.25;
    w.wPx = Math.ceil(mt.width); w.hPx = Math.ceil(w.asc + desc);
    w.wc = Math.max(1, Math.ceil(w.wPx / cellW)); w.rc = Math.max(1, Math.ceil(w.hPx / cellH));
  }
  function measureAll() { for (var i = 0; i < words.length; i++) measureWord(words[i]); }
  function boxOverlap(a, b, m) { return a.c0 < b.c0 + b.wc + m && a.c0 + a.wc + m > b.c0 && a.r0 < b.r0 + b.rc + m && a.r0 + a.rc + m > b.r0; }
  function findBox(w) {
    // Borde invisible: las palabras no se colocan pegadas a los bordes (izq/der/arriba). El borde INFERIOR
    // no lleva margen (se respeta la banda del menú vía bandTopRow).
    var playRows = Math.min(rows, bandTopRow());
    var minC = EDGE_CELLS, maxC = Math.max(minC, cols - w.wc - EDGE_CELLS);
    var minR = EDGE_CELLS, maxR = Math.max(minR, playRows - w.rc);
    for (var a = 0; a < 60; a++) {
      var box = { c0: minC + ((Math.random() * (maxC - minC + 1)) | 0), r0: minR + ((Math.random() * (maxR - minR + 1)) | 0), wc: w.wc, rc: w.rc };
      var clash = false;
      for (var j = 0; j < words.length; j++) { var o = words[j]; if (o === w || !o.box) continue; if (boxOverlap(box, o.box, 1)) { clash = true; break; } }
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
  // Rehace las medidas con la fuente actual (al activar/desactivar la lectura accesible): las métricas de
  // OpenDyslexic difieren. NO soltamos las cajas (eso ocultaría las palabras ya visibles y solo las nuevas
  // reaparecerían con la fuente nueva); actualizamos el tamaño de cada caja EN SU SITIO, ajustándola para
  // que siga en pantalla, y solo rebuscamos si de plano ya no cabe. Así se repintan TODAS en cada cambio.
  function relayout() {
    if (!built) return;
    measureAll();
    var playRows = Math.min(rows, bandTopRow());
    for (var i = 0; i < words.length; i++) {
      var w = words[i], b = w.box;
      if (b) {
        b.wc = w.wc; b.rc = w.rc;
        b.c0 = Math.max(0, Math.min(b.c0, cols - w.wc));
        b.r0 = Math.max(0, Math.min(b.r0, playRows - w.rc));
        if (b.c0 + b.wc > cols || b.r0 + b.rc > playRows) w.box = findBox(w);   // no cabe ni ajustada
      } else if (reduceMotion) {
        w.box = findBox(w);
      }
    }
    if (phase === "intro" && ilayout) ilayout = layoutQuestion(QUESTIONS[iq]);
    draw();
  }

  function buildWords() {
    words = WORDS.map(function (text) { return { text: text, alpha: 0, box: null }; });
    measureAll();
    for (var i = 0; i < words.length; i++) reroll(words[i]);
    if (reduceMotion) {                              // sin recorrido: todas visibles (acto 2 completo)
      phase = "words"; nav = NAV_MAX - 1;
      for (var j = 0; j < words.length; j++) { words[j].alpha = 1; words[j].box = findBox(words[j]); }
    } else {
      nav = 0; phase = "intro"; iq = 0; istate = "in"; ialpha = 0; it0 = now(); startQuestion(0);
      scheduleAuto(it0);
    }
    built = true;
  }

  // ---------- Navegación (auto + manual, adelante/atrás) ----------
  function scheduleAuto(t) {
    if (nav >= NAV_MAX) { autoAt = Infinity; return; }
    if (nav < NQ) autoAt = t + 2 * Q_FADE + questionHold(QUESTIONS[Math.min(nav, NQ - 1)]);
    else autoAt = t + REVEAL_MS;
  }
  function uiOpen() {
    var em = document.getElementById("expanded-menu"), es = document.getElementById("expanded-settings");
    if ((em && em.classList.contains("active")) || (es && es.classList.contains("active"))) return true;
    var sd = document.getElementById("hextra-search-dialog");
    return !!(sd && sd.getClientRects().length);
  }
  function interact(dir, force) {
    if (!force && uiOpen()) return;   // force: los botones del menú navegan aunque el menú esté abierto
    var t = now();   // sin throttle propio: la cadencia la fijan el gesto de rueda (1 por tap) y el fast-forward
    if (dir < 0) {
      // Atrás, por tramos (no palabra por palabra):
      if (nav >= NAV_MAX) {                 // acto 3 -> REINICIA el acto 2 (todas las palabras desaparecen a la
        nav = NQ; phase = "words";          // vez y la revelación vuelve a empezar desde la primera)
        for (var i = 0; i < words.length; i++) { words[i].alpha = 0; words[i].box = null; reroll(words[i]); }
        lastFrameT = t; scheduleAuto(t); return;
      }
      if (nav >= NQ) {                      // acto 2 -> directamente al PRIMER frame del acto 1 (primera frase)
        for (var j = 0; j < words.length; j++) { words[j].alpha = 0; words[j].box = null; }
        nav = 0; scheduleAuto(t); return;
      }
      nav = Math.max(0, nav - 1); scheduleAuto(t); return;   // dentro del acto 1 -> frase anterior
    }
    nav = Math.min(NAV_MAX, nav + 1);   // adelante: un paso
    scheduleAuto(t);
  }
  // Portada: 0 = animación a pantalla completa, 1 = home. La animación (canvas) NO desaparece: es
  // SIEMPRE el fondo. En la home reaparece el header (body.home-open), el marco se encoge para caber
  // bajo el header (la animación "se ajusta" al tamaño de la home) y encima aparece la capa de la
  // home (80% transparente). Al volver a la animación, el header se esconde y la animación crece a
  // pantalla completa; header y home quedan ocultos detrás. Todo lo controla la clase body.home-open.
  function applyPanelState() {
    document.body.classList.toggle("home-open", panel === 1);
    if (panel === 1) { autoPanelFired = true; act2EndAt = 0; }      // mostrada una vez: consume el auto
  }
  function slide(dir) { panel = panel === 0 ? 1 : 0; applyPanelState(); }   // alterna animación <-> home
  function resetPanel() { panel = 0; applyPanelState(); }

  // Botón central del menú de navegación: 3 glifos según el CAPÍTULO ACTUAL (acto 1 / palabras-acto 3 /
  // home). El glifo se mantiene sincronizado con el estado real (auto, flechas, clic, lo que sea) vía
  // syncCenterGlyph() en el bucle. Clic = salta al siguiente capítulo.
  var CENTER_GLYPHS = [String.fromCodePoint(0xF0ED5), String.fromCodePoint(0xEDA7), String.fromCodePoint(0xF13B7)];
  var centerBtn = document.querySelector("[data-nav-center]");
  var centerIcon = centerBtn ? centerBtn.querySelector(".icon") : null;
  var shownChapter = -1;
  function currentChapter() { if (panel === 1) return 2; if (nav < NQ) return 0; return 1; }
  function setCenterGlyph(c) {
    if (!centerIcon) return;
    centerIcon.textContent = CENTER_GLYPHS[c];
    if (window.__centerGlyph) window.__centerGlyph(centerIcon);   // re-centrar el glifo (menu.js)
    if (window.__repaintGlyph) window.__repaintGlyph(centerIcon); // limpiar el "fantasma" que el translateX deja en iOS
  }
  function syncCenterGlyph() { var c = currentChapter(); if (c !== shownChapter) { shownChapter = c; setCenterGlyph(c); } }
  function jumpChapter(c) {
    var t = now();
    if (c === 0) {                                       // inicio del acto 1 (primera pregunta)
      resetPanel(); autoPanelFired = false; act2EndAt = 0;
      nav = 0; phase = "intro"; iq = 0; istate = "in"; ialpha = 0; it0 = t; startQuestion(0); scheduleAuto(t);
    } else if (c === 1) {                                // acto 3: palabras reveladas, escena DINÁMICA (cíclica), pantalla completa
      resetPanel(); autoPanelFired = true; act2EndAt = 0;
      phase = "words"; nav = NAV_MAX; act3Inited = false; lastFrameT = t; scheduleAuto(t);
      for (var i = 0; i < words.length; i++) { words[i].alpha = 1; if (!words[i].box) words[i].box = findBox(words[i]); }
    } else {                                             // home (acto 3 por detrás)
      phase = "words"; nav = NAV_MAX; act3Inited = false; autoPanelFired = true; act2EndAt = 0;
      if (panel !== 1) slide(1);
    }
  }
  function centerJump() { jumpChapter((currentChapter() + 1) % 3); }
  // ¿Hay una palabra visible (acto 2/3) bajo este punto de la pantalla? Devuelve la palabra o null.
  function hitWord(clientX, clientY) {
    if (phase !== "words") return null;
    var cr = canvas.getBoundingClientRect(), x = clientX - cr.left, y = clientY - cr.top;
    for (var i = 0; i < words.length; i++) {
      var w = words[i]; if (!present(w)) continue; var b = w.box;
      if (x >= b.c0 * cellW && x <= (b.c0 + b.wc) * cellW && y >= b.r0 * cellH && y <= (b.r0 + b.rc) * cellH) return w;
    }
    return null;
  }
  // Abre el cuadro de búsqueda con el término ya escrito y dispara la búsqueda (carga resultados del KB).
  var wordSearchOpening = false;
  function openSearch(term) {
    var dialog = document.getElementById("hextra-search-dialog"); if (!dialog) return;
    var input = dialog.querySelector(".hextra-search-input");
    // Buscador abierto desde una palabra: a pantalla completa (menos el menú) y SIN teclado en móvil. El
    // inputmode y la clase se fijan ANTES de abrir, para que el autofocus de showModal no despliegue teclado.
    dialog.classList.add("word-search");
    if (input) input.setAttribute("inputmode", "none");
    wordSearchOpening = true;                          // avisa al listener de la lupa que NO borre el término
    var openBtn = document.querySelector("[data-search-open]");
    if (openBtn) openBtn.click();                     // reusa la lógica de apertura de search-dialog.js
    else if (dialog.showModal && !dialog.open) { try { dialog.showModal(); } catch (e) {} }
    wordSearchOpening = false;
    if (!input) return;
    input.value = term;
    input.dispatchEvent(new Event("input", { bubbles: true }));   // runSearch -> resultados
  }
  // Buscador normal (lupa del menú del corazón): empieza SIEMPRE vacío, para escribir desde cero. (life.js
  // corre antes que search-dialog.js, así que este listener limpia el input antes de que se muestre.)
  (function () {
    var ob = document.querySelector("[data-search-open]"); if (!ob) return;
    ob.addEventListener("click", function () {
      if (wordSearchOpening) return;                  // abierto desde una palabra: conserva su término
      var sd = document.getElementById("hextra-search-dialog");
      var inp = sd && sd.querySelector(".hextra-search-input");
      if (inp) { inp.value = ""; inp.dispatchEvent(new Event("input", { bubbles: true })); }
    });
  })();
  // Al cerrar, quita el modo "palabra" para que el buscador normal (lupa) vuelva a su tamaño y teclado.
  (function () {
    var sd = document.getElementById("hextra-search-dialog"); if (!sd) return;
    sd.addEventListener("close", function () {
      sd.classList.remove("word-search");
      var inp = sd.querySelector(".hextra-search-input"); if (inp) inp.removeAttribute("inputmode");
    });
  })();

  // Hover de ratón en desktop: se RECALCULA cada frame (como el hover de móvil) a partir de la última
  // posición del ratón, para que el zoom esté puesto en el mismo momento que se dibuja (y siga a las
  // palabras del acto 3 aunque ciclen). El zoom aleatorio por ciclo (rhover) lo pone assignRandomHover.
  function updateHover() {
    if (!isDesktop) return;
    // Solo con la animación a pantalla completa (panel 0). Como fondo de home no es clickeable: sin hover
    // de ratón (ni zoom ni cursor de mano).
    if (panel !== 0 || phase !== "words" || mouseX < 0) {
      for (var k = 0; k < words.length; k++) words[k].mhover = false;
      if (canvas.style.cursor) canvas.style.cursor = "";
      return;
    }
    var w = hitWord(mouseX, mouseY);
    for (var i = 0; i < words.length; i++) words[i].mhover = false;
    if (w) w.mhover = true;
    canvas.style.cursor = w ? "pointer" : "";
  }

  // ---------- Bucle ----------
  function frame(t) {
    requestAnimationFrame(frame);
    if (reduceMotion) return;
    if (built && nav < NAV_MAX && t >= autoAt) { nav++; scheduleAuto(t); }   // auto siempre busca el acto 3
    if (t - lastStep >= STEP_MS) {
      step(); maybeInject();
      if (phase === "intro") emitQuestion(); else emitWords();
      emitButtons();
      lastStep = t; stepCount++;
    }
    if (phase === "intro") { if (built) updateIntro(t); }
    else updateWords(t);
    if (built) { updateHover(); syncCenterGlyph(); }   // hover de ratón + glifo del botón central, antes de dibujar
    draw();
  }

  function setup() {
    if (started) return; started = true;
    var done = function () { buildWords(); if (reduceMotion) { emitWords(); emitButtons(); draw(); } };
    if (document.fonts && document.fonts.load) {
      // Carga la fuente activa antes de medir (si la lectura accesible ya viene activada, mide con
      // OpenDyslexic y no con la de respaldo). Pide ambas por si el modo cambia enseguida.
      var dys = document.documentElement.classList.contains("opendyslexic");
      var need = dys ? ['32px "OpenDyslexic"', '32px ' + FONT_BASE] : ['32px ' + FONT_BASE];
      Promise.all(need.map(function (f) { return document.fonts.load(f).catch(function () {}); })).then(done, done);
    } else done();
  }

  resize();
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(setup);
  else setup();
  setTimeout(setup, 1200);

  // Lectura accesible: menu.js alterna html.opendyslexic al pulsar el botón de ajustes. Cuando cambia,
  // reconstruimos las medidas con la nueva fuente (asegurando que OpenDyslexic ya esté cargada antes de
  // medir, para no calcular con la fuente de respaldo). Vale también con prefers-reduced-motion.
  var dyslexic = document.documentElement.classList.contains("opendyslexic");
  var classObserver = new MutationObserver(function () {
    var d = document.documentElement.classList.contains("opendyslexic");
    if (d === dyslexic) return;                        // ignora otros cambios de clase (p. ej. .dark)
    dyslexic = d;
    if (d && document.fonts && document.fonts.load) document.fonts.load('32px "OpenDyslexic"').then(relayout, relayout);
    else relayout();
  });
  classObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });

  if (!reduceMotion) {
    requestAnimationFrame(frame);
    var lastTouch = 0, MENUSEL = ".header, #floating-menu, #floating-settings, #floating-nav, #expanded-menu-container, #expanded-settings-container, #hextra-search-dialog";

    // nav2 = un paso. En la animación navega los actos; en el acto 3, "abajo" pasa a la home
    // (carrusel); en la home, cualquier sentido sigue el ciclo. Lo usan rueda, flechas, touch,
    // los botones del menú y el fast-forward.
    function nav2(down, force) {
      if (panel === 1) { slide(down ? 1 : -1); return; }
      if (down) { if (nav >= NAV_MAX) slide(1); else interact(1, force); } else interact(-1, force);
    }

    // Fast-forward: mantener (flecha en desktop; mitad izq/der en móvil) avanza en bucle. Un toque/pulsación
    // corta da un solo paso; a partir de FF_HOLD_DELAY mantenido, empieza el avance rápido.
    var ffTimer = null, ffHoldTimer = null;
    function ffStop() {
      if (ffTimer) { clearInterval(ffTimer); ffTimer = null; }
      if (ffHoldTimer) { clearTimeout(ffHoldTimer); ffHoldTimer = null; }
    }
    function ffStart(down) { ffStop(); ffTimer = setInterval(function () { if (!uiOpen()) nav2(down); }, FF_INTERVAL); }
    function ffSchedule(down) { ffHoldTimer = setTimeout(function () { ffHoldTimer = null; ffStart(down); }, FF_HOLD_DELAY); }
    window.addEventListener("blur", ffStop);

    // Botones del menú: izquierda = un paso atrás, derecha = un paso adelante (misma función que nav2).
    var navBackBtn = document.querySelector("[data-nav-back]"), navFwdBtn = document.querySelector("[data-nav-forward]");
    if (navBackBtn) navBackBtn.addEventListener("click", function () { nav2(false, true); });
    if (navFwdBtn) navFwdBtn.addEventListener("click", function () { nav2(true, true); });

    // Botón CENTRAL: salta al siguiente capítulo (acto 1 -> acto 3 -> home -> ...). Su glifo lo
    // sincroniza el bucle (syncCenterGlyph), así que refleja el estado aunque se navegue de otra forma.
    if (centerBtn) centerBtn.addEventListener("click", centerJump);

    // Clic/tap en una palabra -> abre el buscador con esa palabra. Solo cuando la animación es la pantalla
    // (panel 0); como fondo de home (panel 1) las palabras NO son clickeables.
    document.addEventListener("click", function (e) {
      if (now() - lastTouch < 600) return;             // en móvil ya lo gestionó touchend
      if (uiOpen()) return;                            // con un menú/diálogo abierto, el clic solo lo cierra
      if (panel !== 0) return;                         // detrás de home la animación es solo decorativa
      if (e.target && e.target.closest && e.target.closest(MENUSEL)) return;
      var w = hitWord(e.clientX, e.clientY); if (w) openSearch(searchTerm(w));
    });
    // Desktop: solo guardamos la posición del ratón; el hover (zoom + cursor) lo recalcula updateHover()
    // cada frame, sincronizado con el dibujo (así el zoom sí se aplica y sigue a las palabras del acto 3).
    document.addEventListener("mousemove", function (e) { mouseX = e.clientX; mouseY = e.clientY; });
    // Desktop: la RUEDA avanza PASO A PASO, calibrada a 1 por gesto de scroll (se rearma tras una pausa).
    var wheelLock = false, wheelTimer = null;
    window.addEventListener("wheel", function (e) {
      if (uiOpen()) return; e.preventDefault();
      if (wheelTimer) clearTimeout(wheelTimer);
      wheelTimer = setTimeout(function () { wheelLock = false; }, WHEEL_GAP);
      if (wheelLock) return;
      wheelLock = true; nav2(e.deltaY > 0);
    }, { passive: false });
    // Desktop: FLECHAS. Derecha/abajo = adelante; izquierda/arriba = atrás. Pulsación corta = un paso;
    // mantenidas -> fast-forward.
    function isNavKey(k) { return k === "ArrowDown" || k === "ArrowUp" || k === "ArrowLeft" || k === "ArrowRight"; }
    document.addEventListener("keydown", function (e) {
      if (!isNavKey(e.key)) return; if (uiOpen()) return;
      e.preventDefault(); if (e.repeat) return;        // el auto-repeat del SO no; usamos nuestro propio FF
      var down = (e.key === "ArrowDown" || e.key === "ArrowRight");
      nav2(down); ffSchedule(down);
    });
    document.addEventListener("keyup", function (e) { if (isNavKey(e.key)) ffStop(); });

    // Móvil: swipe vertical cambia de sección (carrusel); tap en palabra -> buscador; tap izq/der -> un paso;
    // MANTENER en la mitad izquierda (atrás) o derecha (adelante) -> fast-forward.
    var tS = null, tMoved = false, tUiOpen = false;
    document.addEventListener("touchstart", function (e) {
      var tc = e.touches[0]; if (!tc) { tS = null; return; }
      tS = { x: tc.clientX, y: tc.clientY }; tMoved = false;
      tUiOpen = uiOpen();   // si hay un menú/diálogo abierto, este toque solo lo cierra (menu.js); no navegamos
      if (tUiOpen) return;
      if (e.target && e.target.closest && e.target.closest(MENUSEL)) return;   // sobre el menú/header: no FF
      if (phase === "words") return;   // a partir del acto 2: sin avance por mitades izq/der (solo palabras, swipe y botones)
      ffSchedule(tc.clientX >= window.innerWidth / 2);   // derecha = adelante; izquierda = atrás
    }, { passive: true });
    document.addEventListener("touchmove", function (e) {
      if (!tS) return; var tc = e.touches[0]; if (!tc) return;
      if (Math.abs(tc.clientX - tS.x) > 20 || Math.abs(tc.clientY - tS.y) > 20) {
        tMoved = true; if (ffHoldTimer) { clearTimeout(ffHoldTimer); ffHoldTimer = null; }   // es swipe, no mantener
      }
    }, { passive: true });
    document.addEventListener("touchend", function (e) {
      var wasFF = ffTimer != null; ffStop();            // fin del toque: detén el fast-forward
      var ts = tS; tS = null; var tc = e.changedTouches && e.changedTouches[0];
      if (wasFF) return;                                // ya avanzamos en FF: sin paso único extra
      if (tUiOpen) return;                              // había un menú abierto: el toque solo lo cerró
      if (!ts || !tc) return;
      var dx = tc.clientX - ts.x, dy = tc.clientY - ts.y;
      if (Math.abs(dy) > 45 && Math.abs(dy) > Math.abs(dx)) {   // swipe vertical -> sección (carrusel)
        if (e.cancelable) e.preventDefault();
        if (dy > 0) slide(1); else slide(-1);           // abajo = siguiente; arriba = anterior
        return;
      }
      if (Math.abs(dx) > 30 || Math.abs(dy) > 30) return;   // otro movimiento: ignorar
      if (e.target && e.target.closest && e.target.closest(MENUSEL)) return;
      // Tap que gestionamos nosotros: cancelamos el click sintético que el navegador emite tras el touchend
      // (si no, cae sobre el fondo del diálogo modal y lo cierra, abriendo y cerrando buscador y teclado).
      if (e.cancelable) e.preventDefault();
      lastTouch = now();
      if (panel !== 0) return;                           // detrás de home la animación es solo decorativa (ni búsqueda ni nav)
      var w = hitWord(tc.clientX, tc.clientY);
      if (w) { openSearch(searchTerm(w)); return; }     // tap en palabra (acto 2/3) -> búsqueda
      if (phase === "words") return;   // a partir del acto 2: el tap en vacío izq/der no navega (solo palabras y botones)
      interact(ts.x < window.innerWidth / 2 ? -1 : 1);  // acto 1: tap izquierda (atrás) / derecha (adelante)
    }, { passive: false });
  }
  var rtimer;
  function onResize() { clearTimeout(rtimer); rtimer = setTimeout(resize, 120); }
  if (window.ResizeObserver) new ResizeObserver(onResize).observe(host);
})();
