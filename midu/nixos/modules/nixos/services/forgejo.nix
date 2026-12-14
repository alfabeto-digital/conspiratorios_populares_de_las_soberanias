{ inputs, ... }: {
  # Forgejo (git) en git.<domain>. HTTP en loopback (Caddy lo expone; SIN Authelia: tiene su propia
  # autenticación y git HTTP basic). DB PostgreSQL propia por socket (peer auth). SSH integrado en
  # forgejo_ssh_port, abierto en el firewall para LAN/WireGuard (la midu no expone puertos públicos;
  # el VPS solo reenvía 80/443, así que el clonado externo va por HTTPS). Estado en
  # ${servicesPath}/forgejo (disco `data`, por servicio).
  flake.nixosModules.forgejo = { config, lib, pkgs, cfg, servicesPath, dataPath, ... }: {

    systemd.tmpfiles.rules = [
      "d ${servicesPath}/forgejo 0750 forgejo forgejo - -"
    ];
    systemd.services.forgejo.unitConfig.RequiresMountsFor = [ dataPath ];

    services.forgejo = {
      enable   = true;
      stateDir = "${servicesPath}/forgejo";

      # DB propia; el módulo crea base y rol (con ensureDBOwnership) y conecta por socket. La línea
      # `local forgejo forgejo peer` se añade en database.nix (su authentication es mkForce).
      database = {
        type           = "postgres";
        socket         = "/run/postgresql";
        name           = "forgejo";
        user           = "forgejo";
        createDatabase = true;
      };

      settings = {
        server = {
          DOMAIN           = "git.${cfg.domain}";
          ROOT_URL         = "https://git.${cfg.domain}/";
          HTTP_ADDR        = "127.0.0.1";
          HTTP_PORT        = cfg.forgejo_http_port;
          START_SSH_SERVER = true;                  # servidor SSH integrado (sin sshd del sistema)
          SSH_PORT         = cfg.forgejo_ssh_port;
          SSH_LISTEN_PORT  = cfg.forgejo_ssh_port;
          SSH_DOMAIN       = "git.${cfg.domain}";
        };
        # TEMPORAL: permite registrarte UNA vez para crear el primer usuario (será admin). En cuanto
        # lo crees, lo ponemos en true para cerrar el registro.
        service.DISABLE_REGISTRATION = false;
      };
    };

    networking.firewall.allowedTCPPorts = [ cfg.forgejo_ssh_port ];
  };
}
