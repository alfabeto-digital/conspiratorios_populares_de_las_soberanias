{ inputs, ... }: {
  # Prometheus: recolector central de métricas. Escucha solo en loopback (lo expondremos tras
  # Authelia en un paso posterior); scrapea los exporters locales. Los datos (TSDB) viven en
  # /var/lib/prometheus2 (raíz cifrada con LUKS); si crece mucho, se reubica al disco `data`.
  flake.nixosModules.prometheus = { config, lib, pkgs, cfg, ... }: {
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
