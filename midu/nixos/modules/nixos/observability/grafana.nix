{ inputs, ... }: {
  # Grafana: dashboards de métricas (y luego logs). Escucha en loopback; Caddy lo expone en
  # grafana.<domain> detrás de Authelia, con auto-login vía auth.proxy: lee la cabecera Remote-User
  # que Authelia inyecta (Caddy la copia con forward_auth). Datos en ${servicesPath}/grafana (disco `data`).
  # El datasource de Prometheus se provisiona de forma declarativa. Datos (incl. su sqlite) en
  # ${servicesPath}/grafana (disco `data`, por servicio) vía la opción nativa dataDir.
  flake.nixosModules.grafana = { config, lib, pkgs, cfg, servicesPath, dataPath, ... }: {

    # Contraseña del admin local (login directo); el SSO normal entra por Authelia.
    sops.secrets.grafana_admin_password.owner = "grafana";
    # Clave con la que Grafana cifra los secretos en su base de datos (26.05 ya no trae default).
    sops.secrets.grafana_secret_key.owner = "grafana";

    systemd.tmpfiles.rules = [
      "d ${servicesPath}/grafana 0750 grafana grafana - -"
    ];
    systemd.services.grafana.unitConfig.RequiresMountsFor = [ dataPath ];

    services.grafana = {
      enable  = true;
      dataDir = "${servicesPath}/grafana";
      settings = {
        server = {
          http_addr = "127.0.0.1";
          http_port = cfg.grafana_port;
          domain    = "grafana.${cfg.domain}";
          root_url  = "https://grafana.${cfg.domain}/";
        };

        security = {
          admin_user     = "admin";
          admin_password = "$__file{${config.sops.secrets.grafana_admin_password.path}}";
          secret_key     = "$__file{${config.sops.secrets.grafana_secret_key.path}}";
        };

        # Auto-login vía Authelia. Caddy, tras forward_auth, copia Remote-User a la petición; Grafana
        # la toma como usuario y lo crea al vuelo. Solo confía en el proxy local (Caddy).
        "auth.proxy" = {
          enabled         = true;
          header_name     = "Remote-User";
          header_property = "username";
          auto_sign_up    = true;
          headers         = "Email:Remote-Email Name:Remote-Name";
          whitelist       = "127.0.0.1, ::1";
        };

        # Instancia personal: los usuarios creados por SSO entran como Admin.
        users.auto_assign_org_role = "Admin";
      };

      provision.datasources.settings = {
        apiVersion = 1;
        datasources = [
          {
            name      = "Prometheus";
            type      = "prometheus";
            access    = "proxy";
            url       = "http://127.0.0.1:${toString cfg.prometheus_port}";
            isDefault = true;
          }
          {
            name   = "Loki";
            type   = "loki";
            access = "proxy";
            url    = "http://127.0.0.1:${toString cfg.loki_port}";
          }
        ];
      };
    };
  };
}
