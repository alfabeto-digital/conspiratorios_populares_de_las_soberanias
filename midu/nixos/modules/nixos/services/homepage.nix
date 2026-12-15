{ inputs, ... }: {
  # Homepage (gethomepage) en inicio.<domain>, tras Authelia. Conserva TODOS los widgets/integraciones.
  # Se le aplica el look del sitio main con customCSS (vidrio, paleta gruvbox, fuentes, fondo) y la
  # animación ambiental (Game of Life) con customJS, que inyecta un <canvas> detrás del contenido.
  # Las fuentes y la textura se sirven mismo-origen por Caddy (/fonts/*, /images/*; ver caddy inicio).
  flake.nixosModules.homepage = { config, lib, pkgs, cfg, ... }:
  let
    d = cfg.domain;
    mon = port: "http://localhost:${toString port}";
  in {
    services.homepage-dashboard = {
      enable       = true;
      listenPort   = cfg.homepage_port;
      allowedHosts = "inicio.${d}";

      settings = {
        title       = "alfabeto.digital";
        headerStyle = "clean";
        cardBlur    = "sm";
        color       = "stone";
        # Dos columnas en escritorio para todas las capas (en móvil gethomepage colapsa a una).
        layout = {
          "Comunicaciones"   = { style = "row"; columns = 2; };
          "Enrutamiento"     = { style = "row"; columns = 2; };
          "Observabilidad"   = { style = "row"; columns = 2; };
          "Colaboración"     = { style = "row"; columns = 2; };
          "Descubribilidad"  = { style = "row"; columns = 2; };
          "Reproducibilidad" = { style = "row"; columns = 2; };
          "Navegación"       = { style = "row"; columns = 2; };
        };
      };

      widgets = [
        { resources = { cpu = true; memory = true; disk = "/"; }; }
        { search = { provider = "duckduckgo"; target = "_blank"; }; }
      ];

      # Grupos = capas de la memoria (ver base_de_conocimientos/midu/servicios.md).
      services = [
        { "Comunicaciones" = [
            { "Correo" = { href = "https://mail.${d}";   icon = "stalwart"; siteMonitor = mon cfg.stalwart_port; description = "correo (Stalwart)"; }; }
            { "Matrix" = { href = "https://matrix.${d}"; icon = "matrix";   siteMonitor = mon cfg.dendrite_port; description = "mensajería federada (Dendrite)"; }; }
            { "ntfy"   = { href = "https://ntfy.${d}";   icon = "ntfy";     siteMonitor = mon cfg.ntfy_port;     description = "notificaciones push"; }; }
          ]; }
        { "Enrutamiento" = [
            { "Authelia" = { href = "https://auth.${d}";    icon = "authelia";     siteMonitor = mon cfg.authelia_port; description = "inicio de sesión único + 2FA"; }; }
            { "AdGuard"  = { href = "https://adguard.${d}"; icon = "adguard-home"; siteMonitor = mon cfg.adguard_port;  description = "DNS local + bloqueo"; }; }
          ]; }
        { "Observabilidad" = [
            { "Grafana"      = { href = "https://grafana.${d}";    icon = "grafana";      siteMonitor = mon cfg.grafana_port;      description = "métricas y logs"; }; }
            { "Prometheus"   = { href = "https://prometheus.${d}"; icon = "prometheus";   siteMonitor = mon cfg.prometheus_port;   description = "recolección de métricas"; }; }
            { "Alertmanager" = { href = "https://alerts.${d}";     icon = "alertmanager"; siteMonitor = mon cfg.alertmanager_port; description = "alertas a ntfy"; }; }
            { "Cockpit"      = { href = "https://cockpit.${d}";    icon = "cockpit";      siteMonitor = mon cfg.cockpit_port;      description = "gestión del sistema"; }; }
          ]; }
        { "Colaboración" = [
            { "Nextcloud" = { href = "https://cloud.${d}"; icon = "nextcloud"; siteMonitor = "http://localhost:${toString cfg.nextcloud_port}/status.php"; description = "archivos, documentos, calendario"; }; }
          ]; }
        { "Descubribilidad" = [
            { "Sitio principal"       = { href = "https://${d}";      icon = "mdi-web";               siteMonitor = "https://${d}";      description = "la cara pública de alfabeto.digital"; }; }
            { "Base de conocimientos" = { href = "https://info.${d}"; icon = "mdi-book-open-variant"; siteMonitor = "https://info.${d}"; description = "la documentación navegable (Hugo)"; }; }
          ]; }
        { "Reproducibilidad" = [
            { "Forgejo" = { href = "https://git.${d}"; icon = "forgejo"; siteMonitor = mon cfg.forgejo_http_port; description = "repositorios git"; }; }
          ]; }
        { "Navegación" = [
            { "Vaultwarden"     = { href = "https://warden.${d}"; icon = "vaultwarden"; siteMonitor = mon cfg.vaultwarden_port; description = "gestor de contraseñas"; }; }
            { "Syncthing"       = { href = "https://sync.${d}";   icon = "syncthing";   siteMonitor = mon cfg.syncthing_port;   description = "sincronización (por el túnel)"; }; }
            { "Syncthing local" = { href = "https://localhost:8384/"; icon = "syncthing"; description = "Syncthing en este dispositivo"; }; }
          ]; }
      ];

      # Look del sitio main: paleta gruvbox, vidrio y fuentes. Fuentes y textura, mismo-origen (Caddy).
      # Clases estables de gethomepage (comprobadas contra el código fuente):
      #   .services-group / .services-list  -> contenedores del grupo (sin caja propia)
      #   li.service > div.service-card     -> la tarjeta
      #   .service-icon / .service-title-text -> icono y bloque de texto
      #   .service-tags (absolute top/right) -> contenedor de los badges de estado
      #   .site-monitor-status > div         -> badge del siteMonitor (color text-emerald/rose segun estado)
      customCSS = ''
        @font-face { font-family:"ShureTechMono Nerd Font"; src:url("/fonts/ShareTechMono/ShureTechMonoNerdFont-Regular.ttf") format("truetype"); font-display:swap; }
        @font-face { font-family:"GohuFont 14 Nerd Font"; src:url("/fonts/Gohu/GohuFont14NerdFont-Regular.ttf") format("truetype"); font-display:swap; }
        @font-face { font-family:"DepartureMono Nerd Font"; src:url("/fonts/DepartureMono/DepartureMonoNerdFont-Regular.otf") format("opentype"); font-display:swap; }

        :root {
          --g-peach:#d65d0e;
          --glass-hi:rgba(255,251,224,0.55); --glass-edge:rgba(255,251,224,0.40); --glass-shadow:rgba(0,0,0,0.20);
          --btn-bg:rgba(249,245,215,0.82);
          --page-grad:linear-gradient(0deg,#f9f5d7,#f9f5d7c5);
          --gfg:#282828; --gmuted:#665c54;
        }
        html.dark {
          --glass-hi:rgba(213,196,161,0.16); --glass-edge:rgba(213,196,161,0.16); --glass-shadow:rgba(0,0,0,0.45);
          --btn-bg:rgba(50,48,47,0.80);
          --page-grad:linear-gradient(0deg,#282828,#282828c5);
          --gfg:#fbf1c7; --gmuted:#bdae93;
        }

        /* Fondo de la página con textura + degradado; la tipografía del main. */
        body {
          background: var(--page-grad), url('/images/bg-texture.jpg') !important;
          background-size: cover !important; background-attachment: fixed !important;
          font-family:"ShureTechMono Nerd Font", ui-monospace, monospace !important;
          color: var(--gfg);
        }

        /* El canvas inyectado por customJS va detrás; el contenido de la app, delante. */
        #life-bg { position: fixed; inset: 0; z-index: 0; pointer-events: none; }
        #life-canvas { display: block; width: 100%; height: 100%; }
        #__next { position: relative; z-index: 1; background: transparent !important; }

        /* Títulos de las capas: la fuente de H1 del sitio main (DepartureMono) + acento peach. */
        h1, h2, .service-group-name { color: var(--g-peach) !important; }
        .service-group-name { font-family:"DepartureMono Nerd Font", ui-monospace, monospace !important; letter-spacing: .02em; }

        /* Sin cajón de sección ni cajón de tarjeta: los contenedores quedan transparentes. */
        .services-group, .services-list, .service-card {
          background: transparent !important;
          border: none !important;
          box-shadow: none !important;
          backdrop-filter: none !important;
        }
        .service-card { padding: 0 !important; overflow: visible !important; }

        /* El icono y el texto quedan separados: dos cajas de vidrio con un hueco entre ellas. */
        .service-title { gap: 8px !important; align-items: stretch !important; }

        /* El icono vive en su propia caja de vidrio (como .icon-box del sitio main) y es lo único
           visible en reposo. Su enlace se desactiva (pointer-events:none): el enlace al servicio pasa
           a la tarjeta de texto. Al tener pointer-events:none, el toque/clic atraviesa el icono hacia
           la tarjeta y dispara el hover que revela el texto. */
        .service-icon {
          width: 46px !important; min-width: 46px !important; padding: 8px !important;
          border-radius: 12px !important;
          background: var(--btn-bg) !important;
          border: 1px solid var(--glass-edge) !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
          backdrop-filter: blur(6px) !important;
          transition: transform .18s ease, box-shadow .18s ease !important;
          pointer-events: none !important;
        }

        /* La tarjeta de texto se revela con hover (escritorio) o toque (móvil). En reposo está oculta
           y sin recibir eventos; al revelarse recupera su enlace, así que en móvil el primer toque la
           muestra y el segundo navega al servicio. */
        .service-title-text {
          border-radius: 12px !important;
          background: var(--btn-bg) !important;
          border: 1px solid var(--glass-edge) !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
          backdrop-filter: blur(6px) !important;
          opacity: 0 !important;
          transform: translateX(-8px) !important;
          pointer-events: none !important;
          transition: opacity .2s ease, transform .2s ease, box-shadow .18s ease !important;
        }
        .service-card:hover .service-title-text,
        .service:focus-within .service-title-text {
          opacity: 1 !important;
          transform: none !important;
          pointer-events: auto !important;
        }
        .service-name { color: var(--gfg) !important; }
        .service-description { color: var(--gmuted) !important; }

        @media (hover: hover) {
          .service-card:hover .service-icon {
            transform: translateY(-2px) !important;
            box-shadow: 6px 6px 10px var(--glass-shadow), -6px -6px 10px var(--glass-hi) !important;
          }
          .service-card:hover .service-name { color: var(--g-peach) !important; }
        }

        /* Estado del servicio: el "27 MS" se convierte en un LED SOBRE el icono (verde arriba, rojo
           caído). El div interno del badge ya lleva el color segun el estado (text-emerald-500/80
           vivo, text-rose-500/80 caído); con currentColor lo usamos de relleno del LED y ocultamos el
           texto. El contenedor de tags se ancla a la esquina superior del icono (left:34px). */
        .service-tags {
          top: 3px !important; left: 34px !important; right: auto !important;
          gap: 4px !important; z-index: 20 !important;
        }
        .site-monitor-status, .ping-status, .docker-status {
          background: transparent !important; padding: 0 !important;
          border-radius: 0 !important; overflow: visible !important;
        }
        .site-monitor-status > div, .ping-status > div, .docker-status > div {
          width: 9px !important; height: 9px !important; min-width: 9px !important;
          border-radius: 50% !important;
          background: currentColor !important;          /* toma el color del texto: emerald=verde, rose=rojo */
          box-shadow: 0 0 6px currentColor !important;  /* brillo del LED */
          font-size: 0 !important; line-height: 0 !important;
          text-indent: -9999px !important; overflow: hidden !important;
        }
      '';

      # Animación ambiental: Game of Life en células de color, detrás del contenido (variante de life.js).
      customJS = ''
        (function () {
          if (document.getElementById("life-bg")) return;
          var bg = document.createElement("div"); bg.id = "life-bg";
          var canvas = document.createElement("canvas"); canvas.id = "life-canvas"; canvas.setAttribute("aria-hidden", "true");
          bg.appendChild(canvas);
          document.body.insertBefore(bg, document.body.firstChild);
          var host = bg, ctx = canvas.getContext("2d");
          if (!ctx) return;
          var CELL = 8, STEP_MS = 560, ALPHA = 0.5;
          var PAL = ["#d79921","#66981a","#458588","#cc311d","#cc241d","#b16286","#1a8598","#af3a03","#98971a","#1a984c","#b16276","#926faf","#d65d0e"];
          var dpr = Math.max(1, window.devicePixelRatio || 1);
          var reduce = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
          var W=0,H=0,cols=0,rows=0,cw=0,ch=0,g=null,c=null,last=0;
          function ix(x,y){ return ((y+rows)%rows)*cols + ((x+cols)%cols); }
          function seed(){ for(var i=0;i<g.length;i++){ if(Math.random()<0.12){ g[i]=1; c[i]=(Math.random()*PAL.length)|0; } } }
          function resize(){ var w=Math.max(1,host.clientWidth), h=Math.max(1,host.clientHeight);
            canvas.width=Math.round(w*dpr); canvas.height=Math.round(h*dpr); canvas.style.width=w+"px"; canvas.style.height=h+"px";
            ctx.setTransform(dpr,0,0,dpr,0,0); W=w; H=h; cols=Math.max(8,Math.floor(w/CELL)); rows=Math.max(8,Math.floor(h/CELL));
            cw=w/cols; ch=h/rows; g=new Uint8Array(cols*rows); c=new Uint8Array(cols*rows); seed(); }
          function inject(){ var live=0,i; for(i=0;i<g.length;i++) live+=g[i];
            if(live<g.length*0.04){ for(var k=0;k<30;k++){ var x=(Math.random()*cols)|0,y=(Math.random()*rows)|0,cc=(Math.random()*PAL.length)|0;
              g[ix(x,y)]=1; c[ix(x,y)]=cc; g[ix(x+1,y)]=1; c[ix(x+1,y)]=cc; g[ix(x,y+1)]=1; c[ix(x,y+1)]=cc; } } }
          function step(){ var ng=new Uint8Array(g.length), nc=new Uint8Array(g.length);
            for(var y=0;y<rows;y++) for(var x=0;x<cols;x++){ var n=0,cnt={};
              for(var dy=-1;dy<=1;dy++) for(var dx=-1;dx<=1;dx++){ if(dx||dy){ var j=ix(x+dx,y+dy); if(g[j]){ n++; cnt[c[j]]=(cnt[c[j]]||0)+1; } } }
              var i=ix(x,y);
              if(g[i]&&(n===2||n===3)){ ng[i]=1; nc[i]=c[i]; }
              else if(!g[i]&&n===3){ ng[i]=1; var b=0,bv=-1; for(var k in cnt){ if(cnt[k]>bv){bv=cnt[k];b=k;} } nc[i]=b; } }
            g=ng; c=nc; }
          function draw(){ ctx.clearRect(0,0,W,H); ctx.globalAlpha=ALPHA;
            for(var y=0;y<rows;y++) for(var x=0;x<cols;x++){ var i=ix(x,y); if(g[i]){ ctx.fillStyle=PAL[c[i]%PAL.length]; ctx.fillRect(x*cw,y*ch,cw-0.5,ch-0.5); } }
            ctx.globalAlpha=1; }
          function frame(t){ requestAnimationFrame(frame); if(reduce) return; if(t-last>=STEP_MS){ step(); inject(); last=t; draw(); } }
          resize(); draw();
          if(!reduce) requestAnimationFrame(frame);
          if(window.ResizeObserver) new ResizeObserver(function(){ resize(); draw(); }).observe(host);
          else window.addEventListener("resize", function(){ resize(); draw(); });
        })();
      '';
    };
  };
}
