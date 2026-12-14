{ inputs, ... }: {
  # Cockpit: gestión web del sistema (estado, servicios, logs, terminal) en cockpit.<domain>.
  # Login por PAM del usuario admin del sistema (su contraseña de sistema). SIN Authelia: tiene su
  # propio login y necesita websockets. Caddy termina el TLS, así que Cockpit corre sin cifrar en
  # loopback (AllowUnencrypted) y confía en el Origin del dominio.
  flake.nixosModules.cockpit = { config, lib, pkgs, cfg, ... }: {
    services.cockpit = {
      enable = true;
      port   = cfg.cockpit_port;
      settings.WebService = {
        # El módulo define un Origins por defecto (localhost): lo forzamos al dominio real.
        Origins          = lib.mkForce "https://cockpit.${cfg.domain}";
        AllowUnencrypted = true;
      };
    };

    # Solo loopback; Caddy hace el reverse_proxy. La unidad del paquete trae ListenStream=9090
    # (que choca con Prometheus); la cadena "" resetea esa lista antes de fijar el nuestro.
    systemd.sockets.cockpit.listenStreams = lib.mkForce [ "" "127.0.0.1:${toString cfg.cockpit_port}" ];
  };
}
