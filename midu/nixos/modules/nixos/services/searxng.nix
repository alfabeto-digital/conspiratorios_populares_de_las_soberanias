{ ... }: {
  # SearXNG: metabúsqueda soberana (agrega resultados de muchos motores sin identificar a quien busca).
  # Capa de descubribilidad. Corre en loopback servido por uWSGI; Caddy lo expone en search.<dominio> tras
  # Authelia. Sin base de datos. El `secret_key` se inyecta por entorno (SEARXNG_SECRET) desde sops, para no
  # dejarlo en el store. Sin limiter (no necesita valkey/redis): es una instancia privada tras Authelia.
  flake.nixosModules.searxng = { config, lib, pkgs, cfg, ... }: {

    services.searx = {
      enable  = true;
      package = pkgs.searxng;

      # Servido por uWSGI en loopback (runInUwsgi está aliased a configureUwsgi en versiones nuevas).
      runInUwsgi = true;
      uwsgiConfig = {
        http            = "127.0.0.1:${toString cfg.searxng_port}";
        disable-logging = true;
      };

      # El secret_key real llega por SEARXNG_SECRET (SearXNG lo lee del entorno y pisa el de settings),
      # así no queda en el Nix store. environmentFile lo provee desde una plantilla sops.
      environmentFile = config.sops.templates."searxng.env".path;

      settings = {
        server = {
          port         = cfg.searxng_port;
          bind_address = "127.0.0.1";
          secret_key   = "set-via-SEARXNG_SECRET-env";   # marcador; lo pisa SEARXNG_SECRET del entorno
          limiter      = false;                            # sin valkey/redis (instancia privada tras Authelia)
        };
        general.instance_name = "${cfg.hostname} · buscar";
        ui.default_locale     = "es";
        search = {
          default_lang = "es";
          safe_search  = 0;
          autocomplete = "duckduckgo";
        };
      };
    };

    # Secreto del secret_key (rellenar en secrets.yaml en el servidor). Generar: openssl rand -hex 32
    sops.secrets.searxng_secret = { };
    sops.templates."searxng.env".content = ''
      SEARXNG_SECRET=${config.sops.placeholder.searxng_secret}
    '';
  };
}
