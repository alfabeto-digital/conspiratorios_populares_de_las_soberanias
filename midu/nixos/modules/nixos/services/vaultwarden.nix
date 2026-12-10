{ inputs, ... }: {
  flake.nixosModules.vaultwarden = { config, lib, pkgs, cfg, servicesPath, pkgsUnstable, ... }: {

    systemd.tmpfiles.rules = [
      "d ${servicesPath}/vaultwarden 0750 vaultwarden vaultwarden - -"
    ];

    systemd.services.vaultwarden = {
      serviceConfig = {
        ReadWritePaths = [ "${servicesPath}/vaultwarden" ];
        ProtectHome    = lib.mkForce "no";
      };
    };

    services.vaultwarden = {
      enable  = true;
      package = pkgsUnstable.vaultwarden;
      config = {
        DOMAIN         = "https://warden.${cfg.domain}";
        ROCKET_ADDRESS = "0.0.0.0";
        ROCKET_PORT    = cfg.vaultwarden_port;
        DATA_FOLDER    = "${servicesPath}/vaultwarden";
        # Habilita el agente SSH de la Desktop app (sirve llaves desde la bóveda sin tocar disco).
        # El flag correcto en Vaultwarden 1.37.x es "ssh-agent-v2" (requiere Desktop >= 2026.2.1).
        # El tipo de ítem "SSH key" ya es GA, no necesita flag. Los clientes cachean /api/config ~1h.
        EXPERIMENTAL_CLIENT_FEATURE_FLAGS = "ssh-agent-v2";
      };
    };
  };
}
