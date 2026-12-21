{ ... }: {
  # LibreTranslate: traducción soberana. Corre solo en loopback; Caddy lo expone mismo origen bajo
  # inicio.<dominio>/traducir (tras Authelia), así el customJS del portal traduce con un fetch local
  # y el texto nunca sale de la midu. Sin clave de API (enableApiKeys = false) porque el acceso ya
  # queda limitado por Authelia y por el loopback. La web UI va deshabilitada: solo usamos la API.
  flake.nixosModules.libretranslate = { config, lib, pkgs, cfg, ... }: {
    services.libretranslate = {
      enable = true;
      host   = "127.0.0.1";
      port   = cfg.libretranslate_port;
      disableWebUI = true;
      # Idiomas cargados (menos idiomas => menos disco y RAM en el mini-pc). Debe coincidir con la
      # lista que muestra /info en el buscador del portal (homepage.nix). Ampliar aquí y allá a la vez.
      extraArgs.load-only = "en,es,fr,pt,de,it,ru,zh,ja,ar";
    };
  };
}
