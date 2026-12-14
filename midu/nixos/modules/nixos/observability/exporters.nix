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
  };
}
