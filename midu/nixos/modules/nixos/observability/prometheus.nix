{ inputs, ... }: {
  # Prometheus: recolector central de métricas. Escucha solo en loopback. El módulo fija la ruta del
  # TSDB bajo /var/lib/<stateDir> (sin opción absoluta), así que para guardar los datos en el disco
  # `data` por servicio (como el resto) bind-montamos /var/lib/prometheus2 a ${servicesPath}/prometheus.
  # Usuario estático (prometheus) → el bind mount es seguro.
  flake.nixosModules.prometheus = { config, lib, pkgs, cfg, servicesPath, dataPath, ... }: {

    systemd.tmpfiles.rules = [
      "d ${servicesPath}/prometheus 0700 prometheus prometheus - -"
    ];

    fileSystems."/var/lib/prometheus2" = {
      device  = "${servicesPath}/prometheus";
      fsType  = "none";
      options = [ "bind" ];
      depends = [ dataPath ];
    };

    systemd.services.prometheus.unitConfig.RequiresMountsFor = [ "/var/lib/prometheus2" ];

    services.prometheus = {
      enable        = true;
      listenAddress = "127.0.0.1";
      port          = cfg.prometheus_port;
      retentionTime = "30d";
      globalConfig.scrape_interval = "30s";
      scrapeConfigs = [
        {
          job_name       = "prometheus";
          static_configs = [{ targets = [ "127.0.0.1:${toString cfg.prometheus_port}" ]; }];
        }
        {
          job_name       = "node";
          static_configs = [{ targets = [ "127.0.0.1:${toString cfg.node_exporter_port}" ]; }];
        }
        {
          job_name       = "postgres";
          static_configs = [{ targets = [ "127.0.0.1:${toString cfg.postgres_exporter_port}" ]; }];
        }
        {
          job_name       = "wireguard";
          static_configs = [{ targets = [ "127.0.0.1:${toString cfg.wireguard_exporter_port}" ]; }];
        }
        {
          # Caddy expone /metrics en su admin API (puerto 2019).
          job_name       = "caddy";
          static_configs = [{ targets = [ "127.0.0.1:2019" ]; }];
        }
        {
          job_name       = "authelia";
          static_configs = [{ targets = [ "127.0.0.1:${toString cfg.authelia_metrics_port}" ]; }];
        }
      ];
    };
  };
}
