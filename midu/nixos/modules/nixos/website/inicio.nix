{ inputs, self, ... }: {
  # inicio.<dominio>: el portal de servicios, sitio Hugo con el tema base alfabeto_digital (hereda la
  # animación/estilos/botones del main). Grafo de servicios por capas de la memoria. Servido desde el
  # store por Caddy, detrás de Authelia (es el punto de entrada a los servicios internos).
  # Reemplaza a la app homepage-dashboard, que no podía dibujar un grafo.
  flake.nixosModules.inicio = { config, lib, pkgs, cfg, ... }:
    let
      h = name: if cfg.tunnel_type == "cloudflare" then "http://${name}" else name;

      inicioSite = self.lib.buildHugoSite pkgs {
        name    = "inicio";
        src     = "${self}/sites/inicio";
        baseURL = "https://inicio.${cfg.domain}/";
        themes  = [ { name = "alfabeto_digital"; path = "${self}/themes/alfabeto_digital"; } ];
      };
    in {
      services.caddy.virtualHosts.${h "inicio.${cfg.domain}"} = {
        extraConfig = ''
          root * ${inicioSite}
          forward_auth 127.0.0.1:${toString cfg.authelia_port} {
            uri /api/authz/forward-auth
            copy_headers Remote-User Remote-Groups Remote-Name Remote-Email
            header_up -Authorization
            ${lib.optionalString (cfg.tunnel_type == "cloudflare") "header_up X-Forwarded-Proto https"}
          }
          encode gzip
          file_server
        '';
      };
    };
}
