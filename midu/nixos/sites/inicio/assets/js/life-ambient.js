// Fondo ambiental: Conway's Game of Life en células de color, sin preguntas/palabras/navegación
// (variante ligera de life.js del sitio main). Dibuja en #life-canvas, mide su contenedor.
(function () {
  var canvas = document.getElementById("life-canvas");
  if (!canvas) return;
  var host = canvas.parentElement;
  var ctx = canvas.getContext("2d");
  if (!ctx) return;

  var CELL = 8, STEP_MS = 560, ALPHA = 0.55;
  var PALETTE = ["#d79921", "#66981a", "#458588", "#cc311d", "#cc241d", "#b16286",
                 "#1a8598", "#af3a03", "#98971a", "#1a984c", "#b16276", "#926faf", "#d65d0e"];
  var dpr = Math.max(1, window.devicePixelRatio || 1);
  var reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var W = 0, H = 0, cols = 0, rows = 0, cellW = 0, cellH = 0, grid = null, col = null, lastStep = 0;

  function idx(x, y) { return ((y + rows) % rows) * cols + ((x + cols) % cols); }

  function seed() {
    for (var i = 0; i < grid.length; i++) {
      if (Math.random() < 0.12) { grid[i] = 1; col[i] = (Math.random() * PALETTE.length) | 0; }
    }
  }

  function resize() {
    var w = Math.max(1, host.clientWidth), h = Math.max(1, host.clientHeight);
    canvas.width = Math.round(w * dpr); canvas.height = Math.round(h * dpr);
    canvas.style.width = w + "px"; canvas.style.height = h + "px";
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    W = w; H = h;
    cols = Math.max(8, Math.floor(w / CELL)); rows = Math.max(8, Math.floor(h / CELL));
    cellW = w / cols; cellH = h / rows;
    grid = new Uint8Array(cols * rows); col = new Uint8Array(cols * rows);
    seed();
  }

  function maybeInject() {
    var live = 0, i;
    for (i = 0; i < grid.length; i++) live += grid[i];
    if (live < grid.length * 0.04) {
      for (var k = 0; k < 30; k++) {
        var x = (Math.random() * cols) | 0, y = (Math.random() * rows) | 0, c = (Math.random() * PALETTE.length) | 0;
        grid[idx(x, y)] = 1; col[idx(x, y)] = c;
        grid[idx(x + 1, y)] = 1; col[idx(x + 1, y)] = c;
        grid[idx(x, y + 1)] = 1; col[idx(x, y + 1)] = c;
      }
    }
  }

  function step() {
    var ng = new Uint8Array(grid.length), nc = new Uint8Array(grid.length);
    for (var y = 0; y < rows; y++) for (var x = 0; x < cols; x++) {
      var n = 0, cnt = {};
      for (var dy = -1; dy <= 1; dy++) for (var dx = -1; dx <= 1; dx++) {
        if (dx || dy) { var j = idx(x + dx, y + dy); if (grid[j]) { n++; cnt[col[j]] = (cnt[col[j]] || 0) + 1; } }
      }
      var i = idx(x, y);
      if (grid[i] && (n === 2 || n === 3)) { ng[i] = 1; nc[i] = col[i]; }
      else if (!grid[i] && n === 3) {
        ng[i] = 1; var best = 0, bv = -1;
        for (var c in cnt) { if (cnt[c] > bv) { bv = cnt[c]; best = c; } }
        nc[i] = best;
      }
    }
    grid = ng; col = nc;
  }

  function draw() {
    ctx.clearRect(0, 0, W, H);
    ctx.globalAlpha = ALPHA;
    for (var y = 0; y < rows; y++) for (var x = 0; x < cols; x++) {
      var i = idx(x, y);
      if (grid[i]) { ctx.fillStyle = PALETTE[col[i] % PALETTE.length]; ctx.fillRect(x * cellW, y * cellH, cellW - 0.5, cellH - 0.5); }
    }
    ctx.globalAlpha = 1;
  }

  function frame(t) {
    requestAnimationFrame(frame);
    if (reduce) return;
    if (t - lastStep >= STEP_MS) { step(); maybeInject(); lastStep = t; draw(); }
  }

  resize();
  draw();
  if (!reduce) requestAnimationFrame(frame);
  if (window.ResizeObserver) new ResizeObserver(function () { resize(); draw(); }).observe(host);
  else window.addEventListener("resize", function () { resize(); draw(); });
})();
