{ inputs, ... }: {
  flake.nixosModules.adguard = { config, lib, pkgs, cfg, servicesPath, ... }: {

    users.users.adguardhome = { isSystemUser = true; group = "adguardhome"; };
    users.groups.adguardhome = {};

    systemd.tmpfiles.rules = [
      "d ${servicesPath}/adguard 0750 adguardhome adguardhome - -"
    ];

    services.adguardhome = {
      enable          = true;
      # Declarativo: Nix es dueño de AdGuardHome.yaml (con mutableSettings=true las reglas de abajo
      # NO se aplicarían en un nodo ya desplegado, porque AdGuard sería dueño del archivo).
      # A partir de aquí TODO (listas de filtros, clientes) se gestiona en este `settings`.
      mutableSettings = false;
      settings = {
        # Interfaz web de administración (loopback; Caddy la expone tras Authelia). NixOS 26.11
        # reemplazó services.adguardhome.host/port por settings.http.address.
        http.address = "127.0.0.1:${toString cfg.adguard_port}";
        dns = {
          bind_hosts      = [ "0.0.0.0" ];
          port            = 53;
          upstream_dns    = [
            "https://dns.quad9.net/dns-query"
            "https://cloudflare-dns.com/dns-query"
          ];
          bootstrap_dns   = [ "9.9.9.9" "1.1.1.1" ];
          cache_size      = 4194304;
        };
        # Split-horizon: los nombres propios resuelven a la IP LAN de la midu, así los equipos de la
        # LAN y los clientes VPN (que la alcanzan por el túnel) llegan a la midu sin hairpin por el VPS.
        filtering.rewrites = [
          { domain = cfg.domain;        answer = cfg.midu_lan_ip; }
          { domain = "*.${cfg.domain}"; answer = cfg.midu_lan_ip; }   # el wildcard excluye el ápex
        ];
      };
    };

    systemd.services.adguardhome.serviceConfig = {
      DynamicUser    = lib.mkForce false;
      User           = lib.mkForce "adguardhome";
      Group          = lib.mkForce "adguardhome";
      ExecStart      = lib.mkForce
        "${pkgs.adguardhome}/bin/AdGuardHome --no-check-update -w ${servicesPath}/adguard";
      ProtectHome    = lib.mkForce "no";
      ReadWritePaths = [ "${servicesPath}/adguard" ];
    };

    networking.firewall.allowedTCPPorts = [ 53 ];
    networking.firewall.allowedUDPPorts = [ 53 ];
  };
}
