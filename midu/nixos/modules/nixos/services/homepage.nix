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
        layout = {
          "Comunicaciones"   = { style = "row"; columns = 3; };
          "Enrutamiento"     = { style = "row"; columns = 2; };
          "Observabilidad"   = { style = "row"; columns = 4; };
          "Colaboración"     = { style = "row"; columns = 3; };
          "Descubribilidad"  = { style = "row"; columns = 2; };
          "Reproducibilidad" = { style = "row"; columns = 3; };
          "Navegación"       = { style = "row"; columns = 3; };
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
      customCSS = ''
        @font-face { font-family:"ShureTechMono Nerd Font"; src:url("/fonts/ShareTechMono/ShureTechMonoNerdFont-Regular.ttf") format("truetype"); font-display:swap; }
        @font-face { font-family:"GohuFont 14 Nerd Font"; src:url("/fonts/Gohu/GohuFont14NerdFont-Regular.ttf") format("truetype"); font-display:swap; }

        :root {
          --g-peach:#d65d0e;
          --glass-hi:rgba(255,251,224,0.55); --glass-edge:rgba(255,251,224,0.40); --glass-shadow:rgba(0,0,0,0.20);
          --btn-bg:rgba(249,245,215,0.82);
          --page-grad:linear-gradient(0deg,#f9f5d7,#f9f5d7c5);
          --gfg:#282828;
        }
        html.dark {
          --glass-hi:rgba(213,196,161,0.16); --glass-edge:rgba(213,196,161,0.16); --glass-shadow:rgba(0,0,0,0.45);
          --btn-bg:rgba(50,48,47,0.80);
          --page-grad:linear-gradient(0deg,#282828,#282828c5);
          --gfg:#fbf1c7;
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

        /* Acento peach en títulos de grupo y al pasar el ratón sobre los servicios. */
        h1, h2, .font-medium { color: var(--g-peach) !important; }

        /* Tarjetas de servicio como vidrio. OJO: los nombres de clase internos de Homepage no están
           documentados; estos selectores son de mejor esfuerzo y seguramente hay que afinarlos contra
           el DOM real (abrir devtools y ver la clase de una tarjeta). */
        #__next li > div, #__next .service-card, #__next [class*="service"] > div {
          background: var(--btn-bg) !important;
          border: 1px solid var(--glass-edge) !important;
          border-radius: 12px !important;
          box-shadow: 4px 4px 8px var(--glass-shadow), -4px -4px 8px var(--glass-hi) !important;
          transition: transform .2s ease, box-shadow .2s ease !important;
        }
        @media (hover: hover) {
          #__next li > div:hover, #__next .service-card:hover {
            transform: scale(1.03) !important;
            box-shadow: 6px 6px 10px var(--glass-shadow), -6px -6px 10px var(--glass-hi) !important;
          }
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
