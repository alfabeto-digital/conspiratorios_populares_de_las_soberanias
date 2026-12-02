{ inputs, self, ... }: {
  # <dominio>: la página principal (landing), sitio Hugo con el tema base alfabeto_digital.
  # Construida con el constructor genérico website/hugo.nix y servida desde el store en el
  # dominio raíz (reemplaza la copia manual a /var/www).
  flake.nixosModules.main = { config, lib, pkgs, cfg, ... }:
    let
      h = name: if cfg.tunnel_type == "cloudflare" then "http://${name}" else name;

      mainSite = self.lib.buildHugoSite pkgs {
        name    = "main";
        src     = "${self}/sites/main";
        baseURL = "https://${cfg.domain}/";
        themes  = [ { name = "alfabeto_digital"; path = "${self}/themes/alfabeto_digital"; } ];
        preBuild = ''
          # FlexSearch vendorizado para el buscador integrado (misma versión que info).
          mkdir -p work/assets/js
          cp ${inputs.flexsearchjs} work/assets/js/flexsearch.bundle.min.js
        '';
      };
    in {
      services.caddy.virtualHosts.${h cfg.domain} = {
        extraConfig = ''
          root * ${mainSite}
          encode gzip
          file_server
        '';
      };
    };
}
