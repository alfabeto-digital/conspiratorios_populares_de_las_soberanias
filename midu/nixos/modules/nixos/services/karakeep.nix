{ ... }: {
  # Karakeep: gestor de marcadores y conocimiento (guarda páginas, las indexa y las hace buscables).
  # Capa de descubribilidad. Corre en loopback; Caddy lo expone en keep.<dominio> tras Authelia. Trae su
  # propia búsqueda (Meilisearch, que el módulo activa) y un Chromium headless para las capturas. El
  # módulo autogenera sus secretos (MEILI_MASTER_KEY, NEXTAUTH_SECRET) en /var/lib/karakeep/settings.env
  # en el primer arranque, así que no van por sops ni al Nix store. Sin IA: no configuramos OpenAI ni
  # Ollama. Guarda sus datos en SQLite bajo DATA_DIR (/var/lib/karakeep, disco raíz cifrado); el módulo
  # marca su cambio como no soportado, así que lo dejamos ahí (los marcadores son reconstruibles).
  flake.nixosModules.karakeep = { config, lib, pkgs, cfg, ... }: {

    services.karakeep = {
      enable = true;
      # Meilisearch (búsqueda) y el Chromium headless (capturas) quedan activos por defecto.
      extraEnvironment = {
        PORT         = toString cfg.karakeep_port;   # UI web en loopback
        HOSTNAME     = "127.0.0.1";                  # Next.js escucha solo en loopback (Caddy proxya)
        NEXTAUTH_URL = "https://keep.${cfg.domain}"; # URL pública para las devoluciones de sesión
        DISABLE_NEW_RELEASE_CHECK = "true";          # sin llamadas de "hay nueva versión" (soberanía)
      };
    };
  };
}
