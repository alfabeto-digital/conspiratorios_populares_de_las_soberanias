{ ... }: {
  # LibreTranslate: traducción soberana. Corre solo en loopback; Caddy lo expone mismo origen bajo
  # inicio.<dominio>/traducir (tras Authelia), así el customJS del portal traduce con un fetch local
  # y el texto nunca sale de la midu. Sin clave de API (enableApiKeys = false) porque el acceso ya
  # queda limitado por Authelia y por el loopback.
  flake.nixosModules.libretranslate = { config, lib, pkgs, cfg, servicesPath, dataPath, ... }: {
    services.libretranslate = {
      enable = true;
      host   = "127.0.0.1";
      port   = cfg.libretranslate_port;
      # Modelos y config en el disco `data`, por servicio (convención de forgejo/nextcloud/syncthing).
      # Los modelos Argos son grandes (varios GB con zh/ja/ar/ru): no deben vivir en el disco raíz.
      dataDir = "${servicesPath}/libretranslate";
      # Instala y actualiza al arrancar los modelos de los idiomas de load-only. Sin esto, agregar
      # idiomas después del primer arranque no descarga sus modelos (quedaban como "No se pudo traducir").
      updateModels = true;
      # UI accesible en inicio.<dominio>/traducir (útil para probar la calidad directamente). La API y la
      # UI cuelgan del prefijo /traducir, así Caddy las sirve mismo origen con `handle` (sin recortar).
      disableWebUI = false;
      extraArgs = {
        # Idiomas cargados (menos idiomas => menos disco y RAM). Debe coincidir con la lista que muestra
        # /info en el buscador del portal (homepage.nix). Ampliar aquí y allá a la vez.
        load-only = "en,es,fr,pt,de,it,ru,zh,ja,ar";
        url-prefix = "traducir";
      };
    };
    # Espera a que el disco `data` esté montado antes de arrancar (como forgejo y nextcloud).
    systemd.services.libretranslate.unitConfig.RequiresMountsFor = [ dataPath ];
  };
}
