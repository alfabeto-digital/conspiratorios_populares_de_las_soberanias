{ inputs, ... }: {
  # VPN "road-warrior" en el VPS (el `computador` desechable): interfaz WireGuard separada del relay
  # (wg1, subred propia) a la que marcan los dispositivos del usuario. El VPS es el nodo de SALIDA:
  # hace NAT masquerade del tráfico de los clientes hacia internet (para ocultar la IP doméstica).
  # El tráfico a los servicios internos y al DNS (AdGuard en la midu) se reenvía por el relay wg0.
  flake.nixosModules.wireguard-vpn = { config, lib, pkgs, cfg, ... }: {

    # Clave privada WireGuard del wg1 del VPS (sops), distinta de la del relay wg0. Su pública va en
    # la config de cada cliente como `peer`.
    sops.secrets.wg_vpn_private_key = {};

    networking.wireguard.interfaces.wg1 = {
      ips            = [ cfg.wg_vpn_vps_address ];   # p.ej. "10.90.0.1/24"
      listenPort     = cfg.wg_vpn_port;              # p.ej. 51821
      privateKeyFile = config.sops.secrets.wg_vpn_private_key.path;
      # Un peer por dispositivo; su pubkey (no secreta) y su IP vienen de cfg.wg_clients.
      peers = map (c: {
        publicKey  = c.pubkey;
        allowedIPs = [ "${c.ip}/32" ];
      }) cfg.wg_clients;
    };

    # Salida a internet: reenvío + NAT masquerade de la subred de clientes por la NIC pública.
    # `networking.nat` ya activa net.ipv4.conf.all.forwarding; usamos `internalIPs` (no
    # `internalInterfaces`) para no acoplar el NAT al arranque de wireguard-wg1.service.
    networking.nat = {
      enable            = true;
      externalInterface = cfg.vps_ext_interface;
      internalIPs       = [ cfg.wg_vpn_subnet ];     # p.ej. "10.90.0.0/24"
    };

    # El reenvío wg1<->wg0 no lo filtra el firewall scripted por defecto (FORWARD=ACCEPT); marcar wg1
    # como confiable mantiene el acceso y es el interruptor correcto si a futuro se activa filterForward.
    networking.firewall.trustedInterfaces = [ "wg1" ];
    networking.firewall.allowedUDPPorts   = [ cfg.wg_vpn_port ];
  };
}
