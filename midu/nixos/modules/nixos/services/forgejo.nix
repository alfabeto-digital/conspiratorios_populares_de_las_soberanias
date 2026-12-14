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
        # Registro ABIERTO pero controlado: cada alta requiere aprobación del admin (sin mailer) y
        # pasa CAPTCHA; nadie crea organizaciones. Los usuarios siguen pudiendo comentar y abrir PRs
        # (el fork cuenta como repo, por eso NO se bloquea crear repos, solo se limita la cantidad).
        service = {
          DISABLE_REGISTRATION              = false;
          REGISTER_MANUAL_CONFIRM           = true;   # el admin activa cada cuenta nueva
          ENABLE_CAPTCHA                    = true;   # CAPTCHA de imagen integrado (sin servicio externo)
          DEFAULT_ALLOW_CREATE_ORGANIZATION = false;
          DEFAULT_KEEP_EMAIL_PRIVATE        = true;
        };

        # Tope de repos/forks por usuario (fork incluido); -1 sería sin límite.
        repository.MAX_CREATION_LIMIT = 5;

        # Capacidades que no exponemos a usuarios no confiables.
        actions.ENABLED  = false;   # Forgejo Actions (CI)
        packages.ENABLED = false;   # registry de paquetes

        # Evita SSRF al "migrar" repos desde URLs de la red interna (ya es el default).
        migrations.ALLOW_LOCALNETWORK = false;
      };
    };

    networking.firewall.allowedTCPPorts = [ cfg.forgejo_ssh_port ];
  };
}
