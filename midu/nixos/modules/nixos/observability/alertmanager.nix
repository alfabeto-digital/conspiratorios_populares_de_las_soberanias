{ inputs, ... }: {
  # Alertmanager: recibe las alertas de Prometheus y las enruta a ntfy por webhook (topic "alerts").
  # De momento el cuerpo de la notificación es el JSON crudo de Alertmanager (funciona; se puede
  # embellecer con un pequeño adaptador más adelante). Todo en loopback; UI expuesta en alerts.<domain>.
  flake.nixosModules.alertmanager = { config, lib, pkgs, cfg, ... }: {

    # Alertmanager corre como DynamicUser; su estado (silencios, nflog) es transitorio y vive en la
    # raíz cifrada (/var/lib/private/alertmanager). Reubicarlo al disco `data` resultó frágil
    # (DynamicUser + bind del dir privado de systemd), así que se queda en la raíz.

    services.prometheus.alertmanager = {
      enable        = true;
      listenAddress = "127.0.0.1";
      port          = cfg.alertmanager_port;
      configuration = {
        route = {
          receiver        = "ntfy";
          group_by        = [ "alertname" ];
          group_wait      = "30s";
          group_interval  = "5m";
          repeat_interval = "4h";
        };
        receivers = [{
          name = "ntfy";
          # Pasa por el adaptador (alertmanager-ntfy.nix), que traduce el JSON a una notificación
          # legible antes de publicarla en ntfy.
          webhook_configs = [{
            url           = "http://127.0.0.1:${toString cfg.alertmanager_ntfy_port}/";
            send_resolved = true;
          }];
        }];
      };
    };

    # Prometheus envía sus alertas a este Alertmanager.
    services.prometheus.alertmanagers = [{
      static_configs = [{ targets = [ "127.0.0.1:${toString cfg.alertmanager_port}" ]; }];
    }];

    # Reglas base. (La caducidad de certificados queda para cuando haya un blackbox/probe exporter.)
    services.prometheus.rules = [ (builtins.toJSON {
      groups = [{
        name = "base";
        rules = [
          {
            alert = "InstanceDown";
            expr  = "up == 0";
            for   = "5m";
            labels.severity = "critical";
            annotations.summary = "Target {{ $labels.job }} caído (instancia {{ $labels.instance }})";
          }
          {
            alert = "SystemdUnitFailed";
            expr  = ''node_systemd_unit_state{state="failed"} == 1'';
            for   = "5m";
            labels.severity = "warning";
            annotations.summary = "Unidad systemd fallida: {{ $labels.name }}";
          }
          {
            alert = "FilesystemLow";
            expr  = ''node_filesystem_avail_bytes{mountpoint=~"/mnt/.*"} / node_filesystem_size_bytes{mountpoint=~"/mnt/.*"} < 0.10'';
            for   = "10m";
            labels.severity = "warning";
            annotations.summary = "Poco espacio en {{ $labels.mountpoint }} (<10% libre)";
          }
        ];
      }];
    }) ];
  };
}
