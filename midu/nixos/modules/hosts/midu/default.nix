{ inputs, self, configDir, ... }:
let
  lib = inputs.nixpkgs.lib;
in {
  flake.nixosConfigurations = lib.optionalAttrs
    (builtins.pathExists "${configDir}/config.nix")
    (let
      cfg          = import "${configDir}/config.nix";
      _tunnelTypeCheck = if lib.elem cfg.tunnel_type [ "cloudflare" "wireguard" ] then null
        else abort "config.nix: tunnel_type must be \"cloudflare\" or \"wireguard\", got \"${cfg.tunnel_type}\"";
      storagePath  = "${cfg.storage_mount_point}/${cfg.storage_name}";
      dataPath     = "${cfg.data_mount_point}/${cfg.db_name}";
      pkgsUnstable = import inputs.nixpkgs-unstable { system = "x86_64-linux"; config.allowUnfree = true; };
    in {
      ${cfg.hostname} = inputs.nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {
          inherit cfg storagePath dataPath pkgsUnstable;
          flakeDir     = configDir;
          servicesPath = "${dataPath}/services";
        };
        modules = [
          inputs.sops-nix.nixosModules.sops
          inputs.home-manager.nixosModules.home-manager
          "${configDir}/hardware-configuration.nix"

          # Core system
          self.nixosModules.base
          self.nixosModules.storage
          self.nixosModules.database

          # Network
          self.nixosModules.caddy
          self.nixosModules.info          # info.<dominio>: base de conocimientos
          self.nixosModules.main          # <dominio>: landing (página principal)
        ] ++ lib.optional (cfg.tunnel_type == "cloudflare") self.nixosModules.cloudflare
          ++ lib.optional (cfg.tunnel_type == "wireguard")   self.nixosModules.wireguard-client
          ++ [
          # Services
          self.nixosModules.vaultwarden
          self.nixosModules.syncthing
          self.nixosModules.nextcloud

          # Admin user (home-manager)
          self.nixosModules.admin

          # Security
          self.nixosModules.adguard
          self.nixosModules.authelia

          # Communications
          self.nixosModules.dendrite
          self.nixosModules.stalwart
          self.nixosModules.ntfy

          # Observability
          self.nixosModules.prometheus
          self.nixosModules.exporters
          self.nixosModules.grafana
          self.nixosModules.loki
          self.nixosModules.alertmanager
          self.nixosModules.alertmanager-ntfy

          # Git
          self.nixosModules.forgejo

          # System management
          self.nixosModules.cockpit

          # Portal
          self.nixosModules.homepage
          self.nixosModules.libretranslate

          # Descubribilidad
          self.nixosModules.searxng
          self.nixosModules.karakeep

          # Navegación
          self.nixosModules.paperless
          self.nixosModules.firefly
          self.nixosModules.immich

          # Colaboración
          self.nixosModules.openproject
        ];
      };
    });
}