{ inputs, self, ... }: {
  flake.nixosModules.caddy = { config, lib, pkgs, cfg, ... }: {

    users.users.caddy.extraGroups = [ "storage" ];

    services.caddy = {
      enable = true;
      email  = cfg.email_acme;
      globalConfig =
        # `metrics` expone las métricas Prometheus de Caddy en el admin API (localhost:2019/metrics).
        if cfg.tunnel_type == "cloudflare" then ''
          default_bind 0.0.0.0 [::]
          servers {
            metrics
          }
        ''
        # Modo wireguard: HAProxy en el VPS reenvía :80/:443 con PROXY protocol v2. El listener
        # wrapper lo parsea (antes del handshake TLS, por eso va ANTES de `tls`) y, al venir de la
        # IP WireGuard del VPS (allow), la IP real del cliente reemplaza la dirección remota: así
        # logs, {remote_host} y el X-Forwarded-For hacia los backends conservan la IP real.
        else if cfg.tunnel_type == "wireguard" then ''
          servers {
            metrics
            listener_wrappers {
              proxy_protocol {
                allow ${cfg.wg_vps_address}/32
                # Conexiones sin cabecera PROXY desde fuera del allow (clientes VPN que llegan directo
                # a la midu por split-horizon) se sirven con normalidad, con su IP real como origen.
                fallback_policy ignore
              }
              tls
            }
          }
        ''
        else "";

      virtualHosts = let
        h = name: if cfg.tunnel_type == "cloudflare" then "http://${name}" else name;
        fwdProto = lib.optionalString (cfg.tunnel_type == "cloudflare") ''
          header_up X-Forwarded-Proto https
        '';
        authForward = ''
          forward_auth 127.0.0.1:${toString cfg.authelia_port} {
            uri /api/authz/forward-auth
            copy_headers Remote-User Remote-Groups Remote-Name Remote-Email
            header_up -Authorization
            ${fwdProto}
          }
        '';
      in {
        # El dominio raíz (el landing) lo sirve website/main.nix desde el store.
        # La biblioteca /assets/library se retiró (se comparte por Nextcloud).

        "${h "warden.${cfg.domain}"}" = {
          extraConfig = ''
            reverse_proxy localhost:${toString cfg.vaultwarden_port}
          '';
        };

        "${h "sync.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.syncthing_port} {
              header_up Host "localhost:${toString cfg.syncthing_port}"
              header_up -Authorization
            }
          '';
        };

        "${h "auth.${cfg.domain}"}" = {
          extraConfig = ''
            reverse_proxy localhost:${toString cfg.authelia_port}
          '';
        };

        "${h "matrix.${cfg.domain}"}" = {
          extraConfig = ''
            reverse_proxy localhost:${toString cfg.dendrite_port}
          '';
        };

        "${h "ntfy.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.ntfy_port}
          '';
        };

        "${h "mail.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.stalwart_port}
          '';
        };

        "${h "adguard.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.adguard_port}
          '';
        };

        "${h "cloud.${cfg.domain}"}" = {
          extraConfig = ''
            reverse_proxy localhost:${toString cfg.nextcloud_port} {
              ${fwdProto}
            }
          '';
        };

        "${h "collabora.${cfg.domain}"}" = {
          extraConfig = ''
            reverse_proxy 127.0.0.1:${toString cfg.collabora_port} {
              ${fwdProto}
            }
          '';
        };

        "${h "grafana.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.grafana_port}
          '';
        };

        "${h "prometheus.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.prometheus_port}
          '';
        };

        "${h "alerts.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.alertmanager_port}
          '';
        };

        # SearXNG (metabúsqueda) tras Authelia.
        "${h "search.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.searxng_port}
          '';
        };

        # Paperless-ngx (gestión documental) tras Authelia. Trae su propio login además del de Authelia.
        "${h "paperless.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.paperless_port}
          '';
        };

        # Firefly III (finanzas personales) tras Authelia. Trae su propio login además del de Authelia.
        "${h "firefly.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.firefly_port}
          '';
        };

        # Karakeep (marcadores/conocimiento) tras Authelia. Trae su propio login además del de Authelia.
        "${h "keep.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.karakeep_port}
          '';
        };

        # Immich trae su propia autenticación y la app móvil no puede pasar por el forward-auth de
        # Authelia: lo exponemos sin authForward (igual que Forgejo).
        "${h "photos.${cfg.domain}"}" = {
          extraConfig = ''
            reverse_proxy localhost:${toString cfg.immich_port}
          '';
        };

        # OpenProject (gestión de proyectos) tras Authelia, además de su propio login.
        "${h "projects.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.openproject_port}
          '';
        };

        # Forgejo trae su propia autenticación (+ git HTTP basic): sin authForward de Authelia.
        "${h "git.${cfg.domain}"}" = {
          extraConfig = ''
            reverse_proxy localhost:${toString cfg.forgejo_http_port}
          '';
        };

        # Cockpit da acceso total al sistema: lo protegemos con Authelia (2FA) por delante, además de
        # su propio login PAM. Los websockets pasan por authForward igual que en ntfy.
        "${h "cockpit.${cfg.domain}"}" = {
          extraConfig = ''
            ${authForward}
            reverse_proxy localhost:${toString cfg.cockpit_port}
          '';
        };

        # Portal (Homepage) en home.<dominio>, tras Authelia. Las fuentes del tema y la textura se
        # sirven mismo-origen (para el customCSS); el resto se proxya a Homepage.
        "${h "home.${cfg.domain}"}" = {
          extraConfig = ''
            encode gzip
            handle_path /fonts/* {
              root * ${self}/themes/alfabeto_digital/static/fonts
              file_server
            }
            handle_path /images/* {
              root * ${self}/sites/main/static/images
              file_server
            }
            # Datos generados (pronóstico y agenda de eventos) que el customJS del portal dibuja en el
            # navegador. Son privados (eventos del usuario), así que van tras Authelia igual que el portal.
            handle_path /datos/* {
              ${authForward}
              root * /var/lib/homepage-ical
              file_server
            }
            # Sonda de latencia para el widget de red del portal: Caddy (en la midu) responde 204 vacío sin
            # Authelia ni backend, para medir el tiempo de ida y vuelta sin ruido (sin 404) ni sobrecarga.
            handle /ping {
              respond 204
            }
            # Traducción soberana (LibreTranslate). Sirve UI y API bajo /traducir (url-prefix en el módulo),
            # por eso usamos `handle` (sin recortar el prefijo): el customJS hace POST a /traducir/translate y
            # la UI queda en /traducir/. Tras Authelia: el texto a traducir es privado y solo lo consulta
            # quien ya inició sesión en el portal.
            handle /traducir/* {
              ${authForward}
              reverse_proxy localhost:${toString cfg.libretranslate_port}
            }
            handle {
              ${authForward}
              reverse_proxy localhost:${toString cfg.homepage_port}
            }
          '';
        };
      };
    };
  };
}
