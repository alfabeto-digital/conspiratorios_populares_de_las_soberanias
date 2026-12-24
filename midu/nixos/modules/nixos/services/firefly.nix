{ ... }: {
  # Firefly III: gestor de finanzas personales soberano. Las memorias (movimientos, presupuestos y
  # adjuntos) viven en PostgreSQL (disco `data`) y los adjuntos en services/firefly-iii. Capa de
  # navegación. PHP-FPM + nginx en loopback (como Nextcloud); Caddy lo expone en firefly.<dominio> tras
  # Authelia. Base de datos PostgreSQL por socket (peer auth; la línea va en database.nix). El APP_KEY
  # (clave de cifrado de Laravel) llega por archivo desde sops (APP_KEY_FILE), nunca al Nix store. El
  # primer usuario que se registra queda como administrador (Firefly no provisiona admin por config).
  flake.nixosModules.firefly = { config, lib, pkgs, cfg, servicesPath, dataPath, ... }:
  let
    # Units que tocan dataDir (ProtectSystem=strict + ReadWritePaths=[dataDir]): deben esperar al
    # montaje tardío del disco `data`. El módulo no fija RequiresMountsFor en ninguno.
    units = [ "phpfpm-firefly-iii" "firefly-iii-setup" "firefly-iii-cron" ];
  in {

    # dataDir en el disco `data` (LUKS). El módulo usa StateDirectory (/var/lib), así que para un
    # dataDir propio creamos el directorio nosotros con la propiedad correcta.
    systemd.tmpfiles.rules = [
      "d ${servicesPath}/firefly-iii 0750 firefly-iii firefly-iii - -"
    ];
    systemd.services = lib.genAttrs units (_: {
      unitConfig.RequiresMountsFor = [ dataPath ];
    });

    services.firefly-iii = {
      enable      = true;
      enableNginx = true;
      virtualHost = "firefly.${cfg.domain}";    # APP_URL se deriva a https://firefly.<dominio>
      dataDir     = "${servicesPath}/firefly-iii";

      settings = {
        # APP_KEY (clave de cifrado) por archivo desde sops; el módulo lo lee a la env APP_KEY en runtime.
        APP_KEY_FILE = config.sops.secrets.firefly_app_key.path;
        APP_ENV      = "production";
        TZ           = cfg.timezone;

        # PostgreSQL por socket Unix (peer auth, sin contraseña). El rol/base firefly-iii se crean abajo;
        # la línea `local firefly-iii firefly-iii peer` va en database.nix. DB_PORT define el socket
        # (/run/postgresql/.s.PGSQL.5432), así que debe coincidir con el puerto de PostgreSQL.
        DB_CONNECTION = "pgsql";
        DB_HOST       = "/run/postgresql";
        DB_PORT       = 5432;
        DB_DATABASE   = "firefly-iii";
        DB_USERNAME   = "firefly-iii";

        # Tras el reverse proxy (Caddy en loopback): confía en los X-Forwarded-* para construir URLs https.
        TRUSTED_PROXIES = "**";
      };
    };

    # El nginx del módulo escucha solo en loopback; Caddy hace el reverse_proxy (sin TLS ni ACME aquí).
    services.nginx.virtualHosts."firefly.${cfg.domain}".listen = [
      { addr = "127.0.0.1"; port = cfg.firefly_port; }
    ];

    # Base de datos propia: el rol firefly-iii es dueño de la base firefly-iii (ensureDBOwnership) y
    # conecta por socket (peer). La línea peer se añade en database.nix (su authentication es mkForce).
    services.postgresql.ensureDatabases = [ "firefly-iii" ];
    services.postgresql.ensureUsers     = [{ name = "firefly-iii"; ensureDBOwnership = true; }];

    # APP_KEY de Laravel (rellenar en secrets.yaml en el servidor). Debe empezar por "base64:".
    #   echo "base64:$(head -c 32 /dev/urandom | base64)"
    sops.secrets.firefly_app_key = { owner = "firefly-iii"; mode = "0400"; };
  };
}
