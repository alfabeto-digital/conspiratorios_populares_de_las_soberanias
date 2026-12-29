{ ... }: {
  # Immich: fotos y videos soberanos (biblioteca con app móvil). Capa de navegación. Las fotos (las
  # memorias, irreemplazables) viven en el raid1 (storagePath/services/immich), con redundancia por espejo; la
  # base de datos y la caché van en PostgreSQL (disco `data`) y Redis. Corre en loopback; Caddy lo expone
  # en photos.<dominio> SIN Authelia (igual que Forgejo): Immich trae su propia autenticación y la app
  # móvil no puede pasar por el forward-auth de Authelia. Aprendizaje automático apagado por ahora (sin
  # búsqueda semántica ni reconocimiento de rostros). Immich fuerza las extensiones vectoriales (pgvector
  # + vectorchord) sobre el PostgreSQL compartido y requiere shared_preload_libraries=vchord.so, lo que
  # reinicia PostgreSQL en el switch. La base/rol `immich` conecta por socket (peer); la línea va en
  # database.nix. Redis (socket) lo provisiona el propio módulo.
  flake.nixosModules.immich = { config, lib, pkgs, cfg, dataPath, storagePath, ... }: {

    services.immich = {
      enable = true;
      host   = "127.0.0.1";   # solo loopback; Caddy hace el reverse_proxy
      port   = cfg.immich_port;

      # Fotos en el raid1 (espejo redundante). El módulo crea y fija el directorio (0700 immich:immich).
      mediaLocation = "${storagePath}/services/immich";

      # Sin aprendizaje automático por ahora. El servidor sigue apuntando a la URL del ML, pero al no
      # existir el servicio esas funciones (semántica, rostros) quedan inactivas sin romper el arranque.
      machine-learning.enable = false;
    };

    # Acceso de Immich al raid1 (traversal del árbol storage; el directorio de fotos es 0700 immich).
    users.users.immich.extraGroups = [ "storage" ];

    # immich-server necesita PostgreSQL (disco `data`) y las fotos (raid1): esperar a ambos montajes.
    systemd.services.immich-server.unitConfig.RequiresMountsFor = [ dataPath storagePath ];
  };
}
