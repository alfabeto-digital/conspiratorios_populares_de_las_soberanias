{ inputs, ... }: {
  # Exporters de Prometheus. De momento solo node_exporter (métricas del host: CPU, memoria, disco,
  # red, unidades systemd, btrfs). Postgres exporter se añade aquí en un paso posterior.
  # Todo en loopback; Prometheus los scrapea por localhost.
  flake.nixosModules.exporters = { config, lib, pkgs, cfg, ... }: {
    services.prometheus.exporters.node = {
      enable            = true;
      listenAddress     = "127.0.0.1";
      port              = cfg.node_exporter_port;
      enabledCollectors = [ "systemd" "processes" ];
      # Los colectores de filesystem/btrfs/diskstats vienen activos por defecto.
    };

    # Métricas de PostgreSQL. Conecta por el socket local como superusuario (peer auth); se puede
    # restringir luego a un rol `monitoring` con pg_monitor si se quiere acotar privilegios.
    services.prometheus.exporters.postgres = {
      enable              = true;
      listenAddress       = "127.0.0.1";
      port                = cfg.postgres_exporter_port;
      runAsLocalSuperUser = true;
    };

    # Métricas de WireGuard: handshake y bytes por par. En la midu ve wg0 (el túnel relay hacia el
    # VPS). latestHandshakeDelay añade wireguard_latest_handshake_delay_seconds (segundos desde el
    # último saludo). Corre con CAP_NET_ADMIN (lo pone el propio módulo). Las métricas de wg1 (la VPN
    # de dispositivos) viven en el VPS; se añadirían con un exporter allá y scrape por el túnel.
    services.prometheus.exporters.wireguard = {
      enable               = true;
      listenAddress        = "127.0.0.1";
      port                 = cfg.wireguard_exporter_port;
      latestHandshakeDelay = true;
    };
  };
}
