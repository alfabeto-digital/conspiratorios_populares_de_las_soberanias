{ ... }: {
  # LibreTranslate: traducción soberana, como contenedor OFICIAL (no el paquete de nixpkgs). nixpkgs
  # empaqueta LibreTranslate contra el `argostranslate` upstream (le quita el fork propio
  # `argos-translate-lt`), y ese motor degenera con varios modelos (p. ej. es->en colapsa en basura
  # repetida con `@@`). La imagen oficial trae el fork y los modelos como upstream los espera, así que
  # traduce bien. Corre solo en loopback; Caddy la expone mismo origen bajo inicio.<dominio>/traducir
  # (tras Authelia), con url-prefix para que UI y API cuelguen de /traducir. El texto nunca sale de la midu.
  flake.nixosModules.libretranslate = { config, lib, pkgs, cfg, servicesPath, dataPath, ... }:
    let
      # Modelos y datos en el disco `data`, por servicio (convención de forgejo/nextcloud/syncthing).
      # Son varios GB con 10 idiomas: no deben vivir en el disco raíz.
      dataDir = "${servicesPath}/libretranslate";
    in {
      # El volumen de modelos debe pertenecer al uid/gid 1032 del usuario interno del contenedor oficial.
      systemd.tmpfiles.rules = [ "d ${dataDir} 0750 1032 1032 - -" ];

      virtualisation.oci-containers.backend = lib.mkDefault "podman";
      virtualisation.oci-containers.containers.libretranslate = {
        image = "docker.io/libretranslate/libretranslate:latest";
        # Solo loopback; Caddy hace el reverse_proxy tras Authelia.
        ports   = [ "127.0.0.1:${toString cfg.libretranslate_port}:5000" ];
        # Persiste los modelos Argos (el contenedor los guarda en $HOME/.local).
        volumes = [ "${dataDir}:/home/libretranslate/.local" ];
        environment = {
          # Idiomas cargados (menos idiomas => menos disco y RAM). Debe coincidir con la lista que muestra
          # /info en el buscador del portal (homepage.nix). Ampliar aquí y allá a la vez.
          LT_LOAD_ONLY = "en,es,fr,pt,de,it,ru,zh,ja,ar";
          # Sirve UI y API bajo /traducir, para exponerlas mismo origen con `handle` en Caddy (sin recortar).
          LT_URL_PREFIX = "traducir";
        };
      };

      # Espera a que el disco `data` esté montado (los modelos viven ahí) antes de arrancar el contenedor.
      systemd.services."${config.virtualisation.oci-containers.backend}-libretranslate".unitConfig.RequiresMountsFor = [ dataPath ];
    };
}
