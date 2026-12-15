{ inputs, ... }: {
  # Loki (almacén de logs) + Promtail (lee el journal de systemd y lo empuja a Loki). Ambos en
  # loopback; Grafana consulta Loki por localhost. Datos en ${servicesPath}/loki (disco `data`), retención 30d.
  flake.nixosModules.loki = { config, lib, pkgs, cfg, servicesPath, dataPath, ... }: {

    systemd.tmpfiles.rules = [
      "d ${servicesPath}/loki 0750 loki loki - -"
    ];
    systemd.services.loki.unitConfig.RequiresMountsFor = [ dataPath ];

    services.loki = {
      enable  = true;
      dataDir = "${servicesPath}/loki";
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
          path_prefix        = "${servicesPath}/loki";
          replication_factor = 1;
          ring.kvstore.store = "inmemory";
          storage.filesystem = {
            chunks_directory = "${servicesPath}/loki/chunks";
            rules_directory  = "${servicesPath}/loki/rules";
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
          working_directory    = "${servicesPath}/loki/compactor";
          retention_enabled    = true;
          delete_request_store = "filesystem";
        };

        limits_config.retention_period = "720h";   # 30 días

        # Sin telemetría a Grafana Labs (coherente con el proyecto).
        analytics.reporting_enabled = false;
      };
    };

    # Promtail quedó EOL en 26.05; su sucesor es Grafana Alloy. Lee el journal de systemd, reetiqueta
    # (unit, level) y lo empuja a Loki. Config en sintaxis Alloy (River) en /etc/alloy/config.alloy.
    services.alloy.enable = true;

    environment.etc."alloy/config.alloy".text = ''
      loki.write "default" {
        endpoint {
          url = "http://127.0.0.1:${toString cfg.loki_port}/loki/api/v1/push"
        }
      }

      loki.relabel "journal" {
        forward_to = []

        rule {
          source_labels = ["__journal__systemd_unit"]
          target_label  = "unit"
        }

        rule {
          source_labels = ["__journal_priority_keyword"]
          target_label  = "level"
        }
      }

      loki.source.journal "journal" {
        max_age       = "12h"
        relabel_rules = loki.relabel.journal.rules
        forward_to    = [loki.write.default.receiver]
        labels        = {
          job  = "systemd-journal",
          host = "${cfg.hostname}",
        }
      }
    '';

    # Alloy: usuario estático (en vez de DynamicUser) para poder reubicar su estado al disco `data`
    # con el mismo patrón que el resto; con usuario estático StateDirectory usa /var/lib/alloy directo
    # (no /var/lib/private), y lo bind-montamos a ${servicesPath}/alloy.
    users.users.alloy  = { isSystemUser = true; group = "alloy"; };
    users.groups.alloy = {};

    systemd.tmpfiles.rules = [
      "d ${servicesPath}/alloy 0750 alloy alloy - -"
    ];

    fileSystems."/var/lib/alloy" = {
      device  = "${servicesPath}/alloy";
      fsType  = "none";
      options = [ "bind" ];
      depends = [ dataPath ];
    };

    systemd.services.alloy = {
      unitConfig.RequiresMountsFor = [ "/var/lib/alloy" ];
      serviceConfig = {
        DynamicUser         = lib.mkForce false;
        User                = lib.mkForce "alloy";
        Group               = lib.mkForce "alloy";
        SupplementaryGroups = [ "systemd-journal" ];   # lectura del journal
      };
    };
  };
}
