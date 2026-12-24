{ ... }: {
  # Paperless-ngx: gestión documental soberana. Digitaliza, aplica OCR, indexa y archiva documentos;
  # las memorias (los documentos) y el índice viven en el disco `data` bajo services/paperless (LUKS),
  # no en /var/lib. Capa de navegación. Corre en loopback; Caddy lo expone en paperless.<dominio> tras
  # Authelia. Base de datos PostgreSQL local por socket (peer auth; la línea va en database.nix). El
  # Redis interno lo provisiona el propio módulo. El superusuario se crea en el primer arranque con la
  # contraseña de sops (passwordFile), para no dejarla en el Nix store.
  flake.nixosModules.paperless = { config, lib, pkgs, cfg, dataPath, servicesPath, ... }:
  let
    # Units que tocan dataDir y NO traen ya su propio RequiresMountsFor (paperless-scheduler y
    # paperless-secret-key ya lo fijan en el módulo): deben esperar al montaje tardío del disco `data`.
    units = [ "paperless-consumer" "paperless-web" "paperless-task-queue" ];
  in {

    services.paperless = {
      enable  = true;
      address = "127.0.0.1";
      port    = cfg.paperless_port;

      # Documentos e índice en el disco `data` (LUKS), no en /var/lib.
      dataDir = "${servicesPath}/paperless";

      # Crea la base `paperless` (propiedad del usuario paperless) por socket /run/postgresql y fija
      # PAPERLESS_DBENGINE=postgresql + PAPERLESS_DBHOST=/run/postgresql. La autenticación peer la
      # fuerza database.nix (línea `local paperless paperless peer`).
      database.createLocally = true;

      # Contraseña del superusuario (se crea en el primer arranque; el usuario es admin_username).
      passwordFile = config.sops.secrets.paperless_admin_password.path;

      settings = {
        PAPERLESS_URL          = "https://paperless.${cfg.domain}";  # ALLOWED_HOSTS + CSRF tras el proxy
        PAPERLESS_ADMIN_USER   = cfg.admin_username;
        # El módulo compila tesseract con estos idiomas (separa por `+`; eng se incluye siempre).
        PAPERLESS_OCR_LANGUAGE = "spa+eng";
        PAPERLESS_TIME_ZONE    = cfg.timezone;
      };
    };

    # dataDir vive en el disco `data` (montaje tardío): los units deben esperar a que esté montado.
    systemd.services = lib.genAttrs units (_: {
      unitConfig.RequiresMountsFor = [ dataPath ];
    });

    # Contraseña del superusuario (rellenar en secrets.yaml en el servidor). Generar:
    #   python3 -c "import secrets; print(secrets.token_urlsafe(24))"
    sops.secrets.paperless_admin_password = { owner = "paperless"; mode = "0400"; };
  };
}
