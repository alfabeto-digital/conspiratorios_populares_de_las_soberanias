{ inputs, ... }: {
  # Homepage: portal de entrada en inicio.<domain>, tras Authelia. Los grupos siguen las capas de la
  # memoria (midu/arquitectura/capas_de_la_memoria.md), igual que servicios.md, no una agrupación
  # ad-hoc. Solo aparecen las capas con servicios desplegados hoy. Chequeo de estado (siteMonitor)
  # contra el puerto local de cada servicio. Escucha en loopback; Caddy lo expone. allowedHosts es
  # obligatorio (Homepage rechaza peticiones de hosts no listados).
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
        layout = {
          "Comunicaciones"  = { style = "row"; columns = 3; };
          "Enrutamiento"    = { style = "row"; columns = 2; };
          "Observabilidad"  = { style = "row"; columns = 4; };
          "Colaboración"    = { style = "row"; columns = 3; };
          "Descubribilidad" = { style = "row"; columns = 2; };
          "Reproducibilidad" = { style = "row"; columns = 3; };
          "Navegación"      = { style = "row"; columns = 3; };
        };
      };

      widgets = [
        { resources = { cpu = true; memory = true; disk = "/"; }; }
        { search = { provider = "duckduckgo"; target = "_blank"; }; }
      ];

      # Grupos = capas de la memoria (orden según servicios.md).
      services = [
        {
          "Comunicaciones" = [
            { "Correo" = { href = "https://mail.${d}";   icon = "stalwart"; siteMonitor = mon cfg.stalwart_port; description = "correo (Stalwart)"; }; }
            { "Matrix" = { href = "https://matrix.${d}"; icon = "matrix";   siteMonitor = mon cfg.dendrite_port; description = "mensajería federada (Dendrite)"; }; }
            { "ntfy"   = { href = "https://ntfy.${d}";   icon = "ntfy";     siteMonitor = mon cfg.ntfy_port;     description = "notificaciones push"; }; }
          ];
        }
        {
          # Subcapa de Comunicaciones.
          "Enrutamiento" = [
            { "Authelia" = { href = "https://auth.${d}";    icon = "authelia";     siteMonitor = mon cfg.authelia_port; description = "inicio de sesión único + 2FA"; }; }
            { "AdGuard"  = { href = "https://adguard.${d}"; icon = "adguard-home"; siteMonitor = mon cfg.adguard_port;  description = "DNS local + bloqueo"; }; }
          ];
        }
        {
          "Observabilidad" = [
            { "Grafana"      = { href = "https://grafana.${d}";    icon = "grafana";      siteMonitor = mon cfg.grafana_port;      description = "métricas y logs"; }; }
            { "Prometheus"   = { href = "https://prometheus.${d}"; icon = "prometheus";   siteMonitor = mon cfg.prometheus_port;   description = "recolección de métricas"; }; }
            { "Alertmanager" = { href = "https://alerts.${d}";     icon = "alertmanager"; siteMonitor = mon cfg.alertmanager_port; description = "alertas a ntfy"; }; }
            { "Cockpit"      = { href = "https://cockpit.${d}";    icon = "cockpit";      siteMonitor = mon cfg.cockpit_port;      description = "gestión del sistema"; }; }
          ];
        }
        {
          # Subcapa de Procesamiento.
          "Colaboración" = [
            { "Nextcloud" = { href = "https://cloud.${d}"; icon = "nextcloud"; siteMonitor = "http://localhost:${toString cfg.nextcloud_port}/status.php"; description = "archivos, documentos, calendario"; }; }
          ];
        }
        {
          "Descubribilidad" = [
            { "Sitio principal" = { href = "https://${d}";      icon = "mdi-web";               siteMonitor = "https://${d}";      description = "la cara pública de alfabeto.digital"; }; }
            { "Base de conocimientos" = { href = "https://info.${d}"; icon = "mdi-book-open-variant"; siteMonitor = "https://info.${d}"; description = "la documentación navegable (Hugo)"; }; }
          ];
        }
        {
          "Reproducibilidad" = [
            { "Forgejo" = { href = "https://git.${d}"; icon = "forgejo"; siteMonitor = mon cfg.forgejo_http_port; description = "repositorios git"; }; }
          ];
        }
        {
          "Navegación" = [
            { "Vaultwarden" = { href = "https://warden.${d}"; icon = "vaultwarden"; siteMonitor = mon cfg.vaultwarden_port; description = "gestor de contraseñas"; }; }
            { "Syncthing"   = { href = "https://sync.${d}";   icon = "syncthing";   siteMonitor = mon cfg.syncthing_port;   description = "sincronización de archivos"; }; }
          ];
        }
      ];
    };
  };
}
