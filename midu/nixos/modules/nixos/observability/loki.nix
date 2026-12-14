{ inputs, ... }: {
  # Loki (almacén de logs) + Promtail (lee el journal de systemd y lo empuja a Loki). Ambos en
  # loopback; Grafana consulta Loki por localhost. Datos en /var/lib/loki (raíz LUKS), retención 30d.
  flake.nixosModules.loki = { config, lib, pkgs, cfg, ... }: {

    services.loki = {
      enable  = true;
      dataDir = "/var/lib/loki";
      configuration = {
        auth_enabled = false;

        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port    = cfg.loki_port;
          grpc_listen_address = "127.0.0.1";
          grpc_listen_port    = 9095;
          log_level           = "warn";
        };

        common = {
          instance_addr      = "127.0.0.1";
          path_prefix        = "/var/lib/loki";
          replication_factor = 1;
          ring.kvstore.store = "inmemory";
          storage.filesystem = {
            chunks_directory = "/var/lib/loki/chunks";
            rules_directory  = "/var/lib/loki/rules";
          };
        };

        schema_config.configs = [{
          from         = "2024-04-01";
          store        = "tsdb";
          object_store = "filesystem";
          schema       = "v13";
          index        = { prefix = "index_"; period = "24h"; };
        }];

        compactor = {
          working_directory    = "/var/lib/loki/compactor";
          retention_enabled    = true;
          delete_request_store = "filesystem";
        };

        limits_config.retention_period = "720h";   # 30 días

        # Sin telemetría a Grafana Labs (coherente con el proyecto).
        analytics.reporting_enabled = false;
      };
    };

    services.promtail = {
      enable = true;
      configuration = {
        server = {
          http_listen_address = "127.0.0.1";
          http_listen_port    = 9080;
          grpc_listen_port    = 0;
        };
        positions.filename = "/var/lib/promtail/positions.yaml";
        clients = [{ url = "http://127.0.0.1:${toString cfg.loki_port}/loki/api/v1/push"; }];
        scrape_configs = [{
          job_name = "journal";
          journal = {
            max_age = "12h";
            labels  = { job = "systemd-journal"; host = cfg.hostname; };
          };
          relabel_configs = [
            { source_labels = [ "__journal__systemd_unit" ];   target_label = "unit"; }
            { source_labels = [ "__journal_priority_keyword" ]; target_label = "level"; }
          ];
        }];
      };
    };

    # Promtail corre como DynamicUser: dale lectura del journal y un dir de estado para las posiciones.
    systemd.services.promtail.serviceConfig = {
      SupplementaryGroups = [ "systemd-journal" ];
      StateDirectory      = "promtail";
    };
  };
}
