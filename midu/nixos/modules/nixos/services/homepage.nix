{ inputs, ... }: {
  # Homepage: portal de entrada en inicio.<domain>, tras Authelia. Enlaza todos los servicios y hace
  # un chequeo de estado (siteMonitor) contra el puerto local de cada uno. Escucha en loopback; Caddy
  # lo expone. allowedHosts es obligatorio (Homepage rechaza peticiones de hosts no listados).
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
          "Comunicaciones" = { style = "row"; columns = 3; };
          "Almacenamiento" = { style = "row"; columns = 3; };
          "Seguridad y red" = { style = "row"; columns = 2; };
          "Observabilidad" = { style = "row"; columns = 3; };
          "Sistema"        = { style = "row"; columns = 3; };
        };
      };

      widgets = [
        { resources = { cpu = true; memory = true; disk = "/"; }; }
        { search = { provider = "duckduckgo"; target = "_blank"; }; }
      ];

      services = [
        {
          "Comunicaciones" = [
            { "Matrix"  = { href = "https://matrix.${d}";  icon = "matrix";  siteMonitor = mon cfg.dendrite_port; }; }
            { "Correo"  = { href = "https://mail.${d}";    icon = "stalwart"; siteMonitor = mon cfg.stalwart_port; }; }
            { "ntfy"    = { href = "https://ntfy.${d}";    icon = "ntfy";    siteMonitor = mon cfg.ntfy_port; }; }
          ];
        }
        {
          "Almacenamiento" = [
            # Un GET pelado a la raíz de Nextcloud da 500 (dominio no confiable); status.php responde 200.
            { "Nextcloud" = { href = "https://cloud.${d}";     icon = "nextcloud"; siteMonitor = "http://localhost:${toString cfg.nextcloud_port}/status.php"; }; }
            { "Syncthing" = { href = "https://sync.${d}";      icon = "syncthing"; siteMonitor = mon cfg.syncthing_port; }; }
            { "Vaultwarden" = { href = "https://warden.${d}";  icon = "vaultwarden"; siteMonitor = mon cfg.vaultwarden_port; }; }
          ];
        }
        {
          "Seguridad y red" = [
            { "Authelia" = { href = "https://auth.${d}";    icon = "authelia"; siteMonitor = mon cfg.authelia_port; }; }
            { "AdGuard"  = { href = "https://adguard.${d}"; icon = "adguard-home"; siteMonitor = mon cfg.adguard_port; }; }
          ];
        }
        {
          "Observabilidad" = [
            { "Grafana"      = { href = "https://grafana.${d}";    icon = "grafana";      siteMonitor = mon cfg.grafana_port; }; }
            { "Prometheus"   = { href = "https://prometheus.${d}"; icon = "prometheus";   siteMonitor = mon cfg.prometheus_port; }; }
            { "Alertmanager" = { href = "https://alerts.${d}";     icon = "alertmanager"; siteMonitor = mon cfg.alertmanager_port; }; }
          ];
        }
        {
          "Sistema" = [
            { "Forgejo" = { href = "https://git.${d}";     icon = "forgejo"; siteMonitor = mon cfg.forgejo_http_port; }; }
            { "Cockpit" = { href = "https://cockpit.${d}"; icon = "cockpit"; siteMonitor = mon cfg.cockpit_port; }; }
          ];
        }
      ];
    };
  };
}
