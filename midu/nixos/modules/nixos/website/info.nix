{ inputs, self, ... }: {
  # info.<dominio>: la base de conocimientos (Hugo + Hextra). Construida con el
  # constructor genérico website/hugo.nix; los pasos a medida (contenido de la bóveda,
  # páginas raíz, vendorizado, gen_structure, fuentes a /fonts) van en `preBuild`.
  flake.nixosModules.info = { config, lib, pkgs, cfg, ... }:
    let
      # Mismo prefijo de host que usa caddy.nix para el túnel de Cloudflare.
      h = name: if cfg.tunnel_type == "cloudflare" then "http://${name}" else name;

      infoSite = self.lib.buildHugoSite pkgs {
        name    = "info";
        src     = "${self}/sites/info";
        baseURL = "https://info.${cfg.domain}/";
        themes  = [
          { name = "alfabeto_digital"; path = "${self}/themes/alfabeto_digital"; }
          { name = "hextra";           path = inputs.hextra; }
        ];
        nativeBuildInputs = [ pkgs.perl pkgs.python3 ];
        preBuild = ''
          # Contenido: la base de conocimientos.
          cp -r --no-preserve=mode ${inputs.knowledgebase}/. work/content/
          # Páginas raíz (fuera de la bóveda): README = portada, ROADMAP, TREE.
          cp --no-preserve=mode ${inputs.readme}  "work/content/_index.md"
          cp --no-preserve=mode ${inputs.roadmap} "work/content/hoja_de_ruta.md"
          cp --no-preserve=mode ${inputs.tree}    "work/content/árbol_del_repositorio.md"

          # Librerías JS vendorizadas (Hextra las carga desde assets/js en vez del CDN).
          mkdir -p work/assets/js
          cp ${inputs.mermaidjs}    work/assets/js/mermaid.min.js
          cp ${inputs.flexsearchjs} work/assets/js/flexsearch.bundle.min.js

          # Íconos y visualizaciones como estáticos.
          mkdir -p "work/static/lenguaje_común/visualizaciones"
          cp -r --no-preserve=mode "${inputs.knowledgebase}/lenguaje_común/objetos_digitales" "work/static/lenguaje_común/"
          cp --no-preserve=mode "${inputs.knowledgebase}/lenguaje_común/visualizaciones/"*.png "work/static/lenguaje_común/visualizaciones/" 2>/dev/null || true

          # Grafo interactivo como estático.
          mkdir -p work/static/graphify
          cp --no-preserve=mode "${inputs.knowledgebase}/graphify/graph.html" "work/static/graphify/" 2>/dev/null || true

          # Las fuentes (Nerd Fonts + OpenDyslexic) ahora las sirve el tema base
          # alfabeto_digital desde su static/fonts (/fonts), así que ya no se copian aquí.

          # Embeds de Obsidian ![[x.png|size]] -> ![](/x.png).
          find work/content -name '*.md' -print0 \
            | xargs -0 perl -0777 -pi -e 's{!\[\[\s*([^\[\]#|\\]+?\.png)[^\]]*\]\]}{![](/$1)}g'

          # Estructura para Hextra: _index.md por sección + weight.
          python3 ${self}/sites/info/gen_structure.py work/content
        '';
        postBuild = ''
          # Índice de búsqueda en una URL ESTABLE para consumidores externos (el landing):
          # Hextra publica el search-data.json fingerprinted (URL cambiante); copiamos esa
          # copia a /search-data.json. Se regenera en cada build, así el buscador del landing
          # se mantiene al día solo. El CORS lo pone el vhost de Caddy más abajo.
          # Hextra lo publica como "<lang>.search-data.min.<hash>.json" (prefijo de idioma),
          # por eso el comodín inicial.
          src=$(find public -name '*search-data*.json' | head -1)
          if [ -n "$src" ]; then cp "$src" public/search-data.json; fi
        '';
      };
    in {
      # Caddy sirve la ruta del store como archivos estáticos. Público (sin Authelia).
      services.caddy.virtualHosts.${h "info.${cfg.domain}"} = {
        extraConfig = ''
          root * ${infoSite}
          encode gzip
          # El índice de búsqueda estable lo consumen el landing y el portal (home.<dominio>), subdominios
          # distintos. CORS no admite varias URLs en Access-Control-Allow-Origin, así que reflejamos el origen
          # permitido según quién pida. Caché corta.
          @sd_landing { path /search-data.json; header Origin "https://${cfg.domain}" }
          @sd_home    { path /search-data.json; header Origin "https://home.${cfg.domain}" }
          header @sd_landing Access-Control-Allow-Origin "https://${cfg.domain}"
          header @sd_home    Access-Control-Allow-Origin "https://home.${cfg.domain}"
          @searchdata path /search-data.json
          header @searchdata Cache-Control "public, max-age=300"
          file_server
        '';
      };
    };
}
