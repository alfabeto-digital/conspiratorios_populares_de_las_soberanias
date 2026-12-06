// Portada: juego de la vida de Conway corriendo de forma CONTINUA como fondo vivo. El TEXTO se forma
// con las propias células de la simulación: cada palabra se rasteriza a la rejilla de células y el
// CONTORNO de cada glifo se fija como células vivas del color de su nivel H (dibujadas huecas, solo
// borde). El interior del glifo queda VACÍO (sin células) y el caldo vive solo FUERA de la letra; las
// reglas de Conway no se tocan (solo se fija el trazo y se vacía el interior tras cada paso). Las palabras
// aparecen en posiciones aleatorias sin solaparse ni cortarse, y reaparecen con un fundido en otra
// posición cada cierto tiempo. Respeta prefers-reduced-motion (un fotograma estático).
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement; // #landing-animation
  var ctx = canvas.getContext("2d");               // alpha por defecto: canvas transparente
  if (!ctx) return;

  // Palabras y su nivel de encabezado (color del borde + fuente + tamaño en células).
  var WORDS = [
    { text: "alfabeto.digital", level: 1 },
    { text: "midu", level: 2 },
    { text: "soberanías", level: 3 },
    { text: "gobernanzas", level: 3 }
  ];
  var LEVELS = {
    1: { hex: "#d65d0e", fam: '"DepartureMono Nerd Font", monospace' },   // H1 peach (nombre: fuente de título)
    2: { hex: "#66981a", fam: '"ShureTechMono Nerd Font", monospace' },   // H2 teal (fuente del cuerpo)
    3: { hex: "#d79921", fam: '"ShureTechMono Nerd Font", monospace' }    // H3 yellow (fuente del cuerpo)
  };

  // Paleta de acentos gruvbox (caldo diverso). Incluye los acentos H para los índices de color.
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286", "#1a8598",
                 "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];

  var reduceMotion = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var dpr = Math.max(1, Math.min(window.devicePixelRatio || 1, 2));
  var CELL = 8;                                     // px CSS objetivo por célula
  var GLYPH_CELLS = 11;                             // alto del glifo en células (igual para todas: tamaño H1)
  var STEP_MS = 90;                                 // cadencia del paso de Conway
  var HALO_P = 0.35, HALO_D = 3;                    // densidad y radio (células ~24px) del halo H+1 alrededor del trazo
  var FADE_MS = 900, HOLD_MS = 7000, HOLD_JITTER = 4000, WORD_STAGGER = 600;

  var W, H, cols, rows, N, cellW, cellH;
  var cur, next, col, colNext, role;               // role: 1 = célula de una letra (saltar caldo)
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
    var nc = Math.max(8, Math.floor(w / CELL)), nr = Math.max(8, Math.floor(h / CELL));
    cellW = w / nc; cellH = h / nr;
    if (cur && nc === cols && nr === rows) { draw(); return; }  // misma grilla: solo re-pintar
    cols = nc; rows = nr; N = cols * rows;
    cur = new Uint8Array(N); next = new Uint8Array(N);
    col = new Uint8Array(N); colNext = new Uint8Array(N); role = new Uint8Array(N);
    seed();
    if (built) placeAll();                          // reubicar las palabras en la nueva rejilla
    buildRole(); pinWords(); draw();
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

  // Fija las palabras presentes en la simulación: el trazo son células vivas (color H) y el interior
  // queda vacío. (No cambia las reglas; es una condición que imponemos tras el paso.)
  function pinWords() {
    for (var wi = 0; wi < words.length; wi++) {
      var w = words[wi]; if (!present(w)) continue;
      var tz = w.trazo, em = w.empty, c, r, i, m;
      for (m = 0; m < tz.length; m += 2) {
        c = w.box.c0 + tz[m]; r = w.box.r0 + tz[m + 1];
        if (c >= 0 && r >= 0 && c < cols && r < rows) { i = idx(c, r); cur[i] = 1; col[i] = w.ci; }
      }
      for (m = 0; m < em.length; m += 2) {
        c = w.box.c0 + em[m]; r = w.box.r0 + em[m + 1];
        if (c >= 0 && r >= 0 && c < cols && r < rows) { i = idx(c, r); cur[i] = 0; col[i] = 0; }
      }
    }
  }

  // role: marca las células de las letras presentes (trazo + vacío) para que el caldo no se dibuje ahí.
  function buildRole() {
    role.fill(0);
    for (var wi = 0; wi < words.length; wi++) {
      var w = words[wi]; if (!present(w)) continue;
      var tz = w.trazo, em = w.empty, c, r, m;
      for (m = 0; m < tz.length; m += 2) { c = w.box.c0 + tz[m]; r = w.box.r0 + tz[m + 1]; if (c >= 0 && r >= 0 && c < cols && r < rows) role[idx(c, r)] = 1; }
      for (m = 0; m < em.length; m += 2) { c = w.box.c0 + em[m]; r = w.box.r0 + em[m + 1]; if (c >= 0 && r >= 0 && c < cols && r < rows) role[idx(c, r)] = 1; }
    }
  }

  // Halo por palabra: siembra caldo del color H+1 alrededor del trazo, para contrastar con la letra.
  function haloWords() {
    for (var wi = 0; wi < words.length; wi++) {
      var w = words[wi]; if (!present(w) || !w.halo) continue;
      var h = w.halo, m, c, r, i;
      for (m = 0; m < h.length; m += 2) {
        c = w.box.c0 + h[m]; r = w.box.r0 + h[m + 1];
        if (c < 0 || r < 0 || c >= cols || r >= rows) continue;
        i = idx(c, r);
        if (role[i]) continue;                        // no pisar la región de una letra
        if (Math.random() < HALO_P) { cur[i] = 1; col[i] = w.ci1; }
      }
    }
  }

  function draw() {
    ctx.clearRect(0, 0, W, H);                      // transparente: deja ver el panel temático detrás
    var cw = Math.ceil(cellW), ch = Math.ceil(cellH), r, c, i;
    for (r = 0; r < rows; r++) {                    // caldo (células rellenas), saltando las letras
      for (c = 0; c < cols; c++) {
        i = idx(c, r);
        if (!cur[i] || role[i]) continue;
        ctx.fillStyle = PALETTE[(col[i] - 1) % PALETTE.length];
        ctx.fillRect(c * cellW, r * cellH, cw, ch);
      }
    }
    // Letras: (1) carvar un margen sin caldo, (2) outline de 3px del color contrario al tema, (3) relleno H.
    var OUTLINE = 3, wi, w, tz, m, cc, rr;
    var outlineColor = document.documentElement.classList.contains("dark") ? "#fbf1c7" : "#282828";
    for (wi = 0; wi < words.length; wi++) {         // 1) sin caldo en el borde (3px)
      w = words[wi]; if (!present(w)) continue;
      tz = w.trazo;
      for (m = 0; m < tz.length; m += 2) {
        cc = w.box.c0 + tz[m]; rr = w.box.r0 + tz[m + 1];
        if (cc < 0 || rr < 0 || cc >= cols || rr >= rows) continue;
        ctx.clearRect(cc * cellW - OUTLINE, rr * cellH - OUTLINE, cellW + 2 * OUTLINE, cellH + 2 * OUTLINE);
      }
    }
    for (wi = 0; wi < words.length; wi++) {         // 2) outline (negro en claro, claro en oscuro)
      w = words[wi]; if (!present(w)) continue;
      ctx.globalAlpha = w.alpha; ctx.fillStyle = outlineColor;
      tz = w.trazo;
      for (m = 0; m < tz.length; m += 2) {
        cc = w.box.c0 + tz[m]; rr = w.box.r0 + tz[m + 1];
        if (cc < 0 || rr < 0 || cc >= cols || rr >= rows) continue;
        ctx.fillRect(cc * cellW - OUTLINE, rr * cellH - OUTLINE, cw + 2 * OUTLINE, ch + 2 * OUTLINE);
      }
    }
    for (wi = 0; wi < words.length; wi++) {         // 3) relleno del color H
      w = words[wi]; if (!present(w)) continue;
      ctx.globalAlpha = w.alpha; ctx.fillStyle = w.hex;
      tz = w.trazo;
      for (m = 0; m < tz.length; m += 2) {
        cc = w.box.c0 + tz[m]; rr = w.box.r0 + tz[m + 1];
        if (cc < 0 || rr < 0 || cc >= cols || rr >= rows) continue;
        ctx.fillRect(cc * cellW, rr * cellH, cw, ch);
      }
    }
    ctx.globalAlpha = 1;
  }

  // ---------- Rasterizar cada palabra a células y clasificar (trazo / vacío / libre) ----------
  function rasterize(w) {
    var lv = LEVELS[w.level], px = GLYPH_CELLS * CELL;
    var off = document.createElement("canvas"), octx = off.getContext("2d");
    octx.font = px + "px " + lv.fam;
    var mt = octx.measureText(w.text);
    var asc = mt.actualBoundingBoxAscent || px * 0.8, desc = mt.actualBoundingBoxDescent || px * 0.25;
    var wPx = Math.max(1, Math.ceil(mt.width)) + 2, hPx = Math.max(1, Math.ceil(asc + desc)) + 2;
    off.width = wPx; off.height = hPx;
    octx.font = px + "px " + lv.fam; octx.textBaseline = "alphabetic"; octx.fillStyle = "#fff";
    octx.fillText(w.text, 1, 1 + asc);
    var img = octx.getImageData(0, 0, wPx, hPx).data;
    var wc = Math.max(1, Math.round(wPx / CELL)), rc = Math.max(1, Math.round(hPx / CELL));
    var ink = new Uint8Array(wc * rc), cc, rr, x, y;
    for (rr = 0; rr < rc; rr++) for (cc = 0; cc < wc; cc++) {
      var x0 = Math.floor(cc * wPx / wc), x1 = Math.floor((cc + 1) * wPx / wc);
      var y0 = Math.floor(rr * hPx / rc), y1 = Math.floor((rr + 1) * hPx / rc), sum = 0, cnt = 0;
      for (y = y0; y < y1; y++) for (x = x0; x < x1; x++) { sum += img[(y * wPx + x) * 4 + 3]; cnt++; }
      ink[rr * wc + cc] = (cnt && sum / cnt > 60) ? 1 : 0;
    }
    function inkAt(c2, r2) { return (c2 < 0 || r2 < 0 || c2 >= wc || r2 >= rc) ? 0 : ink[r2 * wc + c2]; }
    // Flood fill del exterior (células sin tinta alcanzables desde el borde).
    var ext = new Uint8Array(wc * rc), st = [];
    function tryPush(c2, r2) { if (c2 < 0 || r2 < 0 || c2 >= wc || r2 >= rc) return; var i2 = r2 * wc + c2; if (ink[i2] || ext[i2]) return; ext[i2] = 1; st.push(i2); }
    for (cc = 0; cc < wc; cc++) { tryPush(cc, 0); tryPush(cc, rc - 1); }
    for (rr = 0; rr < rc; rr++) { tryPush(0, rr); tryPush(wc - 1, rr); }
    while (st.length) { var p = st.pop(), c3 = p % wc, r3 = (p / wc) | 0; tryPush(c3 - 1, r3); tryPush(c3 + 1, r3); tryPush(c3, r3 - 1); tryPush(c3, r3 + 1); }
    var trazo = [], empty = [];
    for (rr = 0; rr < rc; rr++) for (cc = 0; cc < wc; cc++) {
      var i3 = rr * wc + cc;
      if (ink[i3]) {
        if (!inkAt(cc - 1, rr) || !inkAt(cc + 1, rr) || !inkAt(cc, rr - 1) || !inkAt(cc, rr + 1)) { trazo.push(cc, rr); }
        else { empty.push(cc, rr); }               // tinta interior (grosor del trazo) -> vacío
      } else if (!ext[i3]) { empty.push(cc, rr); }  // hueco encerrado (contador) -> vacío
    }
    // Halo: aura de células alrededor del trazo (contraste H+1), fuera de la región de la letra.
    function isLetter(c2, r2) { if (c2 < 0 || r2 < 0 || c2 >= wc || r2 >= rc) return false; var ii = r2 * wc + c2; return ink[ii] || !ext[ii]; }
    var halo = [], seen = {}, m2, dr2, dc2;
    for (m2 = 0; m2 < trazo.length; m2 += 2) {
      for (dr2 = -HALO_D; dr2 <= HALO_D; dr2++) for (dc2 = -HALO_D; dc2 <= HALO_D; dc2++) {
        if (Math.abs(dc2) + Math.abs(dr2) > HALO_D) continue;
        var hc = trazo[m2] + dc2, hr = trazo[m2 + 1] + dr2;
        if (isLetter(hc, hr)) continue;
        var key = hc + "," + hr; if (seen[key]) continue; seen[key] = 1;
        halo.push(hc, hr);
      }
    }
    w.wc = wc; w.rc = rc; w.trazo = trazo; w.empty = empty; w.halo = halo;
  }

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
      var lv = LEVELS[def.level], ci = PALETTE.indexOf(lv.hex) + 1;
      var ciSafe = ci || randColor();
      var w = { text: def.text, level: def.level, hex: lv.hex, ci: ciSafe,
                ci1: (ciSafe % PALETTE.length) + 1, alpha: 0 };   // ci1 = color H+1 para el halo
      rasterize(w);
      return w;
    });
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
    buildRole();
    if (t - lastStep >= STEP_MS) { step(); maybeInject(); pinWords(); haloWords(); lastStep = t; stepCount++; }
    draw();
  }

  function setup() {
    if (built) return;
    buildWords();
    pinWords();
    if (reduceMotion) { buildRole(); haloWords(); draw(); }
  }

  resize();
  // Rasterizar cuando las fuentes estén listas (si no, measureText usa una fuente de respaldo).
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(setup);
  else setup();
  setTimeout(setup, 1200);                          // respaldo por si fonts.ready no resuelve

  if (!reduceMotion) requestAnimationFrame(frame);
  if (window.ResizeObserver) new ResizeObserver(resize).observe(host);
})();
