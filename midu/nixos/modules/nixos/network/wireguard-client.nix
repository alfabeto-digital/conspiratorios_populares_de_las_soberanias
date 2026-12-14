{ inputs, ... }: {
  # Cliente WireGuard de la midu (el `computador` local, el núcleo). Marca HACIA el VPS (la
  # membrana desechable) para abrir el túnel cifrado por el que llega el tráfico público.
  # La midu está detrás de NAT y es quien inicia la conexión (NAT traversal con
  # PersistentKeepalive); el VPS nunca marca hacia aquí, por eso su peer no lleva `endpoint`.
  #
  # El tráfico entra por wg0 desde la IP WireGuard del VPS y lo recibe Caddy, que termina TLS
  # y lee la IP real del cliente del PROXY protocol que antepone HAProxy en el VPS (ver el
  # branch `tunnel_type == "wireguard"` en caddy.nix). Es el lado midu de wireguard-relay.nix.
  flake.nixosModules.wireguard-client = { config, lib, pkgs, cfg, ... }: {

    # Clave privada WireGuard de la midu (sops). Su pública va en config-vps.nix como wg_midu_pubkey.
    sops.secrets.wg_private_key = {};

    networking.wireguard.interfaces.wg0 = {
      ips            = [ cfg.wg_midu_address ];
      privateKeyFile = config.sops.secrets.wg_private_key.path;
      peers = [{
        publicKey  = cfg.wg_vps_pubkey;
        endpoint   = cfg.wg_vps_endpoint;
        # Por el túnel: la IP WireGuard del VPS (relay/HAProxy) y la subred de clientes de la VPN
        # road-warrior, para que la midu acepte el tráfico de esos clientes (DNS/servicios internos)
        # y enrute las respuestas por wg0. WireGuard instala la ruta de allowedIPs automáticamente.
        allowedIPs = [ "${cfg.wg_vps_address}/32" cfg.wg_vpn_subnet ];
        # La midu marca y mantiene viva la sesión NAT para que el VPS pueda responder.
        persistentKeepalive = 25;
      }];
    };
  };
}
