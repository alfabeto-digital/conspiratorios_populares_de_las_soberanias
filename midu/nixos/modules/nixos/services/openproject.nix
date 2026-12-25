{ ... }: {
  # OpenProject: gestión de proyectos colaborativa. Capa de procesamiento (subcapa colaboración). No hay
  # módulo de NixOS, así que corre como contenedor OFICIAL "all-in-one" (podman): la imagen trae dentro su
  # PostgreSQL, Memcached, la app web y los workers (supervisord). Solo loopback; Caddy lo expone en
  # projects.<dominio> SIN Authelia (igual que Forgejo/Immich): trae su propia autenticación y es una
  # herramienta de colaboración con cuentas propias (quienes colaboran no tienen cuenta en Authelia).
  # Las memorias (datos del proyecto y adjuntos) viven en el disco `data`, por servicio. El SECRET_KEY_BASE
  # (clave de cifrado de Rails) llega por environmentFile desde sops, nunca al Nix store; no debe rotarse.
  flake.nixosModules.openproject = { config, lib, pkgs, cfg, servicesPath, dataPath, ... }:
    let
      # pgdata y adjuntos en el disco `data` (convención de los demás servicios). El contenedor corre como
      # uid 1000 (usuario interno `app`), así que los volúmenes bind deben pertenecer a 1000:1000.
      dataDir = "${servicesPath}/openproject";
    in {
      systemd.tmpfiles.rules = [
        "d ${dataDir}        0750 1000 1000 - -"
        "d ${dataDir}/pgdata 0700 1000 1000 - -"
        "d ${dataDir}/assets 0750 1000 1000 - -"
      ];

      virtualisation.oci-containers.backend = lib.mkDefault "podman";
      virtualisation.oci-containers.containers.openproject = {
        # all-in-one (no la variante -slim, que espera base de datos externa). Fijamos el major 18 (la
        # última estable; recibe parches 18.x al hacer pull). Subir de major es un cambio deliberado (el
        # contenedor corre migraciones de esa versión al arrancar).
        image = "docker.io/openproject/openproject:18";
        # Solo loopback; Caddy hace el reverse_proxy (sin Authelia).
        ports = [ "127.0.0.1:${toString cfg.openproject_port}:80" ];
        volumes = [
          "${dataDir}/pgdata:/var/openproject/pgdata"
          "${dataDir}/assets:/var/openproject/assets"
        ];
        environment = {
          OPENPROJECT_HOST__NAME        = "projects.${cfg.domain}";  # host esperado (nested: host_name)
          OPENPROJECT_HTTPS             = "true";                     # genera URLs https (TLS lo termina Caddy)
          OPENPROJECT_DEFAULT__LANGUAGE = "es";                       # idioma por defecto (default_language)
        };
        # SECRET_KEY_BASE (clave de cifrado de Rails) desde sops, por archivo de entorno.
        environmentFiles = [ config.sops.templates."openproject.env".path ];
      };

      # Los volúmenes viven en el disco `data` (montaje tardío): esperar a que esté montado.
      systemd.services."${config.virtualisation.oci-containers.backend}-openproject".unitConfig.RequiresMountsFor = [ dataPath ];

      # SECRET_KEY_BASE (rellenar en secrets.yaml en el servidor). Generar: openssl rand -hex 64
      sops.secrets.openproject_secret_key_base = { };
      sops.templates."openproject.env".content = ''
        SECRET_KEY_BASE=${config.sops.placeholder.openproject_secret_key_base}
      '';
    };
}
